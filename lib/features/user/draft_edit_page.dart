import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/services/database_helper.dart';
import '../../core/models/draft_model.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';

/// SCP Wikidot 常用创作模板
class ScpDraftTemplate {
  const ScpDraftTemplate({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.icon,
    required this.title,
    required this.content,
  });

  final String id;
  final String name;
  final String subtitle;
  final IconData icon;
  final String title;
  final String content;

  static const List<ScpDraftTemplate> presets = [
    ScpDraftTemplate(
      id: 'scp',
      name: '标准 SCP 项目档案',
      subtitle: '编号、等级、特殊收容措施、描述与附录',
      icon: Icons.description_outlined,
      title: 'SCP-CN-XXXX - 项目代号',
      content: '''**项目编号：** SCP-CN-XXXX

**项目等级：** Euclid

**特殊收容措施：** SCP-CN-XXXX 应被收容于 Site-CN-XX 的标准异常收容间内。未经 3 级及以上权限人员批准，禁止任何非授权接触。

**描述：** SCP-CN-XXXX 是一种……

**附录 XXXX.1：** 发现记录
> 在 202█ 年 █ 月 █ 日，基金会外勤特工在……''',
    ),
    ScpDraftTemplate(
      id: 'interview',
      name: '采访记录',
      subtitle: '标准基金会采访头部、对话引用与结语',
      icon: Icons.record_voice_over_outlined,
      title: '采访记录 XXXX-A',
      content: '''> **受访者：** [受访者姓名/编号]
> **采访者：** [研究员姓名]
> **前言：** 本次采访于 202█ 年 █ 月 █ 日在 Site-CN-XX 进行。
>
> **<记录开始>**
>
> **[研究员]：** 你好，请描述一下当时的情况。
>
> **[受访者]：** ……
>
> **<记录结束>**
>
> **结语：** 采访结束后，受访者接受了标准心理评估。''',
    ),
    ScpDraftTemplate(
      id: 'experiment',
      name: '实验记录',
      subtitle: '含折叠块的实验对象、过程与结果记录',
      icon: Icons.science_outlined,
      title: '实验记录 XXXX-01',
      content: '''[[collapsible show="+ 打开实验记录 XXXX-01" hide="- 收起实验记录"]]
**日期：** 202█/██/██
**实验负责：** Dr. ████
**实验对象：** D-████

**过程：** 指示对象进入测试室并与项目互动。

**结果：** ……

**笔记：** //后续实验需要进一步提高安全等级。//
[[/collapsible]]''',
    ),
    ScpDraftTemplate(
      id: 'incident',
      name: '事故报告',
      subtitle: '事故编号、经过、伤亡与后续处理措施',
      icon: Icons.warning_amber_rounded,
      title: '事故报告 XXXX-Alpha',
      content: '''+ 事故报告 XXXX-Alpha

**发生时间：** 202█ 年 █ 月 █ 日 ██:██
**涉及设施：** Site-CN-██
**涉事人员：** 机动特遣队 ████

----

**事件经过：**
在例行收容检查期间，收容单元内部监测读数突然异常升高……

**后续处理：**
1. 已对相关目击者实施 B 级记忆删除。
2. 收容措施已修订并提交站点主管审批。''',
    ),
  ];
}

/// 草稿编辑页：支持 SCP 模板、Wikidot 快捷语法工具栏、撤销/重做与实时预览
class DraftEditPage extends StatefulWidget {
  final DraftModel? draft;
  final ScpDraftTemplate? initialTemplate;
  final VoidCallback? onSaved;

  const DraftEditPage({
    super.key,
    this.draft,
    this.initialTemplate,
    this.onSaved,
  });

  @override
  State<DraftEditPage> createState() => _DraftEditPageState();
}

class _DraftEditPageState extends State<DraftEditPage> {
  late final TextEditingController _titleController;
  late final TextEditingController _contentController;
  final FocusNode _contentFocus = FocusNode();

