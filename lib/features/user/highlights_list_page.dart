import 'package:flutter/material.dart';

import '../../core/models/reading_highlight.dart';
import '../../core/services/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';
import '../detail/detail_page.dart';
import '../detail/highlight_sheets.dart';
import '../detail/quote_card_sheet.dart';

/// 全部划线高亮与批注汇总页（按文章分组、支持颜色筛选与关键词搜索）
class HighlightsListPage extends StatefulWidget {
  const HighlightsListPage({super.key});

  @override
  State<HighlightsListPage> createState() => _HighlightsListPageState();
}

class _HighlightsListPageState extends State<HighlightsListPage> {
  List<ReadingHighlight> _all = [];
  bool _loading = true;
  String _query = '';
  String? _colorFilter;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await DatabaseHelper.getAllHighlights();
    if (!mounted) return;
    setState(() {
      _all = rows;
      _loading = false;
    });
  }

  List<ReadingHighlight> get _filtered {
    final q = _query.trim().toLowerCase();
    return _all.where((h) {
      if (_colorFilter != null && h.colorKey != _colorFilter) return false;
      if (q.isEmpty) return true;
      return h.quote.toLowerCase().contains(q) ||
          h.note.toLowerCase().contains(q) ||
          h.title.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _editHighlight(ReadingHighlight h) async {
    await showAppGlassBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => HighlightEditorSheet(
        quote: h.quote,
        initialColorKey: h.colorKey,
        initialNote: h.note,
        isEditing: true,
        onShareCard: () => _openQuoteCard(h),
        onDelete: () async {
          await DatabaseHelper.deleteHighlight(h.id);
          await _load();
        },
        onSave: (colorKey, note) async {
          await DatabaseHelper.upsertHighlight(h.copyWith(
            colorKey: colorKey,
            note: note,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ));
          await _load();
        },
      ),
    );
  }

  Future<void> _openQuoteCard(ReadingHighlight h) async {
    await showAppGlassBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => QuoteCardSheet(
        quote: h.quote,
        sourceTitle: h.title,
        sourceLink: h.link,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final list = _filtered;

    return Scaffold(
      appBar: AppGlassAppBar(
        title: Text('划线与批注 (${_all.length})'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: '搜索划线原文、批注或文档标题…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 6),
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: const Text('全部'),
                        selected: _colorFilter == null,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _colorFilter = null),
                      ),
                      const SizedBox(width: 8),
                      ...ReadingHighlight.palette.map((p) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              avatar: CircleAvatar(
                                backgroundColor: p.color,
                                radius: 6,
                              ),
                              label: Text(p.label),
                              selected: _colorFilter == p.key,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => setState(() =>
                                  _colorFilter =
                                      _colorFilter == p.key ? null : p.key),
                            ),
                          )),
                    ],
                  ),
                ),
                Expanded(
                  child: list.isEmpty
                      ? Center(
                          child: Text(
                            _all.isEmpty
                                ? '暂无划线批注\n在阅读页长按选中正文即可高亮并写笔记'
                                : '没有匹配的划线批注',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                          itemCount: list.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final h = list[i];
                            final accent = ReadingHighlight.colorOf(h.colorKey);
                            return Card(
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(
                                  color:
                                      cs.outlineVariant.withValues(alpha: 0.45),
                                ),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => _editHighlight(h),
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding:
                                            const EdgeInsets.only(left: 10),
                                        decoration: BoxDecoration(
                                          border: Border(
                                            left: BorderSide(
                                                color: accent, width: 3.5),
                                          ),
                                        ),
                                        child: Text(
                                          h.quote,
                                          style: TextStyle(
                                            fontSize: HIG.subhead,
                                            height: 1.5,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                      ),
                                      if (h.note.trim().isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          h.note.trim(),
                                          style: TextStyle(
                                            fontSize: HIG.footnote,
                                            height: 1.45,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: GestureDetector(
                                              onTap: () {
                                                Navigator.push(
                                                  context,
                                                  MaterialPageRoute(
                                                    builder: (_) => DetailPage(
                                                      link: h.link,
                                                      title: h.title,
                                                    ),
                                                  ),
                                                );
                                              },
                                              child: Text(
                                                h.title.isEmpty
                                                    ? h.link
                                                    : h.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: cs.primary,
                                                ),
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: '金句卡片',
                                            visualDensity:
                                                VisualDensity.compact,
                                            icon: const Icon(
                                                Icons.style_outlined,
                                                size: 18),
                                            onPressed: () => _openQuoteCard(h),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}
