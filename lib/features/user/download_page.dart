import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/backend/backend_service.dart';
import '../../core/services/database_helper.dart';
import '../../core/services/offline_content_db.dart';
import '../../core/services/image_cache_service.dart';
import '../../core/services/preference_service.dart';
import '../../core/services/update_service.dart';
import '../../core/services/category_map.dart' show typeNames;
import '../../core/theme/liquid_glass.dart';

/// 下载/数据管理页 — 离线内容库管理
class DownloadPage extends StatefulWidget {
  const DownloadPage({super.key});

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  final _backend = BackendService.instance;
  bool _syncing = false;
  String _syncResult = '';
  int _totalEntries = 0;
  int _typeCount = 0;
  List<Map<String, dynamic>> _stats = [];
  bool _loadingStats = true;

  bool _offlineLoaded = false;
  int? _offlinePages;
  int? _offlineSize;
  String _offlineMsg = '';
  double _downloadProgress = 0;
  bool _isDownloading = false;
  bool _cancelDownload = false;
  bool _imgCacheEnabled = true;
  int _imgCacheMaxMb = 300;
  ImageCacheStats _imgStats = const ImageCacheStats(fileCount: 0, totalBytes: 0);

  String get _releaseUrl =>
      'https://github.com/JLeo0001/SCP-Flutter/releases/latest/download/offline_content.db';

  @override
  void initState() {
    super.initState();
    _loadStats();
    _checkOffline();
  }

  Future<void> _loadStats() async {
    try {
      final total = await DatabaseHelper.getTotalEntryCount();
      final types = await DatabaseHelper.getDistinctTypeCount();
      final stats = await DatabaseHelper.getCatalogStats();
      if (mounted) {
        setState(() {
          _totalEntries = total;
          _typeCount = types;
          _stats = stats;
          _loadingStats = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingStats = false);
    }
  }

  Future<void> _checkOffline() async {
    final loaded = OfflineContentDb.isLoaded;
    final pages = OfflineContentDb.totalPages;
    final size = await OfflineContentDb.dbFileSize;
    final imgStats = await ImageCacheService.instance.getStats();
    if (mounted) {
      setState(() {
        _offlineLoaded = loaded;
        _offlinePages = pages;
        _offlineSize = size;
        _imgCacheEnabled = PreferenceService.getImageCacheEnabled();
        _imgCacheMaxMb = PreferenceService.getImageCacheMaxMb();
        _imgStats = imgStats;
      });
    }
  }

  Future<void> _syncCatalog() async {
    setState(() { _syncing = true; _syncResult = ''; });
    try {
      final added = await _backend.syncFullCatalog();
      if (mounted) {
        setState(() {
          _syncing = false;
          _syncResult = added > 0
              ? '✅ 同步完成，新增 $added 条'
              : '✅ 已是最新，无需更新';
        });
        _loadStats();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _syncing = false;
          _syncResult = '❌ 同步失败: $e';
        });
      }
    }
  }

  Future<void> _pickDownloadSource() async {
    final current = UpdateService.instance.selectedSource;
    final picked = await showDialog<UpdateDownloadSource>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('选择下载源'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: UpdateService.downloadSources.map((s) {
              final selected = s.id == current.id;
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 20,
                  color: selected ? Theme.of(ctx).colorScheme.primary : null,
                ),
                title: Text(s.name, style: const TextStyle(fontSize: 14)),
                subtitle: Text(s.displayUrl, style: const TextStyle(fontSize: 11.5)),
                onTap: () => Navigator.pop(ctx, s),
              );
            }).toList(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (picked != null && mounted) {
      UpdateService.instance.selectSource(picked.id);
      setState(() {});
    }
  }

