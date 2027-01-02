import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'update_service.dart';

/// 解析到的最新离线数据库 GitHub Release 资产信息
@immutable
class OfflineReleaseAsset {
  final String tagName;
  final String releaseName;
  final String assetName;
  final String rawDownloadUrl;
  final int? sizeBytes;
  final DateTime? publishedAt;
  final bool isFallback;

  const OfflineReleaseAsset({
    required this.tagName,
    required this.releaseName,
    required this.assetName,
    required this.rawDownloadUrl,
    this.sizeBytes,
    this.publishedAt,
    this.isFallback = false,
  });

  String resolvedUrl(UpdateDownloadSource source) =>
      source.apply(rawDownloadUrl);
}

/// 离线内容数据库 — 单文件 offline_content.db
class OfflineContentDb {
  static Database? _db;
  static String? _dbPath;
  static bool _loaded = false;
  static const _prefsKey = 'offline_db_path';

  static const String _repoOwner = UpdateService.repoOwner;
  static const String _repoName = UpdateService.repoName;
  static const String _releasesApiUrl =
      'https://api.github.com/repos/$_repoOwner/$_repoName/releases?per_page=30';
  static const String _releasesAtomUrl =
      'https://github.com/$_repoOwner/$_repoName/releases.atom';
  static const String _fallbackStableTagUrl =
      'https://github.com/$_repoOwner/$_repoName/releases/download/offline-db-latest/offline_content.db';

  static bool get isLoaded => _loaded && _db != null;
  static String? get dbPath => _dbPath;
  static int? _totalPages;
  static Map<int, int>? _typeCounts;
  static Map<String, String> _buildMeta = {};
  static const int _lruCapacity = 24;
  static final LinkedHashMap<String, Map<String, dynamic>> _pageCache =
      LinkedHashMap<String, Map<String, dynamic>>();

  static Map<String, String> get buildMeta => Map.unmodifiable(_buildMeta);

