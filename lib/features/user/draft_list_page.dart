import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/services/database_helper.dart';
import '../../core/models/draft_model.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';
import 'draft_edit_page.dart';

enum _DraftSort { recent, title, length }

/// 草稿箱列表页：支持搜索、排序、模板新建、复制全文、创建副本与宽屏自适应网格
class DraftListPage extends StatefulWidget {
  const DraftListPage({super.key});

  @override
  State<DraftListPage> createState() => _DraftListPageState();
}

class _DraftListPageState extends State<DraftListPage> {
  final TextEditingController _searchController = TextEditingController();
  List<DraftModel> _drafts = [];
  bool _loading = true;
  String _query = '';
  _DraftSort _sort = _DraftSort.recent;

  @override
  void initState() {
    super.initState();
    _loadDrafts();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadDrafts() async {
    final list = await DatabaseHelper.getAllDrafts();
    if (!mounted) return;
    setState(() {
      _drafts = list;
      _loading = false;
    });
  }

  List<DraftModel> get _filteredDrafts {
    final q = _query.trim().toLowerCase();
    final list = q.isEmpty
        ? List<DraftModel>.from(_drafts)
        : _drafts.where((d) {
            return d.title.toLowerCase().contains(q) ||
                d.content.toLowerCase().contains(q);
          }).toList();

    switch (_sort) {
      case _DraftSort.recent:
        list.sort((a, b) => b.lastModifyTime.compareTo(a.lastModifyTime));
        break;
      case _DraftSort.title:
        list.sort((a, b) => a.title.compareTo(b.title));
        break;
      case _DraftSort.length:
        list.sort((a, b) => _wordCount(b.content).compareTo(_wordCount(a.content)));
        break;
    }
    return list;
  }

  int _wordCount(String s) => s.replaceAll(RegExp(r'\s+'), '').length;

  int get _totalWords =>
      _drafts.fold<int>(0, (sum, d) => sum + _wordCount(d.content));

  String _formatRelativeTime(int millis) {
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays < 7) return '${diff.inDays} 天前';
    return '${dt.year}/${dt.month.toString().padLeft(2, '0')}/${dt.day.toString().padLeft(2, '0')}';
  }

