import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/reading_list_model.dart';
import '../../core/backend/backend_service.dart';
import '../../core/services/database_helper.dart';
import '../../core/services/epub_export_service.dart';
import '../../core/services/tts_queue_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';
import '../detail/batch_cache_dialog.dart';
import '../detail/detail_page.dart';

/// 阅读页底部弹窗：将当前文章加入 / 移出一个或多个自定义书单
Future<void> showAddToReadingListSheet(
  BuildContext context, {
  required String link,
  required String title,
}) async {
  await showAppGlassBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _AddToReadingListSheet(link: link, title: title),
  );
}

class _AddToReadingListSheet extends StatefulWidget {
  final String link;
  final String title;

  const _AddToReadingListSheet({required this.link, required this.title});

  @override
  State<_AddToReadingListSheet> createState() => _AddToReadingListSheetState();
}

class _AddToReadingListSheetState extends State<_AddToReadingListSheet> {
  List<ReadingListModel> _lists = [];
  Set<String> _memberIds = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final lists = await DatabaseHelper.getReadingLists();
    final ids = await DatabaseHelper.getReadingListIdsForLink(widget.link);
    if (!mounted) return;
    setState(() {
      _lists = lists;
      _memberIds = ids;
      _loading = false;
    });
  }

  Future<void> _toggle(ReadingListModel list) async {
    HapticFeedback.selectionClick();
    if (_memberIds.contains(list.id)) {
      await DatabaseHelper.removeItemFromReadingList(list.id, widget.link);
      _memberIds.remove(list.id);
    } else {
      await DatabaseHelper.addItemToReadingList(
        listId: list.id,
        link: widget.link,
        title: widget.title,
      );
      _memberIds.add(list.id);
    }
    await _load();
  }

  Future<void> _createNew() async {
    final created = await _showListEditorDialog(context);
    if (created == null) return;
    await DatabaseHelper.upsertReadingList(created);
    await DatabaseHelper.addItemToReadingList(
      listId: created.id,
      link: widget.link,
      title: widget.title,
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.65,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
              child: Row(
                children: [
                  Text(
                    '加入自定义书单',
                    style: TextStyle(
                      fontSize: HIG.title3,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _createNew,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('新建书单'),
                  ),
                ],
              ),
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              )
            else if (_lists.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
                child: Column(
                  children: [
                    Icon(Icons.bookmarks_outlined,
                        size: 36, color: cs.onSurfaceVariant),
                    const SizedBox(height: 10),
                    Text(
                      '还没有自定义书单\n点击右上角「新建书单」按题材归类收藏',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: HIG.subhead,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  itemCount: _lists.length,
                  itemBuilder: (_, i) {
                    final l = _lists[i];
                    final checked = _memberIds.contains(l.id);
                    final color = ReadingListModel.colorOf(l.colorKey);
                    return CheckboxListTile(
                      value: checked,
                      onChanged: (_) => _toggle(l),
                      secondary: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.folder_special_rounded,
                            color: color, size: 19),
                      ),
                      title: Text(l.name),
                      subtitle: Text(
                        l.description.isNotEmpty
                            ? '${l.itemCount} 篇 · ${l.description}'
                            : '${l.itemCount} 篇文档',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Future<ReadingListModel?> _showListEditorDialog(
  BuildContext context, {
  ReadingListModel? existing,
}) async {
  final nameCtrl = TextEditingController(text: existing?.name ?? '');
  final descCtrl = TextEditingController(text: existing?.description ?? '');
  String colorKey = existing?.colorKey ?? 'crimson';
  String? errorText;

  return showDialog<ReadingListModel>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setState) {
          return AlertDialog(
            title: Text(existing == null ? '新建书单' : '编辑书单'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: '书单名称',
                      hintText: '如：逆模因精选、神作二刷',
                      errorText: errorText,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) {
                      if (errorText != null) setState(() => errorText = null);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: '简介（可选）',
                      hintText: '备注这个书单的主题或阅读顺序',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: ReadingListModel.palette.map((p) {
                      final sel = p.key == colorKey;
                      return GestureDetector(
                        onTap: () => setState(() => colorKey = p.key),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: p.color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: sel
                                  ? Theme.of(ctx).colorScheme.onSurface
                                  : Colors.transparent,
                              width: 2.2,
                            ),
                          ),
                          child: sel
                              ? const Icon(Icons.check_rounded,
                                  size: 15, color: Colors.white)
                              : null,
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  final name = nameCtrl.text.trim();
                  if (name.isEmpty) {
                    setState(() => errorText = '请输入书单名称');
                    return;
                  }
                  final now = DateTime.now().millisecondsSinceEpoch;
                  Navigator.pop(
                    ctx,
                    ReadingListModel(
                      id: existing?.id ?? 'list_$now',
                      name: name,
                      description: descCtrl.text.trim(),
                      colorKey: colorKey,
                      createdAt: existing?.createdAt ?? now,
                      updatedAt: now,
                      itemCount: existing?.itemCount ?? 0,
                    ),
                  );
                },
                child: const Text('保存'),
              ),
            ],
          );
        },
      );
    },
  );
}

/// 自定义书单管理页
class ReadingListsPage extends StatefulWidget {
  const ReadingListsPage({super.key});

  @override
  State<ReadingListsPage> createState() => _ReadingListsPageState();
}

class _ReadingListsPageState extends State<ReadingListsPage> {
  List<ReadingListModel> _lists = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final lists = await DatabaseHelper.getReadingLists();
    if (!mounted) return;
    setState(() {
      _lists = lists;
      _loading = false;
    });
  }

  Future<void> _createOrEdit([ReadingListModel? existing]) async {
    final res = await _showListEditorDialog(context, existing: existing);
    if (res == null) return;
    await DatabaseHelper.upsertReadingList(res);
    await _load();
  }

  Future<void> _deleteList(ReadingListModel list) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除书单'),
        content: Text('确定删除「${list.name}」？书单内的条目仅从分组移除，不会删除离线缓存。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await DatabaseHelper.deleteReadingList(list.id);
    await _load();
  }

  Future<void> _importListJson() async {
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入书单 JSON'),
        content: TextField(
          controller: ctrl,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: '粘贴导出的书单 JSON 文本…',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (raw == null || raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final name = (map['name'] ?? '').toString().trim();
      final items = (map['items'] as List?) ?? [];
      if (name.isEmpty) throw Exception('缺少书单名称');
      final now = DateTime.now().millisecondsSinceEpoch;
      final list = ReadingListModel(
        id: 'list_$now',
        name: name,
        description: (map['description'] ?? '').toString().trim(),
        colorKey: (map['colorKey'] ?? 'crimson').toString(),
        createdAt: now,
        updatedAt: now,
      );
      await DatabaseHelper.upsertReadingList(list);
      int added = 0;
      for (final it in items) {
        if (it is! Map) continue;
        final link = (it['link'] ?? '').toString().trim();
        final title = (it['title'] ?? link).toString().trim();
        if (link.isEmpty) continue;
        await DatabaseHelper.addItemToReadingList(
          listId: list.id,
          link: link,
          title: title,
        );
        added++;
      }
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已导入书单「$name」（$added 篇）'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('导入失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppGlassAppBar(
        title: const Text('自定义书单'),
        actions: [
          IconButton(
            tooltip: '导入书单',
            icon: const Icon(Icons.file_download_outlined),
            onPressed: _importListJson,
          ),
          IconButton(
            tooltip: '新建书单',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _createOrEdit(),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _lists.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.bookmarks_outlined,
                            size: 48, color: cs.onSurfaceVariant),
                        const SizedBox(height: 12),
                        Text(
                          '还没有自定义书单',
                          style: TextStyle(
                            fontSize: HIG.title3,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '按题材整理最爱的 SCP 条目，支持一键批量离线缓存与导出分享',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: HIG.subhead,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          onPressed: () => _createOrEdit(),
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('创建第一个书单'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _lists.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final l = _lists[i];
                    final color = ReadingListModel.colorOf(l.colorKey);
                    return Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.45),
                        ),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 6),
                        leading: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(Icons.folder_special_rounded,
                              color: color, size: 22),
                        ),
                        title: Text(
                          l.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          l.description.isNotEmpty
                              ? '${l.itemCount} 篇 · ${l.description}'
                              : '${l.itemCount} 篇文档',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) {
                            if (v == 'edit') _createOrEdit(l);
                            if (v == 'delete') _deleteList(l);
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('编辑')),
                            PopupMenuItem(value: 'delete', child: Text('删除')),
                          ],
                        ),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ReadingListDetailPage(list: l),
                            ),
                          );
                          _load();
                        },
                      ),
                    );
                  },
                ),
    );
  }
}