  late int _draftId;
  bool _dirty = false;
  bool _saving = false;
  bool _previewMode = false;
  DateTime? _lastSavedAt;

  // 撤销 / 重做历史栈（保存正文快照）
  final List<String> _undoStack = [];
  final List<String> _redoStack = [];
  String _lastSnapshot = '';
  bool _applyingHistory = false;
  Timer? _snapshotDebounce;

  @override
  void initState() {
    super.initState();
    _draftId = widget.draft?.draftId ?? DateTime.now().millisecondsSinceEpoch;
    final initTitle = widget.draft?.title ?? widget.initialTemplate?.title ?? '';
    final initContent =
        widget.draft?.content ?? widget.initialTemplate?.content ?? '';

    _titleController = TextEditingController(text: initTitle);
    _contentController = TextEditingController(text: initContent);
    _lastSnapshot = initContent;
    if (widget.draft != null) {
      _lastSavedAt = DateTime.fromMillisecondsSinceEpoch(
        widget.draft!.lastModifyTime,
      );
    } else if (widget.initialTemplate != null) {
      _dirty = true;
    }

    _titleController.addListener(_onTitleChanged);
    _contentController.addListener(_onContentChanged);
  }

  void _onTitleChanged() {
    if (!_dirty) {
      setState(() => _dirty = true);
    }
  }

  void _onContentChanged() {
    if (!_applyingHistory) {
      _snapshotDebounce?.cancel();
      _snapshotDebounce = Timer(const Duration(milliseconds: 550), () {
        if (!mounted) return;
        final cur = _contentController.text;
        if (cur != _lastSnapshot) {
          _pushUndo(_lastSnapshot);
          _lastSnapshot = cur;
          _redoStack.clear();
          setState(() {});
        }
      });
    }
    setState(() => _dirty = true);
  }

  void _pushUndo(String text) {
    _undoStack.add(text);
    if (_undoStack.length > 60) {
      _undoStack.removeAt(0);
    }
  }

  void _commitSnapshotBeforeMutation() {
    _snapshotDebounce?.cancel();
    final cur = _contentController.text;
    if (cur != _lastSnapshot) {
      _pushUndo(_lastSnapshot);
      _lastSnapshot = cur;
    } else if (_undoStack.isEmpty || _undoStack.last != cur) {
      _pushUndo(cur);
    }
    _redoStack.clear();
  }

  void _undo() {
    _snapshotDebounce?.cancel();
    final cur = _contentController.text;
    if (cur != _lastSnapshot) {
      _pushUndo(_lastSnapshot);
      _lastSnapshot = cur;
    }
    if (_undoStack.isEmpty) return;
    final prev = _undoStack.removeLast();
    _redoStack.add(cur);
    _applyingHistory = true;
    _contentController.value = TextEditingValue(
      text: prev,
      selection: TextSelection.collapsed(offset: prev.length),
    );
    _lastSnapshot = prev;
    _applyingHistory = false;
    setState(() => _dirty = true);
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _snapshotDebounce?.cancel();
    final cur = _contentController.text;
    final next = _redoStack.removeLast();
    _pushUndo(cur);
    _applyingHistory = true;
    _contentController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _lastSnapshot = next;
    _applyingHistory = false;
    setState(() => _dirty = true);
  }

  @override
  void dispose() {
    _snapshotDebounce?.cancel();
    _titleController.dispose();
    _contentController.dispose();
    _contentFocus.dispose();
    super.dispose();
  }

