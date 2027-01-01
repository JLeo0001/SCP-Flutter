import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'shadcn_shell.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

/// Liquid Glass UI 的 Flutter 版实现。
///
/// 设计参考：https://github.com/bilalgursen/liquid-glass （MIT）
/// 原库是 React 19 + Tailwind v4 + WebGL2 的玻璃组件集，含 lens 折射引擎；
/// Flutter 端按其设计令牌与组件语义重建：
///   - 令牌：surface / track / accent / frostCenter / frostEdge / text / textMuted / well
///   - 材质：liquid（清透、暗页带 1px 白边）、frosted（磨砂 10px）、hybrid（磨砂 + 更亮边缘）、clear
///   - 组件：GlassCard、GlassButton、GlassTabs、GlassTabBar、GlassSwitch、GlassCheckbox
/// 渲染用分层色调、渐变高光、边缘高光与弹性按压动画实现；
/// 为保证滚动/转场时稳定，不使用 BackdropFilter 实时模糊，也未包含 WebGL2 的折射 / 虹散管线。

// ─────────────────────────── Tokens ───────────────────────────

/// 与 `controls/glass/tokens.ts` 对应的明暗令牌。
@immutable
class GlassTokens {
  const GlassTokens({
    required this.surface,
    required this.track,
    required this.accent,
    required this.accentDeep,
    required this.frostCenter,
    required this.frostEdge,
    required this.text,
    required this.textMuted,
    required this.well,
  });

  final Color surface;
  final Color track;
  final Color accent;
  final Color accentDeep;
  final Color frostCenter;
  final Color frostEdge;
  final Color text;
  final Color textMuted;
  final Color well;

  static const light = GlassTokens(
    surface: Color(0xFFDEDFE2),
    track: Color(0xFFC6C5C9),
    accent: Color(0xFF3291FF),
    accentDeep: Color(0xFF02458F),
    frostCenter: Color(0xFFF9FAFC),
    frostEdge: Color(0xFFE2E4E9),
    text: Color(0xFF1D1D1F),
    textMuted: Color(0xFF6E6E75),
    well: Color(0x0E000000),
  );

  static const dark = GlassTokens(
    surface: Color(0xFF17181C),
    track: Color(0xFF34353B),
    accent: Color(0xFF3291FF),
    accentDeep: Color(0xFF02458F),
    frostCenter: Color(0xFF2A2C31),
    frostEdge: Color(0xFF1C1D21),
    text: Color(0xFFF5F5F7),
    textMuted: Color(0xFF8D8D95),
    well: Color(0x0FFFFFFF),
  );

  static GlassTokens of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static GlassTokens lerp(GlassTokens a, GlassTokens b, double t) {
    return GlassTokens(
      surface: Color.lerp(a.surface, b.surface, t) ?? a.surface,
      track: Color.lerp(a.track, b.track, t) ?? a.track,
      accent: Color.lerp(a.accent, b.accent, t) ?? a.accent,
      accentDeep: Color.lerp(a.accentDeep, b.accentDeep, t) ?? a.accentDeep,
      frostCenter: Color.lerp(a.frostCenter, b.frostCenter, t) ?? a.frostCenter,
      frostEdge: Color.lerp(a.frostEdge, b.frostEdge, t) ?? a.frostEdge,
      text: Color.lerp(a.text, b.text, t) ?? a.text,
      textMuted: Color.lerp(a.textMuted, b.textMuted, t) ?? a.textMuted,
      well: Color.lerp(a.well, b.well, t) ?? a.well,
    );
  }
}

/// 玻璃主题参数，挂在 `ThemeData.extensions` 上。
/// 将应用设置中的玻璃质量档位映射为 `liquid_glass_widgets` 的渲染质量。
lg.GlassQuality resolveAppGlassQuality(int option) {
  switch (option) {
    case GlassQualityOption.minimal:
      return lg.GlassQuality.minimal;
    case GlassQualityOption.premium:
      return lg.GlassQuality.premium;
    default:
      return lg.GlassQuality.standard;
  }
}

@immutable
class LiquidGlassTheme extends ThemeExtension<LiquidGlassTheme> {
  const LiquidGlassTheme({
    required this.enabled,
    required this.mode,
    required this.tokens,
    this.quality = lg.GlassQuality.standard,
  });

  final bool enabled;
  final Brightness mode;
  final GlassTokens tokens;
  final lg.GlassQuality quality;

  /// 滚动列表内密集组件使用的安全质量（高画质在滚动容器内降级为 standard 以保证帧率与渲染稳定）。
  lg.GlassQuality get scrollableQuality =>
      quality == lg.GlassQuality.premium ? lg.GlassQuality.standard : quality;

  static LiquidGlassTheme fallback(Brightness brightness) => LiquidGlassTheme(
        enabled: false,
        mode: brightness,
        tokens: GlassTokens.of(brightness),
        quality: resolveAppGlassQuality(AppTheme.glassQuality),
      );

  @override
  LiquidGlassTheme copyWith({
    bool? enabled,
    Brightness? mode,
    GlassTokens? tokens,
    lg.GlassQuality? quality,
  }) {
    return LiquidGlassTheme(
      enabled: enabled ?? this.enabled,
      mode: mode ?? this.mode,
      tokens: tokens ?? this.tokens,
      quality: quality ?? this.quality,
    );
  }

  @override
  LiquidGlassTheme lerp(ThemeExtension<LiquidGlassTheme>? other, double t) {
    if (other is! LiquidGlassTheme) return this;
    return LiquidGlassTheme(
      enabled: t < 0.5 ? enabled : other.enabled,
      mode: t < 0.5 ? mode : other.mode,
      tokens: GlassTokens.lerp(tokens, other.tokens, t),
      quality: t < 0.5 ? quality : other.quality,
    );
  }
}

/// 从当前 Theme 取玻璃参数；非玻璃主题下返回按亮度推导的默认值。
extension LiquidGlassContext on BuildContext {
  LiquidGlassTheme get liquidGlass {
    final theme = Theme.of(this);
    return theme.extension<LiquidGlassTheme>() ??
        LiquidGlassTheme.fallback(theme.brightness);
  }

  /// 液态玻璃全悬浮模式下，滚动视图顶部起始内边距（自动避让悬浮顶栏与状态栏）。
  double get glassFloatingTopInset =>
      liquidGlass.enabled ? MediaQuery.paddingOf(this).top : 0.0;

  /// 液态玻璃全悬浮模式下，主 Tab 页面滚动视图底部留白（避让悬浮底栏胶囊）。
  double get glassFloatingBottomInset =>
      liquidGlass.enabled ? MediaQuery.paddingOf(this).bottom + 92.0 : 0.0;
}

// ─────────────────────────── ThemeData ───────────────────────────