/// 单个书单详情页：浏览条目、连读、批量离线缓存与导出 JSON
class ReadingListDetailPage extends StatefulWidget {
  final ReadingListModel list;

  const ReadingListDetailPage({super.key, required this.list});

  @override
  State<ReadingListDetailPage> createState() => _ReadingListDetailPageState();
}

class _ReadingListDetailPageState extends State<ReadingListDetailPage> {
  List<ReadingListItem> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await DatabaseHelper.getReadingListItems(widget.list.id);
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  Future<void> _batchCache() async {
    if (_items.isEmpty) return;
    await showBatchCacheDialog(
      context,
      listName: widget.list.name,
      items: [for (final it in _items) (link: it.link, title: it.title)],
    );
  }

  Future<void> _exportJson() async {
    final payload = const JsonEncoder.withIndent('  ').convert({
      'name': widget.list.name,
      'description': widget.list.description,
      'colorKey': widget.list.colorKey,
      'items': [
        for (final it in _items) {'link': it.link, 'title': it.title}
      ],
    });
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制书单 JSON 到剪贴板'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }


  Future<void> _enqueueForTts() async {
    await TtsQueueStore.instance.enqueueAll(
      _items
          .map((e) => TtsQueueItem(link: e.link, title: e.title))
          .toList(),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已将 ${_items.length} 篇文档加入听书连播队列')),
      );
    }
  }

