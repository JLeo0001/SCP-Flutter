import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/services/wikidot_client.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/hig_layout.dart';
import '../../../core/theme/liquid_glass.dart';
import '../../detail/detail_page.dart';

/// 首页站点公告卡片 — 展示 SCP-CN 官网首页活动公告与横幅（联网按最优数据源拉取）
class HomeAnnouncementCard extends StatefulWidget {
  const HomeAnnouncementCard({
    super.key,
    required this.announcement,
    required this.loading,
    required this.failed,
    required this.onRetry,
  });

  final HomeAnnouncement? announcement;
  final bool loading;
  final bool failed;
  final VoidCallback onRetry;

  @override
  State<HomeAnnouncementCard> createState() => _HomeAnnouncementCardState();
}

class _HomeAnnouncementCardState extends State<HomeAnnouncementCard> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  void _clearRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  Future<void> _openLink(String link, {String title = ''}) async {
    final trimmed = link.trim();
    if (trimmed.isEmpty) return;
    if (trimmed.startsWith('/')) {
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DetailPage(
            link: trimmed,
            title: title.isNotEmpty ? title : '站点公告',
          ),
        ),
      );
      return;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ann = widget.announcement;

    // 首次加载中占位
    if (ann == null && widget.loading) {
      return GlassCard(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          child: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: AppGlassCircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Text(
                '正在从在线数据源加载站点公告…',
                style: TextStyle(
                  fontSize: HIG.footnote,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 加载失败且无缓存
    if (ann == null || ann.isEmpty) {
      if (!widget.failed) return const SizedBox.shrink();
      return GlassCard(
        margin: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: widget.onRetry,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.cloud_off_rounded, size: 18, color: cs.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '暂时无法获取站点公告，点击重试',
                    style: TextStyle(
                      fontSize: HIG.footnote,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                Icon(Icons.refresh_rounded, size: 18, color: cs.primary),
              ],
            ),
          ),
        ),
      );
    }

    _clearRecognizers();
    final twoCol = context.isTwoColumnLayout;
    final hasText = ann.paragraphs.isNotEmpty;
    final hasBanners = ann.banners.isNotEmpty;

    final textWidget = hasText ? _buildParagraphs(cs, ann.paragraphs) : null;
    final bannersWidget = hasBanners ? _buildBanners(cs, ann.banners) : null;

    return GlassCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: twoCol && textWidget != null && bannersWidget != null
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(flex: 6, child: textWidget),
                  const SizedBox(width: 16),
                  Expanded(flex: 5, child: bannersWidget),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (textWidget != null) textWidget,
                  if (textWidget != null && bannersWidget != null)
                    const SizedBox(height: 14),
                  if (bannersWidget != null) bannersWidget,
                ],
              ),
      ),
    );
  }

  Widget _buildParagraphs(
      ColorScheme cs, List<List<AnnouncementSpan>> paragraphs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < paragraphs.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              style: TextStyle(
                fontSize: HIG.subhead,
                height: 1.55,
                color: cs.onSurface,
              ),
              children: [
                for (final span in paragraphs[i]) _buildInlineSpan(cs, span),
              ],
            ),
          ),
        ],
      ],
    );
  }

  InlineSpan _buildInlineSpan(ColorScheme cs, AnnouncementSpan span) {
    final hasLink = span.link != null && span.link!.isNotEmpty;
    TapGestureRecognizer? recognizer;
    if (hasLink) {
      recognizer = TapGestureRecognizer()
        ..onTap = () => _openLink(span.link!, title: span.text);
      _recognizers.add(recognizer);
    }

    return TextSpan(
      text: span.text,
      recognizer: recognizer,
      style: TextStyle(
        color: hasLink
            ? cs.primary
            : (span.isUser ? cs.onSurface : cs.onSurface),
        fontWeight: (span.bold || hasLink || span.isUser)
            ? FontWeight.w600
            : FontWeight.w400,
        decoration: hasLink ? TextDecoration.underline : TextDecoration.none,
        decorationColor: hasLink ? cs.primary.withValues(alpha: 0.45) : null,
      ),
    );
  }

  Widget _buildBanners(ColorScheme cs, List<AnnouncementBanner> banners) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < banners.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _buildSingleBanner(cs, banners[i]),
        ],
      ],
    );
  }

  Widget _buildSingleBanner(ColorScheme cs, AnnouncementBanner banner) {
    final img = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Image.network(
        banner.imageUrl,
        fit: BoxFit.cover,
        width: double.infinity,
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
        },
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return Container(
            height: 120,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const SizedBox(
              width: 22,
              height: 22,
              child: AppGlassCircularProgressIndicator(strokeWidth: 2),
            ),
          );
        },
        errorBuilder: (_, __, ___) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(Icons.campaign_outlined, size: 20, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  banner.alt.isNotEmpty ? banner.alt : '查看活动详情',
                  style: TextStyle(
                    fontSize: HIG.subhead,
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: cs.primary),
            ],
          ),
        ),
      ),
    );

    if (banner.link == null || banner.link!.isEmpty) return img;
    return AppPressable(
      enableHaptics: true,
      pressedScale: 0.98,
      onTap: () => _openLink(
        banner.link!,
        title: banner.alt.isNotEmpty ? banner.alt : '活动中心',
      ),
      child: img,
    );
  }
}
