import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import '../models/scp_item_model.dart';
import '../models/scp_detail.dart';
import '../models/scp_record_model.dart';
import '../models/scp_like_model.dart';
import '../models/draft_model.dart';
import '../models/reading_highlight.dart';
import '../models/reading_list_model.dart';
import '../models/reading_stat_day.dart';

/// 数据库存储架构（v5 全面优化版）
///
/// ┌─────────────────────────────────────────────────────────────┐
/// │  scp.db (目录数据库, 预置资产 + 增量同步)                     │
/// │  └─ scps 表 + 3 个复合索引 (link / scp_type+_index / sub)   │
/// ├─────────────────────────────────────────────────────────────┤
/// │  scp_data.db (运行态用户数据与页面缓存, v5, WAL + FK)         │
/// │  ├─ page_cache          — 透明 gzip 压缩 + LRU 访问淘汰     │
/// │  ├─ likes               — 收藏/已读互不覆盖 (UPSERT+时间戳) │
/// │  ├─ records             — 复合主键 (link, list_type)        │
/// │  ├─ reading_positions   — 阅读滚动进度                      │
/// │  ├─ drafts              — 本地草稿                          │
/// │  ├─ highlights          — 划线高亮与批注                    │
/// │  ├─ reading_lists       — 自定义书单                        │
/// │  ├─ reading_list_items  — 书单条目 (外键级联 + 反向索引)    │
/// │  └─ reading_stats       — 每日阅读时长与篇数统计            │
/// └─────────────────────────────────────────────────────────────┘
class DatabaseHelper {
  // ── 单例连接池与内存缓存 ──
  static Database? _catalogDb; // scp.db (目录库)
  static Database? _dataDb; // scp_data.db (缓存 + 用户数据)
  static Future<Database>? _catalogOpening;
  static Future<Database>? _dataOpening;
  static final Map<int, List<ScpItemModel>> _typeListCache = {};
  static final Random _rand = Random();

  static const int _dataDbVersion = 5;
  static const int _pageCacheCompressThreshold = 4096; // >4KB 自动 gzip 压缩
  static const int _defaultPageCacheMaxBytes = 80 * 1024 * 1024; // 80MB LRU 上限

  /// 规范化运行态数据表 link（去掉前导斜杠，避免 `/scp-173` 与 `scp-173` 重复存储）
  static String _normLink(String link) =>
      link.trim().replaceFirst(RegExp(r'^/+'), '');

  /// 规范化目录表 link（目录表 `scps` 统一带前导 `/`）
  static String _normCatalogLink(String link) {
    final clean = _normLink(link);
    return clean.isEmpty ? '' : '/$clean';
  }

  // ═══════════════════════════════════════════════════════════
  //  1. 目录数据库 — scp.db（预置资产 + 增量同步）
  // ═══════════════════════════════════════════════════════════

  static Future<Database> getCatalogDb() async {
    if (_catalogDb != null) return _catalogDb!;
    return _catalogOpening ??= _openCatalogDb();
  }

