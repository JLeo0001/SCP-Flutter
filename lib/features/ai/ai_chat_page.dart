import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ai/ai_models.dart';
import '../../core/ai/ai_service.dart';
import '../../core/ai/article_text.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';
import 'ai_settings_page.dart';

/// AI 助手对话页 —— 快捷功能 + 自由对话,流式输出
///
/// 配色从阅读页传入(bg/fg/border),保证与当前阅读主题(含 sepia/纯黑)一致。
class AiChatPage extends StatefulWidget {
  final String docTitle;
  final String articleText; // 未截断的正文纯文本
  final Color bg;
  final Color fg;
  final Color border;
  final bool dark;
  final String? autoRunFeatureId; // 打开后立即执行的快捷功能(框选菜单直达用)
  final bool isSelection; // 是否来自阅读页划词选段(短选段优先直注,省一次工具轮次)

  const AiChatPage({
    super.key,
    required this.docTitle,
    required this.articleText,
    required this.bg,
    required this.fg,
    required this.border,
    required this.dark,
    this.autoRunFeatureId,
    this.isSelection = false,
  });

  @override
  State<AiChatPage> createState() => _AiChatPageState();
}

class _Msg {
  final String role; // user | assistant
  final String display; // 气泡中显示的文本(功能调用时是模板预览,不含全文)
  String text; // 实际发送/流式累积的内容;user 消息也保存,供后续对话作为历史
  String reasoning = ''; // 思考过程(仅展示,不回传请求)
  bool reasoningOpen = false; // 思考过程折叠态
  bool reasoningUserToggled = false; // 用户手动点过展开/收起后不再自动覆盖
  bool streaming;
  bool error = false;
  final List<String> notes = []; // 工具读取记录,如「读取文档 1–4000 / 12345 字」
  final _TurnRequest? req; // 生成参数,重新生成用

  _Msg({required this.role, required this.display, this.text = '', this.streaming = false, this.req});
}

/// 一次生成请求的完整参数(历史 + 模式),重新生成时原样重放
class _TurnRequest {
  final AiProviderConfig provider;
  final String? model;
  final String? system;
  final bool useTools;
  final List<AiMessage> messages;

  const _TurnRequest({
    required this.provider,
    this.model,
    this.system,
    required this.useTools,
    required this.messages,
  });
}

class _AiChatPageState extends State<AiChatPage> {
  late AiSettings _settings;
  final List<_Msg> _msgs = [];
  final ScrollController _scroll = ScrollController();
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  StreamSubscription<AiStreamEvent>? _sub;
  Timer? _flushTimer;
  CancelToken? _cancelToken;
  _Msg? _activeAssistant;
  StringBuffer? _activeBuf;
  StringBuffer? _activeRbuf;
  String? _sessionProviderId; // 会话内临时切换的供应商 ID
  bool _generating = false;
  bool _stickBottom = true;
  int _genCount = 0; // 已完成/中止的生成次数

  /// 传给模型的文档上下文({title} / {content} 的实际取值)
  late String _ctxTitle;
  late String _ctxContent;