  Future<void> _downloadOfflineDb() async {
    final source = UpdateService.instance.selectedSource;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('下载离线数据库'),
        content: Text(
          '将使用当前已选下载源「${source.name}」下载预构建的离线文档数据库。\n\n'
          '下载源: ${source.displayUrl}\n'
          '文件大小: ~1GB（含所有SCP条目、故事的完整内容）\n'
          '下载过程中流式写入磁盘，支持随时取消。\n\n'
          '继续下载？',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx, false);
              await _pickDownloadSource();
            },
            child: const Text('切换源'),
          ),
          AppGlassFilledButton(label: '开始下载', height: 40, onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    _cancelDownload = false;
    setState(() {
      _isDownloading = true;
      _downloadProgress = 0;
      _offlineMsg = '正在连接 ${source.name}...';
    });

    String? downloadError;
    int lastUiMs = 0;
    try {
      final docDir = await getApplicationDocumentsDirectory();
      final destPath = '${docDir.path}/offline_content.db';
      final url = source.apply(_releaseUrl);

      final path = await OfflineContentDb.download(
        url: url,
        destPath: destPath,
        isCancelled: () => _cancelDownload,
        onError: (err) => downloadError = err,
        onProgress: (received, total) {
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - lastUiMs < 180 && (total <= 0 || received < total)) return;
          lastUiMs = now;
          if (mounted) {
            setState(() {
              _downloadProgress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0;
              final pct = total > 0 ? ' (${(_downloadProgress * 100).toStringAsFixed(1)}%)' : '';
              _offlineMsg = total > 0
                  ? '下载中 ${_formatSize(received)} / ${_formatSize(total)}$pct'
                  : '下载中 ${_formatSize(received)}...';
            });
          }
        },
      );

      if (path != null && mounted) {
        await _backend.loadOfflineDb(destPath);
        final size = await OfflineContentDb.dbFileSize;
        if (mounted) {
          setState(() {
            _isDownloading = false;
            _offlineMsg = '✅ 下载并加载成功！';
            _offlineLoaded = true;
            _offlinePages = OfflineContentDb.totalPages;
            _offlineSize = size;
          });
        }
      } else if (mounted) {
        setState(() {
          _isDownloading = false;
          _offlineMsg = _cancelDownload
              ? '已取消下载'
              : '❌ ${downloadError ?? "下载失败，请尝试切换其他下载源"}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _offlineMsg = '❌ 下载失败: $e';
        });
      }
    }
  }

  Future<void> _importOfflineDb() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        dialogTitle: '选择 offline_content.db 离线数据库',
      );

      if (result == null || result.files.isEmpty) return;
      final filePath = result.files.single.path;
      if (filePath == null || !await File(filePath).exists()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('无法读取所选文件')),
          );
        }
        return;
      }

      setState(() => _offlineMsg = '正在导入...');

      final docDir = await getApplicationDocumentsDirectory();
      final destPath = '${docDir.path}/offline_content.db';

      final destFile = File(destPath);
      if (await destFile.exists()) {
        await destFile.delete();
      }
      await File(filePath).copy(destPath);

      final loaded = await _backend.loadOfflineDb(destPath);
      if (loaded && mounted) {
        final size = await OfflineContentDb.dbFileSize;
        if (mounted) {
          setState(() {
            _offlineLoaded = true;
            _offlinePages = OfflineContentDb.totalPages;
            _offlineSize = size;
            _offlineMsg = '✅ 已加载: $filePath';
          });
        }
      } else if (mounted) {
        setState(() => _offlineMsg = '❌ 文件格式不正确');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _offlineMsg = '❌ 导入失败: $e');
      }
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppGlassAppBar(title: const Text('文档缓存/离线数据库')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ═══ 离线内容库 ═══
          GlassCard(
            color: _offlineLoaded ? cs.primaryContainer.withValues(alpha: 0.3) : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(_offlineLoaded ? Icons.cloud_done : Icons.cloud_download,
                        size: 20, color: _offlineLoaded ? Colors.green : cs.primary),
                    const SizedBox(width: 8),
                    Text('离线文档数据库',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold,
                            color: _offlineLoaded ? Colors.green.shade700 : null)),
                    if (_offlineLoaded)
                      Container(margin: const EdgeInsets.only(left: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: Colors.green.shade100, borderRadius: BorderRadius.circular(4)),
                        child: Text('已加载', style: TextStyle(fontSize: 10, color: Colors.green.shade800))),
                  ]),
                  const SizedBox(height: 8),
                  const Text(
                    '离线数据库包含所有SCP条目、故事的完整HTML内容，\n'
                    'gzip压缩存储，支持 FTS5 全文搜索。\n'
                    '加载后阅读和搜索完全无需网络。',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  if (_offlineLoaded) ...[
                    const SizedBox(height: 12),
                    Text('页面总数: $_offlinePages 页', style: const TextStyle(fontSize: 12)),
                    if (_offlineSize != null)
                      Text('文件大小: ${_formatSize(_offlineSize!)}', style: const TextStyle(fontSize: 12)),
                    if (OfflineContentDb.typeCounts != null)
                      ...OfflineContentDb.typeCounts!.entries.map((e) =>
                        Text('  ${typeNames[e.key] ?? "类型${e.key}"}: ${e.value} 页',
                            style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.5)))),
                  ],
                  const SizedBox(height: 16),
                  // ═══ 优先离线开关 ═══
                  AppGlassSwitchTile(
                    dense: true,
                    title: const Text('联网时优先使用离线数据', style: TextStyle(fontSize: 14)),
                    subtitle: Text('开启后阅读文档优先加载离线内容，省流量加速',
                        style: TextStyle(fontSize: 11,
                            color: cs.onSurface.withValues(alpha: 0.5))),
                    value: PreferenceService.getPreferOffline(),
                    onChanged: (v) {
                      PreferenceService.setPreferOffline(v);
                      setState(() {});
                    },
                  ),
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.dns_outlined, size: 18, color: cs.primary),
                    title: Text(
                      '当前下载源：${UpdateService.instance.selectedSource.name}',
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                    ),
                    subtitle: Text(
                      UpdateService.instance.selectedSource.displayUrl,
                      style: TextStyle(fontSize: 11.5, color: cs.onSurface.withValues(alpha: 0.55)),
                    ),
                    trailing: TextButton(
                      onPressed: _isDownloading ? null : _pickDownloadSource,
                      child: const Text('切换'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_isDownloading)
                    Column(children: [
                      AppGlassLinearProgressIndicator(
                        value: _downloadProgress > 0 ? _downloadProgress : null,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(_offlineMsg, style: const TextStyle(fontSize: 13)),
                          ),
                          TextButton(
                            onPressed: () => setState(() => _cancelDownload = true),
                            child: const Text('取消'),
                          ),
                        ],
                      ),
                    ])
                  else ...[
                    Row(children: [
                      Expanded(child: AppGlassFilledButton(
                        label: _offlineLoaded ? '更新离线库' : '下载离线库',
                        icon: Icons.download,
                        onPressed: _downloadOfflineDb,
                      )),
                      const SizedBox(width: 12),
                      Expanded(child: AppGlassOutlinedButton(
                        label: '选择文件',
                        icon: Icons.folder_open,
                        onPressed: _importOfflineDb,
                      )),
                    ]),
                    if (_offlineMsg.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(_offlineMsg, style: TextStyle(fontSize: 12,
                          color: _offlineMsg.startsWith('✅') ? Colors.green
                              : _offlineMsg.startsWith('❌') ? Colors.red : cs.onSurface)),
                    ],
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ═══ 目录更新 ═══
          GlassCard(child: Padding(padding: const EdgeInsets.all(16), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.storage, size: 20, color: cs.primary),
                const SizedBox(width: 8),
                const Text('SCP目录数据库', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 8),
              const Text('从 Wikidot 官网同步最新 SCP 目录。',
                  style: TextStyle(fontSize: 13, color: Colors.grey, height: 1.4)),
              const SizedBox(height: 6),
              if (_loadingStats)
                const SizedBox(width: 14, height: 14, child: AppGlassCircularProgressIndicator(strokeWidth: 1.5))
              else ...[
                Text('当前: $_totalEntries 条目 / $_typeCount 分类',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
                const SizedBox(height: 4),
                ..._stats.map((s) => Text('  ${typeNames[s["scp_type"] as int] ?? "类型${s["scp_type"]}"}: ${s["count"]}',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade400, height: 1.4))),
              ],
              const SizedBox(height: 12),
              AppGlassFilledButton(
                onPressed: _syncing ? null : _syncCatalog,
                iconWidget: _syncing
                    ? const SizedBox(width: 18, height: 18, child: AppGlassCircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.sync, size: 18),
                label: _syncing ? '同步中...' : '手动更新目录',
              ),
              if (_syncResult.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(_syncResult, style: TextStyle(fontSize: 13,
                    color: _syncResult.startsWith('✅') ? Colors.green : Colors.red)),
              ],
            ],
          ))),
          const SizedBox(height: 16),
          _buildImageCacheCard(Theme.of(context)),
        ],
      ),
    );
  }

  Widget _buildImageCacheCard(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.photo_library_outlined,
                    size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '离线正文图片缓存',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                Switch.adaptive(
                  value: _imgCacheEnabled,
                  onChanged: (v) {
                    PreferenceService.setImageCacheEnabled(v);
                    setState(() => _imgCacheEnabled = v);
                  },
                ),
              ],
            ),
            Text(
              '开启后阅读或批量离线时自动缓存正文图片到本地，断网也能流畅看图。',
              style: TextStyle(
                fontSize: 12,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '已缓存 ${_imgStats.fileCount} 张 · ${_imgStats.formattedSize}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _imgStats.fileCount == 0
                      ? null
                      : () async {
                          await ImageCacheService.instance.clearCache();
                          final st = await ImageCacheService.instance.getStats();
                          if (mounted) {
                            setState(() => _imgStats = st);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已清理离线图片缓存')),
                            );
                          }
                        },
                  icon: const Icon(Icons.delete_outline_rounded, size: 16),
                  label: const Text('清理缓存'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [100, 300, 500, 1024].map((mb) {
                final sel = _imgCacheMaxMb == mb;
                return ChoiceChip(
                  label: Text(mb >= 1024 ? '1 GB' : '$mb MB',
                      style: const TextStyle(fontSize: 12)),
                  selected: sel,
                  onSelected: (_) {
                    PreferenceService.setImageCacheMaxMb(mb);
                    setState(() => _imgCacheMaxMb = mb);
                  },
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}
