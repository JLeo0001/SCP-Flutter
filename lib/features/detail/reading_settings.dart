import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/services/preference_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';
import '../../core/utils/permissions.dart';

/// 阅读设置变更类型
enum SettingChange {
  visual, // 所有视觉变更 → 需要重载 WebView
  toggle, // 自动滚动/常亮/全屏 → 直接应用
}

/// 阅读主题预设
class ReadingTheme {
  static const int auto = 0;
  static const int light = 1;
  static const int sepia = 2;
  static const int dark = 3;
  static const int pureDark = 4;

  static const labels = ['跟随系统', '浅色', '护眼', '深色', '纯黑'];
  static const icons = [
    Icons.brightness_auto_rounded,
    Icons.light_mode_rounded,
    Icons.menu_book_rounded,
    Icons.dark_mode_rounded,
    Icons.nightlight_round,
  ];
}

class FontWeightOption {
  static const int normal = 0;
  static const int medium = 1;
  static const int semibold = 2;
  static const int bold = 3;
  static const labels = ['正常', '中等', '半粗', '加粗'];
  static const values = [
    FontWeight.w400,
    FontWeight.w500,
    FontWeight.w600,
    FontWeight.w700,
  ];
}

class BlockquoteStyle {
  static const int accent = 0;
  static const int subtle = 1;
  static const int modern = 2;
  static const labels = ['强调', '柔和', '现代'];
  static const icons = [
    Icons.format_quote_outlined,
    Icons.format_quote,
    Icons.auto_awesome,
  ];
}

/// 遵循 Apple HIG Layout 规范的阅读设置面板：
/// - 与目录面板（ReadingTocSheet）保持完全一致的双主题视觉语言（无外层白盒遮挡玻璃）
/// - 顶部拖拽条 + 固定标题栏位于滚动列表之外，拖动顶部即可丝滑收起菜单
/// - 内嵌高对比 HIG 分组卡片 + 轻量触控控件，杜绝 1000+ 字体与多层玻璃着色器卡顿
class ReadingSettingsPanel extends StatefulWidget {
  final void Function(SettingChange type) onChanged;

  const ReadingSettingsPanel({super.key, required this.onChanged});

  @override
  State<ReadingSettingsPanel> createState() => _ReadingSettingsPanelState();
}

class _ReadingSettingsPanelState extends State<ReadingSettingsPanel> {
  // 字体
  double _textSize = 16;
  int _fontFamily = 0;
  double _lineHeight = 1.8;
  int _fontWeight = 0;
  double _codeFontScale = 0.9;
  double _headingScale = 1.0;
  static const _presetSizes = [14, 16, 18, 22];

  // 阅读主题
  int _readingTheme = 0;

  // 布局
  int _textAlign = 1;
  double _paraSpacing = 1.0;
  int _pagePadding = 1;
  bool _firstLineIndent = false;
  int _blockquoteStyle = 0;
  int _imageWidth = 0;

  // 功能
  bool _showImages = true;
  int _hanzType = 0;
  bool _autoScroll = false;
  double _autoSpeed = 2.0;
  bool _keepScreenOn = false;
  bool _fullScreen = false;
  bool _readingRuler = false;
  bool _volumeKeyPaging = false;