/// 构建液态玻璃主题（令牌与组件样式参考 bilalgursen/liquid-glass）。
ThemeData buildLiquidGlassTheme(ColorScheme cs, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final t = GlassTokens.of(brightness);
  final scheme = cs.copyWith(
    primary: t.accent,
    onPrimary: Colors.white,
    secondary: t.accentDeep,
    onSecondary: Colors.white,
    surface: t.surface,
    onSurface: t.text,
    onSurfaceVariant: t.textMuted,
  );
  final glass = LiquidGlassTheme(
    enabled: true,
    mode: brightness,
    tokens: t,
    quality: resolveAppGlassQuality(AppTheme.glassQuality),
  );
  final rim = dark
      ? Colors.white.withValues(alpha: 0.16)
      : Colors.black.withValues(alpha: 0.06);
  // 无 WebGL 时的静态回退色：浅色 85% 白，深色 62% #282828（对应 GlassCard 的 TINT / DARK）。
  final cardFill = dark
      ? const Color(0xFF282828).withValues(alpha: 0.62)
      : Colors.white.withValues(alpha: 0.85);
  final frostPanel = t.frostCenter.withValues(alpha: 0.94);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    pageTransitionsTheme: appPageTransitionsTheme,
    extensions: <ThemeExtension<dynamic>>[glass],
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      foregroundColor: t.text,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: frostPanel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(left: Radius.circular(28)),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: t.accent,
      unselectedLabelColor: t.textMuted,
      indicatorColor: t.accent,
      dividerColor: Colors.transparent,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.transparent,
      indicatorColor: dark
          ? Colors.white.withValues(alpha: 0.14)
          : Colors.white.withValues(alpha: 0.72),
      indicatorShape: const StadiumBorder(),
      selectedIconTheme: IconThemeData(color: t.accent),
      unselectedIconTheme: IconThemeData(color: t.textMuted),
      selectedLabelTextStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: t.accent,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontSize: 12,
        color: t.textMuted,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: cardFill,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: dark
            ? BorderSide(color: Colors.white.withValues(alpha: 0.45))
            : BorderSide.none,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: frostPanel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: rim),
      ),
      titleTextStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: t.text,
      ),
      contentTextStyle: TextStyle(fontSize: 15, color: t.textMuted),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: frostPanel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.well,
      hintStyle: TextStyle(color: t.textMuted.withValues(alpha: 0.8)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: rim),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: rim),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: t.accent.withValues(alpha: 0.9), width: 1.4),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: t.textMuted.withValues(alpha: 0.16),
      thickness: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark
          ? t.frostCenter.withValues(alpha: 0.95)
          : Colors.white.withValues(alpha: 0.95),
      contentTextStyle: TextStyle(color: t.text, fontSize: 14),
      actionTextColor: t.accent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      elevation: 0,
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith<Color?>((states) {
        return states.contains(WidgetState.selected) ? t.accent : t.track;
      }),
      trackOutlineColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      thumbColor: WidgetStateProperty.resolveWith<Color?>((states) {
        return states.contains(WidgetState.selected) ? Colors.white : t.frostCenter;
      }),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith<Color?>((states) {
        return states.contains(WidgetState.selected) ? t.accent : Colors.transparent;
      }),
      checkColor: const WidgetStatePropertyAll<Color>(Colors.white),
      side: BorderSide(color: t.textMuted.withValues(alpha: 0.6), width: 1.4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: t.accent,
      inactiveTrackColor: t.track,
      thumbColor: Colors.white,
      overlayColor: t.accent.withValues(alpha: 0.12),
      trackHeight: 6,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.accent,
        foregroundColor: Colors.white,
        elevation: 0,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: t.frostCenter,
        foregroundColor: t.text,
        elevation: 0,
        shadowColor: Colors.transparent,
        side: BorderSide(color: rim),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: t.text,
        side: BorderSide(color: rim),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: t.accent,
        shape: const StadiumBorder(),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: t.text),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: t.accent,
      foregroundColor: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: dark
          ? Colors.white.withValues(alpha: 0.10)
          : Colors.white.withValues(alpha: 0.55),
      side: BorderSide(color: rim),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(color: t.text, fontSize: 13),
      secondaryLabelStyle: TextStyle(color: t.text, fontSize: 13),
      selectedColor: t.accent.withValues(alpha: 0.22),
      checkmarkColor: t.accent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: frostPanel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: rim),
      ),
      textStyle: TextStyle(color: t.text, fontSize: 15),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: frostPanel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: rim),
      ),
      textStyle: TextStyle(color: t.text, fontSize: 12),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith<Color?>((states) {
        return states.contains(WidgetState.selected) ? t.accent : t.textMuted;
      }),
    ),
    listTileTheme: ListTileThemeData(
      textColor: t.text,
      iconColor: t.textMuted,
      selectedColor: t.accent,
      selectedTileColor: t.accent.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: t.accent,
      linearTrackColor: t.track,
      circularTrackColor: t.track,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.transparent,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      indicatorShape: const StadiumBorder(),
      labelTextStyle: WidgetStatePropertyAll<TextStyle>(
        TextStyle(fontSize: 12, color: t.textMuted),
      ),
    ),
  );
}

// ─────────────────────────── Backdrop ───────────────────────────

/// 玻璃主题的页面背景：以令牌 surface 为底，叠加低频的 accent / frost 色团。
class LiquidGlassBackdrop extends StatelessWidget {
  const LiquidGlassBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final glassTheme = context.liquidGlass;
    final t = glassTheme.tokens;
    final q = glassTheme.quality;
    return lg.GlassTheme(
      data: lg.GlassThemeData(
        light: lg.GlassThemeVariant.light.copyWith(quality: q),
        dark: lg.GlassThemeVariant.dark.copyWith(quality: q),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 静态背景：不再逐帧重绘，避免与滚动/转场叠加重排导致闪烁。
          RepaintBoundary(
            child: CustomPaint(
              painter: _GlassBackdropPainter(t: 0.22, tokens: t),
              child: const SizedBox.expand(),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _GlassBackdropPainter extends CustomPainter {
  _GlassBackdropPainter({required this.t, required this.tokens});

  final double t;
  final GlassTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tokens.surface,
            Color.lerp(tokens.surface, tokens.frostEdge, 0.55) ?? tokens.surface,
            Color.lerp(tokens.surface, tokens.accent, 0.10) ?? tokens.surface,
          ],
        ).createShader(rect),
    );

    final blobs = <Color>[
      tokens.accent,
      tokens.accentDeep,
      tokens.frostCenter,
      tokens.accent,
    ];
    final angle = t * math.pi * 2;
    for (var i = 0; i < blobs.length; i++) {
      final phase = angle + i * 1.6;
      final cx = size.width * (0.5 + 0.40 * math.sin(phase + i * 0.8));
      final cy = size.height * (0.40 + 0.32 * math.cos(phase * 0.8 + i * 1.2));
      final radius = size.shortestSide * (0.48 + 0.08 * math.sin(phase * 0.7));
      final center = Offset(cx, cy);
      final strong = i == 0 || i == 1;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = ui.Gradient.radial(center, radius, [
            blobs[i].withValues(alpha: strong ? 0.30 : 0.22),
            blobs[i].withValues(alpha: strong ? 0.10 : 0.08),
            blobs[i].withValues(alpha: 0.0),
          ]),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GlassBackdropPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.tokens != tokens;
}

// ─────────────────────────── GlassSurface ───────────────────────────

/// 玻璃材质，对应原库的 `liquid` / `frosted` / `hybrid` / `clear`。
enum GlassSurfaceStyle {
  /// 清透玻璃：浅色 85% 白、深色 62% #282828，暗页 1px 白边。
  liquid,

  /// 磨砂玻璃：10px 模糊 + 奶白（深色为深灰）色调层。
  frosted,

  /// 默认材质：磨砂 + 更亮的边缘。
  hybrid,

  /// 清玻璃：不模糊，仅边缘高光与色调。
  clear,
}

/// 通用玻璃容器，对应 `GlassLayer` / `GlassCard` 的裁切、模糊、色调与边缘光。
class GlassSurface extends StatefulWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.style = GlassSurfaceStyle.hybrid,
    this.radius = 28,
    this.blur,
    this.tintColor,
    this.tintAmount = 0.5,
    this.padding,
    this.margin,
    this.width,
    this.height,
    this.onTap,
    this.pressEffect = false,
    this.semanticLabel,
  });