  Future<bool> _saveDraft({bool showSnack = true}) async {
    final title = _titleController.text.trim();
    final content = _contentController.text;
    if (title.isEmpty && content.trim().isEmpty) {
      if (showSnack && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('标题和内容均为空，未保存')),
        );
      }
      return false;
    }
    setState(() => _saving = true);
    final now = DateTime.now();
    final draft = DraftModel(
      draftId: _draftId,
      lastModifyTime: now.millisecondsSinceEpoch,
      title: title.isEmpty ? '无标题草稿' : title,
      content: content,
    );
    await DatabaseHelper.saveDraft(draft);
    widget.onSaved?.call();
    if (!mounted) return true;
    setState(() {
      _saving = false;
      _dirty = false;
      _lastSavedAt = now;
    });
    if (showSnack) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('草稿已保存'),
          duration: Duration(milliseconds: 1200),
        ),
      );
    }
    return true;
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('尚未保存更改'),
        content: const Text('是否保存当前草稿再离开？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: Text(
              '不保存',
              style: TextStyle(color: Theme.of(ctx).colorScheme.error),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('继续编辑'),
          ),
          AppGlassFilledButton(
            label: '保存并退出',
            height: 40,
            onPressed: () => Navigator.pop(ctx, 'save'),
          ),
        ],
      ),
    );
    if (action == 'save') {
      await _saveDraft(showSnack: false);
      return true;
    }
    return action == 'discard';
  }

  /// 在光标或选区处插入 Wikidot 语法
  void _insertMarkup(
    String prefix, [
    String suffix = '',
    String placeholder = '',
    bool newLine = false,
  ]) {
    _commitSnapshotBeforeMutation();
    final value = _contentController.value;
    final text = value.text;
    final sel = value.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final selected = start < end ? text.substring(start, end) : '';

    final leadingBreak =
        newLine && start > 0 && !text.substring(0, start).endsWith('\n')
            ? '\n'
            : '';
    final middle = selected.isNotEmpty ? selected : placeholder;
    final inserted = '$leadingBreak$prefix$middle$suffix';
    final nextText = text.replaceRange(start, end, inserted);

    final cursorStart = start + leadingBreak.length + prefix.length;
    final nextSelection = selected.isNotEmpty
        ? TextSelection.collapsed(offset: start + inserted.length)
        : TextSelection(
            baseOffset: cursorStart,
            extentOffset: cursorStart + placeholder.length,
          );

    _applyingHistory = true;
    _contentController.value = TextEditingValue(
      text: nextText,
      selection: nextSelection,
    );
    _lastSnapshot = nextText;
    _applyingHistory = false;
    setState(() => _dirty = true);
    _contentFocus.requestFocus();
  }

  Future<void> _showTemplateSheet() async {
    final picked = await showAppGlassBottomSheet<ScpDraftTemplate>(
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
                        '插入 SCP 模板',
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
                const SizedBox(height: 6),
                Text(
                  '选择后将追加至当前正文末尾（若正文为空则同时填入建议标题）',
                  style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                HigGroupedSection(
                  dividerIndent: 52,
                  children: [
                    for (final tpl in ScpDraftTemplate.presets)
                      AppGlassListTile(
                        leading: Icon(tpl.icon, color: cs.primary),
                        title: Text(
                          tpl.name,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        subtitle: Text(
                          tpl.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Icon(
                          Icons.add_circle_outline,
                          size: 20,
                          color: cs.primary,
                        ),
                        onTap: () => Navigator.pop(ctx, tpl),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    _commitSnapshotBeforeMutation();
    final cur = _contentController.text;
    final emptyContent = cur.trim().isEmpty;
    if (emptyContent && _titleController.text.trim().isEmpty) {
      _titleController.text = picked.title;
    }
    final nextText =
        emptyContent ? picked.content : '${cur.trimRight()}\n\n${picked.content}';
    _applyingHistory = true;
    _contentController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    _lastSnapshot = nextText;
    _applyingHistory = false;
    setState(() {
      _dirty = true;
      _previewMode = false;
    });
  }

  void _copyFullText() {
    final title = _titleController.text.trim();
    final body = _contentController.text;
    final combined = title.isEmpty ? body : '$title\n\n$body';
    Clipboard.setData(ClipboardData(text: combined));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制草稿全文到剪贴板'),
        duration: Duration(milliseconds: 1400),
      ),
    );
  }

  Future<void> _showStatsDialog() async {
    final text = _contentController.text;
    final charsNoSpace = text.replaceAll(RegExp(r'\s+'), '').length;
    final totalChars = text.length;
    final lines = text.isEmpty ? 0 : text.split('\n').length;
    final paragraphs = text
        .split(RegExp(r'\n\s*\n'))
        .where((p) => p.trim().isNotEmpty)
        .length;
    final readMin = (charsNoSpace / 400).ceil().clamp(1, 999);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('草稿统计'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _statRow('有效字数（不含空白）', '$charsNoSpace 字'),
            _statRow('总字符数', '$totalChars 字符'),
            _statRow('行数 / 段落数', '$lines 行 · $paragraphs 段'),
            _statRow('预计阅读时长', charsNoSpace == 0 ? '0 分钟' : '约 $readMin 分钟'),
          ],
        ),
        actions: [
          AppGlassFilledButton(
            label: '好的',
            height: 40,
            onPressed: () => Navigator.pop(ctx),
          ),
        ],
      ),
    );
  }

  Widget _statRow(String k, String v) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(k, style: TextStyle(fontSize: 13.5, color: cs.onSurfaceVariant)),
          ),
          Text(v, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Future<void> _clearContent() async {
    if (_contentController.text.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('清空正文'),
        content: const Text('确定清空当前正文内容吗？你可以通过撤销恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          AppGlassFilledButton(
            label: '清空',
            height: 40,
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      _commitSnapshotBeforeMutation();
      _applyingHistory = true;
      _contentController.clear();
      _lastSnapshot = '';
      _applyingHistory = false;
      setState(() => _dirty = true);
    }
  }

  void _onMenuSelected(String value) {
    switch (value) {
      case 'template':
        _showTemplateSheet();
        break;
      case 'copy':
        _copyFullText();
        break;
      case 'stats':
        _showStatsDialog();
        break;
      case 'clear':
        _clearContent();
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final glass = context.liquidGlass.enabled;
    final text = _contentController.text;
    final wordCount = text.replaceAll(RegExp(r'\s+'), '').length;
    final lineCount = text.isEmpty ? 0 : text.split('\n').length;
    final canUndo = _undoStack.isNotEmpty || text != _lastSnapshot;
    final canRedo = _redoStack.isNotEmpty;

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await _confirmLeave();
        if (leave && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        backgroundColor: glass
            ? Colors.transparent
            : HIG.groupedBg(theme.brightness),
        appBar: AppGlassAppBar(
          title: Text(_previewMode ? '预览草稿' : '编辑草稿'),
          actions: [
            if (!_previewMode) ...[
              AppGlassIconButton(
                icon: const Icon(Icons.undo_rounded, size: 20),
                tooltip: '撤销',
                onPressed: canUndo ? _undo : null,
              ),
              AppGlassIconButton(
                icon: const Icon(Icons.redo_rounded, size: 20),
                tooltip: '重做',
                onPressed: canRedo ? _redo : null,
              ),
            ],
            AppGlassIconButton(
              icon: Icon(
                _previewMode
                    ? Icons.edit_outlined
                    : Icons.visibility_outlined,
                size: 20,
              ),
              tooltip: _previewMode ? '返回编辑' : 'Wikidot 预览',
              onPressed: () {
                if (!_previewMode) {
                  FocusScope.of(context).unfocus();
                }
                setState(() => _previewMode = !_previewMode);
              },
            ),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Center(
                child: AppGlassFilledButton(
                  onPressed: _dirty && !_saving ? () => _saveDraft() : null,
                  height: 34,
                  iconWidget: _saving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: AppGlassCircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  label: _dirty ? '保存' : '已保存',
                ),
              ),
            ),
            AppGlassMenuButton(
              icon: Icons.more_horiz_rounded,
              tooltip: '更多操作',
              onSelected: _onMenuSelected,
              entries: const [
                AppGlassMenuEntry(
                  'template',
                  '插入 SCP 模板',
                  icon: Icons.auto_awesome_mosaic_outlined,
                ),
                AppGlassMenuEntry(
                  'copy',
                  '复制全文',
                  icon: Icons.copy_rounded,
                ),
                AppGlassMenuEntry(
                  'stats',
                  '字数统计',
                  icon: Icons.analytics_outlined,
                ),
                AppGlassMenuEntry.divider(),
                AppGlassMenuEntry(
                  'clear',
                  '清空正文',
                  icon: Icons.delete_sweep_outlined,
                  isDestructive: true,
                ),
              ],
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: HigContentContainer(
                maxWidth: 780,
                padding: EdgeInsets.fromLTRB(
                  context.higHorizontalMargin,
                  12,
                  context.higHorizontalMargin,
                  12,
                ),
                child: _previewMode
                    ? _WikidotPreviewBody(
                        title: _titleController.text.trim(),
                        content: _contentController.text,
                      )
                    : _buildEditorSurface(context),
              ),
            ),
            if (!_previewMode) _buildFormatToolbar(context),
            _buildStatusBar(context, wordCount, lineCount, cs),
          ],
        ),
      ),
    );
  }

  Widget _buildEditorSurface(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final glass = context.liquidGlass.enabled;

    return GlassCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _titleController,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
            decoration: InputDecoration(
              hintText: '输入草稿标题（如 SCP-CN-XXXX）',
              hintStyle: TextStyle(
                color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                fontWeight: FontWeight.w600,
              ),
              border: InputBorder.none,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 4),
            ),
            maxLines: 2,
            minLines: 1,
            textInputAction: TextInputAction.next,
          ),
          Divider(
            height: 20,
            thickness: 0.5,
            color: glass
                ? context.liquidGlass.tokens.textMuted.withValues(alpha: 0.18)
                : HIG.separator(theme.brightness),
          ),
          Expanded(
            child: TextField(
              controller: _contentController,
              focusNode: _contentFocus,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: theme.textTheme.bodyLarge?.copyWith(
                height: 1.72,
                fontSize: 16,
              ),
              decoration: InputDecoration(
                hintText: '在此撰写内容，支持 Wikidot 语法（**加粗**、//斜体//、> 引用、[[collapsible]] 折叠块等）…',
                hintStyle: TextStyle(
                  color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                  height: 1.65,
                ),
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormatToolbar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final glass = context.liquidGlass.enabled;

    final tools = <({String label, IconData icon, VoidCallback onTap})>[
      (
        label: '模板',
        icon: Icons.auto_awesome_mosaic_outlined,
        onTap: _showTemplateSheet,
      ),
      (
        label: '加粗',
        icon: Icons.format_bold_rounded,
        onTap: () => _insertMarkup('**', '**', '加粗文本'),
      ),
      (
        label: '斜体',
        icon: Icons.format_italic_rounded,
        onTap: () => _insertMarkup('//', '//', '斜体文本'),
      ),
      (
        label: '删除线',
        icon: Icons.strikethrough_s_rounded,
        onTap: () => _insertMarkup('--', '--', '已删除文本'),
      ),
      (
        label: '涂黑',
        icon: Icons.rectangle_rounded,
        onTap: () => _insertMarkup('████'),
      ),
      (
        label: '标题',
        icon: Icons.title_rounded,
        onTap: () => _insertMarkup('+ ', '', '章节标题', true),
      ),
      (
        label: '引用',
        icon: Icons.format_quote_rounded,
        onTap: () => _insertMarkup('> ', '', '引用内容', true),
      ),
      (
        label: '折叠块',
        icon: Icons.unfold_more_rounded,
        onTap: () => _insertMarkup(
          '[[collapsible show="+ 点击展开" hide="- 点击收起"]]\n',
          '\n[[/collapsible]]',
          '折叠内容',
          true,
        ),
      ),
      (
        label: '脚注',
        icon: Icons.notes_rounded,
        onTap: () => _insertMarkup('[[footnote]]', '[[/footnote]]', '注释内容'),
      ),
      (
        label: '分割线',
        icon: Icons.horizontal_rule_rounded,
        onTap: () => _insertMarkup('----\n', '', '', true),
      ),
    ];

    final strip = SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: context.higHorizontalMargin),
        itemCount: tools.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) {
          final t = tools[i];
          return Center(
            child: AppGlassActionChip(
              avatar: Icon(t.icon, size: 15, color: cs.primary),
              label: Text(t.label, style: const TextStyle(fontSize: 12.5)),
              onPressed: t.onTap,
              visualDensity: VisualDensity.compact,
            ),
          );
        },
      ),
    );

    if (glass) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: strip,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(
          top: BorderSide(
            color: HIG.separator(Theme.of(context).brightness),
            width: 0.5,
          ),
        ),
      ),
      child: strip,
    );
  }

  Widget _buildStatusBar(
    BuildContext context,
    int wordCount,
    int lineCount,
    ColorScheme cs,
  ) {
    final glass = context.liquidGlass.enabled;
    final savedHint = _dirty
        ? '有未保存更改'
        : (_lastSavedAt != null
            ? '已保存 ${_lastSavedAt!.hour.toString().padLeft(2, '0')}:${_lastSavedAt!.minute.toString().padLeft(2, '0')}'
            : '新建草稿');

    final bar = Padding(
      padding: EdgeInsets.fromLTRB(
        context.higHorizontalMargin,
        6,
        context.higHorizontalMargin,
        8,
      ),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _dirty ? cs.primary : Colors.green,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            savedHint,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const Spacer(),
          Text(
            '$wordCount 字 · $lineCount 行',
            style: TextStyle(
              fontSize: 12,
              color: cs.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );

    return SafeArea(
      top: false,
      child: glass
          ? bar
          : Container(
              color: cs.surface,
              child: bar,
            ),
    );
  }
}

/// 轻量级 Wikidot 语法实时预览（支持标题、分割线、引用块、折叠块、加粗/斜体/删除线/等宽/脚注/涂黑）
class _WikidotPreviewBody extends StatelessWidget {
  const _WikidotPreviewBody({required this.title, required this.content});

  final String title;
  final String content;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final footnotes = <String>[];
    final blocks = _parseBlocks(content);

    return GlassCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title.isNotEmpty) ...[
              Text(
                title,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 12),
              Divider(
                height: 1,
                thickness: 0.5,
                color: HIG.separator(theme.brightness),
              ),
              const SizedBox(height: 14),
            ],
            if (content.trim().isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: Text(
                    '正文为空，切换回编辑模式开始撰写',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
              )
            else
              for (final block in blocks)
                _buildBlock(context, block, footnotes),
            if (footnotes.isNotEmpty) ...[
              const SizedBox(height: 16),
              Divider(
                height: 1,
                thickness: 0.5,
                color: HIG.separator(theme.brightness),
              ),
              const SizedBox(height: 10),
              Text(
                '脚注',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              for (var i = 0; i < footnotes.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${i + 1}. ${footnotes[i]}',
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  List<_PreviewBlock> _parseBlocks(String raw) {
    final lines = raw.split('\n');
    final out = <_PreviewBlock>[];
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        i++;
        continue;
      }
      // 折叠块
      final collMatch = RegExp(
        r'^\[\[collapsible([^\]]*)\]\]$',
        caseSensitive: false,
      ).firstMatch(trimmed);
      if (collMatch != null) {
        final attrs = collMatch.group(1) ?? '';
        final showLabel = RegExp(r'show="([^"]*)"').firstMatch(attrs)?.group(1) ??
            '+ 展开内容';
        final hideLabel = RegExp(r'hide="([^"]*)"').firstMatch(attrs)?.group(1) ??
            '- 收起内容';
        final inner = <String>[];
        i++;
        while (i < lines.length &&
            !lines[i].trim().toLowerCase().startsWith('[[/collapsible]]')) {
          inner.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        out.add(_PreviewBlock.collapsible(showLabel, hideLabel, inner.join('\n')));
        continue;
      }
      // 分割线
      if (RegExp(r'^-{4,}$').hasMatch(trimmed)) {
        out.add(const _PreviewBlock.divider());
        i++;
        continue;
      }
      // 标题 (+ / ++ / +++)
      final headMatch = RegExp(r'^(\+{1,4})\s+(.+)$').firstMatch(trimmed);
      if (headMatch != null) {
        out.add(_PreviewBlock.heading(
          headMatch.group(1)!.length,
          headMatch.group(2)!,
        ));
        i++;
        continue;
      }
      // 引用块 (> ...)
      if (trimmed.startsWith('>')) {
        final qLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          qLines.add(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
          i++;
        }
        out.add(_PreviewBlock.quote(qLines.join('\n')));
        continue;
      }
      // 普通段落
      final pLines = <String>[];
      while (i < lines.length) {
        final t = lines[i].trim();
        if (t.isEmpty ||
            t.startsWith('>') ||
            RegExp(r'^-{4,}$').hasMatch(t) ||
            RegExp(r'^(\+{1,4})\s+').hasMatch(t) ||
            t.toLowerCase().startsWith('[[collapsible')) {
          break;
        }
        pLines.add(lines[i]);
        i++;
      }
      out.add(_PreviewBlock.paragraph(pLines.join('\n')));
    }
    return out;
  }

  Widget _buildBlock(
    BuildContext context,
    _PreviewBlock block,
    List<String> footnotes,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final baseStyle = theme.textTheme.bodyLarge?.copyWith(
          fontSize: 15.5,
          height: 1.72,
          color: cs.onSurface,
        ) ??
        TextStyle(fontSize: 15.5, height: 1.72, color: cs.onSurface);

    switch (block.kind) {
      case _BlockKind.divider:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Divider(
            height: 1,
            thickness: 0.75,
            color: HIG.separator(theme.brightness),
          ),
        );
      case _BlockKind.heading:
        final size = switch (block.level) {
          1 => 20.0,
          2 => 18.0,
          _ => 16.5,
        };
        return Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 8),
          child: Text(
            block.text,
            style: TextStyle(
              fontSize: size,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
              height: 1.35,
            ),
          ),
        );
      case _BlockKind.quote:
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
            border: Border(
              left: BorderSide(color: cs.primary, width: 3),
            ),
          ),
          child: Text.rich(
            TextSpan(
              style: baseStyle.copyWith(fontSize: 14.5),
              children: _parseInline(block.text, baseStyle.copyWith(fontSize: 14.5), cs, footnotes),
            ),
          ),
        );
      case _BlockKind.collapsible:
        return _PreviewCollapsible(
          showLabel: block.showLabel,
          hideLabel: block.hideLabel,
          body: block.text,
          baseStyle: baseStyle,
          footnotes: footnotes,
          parseInline: _parseInline,
        );
      case _BlockKind.paragraph:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text.rich(
            TextSpan(
              style: baseStyle,
              children: _parseInline(block.text, baseStyle, cs, footnotes),
            ),
          ),
        );
    }
  }

  List<InlineSpan> _parseInline(
    String input,
    TextStyle base,
    ColorScheme cs,
    List<String> footnotes,
  ) {
    final spans = <InlineSpan>[];
    final pattern = RegExp(
      r'(\*\*[^*]+\*\*|//[^/\n]+//|--[^-\n]+--|\{\{[^}]+\}\}|\[\[footnote\]\].*?\[\[/footnote\]\])',
      dotAll: true,
    );
    var last = 0;
    for (final m in pattern.allMatches(input)) {
      if (m.start > last) {
        spans.add(TextSpan(text: input.substring(last, m.start)));
      }
      final token = m.group(0)!;
      if (token.startsWith('**') && token.endsWith('**')) {
        spans.add(TextSpan(
          text: token.substring(2, token.length - 2),
          style: base.copyWith(fontWeight: FontWeight.w700),
        ));
      } else if (token.startsWith('//') && token.endsWith('//')) {
        spans.add(TextSpan(
          text: token.substring(2, token.length - 2),
          style: base.copyWith(fontStyle: FontStyle.italic),
        ));
      } else if (token.startsWith('--') && token.endsWith('--')) {
        spans.add(TextSpan(
          text: token.substring(2, token.length - 2),
          style: base.copyWith(decoration: TextDecoration.lineThrough),
        ));
      } else if (token.startsWith('{{') && token.endsWith('}}')) {
        spans.add(TextSpan(
          text: token.substring(2, token.length - 2),
          style: base.copyWith(
            fontFamily: 'monospace',
            backgroundColor: cs.surfaceContainerHighest.withValues(alpha: 0.6),
          ),
        ));
      } else if (token.startsWith('[[footnote]]')) {
        final note = token.substring(12, token.length - 13).trim();
        footnotes.add(note);
        spans.add(TextSpan(
          text: '[${footnotes.length}]',
          style: base.copyWith(
            fontSize: 12,
            color: cs.primary,
            fontWeight: FontWeight.w600,
          ),
        ));
      }
      last = m.end;
    }
    if (last < input.length) {
      spans.add(TextSpan(text: input.substring(last)));
    }
    return spans;
  }
}

