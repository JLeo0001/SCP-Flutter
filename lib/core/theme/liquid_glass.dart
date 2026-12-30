import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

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
@immutable
class LiquidGlassTheme extends ThemeExtension<LiquidGlassTheme> {
  const LiquidGlassTheme({
    required this.enabled,
    required this.mode,
    required this.tokens,
  });

  final bool enabled;
  final Brightness mode;
  final GlassTokens tokens;

  static LiquidGlassTheme fallback(Brightness brightness) => LiquidGlassTheme(
        enabled: false,
        mode: brightness,
        tokens: GlassTokens.of(brightness),
      );

  @override
  LiquidGlassTheme copyWith({
    bool? enabled,
    Brightness? mode,
    GlassTokens? tokens,
  }) {
    return LiquidGlassTheme(
      enabled: enabled ?? this.enabled,
      mode: mode ?? this.mode,
      tokens: tokens ?? this.tokens,
    );
  }

  @override
  LiquidGlassTheme lerp(ThemeExtension<LiquidGlassTheme>? other, double t) {
    if (other is! LiquidGlassTheme) return this;
    return LiquidGlassTheme(
      enabled: t < 0.5 ? enabled : other.enabled,
      mode: t < 0.5 ? mode : other.mode,
      tokens: GlassTokens.lerp(tokens, other.tokens, t),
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
  final glass = LiquidGlassTheme(enabled: true, mode: brightness, tokens: t);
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
    extensions: <ThemeExtension<dynamic>>[glass],
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: dark
          ? t.frostCenter.withValues(alpha: 0.62)
          : Colors.white.withValues(alpha: 0.55),
      surfaceTintColor: Colors.transparent,
      foregroundColor: t.text,
      shape: Border(bottom: BorderSide(color: rim)),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: frostPanel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(left: Radius.circular(28)),
      ),
    ),
    tabBarTheme: TabBarTheme(
      labelColor: t.accent,
      unselectedLabelColor: t.textMuted,
      indicatorColor: t.accent,
      dividerColor: Colors.transparent,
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
    final t = context.liquidGlass.tokens;
    return Stack(
      fit: StackFit.expand,
      children: [
        // 静态背景：不再逐帧重绘，避免与滚动/转场叠加重排导致闪烁。
        RepaintBoundary(
          child: CustomPaint(
            painter: _GlassBackdropPainter(t: 0.22, tokens: t),
            child: const SizedBox.expand(),
          ),
        ),
        widget.child,
      ],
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
        elevation: elevation ?? 1,
        shape: shape,
        child: child,
      );
    }
    return GlassSurface(
      style: style,
      radius: radius,
      tintColor: color ?? tintColor,
      tintAmount: tintAmount,
      padding: padding,
      margin: margin,
      onTap: onTap,
      child: child,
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
