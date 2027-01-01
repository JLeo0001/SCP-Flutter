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
  static const int stunning = 2;   // Stunning UI（玻璃拟态 + 物理动效）
}

/// 主题变化通知回调
typedef ThemeChangeCallback = void Function();

/// 主题管理：外观模式（_currentTheme）和主题样式（_currentStyle）分开保存。
class AppTheme {
  static int _currentTheme = ThemeModeOption.system;
  static int _currentStyle = ThemeStyleOption.material;
  static ThemeChangeCallback? _onChanged;

  /// 当前外观模式：0 跟随系统 / 1 日间 / 2 夜间。
  static int get currentTheme => _currentTheme;

  /// 当前主题样式：0 默认 / 1 液态玻璃 / 2 Stunning。
  static int get currentStyle => _currentStyle;

  static void init() {
    _currentTheme = PreferenceService.getCurrentTheme();
    if (_currentTheme < 0 || _currentTheme > 2) _currentTheme = ThemeModeOption.system;
    _currentStyle = PreferenceService.getThemeStyle();
    if (_currentStyle < 0 || _currentStyle > 2) _currentStyle = ThemeStyleOption.material;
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

  /// 只切换主题样式（默认 / 液态玻璃 / Stunning），不影响明暗模式。
  static void setThemeStyle(int style) {
    if (style < 0 || style > 2) return;
    _currentStyle = style;
    PreferenceService.setThemeStyle(style);
    _onChanged?.call();
  }

  static void cycleTheme() {
    setTheme((_currentTheme + 1) % 3);
  }

  /// 当前主题样式是否为液态玻璃。
  static bool get isLiquidGlass => _currentStyle == ThemeStyleOption.liquidGlass;

  /// 当前主题样式是否为 Stunning UI。
  static bool get isStunning => _currentStyle == ThemeStyleOption.stunning;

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

  static String get styleLabel {
    switch (_currentStyle) {
      case ThemeStyleOption.liquidGlass:
        return '液态玻璃';
      case ThemeStyleOption.stunning:
        return 'Stunning';
      default:
        return '默认主题';
    }
  }
}
