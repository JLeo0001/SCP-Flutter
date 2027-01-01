import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/ai/ai_models.dart';
import '../../core/ai/ai_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';

/// 通用 HIG/液态玻璃选择器弹窗行：替代原生 DropdownButtonFormField，
/// 在默认主题与液态玻璃主题下保持一致的 iOS Inset Grouped 风格。
class _HigPickerTile<T> extends StatelessWidget {
  const _HigPickerTile({
    required this.title,
    required this.valueLabel,
    required this.options,
    required this.currentValue,
    required this.onSelected,
    this.leadingIcon,
    this.sheetTitle,
  });

  final String title;
  final String valueLabel;
  final List<({T value, String label, String? subtitle})> options;
  final T currentValue;
  final ValueChanged<T> onSelected;
  final IconData? leadingIcon;
  final String? sheetTitle;

  Future<void> _openSheet(BuildContext context) async {
    final picked = await showAppGlassBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
            ),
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
                          sheetTitle ?? title,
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
                  Flexible(
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: HigGroupedSection(
                        dividerIndent: 16,
                        children: [
                          for (final opt in options)
                            AppGlassListTile(
                              title: Text(
                                opt.label,
                                style: TextStyle(
                                  fontWeight: opt.value == currentValue
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                              subtitle: opt.subtitle == null
                                  ? null
                                  : Text(
                                      opt.subtitle!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                              trailing: opt.value == currentValue
                                  ? Icon(
                                      Icons.check_rounded,
                                      color: cs.primary,
                                      size: 20,
                                    )
                                  : null,
                              onTap: () => Navigator.pop(ctx, opt.value),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (picked != null) {
      onSelected(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AppGlassListTile(
      leading: leadingIcon != null ? Icon(leadingIcon, color: cs.primary) : null,
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w500)),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 190),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                valueLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.unfold_more_rounded,
              size: 18,
              color: cs.onSurfaceVariant,
            ),
          ],
        ),
      ),
      onTap: () => _openSheet(context),
    );
  }
}

/// AI 阅读助手设置页：采用 Apple HIG Inset Grouped 分组布局，
/// 完整覆盖液态玻璃与默认主题，并支持横屏/大屏双栏自适应。
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  late AiSettings _settings;

  @override
  void initState() {
    super.initState();
    _settings = AiSettingsStore.loadSync();
  }

  Future<void> _persist() async {
    setState(() {});
    await AiSettingsStore.save(_settings);
  }

  String _providerStatusText(AiProviderConfig p) {
    final parts = <String>[p.type.label];
    if (p.model.trim().isNotEmpty) parts.add(p.model.trim());
    if (p.baseUrl.trim().isEmpty) parts.add('未填接口地址');
    if (p.apiKey.trim().isEmpty) parts.add('未填密钥');
    return parts.join(' · ');
  }

  // ── 供应商操作 ──

