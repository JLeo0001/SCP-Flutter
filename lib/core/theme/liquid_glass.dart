import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 青音液态玻璃 3.0.0（Qyin Liquid Glass）的 Flutter 移植。
///
/// 参考：https://github.com/Qyin24/qyin-liquid-glass/releases/tag/v3.0.0
/// 许可证：MIT（Copyright (c) 2026 Qyin24）
///
/// 随包没有 Flutter 原生组件，本文件按 Skill 的「其他平台」指南做分层近似移植：
/// BackdropFilter 模糊 + 环境色 + 方向性高光 + 渐变描边 + 可中断的按压弹性。
/// 不含完整的曲面折射 / 透镜管线；保留原有业务、布局、无障碍语义与手势。

/// 玻璃主题参数，挂在 ThemeData.extensions 上。
@immutable
class QyinGlassTheme extends ThemeExtension<QyinGlassTheme> {
  const QyinGlassTheme({
    required this.enabled,
    required this.tint,
    required this.edgeHighlight,
    required this.edgeShadow,
    required this.blurSigma,
    required this.saturation,
    required this.radius,
    required this.surfaceOpacity,
  });

  final bool enabled;
  final Color tint;
  final Color edgeHighlight;
  final Color edgeShadow;
  final double blurSigma;
  final double saturation;
  final double radius;
  final double surfaceOpacity;

  static QyinGlassTheme fallback(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return QyinGlassTheme(
      enabled: false,
      tint: dark
          ? const Color(0xFF0D1626).withValues(alpha: 0.58)
          : Colors.white.withValues(alpha: 0.52),
      edgeHighlight: Colors.white.withValues(alpha: dark ? 0.34 : 0.9),
      edgeShadow: const Color(0xFF0B1730).withValues(alpha: dark ? 0.5 : 0.12),
      blurSigma: 22,
      saturation: 1.35,
      radius: 20,
      surfaceOpacity: dark ? 0.58 : 0.52,
    );
  }

  @override
  QyinGlassTheme copyWith({
    bool? enabled,
    Color? tint,
    Color? edgeHighlight,
    Color? edgeShadow,
    double? blurSigma,
    double? saturation,
    double? radius,
    double? surfaceOpacity,
  }) {
    return QyinGlassTheme(
      enabled: enabled ?? this.enabled,
      tint: tint ?? this.tint,
      edgeHighlight: edgeHighlight ?? this.edgeHighlight,
      edgeShadow: edgeShadow ?? this.edgeShadow,
      blurSigma: blurSigma ?? this.blurSigma,
      saturation: saturation ?? this.saturation,
      radius: radius ?? this.radius,
      surfaceOpacity: surfaceOpacity ?? this.surfaceOpacity,
    );
  }

  @override
  QyinGlassTheme lerp(ThemeExtension<QyinGlassTheme>? other, double t) {
    if (other is! QyinGlassTheme) return this;
    return QyinGlassTheme(
      enabled: t < 0.5 ? enabled : other.enabled,
      tint: Color.lerp(tint, other.tint, t) ?? tint,
      edgeHighlight: Color.lerp(edgeHighlight, other.edgeHighlight, t) ?? edgeHighlight,
      edgeShadow: Color.lerp(edgeShadow, other.edgeShadow, t) ?? edgeShadow,
      blurSigma: ui.lerpDouble(blurSigma, other.blurSigma, t) ?? blurSigma,
      saturation: ui.lerpDouble(saturation, other.saturation, t) ?? saturation,
      radius: ui.lerpDouble(radius, other.radius, t) ?? radius,
      surfaceOpacity: ui.lerpDouble(surfaceOpacity, other.surfaceOpacity, t) ?? surfaceOpacity,
    );
  }
}