  final Widget child;
  final GlassSurfaceStyle style;
  final double radius;

  /// 模糊半径（px）；为空时按材质取默认：liquid 3 / frosted·hybrid 10 / clear 0。
  final double? blur;

  /// 自定义色调；为空时按材质与明暗取令牌色。
  final Color? tintColor;

  /// 0–1；仅对 frosted / hybrid / clear 生效，1 最接近不透明。
  final double tintAmount;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;
  final VoidCallback? onTap;
  final bool pressEffect;
  final String? semanticLabel;

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();
}

class _GlassSurfaceState extends State<GlassSurface> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final t = context.liquidGlass.tokens;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final style = widget.style;
    final amount = widget.tintAmount.clamp(0.0, 1.0).toDouble();

    Color fill;
    Color rimTop;
    Color rimBottom;
    List<BoxShadow> shadows;

    switch (style) {
      case GlassSurfaceStyle.liquid:
        final base = widget.tintColor ?? (dark ? const Color(0xFF282828) : Colors.white);
        fill = base.withValues(alpha: widget.tintColor != null ? 0.72 : (dark ? 0.62 : 0.85));
        rimTop = dark
            ? Colors.white.withValues(alpha: 0.45)
            : Colors.white.withValues(alpha: 0.45);
        rimBottom = dark
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.black.withValues(alpha: 0.06);
        shadows = [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.08),
            blurRadius: 36,
            offset: const Offset(0, 16),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.20 : 0.06),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ];
        break;
      case GlassSurfaceStyle.frosted:
      case GlassSurfaceStyle.hybrid:
        final base = widget.tintColor ?? t.frostCenter;
        fill = base.withValues(alpha: dark ? 0.30 + 0.45 * amount : 0.30 + 0.42 * amount);
        final boost = style == GlassSurfaceStyle.hybrid ? 1.35 : 1.0;
        rimTop = Colors.white.withValues(alpha: (dark ? 0.46 : 0.38) * boost);
        rimBottom = dark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black.withValues(alpha: 0.05);
        shadows = [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.18 : 0.06),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ];
        break;
      case GlassSurfaceStyle.clear:
        final base = widget.tintColor ?? Colors.white;
        fill = base.withValues(alpha: (widget.tintColor != null ? 0.20 : 0.05) * amount);
        rimTop = Colors.white.withValues(alpha: dark ? 0.34 : 0.6);
        rimBottom = Colors.black.withValues(alpha: dark ? 0.25 : 0.08);
        shadows = [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.18 : 0.05),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ];
        break;
    }

    final radius = BorderRadius.circular(widget.radius);
    final sheen = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Colors.white.withValues(alpha: dark ? 0.16 : 0.30),
        Colors.white.withValues(alpha: 0.0),
        Colors.white.withValues(alpha: dark ? 0.05 : 0.10),
      ],
      stops: const [0.0, 0.45, 1.0],
    );

    Widget surface = Container(
      width: widget.width,
      height: widget.height,
      margin: widget.margin,
      decoration: BoxDecoration(borderRadius: radius, boxShadow: shadows),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fill,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color.lerp(fill, Colors.white, dark ? 0.08 : 0.12) ?? fill,
                      fill,
                      Color.lerp(fill, Colors.black, dark ? 0.10 : 0.04) ?? fill,
                    ],
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(decoration: BoxDecoration(gradient: sheen)),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _pressed ? 0.14 : 0.0,
                  duration: reduce ? Duration.zero : const Duration(milliseconds: 140),
                  child: const ColoredBox(color: Colors.white),
                ),
              ),
            ),
            CustomPaint(
              foregroundPainter: _GlassRimPainter(
                radius: widget.radius,
                top: rimTop,
                bottom: rimBottom,
              ),
              child: Padding(
                padding: widget.padding ?? EdgeInsets.zero,
                child: widget.child,
              ),
            ),
          ],
        ),
      ),
    );

    if (widget.onTap != null) {
      surface = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: widget.pressEffect && _pressed && !reduce ? 1.02 : 1.0,
          duration: reduce
              ? Duration.zero
              : const Duration(milliseconds: 260),
          curve: Curves.easeOutBack,
          child: surface,
        ),
      );
    }

    if (widget.semanticLabel != null) {
      surface = Semantics(label: widget.semanticLabel, child: surface);
    }
    return surface;
  }
}

/// 玻璃边缘：上左亮、下右暗的 1px 高光描边。
class _GlassRimPainter extends CustomPainter {
  _GlassRimPainter({required this.radius, required this.top, required this.bottom});

  final double radius;
  final Color top;
  final Color bottom;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, top.withValues(alpha: top.a * 0.5), bottom, top.withValues(alpha: top.a * 0.7)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _GlassRimPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.top != top ||
      oldDelegate.bottom != bottom;
}

// ─────────────────────────── Components ───────────────────────────

/// 玻璃卡片：对应 `GlassCard`（默认磨砂，28px 圆角，静止不响应按压）。
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.style = GlassSurfaceStyle.frosted,
    this.radius = 28,
    this.tintColor,
    this.tintAmount = 0.5,
    this.padding = EdgeInsets.zero,
    this.margin = const EdgeInsets.all(4),
    this.onTap,
    this.color,
    this.elevation,
    this.shape,
  });

  final Widget child;
  final GlassSurfaceStyle style;
  final double radius;
  final Color? tintColor;
  final double tintAmount;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final VoidCallback? onTap;

  /// 与 Card 兼容：非玻璃主题下原样传给 Card；玻璃主题下作为色调色。
  final Color? color;
  final double? elevation;
  final ShapeBorder? shape;

  @override
  Widget build(BuildContext context) {
    final glass = context.liquidGlass;
    if (!glass.enabled) {
      return Card(
        margin: margin,
        color: color,
        elevation: elevation,
        shape: shape,
        child: child,
      );
    }
    // 指南建议：滚动列表里的卡片用 solid（零着色器成本），
    // 高对比度模式也回退到实体卡片。
    final surface = RepaintBoundary(
      child: lg.GlassContainer.card(
        surfaceStyle: lg.GlassSurfaceStyle.solid,
        padding: padding,
        margin: margin,
        color: color,
        child: child,
      ),
    );
    if (onTap == null) return surface;
    return AppPressable(
      onTap: onTap,
      pressedScale: 0.985,
      child: surface,
    );
  }
}

