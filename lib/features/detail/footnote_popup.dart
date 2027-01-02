import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';
import 'selection_menu.dart' show computeMenuOffset;

/// WebView 上报的脚注弹窗信息
class FootnoteReport {
  final String numLabel;
  final String text;
  final Rect rect;

  const FootnoteReport({
    required this.numLabel,
    required this.text,
    required this.rect,
  });

  static FootnoteReport? tryParse(Map<dynamic, dynamic> j) {
    final text = (j['text'] ?? '').toString().trim();
    if (text.isEmpty) return null;
    final r = j['rect'];
    if (r is! Map) return null;
    double d(dynamic v) => (v is num) ? v.toDouble() : 0;
    final scale = (d(j['scale']) <= 0) ? 1.0 : d(j['scale']);
    final ox = d(j['ox']);
    final oy = d(j['oy']);
    final rect = Rect.fromLTWH(
      (d(r['x']) - ox) * scale,
      (d(r['y']) - oy) * scale,
      d(r['w']) * scale,
      d(r['h']) * scale,
    );
    return FootnoteReport(
      numLabel: (j['num'] ?? '').toString(),
      text: text,
      rect: rect,
    );
  }
}

/// 注释（脚注）悬浮弹窗宿主 —— 完整适配双主题（默认主题 & 液态玻璃），视觉与物理动效对齐长按划词菜单
class FootnotePopupHost extends StatefulWidget {
  final FootnoteReport? report;
  final Color bg;
  final Color fg;
  final Color border;
  final bool dark;
  final VoidCallback onDismiss;
  final ValueChanged<String>? onCopy;

  const FootnotePopupHost({
    super.key,
    required this.report,
    required this.bg,
    required this.fg,
    required this.border,
    required this.dark,
    required this.onDismiss,
    this.onCopy,
  });

  @override
  State<FootnotePopupHost> createState() => _FootnotePopupHostState();
}

class _FootnotePopupHostState extends State<FootnotePopupHost> {
  FootnoteReport? _last;
  bool _exiting = false;

  @override
  void didUpdateWidget(covariant FootnotePopupHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.report != null) {
      _last = widget.report;
      _exiting = false;
    } else if (_last != null) {
      _exiting = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cur = widget.report ?? (_exiting ? _last : null);
    if (cur == null) return const SizedBox.shrink();
    return _FootnotePopup(
      report: cur,
      bg: widget.bg,
      fg: widget.fg,
      border: widget.border,
      dark: widget.dark,
      visible: widget.report != null,
      onDismiss: widget.onDismiss,
      onCopy: widget.onCopy,
      onDismissed: () {
        if (mounted && widget.report == null) {
          setState(() {
            _last = null;
            _exiting = false;
          });
        }
      },
    );
  }
}

class _FootnotePopup extends StatefulWidget {
  final FootnoteReport report;
  final Color bg;
  final Color fg;
  final Color border;
  final bool dark;
  final bool visible;
  final VoidCallback onDismiss;
  final ValueChanged<String>? onCopy;
  final VoidCallback? onDismissed;

  const _FootnotePopup({
    required this.report,
    required this.bg,
    required this.fg,
    required this.border,
    required this.dark,
    required this.visible,
    required this.onDismiss,
    this.onCopy,
    this.onDismissed,
  });

  @override
  State<_FootnotePopup> createState() => _FootnotePopupState();
}

