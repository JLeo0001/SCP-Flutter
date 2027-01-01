import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';

/// ═══════════════════════════════════════════════════════════
///  应用内阅读页长按/框选浮动菜单 —— 完整适配双主题（默认主题 & 液态玻璃）
///  · 默认主题：实心高对比 Material / HIG 浮层卡片，无模糊拖影，贴合阅读底色
///  · 液态玻璃：独立玻璃图层 + 真半透通透磨砂 + 镜面高光边 + 物理弹簧入场/流光扫过/圆角形变/退场动效
///  · 自适应横屏与大屏：宽度自适应，短高横屏展开态自动限高可滚动
/// ═══════════════════════════════════════════════════════════

/// WebView `Selection` 通道消息解析
class SelectionReport {
  final bool show;
  final String text;

  /// 选区在 WebView 视图内的逻辑坐标(已按缩放/视口偏移换算)
  final Rect rect;

  /// true = 滚动跟随的矩形更新(仅 rect 有效,text 需沿用当前选区)
  final bool move;

  const SelectionReport({
    required this.show,
    required this.text,
    required this.rect,
    this.move = false,
  });

  /// 解析 JS 上报的 JSON;t=show{text,rect,scale,ox,oy} / move{rect,scale,ox,oy} / t=clear
  static SelectionReport? tryParse(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is! Map<String, dynamic>) return null;
      final t = j['t'];
      if (t == 'clear') return const SelectionReport(show: false, text: '', rect: Rect.zero);
      if (t != 'show' && t != 'move') return null;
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
      if (t == 'move') return SelectionReport(show: true, text: '', rect: rect, move: true);
      final text = (j['text'] as String?) ?? '';
      if (text.trim().isEmpty) return const SelectionReport(show: false, text: '', rect: Rect.zero);
      return SelectionReport(show: true, text: text, rect: rect);
    } catch (_) {
      return null;
    }
  }
}

/// 菜单放置:水平居中于选区并夹取;优先放选区下方,空间不足放上方
Offset computeMenuOffset({
  required Rect sel,
  required Size menu,
  required Size bounds,
  double margin = 8,
  double gap = 8,
}) {
  final maxLeft = math.max(margin, bounds.width - menu.width - margin);
  var left = sel.center.dx - menu.width / 2;
  left = left.clamp(margin, maxLeft);
  var top = sel.bottom + gap;
  if (top + menu.height > bounds.height - margin) {
    final above = sel.top - gap - menu.height;
    top = above >= margin ? above : math.max(margin, bounds.height - menu.height - margin);
  }
  return Offset(left, top);
}

/// 菜单动作
class SelectionAction {
  final String id;
  final String label;
  final IconData icon;

  /// 快捷操作行展示的紧凑短标签(默认使用 label)
  final String? shortLabel;

  /// 强调高亮(用于 AI 等特色动作)
  final bool highlight;

  const SelectionAction(
    this.id,
    this.label,
    this.icon, {
    this.shortLabel,
    this.highlight = false,
  });
}

/// 带平滑退场动效的浮动菜单宿主：在选区清空时保留最后一次位置播放缩放淡出动画
class SelectionMenuHost extends StatefulWidget {
  final SelectionReport? selection;
  final Color bg;
  final Color fg;
  final Color border;
  final bool dark;
  final List<SelectionAction> quick;
  final List<SelectionAction> items;
  final ValueChanged<SelectionAction> onAction;

  const SelectionMenuHost({
    super.key,
    required this.selection,
    required this.bg,
    required this.fg,
    required this.border,
    required this.dark,
    required this.quick,
    required this.items,
    required this.onAction,
  });

  @override
  State<SelectionMenuHost> createState() => _SelectionMenuHostState();
}

