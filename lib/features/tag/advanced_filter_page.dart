import 'package:flutter/material.dart';

import '../../core/services/database_helper.dart';
import '../../core/services/offline_content_db.dart';
import '../../core/services/wikidot_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';
import '../detail/detail_page.dart';

/// 高级多标签组合筛选页（+包含标签 / -排除标签 / 关键词 / 隐藏已读 / 排序）
class AdvancedFilterPage extends StatefulWidget {
  final String? initialIncludeTag;

  const AdvancedFilterPage({super.key, this.initialIncludeTag});

  @override
  State<AdvancedFilterPage> createState() => _AdvancedFilterPageState();
}

class _AdvancedFilterPageState extends State<AdvancedFilterPage> {
  static const _popularTags = [
    'safe',
    'euclid',
    'keter',
    'thaumiel',
    'apollyon',
    '原创',
    'scp',
    '故事',
    '精品',
    '搞笑',
    '模因',
    '认知危害',
    '信息危害',
    '现实扭曲',
    '时间影响',
    '叙事',
    '逆模因',
    '人形生物',
    '超维度',
    'goi格式',
  ];

  final List<String> _includeTags = [];
  final List<String> _excludeTags = [];
  final TextEditingController _tagInputCtrl = TextEditingController();
  final TextEditingController _keywordCtrl = TextEditingController();
  bool _hideRead = false;
  String _sortBy = 'default'; // default | title | size_desc
  bool _searching = false;
  bool _hasSearched = false;
  String _sourceNote = '';
  List<({String link, String title, String tags, int size, bool isRead})>
      _results = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialIncludeTag != null &&
        widget.initialIncludeTag!.trim().isNotEmpty) {
      _includeTags.add(widget.initialIncludeTag!.trim());
      WidgetsBinding.instance.addPostFrameCallback((_) => _runSearch());
    }
  }

  @override
  void dispose() {
    _tagInputCtrl.dispose();
    _keywordCtrl.dispose();
    super.dispose();
  }

  void _cycleTag(String tag) {
    setState(() {
      if (_includeTags.contains(tag)) {
        _includeTags.remove(tag);
        _excludeTags.add(tag);
      } else if (_excludeTags.contains(tag)) {
        _excludeTags.remove(tag);
      } else {
        _includeTags.add(tag);
      }
    });
  }

  void _addCustomTag({required bool exclude}) {
    final raw = _tagInputCtrl.text.trim();
    if (raw.isEmpty) return;
    final clean = raw.replaceFirst(RegExp(r'^[+-]'), '').trim();
    if (clean.isEmpty) return;
    setState(() {
      _includeTags.remove(clean);
      _excludeTags.remove(clean);
      if (exclude || raw.startsWith('-')) {
        _excludeTags.add(clean);
      } else {
        _includeTags.add(clean);
      }
      _tagInputCtrl.clear();
    });
  }

  Future<void> _runSearch() async {
    if (_includeTags.isEmpty &&
        _excludeTags.isEmpty &&
        _keywordCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请至少选择一个标签或输入关键词')),
      );
      return;
    }

    setState(() {
      _searching = true;
      _hasSearched = true;
    });

    try {
      final readSet = await DatabaseHelper.getAllReadLinks();
      final out =
          <({String link, String title, String tags, int size, bool isRead})>[];

      if (OfflineContentDb.isLoaded) {
        final rows = await OfflineContentDb.filterByTags(
          includeTags: _includeTags,
          excludeTags: _excludeTags,
          keyword: _keywordCtrl.text.trim(),
          sortBy: _sortBy,
          limit: 200,
        );
        for (final r in rows) {
          final link = (r['link'] ?? '').toString();
          final norm = link.replaceAll(RegExp(r'^/+'), '');
          final isRead = readSet.contains(norm);
          if (_hideRead && isRead) continue;
          out.add((
            link: link,
            title: (r['title'] ?? link).toString(),
            tags: (r['tags'] ?? '').toString(),
            size: (r['uncompressed_size'] as num?)?.toInt() ?? 0,
            isRead: isRead,
          ));
        }
        _sourceNote = '来自离线内容库（支持多标签精确交集与排除）';
      } else if (_includeTags.isNotEmpty) {
        // 无离线库时使用主站标签接口 + 本地关键词与已读过滤
        final pages = await WikidotClient.instance
            .getPagesByTag(_includeTags.first, limit: 80);
        final kw = _keywordCtrl.text.trim().toLowerCase();
        for (final p in pages) {
          final norm = p.link.replaceAll(RegExp(r'^/+'), '');
          final isRead = readSet.contains(norm);
          if (_hideRead && isRead) continue;
          if (kw.isNotEmpty &&
              !p.title.toLowerCase().contains(kw) &&
              !p.link.toLowerCase().contains(kw)) {
            continue;
          }
          out.add((
            link: p.link,
            title: p.title,
            tags: _includeTags.first,
            size: 0,
            isRead: isRead,
          ));
        }
        if (_sortBy == 'title') {
          out.sort((a, b) => a.title.compareTo(b.title));
        }
        _sourceNote = _includeTags.length > 1 || _excludeTags.isNotEmpty
            ? '在线模式按首个包含标签检索；下载离线库后可解锁多标签精确交集/排除'
            : '来自在线标签检索';
      } else {
        _sourceNote = '在线模式请至少添加一个「+包含标签」，或先下载离线内容库';
      }

      if (mounted) {
        setState(() {
          _results = out;
          _searching = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _searching = false;
          _sourceNote = '筛选失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = AppTheme.isLiquidGlass;

    return Scaffold(
      backgroundColor:
          glass ? Colors.transparent : theme.scaffoldBackgroundColor,
      appBar: AppGlassAppBar(
        title: const Text('多标签高级筛选'),
        actions: [
          if (_includeTags.isNotEmpty || _excludeTags.isNotEmpty)
            TextButton(
              onPressed: () {
                setState(() {
                  _includeTags.clear();
                  _excludeTags.clear();
                  _keywordCtrl.clear();
                  _results = [];
                  _hasSearched = false;
                });
              },
              child: const Text('重置'),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
              children: [
                GlassCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '点击标签切换：+包含（绿） / -排除（红） / 取消',
                        style: TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: _popularTags.map((tag) {
                          final inc = _includeTags.contains(tag);
                          final exc = _excludeTags.contains(tag);
                          final bg = inc
                              ? Colors.green.withValues(alpha: 0.16)
                              : (exc
                                  ? Colors.red.withValues(alpha: 0.16)
                                  : theme.colorScheme.onSurface
                                      .withValues(alpha: 0.06));
                          final fg = inc
                              ? Colors.green.shade700
                              : (exc
                                  ? Colors.red.shade600
                                  : theme.colorScheme.onSurface);
                          final prefix = inc ? '+ ' : (exc ? '- ' : '');
                          return InkWell(
                            onTap: () => _cycleTag(tag),
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: bg,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: inc
                                      ? Colors.green.withValues(alpha: 0.5)
                                      : (exc
                                          ? Colors.red.withValues(alpha: 0.5)
                                          : Colors.transparent),
                                ),
                              ),
                              child: Text(
                                '$prefix$tag',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: (inc || exc)
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                  color: fg,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _tagInputCtrl,
                              decoration: const InputDecoration(
                                hintText: '自定义标签（如：反熵、异常艺术）',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onSubmitted: (_) => _addCustomTag(exclude: false),
                            ),
                          ),
                          const SizedBox(width: 6),
                          IconButton.filledTonal(
                            tooltip: '添加包含标签 (+)',
                            onPressed: () => _addCustomTag(exclude: false),
                            icon: const Icon(Icons.add_rounded, size: 18),
                          ),
                          const SizedBox(width: 4),
                          IconButton.filledTonal(
                            tooltip: '添加排除标签 (-)',
                            onPressed: () => _addCustomTag(exclude: true),
                            icon: const Icon(Icons.remove_rounded, size: 18),
                          ),
                        ],
                      ),
                      if (_includeTags.isNotEmpty || _excludeTags.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ..._includeTags.map((t) => Chip(
                                  label: Text('+$t',
                                      style: const TextStyle(fontSize: 12)),
                                  backgroundColor:
                                      Colors.green.withValues(alpha: 0.14),
                                  onDeleted: () =>
                                      setState(() => _includeTags.remove(t)),
                                  visualDensity: VisualDensity.compact,
                                )),
                            ..._excludeTags.map((t) => Chip(
                                  label: Text('-$t',
                                      style: const TextStyle(fontSize: 12)),
                                  backgroundColor:
                                      Colors.red.withValues(alpha: 0.14),
                                  onDeleted: () =>
                                      setState(() => _excludeTags.remove(t)),
                                  visualDensity: VisualDensity.compact,
                                )),
                          ],
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextField(
                        controller: _keywordCtrl,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded, size: 18),
                          hintText: '标题或编号关键词（选填）',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _runSearch(),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          FilterChip(
                            label: const Text('隐藏已读',
                                style: TextStyle(fontSize: 12)),
                            selected: _hideRead,
                            onSelected: (v) => setState(() => _hideRead = v),
                          ),
                          const SizedBox(width: 8),
                          DropdownButton<String>(
                            value: _sortBy,
                            underline: const SizedBox.shrink(),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: theme.colorScheme.onSurface,
                            ),
                            items: const [
                              DropdownMenuItem(
                                  value: 'default', child: Text('默认排序')),
                              DropdownMenuItem(
                                  value: 'title', child: Text('标题 A-Z')),
                              DropdownMenuItem(
                                  value: 'size_desc', child: Text('篇幅从长到短')),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _sortBy = v);
                            },
                          ),
                          const Spacer(),
                          FilledButton.icon(
                            onPressed: _searching ? null : _runSearch,
                            icon: const Icon(Icons.filter_alt_rounded, size: 17),
                            label: const Text('开始筛选'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_hasSearched) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
                    child: Row(
                      children: [
                        Text(
                          _searching
                              ? '正在筛选…'
                              : '匹配 ${_results.length} 篇文档',
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _sourceNote,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_searching)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_results.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(28),
                      child: Center(
                        child: Text(
                          '没有找到符合条件的文档，试着减少筛选标签',
                          style: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  else
                    GlassCard(
                      child: Column(
                        children: [
                          for (var i = 0; i < _results.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: 1,
                                color: theme.dividerColor
                                    .withValues(alpha: 0.3),
                              ),
                            ListTile(
                              dense: true,
                              title: Text(
                                _results[i].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              subtitle: Text(
                                _results[i].tags.isNotEmpty
                                    ? _results[i].tags
                                    : _results[i].link,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              trailing: _results[i].isRead
                                  ? Icon(
                                      Icons.check_circle_outline_rounded,
                                      size: 16,
                                      color: theme.colorScheme.primary,
                                    )
                                  : const Icon(Icons.chevron_right_rounded,
                                      size: 18),
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => DetailPage(
                                      link: _results[i].link,
                                      title: _results[i].title,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