/// 玻璃按钮：对应 `GlassButton`（clear / tinted，按下鼓起）。
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.child,
    this.onPressed,
    this.tinted = false,
    this.color,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    this.radius = 999,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final bool tinted;
  final Color? color;
  final EdgeInsetsGeometry padding;
  final double radius;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.liquidGlass.tokens;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = color ?? t.accent;
    final foreground = tinted
        ? (ThemeData.estimateBrightnessForColor(base) == Brightness.dark
            ? Colors.white
            : const Color(0xFF1D1D1F))
        : (dark ? t.text : const Color(0xFF1D1D1F));
    final content = DefaultTextStyle(
      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: foreground),
      child: IconTheme(
        data: IconThemeData(color: foreground, size: 20),
        child: Center(child: child),
      ),
    );
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1.0,
      child: GlassSurface(
        style: GlassSurfaceStyle.liquid,
        radius: radius,
        tintColor: tinted ? base : null,
        tintAmount: 1.0,
        padding: padding,
        onTap: onPressed,
        pressEffect: true,
        semanticLabel: semanticLabel,
        child: content,
      ),
    );
  }
}

/// `GlassTabs` 的一项。
class GlassTabOption<T> {
  const GlassTabOption({required this.value, required this.label});

  final T value;
  final String label;
}

/// 分段切换：对应 `GlassTabs`（选中项以玻璃镜片滑动）。
class GlassTabs<T> extends StatelessWidget {
  const GlassTabs({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.height = 40,
  });

  final List<GlassTabOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.liquidGlass.tokens;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final index = options.isEmpty ? 0 : options.indexWhere((o) => o.value == value);
    final selected = index < 0 ? 0 : index;
    final align = options.length <= 1 ? 0.0 : -1 + 2 * selected / (options.length - 1);