class _FootnotePopupState extends State<_FootnotePopup>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pop =
      AnimationController.unbounded(vsync: this);
  static const SpringDescription _liquidSpring = SpringDescription(
    mass: 1.0,
    stiffness: 360.0,
    damping: 22.0,
  );

  bool _started = false;
  Size? _cardSize;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.visible) _animateIn();
  }

  @override
  void didUpdateWidget(covariant _FootnotePopup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      _animateIn();
    } else if (!widget.visible && oldWidget.visible) {
      _animateOut();
    }
  }

  void _animateIn() {
    final reduce = AppMotion.reduceMotion(context);
    final glass = context.liquidGlass.enabled;
    if (reduce) {
      _pop.value = 1.0;
      return;
    }
    if (glass) {
      _pop.value = 0.0;
      _pop.animateWith(SpringSimulation(_liquidSpring, 0.0, 1.0, 1.1));
    } else {
      _pop.value = 0.0;
      _pop.animateTo(
        1.0,
        duration: const Duration(milliseconds: 165),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _animateOut() {
    final reduce = AppMotion.reduceMotion(context);
    if (reduce) {
      _pop.value = 0.0;
      widget.onDismissed?.call();
      return;
    }
    _pop
        .animateTo(
      0.0,
      duration: const Duration(milliseconds: 130),
      curve: Curves.easeInCubic,
    )
        .then((_) {
      if (mounted && !widget.visible) widget.onDismissed?.call();
    });
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  void _onCardSize(Size s) {
    if (_cardSize == s) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _cardSize = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduce = AppMotion.reduceMotion(context);
    final glass = context.liquidGlass.enabled;

    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, cons) {
          final targetWidth = math
              .min(340.0, math.max(230.0, cons.maxWidth - 28.0))
              .toDouble();
          final est = _cardSize ?? Size(targetWidth, 120);
          final pos = computeMenuOffset(
            sel: widget.report.rect,
            menu: est,
            bounds: cons.biggest,
            margin: 12,
            gap: 10,
          );
          final growFromTop = pos.dy >= widget.report.rect.center.dy;
          final maxBodyHeight =
              math.max(110.0, math.min(260.0, cons.maxHeight * 0.42));

          return Stack(
            children: [
              // 点击空白处关闭弹窗
              if (widget.visible)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: widget.onDismiss,
                  ),
                ),
              AnimatedPositioned(
                duration:
                    reduce ? Duration.zero : const Duration(milliseconds: 95),
                curve: Curves.easeOutCubic,
                left: pos.dx,
                top: pos.dy,
                child: IgnorePointer(
                  ignoring: !widget.visible,
                  child: _MeasureSize(
                    onChange: _onCardSize,
                    child: AnimatedBuilder(
                      animation: _pop,
                      builder: (context, child) {
                        final t = _pop.value;
                        final opacity = t.clamp(0.0, 1.0);
                        final scale = glass
                            ? (0.80 + 0.20 * t).clamp(0.72, 1.06)
                            : (0.93 + 0.07 * opacity);
                        final dy = glass
                            ? (growFromTop ? -10.0 : 10.0) *
                                (1.0 - t.clamp(0.0, 1.15))
                            : (growFromTop ? -4.0 : 4.0) * (1.0 - opacity);
                        return Opacity(
                          opacity: opacity,
                          child: Transform.translate(
                            offset: Offset(0, dy),
                            child: Transform.scale(
                              scale: scale,
                              alignment: growFromTop
                                  ? Alignment.topCenter
                                  : Alignment.bottomCenter,
                              child: child,
                            ),
                          ),
                        );
                      },
                      child: _buildCard(context, targetWidth, maxBodyHeight),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCard(
      BuildContext context, double cardWidth, double maxBodyHeight) {
    final glass = context.liquidGlass.enabled;
    final cs = Theme.of(context).colorScheme;
    final tokens =
        GlassTokens.of(widget.dark ? Brightness.dark : Brightness.light);
    final accent =
        glass ? tokens.accent : (widget.dark ? cs.primaryContainer : cs.primary);

    final inner = Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: widget.dark ? 0.22 : 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  widget.report.numLabel.isNotEmpty
                      ? '脚注 ${widget.report.numLabel}'
                      : '注释',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
              const Spacer(),
              if (widget.onCopy != null)
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    widget.onCopy?.call(widget.report.text);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.copy_rounded,
                      size: 15,
                      color: widget.fg.withValues(alpha: 0.62),
                    ),
                  ),
                ),
              const SizedBox(width: 2),
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onDismiss();
                },
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: widget.fg.withValues(alpha: 0.62),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxBodyHeight),
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(right: 4),
              child: Text(
                widget.report.text,
                style: TextStyle(
                  fontSize: HIG.footnote + 0.5,
                  height: 1.55,
                  color: widget.fg.withValues(alpha: 0.92),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (glass) {
      const double radius = 20.0;
      final glassSettings = widget.dark
          ? const lg.LiquidGlassSettings(
              glassColor: Color(0x5E1A1C24),
              blur: 16.0,
              frost: 6.0,
              frostOpacity: 0.42,
              saturation: 1.50,
              thickness: 26.0,
              refractiveIndex: 1.22,
              rimLight: 0.85,
              rimShade: 0.25,
              shadowElevation: 0.0,
            )
          : const lg.LiquidGlassSettings(
              glassColor: Color(0x54F4F7FC),
              blur: 16.0,
              frost: 5.5,
              frostOpacity: 0.38,
              saturation: 1.85,
              thickness: 26.0,
              refractiveIndex: 1.22,
              rimLight: 1.0,
              rimShade: 0.30,
              shadowElevation: 0.0,
            );

      final rimColor =
          Colors.white.withValues(alpha: widget.dark ? 0.28 : 0.88);
      final innerGlow =
          tokens.accent.withValues(alpha: widget.dark ? 0.16 : 0.10);

      return RepaintBoundary(
        child: SizedBox(
          width: cardWidth,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              boxShadow: [
                BoxShadow(
                  color: Colors.black
                      .withValues(alpha: widget.dark ? 0.46 : 0.14),
                  blurRadius: 28,
                  spreadRadius: -3,
                  offset: const Offset(0, 12),
                ),
                BoxShadow(
                  color: innerGlow,
                  blurRadius: 18,
                  spreadRadius: -4,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: lg.GlassContainer(
                useOwnLayer: true,
                settings: glassSettings,
                shape: const lg.LiquidRoundedSuperellipse(borderRadius: radius),
                quality: lg.GlassQuality.minimal,
                padding: EdgeInsets.zero,
                child: Material(
                  type: MaterialType.transparency,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius),
                      border: Border.all(color: rimColor, width: 0.9),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white
                              .withValues(alpha: widget.dark ? 0.14 : 0.42),
                          Colors.white
                              .withValues(alpha: widget.dark ? 0.03 : 0.10),
                          Colors.white
                              .withValues(alpha: widget.dark ? 0.07 : 0.22),
                        ],
                      ),
                    ),
                    child: inner,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // ── 默认主题：实心高对比 Material / HIG 浮层卡片，贴合阅读底色 ──
    final surface = Color.alphaBlend(
      (widget.dark ? Colors.white : Colors.black)
          .withValues(alpha: widget.dark ? 0.06 : 0.025),
      widget.bg,
    );
    return SizedBox(
      width: cardWidth,
      child: Material(
        color: surface,
        elevation: 8,
        shadowColor:
            Colors.black.withValues(alpha: widget.dark ? 0.55 : 0.18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: widget.border, width: 0.9),
        ),
        clipBehavior: Clip.antiAlias,
        child: inner,
      ),
    );
  }
}

class _MeasureSize extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onChange;
  const _MeasureSize({required this.onChange, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MeasureRenderBox(onChange);

  @override
  void updateRenderObject(
      BuildContext context, covariant _MeasureRenderBox renderObject) {
    renderObject.onChange = onChange;
  }
}

class _MeasureRenderBox extends RenderProxyBox {
  ValueChanged<Size> onChange;
  Size? _last;
  _MeasureRenderBox(this.onChange);

  @override
  void performLayout() {
    super.performLayout();
    final s = child?.size;
    if (s != null && s != _last) {
      _last = s;
      onChange(s);
    }
  }
}
