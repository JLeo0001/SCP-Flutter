import 'dart:async';

import 'package:flutter/material.dart';
import '../../core/backend/backend_service.dart';
import '../../core/services/preference_service.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';
import '../detail/detail_page.dart';
import '../tag/advanced_filter_page.dart';

/// 搜索页 — 通过 BackendService 统一路由（离线FTS5 / 标题搜索）
class SearchPage extends StatefulWidget {
  final String initialKeyword;

  const SearchPage({super.key, this.initialKeyword = ''});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _backend = BackendService.instance;
  late final TextEditingController _searchController;
  List<Map<String, dynamic>> _results = [];
  bool _searching = false;
  bool _isOfflineSearch = false;

  Timer? _debounce;
  int _searchId = 0;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.initialKeyword);
    if (widget.initialKeyword.isNotEmpty) {
      _search(widget.initialKeyword);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String keyword) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 260), () {
      _search(keyword);
    });
  }

  Future<void> _search(String keyword) async {
    if (keyword.isEmpty) {
      setState(() {
        _results = [];
        _searching = false;
      });
      return;
    }

    final id = ++_searchId;
    setState(() => _searching = true);

    try {
      final results = await _backend.search(keyword, limit: 50);
      if (!mounted || id != _searchId) return;
      setState(() {
        _results = results;
        _isOfflineSearch = results.any(
          (r) => (r['snippet'] as String? ?? '').isNotEmpty,
        );
        _searching = false;
      });
    } catch (_) {
      if (mounted && id == _searchId) setState(() => _searching = false);
    }
  }

  bool get _canFts =>
      _backend.isOfflineAvailable && PreferenceService.getPreferOffline();

  IconData _typeIcon(int? scpType) {
    return switch (scpType) {
      1 || 2 => Icons.description_outlined, // SCP
      7 || 8 => Icons.auto_stories_outlined, // 故事
      9 || 10 => Icons.bookmark_border, // 设定
      17 => Icons.groups_outlined, // GoI
      21 || 22 => Icons.explore_outlined, // 漫游
      24 => Icons.info_outline, // 信息页
      _ => Icons.article_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final marginH = context.higHorizontalMargin;

    return Scaffold(
      appBar: AppGlassAppBar(
        title: AppGlassTextField(
          controller: _searchController,
          autofocus: true,
          decoration: InputDecoration(
            hintText: _canFts ? '全文搜索SCP文档...' : '搜索SCP标题...',
            border: InputBorder.none,
            hintStyle: TextStyle(color: cs.onSurface.withValues(alpha: 0.45)),
          ),
          style: TextStyle(color: cs.onSurface),
          onChanged: _onSearchChanged,
        ),
              actions: [
          IconButton(
            tooltip: '多标签高级筛选',
            icon: const Icon(Icons.filter_alt_outlined),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdvancedFilterPage()),
              );
            },
          ),
        ],
      ),
      body: _searching
          ? const Center(child: AppGlassCircularProgressIndicator())
          : _results.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.search,
                          size: 64,
                          color: cs.onSurface.withValues(alpha: 0.16),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _canFts
                              ? '输入关键词搜索文档全文'
                              : '输入关键词搜索SCP标题\n(加载离线数据库后可搜索全文)',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: cs.onSurface.withValues(alpha: 0.48),
                            fontSize: HIG.subhead,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : HigContentContainer(
                  maxWidth: context.isTwoColumnLayout ? 1080 : 820,
                  padding: EdgeInsets.symmetric(horizontal: marginH),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_isOfflineSearch)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                          child: Text(
                            '全文搜索 ${_results.length} 条结果',
                            style: TextStyle(
                              fontSize: HIG.caption1,
                              fontWeight: FontWeight.w500,
                              color: cs.primary,
                            ),
                          ),
                        ),
                      Expanded(
                        child: context.isTwoColumnLayout
                            ? GridView.builder(
                                physics: const BouncingScrollPhysics(),
                                padding: const EdgeInsets.only(top: 8, bottom: 24),
                                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 8,
                                  mainAxisExtent: 86,
                                ),
                                itemCount: _results.length,
                                itemBuilder: (context, i) => _buildResultCard(context, cs, _results[i], inGrid: true),
                              )
                            : ListView.builder(
                                physics: const BouncingScrollPhysics(),
                                padding: const EdgeInsets.only(top: 8, bottom: 24),
                                itemCount: _results.length,
                                itemBuilder: (context, i) => _buildResultCard(context, cs, _results[i]),
                              ),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _buildResultCard(
    BuildContext context,
    ColorScheme cs,
    Map<String, dynamic> item, {
    bool inGrid = false,
  }) {
    final link = item['link'] as String? ?? '';
    final title = item['title'] as String? ?? '';
    final snippet = item['snippet'] as String? ?? '';
    final scpType = item['scp_type'] as int?;
    final index = item['_index'] as int?;

    return AppPressable(
      pressedScale: 0.985,
      child: GlassCard(
        margin: inGrid ? EdgeInsets.zero : const EdgeInsets.only(bottom: 8),
        child: AppGlassListTile(
          leading: Icon(
            _typeIcon(scpType),
            size: 20,
            color: cs.primary.withValues(alpha: 0.75),
          ),
          title: Text(
            title,
            maxLines: inGrid ? 1 : 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: snippet.isNotEmpty
              ? Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _stripTags(snippet),
                    maxLines: inGrid ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: HIG.caption1,
                      color: cs.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                )
              : null,
          trailing: const Icon(Icons.chevron_right, size: 18),
          onTap: () {
            final cleanLink = link.startsWith('/') ? link.substring(1) : link;
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => DetailPage(
                  link: cleanLink,
                  title: title,
                  scpType: scpType,
                  index: index,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// 移除 FTS5 snippet 中的 <b></b> 标记用于纯文本显示
  String _stripTags(String html) {
    return html.replaceAll(RegExp(r'<[^>]*>'), '');
  }
}