  static DateTime? get buildTime {
    final raw = _buildMeta['build_time'];
    final sec = int.tryParse(raw ?? '');
    if (sec == null || sec <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(sec * 1000);
  }

  /// 启动时自动恢复上次加载的离线库
  static Future<bool> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPath = prefs.getString(_prefsKey);
      if (savedPath != null && await File(savedPath).exists()) {
        return await loadFromPath(savedPath);
      }
    } catch (_) {}
    return false;
  }

  /// 从指定路径加载离线数据库
  static Future<bool> loadFromPath(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        debugPrint('OfflineContentDb: 文件不存在 $filePath');
        return false;
      }

      // 验证 SQLite 头部
      final raf = await file.open(mode: FileMode.read);
      final header = await raf.read(16);
      await raf.close();
      final sqliteHeader = Uint8List.fromList([
        0x53, 0x51, 0x4C, 0x69, 0x74, 0x65, 0x20, 0x66,
        0x6F, 0x72, 0x6D, 0x61, 0x74, 0x20, 0x33, 0x00,
      ]);
      if (!_listEquals(header, sqliteHeader)) {
        debugPrint('OfflineContentDb: 不是有效的 SQLite 数据库');
        return false;
      }

      await close();

      _db = await openDatabase(
        filePath,
        readOnly: true,
        onConfigure: (db) async {
          try {
            await db.rawQuery('PRAGMA temp_store = MEMORY');
            await db.rawQuery('PRAGMA cache_size = -16000');
            await db.rawQuery('PRAGMA mmap_size = 134217728');
          } catch (_) {}
        },
      );

      final tables = await _db!.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('pages', 'pages_fts')",
      );
      if (tables.length < 2) {
        debugPrint('OfflineContentDb: 缺少必需的表 pages/pages_fts');
        await _db!.close();
        _db = null;
        return false;
      }

      _dbPath = filePath;
      _loaded = true;
      await _loadMeta();

      // 持久化路径，下次启动自动恢复
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, filePath);

      debugPrint('OfflineContentDb: 加载成功 $_dbPath ($_totalPages 页)');
      return true;
    } catch (e) {
      debugPrint('OfflineContentDb: 加载失败: $e');
      _db = null;
      _loaded = false;
      return false;
    }
  }

  /// 关闭数据库，清除持久化路径
  static Future<void> close() async {
    await _db?.close();
    _db = null;
    _loaded = false;
    _totalPages = null;
    _typeCounts = null;
    _buildMeta = {};
    _pageCache.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }

  /// 读取元数据与构建信息
  static Future<void> _loadMeta() async {
    if (_db == null) return;
    try {
      final rows = await _db!.rawQuery('SELECT COUNT(*) as c FROM pages');
      _totalPages = (rows.first['c'] ?? 0) as int;

      final typeRows = await _db!.rawQuery(
        'SELECT scp_type, COUNT(*) as cnt FROM pages WHERE scp_type IS NOT NULL GROUP BY scp_type',
      );
      _typeCounts = {};
      for (final row in typeRows) {
        _typeCounts![row['scp_type'] as int] = row['cnt'] as int;
      }

      final metaMap = <String, String>{};
      try {
        final metaRows = await _db!.rawQuery('SELECT key, value FROM build_meta');
        for (final r in metaRows) {
          final k = r['key']?.toString() ?? '';
          final v = r['value']?.toString() ?? '';
          if (k.isNotEmpty) metaMap[k] = v;
        }
      } catch (_) {}
      _buildMeta = metaMap;
    } catch (_) {}
  }

  // ═══════════════════════════════════════════
  //  页面读取
  // ═══════════════════════════════════════════

  /// 异步解压 gzip：大体积文档（>16KB）移至后台 Isolate 解压，避免主线程掉帧。
  static Future<String> _gzipDecodeAsync(Uint8List blob) async {
    if (blob.length <= 16384) return gzipDecode(blob);
    return Isolate.run(() => utf8.decode(gzip.decode(blob)));
  }

  /// 单次查询同时获取页面 HTML 与元信息，并带内存 LRU 缓存。
  static Future<Map<String, dynamic>?> getPageWithInfo(String link) async {
    if (_db == null) return null;
    final cleanLink = link.startsWith('/') ? link.substring(1) : link;

    final cached = _pageCache.remove(cleanLink);
    if (cached != null) {
      _pageCache[cleanLink] = cached;
      return cached;
    }

    try {
      final rows = await _db!.rawQuery(
        'SELECT html, title, tags FROM pages WHERE link = ? LIMIT 1',
        [cleanLink],
      );
      if (rows.isEmpty) return null;

      final blob = rows.first['html'] as Uint8List?;
      if (blob == null || blob.isEmpty) return null;

      final html = await _gzipDecodeAsync(blob);
      final result = <String, dynamic>{
        'html': html,
        'title': rows.first['title'] as String? ?? '',
        'tags': rows.first['tags'] as String? ?? '',
      };
      _pageCache[cleanLink] = result;
      if (_pageCache.length > _lruCapacity) {
        _pageCache.remove(_pageCache.keys.first);
      }
      return result;
    } catch (e) {
      debugPrint('OfflineContentDb.getPageWithInfo error: $e');
      return null;
    }
  }

  /// 获取离线页面内容。返回解压后的 #page-content HTML，未找到返回 null
  static Future<String?> getPageHtml(String link) async {
    final data = await getPageWithInfo(link);
    return data?['html'] as String?;
  }

  /// 获取页面基本信息
  static Future<Map<String, dynamic>?> getPageInfo(String link) async {
    if (_db == null) return null;
    final cleanLink = link.startsWith('/') ? link.substring(1) : link;

    try {
      final rows = await _db!.rawQuery(
        'SELECT link, title, scp_type, _index, tags, uncompressed_size '
        'FROM pages WHERE link = ? LIMIT 1',
        [cleanLink],
      );
      if (rows.isEmpty) return null;
      return rows.first;
    } catch (_) {
      return null;
    }
  }

  // ═══════════════════════════════════════════
  //  全文搜索
  // ═══════════════════════════════════════════

  /// FTS5 全文搜索
  static Future<List<Map<String, dynamic>>> fullTextSearch(
    String query, {
    int limit = 50,
  }) async {
    if (_db == null || query.trim().isEmpty) return [];

    try {
      final tokenized = tokenizeCjk(query.trim());
      final sanitized = sanitizeFtsQuery(tokenized);

      final rows = await _db!.rawQuery('''
        SELECT p.link, p.title, p.scp_type, p._index,
               snippet(pages_fts, 1, '<b>', '</b>', '…', 40) as snippet
        FROM pages_fts
        JOIN pages p ON p.rowid = pages_fts.rowid
        WHERE pages_fts MATCH ?
        ORDER BY rank
        LIMIT ?
      ''', [sanitized, limit]);

      return rows.map((row) {
        final s = (row['snippet'] as String? ?? '');
        return {
          'link': row['link'],
          'title': _cleanCjkSpaces(row['title'] as String? ?? ''),
          'snippet': _cleanSnippet(s),
          'scp_type': row['scp_type'],
          '_index': row['_index'],
        };
      }).toList();
    } catch (e) {
      debugPrint('OfflineContentDb.fullTextSearch error: $e');
      return _fallbackSearch(query, limit: limit);
    }
  }

  /// LIKE 后备搜索
  static Future<List<Map<String, dynamic>>> _fallbackSearch(
    String query, {
    int limit = 50,
  }) async {
    if (_db == null) return [];
    try {
      final rows = await _db!.rawQuery('''
        SELECT link, title, scp_type, _index
        FROM pages
        WHERE title LIKE ? ESCAPE '\\'
        LIMIT ?
      ''', ['%${_escapeLike(query)}%', limit]);

      return rows
          .map(
            (row) => {
              'link': row['link'],
              'title': row['title'],
              'snippet': '…标题匹配…',
              'scp_type': row['scp_type'],
              '_index': row['_index'],
            },
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// 多标签组合筛选（+包含 / -排除 / 关键词 / 排序）
  static Future<List<Map<String, dynamic>>> filterByTags({
    required List<String> includeTags,
    required List<String> excludeTags,
    String keyword = '',
    String sortBy = 'default',
    int limit = 150,
  }) async {
    if (_db == null) return [];
    try {
      final whereParts = <String>[];
      final args = <Object>[];
      for (final tag in includeTags) {
        final t = tag.trim();
        if (t.isEmpty) continue;
        whereParts.add(
          "(',' || LOWER(COALESCE(tags, '')) || ',' LIKE ? OR LOWER(COALESCE(tags, '')) LIKE ?)",
        );
        args.add('%,${t.toLowerCase()},%');
        args.add('%${t.toLowerCase()}%');
      }
      for (final tag in excludeTags) {
        final t = tag.trim();
        if (t.isEmpty) continue;
        whereParts.add("LOWER(COALESCE(tags, '')) NOT LIKE ?");
        args.add('%${t.toLowerCase()}%');
      }
      final kw = keyword.trim();
      if (kw.isNotEmpty) {
        whereParts.add('(LOWER(title) LIKE ? OR LOWER(link) LIKE ?)');
        args.add('%${kw.toLowerCase()}%');
        args.add('%${kw.toLowerCase()}%');
      }
      final whereClause =
          whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
      final orderClause = switch (sortBy) {
        'title' => 'ORDER BY title COLLATE NOCASE ASC',
        'size_desc' => 'ORDER BY COALESCE(uncompressed_size, 0) DESC',
        _ => 'ORDER BY _index ASC',
      };
      return await _db!.rawQuery(
        'SELECT link, title, scp_type, _index, tags, uncompressed_size '
        'FROM pages $whereClause $orderClause LIMIT ?',
        [...args, limit],
      );
    } catch (_) {
      return [];
    }
  }

  static Future<List<Map<String, dynamic>>> searchTitles(
    String keyword, {
    int limit = 20,
  }) async {
    if (_db == null) return [];
    try {
      final rows = await _db!.rawQuery('''
        SELECT link, title, scp_type, _index
        FROM pages
        WHERE title LIKE ? ESCAPE '\\'
        ORDER BY _index ASC
        LIMIT ?
      ''', ['%${_escapeLike(keyword)}%', limit]);
      return rows
          .map(
            (r) => {
              'link': r['link'],
              'title': _cleanCjkSpaces(r['title'] as String? ?? ''),
              'scp_type': r['scp_type'],
              '_index': r['_index'],
            },
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  // ═══════════════════════════════════════════
  //  资源读取（CSS/JS 模板）
  // ═══════════════════════════════════════════

  static Future<String?> getResource(String path) async {
    if (_db == null) return null;
    try {
      final rows = await _db!.rawQuery(
        'SELECT content FROM resources WHERE path = ?',
        [path],
      );
      if (rows.isEmpty) return null;
      final blob = rows.first['content'] as Uint8List?;
      if (blob == null) return null;
      return utf8.decode(blob);
    } catch (_) {
      return null;
    }
  }

  static Future<List<String>> listResources() async {
    if (_db == null) return [];
    try {
      final rows = await _db!.rawQuery('SELECT path FROM resources');
      return rows.map((r) => r['path'] as String).toList();
    } catch (_) {
      return [];
    }
  }

  // ═══════════════════════════════════════════
  //  统计信息
  // ═══════════════════════════════════════════

  static int? get totalPages => _totalPages;
  static Map<int, int>? get typeCounts => _typeCounts;

  static Future<int?> get dbFileSize async {
    if (_dbPath == null) return null;
    try {
      final file = File(_dbPath!);
      return await file.length();
    } catch (_) {
      return null;
    }
  }

  static Future<bool> hasPage(String link) async {
    if (_db == null) return false;
    final cleanLink = link.startsWith('/') ? link.substring(1) : link;
    try {
      final rows = await _db!.rawQuery(
        'SELECT 1 FROM pages WHERE link = ? LIMIT 1',
        [cleanLink],
      );
      return rows.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  // ═══════════════════════════════════════════
  //  动态解析 GitHub Release 离线库资产 + 流式下载
  // ═══════════════════════════════════════════

  /// 动态查找仓库中最新包含 `offline_content.db`（或 `.db`）资产的 Release。
  ///
  /// 不再硬编码 `/releases/latest/download/offline_content.db`（因为应用正式版
  /// `v*` Release 仅包含 APK，会覆盖 `/releases/latest`，导致离线库下载 404）。
  static Future<OfflineReleaseAsset> resolveLatestReleaseAsset(
    UpdateDownloadSource selectedSource,
  ) async {
    final client = http.Client();
    try {
      // 1. 优先请求 GitHub Releases 列表 API，精确匹配最新包含 .db 资产的 Release
      final apiAsset = await _resolveFromReleasesApi(client);
      if (apiAsset != null) return apiAsset;

      // 2. 若 api.github.com 直连受阻，通过所选代理及其他代理抓取 releases.atom，匹配最新 offline-db-* 标签
      final proxyCandidates = <UpdateDownloadSource>[
        if (selectedSource.proxyPrefix.isNotEmpty) selectedSource,
        for (final s in UpdateService.downloadSources)
          if (s.proxyPrefix.isNotEmpty && s.id != selectedSource.id) s,
      ];
      for (final proxy in proxyCandidates) {
        final atomAsset = await _resolveFromReleasesAtom(
          client,
          proxy.apply(_releasesAtomUrl),
        );
        if (atomAsset != null) return atomAsset;
      }

      // 3. 尝试直连 releases.atom
      final directAtom =
          await _resolveFromReleasesAtom(client, _releasesAtomUrl);
      if (directAtom != null) return directAtom;

      // 4. 最终兜底：固定稳定标签 offline-db-latest
      return const OfflineReleaseAsset(
        tagName: 'offline-db-latest',
        releaseName: '离线数据库（稳定通道）',
        assetName: 'offline_content.db',
        rawDownloadUrl: _fallbackStableTagUrl,
        isFallback: true,
      );
    } finally {
      client.close();
    }
  }

  static Future<OfflineReleaseAsset?> _resolveFromReleasesApi(
    http.Client client,
  ) async {
    try {
      final resp = await client
          .get(
            Uri.parse(_releasesApiUrl),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'SCP-Flutter-OfflineDb',
            },
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;

      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is! List) return null;

      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        if (item['draft'] == true) continue;
        final assets = item['assets'];
        if (assets is! List || assets.isEmpty) continue;

        Map<String, dynamic>? dbAsset;
        for (final a in assets) {
          if (a is! Map<String, dynamic>) continue;
          final name = (a['name'] as String? ?? '').trim();
          final lower = name.toLowerCase();
          final dl = (a['browser_download_url'] as String? ?? '').trim();
          if (dl.isEmpty) continue;
          if (lower == 'offline_content.db') {
            dbAsset = a;
            break;
          }
          if (lower.endsWith('.db') && dbAsset == null) {
            dbAsset = a;
          }
        }
        if (dbAsset == null) continue;

        final tagName = (item['tag_name'] as String? ?? '').trim();
        final releaseName = (item['name'] as String? ?? '').trim();
        return OfflineReleaseAsset(
          tagName: tagName.isNotEmpty ? tagName : 'offline-db',
          releaseName: releaseName.isNotEmpty ? releaseName : tagName,
          assetName: (dbAsset['name'] as String).trim(),
          rawDownloadUrl: (dbAsset['browser_download_url'] as String).trim(),
          sizeBytes: (dbAsset['size'] as num?)?.toInt(),
          publishedAt: DateTime.tryParse(item['published_at'] as String? ?? ''),
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<OfflineReleaseAsset?> _resolveFromReleasesAtom(
    http.Client client,
    String atomUrl,
  ) async {
    try {
      final resp = await client
          .get(
            Uri.parse(atomUrl),
            headers: const {'User-Agent': 'SCP-Flutter-OfflineDb'},
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      final xml = utf8.decode(resp.bodyBytes, allowMalformed: true);
      if (!xml.contains('<entry>')) return null;

      final entries = RegExp(r'<entry>([\s\S]*?)</entry>').allMatches(xml);
      for (final m in entries) {
        final entry = m.group(1) ?? '';
        final hrefMatch =
            RegExp(r'href="(https://github\.com/[^"]+/releases/tag/([^"]+))"')
                .firstMatch(entry);
        if (hrefMatch == null) continue;

        final tagName = Uri.decodeComponent(hrefMatch.group(2)!).trim();
        final lowerTag = tagName.toLowerCase();
        // 精确识别离线库发布标签（如 offline-db-latest / offline-db-12）
        if (!lowerTag.contains('offline') && !lowerTag.contains('db')) {
          continue;
        }
        final titleMatch =
            RegExp(r'<title[^>]*>([\s\S]*?)</title>').firstMatch(entry);
        final updatedMatch =
            RegExp(r'<updated>([^<]+)</updated>').firstMatch(entry);
        final rawTitle = (titleMatch?.group(1) ?? '').trim();

        return OfflineReleaseAsset(
          tagName: tagName,
          releaseName: rawTitle.isNotEmpty ? rawTitle : tagName,
          assetName: 'offline_content.db',
          rawDownloadUrl:
              'https://github.com/$_repoOwner/$_repoName/releases/download/$tagName/offline_content.db',
          publishedAt: DateTime.tryParse(updatedMatch?.group(1) ?? ''),
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static const List<int> _sqliteMagic = [
    0x53, 0x51, 0x4c, 0x69, 0x74, 0x65, 0x20, 0x66,
    0x6f, 0x72, 0x6d, 0x61, 0x74, 0x20, 0x33, 0x00,
  ];

  static bool _matchesSqliteMagic(List<int> bytes) {
    if (bytes.length < 16) return false;
    for (int i = 0; i < 16; i++) {
      if (bytes[i] != _sqliteMagic[i]) return false;
    }
    return true;
  }

  /// 查询是否存在未完成的断点续传临时文件（返回已下载字节数，无则返回 0）
  static Future<int> getPendingDownloadBytes(String destPath) async {
    try {
      final f = File('$destPath.part');
      if (!await f.exists()) return 0;
      final len = await f.length();
      if (len < 16) return 0;
      final raf = await f.open(mode: FileMode.read);
      final head = await raf.read(16);
      await raf.close();
      return _matchesSqliteMagic(head) ? len : 0;
    } catch (_) {
      return 0;
    }
  }

  /// 清理未完成的断点续传临时文件
  static Future<void> clearPendingDownload(String destPath) async {
    for (final p in ['$destPath.part', '$destPath.part.key']) {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  /// 清洗冗长异常文案（隐藏超长 GitHub SAS 签名 URL，给出清晰中文诊断）
  static String formatDownloadError(Object e) {
    final s = e.toString();
    final lower = s.toLowerCase();
    if (lower.contains('connection refused') || lower.contains('errno = 111')) {
      return '当前下载源连接被拒绝（可能被国内网络阻断或临时失效）';
    }
    if (lower.contains('failed host lookup') || lower.contains('nodename')) {
      return '下载源域名解析失败，请检查网络或切换下载源';
    }
    if (lower.contains('connection closed while receiving data') ||
        lower.contains('connection reset by peer') ||
        lower.contains('broken pipe')) {
      return '下载中途连接被断开（已保留进度，可点击继续断点续传）';
    }
    if (e is TimeoutException || lower.contains('timed out')) {
      return '下载响应超时（已保留进度，可点击继续断点续传）';
    }
    if (lower.contains('handshake') || lower.contains('certificate')) {
      return 'SSL/TLS 安全握手失败，请切换下载源重试';
    }
    // 去掉 uri=https://... 超长参数
    final cleaned = s.replaceAll(RegExp(r',?\s*uri=https?://\S+'), '').trim();
    return cleaned.length > 140 ? '${cleaned.substring(0, 140)}...' : cleaned;
  }

  /// 判断是否属于“节点本身不可达”的快速失败（适合立即切换备用镜像源）
  static bool _isUnreachableError(Object e) {
    final lower = e.toString().toLowerCase();
    return lower.contains('connection refused') ||
        lower.contains('errno = 111') ||
        lower.contains('failed host lookup') ||
        lower.contains('network is unreachable') ||
        lower.contains('handshake');
  }

  /// 流式下载离线数据库（支持 HTTP Range 断点续传、断流自动重连、SQLite 头部校验）
  static Future<String?> download({
    required String url,
    required String destPath,
    String? resumeKey,
    void Function(int received, int total)? onProgress,
    void Function(String status)? onStatus,
    bool Function()? isCancelled,
    void Function(String error)? onError,
    int maxRetries = 8,
  }) async {
    final file = File(destPath);
    final tempFile = File('$destPath.part');
    final keyFile = File('$destPath.part.key');
    final effectiveKey = (resumeKey ?? url).trim();

    await file.parent.create(recursive: true);

    // 检查是否可从已有 .part 断点续传
    int received = 0;
    if (await tempFile.exists()) {
      final savedKey =
          await keyFile.exists() ? (await keyFile.readAsString()).trim() : '';
      final existingLen = await tempFile.length();
      bool validHeader = false;
      if (existingLen >= 16 && (savedKey.isEmpty || savedKey == effectiveKey)) {
        try {
          final raf = await tempFile.open(mode: FileMode.read);
          final head = await raf.read(16);
          await raf.close();
          validHeader = _matchesSqliteMagic(head);
        } catch (_) {}
      }
      if (validHeader) {
        received = existingLen;
      } else {
        await clearPendingDownload(destPath);
      }
    }
    await keyFile.writeAsString(effectiveKey, flush: true);

    int total = -1;
    int attempt = 0;

    while (true) {
      if (isCancelled?.call() == true) {
        onError?.call('已暂停下载（已保留本地进度，下次可继续断点续传）');
        return null;
      }

      final client = http.Client();
      IOSink? sink;
      try {
        final request = http.Request('GET', Uri.parse(url));
        request.headers['User-Agent'] =
            'Mozilla/5.0 (Linux; Android 14) SCP-Flutter/1.0';
        request.headers['Accept-Encoding'] = 'identity';
        if (received > 0) {
          request.headers['Range'] = 'bytes=$received-';
        }
        request.followRedirects = true;
        request.maxRedirects = 8;

        final streamed = await client
            .send(request)
            .timeout(const Duration(seconds: 30));

        // 处理 416 Range Not Satisfiable（可能已下完或远端文件变更）
        if (streamed.statusCode == 416 && received > 0) {
          final cr = streamed.headers['content-range'] ?? '';
          final m = RegExp(r'/(\d+)$').firstMatch(cr);
          final remoteTotal = m != null ? int.tryParse(m.group(1)!) : null;
          if (remoteTotal != null && received == remoteTotal) {
            total = remoteTotal;
            break;
          }
          // 远端大小不一致，重置重新下载
          received = 0;
          await clearPendingDownload(destPath);
          await keyFile.writeAsString(effectiveKey, flush: true);
          continue;
        }

        if (streamed.statusCode != 200 && streamed.statusCode != 206) {
          if (streamed.statusCode == 404) {
            onError?.call(
              'HTTP 404（目标 Release 中未找到离线库文件，请切换下载源或填写直链）',
            );
          } else {
            onError?.call('HTTP ${streamed.statusCode}（当前下载源暂不可用）');
          }
          return null;
        }

        FileMode openMode;
        if (streamed.statusCode == 206 && received > 0) {
          openMode = FileMode.append;
          final cr = streamed.headers['content-range'] ?? '';
          final m = RegExp(r'bytes\s+\d+-\d+/(\d+)').firstMatch(cr);
          if (m != null) {
            total = int.tryParse(m.group(1)!) ?? total;
          } else if ((streamed.contentLength ?? -1) > 0) {
            total = received + streamed.contentLength!;
          }
        } else {
          // 服务端返回 200（不支持 Range 或首次下载），从头写入
          received = 0;
          openMode = FileMode.write;
          total = streamed.contentLength ?? -1;
        }

        final writeSink = tempFile.openWrite(mode: openMode);
        sink = writeSink;
        final headerBuf = <int>[];
        final needHeaderCheck = received == 0;

        if (received > 0) {
          onProgress?.call(received, total);
        }

        // 每块设置 30 秒超时，避免代理卡死无响应
        await for (final chunk
            in streamed.stream.timeout(const Duration(seconds: 30))) {
          if (isCancelled?.call() == true) {
            await writeSink.flush();
            await writeSink.close();
            sink = null;
            onError?.call('已暂停下载（已保留本地进度，下次可继续断点续传）');
            return null;
          }
          if (needHeaderCheck && headerBuf.length < 16) {
            final need = 16 - headerBuf.length;
            headerBuf.addAll(chunk.take(need));
            if (headerBuf.length == 16 && !_matchesSqliteMagic(headerBuf)) {
              await writeSink.close();
              sink = null;
              await clearPendingDownload(destPath);
              onError?.call(
                '下载源返回的不是有效 SQLite 离线库文件（可能是代理错误页），请切换下载源重试',
              );
              return null;
            }
          }
          writeSink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }

        await writeSink.flush();
        await writeSink.close();
        sink = null;

        // 若已知总字节数且未下完（服务端提前 EOF），走断点续传重试
        if (total > 0 && received < total) {
          if (attempt < maxRetries) {
            attempt++;
            final waitSec = attempt <= 2 ? 2 : (attempt <= 5 ? 3 : 5);
            onStatus?.call('连接提前断开，${waitSec}秒后自动断点续传 ($attempt/$maxRetries)...');
            await Future<void>.delayed(Duration(seconds: waitSec));
            continue;
          }
          onError?.call('下载中途多次断开（已保留进度，可稍后点击继续断点续传）');
          return null;
        }

        break;
      } catch (e) {
        debugPrint('OfflineContentDb.download attempt=$attempt error: $e');
        try {
          await sink?.flush();
          await sink?.close();
        } catch (_) {}
        sink = null;

        // 若 0 字节且节点不可达（如 Connection refused），立即返回以便调用方切换备用源
        if (received == 0 && _isUnreachableError(e)) {
          onError?.call(formatDownloadError(e));
          return null;
        }

        if (isCancelled?.call() == true) {
          onError?.call('已暂停下载（已保留本地进度，下次可继续断点续传）');
          return null;
        }

        if (attempt < maxRetries) {
          attempt++;
          final waitSec = attempt <= 2 ? 2 : (attempt <= 5 ? 3 : 5);
          onStatus?.call('连接中断，${waitSec}秒后自动断点续传 ($attempt/$maxRetries)...');
          await Future<void>.delayed(Duration(seconds: waitSec));
          continue;
        }

        onError?.call(formatDownloadError(e));
        return null;
      } finally {
        try {
          await sink?.close();
        } catch (_) {}
        client.close();
      }
    }

    // 最终完整性检查与原子替换
    if (!await tempFile.exists() || await tempFile.length() < 1024) {
      await clearPendingDownload(destPath);
      onError?.call('下载文件不完整，请切换下载源重试');
      return null;
    }

    await close();
    if (await file.exists()) {
      await file.delete();
    }
    await tempFile.rename(destPath);
    if (await keyFile.exists()) {
      await keyFile.delete();
    }

    final ok = await loadFromPath(destPath);
    if (!ok) {
      onError?.call('离线库校验失败，文件可能已损坏，请重新下载');
      return null;
    }
    return destPath;
  }

  // ═══════════════════════════════════════════
  //  工具函数
  // ═══════════════════════════════════════════

  static String gzipDecode(Uint8List data) {
    final decompressed = gzip.decode(data);
    return utf8.decode(decompressed);
  }

  static String tokenizeCjk(String text) {
    final buf = StringBuffer();
    for (final ch in text.codeUnits) {
      if (_isCjk(ch)) {
        buf.write(' ');
        buf.writeCharCode(ch);
        buf.write(' ');
      } else {
        buf.writeCharCode(ch);
      }
    }
    return buf.toString().trim();
  }

  static String sanitizeFtsQuery(String query) {
    return query
        .replaceAll(RegExp(r'[*"()^+]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _cleanCjkSpaces(String title) {
    return title
        .replaceAll(
          RegExp(r'([\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF])\s+'),
          r'$1',
        )
        .replaceAll(
          RegExp(r'\s+([\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF])'),
          r'$1',
        );
  }

  static String _cleanSnippet(String snippet) {
    return snippet
        .replaceAll(
          RegExp(r'([\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF])\s+'),
          r'$1',
        )
        .replaceAll(
          RegExp(r'\s+([\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF])'),
          r'$1',
        )
        .trim();
  }

  static bool _isCjk(int ch) {
    return (ch >= 0x4E00 && ch <= 0x9FFF) ||
        (ch >= 0x3400 && ch <= 0x4DBF) ||
        (ch >= 0xF900 && ch <= 0xFAFF) ||
        (ch >= 0x3000 && ch <= 0x303F) ||
        (ch >= 0xFF00 && ch <= 0xFFEF);
  }

  static String _escapeLike(String s) {
    return s
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
  }

  static bool _listEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
