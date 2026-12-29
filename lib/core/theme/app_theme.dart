import '../services/preference_service.dart';

/// 主题模式
class ThemeModeOption {
  static const int system = 0; // 跟随系统
  static const int light = 1;  // 始终日间
  static const int dark = 2;   // 始终夜间
  static const int liquidGlass = 3; // 液态玻璃（设计参考 bilalgursen/liquid-glass）
}

/// 主题变化通知回调
typedef ThemeChangeCallback = void Function();

/// 主题管理
class AppTheme {
  static int _currentTheme = ThemeModeOption.system;
  static ThemeChangeCallback? _onChanged;

  static int get currentTheme => _currentTheme;

  static void init() {
    _currentTheme = PreferenceService.getCurrentTheme();
  }

  static void setOnChanged(ThemeChangeCallback cb) {
    _onChanged = cb;
  }

  static void setTheme(int theme) {
    _currentTheme = theme;
    PreferenceService.setCurrentTheme(theme);
    _onChanged?.call();
  }

  static void cycleTheme() {
    setTheme((_currentTheme + 1) % 4);
  }

  /// 当前是否为液态玻璃主题。
  static bool get isLiquidGlass => _currentTheme == ThemeModeOption.liquidGlass;
}