    return GlassSurface(
      style: GlassSurfaceStyle.frosted,
      radius: 999,
      padding: const EdgeInsets.all(4),
      child: SizedBox(
        height: height - 8,
        child: Stack(
          children: [
            AnimatedAlign(
              duration: reduce ? Duration.zero : const Duration(milliseconds: 300),
              curve: Curves.easeOutBack,
              alignment: Alignment(align, 0),
              child: FractionallySizedBox(
                widthFactor: options.isEmpty ? 1 : 1 / options.length,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < options.length; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == selected,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onChanged(options[i].value),
                        child: Center(
                          child: Text(
                            options[i].label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: i == selected ? FontWeight.w600 : FontWeight.w500,
                              color: i == selected ? t.text : t.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// `GlassTabBar` 的一项。
class GlassTabBarItem {
  const GlassTabBarItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
}

/// 悬浮玻璃底栏：对应 `GlassTabBar`（选中态抬升为镜片，图标 + 标签）。
class GlassTabBar extends StatelessWidget {
  const GlassTabBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.items,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<GlassTabBarItem> items;

  @override
  Widget build(BuildContext context) {
    final t = context.liquidGlass.tokens;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final index = items.isEmpty ? 0 : currentIndex.clamp(0, items.length - 1).toInt();
    final align = items.length <= 1 ? 0.0 : -1 + 2 * index / (items.length - 1);

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      child: GlassSurface(
        style: GlassSurfaceStyle.hybrid,
        radius: 32,
        tintAmount: 0.55,
        padding: const EdgeInsets.all(6),
        child: SizedBox(
          height: 56,
          child: Stack(
            children: [
              AnimatedAlign(
                duration: reduce ? Duration.zero : const Duration(milliseconds: 340),
                curve: Curves.easeOutBack,
                alignment: Alignment(align, 0),
                child: FractionallySizedBox(
                  widthFactor: items.isEmpty ? 1 : 1 / items.length,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(26),
                      color: dark
                          ? Colors.white.withValues(alpha: 0.10)
                          : Colors.white.withValues(alpha: 0.55),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: dark ? 0.22 : 0.55),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: dark ? 0.24 : 0.07),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == index,
                        label: items[i].label,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onTap(i),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                i == index ? items[i].activeIcon : items[i].icon,
                                size: 22,
                                color: i == index ? t.accent : t.textMuted,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                items[i].label,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: i == index ? FontWeight.w600 : FontWeight.w400,
                                  color: i == index ? t.accent : t.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 玻璃开关：对应 `Switch`（旋钮越过轨道时鼓起为清玻璃）。
class GlassSwitch extends StatelessWidget {
  const GlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.width = 52,
    this.height = 32,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.liquidGlass.tokens;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 260);
    final knob = height - 6;
    return Semantics(
      toggled: value,
      enabled: onChanged != null,
      child: Opacity(
        opacity: onChanged == null ? 0.5 : 1.0,
        child: GestureDetector(
          onTap: onChanged == null ? null : () => onChanged!(!value),
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOut,
            width: width,
            height: height,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value ? t.accent : t.track,
              borderRadius: BorderRadius.circular(999),
            ),
            child: AnimatedAlign(
              duration: duration,
              curve: Curves.easeOutBack,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: AnimatedContainer(
                duration: duration,
                width: value ? knob + 4 : knob,
                height: knob,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: value ? 0.92 : 0.85),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.6),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.18),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 玻璃复选框：对应 `Checkbox`（选中时蓝色填充 + 白色对勾）。
class GlassCheckbox extends StatelessWidget {
  const GlassCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
    this.size = 24,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.liquidGlass.tokens;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      checked: value,
      enabled: onChanged != null,
      child: Opacity(
        opacity: onChanged == null ? 0.5 : 1.0,
        child: GestureDetector(
          onTap: onChanged == null ? null : () => onChanged!(!value),
          child: AnimatedContainer(
            duration: reduce ? Duration.zero : const Duration(milliseconds: 200),
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: value ? t.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: value ? t.accent : t.textMuted.withValues(alpha: 0.7),
                width: 1.5,
              ),
            ),
            child: value
                ? Icon(Icons.check, size: size * 0.72, color: Colors.white)
                : null,
          ),
        ),
      ),
    );
  }
}

// ─────────────────── 仅液态玻璃模式生效的适配器 ───────────────────
// 非玻璃主题一律走 Material 原控件，保证其他主题不受影响。

/// 开关：玻璃模式用 liquid_glass_widgets 的 GlassSwitch，其余主题原样 Material。
class AppGlassSwitch extends StatelessWidget {
  const AppGlassSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return Switch(value: value, onChanged: onChanged);
    }
    return lg.GlassSwitch(
      value: value,
      onChanged: onChanged,
      quality: context.liquidGlass.scrollableQuality,
    );
  }
}

/// 滑块：玻璃模式用 GlassSlider，其余主题原样 Material Slider。
class AppGlassSlider extends StatelessWidget {
  const AppGlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.label,
    this.onChangeEnd,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return Slider(
        value: value,
        min: min,
        max: max,
        divisions: divisions,
        label: label,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      );
    }
    return lg.GlassSlider(
      value: value,
      min: min,
      max: max,
      divisions: divisions,
      label: label,
      onChanged: onChanged,
      onChangeEnd: onChangeEnd,
      quality: context.liquidGlass.scrollableQuality,
    );
  }
}

/// 复选框：玻璃模式用玻璃容器 + 对勾，其余主题原样 Material Checkbox。
class AppGlassCheckbox extends StatelessWidget {
  const AppGlassCheckbox({super.key, required this.value, required this.onChanged});

  final bool? value;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return Checkbox(value: value, onChanged: onChanged);
    }
    final on = value == true;
    final t = context.liquidGlass.tokens;
    return Semantics(
      checked: on,
      enabled: onChanged != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged!(!on),
        child: lg.GlassContainer(
          width: 28,
          height: 28,
          padding: const EdgeInsets.all(4),
          shape: const lg.LiquidRoundedSuperellipse(borderRadius: 9),
          quality: context.liquidGlass.scrollableQuality,
          child: on
              ? Icon(Icons.check, size: 20, color: t.accent)
              : const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// AppBar：玻璃模式用 GlassAppBar，其余主题原样 Material AppBar。
class AppGlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const AppGlassAppBar({
    super.key,
    this.title,
    this.leading,
    this.actions,
    this.automaticallyImplyLeading = true,
    this.bottom,
    this.centerTitle,
    this.backgroundColor,
    this.foregroundColor,
    this.elevation,
    this.toolbarHeight,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget>? actions;
  final bool automaticallyImplyLeading;
  final PreferredSizeWidget? bottom;
  final bool? centerTitle;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double? elevation;
  final double? toolbarHeight;

  @override
  Size get preferredSize {
    final h = toolbarHeight ?? kToolbarHeight;
    return Size.fromHeight(h + (bottom?.preferredSize.height ?? 0));
  }

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return AppBar(
        title: title,
        leading: leading,
        actions: actions,
        automaticallyImplyLeading: automaticallyImplyLeading,
        bottom: bottom,
        centerTitle: centerTitle,
        backgroundColor: backgroundColor,
        foregroundColor: foregroundColor,
        elevation: elevation,
        toolbarHeight: toolbarHeight,
      );
    }
    return lg.GlassAppBar(
      title: title,
      leading: leading,
      actions: actions,
      bottom: bottom,
      centerTitle: centerTitle ?? true,
      toolbarHeight: toolbarHeight ?? kToolbarHeight,
      backgroundColor: Colors.transparent,
      surfaceStyle: lg.GlassAppBarSurfaceStyle.transparent,
    );
  }
}

/// 文本输入框：玻璃模式用 GlassTextField，其余主题原样 Material TextField。
class AppGlassTextField extends StatelessWidget {
  const AppGlassTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.enabled,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.maxLines,
    this.minLines,
    this.expands = false,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.style,
    this.cursorColor,
    this.textAlignVertical,
    this.decoration,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool? enabled;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final int? maxLines;
  final int? minLines;
  final bool expands;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextStyle? style;
  final Color? cursorColor;
  final TextAlignVertical? textAlignVertical;
  final InputDecoration? decoration;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return TextField(
        controller: controller,
        focusNode: focusNode,
        enabled: enabled,
        obscureText: obscureText,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        maxLines: maxLines,
        minLines: minLines,
        expands: expands,
        autofocus: autofocus,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        style: style,
        cursorColor: cursorColor,
        textAlignVertical: textAlignVertical,
        decoration: decoration,
      );
    }
    final d = decoration;
    final field = lg.GlassTextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled ?? true,
      obscureText: obscureText,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      maxLines: maxLines ?? 1,
      minLines: minLines,
      expands: expands,
      autofocus: autofocus,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      textStyle: style,
      cursorColor: cursorColor,
      textAlignVertical: textAlignVertical,
      placeholder: d?.hintText ?? d?.labelText,
      prefixIcon: d?.prefixIcon,
      suffixIcon: d?.suffixIcon,
    );
    final helper = d?.helperText;
    if (helper == null || helper.isEmpty) return field;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        field,
        Padding(
          padding: const EdgeInsets.only(left: 12, top: 4),
          child: Text(
            helper,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
      ],
    );
  }
}

/// 对话框：玻璃模式用 GlassContainer 承载标题/内容/按钮，其余主题原样 AlertDialog。
class AppGlassAlertDialog extends StatelessWidget {
  const AppGlassAlertDialog({
    super.key,
    this.title,
    this.content,
    this.actions,
  });

  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return AlertDialog(title: title, content: content, actions: actions);
    }
    final theme = Theme.of(context);
    final titleStyle = theme.dialogTheme.titleTextStyle ?? theme.textTheme.headlineSmall;
    final contentStyle = theme.dialogTheme.contentTextStyle ?? theme.textTheme.bodyMedium;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      child: RepaintBoundary(
        child: lg.GlassContainer(
          padding: const EdgeInsets.all(24),
          shape: const lg.LiquidRoundedSuperellipse(borderRadius: 28),
          quality: context.liquidGlass.quality,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              DefaultTextStyle(style: titleStyle ?? const TextStyle(), child: title!),
            if (title != null && content != null) const SizedBox(height: 16),
            if (content != null)
              Flexible(
                child: SingleChildScrollView(
                  child: DefaultTextStyle(
                    style: contentStyle ?? const TextStyle(),
                    child: content!,
                  ),
                ),
              ),
            if (actions != null && actions!.isNotEmpty) ...[
              const SizedBox(height: 20),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                children: actions!,
              ),
            ],
          ],
        ),
        ),
      ),
    );
  }
}

/// 列表行：玻璃模式用 GlassListTile，其余主题原样 Material ListTile。
class AppGlassListTile extends StatelessWidget {
  const AppGlassListTile({
    super.key,
    this.leading,
    this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.contentPadding,
    this.dense = false,
    this.selected = false,
    this.shape,
    this.visualDensity,
  });

  final Widget? leading;
  final Widget? title;
  final Widget? subtitle;
  final Widget? trailing;
  final GestureTapCallback? onTap;
  final GestureLongPressCallback? onLongPress;
  final EdgeInsetsGeometry? contentPadding;
  final bool dense;
  final bool selected;
  final ShapeBorder? shape;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return ListTile(
        leading: leading,
        title: title,
        subtitle: subtitle,
        trailing: trailing,
        onTap: onTap,
        onLongPress: onLongPress,
        contentPadding: contentPadding,
        dense: dense,
        selected: selected,
        shape: shape,
        visualDensity: visualDensity,
      );
    }
    final t = context.liquidGlass.tokens;
    return lg.GlassListTile(
      leading: leading,
      title: title ?? const SizedBox.shrink(),
      subtitle: subtitle,
      trailing: trailing,
      onTap: onTap,
      onLongPress: onLongPress,
      contentPadding: contentPadding ??
          EdgeInsets.symmetric(horizontal: 16, vertical: dense ? 4 : 8),
      leadingIconColor: selected ? t.accent : null,
    );
  }
}

