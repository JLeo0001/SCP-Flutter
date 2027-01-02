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

/// 下载/数据管理页 — 离线内容库与本地数据库管理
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
  DateTime? _offlineBuildTime;
  String _offlineMsg = '';
  double _downloadProgress = 0;
  bool _isDownloading = false;
  bool _resolvingRelease = false;
  bool _cancelDownload = false;
  int _pendingPartBytes = 0;

  // 运行时页面缓存与数据库维护
  int _pageCacheCount = 0;
  int _pageCacheBytes = 0;
  int _dataDbBytes = 0;
  bool _optimizingDb = false;

  // 图片缓存
  bool _imgCacheEnabled = true;
  int _imgCacheMaxMb = 300;
  ImageCacheStats _imgStats = const ImageCacheStats(fileCount: 0, totalBytes: 0);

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
      final cacheStats = await DatabaseHelper.getPageCacheStats();
      if (mounted) {
        setState(() {
          _totalEntries = total;
          _typeCount = types;
          _stats = stats;
          _pageCacheCount = cacheStats.pageCount;
          _pageCacheBytes = cacheStats.cacheBytes;
          _dataDbBytes = cacheStats.dataDbBytes;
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
    final buildTime = OfflineContentDb.buildTime;
    final imgStats = await ImageCacheService.instance.getStats();
    int pendingBytes = 0;
    try {
      final docDir = await getApplicationDocumentsDirectory();
      pendingBytes = await OfflineContentDb.getPendingDownloadBytes(
        '${docDir.path}/offline_content.db',
      );
    } catch (_) {}
    if (mounted) {
      setState(() {
        _offlineLoaded = loaded;
        _offlinePages = pages;
        _offlineSize = size;
        _offlineBuildTime = buildTime;
        _pendingPartBytes = pendingBytes;
        _imgCacheEnabled = PreferenceService.getImageCacheEnabled();
        _imgCacheMaxMb = PreferenceService.getImageCacheMaxMb();
        _imgStats = imgStats;
      });
    }
  }

  Future<void> _syncCatalog() async {
    setState(() {
      _syncing = true;
      _syncResult = '';
    });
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
                subtitle: Text(
                  s.displayUrl,
                  style: const TextStyle(fontSize: 11.5),
                ),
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

  /// 动态解析仓库中最新的离线库 Release 资产，并弹窗确认（支持自定义直链）
  Future<void> _downloadOfflineDb() async {
    final source = UpdateService.instance.selectedSource;
    setState(() {
      _resolvingRelease = true;
      _offlineMsg = '正在检索最新离线数据库版本...';
    });

    late final OfflineReleaseAsset asset;
    try {
      asset = await OfflineContentDb.resolveLatestReleaseAsset(source);
    } finally {
      if (mounted) setState(() => _resolvingRelease = false);
    }
    if (!mounted) return;

    final sizeText = asset.sizeBytes != null && asset.sizeBytes! > 0
        ? _formatSize(asset.sizeBytes!)
        : '未知（连接后获取）';
    final pubText = asset.publishedAt != null
        ? _formatDate(asset.publishedAt!.toLocal())
        : '';

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('下载离线数据库'),
        content: Text(
          '已定位离线库发布版本：\n'
          '• 版本标签: ${asset.tagName}${asset.isFallback ? "（默认通道）" : ""}\n'
          '• 目标文件: ${asset.assetName}\n'
          '• 文件大小: $sizeText\n'
          '${pubText.isNotEmpty ? "• 发布时间: $pubText\n" : ""}'
          '• 下载源: ${source.name} (${source.displayUrl})\n\n'
          '下载过程中流式写入磁盘并校验 SQLite 头部，支持随时取消。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'custom'),
            child: const Text('自定义链接'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'source'),
            child: const Text('切换源'),
          ),
          AppGlassFilledButton(
            label: '开始下载',
            height: 40,
            onPressed: () => Navigator.pop(ctx, 'start'),
          ),
        ],
      ),
    );

    if (!mounted || action == null || action == 'cancel') {
      if (mounted) setState(() => _offlineMsg = '');
      return;
    }
    if (action == 'source') {
      await _pickDownloadSource();
      if (mounted) setState(() => _offlineMsg = '');
      return;
    }

    if (action == 'custom') {
      final custom = await _promptCustomUrl(asset.rawDownloadUrl);
      if (custom == null || custom.isEmpty) {
        if (mounted) setState(() => _offlineMsg = '');
        return;
      }
      await _startDownloadWithFailover(
        rawUrl: custom,
        isCustomUrl: true,
        resumeKey: custom,
      );
      return;
    }

    await _startDownloadWithFailover(
      rawUrl: asset.rawDownloadUrl,
      isCustomUrl: false,
      resumeKey: asset.rawDownloadUrl,
    );
  }

  Future<String?> _promptCustomUrl(String initialUrl) async {
    final ctrl = TextEditingController(text: initialUrl);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('自定义离线库直链'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'https://.../offline_content.db',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          maxLines: 2,
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          AppGlassFilledButton(
            label: '下载',
            height: 40,
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _startDownloadWithFailover({
    required String rawUrl,
    required bool isCustomUrl,
    required String resumeKey,
  }) async {
    _cancelDownload = false;
    final selected = UpdateService.instance.selectedSource;
    final candidates = isCustomUrl
        ? <UpdateDownloadSource>[
            const UpdateDownloadSource(
              id: 'custom',
              name: '自定义直链',
              displayUrl: '',
              proxyPrefix: '',
            ),
          ]
        : <UpdateDownloadSource>[
            selected,
            for (final s in UpdateService.downloadSources)
              if (s.id != selected.id) s,
          ];

    setState(() {
      _isDownloading = true;
      _downloadProgress = 0;
      _offlineMsg = '正在连接 ${candidates.first.name}...';
    });

    final docDir = await getApplicationDocumentsDirectory();
    final destPath = '${docDir.path}/offline_content.db';

    String? lastError;
    String? completedPath;

    try {
      for (int idx = 0; idx < candidates.length; idx++) {
        if (_cancelDownload) break;
        final srcItem = candidates[idx];
        final reqUrl = isCustomUrl ? rawUrl : srcItem.apply(rawUrl);

        if (idx > 0 && mounted) {
          setState(() {
            _offlineMsg = '当前源不可用，正在切换至 ${srcItem.name}...';
          });
        }

        int lastUiMs = 0;
        int lastBytes = 0;
        int maxReceivedThisTry = 0;
        final startMs = DateTime.now().millisecondsSinceEpoch;
        String? attemptErr;

        final path = await OfflineContentDb.download(
          url: reqUrl,
          destPath: destPath,
          resumeKey: resumeKey,
          isCancelled: () => _cancelDownload,
          onError: (err) => attemptErr = err,
          onStatus: (status) {
            if (mounted) {
              setState(() => _offlineMsg = '[${srcItem.name}] $status');
            }
          },
          onProgress: (received, total) {
            if (received > maxReceivedThisTry) maxReceivedThisTry = received;
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastUiMs < 220 && (total <= 0 || received < total)) return;
            final dtMs =
                (now - (lastUiMs == 0 ? startMs : lastUiMs)).clamp(1, 60000);
            final delta = received - lastBytes;
            final speedBps = delta > 0 ? (delta * 1000 / dtMs).round() : 0;
            lastUiMs = now;
            lastBytes = received;
            if (mounted) {
              setState(() {
                _downloadProgress =
                    total > 0 ? (received / total).clamp(0.0, 1.0) : 0;
                final pct = total > 0
                    ? ' (${(_downloadProgress * 100).toStringAsFixed(1)}%)'
                    : '';
                final spd = speedBps > 0 ? ' · ${_formatSize(speedBps)}/s' : '';
                _offlineMsg = total > 0
                    ? '[${srcItem.name}] ${_formatSize(received)} / ${_formatSize(total)}$pct$spd'
                    : '[${srcItem.name}] 已下载 ${_formatSize(received)}$spd';
              });
            }
          },
        );

        if (path != null) {
          completedPath = path;
          // 若自动切换到了可用的备用源，同步记住该源
          if (!isCustomUrl && srcItem.id != selected.id) {
            UpdateService.instance.selectSource(srcItem.id);
          }
          break;
        }

        lastError = attemptErr;
        // 如果已取消，或已经下了一部分数据且重试耗尽，保留进度停止轮询
        if (_cancelDownload || maxReceivedThisTry > 0) {
          break;
        }
      }

      final pendingBytes =
          await OfflineContentDb.getPendingDownloadBytes(destPath);

      if (completedPath != null && mounted) {
        await _backend.loadOfflineDb(destPath);
        final size = await OfflineContentDb.dbFileSize;
        if (mounted) {
          setState(() {
            _isDownloading = false;
            _pendingPartBytes = 0;
            _offlineMsg = '✅ 下载并加载成功！';
            _offlineLoaded = true;
            _offlinePages = OfflineContentDb.totalPages;
            _offlineSize = size;
            _offlineBuildTime = OfflineContentDb.buildTime;
          });
        }
      } else if (mounted) {
        setState(() {
          _isDownloading = false;
          _pendingPartBytes = pendingBytes;
          _offlineMsg = _cancelDownload
              ? (pendingBytes > 0
                  ? '已暂停下载（已保留 ${_formatSize(pendingBytes)}，下次点击可断点续传）'
                  : '已取消下载')
              : '❌ ${lastError ?? "所有下载源均暂不可用，请检查网络或手动填写直链"}';
        });
      }
    } catch (e) {
      final pendingBytes =
          await OfflineContentDb.getPendingDownloadBytes(destPath);
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _pendingPartBytes = pendingBytes;
          _offlineMsg = '❌ ${OfflineContentDb.formatDownloadError(e)}';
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

      await OfflineContentDb.close();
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
            _offlineBuildTime = OfflineContentDb.buildTime;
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

  Future<void> _clearPageCache() async {
    setState(() => _optimizingDb = true);
    try {
      await DatabaseHelper.clearPageCache();
      await _loadStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已清理运行时页面缓存并压缩数据库')),
        );
      }
    } finally {
      if (mounted) setState(() => _optimizingDb = false);
    }
  }

  Future<void> _optimizeDatabases() async {
    setState(() => _optimizingDb = true);
    try {
      await DatabaseHelper.optimizeDatabases();
      await _loadStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已完成数据库索引优化与碎片整理')),
        );
      }
    } finally {
      if (mounted) setState(() => _optimizingDb = false);
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  String _formatDate(DateTime dt) {
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${pad(dt.month)}-${pad(dt.day)} ${pad(dt.hour)}:${pad(dt.minute)}';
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
            color: _offlineLoaded
                ? cs.primaryContainer.withValues(alpha: 0.3)
                : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _offlineLoaded ? Icons.cloud_done : Icons.cloud_download,
                        size: 20,
                        color: _offlineLoaded ? Colors.green : cs.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '离线文档数据库',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: _offlineLoaded ? Colors.green.shade700 : null,
                        ),
                      ),
                      if (_offlineLoaded)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.green.shade100,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '已加载',
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.green.shade800,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '离线数据库包含所有SCP条目、故事的完整HTML内容，\n'
                    'gzip压缩存储，支持 FTS5 全文搜索。\n'
                    '自动匹配仓库最新离线库 Release 资产，不再受 APK 版本覆盖影响。',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  if (_offlineLoaded) ...[
                    const SizedBox(height: 12),
                    Text('页面总数: $_offlinePages 页', style: const TextStyle(fontSize: 12)),
                    if (_offlineSize != null)
                      Text(
                        '文件大小: ${_formatSize(_offlineSize!)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    if (_offlineBuildTime != null)
                      Text(
                        '构建时间: ${_formatDate(_offlineBuildTime!.toLocal())}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    if (OfflineContentDb.typeCounts != null)
                      ...OfflineContentDb.typeCounts!.entries.map(
                        (e) => Text(
                          '  ${typeNames[e.key] ?? "类型${e.key}"}: ${e.value} 页',
                          style: TextStyle(
                            fontSize: 11,
                            color: cs.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: 16),
                  // ═══ 优先离线开关 ═══
                  AppGlassSwitchTile(
                    dense: true,
                    title: const Text('联网时优先使用离线数据', style: TextStyle(fontSize: 14)),
                    subtitle: Text(
                      '开启后阅读文档优先加载离线内容，省流量加速',
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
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
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      UpdateService.instance.selectedSource.displayUrl,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: cs.onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                    trailing: TextButton(
                      onPressed:
                          (_isDownloading || _resolvingRelease) ? null : _pickDownloadSource,
                      child: const Text('切换'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_isDownloading)
                    Column(
                      children: [
                        AppGlassLinearProgressIndicator(
                          value: _downloadProgress > 0 ? _downloadProgress : null,
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _offlineMsg,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => _cancelDownload = true),
                              child: const Text('取消'),
                            ),
                          ],
                        ),
                      ],
                    )
                  else ...[
                    Row(
                      children: [
                        Expanded(
                          child: AppGlassFilledButton(
                            label: _resolvingRelease
                                ? '解析版本中...'
                                : (_pendingPartBytes > 0
                                    ? '继续下载'
                                    : (_offlineLoaded ? '更新离线库' : '下载离线库')),
                            icon: Icons.download,
                            onPressed:
                                _resolvingRelease ? null : _downloadOfflineDb,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: AppGlassOutlinedButton(
                            label: '选择文件',
                            icon: Icons.folder_open,
                            onPressed:
                                _resolvingRelease ? null : _importOfflineDb,
                          ),
                        ),
                      ],
                    ),
                    if (_pendingPartBytes > 0) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '检测到未完成进度：${_formatSize(_pendingPartBytes)}（支持断点续传）',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: cs.primary,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              final docDir =
                                  await getApplicationDocumentsDirectory();
                              await OfflineContentDb.clearPendingDownload(
                                '${docDir.path}/offline_content.db',
                              );
                              if (mounted) {
                                setState(() {
                                  _pendingPartBytes = 0;
                                  _offlineMsg = '';
                                });
                              }
                            },
                            child: const Text('清除进度', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ],
                    if (_offlineMsg.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        _offlineMsg,
                        style: TextStyle(
                          fontSize: 12,
                          color: _offlineMsg.startsWith('✅')
                              ? Colors.green
                              : _offlineMsg.startsWith('❌')
                                  ? Colors.red
                                  : cs.onSurface,
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ═══ 运行时页面缓存与数据库维护 ═══
          GlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.tune_rounded, size: 20, color: cs.primary),
                      const SizedBox(width: 8),
                      const Text(
                        '运行时缓存与数据库维护',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '已缓存页面：$_pageCacheCount 篇（${_formatSize(_pageCacheBytes)}，自动 gzip 压缩 + 80MB LRU 上限）\n'
                    '用户数据库体积：${_formatSize(_dataDbBytes)}（收藏/历史/待读/批注/书单/草稿）',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: cs.onSurface.withValues(alpha: 0.72),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: AppGlassOutlinedButton(
                          label: _optimizingDb ? '处理中...' : '清理缓存',
                          icon: Icons.cleaning_services_outlined,
                          onPressed:
                              (_optimizingDb || _pageCacheCount == 0)
                                  ? null
                                  : _clearPageCache,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AppGlassFilledButton(
                          label: _optimizingDb ? '优化中...' : '优化压缩',
                          icon: Icons.compress_rounded,
                          onPressed: _optimizingDb ? null : _optimizeDatabases,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ═══ 目录更新 ═══
          GlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.storage, size: 20, color: cs.primary),
                      const SizedBox(width: 8),
                      const Text(
                        'SCP目录数据库',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '从 Wikidot 官网同步最新 SCP 目录（已启用复合索引加速）。',
                    style: TextStyle(fontSize: 13, color: Colors.grey, height: 1.4),
                  ),
                  const SizedBox(height: 6),
                  if (_loadingStats)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: AppGlassCircularProgressIndicator(strokeWidth: 1.5),
                    )
                  else ...[
                    Text(
                      '当前: $_totalEntries 条目 / $_typeCount 分类',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade500),
                    ),
                    const SizedBox(height: 4),
                    ..._stats.map(
                      (s) => Text(
                        '  ${typeNames[s["scp_type"] as int] ?? "类型${s["scp_type"]}"}: ${s["count"]}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade400,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  AppGlassFilledButton(
                    onPressed: _syncing ? null : _syncCatalog,
                    iconWidget: _syncing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: AppGlassCircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          )
                        : const Icon(Icons.sync, size: 18),
                    label: _syncing ? '同步中...' : '手动更新目录',
                  ),
                  if (_syncResult.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      _syncResult,
                      style: TextStyle(
                        fontSize: 13,
                        color: _syncResult.startsWith('✅')
                            ? Colors.green
                            : Colors.red,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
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
                Icon(
                  Icons.photo_library_outlined,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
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
                  label: Text(
                    mb >= 1024 ? '1 GB' : '$mb MB',
                    style: const TextStyle(fontSize: 12),
                  ),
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