  @override
  void initState() {
    super.initState();
    _reloadSettings(notify: false);
    _scroll.addListener(() {
      final nearBottom = _scroll.position.maxScrollExtent - _scroll.position.pixels < 240;
      _stickBottom = nearBottom;
    });
    final auto = widget.autoRunFeatureId;
    if (auto != null && auto.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        for (final f in _quickFeatures) {
          if (f.id == auto) {
            _runFeature(f);
            return;
          }
        }
      });
    }
  }

  void _reloadSettings({bool notify = true}) {
    _settings = AiSettingsStore.loadSync();
    _ctxTitle = _settings.includeTitle ? widget.docTitle : '';
    _ctxContent = ArticleText.truncateMiddle(widget.articleText, _settings.contextMaxChars);
    if (_sessionProviderId != null) {
      final p = _settings.providerById(_sessionProviderId!);
      if (p == null || !p.enabled || p.baseUrl.trim().isEmpty || p.model.trim().isEmpty) {
        _sessionProviderId = null;
      }
    }
    if (notify && mounted) setState(() {});
  }

  List<AiProviderConfig> get _usableProviders => _settings.providers
      .where((p) => p.enabled && p.baseUrl.trim().isNotEmpty && p.model.trim().isNotEmpty)
      .toList();

  AiProviderConfig? _resolveSessionProvider(AiFeatureConfig f) {
    if (_sessionProviderId != null) {
      final p = _settings.providerById(_sessionProviderId!);
      if (p != null && p.enabled && p.baseUrl.trim().isNotEmpty && p.model.trim().isNotEmpty) {
        return p;
      }
    }
    return _settings.resolveFeatureProvider(f);
  }

  Future<void> _openSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AiSettingsPage()),
    );
    if (mounted) _reloadSettings();
  }

  Future<void> _pickSessionProvider() async {
    final list = _usableProviders;
    if (list.length < 2) return;
    final currentId = _sessionProviderId ?? _settings.chatCapability()?.provider.id;
    final picked = await showAppGlassBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '切换当前会话供应商',
                        style: Theme.of(ctx)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    AppGlassIconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                HigGroupedSection(
                  dividerIndent: 16,
                  children: [
                    for (final prov in list)
                      AppGlassListTile(
                        title: Text(
                          prov.name,
                          style: TextStyle(
                            fontWeight: prov.id == currentId
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                        subtitle: Text('${prov.type.label} · ${prov.model.trim()}'),
                        trailing: prov.id == currentId
                            ? Icon(Icons.check_rounded, color: cs.primary, size: 20)
                            : null,
                        onTap: () => Navigator.pop(ctx, prov.id),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null && mounted) {
      setState(() => _sessionProviderId = picked);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _cancelToken?.cancel();
    _flushTimer?.cancel();
    _scroll.dispose();
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  // ── 数据 ──

  List<AiFeatureConfig> get _quickFeatures =>
      _settings.effectiveFeatures().where((f) => f.id != 'chat').toList();

  String _render(String tpl, {required bool useContext}) {
    if (!useContext) {
      return tpl.replaceAll('{title}', '').replaceAll('{content}', '');
    }
    return ArticleText.renderPrompt(tpl, title: _ctxTitle, content: _ctxContent);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients || !_stickBottom) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  // ── 发送 ──

  /// 选段模式且选段未超字数上限时,直接注入选段正文,避免无谓的 read_document 工具往返
  bool get _preferDirectInject =>
      widget.isSelection &&
      widget.articleText.isNotEmpty &&
      widget.articleText.length <= _settings.contextMaxChars;

  String _effectiveContextMode(AiFeatureConfig f) {
    if (_preferDirectInject && f.contextMode == 'tool') return 'inject';
    return f.contextMode;
  }

  /// 系统提示词:按功能的上下文模式渲染
  String? _systemFor(AiFeatureConfig f) {
    final sp = f.systemPrompt;
    switch (_effectiveContextMode(f)) {
      case 'none':
        final s = sp.replaceAll('{title}', '').replaceAll('{content}', '');
        return s.trim().isEmpty ? null : s;
      case 'tool':
        final s = _stripContentLines(sp);
        const note =
            '\n\n(文档正文未直接提供:需要正文内容时,请调用 read_document 工具分段读取;首次调用可不带参数。)';
        final out = (s + note).trim();
        return out.isEmpty ? null : out;
      default:
        return sp.trim().isEmpty ? null : _render(sp, useContext: true);
    }
  }

  /// 去掉含 {content} 的行,{title} 按设置替换,折叠连续空行
  String _stripContentLines(String tpl) {
    final title = _settings.includeTitle ? widget.docTitle : '';
    final out = <String>[];
    for (final l in tpl.split('\n')) {
      if (l.contains('{content}')) continue;
      final t = l.replaceAll('{title}', title);
      if (t.trim().isEmpty && out.isNotEmpty && out.last.trim().isEmpty) continue;
      out.add(t);
    }
    return out.join('\n').trim();
  }

  /// 功能的用户消息(按上下文模式)
  String _featureUserContent(AiFeatureConfig f) {
    final tpl = f.userPromptTemplate.trim();
    switch (_effectiveContextMode(f)) {
      case 'none':
        return tpl.replaceAll('{title}', '').replaceAll('{content}', '');
      case 'tool':
        final base = _stripContentLines(tpl);
        return tpl.contains('{content}')
            ? '$base\n\n请先调用 read_document 工具读取文档,再完成任务。'
            : base;
      default:
        return _render(tpl, useContext: true);
    }
  }

  String _featureBubbleLabel(AiFeatureConfig f) {
    if (widget.isSelection) {
      final snippet = widget.articleText.trim().replaceAll(RegExp(r'\s+'), ' ');
      final short = snippet.length > 120 ? '${snippet.substring(0, 120)}…' : snippet;
      return short.isEmpty ? f.name : '${f.name}\n「$short」';
    }
    final title = widget.docTitle.trim();
    return title.isEmpty ? f.name : '${f.name} · $title';
  }

  void _runFeature(AiFeatureConfig f) {
    if (_generating) return;
    final provider = _resolveSessionProvider(f);
    if (provider == null || !provider.enabled) {
      _snack('「${f.name}」没有可用供应商,请到 AI 设置中检查');
      return;
    }
    final tpl = f.userPromptTemplate.trim();
    if (tpl.isEmpty) {
      _snack('「${f.name}」未配置提示词模板');
      return;
    }
    final content = _featureUserContent(f);
    final mode = _effectiveContextMode(f);
    _sendTurn(
      _TurnRequest(
        provider: provider,
        model: f.model.trim().isNotEmpty ? f.model.trim() : null,
        system: _systemFor(f),
        useTools: mode == 'tool' && widget.articleText.isNotEmpty,
        messages: [AiMessage(role: 'user', content: content)],
      ),
      userDisplay: _featureBubbleLabel(f),
      userText: content,
    );
  }

  void _sendChat([String? preset]) {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || _generating) return;
    final cap = _settings.chatCapability();
    if (cap == null) {
      _snack('请先在 AI 设置中配置并启用供应商');
      return;
    }
    final provider = _resolveSessionProvider(cap.feature) ?? cap.provider;
    if (preset == null) _input.clear();
    // 历史:只保留最近 20 条,控制 token
    final history = <AiMessage>[];
    for (final m in _msgs) {
      if (m.error || m.text.trim().isEmpty) continue;
      history.add(AiMessage(role: m.role, content: m.text));
    }
    if (history.length > 20) history.removeRange(0, history.length - 20);
    final mode = _effectiveContextMode(cap.feature);
    _sendTurn(
      _TurnRequest(
        provider: provider,
        model: cap.feature.model.trim().isNotEmpty ? cap.feature.model.trim() : null,
        system: _systemFor(cap.feature),
        useTools: mode == 'tool' && widget.articleText.isNotEmpty,
        messages: [...history, AiMessage(role: 'user', content: text)],
      ),
      userDisplay: text,
      userText: text,
    );
  }

  void _sendTurn(_TurnRequest req, {required String userDisplay, required String userText}) {
    _msgs.add(_Msg(role: 'user', display: userDisplay, text: userText));
    _beginAssistant(req);
  }

  /// 重新生成:去掉最后一条回复,按原参数重放
  void _regenerate(int index) {
    if (_generating || index <= 0) return;
    final m = _msgs[index];
    if (m.req == null) {
      _snack('该回复不支持重新生成');
      return;
    }
    setState(() => _msgs.removeRange(index, _msgs.length));
    _beginAssistant(m.req!);
  }

  void _beginAssistant(_TurnRequest req) {
    final assistant = _Msg(role: 'assistant', display: '', streaming: true, req: req);
    _msgs.add(assistant);
    _generating = true;
    _stickBottom = true;
    setState(() {});
    _scrollToBottom();

    // 节流刷新:delta 只写缓冲,定时统一 setState
    final buf = StringBuffer();
    final rbuf = StringBuffer();
    _activeAssistant = assistant;
    _activeBuf = buf;
    _activeRbuf = rbuf;
    _flushTimer?.cancel();
    _flushTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (buf.isEmpty && rbuf.isEmpty) return;
      if (rbuf.isNotEmpty) {
        assistant.reasoning += rbuf.toString();
        rbuf.clear();
        // 思考阶段自动展开思考块(若用户未手动操作)
        if (!assistant.reasoningUserToggled && assistant.text.isEmpty) {
          assistant.reasoningOpen = true;
        }
      }
      if (buf.isNotEmpty) {
        final firstText = assistant.text.isEmpty;
        assistant.text += buf.toString();
        buf.clear();
        // 开始输出正文后自动收起思考块(若用户未手动操作)
        if (firstText && !assistant.reasoningUserToggled && assistant.reasoning.isNotEmpty) {
          assistant.reasoningOpen = false;
        }
      }
      setState(() {});
      _scrollToBottom();
    });

    final gen = ++_genCount;
    final token = CancelToken();
    _cancelToken = token;

    if (req.useTools) {
      // 工具模式:agent 循环(模型调用 read_document 读文档 → 回传 → 继续)
      () async {
        try {
          await AiService.instance.chatWithTools(
            req.provider,
            messages: req.messages,
            system: req.system,
            model: req.model,
            toolHandler: (call) async {
              final r = await _handleTool(call);
              if (gen == _genCount && mounted) {
                setState(() => assistant.notes.add(_toolNote(call, r)));
              }
              return r;
            },
            onDelta: buf.write,
            onReasoning: rbuf.write,
            cancel: token,
          );
          if (gen != _genCount) return;
          _finishGeneration(assistant, buf, rbuf: rbuf);
        } on AiCancelled {
          if (gen != _genCount) return;
          _finishGeneration(assistant, buf, rbuf: rbuf, stopped: true);
        } on AiException catch (e) {
          if (gen != _genCount) return;
          _finishGeneration(assistant, buf, rbuf: rbuf, errorText: e.message);
        } catch (e) {
          if (gen != _genCount) return;
          _finishGeneration(assistant, buf, rbuf: rbuf, errorText: '请求失败: $e');
        }
      }();
    } else {
      _sub?.cancel();
      _sub = AiService.instance
          .streamEvents(
            req.provider,
            messages: req.messages,
            system: req.system,
            model: req.model,
            cancel: token,
          )
          .listen(
        (ev) {
          switch (ev) {
            case AiTextEvent(:final text):
              buf.write(text);
            case AiReasoningEvent(:final text):
              rbuf.write(text);
            default:
              break;
          }
        },
        onError: (Object e) {
          if (gen != _genCount) return;
          _finishGeneration(assistant, buf,
              rbuf: rbuf, errorText: e is AiException ? e.message : '请求失败: $e');
        },
        onDone: () {
          if (gen != _genCount) return;
          _finishGeneration(assistant, buf, rbuf: rbuf);
        },
        cancelOnError: true,
      );
    }
  }

  /// 执行 read_document:按 offset/length 切片返回
  Future<String> _handleTool(AiToolCall call) async {
    if (call.name != 'read_document') {
      return jsonEncode({'error': '未知工具: ${call.name}'});
    }
    Map<String, dynamic> args = {};
    try {
      final v = jsonDecode(call.arguments.isEmpty ? '{}' : call.arguments);
      if (v is Map<String, dynamic>) args = v;
    } catch (_) {}
    final full = widget.articleText;
    final total = full.length;
    if (total == 0) return jsonEncode({'total': 0, 'content': '', 'hasMore': false});
    final off = ((args['offset'] as num?)?.toInt() ?? 0).clamp(0, math.max(0, total - 1)).toInt();
    final len = ((args['length'] as num?)?.toInt() ?? 4000).clamp(200, 12000).toInt();
    final end = math.min(off + len, total);
    return jsonEncode({
      'total': total,
      'offset': off,
      'end': end,
      'hasMore': end < total,
      'content': full.substring(off, end),
    });
  }

  String _toolNote(AiToolCall call, String result) {
    try {
      final r = jsonDecode(result);
      if (r is Map<String, dynamic> && r['total'] is num) {
        final total = (r['total'] as num).toInt();
        final off = (r['offset'] as num?)?.toInt() ?? 0;
        final end = (r['end'] as num?)?.toInt() ?? 0;
        return '读取文档 ${off + 1}–$end / $total 字';
      }
    } catch (_) {}
    return '调用工具 ${call.name}';
  }

  void _finishGeneration(_Msg assistant, StringBuffer buf,
      {StringBuffer? rbuf, String? errorText, bool stopped = false}) {
    _flushTimer?.cancel();
    if (rbuf != null && rbuf.isNotEmpty) {
      assistant.reasoning += rbuf.toString();
      rbuf.clear();
    }
    if (buf.isNotEmpty) {
      assistant.text += buf.toString();
      buf.clear();
    }
    if (!assistant.reasoningUserToggled && assistant.reasoning.isNotEmpty && assistant.text.isNotEmpty) {
      assistant.reasoningOpen = false;
    }
    assistant.streaming = false;
    if (errorText != null) {
      assistant.error = true;
      if (assistant.text.isEmpty) assistant.text = errorText;
      // 出错信息完整展示
      _snack(errorText);
    } else if (stopped && assistant.text.isEmpty) {
      assistant.text = '(已停止)';
    }
    _generating = false;
    _sub = null;
    _cancelToken = null;
    _activeAssistant = null;
    _activeBuf = null;
    _activeRbuf = null;
    if (mounted) setState(() {});
    _scrollToBottom();
  }

  void _stop() {
    if (!_generating) return;
    _genCount++;
    _sub?.cancel();
    _sub = null;
    _cancelToken?.cancel();
    _cancelToken = null;
    _flushTimer?.cancel();
    final active = _activeAssistant;
    if (active != null) {
      if (_activeRbuf != null && _activeRbuf!.isNotEmpty) {
        active.reasoning += _activeRbuf!.toString();
        _activeRbuf!.clear();
      }
      if (_activeBuf != null && _activeBuf!.isNotEmpty) {
        active.text += _activeBuf!.toString();
        _activeBuf!.clear();
      }
    }
    _activeAssistant = null;
    _activeBuf = null;
    _activeRbuf = null;
    for (final m in _msgs) {
      if (m.streaming) {
        m.streaming = false;
        if (m.text.isEmpty) m.text = '(已停止)';
      }
    }
    _generating = false;
    setState(() {});
  }

  void _clear() {
    if (_generating) _stop();
    setState(_msgs.clear);
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    _snack('已复制');
  }

  // ── UI ──

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final glass = context.liquidGlass.enabled;
    final fg = glass ? cs.onSurface : widget.fg;
    final sub = glass ? cs.onSurfaceVariant : fg.withValues(alpha: 0.6);
    final cap = _settings.chatCapability();
    final activeProvider =
        cap == null ? null : (_resolveSessionProvider(cap.feature) ?? cap.provider);
    final effMode = cap == null ? null : _effectiveContextMode(cap.feature);
    final modeLabel = effMode == null
        ? ''
        : effMode == 'tool'
            ? '工具读取'
            : effMode == 'none'
                ? '不带正文'
                : (widget.isSelection ? '选段直注' : '注入正文');
    final canSwitchProvider = _usableProviders.length >= 2;

    return Scaffold(
      backgroundColor: glass ? Colors.transparent : widget.bg,
      appBar: AppGlassAppBar(
        backgroundColor: glass ? Colors.transparent : widget.bg,
        foregroundColor: fg,
        elevation: 0,
        title: GestureDetector(
          onTap: canSwitchProvider ? _pickSessionProvider : null,
          behavior: HitTestBehavior.opaque,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'AI 阅读助手',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  if (canSwitchProvider) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.unfold_more_rounded, size: 16, color: sub),
                  ],
                ],
              ),
              Text(
                activeProvider == null
                    ? widget.docTitle
                    : '${activeProvider.name} · $modeLabel',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: sub),
              ),
            ],
          ),
        ),
        actions: [
          if (_msgs.isNotEmpty)
            AppGlassIconButton(
              icon: const Icon(Icons.delete_sweep_outlined, size: 20),
              tooltip: '清空对话',
              onPressed: _clear,
            ),
          AppGlassIconButton(
            icon: const Icon(Icons.tune_rounded, size: 20),
            tooltip: 'AI 设置',
            onPressed: _openSettings,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          if (!glass)
            Divider(
              height: 0.5,
              thickness: 0.5,
              color: widget.border,
            ),
          Expanded(
            child: _msgs.isEmpty
                ? _buildEmpty(context, fg, sub, modeLabel)
                : _buildList(context, fg, sub),
          ),
          _buildBottomComposer(context, cap != null, fg, sub),
        ],
      ),
    );
  }

  Widget _buildEmpty(
    BuildContext context,
    Color fg,
    Color sub,
    String modeLabel,
  ) {
    final cs = Theme.of(context).colorScheme;
    final cap = _settings.chatCapability();
    final activeProvider =
        cap == null ? null : (_resolveSessionProvider(cap.feature) ?? cap.provider);
    final feats = _quickFeatures;
    const starterPrompts = [
      '用三句话概括这篇文档的核心设定',
      '这篇文档有哪些关键伏笔或隐含信息？',
      '解释文中的收容等级与特殊术语',
    ];

    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: HigContentContainer(
          maxWidth: 560,
          child: GlassCard(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    size: 28,
                    color: cs.primary,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  widget.docTitle.trim().isEmpty
                      ? 'SCP 文档阅读助手'
                      : widget.docTitle.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  activeProvider == null
                      ? '尚未配置可用模型供应商'
                      : '${activeProvider.name} · ${activeProvider.model.trim()}${modeLabel.isNotEmpty ? ' · $modeLabel' : ''}',
                  style: TextStyle(color: sub, fontSize: 12.5),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                if (activeProvider == null)
                  AppGlassFilledButton(
                    icon: Icons.tune_rounded,
                    label: '前往 AI 设置',
                    onPressed: _openSettings,
                  )
                else ...[
                  if (feats.isNotEmpty) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final f in feats)
                          AppGlassActionChip(
                            avatar: Icon(
                              Icons.auto_fix_high_rounded,
                              size: 15,
                              color: cs.primary,
                            ),
                            label: Text(
                              f.name,
                              style: TextStyle(fontSize: 13, color: fg),
                            ),
                            onPressed: _generating ? null : () => _runFeature(f),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final q in starterPrompts)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: _generating ? null : () => _sendChat(q),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest
                                    .withValues(alpha: 0.4),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: cs.outlineVariant.withValues(alpha: 0.45),
                                  width: 0.5,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      q,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: fg.withValues(alpha: 0.88),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.north_east_rounded,
                                    size: 15,
                                    color: sub,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, Color fg, Color sub) {
    final marginH = context.higHorizontalMargin;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView.builder(
          controller: _scroll,
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(marginH, 12, marginH, 14),
          itemCount: _msgs.length,
          itemBuilder: (ctx, i) {
            final m = _msgs[i];
            if (m.role == 'user') return _userBubble(ctx, m, fg);
            return _assistantBubble(ctx, m, fg, sub, i);
          },
        ),
      ),
    );
  }

  Widget _userBubble(BuildContext context, _Msg m, Color fg) {
    final cs = Theme.of(context).colorScheme;
    final glass = context.liquidGlass.enabled;
    final maxBubbleW = math.min(MediaQuery.sizeOf(context).width * 0.78, 480.0);

    final textWidget = SelectableText(
      m.display,
      style: TextStyle(
        color: glass ? cs.onSurface : fg,
        fontSize: 14.5,
        height: 1.55,
      ),
    );

    final bubble = glass
        ? GlassSurface(
            style: GlassSurfaceStyle.liquid,
            radius: 18,
            tintColor: cs.primary,
            tintAmount: 0.16,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: textWidget,
          )
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: cs.primary.withValues(alpha: 0.2),
                width: 0.5,
              ),
            ),
            child: textWidget,
          );

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 10, left: 36),
      child: Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxBubbleW),
          child: bubble,
        ),
      ),
    );
  }

  Widget _assistantBubble(
    BuildContext context,
    _Msg m,
    Color fg,
    Color sub,
    int index,
  ) {
    final cs = Theme.of(context).colorScheme;
    final glass = context.liquidGlass.enabled;
    final String body;
    if (m.streaming) {
      body = (m.text.isEmpty && m.reasoning.isNotEmpty) ? '' : '${m.text}▌';
    } else {
      body = m.text.isEmpty ? '…' : m.text;
    }
    final isLast = index == _msgs.length - 1;

    final inner = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.auto_awesome_rounded,
              size: 14,
              color: m.error ? cs.error : cs.primary,
            ),
            const SizedBox(width: 6),
            Text(
              m.streaming ? 'AI 正在回复…' : 'AI 助手',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: m.error ? cs.error : sub,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (m.notes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final n in m.notes)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.description_outlined,
                          size: 12,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          n,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: cs.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (m.reasoning.isNotEmpty) _reasoningBlock(context, m, fg, sub),
        if (body.isNotEmpty)
          SelectionArea(
            child: MarkdownBody(
              data: body,
              styleSheet: _mdStyle(m.error ? cs.error : fg, sub),
              onTapLink: (_, href, __) async {
                if (href == null || href.trim().isEmpty) return;
                final uri = Uri.tryParse(href.trim());
                if (uri != null && await canLaunchUrl(uri)) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                } else {
                  _snack('无法打开链接');
                }
              },
            ),
          ),
        if (!m.streaming && m.text.isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _actionPill(
                icon: Icons.copy_rounded,
                label: '复制',
                color: sub,
                onTap: () => _copy(m.text),
              ),
              if (isLast && !_generating && m.req != null) ...[
                const SizedBox(width: 6),
                _actionPill(
                  icon: Icons.refresh_rounded,
                  label: '重新生成',
                  color: sub,
                  onTap: () => _regenerate(index),
                ),
              ],
            ],
          ),
        ],
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 12, right: 16),
      child: glass
          ? GlassCard(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: inner,
            )
          : Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: BoxDecoration(
                color: widget.dark
                    ? Colors.white.withValues(alpha: 0.05)
                    : cs.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: widget.border.withValues(alpha: 0.7),
                  width: 0.5,
                ),
              ),
              child: inner,
            ),
    );
  }

  Widget _actionPill({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: color),
            ),
          ],
        ),
      ),
    );
  }

  /// 助手回复的 Markdown 样式：正文跟随当前主题前景色，链接按深浅主题取色
  MarkdownStyleSheet _mdStyle(Color fg, Color sub) {
    final link = widget.dark ? const Color(0xFF66B3FF) : const Color(0xFF1565C0);
    return MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
      p: TextStyle(color: fg, fontSize: 14.5, height: 1.68),
      listBullet: TextStyle(color: fg, fontSize: 14.5, height: 1.68),
      h1: TextStyle(
        color: fg,
        fontSize: 18,
        height: 1.4,
        fontWeight: FontWeight.w700,
      ),
      h2: TextStyle(
        color: fg,
        fontSize: 16.5,
        height: 1.45,
        fontWeight: FontWeight.w700,
      ),
      h3: TextStyle(
        color: fg,
        fontSize: 15.5,
        height: 1.5,
        fontWeight: FontWeight.w600,
      ),
      h4: TextStyle(
        color: fg,
        fontSize: 14.5,
        height: 1.5,
        fontWeight: FontWeight.w600,
      ),
      h5: TextStyle(
        color: fg,
        fontSize: 14,
        height: 1.5,
        fontWeight: FontWeight.w600,
      ),
      h6: TextStyle(
        color: fg,
        fontSize: 13.5,
        height: 1.5,
        fontWeight: FontWeight.w600,
      ),
      strong: TextStyle(color: fg, fontWeight: FontWeight.w700),
      em: TextStyle(color: fg, fontStyle: FontStyle.italic),
      del: TextStyle(color: sub, decoration: TextDecoration.lineThrough),
      blockquote: TextStyle(color: sub, fontSize: 14, height: 1.6),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: fg.withValues(alpha: 0.35), width: 3),
        ),
        color: fg.withValues(alpha: 0.05),
      ),
      code: TextStyle(
        color: fg,
        fontSize: 13,
        backgroundColor: fg.withValues(alpha: 0.08),
      ),
      codeblockDecoration: BoxDecoration(
        color: fg.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: fg.withValues(alpha: 0.12)),
      ),
      codeblockPadding: const EdgeInsets.all(10),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: fg.withValues(alpha: 0.2))),
      ),
      a: TextStyle(color: link, decoration: TextDecoration.underline),
      tableHead: TextStyle(
        color: fg,
        fontWeight: FontWeight.w600,
        fontSize: 13.5,
      ),
      tableBody: TextStyle(color: fg, fontSize: 13.5),
      tableBorder: TableBorder.all(color: fg.withValues(alpha: 0.25)),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    );
  }

  /// 思考过程：流式时自动展开，出正文后折叠成一行，点击可展开/收起
  Widget _reasoningBlock(BuildContext context, _Msg m, Color fg, Color sub) {
    final thinking = m.streaming && m.text.isEmpty;
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() {
            m.reasoningUserToggled = true;
            m.reasoningOpen = !m.reasoningOpen;
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.psychology_alt_outlined, size: 14, color: sub),
                const SizedBox(width: 5),
                Text(
                  thinking
                      ? (m.reasoningOpen ? '深度思考中…（点击收起）' : '深度思考中…')
                      : (m.reasoningOpen
                          ? '收起思考过程'
                          : '思考过程（${m.reasoning.length} 字）'),
                  style: TextStyle(fontSize: 12, color: sub),
                ),
                AnimatedRotation(
                  turns: m.reasoningOpen ? 0.5 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(Icons.keyboard_arrow_down, size: 16, color: sub),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeInOutCubic,
          alignment: Alignment.topCenter,
          child: m.reasoningOpen
              ? Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 4, bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.45),
                      width: 0.5,
                    ),
                  ),
                  child: SelectableText(
                    thinking ? '${m.reasoning}▌' : m.reasoning,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.55,
                      color: sub,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity, height: 4),
        ),
      ],
    );
  }

  Widget _buildBottomComposer(
    BuildContext context,
    bool chatEnabled,
    Color fg,
    Color sub,
  ) {
    final glass = context.liquidGlass.enabled;
    final feats = _quickFeatures;
    final marginH = context.higHorizontalMargin;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (feats.isNotEmpty)
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: marginH),
              itemCount: feats.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final f = feats[i];
                return Center(
                  child: AppGlassActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      f.name,
                      style: TextStyle(fontSize: 12.5, color: fg),
                    ),
                    onPressed: _generating ? null : () => _runFeature(f),
                  ),
                );
              },
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(marginH, 6, marginH, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: AppGlassTextField(
                  controller: _input,
                  focusNode: _inputFocus,
                  enabled: chatEnabled,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendChat(),
                  style: TextStyle(color: fg, fontSize: 14.5),
                  cursorColor: fg,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: chatEnabled
                        ? (_generating ? '正在生成，点击右侧可停止…' : '向 AI 提问…')
                        : '自由对话未启用（请在 AI 设置中配置供应商）',
                    hintStyle: TextStyle(color: sub, fontSize: 13.5),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _input,
                builder: (ctx, v, _) {
                  final active =
                      _generating || (chatEnabled && v.text.trim().isNotEmpty);
                  return AppGlassFilledButton(
                    label: '',
                    icon: _generating
                        ? Icons.stop_rounded
                        : Icons.arrow_upward_rounded,
                    width: 44,
                    height: 44,
                    onPressed: active ? (_generating ? _stop : _sendChat) : null,
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );

    final constrained = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: content,
      ),
    );

    if (glass) {
      return SafeArea(top: false, child: constrained);
    }

    return Container(
      decoration: BoxDecoration(
        color: widget.bg,
        border: Border(
          top: BorderSide(
            color: widget.border.withValues(alpha: 0.7),
            width: 0.5,
          ),
        ),
      ),
      child: SafeArea(top: false, child: constrained),
    );
  }
}
