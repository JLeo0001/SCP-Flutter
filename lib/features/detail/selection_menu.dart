import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';

/// ═══════════════════════════════════════════════════════════
///  应用内阅读页长按/框选浮动菜单 —— 完整适配双主题（默认主题 & 液态玻璃）
///  · 默认主题：实心高对比 Material / HIG 浮层卡片，无模糊拖影，贴合阅读底色
///  · 液态玻璃：原生 LiquidRoundedSuperellipse 玻璃容器 + 镜面高光边 + 玻璃令牌色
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
  });

  @override
  State<SelectionMenu> createState() => _SelectionMenuState();
}

class _SelectionMenuState extends State<SelectionMenu> with SingleTickerProviderStateMixin {
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  bool _expanded = false;
  Size? _menuSize; // 实测卡片尺寸,用于精准定位与平滑跟随

  @override
  void initState() {
    super.initState();
    _pop.forward();
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = AppMotion.reduceMotion(context);
    if (reduce && _pop.value < 1.0) {
      _pop.value = 1.0;
    }
    return Positioned.fill(
      child: LayoutBuilder(builder: (context, cons) {
        final targetWidth = (cons.maxWidth >= 600 ? 284.0 : 260.0)
            .clamp(220.0, math.max(220.0, cons.maxWidth - 16))
            .toDouble();
        final est = _menuSize ?? Size(targetWidth, 58);
        final pos = computeMenuOffset(sel: widget.selRect, menu: est, bounds: cons.biggest);
        final growFromTop = pos.dy >= widget.selRect.center.dy;
        // 横屏/短屏下限制展开区最大高度，避免更多列表超出可视区域
        final maxExpandedHeight = math.max(120.0, math.min(280.0, cons.maxHeight - 96));

        return Stack(children: [
          AnimatedPositioned(
            duration: reduce ? Duration.zero : const Duration(milliseconds: 90),
            curve: Curves.easeOut,
            left: pos.dx,
            top: pos.dy,
            child: _MeasureSize(
              onChange: _onMenuSize,
              child: FadeTransition(
                opacity: CurvedAnimation(parent: _pop, curve: AppMotion.effectsCurve),
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.92, end: 1.0).animate(
                    CurvedAnimation(parent: _pop, curve: AppMotion.springBounce),
                  ),
                  alignment: growFromTop ? Alignment.topCenter : Alignment.bottomCenter,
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
      // ── 液态玻璃主题：原生超椭圆玻璃容器 + 高可读透光底色 + 玻璃高光边 ──
      final glassBacking = widget.dark
          ? Color.alphaBlend(
              tokens.frostCenter.withValues(alpha: 0.45),
              widget.bg.withValues(alpha: 0.78),
            )
          : Color.alphaBlend(
              Colors.white.withValues(alpha: 0.62),
              widget.bg.withValues(alpha: 0.80),
            );
      return SizedBox(
        width: menuWidth,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: widget.dark ? 0.44 : 0.14),
                blurRadius: 24,
                spreadRadius: -2,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: lg.GlassContainer(
            shape: const lg.LiquidRoundedSuperellipse(borderRadius: 20),
            quality: lg.GlassQuality.standard,
            padding: EdgeInsets.zero,
            child: Material(
              type: MaterialType.transparency,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: glassBacking,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: widget.dark ? 0.18 : 0.72),
                    width: 0.8,
                  ),
                ),
                child: content,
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
        ? tokens.textMuted.withValues(alpha: 0.18)
        : widget.fg.withValues(alpha: 0.10);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
          child: Row(
            children: [
              for (final a in widget.quick)
                Expanded(child: _quickBtn(a, accent, glass)),
              if (widget.items.isNotEmpty) ...[
                Container(
                  width: 1,
                  height: 26,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  color: sepColor,
                ),
                _expandBtn(),
              ],
            ],
          ),
        ),
        if (widget.items.isNotEmpty)
          ClipRect(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 180),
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
                              height: 1,
                              margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                              color: sepColor,
                            ),
                            if (widget.selectedText.trim().isNotEmpty)
                              _selectionPreview(glass, tokens),
                            for (final a in widget.items)
                              _listItem(a, accent, glass),
                            const SizedBox(height: 5),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
      ],
    );
  }

  Widget _selectionPreview(bool glass, GlassTokens tokens) {
    final cleaned = widget.selectedText.trim().replaceAll(RegExp(r'\s+'), ' ');
    final count = cleaned.length;
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: glass
            ? tokens.well
            : widget.fg.withValues(alpha: widget.dark ? 0.07 : 0.05),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.format_quote_rounded,
              size: 14, color: widget.fg.withValues(alpha: 0.45)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              cleaned,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: widget.fg.withValues(alpha: 0.72),
                height: 1.2,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count 字',
            style: TextStyle(
              fontSize: 10.5,
              color: widget.fg.withValues(alpha: 0.45),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickBtn(SelectionAction a, Color accent, bool glass) {
    final label = a.shortLabel ?? a.label;
    final iconColor = a.highlight ? accent : widget.fg;
    return Tooltip(
      message: a.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(glass ? 13 : 10),
        splashColor: widget.fg.withValues(alpha: 0.08),
        highlightColor: widget.fg.withValues(alpha: 0.05),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onAction(a);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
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
                  fontWeight: a.highlight ? FontWeight.w600 : FontWeight.w500,
                  color: a.highlight
                      ? accent
                      : widget.fg.withValues(alpha: 0.85),
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _expandBtn() {
    return Tooltip(
      message: _expanded ? '收起' : '更多操作',
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _expanded = !_expanded);
        },
        child: SizedBox(
          height: 44,
          width: 32,
          child: AnimatedRotation(
            turns: _expanded ? 0.5 : 0,
            duration: const Duration(milliseconds: 180),
            curve: AppMotion.spatialCurve,
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 20,
              color: widget.fg.withValues(alpha: 0.72),
            ),
          ),
        ),
      ),
    );
  }

  Widget _listItem(SelectionAction a, Color accent, bool glass) {
    final iconColor = a.highlight ? accent : widget.fg.withValues(alpha: 0.85);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: InkWell(
        borderRadius: BorderRadius.circular(glass ? 12 : 9),
        splashColor: widget.fg.withValues(alpha: 0.08),
        highlightColor: widget.fg.withValues(alpha: 0.05),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onAction(a);
        },
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: (a.highlight ? accent : widget.fg)
                      .withValues(alpha: widget.dark ? 0.14 : 0.08),
                  borderRadius: BorderRadius.circular(8),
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
                color: widget.fg.withValues(alpha: 0.32),
              ),
            ],
          ),
        ),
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
