import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/services/preference_service.dart';
import '../../core/utils/permissions.dart';
import '../../core/theme/liquid_glass.dart';

/// 阅读设置变更类型
enum SettingChange {
  visual,   // 所有视觉变更 → 需要重载WebView
  toggle,   // 自动滚动/常亮/全屏 → 直接应用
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
    Icons.brightness_auto, Icons.light_mode,
    Icons.wb_sunny_outlined, Icons.dark_mode, Icons.nightlight_round,
  ];
}

class FontWeightOption {
  static const int normal = 0;
  static const int medium = 1;
  static const int semibold = 2;
  static const int bold = 3;
  static const labels = ['正常', '中等', '半粗', '加粗'];
  static const values = [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700];
}

class BlockquoteStyle {
  static const int accent = 0;
  static const int subtle = 1;
  static const int modern = 2;
  static const labels = ['强调', '柔和', '现代'];
  static const icons = [Icons.format_quote_outlined, Icons.format_quote, Icons.auto_awesome];
}

class _ReadingSection {
  static const int theme = 0;
  static const int text = 1;
  static const int layout = 2;
  static const int image = 3;
  static const int funcs = 4;
}

/// 阅读设置面板 — 底部弹出增强版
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

  // 自定义字体
  List<String> _customFontNames = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _textSize = double.tryParse(PreferenceService.getDetailTextSize().replaceAll('px', '')) ?? 16;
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
    _customFontNames = PreferenceService.customFontNameList;
  }

  /// 扫描外部字体目录（优先 /sdcard/Fonts）
  Future<void> _scanFonts() async {
    // 先申请权限
    final hasPermission = await requestStoragePermission();

    final dirs = <String>[];
    if (hasPermission) {
      dirs.addAll(['/sdcard/Fonts', '/storage/emulated/0/Fonts']);
    }
    // 备用：外部存储目录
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
            names.add(entity.path.split('/').last.replaceAll(RegExp(r'\.(ttf|otf)$', caseSensitive: false), ''));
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
    setState(() { _customFontNames = names; });
    PreferenceService.setCustomFontNames(names.join('|'));
    PreferenceService.setCustomFontPaths(paths.join('|'));
    _snack('找到 ${names.length} 个字体');
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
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
    widget.onChanged(SettingChange.visual);
  }

  void _saveToggle() {
    PreferenceService.setAutoScroll(_autoScroll);
    PreferenceService.setAutoScrollSpeed(_autoSpeed);
    PreferenceService.setKeepScreenOn(_keepScreenOn);
    PreferenceService.setFullScreen(_fullScreen);
    widget.onChanged(SettingChange.toggle);
  }

  /// 恢复全部阅读设置为默认值（与 PreferenceService 各项 ?? 默认值一致）
  void _resetDefaults() {
    setState(() {
      _textSize = 16; _fontFamily = 0; _lineHeight = 1.8; _fontWeight = 0;
      _codeFontScale = 0.9; _headingScale = 1.0; _readingTheme = ReadingTheme.auto;
      _textAlign = 1; _paraSpacing = 1.0; _pagePadding = 1;
      _firstLineIndent = false; _blockquoteStyle = BlockquoteStyle.accent;
      _imageWidth = 0; _showImages = true; _hanzType = 0; _readingRuler = false;
      _autoScroll = false; _autoSpeed = 2.0; _keepScreenOn = false; _fullScreen = false;
    });
    _saveVisual();
    _saveToggle();
    _snack('已恢复默认设置');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: ListView(
        padding: EdgeInsets.fromLTRB(20, 10, 20, MediaQuery.of(context).padding.bottom + 28),
        children: [
          // ── 拖拽条 ──
          Center(child: Container(width: 40, height: 4,
              decoration: BoxDecoration(color: cs.onSurface.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 12),
          Row(children: [
            Text('阅读设置', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: cs.onSurface)),
            const Spacer(),
            TextButton.icon(
              icon: const Icon(Icons.restart_alt, size: 16),
              label: const Text('恢复默认', style: TextStyle(fontSize: 12)),
              onPressed: _resetDefaults,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 32),
              ),
            ),
          ]),
          const SizedBox(height: 4),

          // ═══ ① 阅读主题 ═══
          _section(_ReadingSection.theme, cs, [
            _chipWrap([
              for (int i = 0; i < ReadingTheme.labels.length; i++)
                AppGlassChoiceChip(
                  avatar: Icon(ReadingTheme.icons[i], size: 16, color: _readingTheme == i ? cs.onPrimaryContainer : null),
                  label: Text(ReadingTheme.labels[i], style: const TextStyle(fontSize: 12)),
                  selected: _readingTheme == i,
                  selectedColor: cs.primaryContainer,
                  onSelected: (_) => setState(() { _readingTheme = i; _saveVisual(); }),
                ),
            ]),
          ]),

          // ═══ ② 文字 ═══
          _section(_ReadingSection.text, cs, [
            // 字号
            _sliderRow(
              label: '字号', cs: cs,
              value: _textSize, min: 12, max: 32, divisions: 10,
              format: (v) => '${v.toInt()}px',
              onChanged: (v) => setState(() => _textSize = v),
              onChangeEnd: (_) => _saveVisual(),
            ),
            const SizedBox(height: 6),
            // 预设字号
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: _presetSizes.map((s) {
              final active = _textSize.toInt() == s;
              return SizedBox(width: 52, height: 30, child: OutlinedButton(
                onPressed: () => setState(() { _textSize = s.toDouble(); _saveVisual(); }),
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.zero, backgroundColor: active ? cs.primaryContainer : null,
                  side: BorderSide(color: active ? cs.primary : cs.outlineVariant),
                ), child: Text('$s', style: TextStyle(fontSize: 12, fontWeight: active ? FontWeight.w600 : null)),
              ));
            }).toList()),
            const SizedBox(height: 10),
            // 字重
            _chipWrap([
              for (int i = 0; i < FontWeightOption.labels.length; i++)
                AppGlassChoiceChip(
                  label: Text(FontWeightOption.labels[i], style: const TextStyle(fontSize: 12)),
                  selected: _fontWeight == i,
                  selectedColor: cs.primaryContainer,
                  onSelected: (_) => setState(() { _fontWeight = i; _saveVisual(); }),
                ),
            ]),
            const SizedBox(height: 10),
            // 字体
            _chipWrap([
              AppGlassChoiceChip(
                label: Text('系统', style: const TextStyle(fontSize: 13)),
                selected: _fontFamily == 0,
                onSelected: (_) => setState(() { _fontFamily = 0; _saveVisual(); }),
              ),
              AppGlassActionChip(
                avatar: const Icon(Icons.folder_open, size: 16),
                label: Text('扫描', style: TextStyle(fontSize: 12, color: cs.primary)),
                onPressed: _scanFonts,
              ),
            ]),
            // 自定义字体列表（可折叠）
            if (_customFontNames.length > 6)
              _buildCollapsibleFonts(cs)
            else ...[
              const SizedBox(height: 4),
              _chipWrap([for (int i = 0; i < _customFontNames.length; i++) _fontChip(i, cs)]),
            ],
            const SizedBox(height: 10),
            // 行高
            _sliderRow(
              label: '行高', cs: cs,
              value: _lineHeight, min: 1.2, max: 2.6, divisions: 14,
              format: (v) => v.toStringAsFixed(1),
              onChanged: (v) => setState(() => _lineHeight = v),
              onChangeEnd: (_) => _saveVisual(),
            ),
            const SizedBox(height: 4),
            // 标题大小
            _sliderRow(
              label: '标题大小', cs: cs,
              value: _headingScale, min: 0.8, max: 1.6, divisions: 8,
              format: (v) => '${v.toStringAsFixed(1)}x',
              onChanged: (v) => setState(() => _headingScale = v),
              onChangeEnd: (_) => _saveVisual(),
            ),
            const SizedBox(height: 4),
            // 代码字号
            _sliderRow(
              label: '代码字号', cs: cs,
              value: _codeFontScale, min: 0.7, max: 1.3, divisions: 12,
              format: (v) => '${v.toStringAsFixed(1)}x',
              onChanged: (v) => setState(() => _codeFontScale = v),
              onChangeEnd: (_) => _saveVisual(),
            ),
          ]),

          // ═══ ③ 布局 ═══
          _section(_ReadingSection.layout, cs, [
            // 对齐
            _segmentedRow('对齐', cs, [
              const ButtonSegment(value: 0, label: Text('左对齐', style: TextStyle(fontSize: 12)), icon: Icon(Icons.format_align_left, size: 16)),
              const ButtonSegment(value: 1, label: Text('两端', style: TextStyle(fontSize: 12)), icon: Icon(Icons.format_align_justify, size: 16)),
            ], _textAlign, (v) => setState(() { _textAlign = v; _saveVisual(); })),
            const SizedBox(height: 8),
            // 段落间距
            _sliderRow(
              label: '段距', cs: cs,
              value: _paraSpacing, min: 0.5, max: 2.5, divisions: 8,
              format: (v) => '${v.toStringAsFixed(1)}x',
              onChanged: (v) => setState(() => _paraSpacing = v),
              onChangeEnd: (_) => _saveVisual(),
            ),
            const SizedBox(height: 8),
            // 页面边距
            _segmentedRow('边距', cs, [
              const ButtonSegment(value: 0, label: Text('窄', style: TextStyle(fontSize: 12)), icon: Icon(Icons.arrow_left, size: 16)),
              const ButtonSegment(value: 1, label: Text('普通', style: TextStyle(fontSize: 12))),
              const ButtonSegment(value: 2, label: Text('宽', style: TextStyle(fontSize: 12)), icon: Icon(Icons.arrow_right, size: 16)),
            ], _pagePadding, (v) => setState(() { _pagePadding = v; _saveVisual(); })),
            const SizedBox(height: 8),
            // 首行缩进
            _switchRow('首行缩进', '中文阅读习惯，每段首行空两格', _firstLineIndent, cs,
              (v) => setState(() { _firstLineIndent = v; _saveVisual(); })),
            const SizedBox(height: 8),
            // 引用块样式
            _chipWrap([
              for (int i = 0; i < BlockquoteStyle.labels.length; i++)
                AppGlassChoiceChip(
                  avatar: Icon(BlockquoteStyle.icons[i], size: 16),
                  label: Text(BlockquoteStyle.labels[i], style: const TextStyle(fontSize: 12)),
                  selected: _blockquoteStyle == i,
                  selectedColor: cs.primaryContainer,
                  onSelected: (_) => setState(() { _blockquoteStyle = i; _saveVisual(); }),
                ),
            ]),
          ]),

          // ═══ ④ 图片 ═══
          _section(_ReadingSection.image, cs, [
            _switchRow('显示图片', '关闭后正文不加载任何图片', _showImages, cs,
              (v) => setState(() { _showImages = v; _saveVisual(); })),
            const SizedBox(height: 4),
            _chipWrap([
              _chip('全宽', 0, _imageWidth, (v) => setState(() { _imageWidth = v; _saveVisual(); }), cs),
              _chip('适中', 1, _imageWidth, (v) => setState(() { _imageWidth = v; _saveVisual(); }), cs),
              _chip('紧凑', 2, _imageWidth, (v) => setState(() { _imageWidth = v; _saveVisual(); }), cs),
            ]),
          ]),

          // ═══ ⑤ 功能 ═══
          _section(_ReadingSection.funcs, cs, [
            // 自动滚动（速度滑块在开启后紧随其下）
            _switchRow('自动滚动', '开启后自动向下滚动，触摸屏幕即暂停', _autoScroll, cs,
              (v) => setState(() { _autoScroll = v; _saveToggle(); })),
            if (_autoScroll) ...[
              const SizedBox(height: 2),
              _sliderRow(
                label: '滚动速度', cs: cs,
                value: _autoSpeed, min: 0.5, max: 5.0, divisions: 9,
                format: (v) => '${v.toStringAsFixed(1)}x',
                onChanged: (v) => setState(() => _autoSpeed = v),
                onChangeEnd: (_) => _saveToggle(),
              ),
            ],
            const SizedBox(height: 8),
            _switchRow('阅读标尺', '横向参考线辅助阅读定位', _readingRuler, cs,
              (v) => setState(() { _readingRuler = v; _saveVisual(); })),
            const SizedBox(height: 8),
            _switchRow('屏幕常亮', '阅读时防止屏幕自动休眠', _keepScreenOn, cs,
              (v) => setState(() { _keepScreenOn = v; _saveToggle(); })),
            const SizedBox(height: 8),
            _switchRow('全屏阅读', '隐藏状态栏与导航栏', _fullScreen, cs,
              (v) => setState(() { _fullScreen = v; _saveToggle(); })),
            const SizedBox(height: 8),
            // 简繁切换
            _segmentedRow('简繁', cs, [
              const ButtonSegment(value: 0, label: Text('简体', style: TextStyle(fontSize: 12))),
              const ButtonSegment(value: 1, label: Text('繁体', style: TextStyle(fontSize: 12))),
            ], _hanzType, (v) => setState(() { _hanzType = v; _saveVisual(); })),
          ]),
        ],
      ),
    );
  }

  // ═══ 排版辅助 ═══

  /// 分区：标题（竖条强调）+ 内容行，末尾补一条分隔线
  Widget _section(int which, ColorScheme cs, List<Widget> children) {
    const titles = ['阅读主题', '文字', '布局', '图片', '功能'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Row(children: [
          Container(width: 3, height: 12, decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(1.5))),
          const SizedBox(width: 6),
          Text(titles[which], style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurface.withValues(alpha: 0.65))),
        ]),
        const SizedBox(height: 8),
        ...children,
        const Divider(height: 24),
      ],
    );
  }

  /// 标签 + 滑块 + 当前值的统一行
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
    return Row(children: [
      SizedBox(width: 64, child: Text(label, style: TextStyle(fontSize: 13, color: cs.onSurface))),
      Expanded(child: AppGlassSlider(
        value: value.clamp(min, max), min: min, max: max, divisions: divisions,
        label: format(value),
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      )),
      SizedBox(width: 52, child: Text(format(value), textAlign: TextAlign.end,
          style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7)))),
    ]);
  }

  /// 标签 + 分段按钮的统一行
  Widget _segmentedRow(String label, ColorScheme cs, List<ButtonSegment<int>> segments,
      int selected, ValueChanged<int> onTap) {
    return Row(children: [
      SizedBox(width: 64, child: Text(label, style: TextStyle(fontSize: 13, color: cs.onSurface))),
      Expanded(child: SegmentedButton<int>(
        segments: segments,
        selected: {selected},
        onSelectionChanged: (v) => onTap(v.first),
        showSelectedIcon: false,
      )),
    ]);
  }

  /// 标题 + 副标题 + 开关的统一行（走 AppGlassSwitch，玻璃主题生效）
  Widget _switchRow(String title, String? subtitle, bool value, ColorScheme cs, ValueChanged<bool> onChanged) {
    return Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(fontSize: 14, color: cs.onSurface)),
        if (subtitle != null)
          Padding(padding: const EdgeInsets.only(top: 2), child: Text(subtitle,
              style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.5)))),
      ])),
      const SizedBox(width: 12),
      AppGlassSwitch(value: value, onChanged: onChanged),
    ]);
  }

  /// chip 组统一外距
  Widget _chipWrap(List<Widget> chips) {
    return Wrap(spacing: 8, runSpacing: 8, children: chips);
  }

  Widget _chip(String label, int value, int current, ValueChanged<int> onTap, ColorScheme cs) {
    final active = current == value;
    return AppGlassChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: active,
      selectedColor: cs.primaryContainer,
      onSelected: (_) => onTap(value),
    );
  }

  /// 单个字体 chip
  Widget _fontChip(int index, ColorScheme cs) {
    final active = _fontFamily == 1 + index;
    return AppGlassChoiceChip(
      label: Text(_customFontNames[index], style: const TextStyle(fontSize: 13)),
      selected: active,
      selectedColor: cs.primaryContainer,
      onSelected: (_) => setState(() { _fontFamily = 1 + index; _saveVisual(); }),
    );
  }

  /// 可折叠的字体列表（超过6个时）
  Widget _buildCollapsibleFonts(ColorScheme cs) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text('自定义字体 (${_customFontNames.length}个)',
            style: TextStyle(fontSize: 13, color: cs.primary)),
        childrenPadding: const EdgeInsets.only(top: 4),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: _chipWrap([
              for (int i = 0; i < _customFontNames.length; i++) _fontChip(i, cs),
            ]),
          ),
        ],
      ),
    );
  }
}
