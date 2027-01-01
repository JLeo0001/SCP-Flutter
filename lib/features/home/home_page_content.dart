import 'package:flutter/material.dart';
import '../../core/constants.dart';
import '../../core/backend/backend_service.dart';
import '../../core/models/feed_model.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';
import '../feed/feed_page.dart';
import '../feed/top_rated_page.dart';
import '../tag/tag_cloud_page.dart';
import '../library/library_page.dart';
import '../story/story_settings_page.dart';
import '../category/group_list_page.dart';
import '../category/doc_list_page.dart';
import '../category/international_page.dart';
import 'widgets/feed_item.dart';

/// 首页内容 — 基于 Apple HIG Layout 视觉层级、自适应网格与 Sliver 懒加载重构
class HomePageContent extends StatefulWidget {
  const HomePageContent({super.key});

  @override
  State<HomePageContent> createState() => _HomePageContentState();
}

class _HomePageContentState extends State<HomePageContent> {
  final _backend = BackendService.instance;
  List<FeedModel> _latestCreate = [];
  List<FeedModel> _latestTranslate = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadFeedIndex();
  }

  Future<void> _loadFeedIndex({bool forceRefresh = false}) async {
    try {
      final results = await Future.wait([
        _backend.getLatestScp(limit: 10, forceRefresh: forceRefresh),
        _backend.getLatestTranslated(limit: 10, forceRefresh: forceRefresh),
      ]);
      if (mounted) {
        setState(() {
          _latestCreate = results[0]
              .map((p) => FeedModel(title: p.title, link: p.link))
              .toList();
          _latestTranslate = results[1]
              .map((p) => FeedModel(title: p.title, link: p.link))
              .toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final marginH = context.higHorizontalMargin;
    final gridCols = context.higGridColumns;
    final maxW = context.isRegularWidth ? 920.0 : double.infinity;

    return RefreshIndicator(
      onRefresh: () => _loadFeedIndex(forceRefresh: true),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            scrollCacheExtent: const ScrollCacheExtent.pixels(600),
            slivers: [
              // ── 1. 快速入口（最高优先级，靠上靠前）──
              SliverPadding(
                padding: EdgeInsets.fromLTRB(marginH, 16, marginH, 0),
                sliver: const SliverToBoxAdapter(
                  child: HigSectionHeader(title: '快速入口'),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: marginH),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: gridCols,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.08,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _buildEntryTile(context, _entries[i], i, cs),
                    childCount: _entries.length,
                  ),
                ),
              ),

              // ── 2. 快捷发现操作行（评分与标签）──
              SliverPadding(
                padding: EdgeInsets.fromLTRB(marginH, 16, marginH, 0),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Expanded(
                        child: AppGlassTonalButton(
                          label: '最高评分',
                          icon: Icons.star_rounded,
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const TopRatedPage()),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AppGlassTonalButton(
                          label: '标签检索',
                          icon: Icons.label_rounded,
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const TagCloudPage()),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── 3. 最新原创（HIG 分组卡片 + 渐进披露）──
              SliverPadding(
                padding: EdgeInsets.fromLTRB(marginH, 24, marginH, 0),
                sliver: SliverToBoxAdapter(
                  child: HigSectionHeader(
                    title: '最新原创',
                    actionLabel: '更多',
                    onAction: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const FeedPage()),
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: marginH),
                sliver: SliverToBoxAdapter(
                  child: _buildFeedGroup(_latestCreate, cs),
                ),
              ),

              // ── 4. 最新翻译（HIG 分组卡片 + 渐进披露）──
              SliverPadding(
                padding: EdgeInsets.fromLTRB(marginH, 24, marginH, 0),
                sliver: SliverToBoxAdapter(
                  child: HigSectionHeader(
                    title: '最新翻译',
                    actionLabel: '更多',
                    onAction: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const FeedPage()),
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(marginH, 0, marginH, 32),
                sliver: SliverToBoxAdapter(
                  child: _buildFeedGroup(_latestTranslate, cs),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEntryTile(
      BuildContext context, _GridEntry e, int index, ColorScheme cs) {
    return AppStaggeredEntrance(
      index: index,
      child: AppPressable(
        enableHaptics: true,
        pressedScale: 0.95,
        onTap: () {
          Widget page;
          if (e.type == Entry.internationalDoc) {
            page = const InternationalPage();
          } else if (e.type == Entry.libraryDoc) {
            page = const LibraryPage();
          } else if (e.type == Entry.storyDoc) {
            page = const StorySettingsPage();
          } else if (e.direct) {
            page = DocListPage(saveType: e.type, title: e.label);
          } else {
            page = GroupListPage(entryType: e.type);
          }
          Navigator.push(context, MaterialPageRoute(builder: (_) => page));
        },
        child: GlassCard(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/icons/${e.asset}.png',
                    width: 34,
                    height: 34,
                    cacheWidth: 96,
                    cacheHeight: 96,
                    errorBuilder: (_, __, ___) => Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: cs.primaryContainer.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(e.icon, size: 22, color: cs.primary),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  e.label,
                  style: TextStyle(
                    fontSize: HIG.footnote,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFeedGroup(List<FeedModel> items, ColorScheme cs) {
    if (_loading) {
      return const GlassCard(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(child: AppGlassCircularProgressIndicator()),
        ),
      );
    }
    if (items.isEmpty) {
      return GlassCard(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
          child: Text(
            '暂无数据，下拉刷新重试',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: HIG.subhead,
              color: cs.onSurface.withValues(alpha: 0.45),
            ),
          ),
        ),
      );
    }
    return HigGroupedSection(
      dividerIndent: 62,
      children: [
        for (var i = 0; i < items.length; i++)
          FeedItem(feed: items[i], grouped: true),
      ],
    );
  }
}

class _GridEntry {
  final String label;
  final IconData icon;
  final int type;
  final bool direct;
  final String asset; // assets/icons/ 下的文件名，空字符串表示不使用
  const _GridEntry(this.label, this.icon, this.type, [this.direct = false, this.asset = '']);
}

const _entries = [
  _GridEntry('SCP系列', Icons.article_outlined, Entry.scpDoc, false, 'scp'),
  _GridEntry('SCP-CN系列', Icons.language, Entry.scpCnDoc, false, 'scp-cn'),
  _GridEntry('故事与设定', Icons.auto_stories_outlined, Entry.storyDoc),
  _GridEntry('放逐者图书馆', Icons.explore_outlined, Entry.wanderDoc, false, 'wanderers'),
  _GridEntry('图书馆', Icons.local_library_outlined, Entry.libraryDoc, true),
  _GridEntry('国际版', Icons.public_outlined, Entry.internationalDoc, true, 'international'),
];