/// 构建液态玻璃主题，沿用调用方传入的 ColorScheme（动态取色 / 品牌色）。
ThemeData buildQyinGlassTheme(ColorScheme cs, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final glass = QyinGlassTheme(
    enabled: true,
    tint: dark
        ? const Color(0xFF0D1626).withValues(alpha: 0.58)
        : Colors.white.withValues(alpha: 0.52),
    edgeHighlight: Colors.white.withValues(alpha: dark ? 0.34 : 0.9),
    edgeShadow: const Color(0xFF0B1730).withValues(alpha: dark ? 0.5 : 0.12),
    blurSigma: 22,
    saturation: 1.35,
    radius: 20,
    surfaceOpacity: dark ? 0.58 : 0.52,
  );
  final rim = glass.edgeHighlight.withValues(alpha: dark ? 0.22 : 0.6);
  final panel = dark ? const Color(0xFF13203A) : Colors.white;
  final panelStrong = dark ? const Color(0xF2182438) : const Color(0xF4FFFFFF);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: cs,
    extensions: <ThemeExtension<dynamic>>[glass],
    // 根背景透明，露出 QyinGlassBackdrop 的柔光网格。
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      foregroundColor: cs.onSurface,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: panel.withValues(alpha: 0.55),
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(glass.radius),
        side: BorderSide(color: rim),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: panelStrong,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: rim),
      ),
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: cs.onSurface),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: panelStrong,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? Colors.white.withValues(alpha: 0.07) : Colors.white.withValues(alpha: 0.5),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(22),
        borderSide: BorderSide(color: rim),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(22),
        borderSide: BorderSide(color: rim),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(22),
        borderSide: BorderSide(color: cs.primary.withValues(alpha: 0.8), width: 1.4),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: cs.onSurface.withValues(alpha: 0.08),
      thickness: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xE61C2940) : const Color(0xE6FFFFFF),
      contentTextStyle: TextStyle(color: dark ? Colors.white : const Color(0xFF1B2233)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      elevation: 0,
    ),
  );
}

/// 液态玻璃主题背景：缓慢漂移的柔光网格渐变。
class QyinGlassBackdrop extends StatefulWidget {
  const QyinGlassBackdrop({super.key, required this.child});

  final Widget child;

  @override
  State<QyinGlassBackdrop> createState() => _QyinGlassBackdropState();
}

class _QyinGlassBackdropState extends State<QyinGlassBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 28),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_reduceMotion) {
      _controller.stop();
      _controller.value = 0.35;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) => CustomPaint(
              painter: _GlassMeshPainter(t: _controller.value, dark: dark),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _GlassMeshPainter extends CustomPainter {
  _GlassMeshPainter({required this.t, required this.dark});

  final double t;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final baseColors = dark
        ? const [Color(0xFF070C17), Color(0xFF0B1626), Color(0xFF151326)]
        : const [Color(0xFFEAF2FF), Color(0xFFF7F1FA), Color(0xFFE9F7F5)];
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: baseColors,
        ).createShader(rect),
    );

    final blobs = dark
        ? const [Color(0xFF1F6FFF), Color(0xFF00B3A4), Color(0xFFC765FF), Color(0xFFFF7A9E)]
        : const [Color(0xFF8FC7FF), Color(0xFF9FE8DE), Color(0xFFD9B8FF), Color(0xFFFFC2D2)];
    final angle = t * math.pi * 2;
    for (var i = 0; i < blobs.length; i++) {
      final phase = angle + i * 1.7;
      final cx = size.width * (0.5 + 0.42 * math.sin(phase + i * 0.9));
      final cy = size.height * (0.42 + 0.34 * math.cos(phase * 0.8 + i * 1.3));
      final radius = size.shortestSide * (0.52 + 0.10 * math.sin(phase * 0.7));
      final center = Offset(cx, cy);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = ui.Gradient.radial(center, radius, [
            blobs[i].withValues(alpha: dark ? 0.42 : 0.55),
            blobs[i].withValues(alpha: dark ? 0.16 : 0.24),
            blobs[i].withValues(alpha: 0.0),
          ]),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GlassMeshPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.dark != dark;
}

/// 通用玻璃容器：对应 Qyin Liquid Glass 的 GlassSurface。
///
/// 前景是宿主真实内容，尺寸随布局变化；interactive 或 onTap 提供可中断的
/// 按压弹性，不吞掉子控件自身的手势。
class QyinGlassSurface extends StatefulWidget {
  const QyinGlassSurface({
    super.key,
    required this.child,
    this.radius = 20,
    this.blurSigma = 22,
    this.tint,
    this.padding,
    this.margin,
    this.width,
    this.height,
    this.onTap,
    this.interactive = false,
    this.semanticLabel,
  });