  // 自定义字体
  List<String> _customFontNames = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _textSize =
        double.tryParse(PreferenceService.getDetailTextSize().replaceAll('px', '')) ??
            16;
    _fontFamily = PreferenceService.getFontFamily();
    _lineHeight = PreferenceService.getLineHeight();
    _fontWeight = PreferenceService.getFontWeight();
    _codeFontScale = PreferenceService.getCodeFontScale();
    _headingScale = PreferenceService.getHeadingScale();
    _readingTheme = PreferenceService.getReadingTheme();
    _textAlign = PreferenceService.getTextAlign();
    _paraSpacing = PreferenceService.getParagraphSpacing();
    _pagePadding = PreferenceService.getPagePadding();
    _firstLineIndent = PreferenceService.getFirstLineIndent();
    _blockquoteStyle = PreferenceService.getBlockquoteStyle();
    _imageWidth = PreferenceService.getImageWidth();
    _showImages = PreferenceService.getShowImages();
    _hanzType = PreferenceService.getHanzType();
    _autoScroll = PreferenceService.getAutoScroll();
    _autoSpeed = PreferenceService.getAutoScrollSpeed();
    _keepScreenOn = PreferenceService.getKeepScreenOn();
    _fullScreen = PreferenceService.getFullScreen();
    _readingRuler = PreferenceService.getReadingRuler();
    _volumeKeyPaging = PreferenceService.getVolumeKeyPaging();
    _customFontNames = PreferenceService.customFontNameList;
  }

  String get _currentFontLabel {
    if (_fontFamily == 0) return '系统默认';
    final idx = _fontFamily - 1;
    if (idx >= 0 && idx < _customFontNames.length) {
      return _customFontNames[idx];
    }
    return '系统默认';
  }

  /// 扫描外部字体目录（优先 /sdcard/Fonts）
  Future<void> _scanFonts() async {
    final hasPermission = await requestStoragePermission();

    final dirs = <String>[];
    if (hasPermission) {
      dirs.addAll(['/sdcard/Fonts', '/storage/emulated/0/Fonts']);
    }
    try {
      final extDirs = await getExternalStorageDirectories();
      if (extDirs != null) {
        for (final d in extDirs) {
          dirs.add('${d.path}/Fonts');
          break;
        }
      }
    } catch (_) {}

    final names = <String>[];
    final paths = <String>[];
    for (final dirPath in dirs) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      try {
        await for (final entity in dir.list()) {
          final path = entity.path.toLowerCase();
          if (path.endsWith('.ttf') || path.endsWith('.otf')) {
            names.add(
              entity.path
                  .split('/')
                  .last
                  .replaceAll(RegExp(r'\.(ttf|otf)$', caseSensitive: false), ''),
            );
            paths.add(entity.path);
          }
        }
      } catch (_) {}
    }
    if (names.isEmpty) {
      final msg = hasPermission
          ? '未在 /sdcard/Fonts/ 找到字体'
          : '需要存储权限才能扫描字体，请在设置中授予';
      _snack(msg);
      return;
    }
    setState(() => _customFontNames = names);
    PreferenceService.setCustomFontNames(names.join('|'));
    PreferenceService.setCustomFontPaths(paths.join('|'));
    _snack('找到 ${names.length} 个字体');
  }

  /// 虚拟化字体选择弹层：即便扫描出 1000+ 本地字体也能零卡顿搜索选择
  Future<void> _openFontPicker() async {
    final search = TextEditingController();
    final picked = await showAppGlassBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.75,
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final cs = Theme.of(ctx).colorScheme;
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final glass = ctx.liquidGlass.enabled;
          final q = search.text.trim().toLowerCase();
          final matches = <(int, String)>[
            if (q.isEmpty || '系统默认'.contains(q)) (0, '系统默认'),
            for (var i = 0; i < _customFontNames.length; i++)
              if (q.isEmpty || _customFontNames[i].toLowerCase().contains(q))
                (i + 1, _customFontNames[i]),
          ];
          final cardBg = glass
              ? cs.surface.withValues(alpha: isDark ? 0.84 : 0.88)
              : cs.surfaceContainerLowest;
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '选择阅读字体（共 ${_customFontNames.length + 1} 个）',
                        style: Theme.of(ctx)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    AppGlassIconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                AppGlassTextField(
                  controller: search,
                  decoration: const InputDecoration(
                    hintText: '搜索字体名称…',
                    prefixIcon: Icon(Icons.search, size: 20),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (_) => setModal(() {}),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: matches.isEmpty
                      ? Center(
                          child: Text(
                            '没有匹配的字体',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                        )
                      : Container(
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.1)
                                  : Colors.black.withValues(alpha: 0.06),
                              width: 0.5,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: ListView.separated(
                              physics: const BouncingScrollPhysics(),
                              itemCount: matches.length,
                              separatorBuilder: (_, __) => Divider(
                                height: 0.5,
                                thickness: 0.5,
                                indent: 16,
                                endIndent: 16,
                                color: HIG.separator(Theme.of(ctx).brightness),
                              ),
                              itemBuilder: (_, idx) {
                                final (val, name) = matches[idx];
                                final selected = val == _fontFamily;
                                return InkWell(
                                  onTap: () => Navigator.pop(ctx, val),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 13,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: selected
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                              color: selected
                                                  ? cs.primary
                                                  : cs.onSurface,
                                            ),
                                          ),
                                        ),
                                        if (selected)
                                          Icon(
                                            Icons.check_rounded,
                                            size: 19,
                                            color: cs.primary,
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    ).whenComplete(search.dispose);

    if (picked != null && mounted) {
      setState(() => _fontFamily = picked);
      _saveVisual();
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  void _saveVisual() {
    PreferenceService.setDetailTextSize('${_textSize.toInt()}px');
    PreferenceService.setFontFamily(_fontFamily);
    PreferenceService.setLineHeight(_lineHeight);
    PreferenceService.setFontWeight(_fontWeight);
    PreferenceService.setCodeFontScale(_codeFontScale);
    PreferenceService.setHeadingScale(_headingScale);
    PreferenceService.setReadingTheme(_readingTheme);
    PreferenceService.setTextAlign(_textAlign);
    PreferenceService.setParagraphSpacing(_paraSpacing);
    PreferenceService.setPagePadding(_pagePadding);
    PreferenceService.setFirstLineIndent(_firstLineIndent);
    PreferenceService.setBlockquoteStyle(_blockquoteStyle);
    PreferenceService.setImageWidth(_imageWidth);
    PreferenceService.setShowImages(_showImages);
    PreferenceService.setHanzType(_hanzType);
    PreferenceService.setReadingRuler(_readingRuler);
    PreferenceService.setVolumeKeyPaging(_volumeKeyPaging);
    widget.onChanged(SettingChange.visual);
  }

  void _saveToggle() {
    PreferenceService.setAutoScroll(_autoScroll);
    PreferenceService.setAutoScrollSpeed(_autoSpeed);
    PreferenceService.setKeepScreenOn(_keepScreenOn);
    PreferenceService.setFullScreen(_fullScreen);
    widget.onChanged(SettingChange.toggle);
  }

  /// 恢复全部阅读设置为默认值
  void _resetDefaults() {
    HapticFeedback.lightImpact();
    setState(() {
      _textSize = 16;
      _fontFamily = 0;
      _lineHeight = 1.8;
      _fontWeight = 0;
      _codeFontScale = 0.9;
      _headingScale = 1.0;
      _readingTheme = ReadingTheme.auto;
      _textAlign = 1;
      _paraSpacing = 1.0;
      _pagePadding = 1;
      _firstLineIndent = false;
      _blockquoteStyle = BlockquoteStyle.accent;
      _imageWidth = 0;
      _showImages = true;
      _hanzType = 0;
      _readingRuler = false;
      _volumeKeyPaging = false;
      _autoScroll = false;
      _autoSpeed = 2.0;
      _keepScreenOn = false;
      _fullScreen = false;
    });
    _saveVisual();
    _saveToggle();
    _snack('已恢复默认设置');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final glass = context.liquidGlass.enabled;

    // 与 ReadingTocSheet 完全一致的内嵌分组卡片视觉令牌
    final groupBg = glass
        ? cs.surface.withValues(alpha: isDark ? 0.84 : 0.88)
        : cs.surfaceContainerLowest;
    final groupBorder = isDark
        ? Colors.white.withValues(alpha: glass ? 0.12 : 0.08)
        : Colors.black.withValues(alpha: glass ? 0.08 : 0.06);
    final sepColor = glass
        ? cs.onSurfaceVariant.withValues(alpha: 0.14)
        : HIG.separator(theme.brightness);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── 固定顶部标题栏（位于滚动区域之外，拖动此处或顶部横杠可顺滑收起弹层） ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 10),
          child: Row(
            children: [
              Text(
                '阅读设置',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest
                      .withValues(alpha: glass ? 0.72 : 0.85),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${ReadingTheme.labels[_readingTheme]} · ${_textSize.toInt()}px',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _resetDefaults,
                icon: Icon(Icons.restart_alt_rounded, size: 16, color: cs.primary),
                label: Text(
                  '恢复默认',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: cs.primary,
                  ),
                ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => Navigator.pop(context),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: cs.surfaceContainerHighest
                        .withValues(alpha: glass ? 0.75 : 0.85),
                  ),
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),

        // ── 可滚动 HIG Inset Grouped 设置主体 ──
        Flexible(
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              14,
              2,
              14,
              MediaQuery.paddingOf(context).bottom + 24,
            ),
            children: [
              // ① 外观主题
              _sectionLabel('外观主题', cs),
              _groupCard(
                bg: groupBg,
                border: groupBorder,
                sepColor: sepColor,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    child: _buildThemeSwatches(cs, isDark),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // ② 文字与排版
              _sectionLabel('文字与排版', cs),
              _groupCard(
                bg: groupBg,
                border: groupBorder,
                sepColor: sepColor,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _sliderRow(
                          label: '字号',
                          cs: cs,
                          value: _textSize,
                          min: 12,
                          max: 32,
                          divisions: 10,
                          format: (v) => '${v.toInt()}px',
                          onChanged: (v) => setState(() => _textSize = v),
                          onChangeEnd: (_) => _saveVisual(),
                        ),
                        const SizedBox(height: 8),
                        _pillSelector<int>(
                          cs: cs,
                          options: [
                            for (final s in _presetSizes) (value: s, label: '${s}px'),
                          ],
                          selected: _textSize.toInt(),
                          onSelected: (s) {
                            setState(() => _textSize = s.toDouble());
                            _saveVisual();
                          },
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 56,
                          child: Text(
                            '字重',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _pillSelector<int>(
                            cs: cs,
                            options: [
                              for (var i = 0; i < FontWeightOption.labels.length; i++)
                                (value: i, label: FontWeightOption.labels[i]),
                            ],
                            selected: _fontWeight,
                            onSelected: (v) {
                              setState(() => _fontWeight = v);
                              _saveVisual();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 字体选择行（虚拟化弹窗支持 1000+ 本地字体零卡顿）
                  InkWell(
                    onTap: _openFontPicker,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          Text(
                            '字体',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _customFontNames.isEmpty
                                  ? _currentFontLabel
                                  : '$_currentFontLabel（共 ${_customFontNames.length} 个）',
                              textAlign: TextAlign.end,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 19,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: _scanFonts,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: cs.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.folder_open_rounded,
                                    size: 14,
                                    color: cs.primary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '扫描',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: cs.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    child: _sliderRow(
                      label: '行高',
                      cs: cs,
                      value: _lineHeight,
                      min: 1.2,
                      max: 2.6,
                      divisions: 14,
                      format: (v) => v.toStringAsFixed(1),
                      onChanged: (v) => setState(() => _lineHeight = v),
                      onChangeEnd: (_) => _saveVisual(),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    child: _sliderRow(
                      label: '标题缩放',
                      cs: cs,
                      value: _headingScale,
                      min: 0.8,
                      max: 1.6,
                      divisions: 8,
                      format: (v) => '${v.toStringAsFixed(1)}x',
                      onChanged: (v) => setState(() => _headingScale = v),
                      onChangeEnd: (_) => _saveVisual(),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    child: _sliderRow(
                      label: '代码字号',
                      cs: cs,
                      value: _codeFontScale,
                      min: 0.7,
                      max: 1.3,
                      divisions: 12,
                      format: (v) => '${v.toStringAsFixed(1)}x',
                      onChanged: (v) => setState(() => _codeFontScale = v),
                      onChangeEnd: (_) => _saveVisual(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // ③ 页面布局
              _sectionLabel('页面布局', cs),
              _groupCard(
                bg: groupBg,
                border: groupBorder,
                sepColor: sepColor,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 64,
                          child: Text(
                            '对齐',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _pillSelector<int>(
                            cs: cs,
                            options: const [
                              (value: 0, label: '左对齐'),
                              (value: 1, label: '两端对齐'),
                            ],
                            selected: _textAlign,
                            onSelected: (v) {
                              setState(() => _textAlign = v);
                              _saveVisual();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 64,
                          child: Text(
                            '边距',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _pillSelector<int>(
                            cs: cs,
                            options: const [
                              (value: 0, label: '紧凑'),
                              (value: 1, label: '标准'),
                              (value: 2, label: '宽敞'),
                            ],
                            selected: _pagePadding,
                            onSelected: (v) {
                              setState(() => _pagePadding = v);
                              _saveVisual();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    child: _sliderRow(
                      label: '段落间距',
                      cs: cs,
                      value: _paraSpacing,
                      min: 0.5,
                      max: 2.5,
                      divisions: 8,
                      format: (v) => '${v.toStringAsFixed(1)}x',
                      onChanged: (v) => setState(() => _paraSpacing = v),
                      onChangeEnd: (_) => _saveVisual(),
                    ),
                  ),
                  _switchRow(
                    title: '首行缩进',
                    subtitle: '符合中文阅读习惯，每段首行空两格',
                    value: _firstLineIndent,
                    cs: cs,
                    onChanged: (v) {
                      setState(() => _firstLineIndent = v);
                      _saveVisual();
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 64,
                          child: Text(
                            '引用块',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _pillSelector<int>(
                            cs: cs,
                            options: [
                              for (var i = 0; i < BlockquoteStyle.labels.length; i++)
                                (value: i, label: BlockquoteStyle.labels[i]),
                            ],
                            selected: _blockquoteStyle,
                            onSelected: (v) {
                              setState(() => _blockquoteStyle = v);
                              _saveVisual();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // ④ 图片显示
              _sectionLabel('图片显示', cs),
              _groupCard(
                bg: groupBg,
                border: groupBorder,
                sepColor: sepColor,
                children: [
                  _switchRow(
                    title: '显示图片',
                    subtitle: '关闭后正文不加载图片，节省流量',
                    value: _showImages,
                    cs: cs,
                    onChanged: (v) {
                      setState(() => _showImages = v);
                      _saveVisual();
                    },
                  ),
                  if (_showImages)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 64,
                            child: Text(
                              '图片宽度',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                          Expanded(
                            child: _pillSelector<int>(
                              cs: cs,
                              options: const [
                                (value: 0, label: '全宽'),
                                (value: 1, label: '适中'),
                                (value: 2, label: '紧凑'),
                              ],
                              selected: _imageWidth,
                              onSelected: (v) {
                                setState(() => _imageWidth = v);
                                _saveVisual();
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),

              // ⑤ 阅读辅助
              _sectionLabel('阅读辅助', cs),
              _groupCard(
                bg: groupBg,
                border: groupBorder,
                sepColor: sepColor,
                children: [
                  _switchRow(
                    title: '自动滚动',
                    subtitle: '开启后自动向下滚动，触摸屏幕即暂停',
                    value: _autoScroll,
                    cs: cs,
                    onChanged: (v) {
                      setState(() => _autoScroll = v);
                      _saveToggle();
                    },
                  ),
                  if (_autoScroll)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                      child: _sliderRow(
                        label: '滚动速度',
                        cs: cs,
                        value: _autoSpeed,
                        min: 0.5,
                        max: 5.0,
                        divisions: 9,
                        format: (v) => '${v.toStringAsFixed(1)}x',
                        onChanged: (v) => setState(() => _autoSpeed = v),
                        onChangeEnd: (_) => _saveToggle(),
                      ),
                    ),
                  _switchRow(
                    title: '阅读标尺',
                    subtitle: '横向参考线辅助长文视觉定位',
                    value: _readingRuler,
                    cs: cs,
                    onChanged: (v) {
                      setState(() => _readingRuler = v);
                      _saveVisual();
                    },
                  ),
                  _switchRow(
                    title: '屏幕常亮',
                    subtitle: '阅读期间防止屏幕自动息屏',
                    value: _keepScreenOn,
                    cs: cs,
                    onChanged: (v) {
                      setState(() => _keepScreenOn = v);
                      _saveToggle();
                    },
                  ),
                  _switchRow(
                    title: '全屏阅读',
                    subtitle: '隐藏系统状态栏与导航栏',
                    value: _fullScreen,
                    cs: cs,
                    onChanged: (v) {
                      setState(() => _fullScreen = v);
                      _saveToggle();
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 64,
                          child: Text(
                            '简繁转换',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _pillSelector<int>(
                            cs: cs,
                            options: const [
                              (value: 0, label: '简体中文'),
                              (value: 1, label: '繁体中文'),
                            ],
                            selected: _hanzType,
                            onSelected: (v) {
                              setState(() => _hanzType = v);
                              _saveVisual();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── HIG 视觉组件辅助 ──

  Widget _sectionLabel(String text, ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: cs.onSurfaceVariant,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _groupCard({
    required Color bg,
    required Color border,
    required Color sepColor,
    required List<Widget> children,
  }) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i < children.length - 1) {
        items.add(
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: 14,
            endIndent: 14,
            color: sepColor,
          ),
        );
      }
    }
    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border, width: 0.5),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: items,
        ),
      ),
    );
  }

  Widget _buildThemeSwatches(ColorScheme cs, bool isDark) {
    final swatches = <({int id, String label, Color bg, Color fg, IconData? icon})>[
      (
        id: ReadingTheme.auto,
        label: '跟随系统',
        bg: isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EE),
        fg: cs.onSurface,
        icon: Icons.brightness_auto_rounded,
      ),
      (
        id: ReadingTheme.light,
        label: '浅色',
        bg: const Color(0xFFFFFFFF),
        fg: const Color(0xFF1C1C1E),
        icon: null,
      ),
      (
        id: ReadingTheme.sepia,
        label: '护眼',
        bg: const Color(0xFFF4ECD8),
        fg: const Color(0xFF4A3B28),
        icon: null,
      ),
      (
        id: ReadingTheme.dark,
        label: '深色',
        bg: const Color(0xFF1E1E22),
        fg: const Color(0xFFE5E5EA),
        icon: null,
      ),
      (
        id: ReadingTheme.pureDark,
        label: '纯黑',
        bg: const Color(0xFF000000),
        fg: const Color(0xFFD1D1D6),
        icon: null,
      ),
    ];

    return Row(
      children: [
        for (var i = 0; i < swatches.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: _themeSwatchCard(
              swatch: swatches[i],
              selected: _readingTheme == swatches[i].id,
              cs: cs,
            ),
          ),
        ],
      ],
    );
  }

  Widget _themeSwatchCard({
    required ({int id, String label, Color bg, Color fg, IconData? icon}) swatch,
    required bool selected,
    required ColorScheme cs,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _readingTheme = swatch.id);
        _saveVisual();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        decoration: BoxDecoration(
          color: swatch.bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? cs.primary
                : cs.outlineVariant.withValues(alpha: 0.45),
            width: selected ? 2.0 : 0.75,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (swatch.icon != null)
              Icon(swatch.icon, size: 17, color: swatch.fg)
            else
              Text(
                'Aa',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: swatch.fg,
                  height: 1.2,
                ),
              ),
            const SizedBox(height: 4),
            Text(
              swatch.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: swatch.fg.withValues(alpha: 0.88),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 轻量高帧率 HIG 分段胶囊选择器（避免在弹窗内堆叠多个独立玻璃着色器）
  Widget _pillSelector<T>({
    required ColorScheme cs,
    required List<({T value, String label})> options,
    required T selected,
    required ValueChanged<T> onSelected,
  }) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          for (final opt in options)
            Expanded(
              child: GestureDetector(
                onTap: () {
                  if (opt.value == selected) return;
                  HapticFeedback.selectionClick();
                  onSelected(opt.value);
                },
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                  decoration: BoxDecoration(
                    color: opt.value == selected
                        ? cs.primary
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8.5),
                  ),
                  child: Center(
                    child: Text(
                      opt.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: opt.value == selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: opt.value == selected
                            ? cs.onPrimary
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 标签 + 滑块 + 等宽数字读数
  Widget _sliderRow({
    required String label,
    required ColorScheme cs,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String Function(double) format,
    required ValueChanged<double> onChanged,
    ValueChanged<double>? onChangeEnd,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              color: cs.onSurface,
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            format(value),
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: cs.primary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  /// HIG 开关设置行
  Widget _switchRow({
    required String title,
    String? subtitle,
    required bool value,
    required ColorScheme cs,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            AppGlassSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}
