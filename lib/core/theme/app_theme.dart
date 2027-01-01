import 'package:flutter/material.dart' show Color, Brightness;
import '../services/preference_service.dart';

/// 外观模式（明暗）：跟随系统 / 日间 / 夜间
class ThemeModeOption {
  static const int system = 0; // 跟随系统
  static const int light = 1;  // 始终日间
  static const int dark = 2;   // 始终夜间
}

/// 主题样式：与明暗模式相互独立
class ThemeStyleOption {
  static const int material = 0;   // 默认主题
  static const int liquidGlass = 1; // 液态玻璃
}

/// 液态玻璃渲染质量档位
class GlassQualityOption {
  static const int minimal = 0;  // 轻量省电（原生模糊，零自定义着色器）
  static const int standard = 1; // 标准（轻量着色器，推荐默认）
  static const int premium = 2;  // 高画质（完整折射高光着色器）
}

/// 主题变化通知回调
typedef ThemeChangeCallback = void Function();

/// 主题管理：外观模式（_currentTheme）和主题样式（_currentStyle）分开保存。
class AppTheme {
  static int _currentTheme = ThemeModeOption.system;
  static int _currentStyle = ThemeStyleOption.material;
  static int _glassQuality = GlassQualityOption.standard;
  static ThemeChangeCallback? _onChanged;

  /// 当前外观模式：0 跟随系统 / 1 日间 / 2 夜间。
  static int get currentTheme => _currentTheme;

  /// 当前主题样式：0 默认 / 1 液态玻璃。
  static int get currentStyle => _currentStyle;

  /// 当前液态玻璃质量：0 轻量省电 / 1 标准 / 2 高画质。
  static int get glassQuality => _glassQuality;

  static void init() {
    _currentTheme = PreferenceService.getCurrentTheme();
    if (_currentTheme < 0 || _currentTheme > 2) _currentTheme = ThemeModeOption.system;
    _currentStyle = PreferenceService.getThemeStyle();
    if (_currentStyle < 0 || _currentStyle > 1) _currentStyle = ThemeStyleOption.material;
    _glassQuality = PreferenceService.getGlassQuality();
    if (_glassQuality < 0 || _glassQuality > 2) _glassQuality = GlassQualityOption.standard;
  }

  static void setOnChanged(ThemeChangeCallback cb) {
    _onChanged = cb;
  }

  /// 只切换明暗模式（跟随系统 / 日间 / 夜间），不影响主题样式。
  static void setTheme(int theme) {
    if (theme < 0 || theme > 2) return;
    _currentTheme = theme;
    PreferenceService.setCurrentTheme(theme);
    _onChanged?.call();
  }

  /// 只切换主题样式（默认 / 液态玻璃），不影响明暗模式。
  static void setThemeStyle(int style) {
    if (style < 0 || style > 1) return;
    _currentStyle = style;
    PreferenceService.setThemeStyle(style);
    _onChanged?.call();
  }

  /// 切换液态玻璃渲染质量（0 轻量省电 / 1 标准 / 2 高画质）。
  static void setGlassQuality(int quality) {
    if (quality < 0 || quality > 2) return;
    _glassQuality = quality;
    PreferenceService.setGlassQuality(quality);
    _onChanged?.call();
  }

  static void cycleTheme() {
    setTheme((_currentTheme + 1) % 3);
  }

  /// 当前主题样式是否为液态玻璃。
  static bool get isLiquidGlass => _currentStyle == ThemeStyleOption.liquidGlass;

  /// 便于界面展示的组合标签，例如「液态玻璃 · 跟随系统」。
  static String get appearanceLabel {
    switch (_currentTheme) {
      case ThemeModeOption.light:
        return '日间模式';
      case ThemeModeOption.dark:
        return '夜间模式';
      default:
        return '跟随系统';
    }
  }

  static String get styleLabel =>
      isLiquidGlass ? '液态玻璃' : '默认主题';

  static String get glassQualityLabel {
    switch (_glassQuality) {
      case GlassQualityOption.minimal:
        return '轻量省电';
      case GlassQualityOption.premium:
        return '高画质';
      default:
        return '标准';
    }
  }
}

// ═══════════════════════════════════════════════════════════
//  HIG 布局设计令牌（参考 Apple Human Interface Guidelines — Layout）
//  核心原则：视觉层级（重要内容靠上/靠前）、对齐便于扫视、
//  分组表达关联（负空间/容器/分隔线）、渐进披露、控件与内容区分、
//  适应性（安全区/字号缩放）、8pt 网格与 44pt 最小触控行高。
// ═══════════════════════════════════════════════════════════

/// iOS/HIG 布局度量令牌：页边距、组间距、分组卡圆角、最小行高、字阶。
class HIG {
  // ── 间距（8pt 网格）──
  /// 屏幕左右边距（iOS 标准内容边距）
  static const double marginH = 16;
  /// 分组列表段间距（inset grouped section spacing）
  static const double groupSpacing = 14;
  /// 组内行与分隔线的最小间奏
  static const double rowSpacing = 8;

  // ── 尺寸 ──
  /// 最小可触控行高（HIG: 44pt）
  static const double minRowHeight = 44;
  /// 分组卡连续圆角（iOS inset grouped ≈ 10）
  static const double cardRadius = 12;
  /// 弹层/警示框圆角（iOS alert ≈ 14, sheet ≈ 16+）
  static const double dialogRadius = 14;
  static const double sheetRadius = 18;

  // ── iOS 系统分组背景色 ──
  /// systemGroupedBackground
  static const Color groupedBgLight = Color(0xFFF2F2F7);
  static const Color groupedBgDark = Color(0xFF000000);
  /// secondarySystemGroupedBackground（分组卡表面）
  static const Color groupedCardLight = Color(0xFFFFFFFF);
  static const Color groupedCardDark = Color(0xFF1C1C1E);
  /// separator
  static const Color separatorLight = Color(0x4A3C3C43); // 29% 不透明
  static const Color separatorDark = Color(0xA6545458);  // 65% 不透明

  static Color groupedBg(Brightness b) =>
      b == Brightness.dark ? groupedBgDark : groupedBgLight;
  static Color groupedCard(Brightness b) =>
      b == Brightness.dark ? groupedCardDark : groupedCardLight;
  static Color separator(Brightness b) =>
      b == Brightness.dark ? separatorDark : separatorLight;

  // ── iOS 字阶（SF Pro 尺度，pt）──
  static const double largeTitle = 34; // w700
  static const double title1 = 28;     // w700
  static const double title2 = 22;     // w700
  static const double title3 = 20;     // w600
  static const double headline = 17;   // w600
  static const double body = 17;       // w400
  static const double callout = 16;    // w400
  static const double subhead = 15;    // w400
  static const double footnote = 13;   // w400
  static const double caption1 = 12;   // w400
  static const double caption2 = 11;   // w400
}