  final Widget child;
  final double radius;
  final double blurSigma;
  final Color? tint;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;
  final VoidCallback? onTap;
  final bool interactive;
  final String? semanticLabel;

  @override
  State<QyinGlassSurface> createState() => _QyinGlassSurfaceState();
}

class _QyinGlassSurfaceState extends State<QyinGlassSurface> {
  bool _pressed = false;

  bool get _canPress => widget.onTap != null || widget.interactive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final glass = theme.extension<QyinGlassTheme>() ?? QyinGlassTheme.fallback(theme.brightness);
    final radius = BorderRadius.circular(widget.radius);
    final tint = widget.tint ?? glass.tint;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    Widget surface = Container(
      width: widget.width,
      height: widget.height,
      margin: widget.margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.34 : 0.10),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.18 : 0.06),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: widget.blurSigma, sigmaY: widget.blurSigma),
          child: DecoratedBox(
            decoration: BoxDecoration(color: tint),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  stops: const [0.0, 0.36, 0.68, 1.0],
                  colors: [
                    Colors.white.withValues(alpha: dark ? 0.16 : 0.42),
                    Colors.white.withValues(alpha: dark ? 0.04 : 0.10),
                    const Color(0xFF7FB6FF).withValues(alpha: dark ? 0.06 : 0.08),
                    Colors.white.withValues(alpha: dark ? 0.08 : 0.18),
                  ],
                ),
              ),
              child: CustomPaint(
                foregroundPainter: _GlassRimPainter(
                  radius: widget.radius,
                  highlight: glass.edgeHighlight,
                  shadow: glass.edgeShadow,
                ),
                child: Padding(
                  padding: widget.padding ?? EdgeInsets.zero,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (_canPress) {
      surface = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed && !reduce ? 0.965 : 1.0,
          duration: reduce
              ? Duration.zero
              : Duration(milliseconds: _pressed ? 110 : 260),
          curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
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

/// 渐变描边：上左亮、下右暗，模拟玻璃边缘的厚度。
class _GlassRimPainter extends CustomPainter {
  _GlassRimPainter({required this.radius, required this.highlight, required this.shadow});

  final double radius;
  final Color highlight;
  final Color shadow;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          highlight,
          highlight.withValues(alpha: 0.28),
          shadow,
          highlight.withValues(alpha: 0.55),
        ],
        stops: const [0.0, 0.34, 0.68, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
    final inner = RRect.fromRectAndRadius(
      rect.deflate(1.4),
      Radius.circular(math.max(0, radius - 1.4)),
    );
    canvas.drawRRect(
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            highlight.withValues(alpha: 0.55),
            highlight.withValues(alpha: 0.0),
            shadow.withValues(alpha: 0.25),
          ],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _GlassRimPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.highlight != highlight ||
      oldDelegate.shadow != shadow;
}

/// 玻璃底栏的一项。
class QyinGlassNavItem {
  const QyinGlassNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
}

/// 玻璃底部导航：悬浮胶囊 + 滑动指示片。
class QyinGlassNavBar extends StatelessWidget {
  const QyinGlassNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.items,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<QyinGlassNavItem> items;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final index = items.isEmpty ? 0 : currentIndex.clamp(0, items.length - 1).toInt();
    final alignment = items.length <= 1 ? 0.0 : -1 + 2 * index / (items.length - 1);

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: QyinGlassSurface(
        radius: 30,
        blurSigma: 26,
        padding: const EdgeInsets.all(6),
        child: SizedBox(
          height: 56,
          child: Stack(
            children: [
              AnimatedAlign(
                duration: reduce ? Duration.zero : const Duration(milliseconds: 340),
                curve: Curves.easeOutBack,
                alignment: Alignment(alignment, 0),
                child: FractionallySizedBox(
                  widthFactor: items.isEmpty ? 1 : 1 / items.length,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white.withValues(alpha: 0.36),
                          Colors.white.withValues(alpha: 0.08),
                        ],
                      ),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.5)),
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
                                color: i == index ? cs.primary : cs.onSurfaceVariant,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                items[i].label,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: i == index ? FontWeight.w600 : FontWeight.w400,
                                  color: i == index ? cs.primary : cs.onSurfaceVariant,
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