class _SelectionMenuHostState extends State<SelectionMenuHost> {
  SelectionReport? _last;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    if (widget.selection != null) {
      _last = widget.selection;
      _visible = true;
    }
  }

  @override
  void didUpdateWidget(covariant SelectionMenuHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selection != null) {
      _last = widget.selection;
      _visible = true;
    } else if (_visible) {
      _visible = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final sel = _last;
    if (sel == null) return const SizedBox.shrink();
    return SelectionMenu(
      selRect: sel.rect,
      selectedText: sel.text,
      bg: widget.bg,
      fg: widget.fg,
      border: widget.border,
      dark: widget.dark,
      quick: widget.quick,
      items: widget.items,
      onAction: widget.onAction,
      visible: _visible,
      onDismissed: () {
        if (mounted && !_visible) {
          setState(() => _last = null);
        }
      },
    );
  }
}

/// 阅读页长按/框选浮动菜单:带图标+短标签主操作条 + 可展开更多功能面板
class SelectionMenu extends StatefulWidget {
  final Rect selRect;
  final Color bg;
  final Color fg;
  final Color border;
  final bool dark;
  final List<SelectionAction> quick; // 常驻主操作行
  final List<SelectionAction> items; // 展开后的更多操作列表
  final ValueChanged<SelectionAction> onAction;
  final String selectedText; // 当前选中文本(用于展开态顶部预览与字数显示)
  final bool visible; // 控制入场/退场动画
  final VoidCallback? onDismissed; // 退场动画完成后回调

  const SelectionMenu({
    super.key,
    required this.selRect,
    required this.bg,
    required this.fg,
    required this.border,
    required this.dark,
    required this.quick,
    required this.items,
    required this.onAction,
    this.selectedText = '',
    this.visible = true,
    this.onDismissed,
  });

  @override
  State<SelectionMenu> createState() => _SelectionMenuState();
}

class _SelectionMenuState extends State<SelectionMenu> with TickerProviderStateMixin {
  /// 入场/退场物理动画控制器（unbounded 以支持液态弹簧过冲）
  late final AnimationController _pop = AnimationController.unbounded(vsync: this);