enum _BlockKind { paragraph, heading, quote, divider, collapsible }

class _PreviewBlock {
  const _PreviewBlock._(
    this.kind, {
    this.text = '',
    this.level = 1,
    this.showLabel = '',
    this.hideLabel = '',
  });

  const _PreviewBlock.paragraph(String text)
      : this._(_BlockKind.paragraph, text: text);
  const _PreviewBlock.heading(int level, String text)
      : this._(_BlockKind.heading, level: level, text: text);
  const _PreviewBlock.quote(String text) : this._(_BlockKind.quote, text: text);
  const _PreviewBlock.divider() : this._(_BlockKind.divider);
  const _PreviewBlock.collapsible(String show, String hide, String body)
      : this._(_BlockKind.collapsible, showLabel: show, hideLabel: hide, text: body);

  final _BlockKind kind;
  final String text;
  final int level;
  final String showLabel;
  final String hideLabel;
}

class _PreviewCollapsible extends StatefulWidget {
  const _PreviewCollapsible({
    required this.showLabel,
    required this.hideLabel,
    required this.body,
    required this.baseStyle,
    required this.footnotes,
    required this.parseInline,
  });

  final String showLabel;
  final String hideLabel;
  final String body;
  final TextStyle baseStyle;
  final List<String> footnotes;
  final List<InlineSpan> Function(
    String,
    TextStyle,
    ColorScheme,
    List<String>,
  ) parseInline;

  @override
  State<_PreviewCollapsible> createState() => _PreviewCollapsibleState();
}

class _PreviewCollapsibleState extends State<_PreviewCollapsible> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.6),
          width: 0.8,
        ),
        color: cs.surfaceContainerHighest.withValues(alpha: 0.25),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    _open ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _open ? widget.hideLabel : widget.showLabel,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: cs.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Text.rich(
                TextSpan(
                  style: widget.baseStyle.copyWith(fontSize: 14.5),
                  children: widget.parseInline(
                    widget.body,
                    widget.baseStyle.copyWith(fontSize: 14.5),
                    cs,
                    widget.footnotes,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