  Future<void> _addProvider() async {
    final picked = await showAppGlassBottomSheet<AiProviderType>(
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
                        '选择接口协议',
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
                  dividerIndent: 52,
                  children: [
                    for (final t in AiProviderType.values)
                      AppGlassListTile(
                        leading: Icon(_typeIcon(t), color: cs.primary),
                        title: Text(
                          t.label,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        subtitle: Text(
                          _typeHint(t),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right, size: 20),
                        onTap: () => Navigator.pop(ctx, t),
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
    final draft = AiProviderConfig(
      id: 'p_${DateTime.now().millisecondsSinceEpoch}',
      name: _defaultProviderName(picked),
      type: picked,
      baseUrl: picked.baseUrlHint,
      apiKey: '',
      model: '',
    );
    final edited = await Navigator.push<AiProviderConfig>(
      context,
      MaterialPageRoute(
        builder: (_) => _ProviderEditPage(initial: draft, isNew: true),
      ),
    );
    if (edited == null || !mounted) return;
    _settings.providers.add(edited);
    await _persist();
  }

  Future<void> _editProvider(AiProviderConfig p) async {
    final edited = await Navigator.push<AiProviderConfig>(
      context,
      MaterialPageRoute(
        builder: (_) => _ProviderEditPage(initial: p.copy(), isNew: false),
      ),
    );
    if (edited == null || !mounted) return;
    final idx = _settings.providers.indexWhere((x) => x.id == p.id);
    if (idx >= 0) {
      _settings.providers[idx] = edited;
      await _persist();
    }
  }

  Future<void> _deleteProvider(AiProviderConfig p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('删除供应商'),
        content: Text('确定删除「${p.name}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          AppGlassFilledButton(
            label: '删除',
            height: 40,
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _settings.providers.removeWhere((x) => x.id == p.id);
    for (final f in _settings.features) {
      if (f.providerId == p.id) f.providerId = '';
    }
    await _persist();
  }

  void _moveProvider(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _settings.providers.length) return;
    final item = _settings.providers.removeAt(index);
    _settings.providers.insert(target, item);
    _persist();
  }

  // ── 功能操作 ──

  Future<void> _addFeature() async {
    final draft = AiFeatureConfig(
      id: 'f_${DateTime.now().millisecondsSinceEpoch}',
      name: '',
      builtin: false,
      enabled: true,
      systemPrompt: '你是 SCP 基金会文档的阅读助手，请结合文档内容完成任务。',
      userPromptTemplate: '文档《{title}》：\n\n{content}\n\n请按要求处理：',
    );
    final edited = await Navigator.push<AiFeatureConfig>(
      context,
      MaterialPageRoute(
        builder: (_) => _FeatureEditPage(
          initial: draft,
          providers: _settings.providers,
          isNew: true,
        ),
      ),
    );
    if (edited == null || !mounted) return;
    _settings.features.add(edited);
    await _persist();
  }

  Future<void> _editFeature(AiFeatureConfig f) async {
    final copy = AiFeatureConfig.fromJson(f.toJson());
    final edited = await Navigator.push<AiFeatureConfig>(
      context,
      MaterialPageRoute(
        builder: (_) => _FeatureEditPage(
          initial: copy,
          providers: _settings.providers,
          isNew: false,
        ),
      ),
    );
    if (edited == null || !mounted) return;
    final idx = _settings.features.indexWhere((x) => x.id == f.id);
    if (idx >= 0) {
      _settings.features[idx] = edited;
      await _persist();
    }
  }

  Future<void> _deleteFeature(AiFeatureConfig f) async {
    if (f.builtin) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('删除自定义功能'),
        content: Text('确定删除「${f.name}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          AppGlassFilledButton(
            label: '删除',
            height: 40,
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _settings.features.removeWhere((x) => x.id == f.id);
    await _persist();
  }

  String _featureSubtitle(AiFeatureConfig f) {
    final prov = f.providerId.isEmpty
        ? '默认供应商'
        : (_settings.providerById(f.providerId)?.name ?? '供应商已删');
    final model = f.model.trim().isNotEmpty ? ' · ${f.model.trim()}' : '';
    final ctxLabel = switch (f.contextMode) {
      'tool' => '工具读取',
      'inject' => '直接注入',
      'none' => '不附带文档',
      _ => '工具读取',
    };
    return '$prov$model · $ctxLabel';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final glass = context.liquidGlass.enabled;
    final twoCol = context.isTwoColumnLayout;

    final leftColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildMasterSwitchSection(),
        const SizedBox(height: HIG.groupSpacing + 6),
        _buildProvidersSection(cs),
      ],
    );

    final rightColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildFeaturesSection(cs),
        const SizedBox(height: HIG.groupSpacing + 6),
        _buildContextSection(cs),
      ],
    );

    return Scaffold(
      extendBodyBehindAppBar: glass,
      backgroundColor:
          glass ? Colors.transparent : HIG.groupedBg(theme.brightness),
      appBar: const AppGlassAppBar(title: Text('AI 助手设置')),
      body: Builder(
        builder: (bodyCtx) => SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.only(
            top: 12 + bodyCtx.glassFloatingTopInset,
            bottom: 36 + MediaQuery.paddingOf(bodyCtx).bottom,
          ),
        child: HigContentContainer(
          maxWidth: twoCol ? context.higWideMaxWidth : context.higReadableMaxWidth,
          child: twoCol
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: leftColumn),
                    const SizedBox(width: 20),
                    Expanded(child: rightColumn),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    leftColumn,
                    const SizedBox(height: HIG.groupSpacing + 6),
                    rightColumn,
                  ],
                ),
          ),
        ),
      ),
    );
  }

  Widget _buildMasterSwitchSection() {
    return HigGroupedSection(
      dividerIndent: 52,
      children: [
        AppGlassSwitchTile(
          title: const Text(
            '启用 AI 阅读助手',
            style: TextStyle(fontWeight: FontWeight.w500),
          ),
          subtitle: const Text('开启后，阅读页与划词菜单将显示 AI 入口'),
          value: _settings.masterEnabled,
          onChanged: (v) {
            _settings.masterEnabled = v;
            _persist();
          },
        ),
      ],
    );
  }

  Widget _buildProvidersSection(ColorScheme cs) {
    final providers = _settings.providers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HigSectionHeader(
          title: '模型供应商',
          subtitle: '支持 OpenAI 兼容、Claude 与 Gemini；靠前优先使用',
          actionLabel: '添加',
          onAction: _addProvider,
        ),
        if (providers.isEmpty)
          GlassCard(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
            child: Column(
              children: [
                Icon(
                  Icons.hub_outlined,
                  size: 32,
                  color: cs.primary.withValues(alpha: 0.8),
                ),
                const SizedBox(height: 10),
                Text(
                  '尚未配置模型供应商',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  '支持 OpenAI、DeepSeek、Claude、Gemini 及任意自建反代接口',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                AppGlassFilledButton(
                  label: '添加供应商',
                  icon: Icons.add_rounded,
                  height: 40,
                  onPressed: _addProvider,
                ),
              ],
            ),
          )
        else
          HigGroupedSection(
            dividerIndent: 52,
            children: [
              for (var i = 0; i < providers.length; i++)
                _buildProviderTile(providers[i], i, providers.length, cs),
            ],
          ),
      ],
    );
  }

  Widget _buildProviderTile(
    AiProviderConfig p,
    int index,
    int total,
    ColorScheme cs,
  ) {
    return AppGlassListTile(
      leading: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: (p.enabled ? cs.primary : cs.outline).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          _typeIcon(p.type),
          size: 18,
          color: p.enabled ? cs.primary : cs.outline,
        ),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              p.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          if (index == 0 && p.enabled) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '默认',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: cs.primary,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        _providerStatusText(p),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => _editProvider(p),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppGlassSwitch(
            value: p.enabled,
            onChanged: (v) {
              p.enabled = v;
              _persist();
            },
          ),
          const SizedBox(width: 2),
          AppGlassMenuButton(
            icon: Icons.more_horiz_rounded,
            iconSize: 19,
            tooltip: '供应商操作',
            onSelected: (act) {
              switch (act) {
                case 'edit':
                  _editProvider(p);
                  break;
                case 'up':
                  _moveProvider(index, -1);
                  break;
                case 'down':
                  _moveProvider(index, 1);
                  break;
                case 'del':
                  _deleteProvider(p);
                  break;
              }
            },
            entries: [
              const AppGlassMenuEntry('edit', '编辑配置', icon: Icons.edit_outlined),
              if (index > 0)
                const AppGlassMenuEntry(
                  'up',
                  '上移优先级',
                  icon: Icons.arrow_upward_rounded,
                ),
              if (index < total - 1)
                const AppGlassMenuEntry(
                  'down',
                  '下移优先级',
                  icon: Icons.arrow_downward_rounded,
                ),
              const AppGlassMenuEntry.divider(),
              const AppGlassMenuEntry(
                'del',
                '删除供应商',
                icon: Icons.delete_outline,
                isDestructive: true,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFeaturesSection(ColorScheme cs) {
    final feats = _settings.features;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HigSectionHeader(
          title: '快捷功能与提示词',
          subtitle: '每项功能可单独指定供应商、模型与上下文模式',
          actionLabel: '新建',
          onAction: _addFeature,
        ),
        HigGroupedSection(
          dividerIndent: 52,
          children: [
            for (final f in feats)
              AppGlassListTile(
                leading: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: (f.enabled ? cs.primary : cs.outline)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    _featureIcon(f.id),
                    size: 18,
                    color: f.enabled ? cs.primary : cs.outline,
                  ),
                ),
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        f.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),
                    if (!f.builtin) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: cs.secondaryContainer.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '自定义',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: cs.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                subtitle: Text(
                  _featureSubtitle(f),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _editFeature(f),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppGlassSwitch(
                      value: f.enabled,
                      onChanged: (v) {
                        f.enabled = v;
                        _persist();
                      },
                    ),
                    if (!f.builtin)
                      AppGlassIconButton(
                        icon: Icon(
                          Icons.delete_outline,
                          size: 19,
                          color: cs.error,
                        ),
                        tooltip: '删除',
                        onPressed: () => _deleteFeature(f),
                      )
                    else
                      Icon(
                        Icons.chevron_right,
                        size: 20,
                        color: cs.onSurfaceVariant,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildContextSection(ColorScheme cs) {
    final maxChars = _settings.contextMaxChars.clamp(2000, 60000);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const HigSectionHeader(
          title: '文档上下文',
          subtitle: '控制发送给模型的文档正文长度与标题附带策略',
        ),
        HigGroupedSection(
          dividerIndent: 16,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '正文截断上限',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Text(
                        '$maxChars 字',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: cs.primary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  AppGlassSlider(
                    value: maxChars.toDouble(),
                    min: 2000,
                    max: 60000,
                    divisions: 29,
                    onChanged: (v) => setState(
                      () => _settings.contextMaxChars = v.round(),
                    ),
                    onChangeEnd: (v) {
                      _settings.contextMaxChars = v.round();
                      _persist();
                    },
                  ),
                  Text(
                    '仅对「直接注入」模式生效；超长文档将自动保留首尾内容并省略中段。',
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            AppGlassSwitchTile(
              title: const Text(
                '上下文附带文档标题',
                style: TextStyle(fontWeight: FontWeight.w500),
              ),
              subtitle: const Text('自动替换提示词模板中的 {title} 占位符'),
              value: _settings.includeTitle,
              onChanged: (v) {
                _settings.includeTitle = v;
                _persist();
              },
            ),
          ],
        ),
      ],
    );
  }

  static IconData _typeIcon(AiProviderType t) {
    switch (t) {
      case AiProviderType.openai:
        return Icons.api_rounded;
      case AiProviderType.claude:
        return Icons.psychology_outlined;
      case AiProviderType.gemini:
        return Icons.auto_awesome_outlined;
    }
  }

  static String _typeHint(AiProviderType t) {
    switch (t) {
      case AiProviderType.openai:
        return 'OpenAI、DeepSeek、硅基流动、One-API 及本地反代';
      case AiProviderType.claude:
        return 'Claude Messages API (/v1/messages)';
      case AiProviderType.gemini:
        return 'Google Gemini REST API (generateContent)';
    }
  }

  static String _defaultProviderName(AiProviderType t) {
    switch (t) {
      case AiProviderType.openai:
        return 'OpenAI 兼容';
      case AiProviderType.claude:
        return 'Claude';
      case AiProviderType.gemini:
        return 'Gemini';
    }
  }

  static IconData _featureIcon(String id) {
    switch (id) {
      case 'chat':
        return Icons.chat_bubble_outline_rounded;
      case 'summary':
        return Icons.summarize_outlined;
      case 'explain':
        return Icons.lightbulb_outline_rounded;
      case 'translate':
        return Icons.translate_rounded;
      default:
        return Icons.auto_fix_high_rounded;
    }
  }
}

// ═══════════════════════════════════════════════════════════
//  供应商编辑页（100% HIG + 液态玻璃覆盖）
// ═══════════════════════════════════════════════════════════

class _ProviderEditPage extends StatefulWidget {
  final AiProviderConfig initial;
  final bool isNew;

  const _ProviderEditPage({required this.initial, required this.isNew});

  @override
  State<_ProviderEditPage> createState() => _ProviderEditPageState();
}

class _ProviderEditPageState extends State<_ProviderEditPage> {
  late AiProviderType _type;
  late bool _stream;
  late final TextEditingController _name;
  late final TextEditingController _baseUrl;
  late final TextEditingController _apiKey;
  late final TextEditingController _model;
  late final TextEditingController _temp;
  late final TextEditingController _maxTokens;
  late final TextEditingController _customPath;
  bool _obscureKey = true;
  bool _fetchingModels = false;
  bool _testing = false;
  String? _testResult;
  bool _testOk = false;

  @override
  void initState() {
    super.initState();
    final p = widget.initial;
    _type = p.type;
    _stream = p.stream;
    _name = TextEditingController(text: p.name);
    _baseUrl = TextEditingController(text: p.baseUrl);
    _apiKey = TextEditingController(text: p.apiKey);
    _model = TextEditingController(text: p.model);
    _temp = TextEditingController(
      text: p.temperature != null ? p.temperature.toString() : '',
    );
    _maxTokens = TextEditingController(
      text: (p.maxTokens ?? 0) > 0 ? '${p.maxTokens}' : '',
    );
    _customPath = TextEditingController(text: p.customPath);
  }

  @override
  void dispose() {
    _name.dispose();
    _baseUrl.dispose();
    _apiKey.dispose();
    _model.dispose();
    _temp.dispose();
    _maxTokens.dispose();
    _customPath.dispose();
    super.dispose();
  }

  AiProviderConfig _buildConfig() {
    final t = double.tryParse(_temp.text.trim());
    final mt = int.tryParse(_maxTokens.text.trim());
    final cfg = widget.initial.copy();
    cfg.name = _name.text.trim().isEmpty ? _type.label : _name.text.trim();
    cfg.type = _type;
    cfg.baseUrl = _baseUrl.text.trim();
    cfg.apiKey = _apiKey.text.trim();
    cfg.model = _model.text.trim();
    cfg.temperature = t?.clamp(0.0, 2.0);
    cfg.maxTokens = (mt != null && mt > 0) ? mt.clamp(1, 200000) : null;
    cfg.stream = _stream;
    cfg.customPath = _customPath.text.trim();
    return cfg;
  }

  Future<void> _fetchModels() async {
    final cfg = _buildConfig();
    if (cfg.baseUrl.isEmpty) {
      _snack('请先填写接口地址');
      return;
    }
    setState(() => _fetchingModels = true);
    try {
      final list = await AiService.instance.fetchModels(cfg);
      if (!mounted) return;
      if (list.isEmpty) {
        _snack('接口返回的模型列表为空');
        return;
      }
      final picked = await _showModelPicker(list);
      if (picked != null && mounted) {
        _model.text = picked;
        setState(() {});
      }
    } on AiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('拉取失败：$e');
    } finally {
      if (mounted) setState(() => _fetchingModels = false);
    }
  }

  Future<String?> _showModelPicker(List<String> models) {
    final search = TextEditingController();
    return showAppGlassBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final cs = Theme.of(ctx).colorScheme;
          final q = search.text.trim().toLowerCase();
          final filtered = q.isEmpty
              ? models
              : models.where((m) => m.toLowerCase().contains(q)).toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.72,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '选择模型（共 ${models.length} 个）',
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
                    AppGlassTextField(
                      controller: search,
                      decoration: const InputDecoration(
                        hintText: '搜索模型名称…',
                        prefixIcon: Icon(Icons.search, size: 20),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (_) => setModal(() {}),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                '没有匹配的模型',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            )
                          : ListView.separated(
                              physics: const BouncingScrollPhysics(),
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 6),
                              itemBuilder: (_, i) {
                                final m = filtered[i];
                                final selected = m == _model.text.trim();
                                return GlassCard(
                                  padding: EdgeInsets.zero,
                                  child: AppGlassListTile(
                                    title: Text(
                                      m,
                                      style: TextStyle(
                                        fontWeight: selected
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                    ),
                                    trailing: selected
                                        ? Icon(
                                            Icons.check_rounded,
                                            color: cs.primary,
                                            size: 20,
                                          )
                                        : null,
                                    onTap: () => Navigator.pop(ctx, m),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ).whenComplete(search.dispose);
  }

  Future<void> _test() async {
    final cfg = _buildConfig();
    if (cfg.baseUrl.isEmpty || cfg.model.isEmpty) {
      _snack('请先填写接口地址与模型名');
      return;
    }
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final reply = await AiService.instance.testConnection(cfg);
      if (!mounted) return;
      setState(() {
        _testOk = true;
        _testResult = '连接成功：$reply';
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testResult = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testResult = '测试失败：$e';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _saveAndClose() {
    final cfg = _buildConfig();
    if (cfg.baseUrl.isEmpty) {
      _snack('接口地址不能为空');
      return;
    }
    Navigator.pop(context, cfg);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final glass = context.liquidGlass.enabled;

    return Scaffold(
      backgroundColor:
          glass ? Colors.transparent : HIG.groupedBg(theme.brightness),
      appBar: AppGlassAppBar(
        title: Text(widget.isNew ? '添加供应商' : '编辑供应商'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              child: AppGlassFilledButton(
                label: '保存',
                height: 34,
                onPressed: _saveAndClose,
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.only(top: 12, bottom: 36),
        child: HigContentContainer(
          maxWidth: context.higReadableMaxWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const HigSectionHeader(title: '基础信息'),
              HigGroupedSection(
                dividerIndent: 16,
                children: [
                  _HigPickerTile<AiProviderType>(
                    title: '接口协议',
                    valueLabel: _type.label,
                    currentValue: _type,
                    leadingIcon: Icons.hub_outlined,
                    options: [
                      for (final t in AiProviderType.values)
                        (
                          value: t,
                          label: t.label,
                          subtitle: _AiSettingsPageState._typeHint(t),
                        ),
                    ],
                    onSelected: (v) {
                      final oldHintUrl = _type.baseUrlHint;
                      setState(() {
                        _type = v;
                        if (_baseUrl.text.trim().isEmpty ||
                            _baseUrl.text.trim() == oldHintUrl) {
                          _baseUrl.text = v.baseUrlHint;
                        }
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GlassCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _fieldLabel(context, '显示名称'),
                    const SizedBox(height: 6),
                    AppGlassTextField(
                      controller: _name,
                      decoration: const InputDecoration(
                        hintText: '如 DeepSeek、OpenAI、自建反代',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _fieldLabel(context, '接口地址（Base URL）'),
                    const SizedBox(height: 6),
                    AppGlassTextField(
                      controller: _baseUrl,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        hintText: _type.baseUrlHint,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _urlHelper(_type),
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 14),
                    _fieldLabel(context, 'API Key'),
                    const SizedBox(height: 6),
                    AppGlassTextField(
                      controller: _apiKey,
                      obscureText: _obscureKey,
                      decoration: InputDecoration(
                        hintText: '输入密钥（仅保存在本地设备）',
                        border: const OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscureKey
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 20,
                          ),
                          onPressed: () =>
                              setState(() => _obscureKey = !_obscureKey),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: HIG.groupSpacing + 6),
              const HigSectionHeader(
                title: '默认模型与生成参数',
                subtitle: '可点击右侧按钮从接口自动拉取可用模型列表',
              ),
              GlassCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _fieldLabel(context, '模型名称'),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: AppGlassTextField(
                            controller: _model,
                            decoration: InputDecoration(
                              hintText: _type.modelHint,
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppGlassTonalButton(
                          label: '拉取',
                          height: 44,
                          iconWidget: _fetchingModels
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: AppGlassCircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.cloud_download_outlined,
                                  size: 18,
                                ),
                          onPressed: _fetchingModels ? null : _fetchModels,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _fieldLabel(context, '温度（0–2）'),
                              const SizedBox(height: 6),
                              AppGlassTextField(
                                controller: _temp,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  hintText: '留空使用默认',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _fieldLabel(context, '最大输出 Token'),
                              const SizedBox(height: 6),
                              AppGlassTextField(
                                controller: _maxTokens,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  hintText: '留空不限制',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _fieldLabel(context, '自定义请求路径（可选）'),
                    const SizedBox(height: 6),
                    AppGlassTextField(
                      controller: _customPath,
                      decoration: const InputDecoration(
                        hintText: '留空使用协议默认路径（支持 {model}）',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              HigGroupedSection(
                dividerIndent: 16,
                children: [
                  AppGlassSwitchTile(
                    title: const Text(
                      '启用流式输出（Stream）',
                      style: TextStyle(fontWeight: FontWeight.w500),
                    ),
                    subtitle: const Text('实时逐字展示回复，关闭则等待完整响应'),
                    value: _stream,
                    onChanged: (v) => setState(() => _stream = v),
                  ),
                ],
              ),
              const SizedBox(height: HIG.groupSpacing + 6),
              AppGlassOutlinedButton(
                onPressed: _testing ? null : _test,
                iconWidget: _testing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: AppGlassCircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.network_check_rounded, size: 18),
                label: _testing ? '正在测试连接…' : '测试接口连接',
              ),
              if (_testResult != null) ...[
                const SizedBox(height: 12),
                GlassCard(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _testOk
                            ? Icons.check_circle_outline_rounded
                            : Icons.error_outline_rounded,
                        size: 20,
                        color: _testOk ? Colors.green : cs.error,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _testResult!,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.45,
                            color: _testOk ? cs.onSurface : cs.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _fieldLabel(BuildContext context, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }

  String _urlHelper(AiProviderType t) {
    switch (t) {
      case AiProviderType.openai:
        return '通常以 /v1 结尾，如 https://api.deepseek.com/v1';
      case AiProviderType.claude:
        return '一般填 https://api.anthropic.com（或反代根地址）';
      case AiProviderType.gemini:
        return '一般填 https://generativelanguage.googleapis.com';
    }
  }
}

// ═══════════════════════════════════════════════════════════
//  功能编辑页（100% HIG + 液态玻璃覆盖）
// ═══════════════════════════════════════════════════════════

class _FeatureEditPage extends StatefulWidget {
  final AiFeatureConfig initial;
  final List<AiProviderConfig> providers;
  final bool isNew;

  const _FeatureEditPage({
    required this.initial,
    required this.providers,
    required this.isNew,
  });

  @override
  State<_FeatureEditPage> createState() => _FeatureEditPageState();
}

class _FeatureEditPageState extends State<_FeatureEditPage> {
  late final TextEditingController _name;
  late final TextEditingController _model;
  late final TextEditingController _sys;
  late final TextEditingController _user;
  late String _providerId;
  late String _contextMode;

  @override
  void initState() {
    super.initState();
    final f = widget.initial;
    _name = TextEditingController(text: f.name);
    _model = TextEditingController(text: f.model);
    _sys = TextEditingController(text: f.systemPrompt);
    _user = TextEditingController(text: f.userPromptTemplate);
    _providerId = widget.providers.any((p) => p.id == f.providerId)
        ? f.providerId
        : '';
    _contextMode = const ['tool', 'inject', 'none'].contains(f.contextMode)
        ? f.contextMode
        : 'tool';
  }

  @override
  void dispose() {
    _name.dispose();
    _model.dispose();
    _sys.dispose();
    _user.dispose();
    super.dispose();
  }

  void _restoreDefault() {
    final defs = AiSettings.defaultFeatures();
    for (final d in defs) {
      if (d.id == widget.initial.id) {
        _sys.text = d.systemPrompt;
        _user.text = d.userPromptTemplate;
        setState(() => _contextMode = d.contextMode);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已恢复默认提示词，点击「保存」生效')),
        );
        return;
      }
    }
  }

  void _saveAndClose() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('功能名称不能为空')),
      );
      return;
    }
    final next = AiFeatureConfig.fromJson(widget.initial.toJson());
    next.name = name;
    next.providerId = _providerId;
    next.model = _model.text.trim();
    next.systemPrompt = _sys.text;
    next.userPromptTemplate = _user.text;
    next.contextMode = _contextMode;
    next.useArticleContext = _contextMode != 'none';
    Navigator.pop(context, next);
  }

  String _currentProviderLabel() {
    if (_providerId.isEmpty) return '默认（优先供应商）';
    for (final p in widget.providers) {
      if (p.id == _providerId) {
        return p.enabled ? p.name : '${p.name}（已禁用）';
      }
    }
    return '默认（优先供应商）';
  }

  String _contextModeLabel(String mode) {
    return switch (mode) {
      'tool' => '工具读取（省 Token）',
      'inject' => '直接注入全文',
      'none' => '不附带文档',
      _ => '工具读取（省 Token）',
    };
  }

  String _contextModeDesc(String mode) {
    return switch (mode) {
      'tool' =>
        'AI 通过 read_document 工具按需分段读取正文，需要供应商支持 Function Calling；短回复时显著节省 Token。',
      'inject' => '请求前直接把正文（按全局字数上限截断）填入 {content}，兼容所有模型接口。',
      'none' => '不向模型发送当前文档内容，适合纯通用问答或闲聊场景。',
      _ => '',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final glass = context.liquidGlass.enabled;
    final isChat = widget.initial.id == 'chat';

    return Scaffold(
      backgroundColor:
          glass ? Colors.transparent : HIG.groupedBg(theme.brightness),
      appBar: AppGlassAppBar(
        title: Text(
          widget.isNew ? '新建自定义功能' : '编辑 · ${widget.initial.name}',
        ),
        actions: [
          if (widget.initial.builtin)
            AppGlassIconButton(
              icon: const Icon(Icons.restore_rounded, size: 20),
              tooltip: '恢复默认提示词',
              onPressed: _restoreDefault,
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              child: AppGlassFilledButton(
                label: '保存',
                height: 34,
                onPressed: _saveAndClose,
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.only(top: 12, bottom: 36),
        child: HigContentContainer(
          maxWidth: context.higReadableMaxWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.initial.builtin) ...[
                const HigSectionHeader(title: '功能名称'),
                GlassCard(
                  padding: const EdgeInsets.all(14),
                  child: AppGlassTextField(
                    controller: _name,
                    decoration: const InputDecoration(
                      hintText: '如 人物关系梳理、异常机制解析',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(height: HIG.groupSpacing + 6),
              ],
              const HigSectionHeader(title: '模型与上下文'),
              HigGroupedSection(
                dividerIndent: 52,
                children: [
                  _HigPickerTile<String>(
                    title: '指定供应商',
                    valueLabel: _currentProviderLabel(),
                    currentValue: _providerId,
                    leadingIcon: Icons.hub_outlined,
                    options: [
                      const (
                        value: '',
                        label: '默认（优先供应商）',
                        subtitle: '自动使用列表最上方的可用供应商',
                      ),
                      for (final p in widget.providers)
                        (
                          value: p.id,
                          label: p.enabled ? p.name : '${p.name}（已禁用）',
                          subtitle: '${p.type.label} · ${p.model.trim()}',
                        ),
                    ],
                    onSelected: (v) => setState(() => _providerId = v),
                  ),
                  _HigPickerTile<String>(
                    title: '文档上下文模式',
                    valueLabel: _contextModeLabel(_contextMode),
                    currentValue: _contextMode,
                    leadingIcon: Icons.article_outlined,
                    options: const [
                      (
                        value: 'tool',
                        label: '工具读取（默认，省 Token）',
                        subtitle: 'AI 按需调用 read_document 分段读取正文',
                      ),
                      (
                        value: 'inject',
                        label: '直接注入全文',
                        subtitle: '按字数上限直接附带正文，兼容全部模型',
                      ),
                      (
                        value: 'none',
                        label: '不附带文档',
                        subtitle: '仅发送提示词与对话内容，不附带当前文章',
                      ),
                    ],
                    onSelected: (v) => setState(() => _contextMode = v),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
                child: Text(
                  _contextModeDesc(_contextMode),
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              GlassCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '覆盖模型名（可选）',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    AppGlassTextField(
                      controller: _model,
                      decoration: const InputDecoration(
                        hintText: '留空则使用所选供应商的默认模型',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: HIG.groupSpacing + 6),
              const HigSectionHeader(
                title: '系统提示词（System）',
                subtitle: '设定 AI 的角色、语气与回答准则',
              ),
              GlassCard(
                padding: const EdgeInsets.all(14),
                child: AppGlassTextField(
                  controller: _sys,
                  minLines: 4,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText: '输入系统提示词…',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: HIG.groupSpacing + 6),
              if (!isChat) ...[
                const HigSectionHeader(
                  title: '用户提示词模板（User）',
                  subtitle: '支持占位符 {title}（文档标题）与 {content}（文档正文）',
                ),
                GlassCard(
                  padding: const EdgeInsets.all(14),
                  child: AppGlassTextField(
                    controller: _user,
                    minLines: 4,
                    maxLines: 8,
                    decoration: const InputDecoration(
                      hintText: '输入用户提示词模板…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ] else
                GlassCard(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.chat_outlined,
                        size: 20,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '自由对话模式',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '聊天页底部的输入框即使用此功能；系统提示词中的 {title} 与 {content} 会在对话开始时自动替换为当前文档。',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: cs.onSurfaceVariant,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
