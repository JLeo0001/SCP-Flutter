import 'dart:collection';
import 'dart:isolate';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:http/http.dart' as http;

/// 离线内容数据库 — 单文件 offline_content.db
class OfflineContentDb {
  static Database? _db;
  static String? _dbPath;
  static bool _loaded = false;
  static const _prefsKey = 'offline_db_path';

  static bool get isLoaded => _loaded && _db != null;
  static String? get dbPath => _dbPath;
  static int? _totalPages;
  static Map<int, int>? _typeCounts;
  static const int _lruCapacity = 16;
  static final LinkedHashMap<String, Map<String, dynamic>> _pageCache =
      LinkedHashMap<String, Map<String, dynamic>>();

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
        print('OfflineContentDb: 文件不存在 $filePath');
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
        print('OfflineContentDb: 不是有效的 SQLite 数据库');
        return false;
      }

      await close();

      _db = await openDatabase(filePath, readOnly: true);

      final tables = await _db!.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('pages', 'pages_fts')"
      );
      if (tables.length < 2) {
        print('OfflineContentDb: 缺少必需的表 pages/pages_fts');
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

      print('OfflineContentDb: 加载成功 $_dbPath ($_totalPages 页)');
      return true;
    } catch (e) {
      print('OfflineContentDb: 加载失败: $e');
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
    _pageCache.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }

  /// 读取元数据
  static Future<void> _loadMeta() async {
    if (_db == null) return;
    try {
      final rows = await _db!.rawQuery('SELECT COUNT(*) as c FROM pages');
      _totalPages = (rows.first['c'] ?? 0) as int;

      final typeRows = await _db!.rawQuery(
        'SELECT scp_type, COUNT(*) as cnt FROM pages WHERE scp_type IS NOT NULL GROUP BY scp_type'
      );
      _typeCounts = {};
      for (final row in typeRows) {
        _typeCounts![row['scp_type'] as int] = row['cnt'] as int;
      }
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

  /// 单次查询同时获取页面 HTML 与元信息，并带 16 条内存 LRU 缓存。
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
      print('OfflineContentDb.getPageWithInfo error: $e');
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
        'FROM pages WHERE link = ?',
        [cleanLink]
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
  static Future<List<Map<String, dynamic>>> fullTextSearch(String query, {int limit = 50}) async {
    if (_db == null || query.trim().isEmpty) return [];

    try {
      final tokenized = tokenizeCjk(query.trim());
      // 清理 FTS5 MATCH 特殊字符，避免语法错误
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
      print('OfflineContentDb.fullTextSearch error: $e');
      return _fallbackSearch(query, limit: limit);
    }
  }

  /// LIKE 后备搜索
  static Future<List<Map<String, dynamic>>> _fallbackSearch(String query, {int limit = 50}) async {
    if (_db == null) return [];
    try {
      final rows = await _db!.rawQuery('''
        SELECT link, title, scp_type, _index
        FROM pages
        WHERE title LIKE ? ESCAPE '\\'
        LIMIT ?
      ''', ['%${_escapeLike(query)}%', limit]);

      return rows.map((row) => {
        'link': row['link'],
        'title': row['title'],
        'snippet': '…标题匹配…',
        'scp_type': row['scp_type'],
        '_index': row['_index'],
      }).toList();
    } catch (_) {
      return [];
    }
  }

  /// 标题搜索建议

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
        whereParts.add("(',' || LOWER(COALESCE(tags, '')) || ',' LIKE ? OR LOWER(COALESCE(tags, '')) LIKE ?)");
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
      final whereClause = whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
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

  static Future<List<Map<String, dynamic>>> searchTitles(String keyword, {int limit = 20}) async {
    if (_db == null) return [];
    try {
      final rows = await _db!.rawQuery('''
        SELECT link, title, scp_type, _index
        FROM pages
        WHERE title LIKE ? ESCAPE '\\'
        ORDER BY _index ASC
        LIMIT ?
      ''', ['%${_escapeLike(keyword)}%', limit]);
      return rows.map((r) => {
        'link': r['link'],
        'title': _cleanCjkSpaces(r['title'] as String? ?? ''),
        'scp_type': r['scp_type'],
        '_index': r['_index'],
      }).toList();
    } catch (_) {
      return [];
    }
  }

  // ═══════════════════════════════════════════
  //  资源读取（CSS/JS 模板）
  // ═══════════════════════════════════════════

  /// 从离线库读取 CSS/JS 资源
  static Future<String?> getResource(String path) async {
    if (_db == null) return null;
    try {
      final rows = await _db!.rawQuery(
        'SELECT content FROM resources WHERE path = ?', [path]
      );
      if (rows.isEmpty) return null;
      final blob = rows.first['content'] as Uint8List?;
      if (blob == null) return null;
      return utf8.decode(blob);
    } catch (_) {
      return null;
    }
  }

  /// 获取所有资源路径列表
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

  /// 数据库文件大小
  static Future<int?> get dbFileSize async {
    if (_dbPath == null) return null;
    try {
      final file = File(_dbPath!);
      return await file.length();
    } catch (_) {
      return null;
    }
  }

  /// 检查页面是否在离线库中
  static Future<bool> hasPage(String link) async {
    if (_db == null) return false;
    final cleanLink = link.startsWith('/') ? link.substring(1) : link;
    try {
      final rows = await _db!.rawQuery(
        'SELECT 1 FROM pages WHERE link = ?', [cleanLink]
      );
      return rows.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  // ═══════════════════════════════════════════
  //  HTTP 下载 & 导入
  // ═══════════════════════════════════════════

  /// 从 GitHub Releases 下载离线数据库
  static Future<String?> download({
    required String url,
    required String destPath,
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
    void Function(String error)? onError,
  }) async {
    final client = http.Client();
    final tempFile = File('$destPath.part');
    IOSink? sink;
    try {
      final file = File(destPath);
      await file.parent.create(recursive: true);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }

      final request = http.Request('GET', Uri.parse(url));
      request.headers['User-Agent'] =
          'Mozilla/5.0 (Linux; Android 14) SCP-Flutter/1.0';
      request.followRedirects = true;
      request.maxRedirects = 8;

      final streamed = await client
          .send(request)
          .timeout(const Duration(seconds: 30));

      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        onError?.call('HTTP ${streamed.statusCode}（当前下载源暂不可用）');
        return null;
      }

      final total = streamed.contentLength ?? -1;
      final writeSink = tempFile.openWrite();
      sink = writeSink;
      int received = 0;
      final headerBuf = <int>[];
      const sqliteMagic = [
        0x53, 0x51, 0x4c, 0x69, 0x74, 0x65, 0x20, 0x66,
        0x6f, 0x72, 0x6d, 0x61, 0x74, 0x20, 0x33, 0x00,
      ];

      await for (final chunk in streamed.stream) {
        if (isCancelled?.call() == true) {
          await writeSink.close();
          sink = null;
          if (await tempFile.exists()) await tempFile.delete();
          onError?.call('已取消下载');
          return null;
        }
        if (headerBuf.length < 16) {
          final need = 16 - headerBuf.length;
          headerBuf.addAll(chunk.take(need));
          if (headerBuf.length == 16) {
            bool isSqlite = true;
            for (int i = 0; i < 16; i++) {
              if (headerBuf[i] != sqliteMagic[i]) {
                isSqlite = false;
                break;
              }
            }
            if (!isSqlite) {
              await writeSink.close();
              sink = null;
              if (await tempFile.exists()) await tempFile.delete();
              onError?.call('下载源返回的不是有效离线库文件，请切换其他下载源重试');
              return null;
            }
          }
        }
        writeSink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }

      await writeSink.flush();
      await writeSink.close();
      sink = null;

      if (received < 1024) {
        if (await tempFile.exists()) await tempFile.delete();
        onError?.call('下载文件不完整，请切换下载源重试');
        return null;
      }

      // 关闭旧连接后再替换目标文件
      await close();
      if (await file.exists()) {
        await file.delete();
      }
      await tempFile.rename(destPath);

      final ok = await loadFromPath(destPath);
      if (!ok) {
        onError?.call('离线库校验失败，文件可能已损坏');
        return null;
      }
      return destPath;
    } catch (e) {
      print('OfflineContentDb.download error: $e');
      onError?.call('网络异常: $e');
      return null;
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await tempFile.exists()) await tempFile.delete();
      } catch (_) {}
      client.close();
    }
  }

  // ═══════════════════════════════════════════
  //  工具函数
  // ═══════════════════════════════════════════

  /// gzip 解压为 UTF-8 字符串
  static String gzipDecode(Uint8List data) {
    final decompressed = gzip.decode(data);
    return utf8.decode(decompressed);
  }

  /// CJK 分词 — 在 CJK 字符间插入空格，用于 FTS5 MATCH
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

  /// 清理 FTS5 MATCH 查询中的特殊字符（避免语法错误）
  static String sanitizeFtsQuery(String query) {
    // 移除 FTS5 语法字符：* " ( ) + 以及前缀 ^
    // 保留字母、数字、CJK、空格、-、_（常见于 SCP 编号）
    return query
        .replaceAll(RegExp(r'[*"()^+]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// 清理标题中的 CJK 分词空格（保留英文单词间的正常空格）
  static String _cleanCjkSpaces(String title) {
    return title
        .replaceAll(RegExp(r'([\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF])\s+'), r'$1')
        .replaceAll(RegExp(r'\s+([\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF])'), r'$1');
  }

  /// 清理 FTS5 snippet 中的 CJK 分词空格和标签间距
  static String _cleanSnippet(String snippet) {
    return snippet
        // 移除紧邻 CJK 字符的空格（分词插入的）
        .replaceAll(RegExp(r'([\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF])\s+'), r'$1')
        .replaceAll(RegExp(r'\s+([\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF])'), r'$1')
        .trim();
  }

  static bool _isCjk(int ch) {
    return (ch >= 0x4E00 && ch <= 0x9FFF) ||
        (ch >= 0x3400 && ch <= 0x4DBF) ||
        (ch >= 0xF900 && ch <= 0xFAFF) ||
        (ch >= 0x3000 && ch <= 0x303F) ||
        (ch >= 0xFF00 && ch <= 0xFFEF);
  }

  /// SQL LIKE 转义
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