/// 图标按钮：玻璃模式用 GlassIconButton，其余主题原样 Material IconButton。
class AppGlassIconButton extends StatelessWidget {
  const AppGlassIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.tooltip,
    this.constraints,
    this.padding,
    this.visualDensity,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry? padding;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return IconButton(
        icon: icon,
        onPressed: onPressed,
        tooltip: tooltip,
        constraints: constraints,
        padding: padding,
        visualDensity: visualDensity,
      );
    }
    final button = lg.GlassIconButton(
      icon: icon,
      onPressed: onPressed,
      quality: context.liquidGlass.quality,
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

/// 圆形进度：玻璃模式用 GlassProgressIndicator.circular，否则原样 Material。
class AppGlassCircularProgressIndicator extends StatelessWidget {
  const AppGlassCircularProgressIndicator({
    super.key,
    this.value,
    this.color,
    this.strokeWidth,
  });

  final double? value;
  final Color? color;
  final double? strokeWidth;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return CircularProgressIndicator(
        value: value,
        color: color,
        strokeWidth: strokeWidth ?? 4.0,
      );
    }
    return lg.GlassProgressIndicator.circular(
      value: value,
      color: color,
      strokeWidth: strokeWidth ?? 2.5,
      size: 24,
      quality: context.liquidGlass.quality,
    );
  }
}

/// 线性进度：玻璃模式用 GlassProgressIndicator.linear，否则原样 Material。
class AppGlassLinearProgressIndicator extends StatelessWidget {
  const AppGlassLinearProgressIndicator({super.key, this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return LinearProgressIndicator(value: value);
    }
    return lg.GlassProgressIndicator.linear(
      value: value,
      quality: context.liquidGlass.quality,
    );
  }
}

String? _chipLabelText(Widget label) {
  if (label is Text) return label.data;
  return null;
}

/// ActionChip：玻璃模式用 GlassChip（仅文本标签），否则原样 Material。
class AppGlassActionChip extends StatelessWidget {
  const AppGlassActionChip({
    super.key,
    required this.label,
    this.avatar,
    this.backgroundColor,
    this.labelStyle,
    this.onPressed,
    this.side,
    this.visualDensity,
  });

  final Widget label;
  final Widget? avatar;
  final Color? backgroundColor;
  final TextStyle? labelStyle;
  final VoidCallback? onPressed;
  final BorderSide? side;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context) {
    final text = _chipLabelText(label);
    if (!context.liquidGlass.enabled || text == null) {
      return ActionChip(
        label: label,
        avatar: avatar,
        backgroundColor: backgroundColor,
        labelStyle: labelStyle,
        onPressed: onPressed,
        side: side,
        visualDensity: visualDensity,
      );
    }
    return lg.GlassChip(
      label: text,
      icon: avatar,
      labelStyle: labelStyle,
      onTap: onPressed,
      selectedColor: backgroundColor,
      quality: context.liquidGlass.scrollableQuality,
    );
  }
}

/// ChoiceChip：玻璃模式用 GlassChip（仅文本标签），否则原样 Material。
class AppGlassChoiceChip extends StatelessWidget {
  const AppGlassChoiceChip({
    super.key,
    required this.label,
    this.avatar,
    required this.selected,
    this.onSelected,
    this.selectedColor,
  });

  final Widget label;
  final Widget? avatar;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  final Color? selectedColor;

  @override
  Widget build(BuildContext context) {
    final text = _chipLabelText(label);
    if (!context.liquidGlass.enabled || text == null) {
      return ChoiceChip(
        label: label,
        avatar: avatar,
        selected: selected,
        onSelected: onSelected,
        selectedColor: selectedColor,
      );
    }
    return lg.GlassChip(
      label: text,
      icon: avatar,
      selected: selected,
      selectedColor: selectedColor,
      onTap: onSelected == null ? null : () => onSelected!(!selected),
      quality: context.liquidGlass.scrollableQuality,
    );
  }
}

/// TabBar：玻璃模式下用 GlassContainer 包裹原生 TabBar（保留 TabController 语义）。
class AppGlassTabBar extends StatelessWidget implements PreferredSizeWidget {
  const AppGlassTabBar({
    super.key,
    this.controller,
    this.isScrollable = false,
    required this.tabs,
  });

  final TabController? controller;
  final bool isScrollable;
  final List<Widget> tabs;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return TabBar(
        controller: controller,
        isScrollable: isScrollable,
        tabs: tabs,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: lg.GlassContainer(
        padding: EdgeInsets.zero,
        shape: const lg.LiquidRoundedSuperellipse(borderRadius: 18),
        quality: context.liquidGlass.scrollableQuality,
        child: TabBar(
          controller: controller,
          isScrollable: isScrollable,
          tabs: tabs,
        ),
      ),
    );
  }
}

/// 底部弹层：玻璃模式下使用轻量高帧率 GlassContainer（minimal + RepaintBoundary）
/// 并统一配备丝滑的 iOS 风格弹出/收起曲线与顶部拖拽条，避免在 WebView 之上掉帧。
Future<T?> showAppGlassBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  ShapeBorder? shape,
  bool? showDragHandle,
  BoxConstraints? constraints,
  Color? backgroundColor,
}) {
  final glass = context.liquidGlass.enabled;
  final screenSize = MediaQuery.sizeOf(context);
  final effectiveConstraints = constraints != null
      ? (screenSize.width >= 680 && !constraints.hasBoundedWidth
          ? constraints.copyWith(maxWidth: 560)
          : constraints)
      : (screenSize.width >= 680
          ? const BoxConstraints(maxWidth: 560)
          : null);
  const sheetAnim = AnimationStyle(
    duration: Duration(milliseconds: 340),
    reverseDuration: Duration(milliseconds: 240),
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  if (!glass) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      enableDrag: true,
      sheetAnimationStyle: sheetAnim,
      shape: shape ??
          const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
      showDragHandle: showDragHandle,
      constraints: effectiveConstraints,
      backgroundColor: backgroundColor,
      builder: (ctx) => RepaintBoundary(child: builder(ctx)),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    enableDrag: true,
    sheetAnimationStyle: sheetAnim,
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: effectiveConstraints,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: RepaintBoundary(
        child: lg.GlassContainer(
          shape: const lg.LiquidRoundedSuperellipse(borderRadius: 28),
          quality: ctx.liquidGlass.quality,
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showDragHandle == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 6),
                    child: SizedBox(
                      width: 64,
                      height: 16,
                      child: Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Theme.of(ctx)
                                .colorScheme
                                .onSurfaceVariant
                                .withValues(alpha: 0.42),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),
                Flexible(child: builder(ctx)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// ─────────────────────── 补充覆盖 ───────────────────────

/// 开关设置行：玻璃模式用 GlassListTile + GlassSwitch 组合，
/// 其余主题原样 SwitchListTile。
class AppGlassSwitchTile extends StatelessWidget {
  const AppGlassSwitchTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.dense = false,
    this.contentPadding,
  });

  final Widget title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool dense;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return SwitchListTile(
        dense: dense,
        contentPadding: contentPadding ?? EdgeInsets.zero,
        title: title,
        subtitle: subtitle,
        value: value,
        onChanged: onChanged,
      );
    }
    return lg.GlassListTile(
      title: title,
      subtitle: subtitle,
      contentPadding: contentPadding ??
          EdgeInsets.symmetric(horizontal: 16, vertical: dense ? 4 : 8),
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: lg.GlassSwitch(
        value: value,
        onChanged: onChanged,
        quality: context.liquidGlass.scrollableQuality,
      ),
    );
  }
}

