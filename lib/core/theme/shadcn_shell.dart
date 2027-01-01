import 'package:animations/animations.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// 根据当前 Material 主题生成对应的 shadcn_ui 主题（浅色 / 深色随 Theme 联动）。
ShadThemeData buildAppShadTheme(BuildContext context) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final dark = theme.brightness == Brightness.dark;
  final scheme = ShadColorScheme(
    background: cs.surface,
    foreground: cs.onSurface,
    card: cs.surfaceContainer,
    cardForeground: cs.onSurface,
    popover: cs.surfaceContainerHigh,
    popoverForeground: cs.onSurface,
    primary: cs.primary,
    primaryForeground: cs.onPrimary,
    secondary: cs.secondaryContainer,
    secondaryForeground: cs.onSecondaryContainer,
    muted: cs.surfaceContainerHighest,
    mutedForeground: cs.onSurfaceVariant,
    accent: cs.tertiaryContainer,
    accentForeground: cs.onTertiaryContainer,
    destructive: cs.error,
    destructiveForeground: cs.onError,
    border: cs.outlineVariant,
    input: cs.outlineVariant,
    ring: cs.primary,
    selection: cs.primary.withValues(alpha: 0.3),
  );
  return ShadThemeData(
    brightness: dark ? Brightness.dark : Brightness.light,
    colorScheme: scheme,
    radius: BorderRadius.circular(14),
  );
}

/// 全应用 shadcn_ui 外壳：ShadTheme + 全局 ShadToaster。
/// 放在 MaterialApp.builder 里，Navigator 及其上所有路由都能拿到。
class AppShadShell extends StatelessWidget {
  const AppShadShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ShadTheme(
      data: buildAppShadTheme(context),
      child: ShadToaster(child: child),
    );
  }
}

/// animations 包的 SharedAxis 水平空间转场，兼具层级方向感与流畅过渡。
class AppFluidPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppFluidPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return child;
    }
    return SharedAxisTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      transitionType: SharedAxisTransitionType.horizontal,
      fillColor: Colors.transparent,
      child: child,
    );
  }
}

/// 兼容保留：animations 包的 FadeThrough 页面转场。
class AppFadeThroughPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppFadeThroughPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return child;
    }
    return FadeThroughTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      fillColor: Colors.transparent,
      child: child,
    );
  }
}

/// 全平台统一流体页面转场（iOS/macOS 原生视差手势返回，Android/Desktop 使用水平共享轴动效）。
/// fillColor: Colors.transparent 确保液态玻璃模式下转场不闪白底。
const PageTransitionsTheme appPageTransitionsTheme = PageTransitionsTheme(
  builders: <TargetPlatform, PageTransitionsBuilder>{
    TargetPlatform.android: AppFluidPageTransitionsBuilder(),
    TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.windows: AppFluidPageTransitionsBuilder(),
    TargetPlatform.linux: AppFluidPageTransitionsBuilder(),
    TargetPlatform.fuchsia: AppFluidPageTransitionsBuilder(),
  },
);
