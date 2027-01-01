import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';

/// 文档目录条目（由阅读页 JS 采集 h1–h3 后上报）
class TocItem {
  final int level; // 1=h1 2=h2 3=h3
  final String text;
  final String id; // 元素 id，交给 window.__tocGo 滚动定位

  const TocItem({
    required this.level,
    required this.text,
    required this.id,
  });
}

/// 遵循 Apple HIG Layout 规范的阅读页目录面板：
/// - 清晰视觉层级：文档标题 + 大标题「目录」+ 章节数与阅读进度徽章
/// - 44pt 最小触控高度、归一化缩进与层级引导线，杜绝激活态文字跳动
/// - 内嵌分组卡片高对比底色，避免液态玻璃下底层正文透字影响可读性
/// - 支持长目录即时搜索、打开自动定位当前章节、快捷直达顶部/底部
class ReadingTocSheet extends StatefulWidget {
  final String docTitle;
  final List<TocItem> items;
  final ValueNotifier<int> activeIndex;
  final int readingPct;
  final ValueChanged<TocItem> onSelect;
  final VoidCallback onJumpTop;
  final VoidCallback onJumpBottom;
  final bool embedded;
  final VoidCallback? onClose;

  const ReadingTocSheet({
    super.key,
    required this.docTitle,
    required this.items,
    required this.activeIndex,
    required this.readingPct,
    required this.onSelect,
    required this.onJumpTop,
    required this.onJumpBottom,
    this.embedded = false,
    this.onClose,
  });

  @override
  State<ReadingTocSheet> createState() => _ReadingTocSheetState();
}