  void _openEditor({DraftModel? draft, ScpDraftTemplate? template}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DraftEditPage(
          draft: draft,
          initialTemplate: template,
          onSaved: _loadDrafts,
        ),
      ),
    );
  }

  Future<void> _showTemplateCreateSheet() async {
    final picked = await showAppGlassBottomSheet<ScpDraftTemplate>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '从 SCP 模板新建草稿',
                        style: Theme.of(ctx)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    AppGlassIconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                HigGroupedSection(
                  dividerIndent: 52,
                  children: [
                    for (final tpl in ScpDraftTemplate.presets)
                      AppGlassListTile(
                        leading: Icon(tpl.icon, color: cs.primary),
                        title: Text(
                          tpl.name,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        subtitle: Text(
                          tpl.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right, size: 20),
                        onTap: () => Navigator.pop(ctx, tpl),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null && mounted) {
      _openEditor(template: picked);
    }
  }

  Future<void> _duplicateDraft(DraftModel draft) async {
    final copy = DraftModel(
      draftId: DateTime.now().millisecondsSinceEpoch,
      lastModifyTime: DateTime.now().millisecondsSinceEpoch,
      title: '${draft.title.isEmpty ? '无标题草稿' : draft.title}（副本）',
      content: draft.content,
    );
    await DatabaseHelper.saveDraft(copy);
    await _loadDrafts();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已创建草稿副本'),
          duration: Duration(milliseconds: 1400),
        ),
      );
    }
  }

  void _copyDraft(DraftModel draft) {
    final title = draft.title.trim();
    final combined = title.isEmpty ? draft.content : '$title\n\n${draft.content}';
    Clipboard.setData(ClipboardData(text: combined));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制草稿全文'),
        duration: Duration(milliseconds: 1400),
      ),
    );
  }

  Future<bool> _confirmDelete(DraftModel draft) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('删除草稿'),
        content: Text(
          '确定删除「${draft.title.isEmpty ? '无标题草稿' : draft.title}」吗？此操作无法撤销。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          AppGlassFilledButton(
            label: '删除',
            height: 40,
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (ok == true) {
      await DatabaseHelper.deleteDraft(draft.draftId);
      await _loadDrafts();
      return true;
    }
    return false;
  }

  void _onSortSelected(String value) {
    setState(() {
      _sort = switch (value) {
        'title' => _DraftSort.title,
        'length' => _DraftSort.length,
        _ => _DraftSort.recent,
      };
    });
  }

  String get _sortLabel => switch (_sort) {
        _DraftSort.recent => '最近修改',
        _DraftSort.title => '标题排序',
        _DraftSort.length => '字数优先',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final glass = context.liquidGlass.enabled;
    final items = _filteredDrafts;

    return Scaffold(
      backgroundColor:
          glass ? Colors.transparent : HIG.groupedBg(theme.brightness),
      appBar: AppGlassAppBar(
        title: const Text('草稿箱'),
        actions: [
          AppGlassMenuButton(
            icon: Icons.sort_rounded,
            tooltip: '排序方式',
            onSelected: _onSortSelected,
            entries: [
              AppGlassMenuEntry(
                'recent',
                _sort == _DraftSort.recent ? '✓ 按最近修改' : '按最近修改',
                icon: Icons.schedule_rounded,
              ),
              AppGlassMenuEntry(
                'title',
                _sort == _DraftSort.title ? '✓ 按标题排序' : '按标题排序',
                icon: Icons.sort_by_alpha_rounded,
              ),
              AppGlassMenuEntry(
                'length',
                _sort == _DraftSort.length ? '✓ 按字数排序' : '按字数排序',
                icon: Icons.format_list_numbered_rounded,
              ),
            ],
          ),
          AppGlassIconButton(
            icon: const Icon(Icons.auto_awesome_mosaic_outlined, size: 20),
            tooltip: '从模板新建',
            onPressed: _showTemplateCreateSheet,
          ),
          AppGlassIconButton(
            icon: const Icon(Icons.add_rounded, size: 22),
            tooltip: '新建草稿',
            onPressed: () => _openEditor(),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _loading
          ? const Center(child: AppGlassCircularProgressIndicator())
          : _drafts.isEmpty
              ? _buildEmptyState(context, cs)
              : Column(
                  children: [
                    HigContentContainer(
                      maxWidth: context.higWideMaxWidth,
                      padding: EdgeInsets.fromLTRB(
                        context.higHorizontalMargin,
                        10,
                        context.higHorizontalMargin,
                        8,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppGlassTextField(
                            controller: _searchController,
                            decoration: InputDecoration(
                              hintText: '搜索草稿标题或正文…',
                              prefixIcon: const Icon(Icons.search, size: 20),
                              suffixIcon: _query.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _query = '');
                                      },
                                    )
                                  : null,
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                            onChanged: (v) => setState(() => _query = v),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '共 ${_drafts.length} 篇草稿 · 累计 $_totalWords 字 · $_sortLabel',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              AppGlassActionChip(
                                avatar: Icon(
                                  Icons.auto_awesome_mosaic_outlined,
                                  size: 14,
                                  color: cs.primary,
                                ),
                                label: const Text(
                                  '模板新建',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                                onPressed: _showTemplateCreateSheet,
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: items.isEmpty
                          ? Center(
                              child: Text(
                                '没有匹配「$_query」的草稿',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            )
                          : _buildAdaptiveDrafts(context, items),
                    ),
                  ],
                ),
    );
  }

  Widget _buildEmptyState(BuildContext context, ColorScheme cs) {
    return Center(
      child: HigContentContainer(
        maxWidth: 420,
        child: GlassCard(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(
                  Icons.edit_note_rounded,
                  size: 32,
                  color: cs.primary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '暂无草稿',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                '记录灵感、起草 SCP 项目档案或实验记录，支持 Wikidot 语法快捷插入与实时预览。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: cs.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  AppGlassFilledButton(
                    label: '新建空白草稿',
                    icon: Icons.add_rounded,
                    onPressed: () => _openEditor(),
                  ),
                  AppGlassOutlinedButton(
                    label: '从 SCP 模板创建',
                    icon: Icons.auto_awesome_mosaic_outlined,
                    onPressed: _showTemplateCreateSheet,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAdaptiveDrafts(BuildContext context, List<DraftModel> items) {
    final marginH = context.higHorizontalMargin;
    final cols = context.higCardGridColumns;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: context.higWideMaxWidth),
        child: cols <= 1
            ? ListView.separated(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(marginH, 4, marginH, 32),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (ctx, idx) {
                  final d = items[idx];
                  return Dismissible(
                    key: ValueKey('draft_${d.draftId}'),
                    direction: DismissDirection.endToStart,
                    confirmDismiss: (_) => _confirmDelete(d),
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 22),
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).colorScheme.error,
                        borderRadius: BorderRadius.circular(
                          context.liquidGlass.enabled ? 24 : HIG.cardRadius,
                        ),
                      ),
                      child: Icon(
                        Icons.delete_outline,
                        color: Theme.of(ctx).colorScheme.onError,
                      ),
                    ),
                    child: _buildDraftCard(ctx, d, isGrid: false),
                  );
                },
              )
            : GridView.builder(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(marginH, 4, marginH, 32),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 146,
                ),
                itemCount: items.length,
                itemBuilder: (ctx, idx) =>
                    _buildDraftCard(ctx, items[idx], isGrid: true),
              ),
      ),
    );
  }

  Widget _buildDraftCard(
    BuildContext context,
    DraftModel draft, {
    required bool isGrid,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final words = _wordCount(draft.content);
    final title = draft.title.trim().isEmpty ? '无标题草稿' : draft.title.trim();
    final preview = draft.content
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    return GlassCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(
          context.liquidGlass.enabled ? 24 : HIG.cardRadius,
        ),
        onTap: () => _openEditor(draft: draft),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: isGrid ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),
                  AppGlassMenuButton(
                    icon: Icons.more_horiz_rounded,
                    iconSize: 19,
                    tooltip: '草稿操作',
                    onSelected: (v) {
                      switch (v) {
                        case 'edit':
                          _openEditor(draft: draft);
                          break;
                        case 'copy':
                          _copyDraft(draft);
                          break;
                        case 'dup':
                          _duplicateDraft(draft);
                          break;
                        case 'delete':
                          _confirmDelete(draft);
                          break;
                      }
                    },
                    entries: const [
                      AppGlassMenuEntry('edit', '打开编辑', icon: Icons.edit_outlined),
                      AppGlassMenuEntry('copy', '复制全文', icon: Icons.copy_rounded),
                      AppGlassMenuEntry('dup', '创建副本', icon: Icons.file_copy_outlined),
                      AppGlassMenuEntry.divider(),
                      AppGlassMenuEntry(
                        'delete',
                        '删除草稿',
                        icon: Icons.delete_outline,
                        isDestructive: true,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (isGrid)
                Expanded(
                  child: Text(
                    preview.isEmpty ? '（空白内容）' : preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: cs.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    preview.isEmpty ? '（空白内容）' : preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: cs.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 13.5,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _formatRelativeTime(draft.lastModifyTime),
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.85),
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '$words 字',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: cs.primary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
