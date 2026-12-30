import 'package:animations/animations.dart';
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

/// animations 包的 FadeThrough 页面转场，接入 ThemeData.pageTransitionsTheme。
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
      child: child,
    );
  }
}

/// 所有平台统一使用 FadeThrough 转场。
const PageTransitionsTheme appPageTransitionsTheme = PageTransitionsTheme(
  builders: <TargetPlatform, PageTransitionsBuilder>{
    TargetPlatform.android: AppFadeThroughPageTransitionsBuilder(),
    TargetPlatform.iOS: AppFadeThroughPageTransitionsBuilder(),
    TargetPlatform.macOS: AppFadeThroughPageTransitionsBuilder(),
    TargetPlatform.windows: AppFadeThroughPageTransitionsBuilder(),
    TargetPlatform.linux: AppFadeThroughPageTransitionsBuilder(),
    TargetPlatform.fuchsia: AppFadeThroughPageTransitionsBuilder(),
  },
);
