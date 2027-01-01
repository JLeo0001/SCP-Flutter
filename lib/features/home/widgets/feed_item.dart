import 'package:flutter/material.dart';
import '../../../core/models/feed_model.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/liquid_glass.dart';
import '../../detail/detail_page.dart';

/// Feed 列表项 — 支持独立卡片与 HIG 分组列表行两种呈现，满足 44pt 最小触控行高
class FeedItem extends StatelessWidget {
  final FeedModel feed;

  /// 为 true 时作为 HigGroupedSection 的内部行，避免重复嵌套圆角卡片。
  final bool grouped;

  const FeedItem({super.key, required this.feed, this.grouped = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final row = InkWell(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DetailPage(link: feed.link, title: feed.title),
        ),
      ),
      borderRadius: BorderRadius.circular(grouped ? 0 : HIG.cardRadius),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: HIG.minRowHeight + 10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.article_outlined, size: 18, color: cs.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      feed.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: HIG.subhead,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurface,
                        height: 1.25,
                      ),
                    ),
                    if (feed.createdTime.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        feed.createdTime,
                        style: TextStyle(
                          fontSize: HIG.caption1,
                          color: cs.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, size: 18, color: cs.onSurface.withValues(alpha: 0.35)),
            ],
          ),
        ),
      ),
    );

    if (grouped) {
      return AppPressable(pressedScale: 0.99, child: row);
    }

    return RepaintBoundary(
      child: AppPressable(
        pressedScale: 0.985,
        child: GlassCard(
          margin: const EdgeInsets.only(bottom: 6),
          child: row,
        ),
      ),
    );
  }
}
