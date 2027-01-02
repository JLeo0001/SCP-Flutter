import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/tts_lexicon_entry.dart';
import '../../core/services/tts_lexicon_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';

/// 离线朗读（绿豆 TTS）自定义语音词库管理页
class TtsLexiconPage extends StatefulWidget {
  const TtsLexiconPage({super.key});

  @override
  State<TtsLexiconPage> createState() => _TtsLexiconPageState();
}

class _TtsLexiconPageState extends State<TtsLexiconPage> {
  final TextEditingController _search = TextEditingController();
  List<TtsLexiconEntry> _entries = [];
  bool _globalEnabled = true;
  bool _loading = true;
  String _query = '';
  int _filter = 0; // 0=全部, 1=自定义, 2=内置 SCP

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final enabled = await TtsLexiconStore.isGlobalEnabled();
    final all = await TtsLexiconStore.loadAll();
    if (!mounted) return;
    setState(() {
      _globalEnabled = enabled;
      _entries = all;
      _loading = false;
    });
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _openEditor({TtsLexiconEntry? existing}) async {
    final isOverride = existing?.isBuiltin == true;
    final sourceCtrl = TextEditingController(text: existing?.source ?? '');
    final targetCtrl = TextEditingController(text: existing?.target ?? '');
    var mode = existing?.mode ?? TtsLexiconMode.replace;
    String? errMsg;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(existing == null
              ? '新增词条'
              : (isOverride ? '覆盖内置词条' : '编辑词条')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: sourceCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: '原文',
                    hintText: '例如：Keter、重收容',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<TtsLexiconMode>(
                  segments: const [
                    ButtonSegment(
                      value: TtsLexiconMode.replace,
                      label: Text('文本替换'),
                      icon: Icon(Icons.swap_horiz_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: TtsLexiconMode.pinyin,
                      label: Text('指定拼音'),
                      icon: Icon(Icons.record_voice_over_rounded, size: 16),
                    ),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => setLocal(() => mode = s.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: targetCtrl,
                  decoration: InputDecoration(
                    labelText: mode == TtsLexiconMode.pinyin ? '带声调拼音' : '替换读法',
                    hintText: mode == TtsLexiconMode.pinyin
                        ? '例如：chong2 shou1 rong2'
                        : '例如：克特尔',
                    helperText: mode == TtsLexiconMode.pinyin
                        ? '1–4 表示四声，5 表示轻声，音节间用空格分隔'
                        : '送入拼音模型前自动替换为该文本',
                    border: const OutlineInputBorder(),
                    errorText: errMsg,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final src = sourceCtrl.text.trim();
                final tgt = targetCtrl.text.trim();
                if (src.isEmpty || tgt.isEmpty) {
                  setLocal(() => errMsg = '请填写原文和目标读法');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      final entry = TtsLexiconEntry(
        id: (existing == null || isOverride) ? 'c_${DateTime.now().microsecondsSinceEpoch}' : existing.id,
        source: sourceCtrl.text.trim(),
        target: targetCtrl.text.trim(),
        mode: mode,
        enabled: existing?.enabled ?? true,
        isBuiltin: false,
      );
      await TtsLexiconStore.upsertCustom(entry);
      await _reload();
      _snack(existing == null ? '已添加词条「${entry.source}」' : '已更新词条');
    }
    sourceCtrl.dispose();
    targetCtrl.dispose();
  }

  Future<void> _exportJson() async {
    final json = await TtsLexiconStore.exportCustomJson();
    await Clipboard.setData(ClipboardData(text: json));
    _snack('已复制自定义词库 JSON 到剪贴板');
  }

  Future<void> _importJson() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isEmpty) {
      _snack('剪贴板为空，请先复制词库 JSON');
      return;
    }
    try {
      final count = await TtsLexiconStore.importCustomJson(raw);
      await _reload();
      _snack('成功导入 $count 条自定义词条');
    } catch (e) {
      _snack('导入失败：$e');
    }
  }


  Future<void> _exportJsonFile() async {
    try {
      final raw = await TtsLexiconStore.exportCustomJson();
      final bytes = utf8.encode(raw);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '导出自定义语音词库',
        fileName: 'scp_tts_lexicon.json',
        bytes: Uint8List.fromList(bytes),
      );
      if (path != null && path.isNotEmpty) {
        final f = File(path);
        if (!f.existsSync() || f.lengthSync() == 0) {
          await f.writeAsBytes(bytes, flush: true);
        }
        _snack('词库已导出到文件');
      }
    } catch (e) {
      _snack('导出失败：$e');
    }
  }

  Future<void> _importJsonFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json', 'txt'],
        dialogTitle: '选择语音词库 JSON 文件',
      );
      if (res == null || res.files.isEmpty) return;
      final path = res.files.single.path;
      if (path == null) return;
      final raw = await File(path).readAsString();
      final count = await TtsLexiconStore.importCustomJson(raw);
      await _reload();
      _snack('已导入 $count 条自定义词条');
    } catch (e) {
      _snack('导入失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered = _entries.where((e) {
      if (_filter == 1 && e.isBuiltin) return false;
      if (_filter == 2 && !e.isBuiltin) return false;
      if (q.isEmpty) return true;
      return e.source.toLowerCase().contains(q) ||
          e.target.toLowerCase().contains(q);
    }).toList();

    final customCount = _entries.where((e) => !e.isBuiltin).length;
    final builtinCount = _entries.where((e) => e.isBuiltin).length;

    return Scaffold(
      appBar: AppGlassAppBar(
        title: const Text('语音词库'),
        actions: [
          AppGlassMenuButton(
            icon: Icons.more_vert,
            tooltip: '更多操作',
            onSelected: (v) async {
              switch (v) {
                case 'import':
                  await _importJson();
                  break;
                case 'export':
                  await _exportJson();
                  break;
                case 'import_file':
                  await _importJsonFile();
                  break;
                case 'export_file':
                  await _exportJsonFile();
                  break;
                case 'reset':
                  await TtsLexiconStore.resetBuiltinSwitches();
                  await _reload();
                  _snack('已恢复内置默认词库开关');
                  break;
              }
            },
            entries: const [
              AppGlassMenuEntry('import', '从剪贴板导入 JSON', icon: Icons.file_download_outlined),
              AppGlassMenuEntry('export', '复制词库 JSON 到剪贴板', icon: Icons.copy_rounded),
              AppGlassMenuEntry('import_file', '从 JSON 文件导入词库', icon: Icons.folder_open_rounded),
              AppGlassMenuEntry('export_file', '导出词库为 JSON 文件', icon: Icons.save_alt_rounded),
              AppGlassMenuEntry.divider(),
              AppGlassMenuEntry('reset', '恢复内置词库默认状态', icon: Icons.restore_rounded),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('新增词条'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                // 全局开关卡片
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: GlassCard(
                    child: SwitchListTile(
                      title: const Text('启用自定义语音词库'),
                      subtitle: Text(
                        '内置 SCP 词条 $builtinCount 条 · 自定义 $customCount 条',
                        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                      ),
                      value: _globalEnabled,
                      onChanged: (v) async {
                        await TtsLexiconStore.setGlobalEnabled(v);
                        setState(() => _globalEnabled = v);
                      },
                    ),
                  ),
                ),
                // 搜索与筛选
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _search,
                          onChanged: (v) => setState(() => _query = v),
                          decoration: InputDecoration(
                            isDense: true,
                            prefixIcon: const Icon(Icons.search_rounded, size: 18),
                            hintText: '搜索原文或读法…',
                            filled: true,
                            fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final (idx, label) in [
                          (0, '全部 (${_entries.length})'),
                          (1, '自定义 ($customCount)'),
                          (2, '内置 SCP ($builtinCount)'),
                        ]) ...[
                          ChoiceChip(
                            label: Text(label),
                            selected: _filter == idx,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => setState(() => _filter = idx),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                ),
                // 词条列表
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Text(
                            _filter == 1 && _query.isEmpty
                                ? '还没有自定义词条，点击右下角添加'
                                : '没有匹配的词条',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 6),
                          itemBuilder: (_, idx) {
                            final e = filtered[idx];
                            final isPinyin = e.mode == TtsLexiconMode.pinyin;
                            return GlassCard(
                              child: ListTile(
                                contentPadding: const EdgeInsets.fromLTRB(14, 2, 8, 2),
                                onTap: () => _openEditor(existing: e),
                                title: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        e.source,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: HIG.subhead,
                                          color: e.enabled
                                              ? cs.onSurface
                                              : cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    _badge(
                                      context,
                                      isPinyin ? '拼音' : '替换',
                                      isPinyin ? cs.tertiary : cs.primary,
                                    ),
                                    if (e.isBuiltin) ...[
                                      const SizedBox(width: 4),
                                      _badge(context, '内置', cs.onSurfaceVariant),
                                    ],
                                  ],
                                ),
                                subtitle: Text(
                                  '→ ${e.target}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!e.isBuiltin)
                                      IconButton(
                                        tooltip: '删除',
                                        icon: const Icon(Icons.delete_outline_rounded, size: 19),
                                        onPressed: () async {
                                          await TtsLexiconStore.deleteCustom(e.id);
                                          await _reload();
                                          _snack('已删除词条「${e.source}」');
                                        },
                                      ),
                                    Switch(
                                      value: e.enabled,
                                      onChanged: _globalEnabled
                                          ? (v) async {
                                              await TtsLexiconStore.toggleEntry(e, v);
                                              await _reload();
                                            }
                                          : null,
                                    ),
                                  ],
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

  Widget _badge(BuildContext context, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}