class _ReadingTocSheetState extends State<ReadingTocSheet> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _search = TextEditingController();
  String _query = '';

  late final int _minLevel;

  @override
  void initState() {
    super.initState();
    _minLevel = widget.items.isEmpty
        ? 1
        : widget.items.map((e) => e.level).reduce(math.min);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive(animate: false));
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _scrollToActive({bool animate = true}) {
    if (!mounted || !_scroll.hasClients || _query.isNotEmpty) return;
    final idx = widget.activeIndex.value;
    if (idx < 0 || idx >= widget.items.length) return;
    const estRowHeight = 48.0;
    final viewport = _scroll.position.viewportDimension;
    final target = (idx * estRowHeight - viewport * 0.35)
        .clamp(0.0, _scroll.position.maxScrollExtent);
    if (animate && !AppMotion.reduceMotion(context)) {
      _scroll.animateTo(
        target,
        duration: AppMotion.medium,
        curve: AppMotion.spatialCurve,
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glass = context.liquidGlass.enabled;
    final showSearch = widget.items.length >= 8;

    // 过滤后的 (原索引, 条目) 列表
    final q = _query.trim().toLowerCase();
    final filtered = <(int, TocItem)>[
      for (var i = 0; i < widget.items.length; i++)
        if (q.isEmpty || widget.items[i].text.toLowerCase().contains(q))
          (i, widget.items[i]),
    ];

    // 高可读性内嵌分组卡片底色（在液态玻璃下防止底层文章文字透字干扰）
    final groupBg = glass
        ? cs.surface.withValues(alpha: isDark ? 0.84 : 0.88)
        : cs.surfaceContainerLowest;
    final groupBorder = isDark
        ? Colors.white.withValues(alpha: glass ? 0.12 : 0.08)
        : Colors.black.withValues(alpha: glass ? 0.08 : 0.06);

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: widget.embedded ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── 1. 顶栏：大标题 + 元信息 + 关闭按钮（HIG 16pt 边距）──
            Padding(
              padding: EdgeInsets.fromLTRB(20, widget.embedded ? 14 : 4, 16, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Text(
                              '目录',
                              style: TextStyle(
                                fontSize: HIG.title3,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                color: cs.onSurface,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _metaPill(
                              context,
                              '${widget.items.length} 节'
                              '${widget.readingPct >= 0 ? ' · ${widget.readingPct}%' : ''}',
                            ),
                          ],
                        ),
                        if (widget.docTitle.trim().isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            widget.docTitle.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: HIG.footnote,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _closeButton(context),
                ],
              ),
            ),

            // ── 2. 搜索框（长目录自动显示，HIG 38pt 胶囊）──
            if (showSearch)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Container(
                  height: 38,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest
                        .withValues(alpha: isDark ? 0.65 : 0.72),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TextField(
                    controller: _search,
                    onChanged: (v) => setState(() => _query = v),
                    style: TextStyle(fontSize: HIG.subhead, color: cs.onSurface),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 9),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
                      hintText: '搜索章节…',
                      hintStyle: TextStyle(
                        fontSize: HIG.subhead,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                      ),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                Icons.cancel_rounded,
                                size: 17,
                                color: cs.onSurfaceVariant,
                              ),
                              onPressed: () {
                                _search.clear();
                                setState(() => _query = '');
                              },
                            )
                          : null,
                    ),
                  ),
                ),
              ),

            // ── 3. 快捷导航行（顶部 / 定位当前 / 底部）──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: ValueListenableBuilder<int>(
                valueListenable: widget.activeIndex,
                builder: (_, active, __) => Row(
                  children: [
                    _quickChip(
                      context,
                      icon: Icons.vertical_align_top_rounded,
                      label: '顶部',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        if (!widget.embedded) Navigator.pop(context);
                        widget.onJumpTop();
                      },
                    ),
                    const SizedBox(width: 8),
                    if (active >= 0 && active < widget.items.length && _query.isEmpty) ...[
                      _quickChip(
                        context,
                        icon: Icons.my_location_rounded,
                        label: '定位当前',
                        accent: true,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _scrollToActive(animate: true);
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    _quickChip(
                      context,
                      icon: Icons.vertical_align_bottom_rounded,
                      label: '底部',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        if (!widget.embedded) Navigator.pop(context);
                        widget.onJumpBottom();
                      },
                    ),
                  ],
                ),
              ),
            ),

            // ── 4. 内嵌分组目录列表（HIG 44pt+ 触控高度、清晰缩进层级）──
            Flexible(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Container(
                  decoration: BoxDecoration(
                    color: groupBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: groupBorder, width: 0.8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: filtered.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 36),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.search_off_rounded,
                                  size: 28, color: cs.onSurfaceVariant),
                              const SizedBox(height: 8),
                              Text(
                                '未找到匹配「${_query.trim()}」的章节',
                                style: TextStyle(
                                  fontSize: HIG.subhead,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        )
                      : ValueListenableBuilder<int>(
                          valueListenable: widget.activeIndex,
                          builder: (_, active, __) => Scrollbar(
                            controller: _scroll,
                            radius: const Radius.circular(4),
                            child: ListView.separated(
                              controller: _scroll,
                              shrinkWrap: !widget.embedded,
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              itemCount: filtered.length,
                              separatorBuilder: (_, idx) {
                                final nextDepth =
                                    (filtered[idx + 1].$2.level - _minLevel).clamp(0, 3);
                                return Divider(
                                  height: 0.5,
                                  thickness: 0.5,
                                  indent: 16.0 + nextDepth * 16.0,
                                  endIndent: 16,
                                  color: cs.outlineVariant.withValues(alpha: 0.35),
                                );
                              },
                              itemBuilder: (_, idx) {
                                final (origIndex, item) = filtered[idx];
                                return _tocRow(
                                  context,
                                  item: item,
                                  isCurrent: origIndex == active,
                                  isDark: isDark,
                                );
                              },
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tocRow(
    BuildContext context, {
    required TocItem item,
    required bool isCurrent,
    required bool isDark,
  }) {
    final cs = Theme.of(context).colorScheme;
    final depth = (item.level - _minLevel).clamp(0, 3);
    final leftIndent = depth * 16.0;
    final isTopLevel = depth == 0;

    return Material(
      color: isCurrent
          ? cs.primary.withValues(alpha: isDark ? 0.18 : 0.10)
          : Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          if (!widget.embedded) Navigator.pop(context);
          widget.onSelect(item);
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44.0),
          child: Padding(
            padding: EdgeInsets.fromLTRB(12 + leftIndent, 10, 14, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 左侧对齐指示：激活态显示 3×18 圆角竖条，非激活嵌套层级显示极细引导点
                SizedBox(
                  width: 10,
                  child: isCurrent
                      ? Center(
                          child: Container(
                            width: 3,
                            height: 18,
                            decoration: BoxDecoration(
                              color: cs.primary,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        )
                      : depth > 0
                          ? Center(
                              child: Container(
                                width: 4,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: cs.outlineVariant.withValues(alpha: 0.7),
                                  shape: BoxShape.circle,
                                ),
                              ),
                            )
                          : null,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    item.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isTopLevel
                          ? 15.0
                          : (depth == 1 ? 14.0 : 13.5),
                      height: 1.35,
                      fontWeight: isCurrent
                          ? FontWeight.w600
                          : (isTopLevel ? FontWeight.w600 : FontWeight.w400),
                      color: isCurrent
                          ? cs.primary
                          : (depth >= 2
                              ? cs.onSurfaceVariant
                              : cs.onSurface),
                    ),
                  ),
                ),
                if (isCurrent) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: isDark ? 0.25 : 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '当前',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: cs.primary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _metaPill(BuildContext context, String text) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _quickChip(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool accent = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = accent
        ? cs.primary.withValues(alpha: isDark ? 0.22 : 0.12)
        : cs.surfaceContainerHighest.withValues(alpha: isDark ? 0.65 : 0.72);
    final fg = accent ? cs.primary : cs.onSurfaceVariant;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: accent ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _closeButton(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: '关闭目录',
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => widget.embedded ? widget.onClose?.call() : Navigator.pop(context),
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest
                .withValues(alpha: isDark ? 0.7 : 0.8),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.close_rounded,
            size: 18,
            color: cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