  static Future<Database> _openCatalogDb() async {
    try {
      final dbPath = await getDatabasesPath();
      final dbFile = File(p.join(dbPath, 'scp.db'));

      // 首次启动或本地文件缺失时才从 assets 复制；避免每次冷启动把资产读入内存
      if (!dbFile.existsSync() || dbFile.lengthSync() == 0) {
        try {
          final data = await rootBundle.load('assets/scp.db');
          await dbFile.parent.create(recursive: true);
          await dbFile.writeAsBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            flush: true,
          );
        } catch (e) {
          debugPrint('Catalog DB copy error: $e');
        }
      }

      _catalogDb = await openDatabase(
        dbFile.path,
        onConfigure: (db) async {
          await db.rawQuery('PRAGMA journal_mode = WAL');
          await db.rawQuery('PRAGMA synchronous = NORMAL');
          await db.rawQuery('PRAGMA temp_store = MEMORY');
          await db.rawQuery('PRAGMA cache_size = -16000');
          await db.rawQuery('PRAGMA mmap_size = 67108864');
          await db.rawQuery('PRAGMA busy_timeout = 5000');
        },
        onOpen: (db) async {
          // 兼容旧版本已复制到本地的无索引 scp.db，自动补齐核心索引
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_scps_link ON scps(link)',
          );
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_scps_type_index ON scps(scp_type, _index)',
          );
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_scps_type_sub_index ON scps(scp_type, sub_scp_type, _index)',
          );
        },
      );
      return _catalogDb!;
    } finally {
      _catalogOpening = null;
    }
  }

  /// 按类型获取条目列表
  static Future<List<ScpItemModel>> getScpListByType(int type) async {
    final cached = _typeListCache[type];
    if (cached != null) return cached;
    final db = await getCatalogDb();
    final maps = await db.query(
      'scps',
      where: 'scp_type = ?',
      whereArgs: [type],
      orderBy: '_index ASC',
    );
    final list = maps.map((m) => ScpItemModel.fromMap(m)).toList();
    _typeListCache[type] = list;
    return list;
  }

  static Future<List<ScpItemModel>> getScpListByTypeAndExtra(
    int type,
    String extra,
  ) async {
    final db = await getCatalogDb();
    final maps = await db.query(
      'scps',
      where: 'scp_type = ? AND sub_scp_type = ?',
      whereArgs: [type, extra],
      orderBy: '_index ASC',
    );
    return maps.map((m) => ScpItemModel.fromMap(m)).toList();
  }

  static Future<List<ScpItemModel>> getInternationalByCountry(
    String country,
  ) async {
    final db = await getCatalogDb();
    final maps = await db.query(
      'scps',
      where: 'scp_type = 23 AND sub_scp_type LIKE ?',
      whereArgs: [country],
      orderBy: '_index ASC',
    );
    return maps.map((m) => ScpItemModel.fromMap(m)).toList();
  }

  static Future<ScpItemModel?> getScpByLink(String link) async {
    final db = await getCatalogDb();
    final searchLink = _normCatalogLink(link);
    if (searchLink.isEmpty) return null;
    final maps = await db.query(
      'scps',
      where: 'link = ?',
      whereArgs: [searchLink],
      limit: 1,
    );
    return maps.isEmpty ? null : ScpItemModel.fromMap(maps.first);
  }

  static Future<List<ScpItemModel>> searchScpByTitle(String keyword) async {
    final db = await getCatalogDb();
    final kw = keyword.trim();
    if (kw.isEmpty) return [];
    final maps = await db.query(
      'scps',
      where: 'title LIKE ? OR link LIKE ?',
      whereArgs: ['%$kw%', '%$kw%'],
      limit: 200,
    );
    return maps.map((m) => ScpItemModel.fromMap(m)).toList();
  }

  static Future<List<ScpItemModel>> getRandomScp({int count = 1}) async {
    final db = await getCatalogDb();
    final cntRow = await db.rawQuery('SELECT COUNT(*) as c FROM scps');
    final total = (cntRow.first['c'] ?? 0) as int;
    if (total <= 0) return [];
    final maxOffset = total > count ? total - count : 0;
    final offset = maxOffset > 0 ? _rand.nextInt(maxOffset) : 0;
    final maps = await db.rawQuery(
      'SELECT * FROM scps LIMIT ? OFFSET ?',
      [count, offset],
    );
    return maps.map((m) => ScpItemModel.fromMap(m)).toList();
  }

  /// 获取所有条目（按 _id 倒序，最新同步的在前面）
  static Future<List<ScpItemModel>> getAllEntries({int limit = 50}) async {
    final db = await getCatalogDb();
    final maps = await db.query('scps', orderBy: '_id DESC', limit: limit);
    return maps.map((m) => ScpItemModel.fromMap(m)).toList();
  }

  // ═══════════════════════════════════════════════════════════
  //  2. 数据数据库 — scp_data.db（v5，运行时按需生成，读写）
  // ═══════════════════════════════════════════════════════════

  static Future<Database> getDataDb() async {
    if (_dataDb != null) return _dataDb!;
    return _dataOpening ??= _openDataDb();
  }

  static Future<Database> _openDataDb() async {
    try {
      final dbPath = await getDatabasesPath();
      _dataDb = await openDatabase(
        p.join(dbPath, 'scp_data.db'),
        version: _dataDbVersion,
        onConfigure: (db) async {
          await db.rawQuery('PRAGMA foreign_keys = ON');
          await db.rawQuery('PRAGMA journal_mode = WAL');
          await db.rawQuery('PRAGMA synchronous = NORMAL');
          await db.rawQuery('PRAGMA temp_store = MEMORY');
          await db.rawQuery('PRAGMA cache_size = -16000');
          await db.rawQuery('PRAGMA busy_timeout = 5000');
        },
        onCreate: (db, v) async {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS page_cache (
              link TEXT PRIMARY KEY,
              title TEXT NOT NULL DEFAULT '',
              html TEXT DEFAULT '',
              html_gz BLOB,
              compressed INTEGER NOT NULL DEFAULT 0,
              tags TEXT NOT NULL DEFAULT '',
              size_bytes INTEGER NOT NULL DEFAULT 0,
              fetched_at INTEGER NOT NULL DEFAULT (cast(strftime('%s','now') as int)),
              last_accessed_at INTEGER NOT NULL DEFAULT (cast(strftime('%s','now') as int))
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS likes (
              link TEXT PRIMARY KEY,
              title TEXT NOT NULL DEFAULT '',
              liked INTEGER NOT NULL DEFAULT 0,
              has_read INTEGER NOT NULL DEFAULT 0,
              liked_at INTEGER NOT NULL DEFAULT 0,
              read_at INTEGER NOT NULL DEFAULT 0
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS records (
              link TEXT NOT NULL,
              title TEXT NOT NULL DEFAULT '',
              list_type INTEGER NOT NULL DEFAULT 0,
              view_time INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (link, list_type)
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS drafts (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT NOT NULL DEFAULT '',
              content TEXT NOT NULL DEFAULT '',
              updated_at INTEGER NOT NULL DEFAULT 0
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS reading_positions (
              link TEXT PRIMARY KEY,
              scroll_y REAL NOT NULL DEFAULT 0,
              updated_at INTEGER NOT NULL DEFAULT 0
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS highlights (
              id TEXT PRIMARY KEY,
              link TEXT NOT NULL,
              title TEXT NOT NULL DEFAULT '',
              quote TEXT NOT NULL,
              note TEXT NOT NULL DEFAULT '',
              color_key TEXT NOT NULL DEFAULT 'amber',
              created_at INTEGER NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS reading_lists (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              description TEXT NOT NULL DEFAULT '',
              color_key TEXT NOT NULL DEFAULT 'crimson',
              created_at INTEGER NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS reading_list_items (
              list_id TEXT NOT NULL,
              link TEXT NOT NULL,
              title TEXT NOT NULL DEFAULT '',
              added_at INTEGER NOT NULL,
              PRIMARY KEY (list_id, link),
              FOREIGN KEY (list_id) REFERENCES reading_lists(id) ON DELETE CASCADE
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS reading_stats (
              day_key TEXT PRIMARY KEY,
              seconds INTEGER NOT NULL DEFAULT 0,
              articles_count INTEGER NOT NULL DEFAULT 0
            )
          ''');
        },
        onUpgrade: (db, oldV, newV) async {
          if (oldV < 2) {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS reading_positions (
                link TEXT PRIMARY KEY,
                scroll_y REAL DEFAULT 0,
                updated_at INTEGER
              )
            ''');
          }
          if (oldV < 3) {
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_records_type_time ON records(list_type, view_time DESC)',
            );
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_likes_liked ON likes(liked)',
            );
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_likes_read ON likes(has_read)',
            );
          }
          if (oldV < 4) {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS highlights (
                id TEXT PRIMARY KEY,
                link TEXT NOT NULL,
                title TEXT DEFAULT '',
                quote TEXT NOT NULL,
                note TEXT DEFAULT '',
                color_key TEXT DEFAULT 'amber',
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS reading_lists (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT DEFAULT '',
                color_key TEXT DEFAULT 'crimson',
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS reading_list_items (
                list_id TEXT NOT NULL,
                link TEXT NOT NULL,
                title TEXT DEFAULT '',
                added_at INTEGER NOT NULL,
                PRIMARY KEY (list_id, link)
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS reading_stats (
                day_key TEXT PRIMARY KEY,
                seconds INTEGER NOT NULL DEFAULT 0,
                articles_count INTEGER NOT NULL DEFAULT 0
              )
            ''');
          }
          if (oldV < 5) {
            await _migrateToV5(db);
          }
        },
        onOpen: (db) async {
          await _ensureDataIndexes(db);
        },
      );
      return _dataDb!;
    } finally {
      _dataOpening = null;
    }
  }

  /// v5 无损结构升级：
  /// 1. records 重建为复合主键 (link, list_type)，彻底消除历史/待读互相覆盖
  /// 2. likes 补充 liked_at / read_at 时间戳
  /// 3. page_cache 补充 title / html_gz / compressed / size_bytes / last_accessed_at
  static Future<void> _migrateToV5(Database db) async {
    Future<void> safeAlter(String sql) async {
      try {
        await db.execute(sql);
      } catch (_) {}
    }

    // 1. 重建 records 为复合主键 (link, list_type)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS records_v5 (
        link TEXT NOT NULL,
        title TEXT NOT NULL DEFAULT '',
        list_type INTEGER NOT NULL DEFAULT 0,
        view_time INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (link, list_type)
      )
    ''');
    await db.execute('''
      INSERT OR REPLACE INTO records_v5 (link, title, list_type, view_time)
      SELECT
        LTRIM(COALESCE(link, ''), '/'),
        COALESCE(title, ''),
        COALESCE(list_type, 0),
        COALESCE(view_time, 0)
      FROM records
      WHERE COALESCE(link, '') != ''
    ''');
    await db.execute('DROP TABLE IF EXISTS records');
    await db.execute('ALTER TABLE records_v5 RENAME TO records');

    // 2. likes 新增时间戳列
    await safeAlter('ALTER TABLE likes ADD COLUMN liked_at INTEGER NOT NULL DEFAULT 0');
    await safeAlter('ALTER TABLE likes ADD COLUMN read_at INTEGER NOT NULL DEFAULT 0');

    // 3. page_cache 新增压缩与 LRU 访问列
    await safeAlter("ALTER TABLE page_cache ADD COLUMN title TEXT NOT NULL DEFAULT ''");
    await safeAlter('ALTER TABLE page_cache ADD COLUMN html_gz BLOB');
    await safeAlter('ALTER TABLE page_cache ADD COLUMN compressed INTEGER NOT NULL DEFAULT 0');
    await safeAlter('ALTER TABLE page_cache ADD COLUMN size_bytes INTEGER NOT NULL DEFAULT 0');
    await safeAlter(
      'ALTER TABLE page_cache ADD COLUMN last_accessed_at INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute('''
      UPDATE page_cache
      SET
        size_bytes = CASE WHEN size_bytes = 0 THEN LENGTH(COALESCE(html, '')) ELSE size_bytes END,
        last_accessed_at = CASE WHEN last_accessed_at = 0 THEN COALESCE(fetched_at, 0) ELSE last_accessed_at END
    ''');
  }

  static Future<void> _ensureDataIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_records_type_time ON records(list_type, view_time DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_likes_liked_at ON likes(liked, liked_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_likes_read_at ON likes(has_read, read_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_page_cache_accessed ON page_cache(last_accessed_at ASC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_highlights_link ON highlights(link, created_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_highlights_updated ON highlights(updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_reading_list_items_list ON reading_list_items(list_id, added_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_reading_list_items_link ON reading_list_items(link)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_drafts_updated ON drafts(updated_at DESC)',
    );
  }

  // ── 页面缓存（透明 gzip 压缩 + LRU 淘汰）──

  /// 获取缓存的页面 HTML（随用随取，没有则返回 null）
  static Future<ScpDetail?> getCachedPage(String link) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    if (norm.isEmpty) return null;
    final maps = await db.query(
      'page_cache',
      where: 'link = ? OR link = ?',
      whereArgs: [norm, '/$norm'],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    final m = maps.first;

    String? html;
    final compressed = ((m['compressed'] as num?)?.toInt() ?? 0) == 1;
    if (compressed && m['html_gz'] is Uint8List) {
      try {
        html = utf8.decode(gzip.decode(m['html_gz'] as Uint8List));
      } catch (_) {
        html = m['html'] as String?;
      }
    } else {
      html = m['html'] as String?;
    }

    // 异步刷新 LRU 访问时间（不阻塞正文渲染）
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final matchedLink = m['link'] as String;
    db
        .update(
          'page_cache',
          {'last_accessed_at': nowSec},
          where: 'link = ?',
          whereArgs: [matchedLink],
        )
        .catchError((_) => 0);

    return ScpDetail(
      link: matchedLink,
      detail: html,
      tags: m['tags'] as String? ?? '',
      notFound: 0,
    );
  }

  /// 缓存页面 HTML（大页面自动 gzip 压缩，节省约 65% 存储空间）
  static Future<void> cachePage(
    String link,
    String html,
    String tags, {
    String title = '',
  }) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    if (norm.isEmpty) return;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final rawBytes = utf8.encode(html);

    if (rawBytes.length >= _pageCacheCompressThreshold) {
      final gz = Uint8List.fromList(gzip.encode(rawBytes));
      await db.insert(
        'page_cache',
        {
          'link': norm,
          'title': title,
          'html': '',
          'html_gz': gz,
          'compressed': 1,
          'tags': tags,
          'size_bytes': gz.length,
          'fetched_at': nowSec,
          'last_accessed_at': nowSec,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } else {
      await db.insert(
        'page_cache',
        {
          'link': norm,
          'title': title,
          'html': html,
          'html_gz': null,
          'compressed': 0,
          'tags': tags,
          'size_bytes': rawBytes.length,
          'fetched_at': nowSec,
          'last_accessed_at': nowSec,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    // 后台温和检查缓存上限
    prunePageCache().catchError((_) => 0);
  }

  /// LRU 淘汰最久未访问的页面缓存
  static Future<int> prunePageCache({
    int maxBytes = _defaultPageCacheMaxBytes,
  }) async {
    final db = await getDataDb();
    final sumRows = await db.rawQuery(
      'SELECT COALESCE(SUM(size_bytes), 0) AS total FROM page_cache',
    );
    var total = (sumRows.first['total'] as num?)?.toInt() ?? 0;
    if (total <= maxBytes) return 0;

    final target = (maxBytes * 0.8).round();
    final candidates = await db.query(
      'page_cache',
      columns: ['link', 'size_bytes'],
      orderBy: 'last_accessed_at ASC',
      limit: 500,
    );
    final toDelete = <String>[];
    for (final row in candidates) {
      if (total <= target) break;
      final l = row['link'] as String?;
      if (l == null) continue;
      toDelete.add(l);
      total -= (row['size_bytes'] as num?)?.toInt() ?? 0;
    }
    if (toDelete.isEmpty) return 0;
    final batch = db.batch();
    for (final l in toDelete) {
      batch.delete('page_cache', where: 'link = ?', whereArgs: [l]);
    }
    await batch.commit(noResult: true);
    return toDelete.length;
  }

  /// 获取运行时页面缓存与用户库体积统计
  static Future<({int pageCount, int cacheBytes, int dataDbBytes})>
      getPageCacheStats() async {
    final db = await getDataDb();
    final r = await db.rawQuery(
      'SELECT COUNT(*) AS cnt, COALESCE(SUM(size_bytes), 0) AS sz FROM page_cache',
    );
    int dbBytes = 0;
    try {
      final dbPath = await getDatabasesPath();
      final f = File(p.join(dbPath, 'scp_data.db'));
      if (await f.exists()) dbBytes = await f.length();
    } catch (_) {}
    return (
      pageCount: (r.first['cnt'] as num?)?.toInt() ?? 0,
      cacheBytes: (r.first['sz'] as num?)?.toInt() ?? 0,
      dataDbBytes: dbBytes,
    );
  }

  /// 清空运行时页面缓存（不影响收藏、历史、批注、书单、草稿）
  static Future<void> clearPageCache() async {
    final db = await getDataDb();
    await db.delete('page_cache');
    await optimizeDatabases();
  }

  /// 优化并压缩本地数据库（WAL 合并 + VACUUM + 查询规划统计更新）
  static Future<void> optimizeDatabases() async {
    try {
      final dataDb = await getDataDb();
      await dataDb.rawQuery('PRAGMA optimize');
      await dataDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      await dataDb.execute('VACUUM');
    } catch (e) {
      debugPrint('optimize dataDb error: $e');
    }
    try {
      final catDb = await getCatalogDb();
      await catDb.rawQuery('PRAGMA optimize');
      await catDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (e) {
      debugPrint('optimize catalogDb error: $e');
    }
  }

  // ── 收藏 / 已读（UPSERT 互不覆盖）──

  static Future<bool> isLiked(String link) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    final maps = await db.query(
      'likes',
      where: '(link = ? OR link = ?) AND liked = 1',
      whereArgs: [norm, '/$norm'],
      limit: 1,
    );
    return maps.isNotEmpty;
  }

  static Future<bool> hasRead(String link) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    final maps = await db.query(
      'likes',
      where: '(link = ? OR link = ?) AND has_read = 1',
      whereArgs: [norm, '/$norm'],
      limit: 1,
    );
    return maps.isNotEmpty;
  }

  /// 设置/取消收藏（保留原有 has_read 与 read_at，不再互抹）
  static Future<void> setLike(String link, String title, bool liked) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    if (norm.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.rawInsert('''
      INSERT INTO likes (link, title, liked, has_read, liked_at, read_at)
      VALUES (?, ?, ?, 0, ?, 0)
      ON CONFLICT(link) DO UPDATE SET
        title = CASE WHEN excluded.title != '' THEN excluded.title ELSE likes.title END,
        liked = excluded.liked,
        liked_at = CASE WHEN excluded.liked = 1 THEN excluded.liked_at ELSE 0 END
    ''', [norm, title, liked ? 1 : 0, liked ? now : 0]);
  }

  /// 标记已读（保留原有 liked 与 liked_at，不再清空收藏）
  static Future<void> setHasRead(String link, String title) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    if (norm.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.rawInsert('''
      INSERT INTO likes (link, title, liked, has_read, liked_at, read_at)
      VALUES (?, ?, 0, 1, 0, ?)
      ON CONFLICT(link) DO UPDATE SET
        title = CASE WHEN excluded.title != '' THEN excluded.title ELSE likes.title END,
        has_read = 1,
        read_at = excluded.read_at
    ''', [norm, title, now]);
  }

  static Future<Set<String>> getAllReadLinks() async {
    final db = await getDataDb();
    final rows = await db.query(
      'likes',
      columns: ['link'],
      where: 'has_read = 1',
    );
    return {
      for (final r in rows)
        if (r['link'] is String) _normLink(r['link'] as String),
    };
  }

  static Future<int> getReadCount() async {
    final db = await getDataDb();
    final r = await db.rawQuery(
      'SELECT COUNT(*) as c FROM likes WHERE has_read = 1',
    );
    return (r.first['c'] ?? 0) as int;
  }

  /// 获取所有已读条目（按最近已读时间倒序）
  static Future<List<ScpLikeModel>> getAllRead() async {
    final db = await getDataDb();
    final maps = await db.query(
      'likes',
      where: 'has_read = 1',
      orderBy: 'read_at DESC, rowid DESC',
    );
    return maps
        .map(
          (m) => ScpLikeModel.fromMap({
            'link': m['link'],
            'title': m['title'],
            'like': m['liked'],
            'hasRead': m['has_read'],
            'boxId': 0,
          }),
        )
        .toList();
  }

  /// 取消已读（保留原有 liked 与 title）
  static Future<void> setUnread(String link) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    if (norm.isEmpty) return;
    await db.update(
      'likes',
      {'has_read': 0, 'read_at': 0},
      where: 'link = ? OR link = ?',
      whereArgs: [norm, '/$norm'],
    );
  }

  static Future<int> getLikeCount() async {
    final db = await getDataDb();
    final r = await db.rawQuery(
      'SELECT COUNT(*) as c FROM likes WHERE liked = 1',
    );
    return (r.first['c'] ?? 0) as int;
  }

  static Future<List<ScpLikeModel>> getAllLikes() async {
    final db = await getDataDb();
    final maps = await db.query(
      'likes',
      where: 'liked = 1',
      orderBy: 'liked_at DESC, rowid DESC',
    );
    return maps
        .map(
          (m) => ScpLikeModel.fromMap({
            'link': m['link'],
            'title': m['title'],
            'like': m['liked'],
            'hasRead': m['has_read'],
            'boxId': 0,
          }),
        )
        .toList();
  }

  // ── 阅读记录（复合主键 (link, list_type)，历史与待读互不覆盖）──

  /// 指定类型的记录数量（0=历史 1=待读）
  static Future<int> getRecordCount(int listType) async {
    final db = await getDataDb();
    final r = await db.rawQuery(
      'SELECT COUNT(*) as c FROM records WHERE list_type = ?',
      [listType],
    );
    return (r.first['c'] ?? 0) as int;
  }

  static Future<List<ScpRecordModel>> getRecords(int listType) async {
    final db = await getDataDb();
    final maps = await db.query(
      'records',
      where: 'list_type = ?',
      whereArgs: [listType],
      orderBy: 'view_time DESC',
    );
    return maps
        .map(
          (m) => ScpRecordModel(
            link: (m['link'] ?? '') as String,
            title: (m['title'] ?? '') as String,
            viewListType: (m['list_type'] ?? -1) as int,
            viewTime: (m['view_time'] ?? 0) as int,
          ),
        )
        .toList();
  }

  static Future<void> addRecord(String link, String title, int listType) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    if (norm.isEmpty) return;
    await db.insert(
      'records',
      {
        'link': norm,
        'title': title,
        'list_type': listType,
        'view_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 移除阅读记录；传入 [listType] 时仅移除指定列表（历史或待读），不影响另一列表
  static Future<void> removeRecord(String link, {int? listType}) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    if (norm.isEmpty) return;
    if (listType != null) {
      await db.delete(
        'records',
        where: '(link = ? OR link = ?) AND list_type = ?',
        whereArgs: [norm, '/$norm', listType],
      );
    } else {
      await db.delete(
        'records',
        where: 'link = ? OR link = ?',
        whereArgs: [norm, '/$norm'],
      );
    }
  }

  // ── 阅读位置 ──

  /// 保存阅读滚动位置
  static Future<void> saveReadingPosition(String link, double scrollY) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    if (norm.isEmpty) return;
    await db.insert(
      'reading_positions',
      {
        'link': norm,
        'scroll_y': scrollY,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 获取上次阅读位置，null 表示无记录
  static Future<double?> getReadingPosition(String link) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    final maps = await db.query(
      'reading_positions',
      where: 'link = ? OR link = ?',
      whereArgs: [norm, '/$norm'],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return (maps.first['scroll_y'] as num?)?.toDouble();
  }

  // ── 草稿 ──

  static Future<List<DraftModel>> getAllDrafts() async {
    final db = await getDataDb();
    final maps = await db.query('drafts', orderBy: 'updated_at DESC');
    return maps
        .map(
          (m) => DraftModel(
            draftId: (m['id'] ?? 0) as int,
            lastModifyTime: (m['updated_at'] ?? 0) as int,
            title: (m['title'] ?? '') as String,
            content: (m['content'] ?? '') as String,
          ),
        )
        .toList();
  }

  static Future<void> saveDraft(DraftModel draft) async {
    final db = await getDataDb();
    await db.insert(
      'drafts',
      {
        if (draft.draftId > 0) 'id': draft.draftId,
        'title': draft.title,
        'content': draft.content,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<void> deleteDraft(int id) async {
    final db = await getDataDb();
    await db.delete('drafts', where: 'id = ?', whereArgs: [id]);
  }

  /// 按关键词搜索草稿（标题或内容匹配）
  static Future<List<DraftModel>> searchDrafts(String keyword) async {
    final db = await getDataDb();
    final maps = await db.query(
      'drafts',
      where: 'title LIKE ? OR content LIKE ?',
      whereArgs: ['%$keyword%', '%$keyword%'],
      orderBy: 'updated_at DESC',
    );
    return maps.map((m) => DraftModel.fromMap(m)).toList();
  }

  // ── 目录更新 ──

  /// 从 Wikidot 发现的页面写入本地目录（增量更新）
  static Future<void> upsertCatalogEntry(
    String fullname,
    String title, {
    int scpType = 1,
  }) async {
    await upsertCatalogEntries([
      {'fullname': fullname, 'title': title, 'scpType': scpType},
    ]);
  }

  /// 批量增量写入目录（单事务批处理 + 自动分配自增 _id 避免主键冲突）
  static Future<int> upsertCatalogEntries(
    List<Map<String, dynamic>> entries,
  ) async {
    if (entries.isEmpty) return 0;
    final db = await getCatalogDb();
    int added = 0;
    await db.transaction((txn) async {
      final maxRows = await txn.rawQuery(
        'SELECT scp_type, MAX(_index) as m FROM scps GROUP BY scp_type',
      );
      final maxByType = <int, int>{};
      for (final r in maxRows) {
        final t = r['scp_type'] as int?;
        if (t != null) maxByType[t] = (r['m'] ?? 0) as int;
      }

      final links = entries
          .map((e) => _normCatalogLink((e['fullname'] ?? '').toString()))
          .where((l) => l.isNotEmpty)
          .toSet()
          .toList();
      final existingLinks = <String>{};
      const chunkSize = 400;
      for (var i = 0; i < links.length; i += chunkSize) {
        final chunk = links.sublist(i, (i + chunkSize).clamp(0, links.length));
        final placeholders = List.filled(chunk.length, '?').join(',');
        final rows = await txn.rawQuery(
          'SELECT link FROM scps WHERE link IN ($placeholders)',
          chunk,
        );
        for (final r in rows) {
          final l = r['link'] as String?;
          if (l != null) existingLinks.add(l);
        }
      }

      final batch = txn.batch();
      for (final e in entries) {
        final link = _normCatalogLink((e['fullname'] ?? '').toString());
        if (link.isEmpty || existingLinks.contains(link)) continue;
        existingLinks.add(link);
        final scpType = (e['scpType'] as int?) ?? 1;
        final nextIdx = (maxByType[scpType] ?? 0) + 1;
        maxByType[scpType] = nextIdx;
        batch.insert(
          'scps',
          {
            'link': link,
            'title': e['title'] as String? ?? '',
            'scp_type': scpType,
            '_index': nextIdx,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        added++;
      }
      if (added > 0) {
        await batch.commit(noResult: true);
      }
    });
    if (added > 0) _typeListCache.clear();
    return added;
  }

  /// 获取目录统计：按 scp_type 分组计数
  static Future<List<Map<String, dynamic>>> getCatalogStats() async {
    final db = await getCatalogDb();
    return await db.rawQuery(
      'SELECT scp_type, COUNT(*) as count FROM scps GROUP BY scp_type ORDER BY scp_type',
    );
  }

  /// 获取目录总条目数
  static Future<int> getTotalEntryCount() async {
    final db = await getCatalogDb();
    final r = await db.rawQuery('SELECT COUNT(*) as c FROM scps');
    return (r.first['c'] ?? 0) as int;
  }

  /// 获取目录中不同 scp_type 数量（即分类数）
  static Future<int> getDistinctTypeCount() async {
    final db = await getCatalogDb();
    final r = await db.rawQuery('SELECT COUNT(DISTINCT scp_type) as c FROM scps');
    return (r.first['c'] ?? 0) as int;
  }

  // ── 划线高亮与批注 ──

  static Future<List<ReadingHighlight>> getHighlightsForLink(String link) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    final maps = await db.query(
      'highlights',
      where: 'link = ? OR link = ?',
      whereArgs: [norm, '/$norm'],
      orderBy: 'created_at ASC',
    );
    return maps.map((m) => ReadingHighlight.fromMap(m)).toList();
  }

  static Future<List<ReadingHighlight>> getAllHighlights() async {
    final db = await getDataDb();
    final maps = await db.query('highlights', orderBy: 'updated_at DESC');
    return maps.map((m) => ReadingHighlight.fromMap(m)).toList();
  }

  static Future<int> getHighlightCount() async {
    final db = await getDataDb();
    final r = await db.rawQuery('SELECT COUNT(*) as c FROM highlights');
    return (r.first['c'] ?? 0) as int;
  }

  static Future<void> upsertHighlight(ReadingHighlight h) async {
    final db = await getDataDb();
    final m = h.toMap();
    m['link'] = _normLink((m['link'] ?? '').toString());
    await db.insert(
      'highlights',
      m,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<void> deleteHighlight(String id) async {
    final db = await getDataDb();
    await db.delete('highlights', where: 'id = ?', whereArgs: [id]);
  }

  // ── 自定义书单 / 收藏分组 ──

  static Future<List<ReadingListModel>> getReadingLists() async {
    final db = await getDataDb();
    final rows = await db.rawQuery('''
      SELECT l.*, COUNT(i.link) AS item_count
      FROM reading_lists l
      LEFT JOIN reading_list_items i ON i.list_id = l.id
      GROUP BY l.id
      ORDER BY l.updated_at DESC
    ''');
    return rows.map((m) => ReadingListModel.fromMap(m)).toList();
  }

  static Future<int> getReadingListCount() async {
    final db = await getDataDb();
    final r = await db.rawQuery('SELECT COUNT(*) as c FROM reading_lists');
    return (r.first['c'] ?? 0) as int;
  }

  static Future<void> upsertReadingList(ReadingListModel list) async {
    final db = await getDataDb();
    await db.insert(
      'reading_lists',
      list.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<void> deleteReadingList(String id) async {
    final db = await getDataDb();
    await db.transaction((txn) async {
      await txn.delete(
        'reading_list_items',
        where: 'list_id = ?',
        whereArgs: [id],
      );
      await txn.delete('reading_lists', where: 'id = ?', whereArgs: [id]);
    });
  }

  static Future<List<ReadingListItem>> getReadingListItems(String listId) async {
    final db = await getDataDb();
    final rows = await db.query(
      'reading_list_items',
      where: 'list_id = ?',
      whereArgs: [listId],
      orderBy: 'added_at DESC',
    );
    return rows.map((m) => ReadingListItem.fromMap(m)).toList();
  }

  static Future<Set<String>> getReadingListIdsForLink(String link) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    final rows = await db.query(
      'reading_list_items',
      columns: ['list_id'],
      where: 'link = ? OR link = ?',
      whereArgs: [norm, '/$norm'],
    );
    return rows.map((r) => (r['list_id'] ?? '').toString()).toSet();
  }

  static Future<void> addItemToReadingList({
    required String listId,
    required String link,
    required String title,
  }) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.insert(
        'reading_list_items',
        {
          'list_id': listId,
          'link': norm,
          'title': title,
          'added_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.update(
        'reading_lists',
        {'updated_at': now},
        where: 'id = ?',
        whereArgs: [listId],
      );
    });
  }

  static Future<void> removeItemFromReadingList(
    String listId,
    String link,
  ) async {
    final db = await getDataDb();
    final norm = _normLink(link);
    await db.delete(
      'reading_list_items',
      where: 'list_id = ? AND (link = ? OR link = ?)',
      whereArgs: [listId, norm, '/$norm'],
    );
  }

  // ── 每日阅读统计 ──

  static Future<void> recordReadingTime({
    required int addSeconds,
    int addArticles = 0,
    DateTime? date,
  }) async {
    if (addSeconds <= 0 && addArticles <= 0) return;
    final db = await getDataDb();
    final key = ReadingStatDay.formatDayKey(date ?? DateTime.now());
    await db.rawInsert('''
      INSERT INTO reading_stats (day_key, seconds, articles_count)
      VALUES (?, ?, ?)
      ON CONFLICT(day_key) DO UPDATE SET
        seconds = seconds + excluded.seconds,
        articles_count = articles_count + excluded.articles_count
    ''', [key, addSeconds, addArticles]);
  }

  static Future<List<ReadingStatDay>> getAllReadingStats() async {
    final db = await getDataDb();
    final rows = await db.query('reading_stats', orderBy: 'day_key ASC');
    return rows.map((m) => ReadingStatDay.fromMap(m)).toList();
  }

  static Future<int> getTotalReadingSeconds() async {
    final db = await getDataDb();
    final r = await db.rawQuery(
      'SELECT COALESCE(SUM(seconds), 0) as s FROM reading_stats',
    );
    return (r.first['s'] ?? 0) as int;
  }

  /// 计算当前连续阅读天数（今天或昨天起算）
  static Future<int> getReadingStreakDays() async {
    final stats = await getAllReadingStats();
    final activeDays = <String>{
      for (final s in stats)
        if (s.seconds >= 10 || s.articlesCount > 0) s.dayKey,
    };
    if (activeDays.isEmpty) return 0;
    var cursor = DateTime.now();
    if (!activeDays.contains(ReadingStatDay.formatDayKey(cursor))) {
      cursor = cursor.subtract(const Duration(days: 1));
      if (!activeDays.contains(ReadingStatDay.formatDayKey(cursor))) {
        return 0;
      }
    }
    int streak = 0;
    while (activeDays.contains(ReadingStatDay.formatDayKey(cursor))) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  /// 查找相邻 SCP 条目（按编号 ±1，支持 scp-173 / scp-cn-100 等格式）
  static Future<({ScpItemModel? prev, ScpItemModel? next})> getAdjacentScp(
    String link,
  ) async {
    final slug = _normLink(link);
    final m = RegExp(r'^(scp-(?:[a-z]{2,3}-)?)(\d+)$', caseSensitive: false)
        .firstMatch(slug);
    if (m == null) return (prev: null, next: null);
    final prefix = m.group(1)!.toLowerCase();
    final numStr = m.group(2)!;
    final numVal = int.tryParse(numStr);
    if (numVal == null) return (prev: null, next: null);
    final padWidth = numStr.length >= 3 ? numStr.length : 3;

    Future<ScpItemModel?> lookup(int n) async {
      if (n < 1) return null;
      final formatted = n.toString().padLeft(padWidth, '0');
      final candidate = '/$prefix$formatted';
      final found = await getScpByLink(candidate);
      if (found != null) return found;
      return ScpItemModel(
        link: candidate,
        title: '$prefix$formatted'.toUpperCase(),
        scpType: 1,
      );
    }

    final prev = await lookup(numVal - 1);
    final next = await lookup(numVal + 1);
    return (prev: prev, next: next);
  }

  static Future<void> close() async {
    await _catalogDb?.close();
    await _dataDb?.close();
    _catalogDb = null;
    _dataDb = null;
    _typeListCache.clear();
  }
}