  Future<void> _exportEpub() async {
    if (_items.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('正在打包「${widget.list.name}」为 EPUB（共 ${_items.length} 章）…')),
    );
    final chapters = <EpubChapter>[];
    for (final item in _items) {
      try {
        final cached = await DatabaseHelper.getCachedPage(item.link);
        String html = cached?.detail ?? '';
        if (html.isEmpty) {
          final page = await BackendService.instance.getPage(item.link);
          html = page.html;
        }
        chapters.add(EpubChapter(
          title: item.title.isNotEmpty ? item.title : item.link,
          rawHtml: html,
          sourceLink: item.link,
        ));
      } catch (_) {}
    }
    if (chapters.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未能获取到可导出的正文内容')),
        );
      }
      return;
    }
    final saved = await EpubExportService.exportAndSave(
      bookTitle: widget.list.name,
      chapters: chapters,
    );
    if (mounted && saved != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('EPUB 已导出（${chapters.length} 章）')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppGlassAppBar(
        title: Text(widget.list.name),
        actions: [
          if (_items.isNotEmpty)
            IconButton(
              tooltip: '加入听书连播队列',
              icon: const Icon(Icons.queue_music_rounded),
              onPressed: _enqueueForTts,
            ),
          if (_items.isNotEmpty)
            IconButton(
              tooltip: '导出为 EPUB 电子书',
              icon: const Icon(Icons.menu_book_rounded),
              onPressed: _exportEpub,
            ),
          if (_items.isNotEmpty)
            IconButton(
              tooltip: '批量离线缓存',
              icon: const Icon(Icons.cloud_download_outlined),
              onPressed: _batchCache,
            ),
          IconButton(
            tooltip: '导出书单 JSON',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: _exportJson,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? Center(
                  child: Text(
                    '书单还是空的\n在阅读页右上角菜单点击「加入书单」即可收录',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final it = _items[i];
                    return Dismissible(
                      key: ValueKey('${it.listId}_${it.link}'),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        decoration: BoxDecoration(
                          color: cs.errorContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(Icons.delete_outline_rounded,
                            color: cs.onErrorContainer),
                      ),
                      onDismissed: (_) async {
                        await DatabaseHelper.removeItemFromReadingList(
                            widget.list.id, it.link);
                        _load();
                      },
                      child: Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                            color: cs.outlineVariant.withValues(alpha: 0.4),
                          ),
                        ),
                        child: ListTile(
                          title: Text(
                            it.title.isEmpty ? it.link : it.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(it.link,
                              style: TextStyle(
                                  fontSize: 12, color: cs.onSurfaceVariant)),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => DetailPage(
                                  link: it.link,
                                  title: it.title,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