/// 可折叠区：玻璃模式用 GlassListTile 头部 + 动画展开体，
/// 其余主题原样 ExpansionTile。
class AppGlassExpansionTile extends StatefulWidget {
  const AppGlassExpansionTile({
    super.key,
    required this.title,
    required this.children,
    this.leading,
    this.trailing,
    this.childrenPadding,
    this.initiallyExpanded = false,
  });

  final Widget title;
  final Widget? leading;
  final Widget? trailing;
  final List<Widget> children;
  final EdgeInsetsGeometry? childrenPadding;
  final bool initiallyExpanded;

  @override
  State<AppGlassExpansionTile> createState() => _AppGlassExpansionTileState();
}

class _AppGlassExpansionTileState extends State<AppGlassExpansionTile> {
  late bool _open = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return ExpansionTile(
        title: widget.title,
        leading: widget.leading,
        childrenPadding: widget.childrenPadding,
        initiallyExpanded: widget.initiallyExpanded,
        children: widget.children,
      );
    }
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        lg.GlassListTile(
          title: widget.title,
          leading: widget.leading,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          onTap: () => setState(() => _open = !_open),
          trailing: AnimatedRotation(
            turns: _open ? 0.5 : 0,
            duration: const Duration(milliseconds: 200),
            child: widget.trailing ??
                Icon(Icons.expand_more, color: cs.onSurfaceVariant),
          ),
        ),
        AnimatedCrossFade(
          duration: const Duration(milliseconds: 200),
          sizeCurve: Curves.easeInOut,
          crossFadeState: _open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
          firstChild: const SizedBox(width: double.infinity),
          secondChild: Padding(
            padding: widget.childrenPadding ?? const EdgeInsets.only(top: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: widget.children),
          ),
        ),
      ],
    );
  }
}

/// 玻璃/默认按钮的统一内部构造：确保文本留有充足水平呼吸空间、不贴边不溢出，
/// 并在液态玻璃与默认主题下维持一致的 HIG 最小触控尺寸与视觉节奏。
Widget _buildAppGlassButton({
  required BuildContext context,
  required String label,
  required IconData? icon,
  required Widget? iconWidget,
  required VoidCallback? onPressed,
  required double? width,
  required double? height,
  required lg.GlassButtonStyle glassStyle,
  required _AppButtonVariant variant,
}) {
  final h = height ?? 44.0;
  final hasText = label.isNotEmpty;
  final hasLeading = iconWidget != null || icon != null;
  final padH = !hasText ? 12.0 : (hasLeading ? 16.0 : 20.0);
  final minW = !hasText ? h : (hasLeading ? 88.0 : 76.0);
  final fontSize = h <= 36 ? 13.5 : 15.0;
  final radius = h <= 36 ? 12.0 : 16.0;

  if (context.liquidGlass.enabled) {
    final cs = Theme.of(context).colorScheme;
    final isProminent = glassStyle == lg.GlassButtonStyle.prominent;
    final fg = isProminent ? Colors.white : cs.onSurface;
    final leading = iconWidget != null
        ? IconTheme(
            data: IconThemeData(color: fg, size: 18),
            child: iconWidget,
          )
        : (icon != null ? Icon(icon, size: 18, color: fg) : null);

    final row = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (leading != null) leading,
        if (leading != null && hasText) const SizedBox(width: 7),
        if (hasText)
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            ),
          ),
      ],
    );

    final content = ConstrainedBox(
      constraints: BoxConstraints(minWidth: width ?? minW),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: padH),
        child: Center(widthFactor: width == null ? 1.0 : null, child: row),
      ),
    );

    return lg.GlassButton.custom(
      onTap: onPressed ?? () {},
      enabled: onPressed != null,
      label: label,
      style: glassStyle,
      quality: context.liquidGlass.scrollableQuality,
      shape: lg.LiquidRoundedSuperellipse(borderRadius: radius),
      width: width,
      height: h,
      child: content,
    );
  }

  final leading = iconWidget ?? (icon != null ? Icon(icon, size: 18) : null);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
  final textChild = hasText
      ? Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600),
        )
      : null;

  final ButtonStyle style;
  switch (variant) {
    case _AppButtonVariant.filled:
      style = FilledButton.styleFrom(
        minimumSize: Size(width ?? minW, h),
        padding: EdgeInsets.symmetric(horizontal: padH),
        shape: shape,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
      break;
    case _AppButtonVariant.tonal:
      style = FilledButton.styleFrom(
        minimumSize: Size(width ?? minW, h),
        padding: EdgeInsets.symmetric(horizontal: padH),
        shape: shape,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
      break;
    case _AppButtonVariant.outlined:
      style = OutlinedButton.styleFrom(
        minimumSize: Size(width ?? minW, h),
        padding: EdgeInsets.symmetric(horizontal: padH),
        shape: shape,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
      break;
  }

  Widget btn;
  if (leading != null && textChild != null) {
    switch (variant) {
      case _AppButtonVariant.filled:
        btn = FilledButton.icon(onPressed: onPressed, style: style, icon: leading, label: textChild);
        break;
      case _AppButtonVariant.tonal:
        btn = FilledButton.tonalIcon(onPressed: onPressed, style: style, icon: leading, label: textChild);
        break;
      case _AppButtonVariant.outlined:
        btn = OutlinedButton.icon(onPressed: onPressed, style: style, icon: leading, label: textChild);
        break;
    }
  } else {
    final child = textChild ?? leading ?? const SizedBox.shrink();
    switch (variant) {
      case _AppButtonVariant.filled:
        btn = FilledButton(onPressed: onPressed, style: style, child: child);
        break;
      case _AppButtonVariant.tonal:
        btn = FilledButton.tonal(onPressed: onPressed, style: style, child: child);
        break;
      case _AppButtonVariant.outlined:
        btn = OutlinedButton(onPressed: onPressed, style: style, child: child);
        break;
    }
  }

  if (width != null) {
    btn = SizedBox(width: width, height: h, child: btn);
  }
  return AppPressable(enabled: onPressed != null, pressedScale: 0.97, child: btn);
}

enum _AppButtonVariant { filled, tonal, outlined }

/// 实心主按钮：玻璃模式用 GlassButton.custom（prominent 玻璃），
/// 其余主题原样 FilledButton / FilledButton.icon。
class AppGlassFilledButton extends StatelessWidget {
  const AppGlassFilledButton({
    super.key,
    required this.label,
    this.icon,
    this.iconWidget,
    this.onPressed,
    this.width,
    this.height,
  });

  final String label;
  final IconData? icon;
  final Widget? iconWidget;
  final VoidCallback? onPressed;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return _buildAppGlassButton(
      context: context,
      label: label,
      icon: icon,
      iconWidget: iconWidget,
      onPressed: onPressed,
      width: width,
      height: height,
      glassStyle: lg.GlassButtonStyle.prominent,
      variant: _AppButtonVariant.filled,
    );
  }
}

/// 色调次主按钮：玻璃模式用 GlassButton.custom（filled 玻璃），
/// 其余主题原样 FilledButton.tonal / FilledButton.tonalIcon。
class AppGlassTonalButton extends StatelessWidget {
  const AppGlassTonalButton({
    super.key,
    required this.label,
    this.icon,
    this.iconWidget,
    this.onPressed,
    this.width,
    this.height,
  });

  final String label;
  final IconData? icon;
  final Widget? iconWidget;
  final VoidCallback? onPressed;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return _buildAppGlassButton(
      context: context,
      label: label,
      icon: icon,
      iconWidget: iconWidget,
      onPressed: onPressed,
      width: width,
      height: height,
      glassStyle: lg.GlassButtonStyle.filled,
      variant: _AppButtonVariant.tonal,
    );
  }
}

