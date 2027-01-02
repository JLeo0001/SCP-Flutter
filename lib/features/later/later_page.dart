import 'package:flutter/material.dart';
import '../../core/constants.dart';
import 'like_list_page.dart';
import 'record_list_page.dart';
import 'read_list_page.dart';
import '../../core/services/database_helper.dart';
import '../../core/theme/liquid_glass.dart';
import '../detail/batch_cache_dialog.dart';

/// 待读页 — 4 个短标签均分布局，避免右侧空白
class LaterPage extends StatefulWidget {
  final int initialTab;
  const LaterPage({super.key, this.initialTab = 0});

  @override
  State<LaterPage> createState() => _LaterPageState();
}

class _LaterPageState extends State<LaterPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this, initialIndex: widget.initialTab);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glass = context.liquidGlass.enabled;
    return Scaffold(
      extendBodyBehindAppBar: glass,
      appBar: AppGlassAppBar(
        title: const Text('待读'),
        actions: [
          AppGlassIconButton(
            icon: const Icon(Icons.cloud_download_outlined, size: 20),
            tooltip: '批量离线缓存待读队列',
            onPressed: () async {
              final recs = await DatabaseHelper.getRecords(SCPConstants.laterType);
              if (!context.mounted) return;
              if (recs.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('待读列表为空，暂无需缓存的文档'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
                return;
              }
              await showBatchCacheDialog(
                context,
                listName: '稍后再看',
                items: [for (final r in recs) (link: r.link, title: r.title)],
              );
            },
          ),
        ],
        bottom: AppGlassTabBar(
          controller: _tabController,
          isScrollable: false,
          tabs: const [
            Tab(text: '待读'),
            Tab(text: '历史'),
            Tab(text: '已读'),
            Tab(text: '收藏'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          RecordListPage(viewListType: SCPConstants.laterType),
          RecordListPage(viewListType: SCPConstants.historyType),
          const ReadListPage(),
          const LikeListPage(),
        ],
      ),
    );
  }
}