  /// 液态玻璃一次性镜面流光扫过动效（仅出现与展开时触发一次，零常驻开销）
  late final AnimationController _sheen = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 440),
  );

  /// 展开态列表项交错入场动效
  late final AnimationController _expandCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );

  static const SpringDescription _liquidSpring = SpringDescription(
    mass: 1.0,
    stiffness: 360.0,
    damping: 22.0,
  );

  bool _expanded = false;
  bool _started = false;
  Size? _menuSize; // 实测卡片尺寸,用于精准定位与平滑跟随

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.visible) {
      _animateIn();
    }
  }

  @override
  void didUpdateWidget(covariant SelectionMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      _expanded = false;
      _expandCtrl.value = 0.0;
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
      _sheen.value = 1.0;
      return;
    }
    _pop.stop();
    if (glass) {
      _pop.animateWith(SpringSimulation(_liquidSpring, 0.0, 1.0, 0.0));
      _sheen.forward(from: 0.0);
    } else {
      _pop.value = 0.0;
      _pop.animateTo(
        1.0,
        duration: const Duration(milliseconds: 190),
        curve: AppMotion.effectsCurve,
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
    _pop.stop();
    _pop
        .animateTo(
          0.0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeInCubic,
        )
        .whenComplete(() {
          if (mounted && !widget.visible) {
            widget.onDismissed?.call();
          }
        });
  }

  void _toggleExpand() {
    final reduce = AppMotion.reduceMotion(context);
    final glass = context.liquidGlass.enabled;
    HapticFeedback.selectionClick();
    setState(() => _expanded = !_expanded);
    if (_expanded) {
      if (reduce) {
        _expandCtrl.value = 1.0;
      } else {
        _expandCtrl.forward(from: 0.0);
        if (glass) {
          _sheen.forward(from: 0.0);
        }
      }
    } else {
      _expandCtrl.reverse();
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    _sheen.dispose();
    _expandCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = AppMotion.reduceMotion(context);
    final glass = context.liquidGlass.enabled;
    if (reduce && widget.visible && _pop.value < 1.0) {
      _pop.value = 1.0;
    }
    return Positioned.fill(
      child: LayoutBuilder(builder: (context, cons) {
        final targetWidth = (cons.maxWidth >= 900 ? 284.0 : 260.0)
            .clamp(220.0, math.max(220.0, cons.maxWidth - 16))
            .toDouble();
        final est = _menuSize ?? Size(targetWidth, 58);
        final pos = computeMenuOffset(sel: widget.selRect, menu: est, bounds: cons.biggest);
        final growFromTop = pos.dy >= widget.selRect.center.dy;
        // 横屏/短屏下限制展开区最大高度，避免更多列表超出可视区域
        final maxExpandedHeight = math.max(120.0, math.min(280.0, cons.maxHeight - 96));

        return Stack(children: [
          AnimatedPositioned(
            duration: reduce ? Duration.zero : const Duration(milliseconds: 95),
            curve: Curves.easeOutCubic,
            left: pos.dx,
            top: pos.dy,
            child: IgnorePointer(
              ignoring: !widget.visible,
              child: _MeasureSize(
                onChange: _onMenuSize,
                child: AnimatedBuilder(
                  animation: _pop,
                  builder: (context, child) {
                    final t = _pop.value;
                    final opacity = t.clamp(0.0, 1.0);
                    // 液态玻璃模式使用物理弹簧微弹缩放 + 轻浮位移；默认主题保持克制 Material 缩放
                    final scale = glass
                        ? (0.78 + 0.22 * t).clamp(0.70, 1.08)
                        : (0.92 + 0.08 * opacity);
                    final dy = glass
                        ? (growFromTop ? -10.0 : 10.0) * (1.0 - t.clamp(0.0, 1.15))
                        : (growFromTop ? -4.0 : 4.0) * (1.0 - opacity);
                    return Opacity(
                      opacity: opacity,
                      child: Transform.translate(
                        offset: Offset(0, dy),
                        child: Transform.scale(
                          scale: scale,
                          alignment: growFromTop ? Alignment.topCenter : Alignment.bottomCenter,
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: _card(context, targetWidth, maxExpandedHeight),
                ),
              ),
            ),
          ),
        ]);
      }),
    );
  }

  /// 测量回调发生在布局期,挪到帧末再 setState
  void _onMenuSize(Size s) {
    if (_menuSize == s) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _menuSize = s);
    });
  }

  Widget _card(BuildContext context, double menuWidth, double maxExpandedHeight) {
    final glass = context.liquidGlass.enabled;
    final cs = Theme.of(context).colorScheme;
    final tokens = GlassTokens.of(widget.dark ? Brightness.dark : Brightness.light);
    final accent = glass
        ? tokens.accent
        : (widget.dark ? cs.primaryContainer : cs.primary);
    final content = _menuContent(
      accent: accent,
      glass: glass,
      tokens: tokens,
      maxExpandedHeight: maxExpandedHeight,
    );

    if (glass) {
      // ── 液态玻璃主题：独立通透玻璃图层 + 镜面高光渐变 + 流动光束 + 动态圆角形变 ──
      final double radius = _expanded ? 22.0 : 26.0;
      final glassSettings = widget.dark
          ? const lg.LiquidGlassSettings(
              glassColor: Color(0x5E1A1C24),
              blur: 16.0,
              frost: 6.0,
              frostOpacity: 0.42,
              saturation: 1.50,
              thickness: 28.0,
              refractiveIndex: 1.24,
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
              thickness: 28.0,
              refractiveIndex: 1.24,
              rimLight: 1.0,
              rimShade: 0.30,
              shadowElevation: 0.0,
            );

      final topSheen = Colors.white.withValues(alpha: widget.dark ? 0.16 : 0.46);
      final midSheen = Colors.white.withValues(alpha: widget.dark ? 0.03 : 0.12);
      final bottomSheen = Colors.white.withValues(alpha: widget.dark ? 0.08 : 0.26);
      final rimColor = Colors.white.withValues(alpha: widget.dark ? 0.28 : 0.88);
      final innerGlow = tokens.accent.withValues(alpha: widget.dark ? 0.16 : 0.10);

      return RepaintBoundary(
        child: SizedBox(
          width: menuWidth,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: AppMotion.spatialCurve,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: widget.dark ? 0.46 : 0.14),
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
                shape: lg.LiquidRoundedSuperellipse(borderRadius: radius),
                quality: lg.GlassQuality.minimal,
                padding: EdgeInsets.zero,
                child: Material(
                  type: MaterialType.transparency,
                  child: Stack(
                    children: [
                      // 顶部镜面高光与通透玻璃光泽层（极低不透明度，绝不遮挡底层磨砂透视）
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [topSheen, midSheen, bottomSheen],
                            stops: const [0.0, 0.48, 1.0],
                          ),
                          border: Border.all(color: rimColor, width: 1.05),
                        ),
                        child: content,
                      ),
                      // 一次性镜面流光扫过特效（出现与展开时触发）
                      Positioned.fill(
                        child: IgnorePointer(
                          child: AnimatedBuilder(
                            animation: _sheen,
                            builder: (context, _) {
                              final p = _sheen.value;
                              if (p <= 0.0 || p >= 1.0) return const SizedBox.shrink();
                              final x = -1.4 + 2.8 * Curves.easeInOutCubic.transform(p);
                              final fade = math.sin(p * math.pi);
                              return DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(radius),
                                  gradient: LinearGradient(
                                    begin: Alignment(x - 0.55, -1.0),
                                    end: Alignment(x + 0.55, 1.0),
                                    colors: [
                                      Colors.white.withValues(alpha: 0.0),
                                      Colors.white.withValues(
                                        alpha: (widget.dark ? 0.16 : 0.44) * fade,
                                      ),
                                      Colors.white.withValues(alpha: 0.0),
                                    ],
                                    stops: const [0.0, 0.5, 1.0],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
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

    // ── 默认主题（Material / HIG）：实心浮层卡片，与阅读底色拉出清晰层次 ──
    final solidSurface = widget.dark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.08), widget.bg)
        : Color.alphaBlend(Colors.white.withValues(alpha: 0.65), widget.bg);
    final solidBorder = widget.border.withValues(alpha: widget.dark ? 0.85 : 0.92);

    return SizedBox(
      width: menuWidth,
      child: Material(
        color: solidSurface,
        elevation: widget.dark ? 8 : 6,
        shadowColor: Colors.black.withValues(alpha: widget.dark ? 0.55 : 0.22),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HIG.dialogRadius),
          side: BorderSide(color: solidBorder, width: 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: content,
      ),
    );
  }

  Widget _menuContent({
    required Color accent,
    required bool glass,
    required GlassTokens tokens,
    required double maxExpandedHeight,
  }) {
    final sepColor = glass
        ? (widget.dark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.black.withValues(alpha: 0.08))
        : widget.fg.withValues(alpha: 0.10);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            glass ? 8 : 6,
            glass ? 6 : 5,
            glass ? 8 : 6,
            glass ? 6 : 5,
          ),
          child: Row(
            children: [
              for (final a in widget.quick)
                Expanded(child: _quickBtn(a, accent, glass, tokens)),
              if (widget.items.isNotEmpty) ...[
                Container(
                  width: 1,
                  height: 24,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  color: sepColor,
                ),
                _expandBtn(glass),
              ],
            ],
          ),
        ),
        if (widget.items.isNotEmpty)
          ClipRect(
            child: AnimatedSize(
              duration: Duration(milliseconds: glass ? 260 : 180),
              curve: AppMotion.spatialCurve,
              alignment: Alignment.topCenter,
              child: !_expanded
                  ? const SizedBox(width: double.infinity)
                  : ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxExpandedHeight),
                      child: SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              height: 0.8,
                              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                              color: sepColor,
                            ),
                            if (widget.selectedText.trim().isNotEmpty)
                              _selectionPreview(glass, tokens, accent),
                            for (int i = 0; i < widget.items.length; i++)
                              _animatedRow(
                                index: i,
                                total: widget.items.length,
                                glass: glass,
                                child: _listItem(widget.items[i], accent, glass, tokens),
                              ),
                            SizedBox(height: glass ? 7 : 5),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
      ],
    );
  }

  Widget _animatedRow({
    required int index,
    required int total,
    required bool glass,
    required Widget child,
  }) {
    if (!glass || AppMotion.reduceMotion(context)) return child;
    final start = (index * 0.08).clamp(0.0, 0.45);
    final end = (start + 0.55).clamp(0.0, 1.0);
    return AnimatedBuilder(
      animation: _expandCtrl,
      builder: (context, c) {
        final raw = ((_expandCtrl.value - start) / (end - start)).clamp(0.0, 1.0);
        final curved = AppMotion.spatialCurve.transform(raw);
        return Opacity(
          opacity: curved,
          child: Transform.translate(
            offset: Offset(0, 8.0 * (1.0 - curved)),
            child: c,
          ),
        );
      },
      child: child,
    );
  }

  Widget _selectionPreview(bool glass, GlassTokens tokens, Color accent) {
    final cleaned = widget.selectedText.trim().replaceAll(RegExp(r'\s+'), ' ');
    final count = cleaned.length;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 5, 10, 5),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: glass
            ? Colors.white.withValues(alpha: widget.dark ? 0.09 : 0.42)
            : widget.fg.withValues(alpha: widget.dark ? 0.07 : 0.05),
        borderRadius: BorderRadius.circular(glass ? 12 : 10),
        border: glass
            ? Border.all(
                color: Colors.white.withValues(alpha: widget.dark ? 0.14 : 0.65),
                width: 0.7,
              )
            : null,
      ),
      child: Row(
        children: [
          Icon(
            Icons.format_quote_rounded,
            size: 14,
            color: glass
                ? accent.withValues(alpha: 0.85)
                : widget.fg.withValues(alpha: 0.45),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              cleaned,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: glass ? FontWeight.w500 : FontWeight.w400,
                color: widget.fg.withValues(alpha: glass ? 0.82 : 0.72),
                height: 1.2,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: glass
                ? const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5)
                : EdgeInsets.zero,
            decoration: glass
                ? BoxDecoration(
                    color: (widget.dark ? Colors.white : Colors.black)
                        .withValues(alpha: widget.dark ? 0.10 : 0.06),
                    borderRadius: BorderRadius.circular(999),
                  )
                : null,
            child: Text(
              '$count 字',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: glass ? FontWeight.w500 : FontWeight.w400,
                color: widget.fg.withValues(alpha: glass ? 0.62 : 0.45),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickBtn(SelectionAction a, Color accent, bool glass, GlassTokens tokens) {
    final label = a.shortLabel ?? a.label;
    final iconColor = a.highlight ? accent : widget.fg;
    final inner = Padding(
      padding: EdgeInsets.symmetric(vertical: glass ? 6 : 5, horizontal: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(a.icon, size: 18, color: iconColor),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: (a.highlight || glass) ? FontWeight.w600 : FontWeight.w500,
              color: a.highlight
                  ? accent
                  : widget.fg.withValues(alpha: glass ? 0.90 : 0.85),
              height: 1.1,
            ),
          ),
        ],
      ),
    );

    if (glass) {
      return Tooltip(
        message: a.label,
        child: AppPressable(
          pressedScale: 0.90,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            splashColor: accent.withValues(alpha: 0.14),
            highlightColor: Colors.white.withValues(alpha: widget.dark ? 0.12 : 0.36),
            onTap: () {
              HapticFeedback.selectionClick();
              widget.onAction(a);
            },
            child: inner,
          ),
        ),
      );
    }

    return Tooltip(
      message: a.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        splashColor: widget.fg.withValues(alpha: 0.08),
        highlightColor: widget.fg.withValues(alpha: 0.05),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onAction(a);
        },
        child: inner,
      ),
    );
  }

  Widget _expandBtn(bool glass) {
    final arrow = AnimatedRotation(
      turns: _expanded ? 0.5 : 0,
      duration: Duration(milliseconds: glass ? 240 : 180),
      curve: glass ? AppMotion.springBounce : AppMotion.spatialCurve,
      child: Icon(
        Icons.keyboard_arrow_down_rounded,
        size: 20,
        color: widget.fg.withValues(alpha: glass ? 0.82 : 0.72),
      ),
    );

    if (glass) {
      return Tooltip(
        message: _expanded ? '收起' : '更多操作',
        child: AppPressable(
          pressedScale: 0.88,
          onTap: _toggleExpand,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: AppMotion.spatialCurve,
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(
                alpha: _expanded
                    ? (widget.dark ? 0.18 : 0.62)
                    : (widget.dark ? 0.10 : 0.38),
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: widget.dark ? 0.22 : 0.72),
                width: 0.8,
              ),
            ),
            alignment: Alignment.center,
            child: arrow,
          ),
        ),
      );
    }

    return Tooltip(
      message: _expanded ? '收起' : '更多操作',
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: _toggleExpand,
        child: SizedBox(
          height: 44,
          width: 32,
          child: arrow,
        ),
      ),
    );
  }

  Widget _listItem(SelectionAction a, Color accent, bool glass, GlassTokens tokens) {
    final iconColor = a.highlight ? accent : widget.fg.withValues(alpha: 0.88);
    final row = Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: glass
                  ? (a.highlight
                      ? accent.withValues(alpha: widget.dark ? 0.24 : 0.15)
                      : Colors.white.withValues(alpha: widget.dark ? 0.12 : 0.56))
                  : (a.highlight ? accent : widget.fg)
                      .withValues(alpha: widget.dark ? 0.14 : 0.08),
              borderRadius: BorderRadius.circular(glass ? 9 : 8),
              border: glass
                  ? Border.all(
                      color: (a.highlight ? accent : Colors.white)
                          .withValues(alpha: widget.dark ? 0.22 : 0.75),
                      width: 0.7,
                    )
                  : null,
            ),
            alignment: Alignment.center,
            child: Icon(a.icon, size: 16, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              a.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: widget.fg,
              ),
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            size: 16,
            color: widget.fg.withValues(alpha: glass ? 0.42 : 0.32),
          ),
        ],
      ),
    );

    if (glass) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1.5),
        child: AppPressable(
          pressedScale: 0.96,
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            splashColor: accent.withValues(alpha: 0.14),
            highlightColor: Colors.white.withValues(alpha: widget.dark ? 0.12 : 0.40),
            onTap: () {
              HapticFeedback.selectionClick();
              widget.onAction(a);
            },
            child: row,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        splashColor: widget.fg.withValues(alpha: 0.08),
        highlightColor: widget.fg.withValues(alpha: 0.05),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onAction(a);
        },
        child: row,
      ),
    );
  }
}

/// 测量子组件尺寸(定位选区浮窗需要知道卡片实际大小)
class _MeasureSize extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onChange;
  const _MeasureSize({required this.onChange, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(
      BuildContext context, covariant _RenderMeasureSize renderObject) {
    renderObject.onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);

  ValueChanged<Size> onChange;
  Size _old = Size.zero;

  @override
  void performLayout() {
    super.performLayout();
    if (size != _old) {
      _old = size;
      onChange(size);
    }
  }
}
