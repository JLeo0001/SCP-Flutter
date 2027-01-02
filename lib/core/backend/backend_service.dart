import 'dart:math';
import '../services/database_helper.dart';
import '../services/offline_content_db.dart';
import '../services/preference_service.dart';
import 'scraper.dart';
import 'backend_types.dart';

/// 嵌入式后端服务 — 统一数据访问层
///
/// 数据流优先级:
///   1. offline_content.db (离线全文库，压缩存储)
///   2. page_cache (运行时逐页缓存)
///   3. Wikidot 直连 (在线回退)
class BackendService {
  static final BackendService instance = BackendService._();
  final BackendScraper _scraper = BackendScraper();
  final _random = Random();
  bool _initialized = false;

  int _syncedCount = 0;
  bool _isSyncing = false;
  DateTime? _lastSync;
  bool _offlineLoaded = false;

  // 首页 Feed 内存缓存（5 分钟 TTL，下拉刷新时强制更新）
  static const Duration _feedCacheTtl = Duration(minutes: 5);
  List<PageRef>? _latestScpCache;
  DateTime? _latestScpAt;
  List<PageRef>? _latestTransCache;
  DateTime? _latestTransAt;

  BackendService._();

  /// 初始化：加载离线库 + 后台同步
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    // 尝试加载离线内容库
    _offlineLoaded = await OfflineContentDb.load();
    _quickSync();
  }

  /// 离线库是否已加载
  bool get isOfflineAvailable => _offlineLoaded && OfflineContentDb.isLoaded;

  /// 手动加载/切换离线库文件
  Future<bool> loadOfflineDb(String filePath) async {
    _offlineLoaded = await OfflineContentDb.loadFromPath(filePath);
    return _offlineLoaded;
  }

  /// 获取离线库统计信息
  Future<Map<String, dynamic>?> getOfflineStats() async {
    if (!isOfflineAvailable) return null;
    final size = await OfflineContentDb.dbFileSize;
    return {
      'totalPages': OfflineContentDb.totalPages,
      'typeCounts': OfflineContentDb.typeCounts,
      'dbPath': OfflineContentDb.dbPath,
      'dbSize': size,
    };
  }

  // ═══════════════════════════════════════════
  //  目录同步
  // ═══════════════════════════════════════════

  /// 快速同步：从最近变更中增量更新目录
  Future<int> _quickSync() async {
    if (_isSyncing) return 0;
    _isSyncing = true;
    try {
      final pages = await _scraper.fetchRecentChanges(limit: 100);
      final added = await _upsertBatch(pages);
      _syncedCount += added;
      _lastSync = DateTime.now();
      return added;
    } catch (_) {
      return 0;
    } finally {
      _isSyncing = false;
    }
  }

  /// 完整同步：从系列页面爬取全部 SCP 目录
  Future<int> syncFullCatalog() async {
    if (_isSyncing) return 0;
    _isSyncing = true;
    try {
      // 1. 从系列页爬取完整列表并批量写入
      final catalog = await _scraper.fetchSeriesCatalog();
      int added = await _upsertBatch(catalog);

      // 2. 再从最近更新补一些
      try {
        final recent = await _scraper.fetchRecentChanges(limit: 100);
        added += await _upsertBatch(recent);
      } catch (_) {}

      _syncedCount += added;
      _lastSync = DateTime.now();
      return added;
    } catch (_) {
      return 0;
    } finally {
      _isSyncing = false;
    }
  }

  /// 批量预处理并写入目录条目（单事务批处理）
  Future<int> _upsertBatch(List<PageRef> pages) async {
    final batch = <Map<String, dynamic>>[];
    for (final page in pages) {
      final link = page.link.startsWith('/') ? page.link.substring(1) : page.link;
      if (link.isEmpty ||
          link.startsWith('fragment:') ||
          link.startsWith('_') ||
          link.startsWith('forum/')) {
        continue;
      }
      int scpType = 1;
      if (link.startsWith('scp-cn-')) {
        scpType = 2;
      } else if (link.contains('-j')) {
        scpType = 3;
      } else if (link.startsWith('tale:')) {
        scpType = 7;
      } else if (link.startsWith('wanderers:')) {
        scpType = 10;
      } else if (link.startsWith('goi:')) {
        scpType = 17;
      }
      batch.add({'fullname': link, 'title': page.title, 'scpType': scpType});
    }
    return DatabaseHelper.upsertCatalogEntries(batch);
  }

  // ═══════════════════════════════════════════
  //  页面内容 — 数据流
  // ═══════════════════════════════════════════

  Future<PageData> getPage(String link) async {
    final name = link.startsWith('/') ? link.substring(1) : link;
    final preferOffline = PreferenceService.getPreferOffline();

    // ═══ 第1层: 离线库（仅开关ON时优先使用）═══
    if (preferOffline && isOfflineAvailable) {
      try {
        final data = await OfflineContentDb.getPageWithInfo(name);
        final html = data?['html'] as String?;
        if (html != null && html.isNotEmpty) {
          return PageData(
            link: name,
            title: data?['title'] as String? ?? '',
            content: html,
            tags: (data?['tags'] as String? ?? '').split(',')
                .where((t) => t.isNotEmpty).toList(),
            html: html,
          );
        }
      } catch (_) {}
    }

    // ═══ 第2层: 运行时缓存 ═══
    try {
      final cached = await DatabaseHelper.getCachedPage(name);
      if (cached != null && cached.detail != null && cached.detail!.isNotEmpty) {
        return PageData(
          link: name, title: '', content: cached.detail!,
          tags: (cached.tags ?? '').split(',').where((t) => t.isNotEmpty).toList(),
          html: cached.detail!,
        );
      }
    } catch (_) {}

    // ═══ 第3层: 在线拉取（有网时走这里）═══
    try {
      final page = await _scraper.fetchPage(name);
      try {
        await DatabaseHelper.cachePage(name, page.content, page.tags.join(','), title: page.title);
      } catch (_) {}
      return page;
    } catch (e) {
      // ═══ 第4层: 网络失败（断网等）→ 离线库兜底 ═══
      // 无论开关 ON/OFF，断网时离线库都是最后可用的数据源
      if (isOfflineAvailable) {
        try {
          final data = await OfflineContentDb.getPageWithInfo(name);
          final html = data?['html'] as String?;
          if (html != null && html.isNotEmpty) {
            return PageData(
              link: name,
              title: data?['title'] as String? ?? '',
              content: html,
              tags: (data?['tags'] as String? ?? '').split(',')
                  .where((t) => t.isNotEmpty).toList(),
              html: html,
            );
          }
        } catch (_) {}
      }
      // 网络不通 & 离线也没有 → 如实报错
      rethrow;
    }
  }

  // ═══════════════════════════════════════════
  //  最近更新（仅 Wikidot 直连，绝不读本地数据库）
  // ═══════════════════════════════════════════

  Future<List<PageRef>> getRecentChanges({int limit = 30}) async {
    return _scraper.fetchRecentChanges(limit: limit);
  }

  // ═══════════════════════════════════════════
  //  高分排行（仅Wikidot直连）
  // ═══════════════════════════════════════════

  Future<List<PageRef>> getTopRated({String category = 'scp', int limit = 30}) async {
    return _scraper.fetchTopRated(category: category, limit: limit);
  }

  Future<List<PageRef>> getLatestScp({int limit = 20, bool forceRefresh = false}) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _latestScpCache != null &&
        _latestScpAt != null &&
        now.difference(_latestScpAt!) < _feedCacheTtl &&
        _latestScpCache!.length >= limit) {
      return _latestScpCache!.take(limit).toList();
    }
    final res = await _scraper.fetchLatestOriginal(limit: limit);
    if (res.isNotEmpty) {
      _latestScpCache = res;
      _latestScpAt = now;
    }
    return res;
  }

  Future<List<PageRef>> getLatestTranslated({int limit = 20, bool forceRefresh = false}) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _latestTransCache != null &&
        _latestTransAt != null &&
        now.difference(_latestTransAt!) < _feedCacheTtl &&
        _latestTransCache!.length >= limit) {
      return _latestTransCache!.take(limit).toList();
    }
    final res = await _scraper.fetchLatestTranslated(limit: limit);
    if (res.isNotEmpty) {
      _latestTransCache = res;
      _latestTransAt = now;
    }
    return res;
  }

  Future<List<PageRef>> getByCategory(String prefix, {int limit = 20}) async {
    final pages = await _scraper.fetchRecentChanges(limit: limit * 2);
    return pages.where((p) => p.link.startsWith(prefix)).take(limit).toList();
  }

  // ═══════════════════════════════════════════
  //  随机
  // ═══════════════════════════════════════════

  Future<PageRef> getRandom() async {
    try {
      final items = await DatabaseHelper.getRandomScp(count: 10);
      if (items.isNotEmpty) {
        final picked = items[_random.nextInt(items.length)];
        return PageRef(link: picked.link, title: picked.title);
      }
    } catch (_) {}
    final catalog = await _scraper.fetchSeriesCatalog();
    if (catalog.isNotEmpty) return catalog[_random.nextInt(catalog.length)];
    throw Exception('无可用数据');
  }

  // ═══════════════════════════════════════════
  //  搜索 & 标签
  // ═══════════════════════════════════════════

  /// 搜索 — 优先使用离线 FTS5 全文搜索
  ///
  /// 返回增强搜索结果 [{link, title, snippet, scp_type}]
  /// 比 PageRef 多带 snippet 和类型信息
  Future<List<Map<String, dynamic>>> search(String keyword, {int limit = 30}) async {
    final preferOffline = PreferenceService.getPreferOffline();

    // 第1层: 离线 FTS5 全文搜索（仅开关开启时）
    if (preferOffline && isOfflineAvailable) {
      try {
        return await OfflineContentDb.fullTextSearch(keyword, limit: limit);
      } catch (_) {}
    }

    // 第2层: 标题 LIKE 搜索
    try {
      final items = await DatabaseHelper.searchScpByTitle(keyword);
      return items.take(limit).map((s) => <String, dynamic>{
        'link': s.link,
        'title': s.title,
        'snippet': '',
        'scp_type': s.scpType,
        '_index': s.index,
      }).toList();
    } catch (_) {
      return [];
    }
  }

  /// 搜索建议（仅标题匹配，速度快）
  Future<List<Map<String, dynamic>>> searchSuggestions(String keyword, {int limit = 10}) async {
    final preferOffline = PreferenceService.getPreferOffline();

    if (preferOffline && isOfflineAvailable) {
      try {
        return await OfflineContentDb.searchTitles(keyword, limit: limit);
      } catch (_) {}
    }
    try {
      final items = await DatabaseHelper.searchScpByTitle(keyword);
      return items.take(limit).map((s) => <String, dynamic>{
        'link': s.link,
        'title': s.title,
      }).toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<PageRef>> getPagesByTag(String tag) async {
    try {
      return await _scraper.fetchPagesByTag(tag);
    } catch (_) {
      return [];
    }
  }

  Future<List<BackendTag>> getAllTags() async {
    return [];
  }

  // ═══════════════════════════════════════════
  //  状态
  // ═══════════════════════════════════════════

  bool get isSyncing => _isSyncing;
  int get syncedCount => _syncedCount;
  DateTime? get lastSync => _lastSync;
}