/// 描边次按钮：玻璃模式用 GlassButton.custom（filled 玻璃），
/// 其余主题原样 OutlinedButton / OutlinedButton.icon。
class AppGlassOutlinedButton extends StatelessWidget {
  const AppGlassOutlinedButton({
    super.key,
    required this.label,
    this.icon,
    this.iconWidget,
    this.onPressed,
    this.width,
    this.height,
  });

  final String label;
  final IconData? icon;
  final Widget? iconWidget;
  final VoidCallback? onPressed;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return _buildAppGlassButton(
      context: context,
      label: label,
      icon: icon,
      iconWidget: iconWidget,
      onPressed: onPressed,
      width: width,
      height: height,
      glassStyle: lg.GlassButtonStyle.filled,
      variant: _AppButtonVariant.outlined,
    );
  }
}

/// 菜单项描述：供 AppGlassMenuButton 使用。
class AppGlassMenuEntry {
  const AppGlassMenuEntry(this.value, this.label, {this.icon, this.isDestructive = false})
      : isDivider = false;

  const AppGlassMenuEntry.divider()
      : value = '',
        label = '',
        icon = null,
        isDestructive = false,
        isDivider = true;

  final String value;
  final String label;
  final IconData? icon;
  final bool isDestructive;
  final bool isDivider;
}

/// 弹出菜单：玻璃模式用 GlassMenu（毛玻璃面板 + 弹性按压 + 光晕），
/// 其余主题原样 PopupMenuButton。
class AppGlassMenuButton extends StatelessWidget {
  const AppGlassMenuButton({
    super.key,
    required this.icon,
    required this.entries,
    required this.onSelected,
    this.tooltip,
    this.iconSize = 20,
  });

  final IconData icon;
  final List<AppGlassMenuEntry> entries;
  final ValueChanged<String> onSelected;
  final String? tooltip;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return PopupMenuButton<String>(
        icon: Icon(icon, size: iconSize),
        tooltip: tooltip,
        onSelected: onSelected,
        itemBuilder: (ctx) => [
          for (final e in entries)
            if (e.isDivider)
              const PopupMenuDivider()
            else
              PopupMenuItem(
                value: e.value,
                child: Row(children: [
                  if (e.icon != null)
                    Icon(e.icon, size: 20, color: Theme.of(ctx).colorScheme.onSurface),
                  if (e.icon != null) const SizedBox(width: 8),
                  Text(e.label),
                ]),
              ),
        ],
      );
    }
    return lg.GlassMenu(
      menuSemanticLabel: tooltip,
      quality: context.liquidGlass.quality,
      triggerBuilder: (ctx, toggle) => AppGlassIconButton(
        icon: Icon(icon, size: iconSize),
        tooltip: tooltip,
        onPressed: toggle,
      ),
      items: [
        for (final e in entries)
          if (e.isDivider)
            const lg.GlassMenuDivider()
          else
            lg.GlassMenuItem(
              title: e.label,
              icon: e.icon == null ? null : Icon(e.icon),
              isDestructive: e.isDestructive,
              onTap: () => onSelected(e.value),
            ),
      ],
    );
  }
}


/// 分段选择控件：玻璃模式用 GlassTabs（滑动玻璃镜片），其余主题原样 SegmentedButton。
class AppGlassSegmentedButton<T> extends StatelessWidget {
  const AppGlassSegmentedButton({
    super.key,
    required this.segments,
    required this.selected,
    required this.onSelected,
  });

  final List<ButtonSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onSelected;

  String _segmentLabel(ButtonSegment<T> seg) {
    final l = seg.label;
    if (l is Text) return l.data ?? '';
    return seg.tooltip ?? '';
  }

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return SegmentedButton<T>(
        segments: segments,
        selected: {selected},
        onSelectionChanged: (v) => onSelected(v.first),
        showSelectedIcon: false,
      );
    }
    return GlassTabs<T>(
      value: selected,
      onChanged: onSelected,
      options: [
        for (final s in segments)
          GlassTabOption<T>(value: s.value, label: _segmentLabel(s)),
      ],
    );
  }
}

/// 单选行：玻璃模式用 GlassListTile + 玻璃选中态，其余主题原样 RadioListTile。
class AppGlassRadioTile<T> extends StatelessWidget {
  const AppGlassRadioTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.groupValue,
    required this.onChanged,
    this.leading,
  });

  final Widget title;
  final Widget? subtitle;
  final T value;
  final T? groupValue;
  final ValueChanged<T?>? onChanged;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return RadioListTile<T>(
        title: title,
        subtitle: subtitle,
        secondary: leading,
        value: value,
        groupValue: groupValue,
        onChanged: onChanged,
      );
    }
    final selected = value == groupValue;
    final t = context.liquidGlass.tokens;
    return lg.GlassListTile(
      leading: leading,
      title: title,
      subtitle: subtitle,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      onTap: onChanged == null ? null : () => onChanged!(value),
      trailing: AnimatedSwitcher(
        duration: AppMotion.reduceMotion(context) ? Duration.zero : AppMotion.fast,
        child: selected
            ? Icon(Icons.check_circle, key: const ValueKey(true), color: t.accent, size: 22)
            : Icon(Icons.radio_button_unchecked,
                key: const ValueKey(false),
                color: t.textMuted.withValues(alpha: 0.6),
                size: 22),
      ),
    );
  }
}

/// 复选行：玻璃模式用 GlassListTile + AppGlassCheckbox，其余主题原样 CheckboxListTile。
class AppGlassCheckboxTile extends StatelessWidget {
  const AppGlassCheckboxTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.dense = false,
  });

  final Widget title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool?>? onChanged;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    if (!context.liquidGlass.enabled) {
      return CheckboxListTile(
        dense: dense,
        title: title,
        subtitle: subtitle,
        value: value,
        onChanged: onChanged,
      );
    }
    return lg.GlassListTile(
      title: title,
      subtitle: subtitle,
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: dense ? 4 : 8),
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: AppGlassCheckbox(value: value, onChanged: onChanged),
    );
  }
}
