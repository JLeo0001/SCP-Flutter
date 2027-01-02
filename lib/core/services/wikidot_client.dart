import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'native_reader_bridge.dart';
import 'preference_service.dart';
import '../constants.dart';

/// 单个在线数据源节点定义
@immutable
class WikidotMirrorEndpoint {
  final String domain;
  final String label;
  final bool isPrimary;

  const WikidotMirrorEndpoint({
    required this.domain,
    required this.label,
    this.isPrimary = false,
  });

  String get baseUrl => 'https://$domain';
}

/// 单个数据源节点的实时健康与测速状态
@immutable
class WikidotMirrorStatus {
  final WikidotMirrorEndpoint endpoint;
  final int? latencyMs;
  final bool? reachable;
  final int consecutiveFailures;
  final DateTime? lastCheckedAt;
  final DateTime? cooldownUntil;

  const WikidotMirrorStatus({
    required this.endpoint,
    this.latencyMs,
    this.reachable,
    this.consecutiveFailures = 0,
    this.lastCheckedAt,
    this.cooldownUntil,
  });

  bool get isInCooldown =>
      cooldownUntil != null && DateTime.now().isBefore(cooldownUntil!);

  WikidotMirrorStatus copyWith({
    int? latencyMs,
    bool clearLatency = false,
    bool? reachable,
    int? consecutiveFailures,
    DateTime? lastCheckedAt,
    DateTime? cooldownUntil,
    bool clearCooldown = false,
  }) {
    return WikidotMirrorStatus(
      endpoint: endpoint,
      latencyMs: clearLatency ? null : (latencyMs ?? this.latencyMs),
      reachable: reachable ?? this.reachable,
      consecutiveFailures: consecutiveFailures ?? this.consecutiveFailures,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      cooldownUntil:
          clearCooldown ? null : (cooldownUntil ?? this.cooldownUntil),
    );
  }
}

/// 在线数据源池快照（用于 UI 展示与后台状态订阅）
@immutable
class WikidotSourceSnapshot {
  final String activeDomain;
  final bool probing;
  final DateTime? lastProbeAt;
  final List<WikidotMirrorStatus> statuses;

  const WikidotSourceSnapshot({
    required this.activeDomain,
    required this.probing,
    required this.lastProbeAt,
    required this.statuses,
  });

  String get activeBaseUrl => 'https://$activeDomain';

  WikidotMirrorStatus? get activeStatus {
    for (final s in statuses) {
      if (s.endpoint.domain == activeDomain) return s;
    }
    return null;
  }
}

/// Wikidot 直连客户端 — 纯 Dart，支持多数据源后台自动测速与故障无缝切换
///
/// 数据源池：
/// - 主站: scp-wiki-cn.wikidot.com
/// - 备用源 1: scp-wiki-cn.wikidot.mer.run
/// - 备用源 2: scpcn.backroomswiki.cn
///
/// 调度策略：
/// - 启动后后台并发测速，按可达性与延迟自动切换至最快数据源
/// - 定时后台复测（默认 10 分钟），网络环境切换（Wi-Fi/5G/代理）后自动适应
/// - 单次请求按健康度与延迟排序依次尝试，失败立即零延迟切换至下一备用源
class WikidotClient {
  static final WikidotClient instance = WikidotClient._();

  static const List<WikidotMirrorEndpoint> endpoints = [
    WikidotMirrorEndpoint(
      domain: SCPConstants.scpPrimaryDomain,
      label: '官方主站',
      isPrimary: true,
    ),
    WikidotMirrorEndpoint(
      domain: 'scp-wiki-cn.wikidot.mer.run',
      label: '备用镜像 1',
    ),
    WikidotMirrorEndpoint(
      domain: 'scpcn.backroomswiki.cn',
      label: '备用镜像 2',
    ),
  ];

  /// 后台复测周期
  static const Duration _defaultProbeInterval = Duration(minutes: 10);

  /// 测速切换滞回阈值（毫秒）：速度差距极小时保持当前源，避免频繁抖动切换
  static const int _switchHysteresisMs = 100;

  final http.Client _client = http.Client();
  final Map<String, DateTime> _lastRequestByDomain = {};
  final Map<String, WikidotMirrorStatus> _statuses = {
    for (final e in endpoints) e.domain: WikidotMirrorStatus(endpoint: e),
  };
  final _random = Random();

  String _activeDomain = SCPConstants.scpPrimaryDomain;
  bool _probing = false;
  DateTime? _lastProbeAt;
  Timer? _probeTimer;
  Future<WikidotSourceSnapshot>? _inflightProbe;
  HomeAnnouncement? _cachedAnnouncement;

  late final ValueNotifier<WikidotSourceSnapshot> sourceNotifier =
      ValueNotifier<WikidotSourceSnapshot>(_buildSnapshot());

  WikidotClient._();

  /// 当前优先使用的域名
  String get activeDomain => _activeDomain;

  /// 当前优先使用的完整源地址（含 https://）
  String get activeBaseUrl => 'https://$_activeDomain';

  /// 当前所有数据源的实时状态快照
  WikidotSourceSnapshot get sourceSnapshot => sourceNotifier.value;

  WikidotSourceSnapshot _buildSnapshot() {
    return WikidotSourceSnapshot(
      activeDomain: _activeDomain,
      probing: _probing,
      lastProbeAt: _lastProbeAt,
      statuses: [
        for (final e in endpoints) _statuses[e.domain]!,
      ],
    );
  }

  void _emitSnapshot() {
    sourceNotifier.value = _buildSnapshot();
  }

  // ── 后台自动测速与择优切换 ──

  /// 启动后台自动测速（幂等，重复调用不会创建多个定时器）
  void startAutoProbe({Duration interval = _defaultProbeInterval}) {
    if (_probeTimer == null) {
      unawaited(probeAllMirrors());
      _probeTimer = Timer.periodic(interval, (_) {
        unawaited(probeAllMirrors());
      });
    }
  }

  /// 停止后台定时测速
  void stopAutoProbe() {
    _probeTimer?.cancel();
    _probeTimer = null;
  }

  /// 并发探测所有数据源的真实可达性与响应延迟，并自动切换至最优数据源
  Future<WikidotSourceSnapshot> probeAllMirrors({bool force = false}) {
    if (_inflightProbe != null) return _inflightProbe!;
    if (!force &&
        _lastProbeAt != null &&
        DateTime.now().difference(_lastProbeAt!) < const Duration(seconds: 20)) {
      return Future.value(sourceSnapshot);
    }

    final future = _runProbeAll();
    _inflightProbe = future;
    return future.whenComplete(() {
      if (identical(_inflightProbe, future)) {
        _inflightProbe = null;
      }
    });
  }

  Future<WikidotSourceSnapshot> _runProbeAll() async {
    _probing = true;
    _emitSnapshot();
    try {
      await Future.wait<void>(
        endpoints.map(_probeSingleEndpoint),
      );
      _lastProbeAt = DateTime.now();
      _selectBestActiveDomain();
    } finally {
      _probing = false;
      _emitSnapshot();
    }
    return sourceSnapshot;
  }

  Future<void> _probeSingleEndpoint(WikidotMirrorEndpoint ep) async {
    final sw = Stopwatch()..start();
    // 探测站内轻量页面，同时校验真实 HTML 内容（过滤 Cloudflare 质询页与空响应）
    final ok = await _tryFetch(
      'https://${ep.domain}/',
      _headers,
      6,
    );
    sw.stop();
    final now = DateTime.now();
    final prev = _statuses[ep.domain]!;

    if (ok != null) {
      _statuses[ep.domain] = prev.copyWith(
        latencyMs: sw.elapsedMilliseconds.clamp(1, 60000),
        reachable: true,
        consecutiveFailures: 0,
        lastCheckedAt: now,
        clearCooldown: true,
      );
    } else {
      final fails = prev.consecutiveFailures + 1;
      _statuses[ep.domain] = prev.copyWith(
        clearLatency: true,
        reachable: false,
        consecutiveFailures: fails,
        lastCheckedAt: now,
        cooldownUntil: now.add(_cooldownForFailures(fails)),
      );
    }
  }

  /// 根据最近测速与健康状态选出最优数据源
  void _selectBestActiveDomain() {
    final healthy = endpoints
        .map((e) => _statuses[e.domain]!)
        .where((s) => s.reachable == true && !s.isInCooldown && s.latencyMs != null)
        .toList();

    if (healthy.isEmpty) return;

    healthy.sort((a, b) {
      final cmp = (a.latencyMs ?? 99999).compareTo(b.latencyMs ?? 99999);
      if (cmp != 0) return cmp;
      if (a.endpoint.isPrimary) return -1;
      if (b.endpoint.isPrimary) return 1;
      return 0;
    });

    final fastest = healthy.first;
    final current = _statuses[_activeDomain];
    final currentHealthy = current != null &&
        current.reachable == true &&
        !current.isInCooldown &&
        current.latencyMs != null;

    if (!currentHealthy) {
      _activeDomain = fastest.endpoint.domain;
      return;
    }

    // 当前源健康时，仅当更优源快出滞回阈值以上才切换，避免延迟相近时来回抖动
    if (fastest.endpoint.domain != _activeDomain &&
        (fastest.latencyMs! + _switchHysteresisMs) < current.latencyMs!) {
      _activeDomain = fastest.endpoint.domain;
    }
  }

  Duration _cooldownForFailures(int fails) {
    if (fails <= 1) return const Duration(seconds: 30);
    if (fails == 2) return const Duration(minutes: 2);
    return const Duration(minutes: 5);
  }

  /// 按当前健康度与延迟生成本次请求的候选域名列表
  List<String> _orderedCandidates() {
    final list = List<WikidotMirrorStatus>.from(
      endpoints.map((e) => _statuses[e.domain]!),
    );

    int rank(WikidotMirrorStatus s) {
      final isActive = s.endpoint.domain == _activeDomain;
      if (isActive && !s.isInCooldown && s.reachable != false) return 0;
      if (!s.isInCooldown && s.reachable == true) return 1;
      if (!s.isInCooldown && s.reachable == null) return 2;
      if (isActive) return 3;
      return 4;
    }

    list.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      final la = a.latencyMs ?? 1500;
      final lb = b.latencyMs ?? 1500;
      final cmp = la.compareTo(lb);
      if (cmp != 0) return cmp;
      if (a.endpoint.isPrimary) return -1;
      if (b.endpoint.isPrimary) return 1;
      return 0;
    });

    return list.map((s) => s.endpoint.domain).toList(growable: false);
  }

  void _recordRequestSuccess(String domain, int elapsedMs) {
    final now = DateTime.now();
    final prev = _statuses[domain]!;
    final smoothed = prev.latencyMs == null
        ? elapsedMs
        : (prev.latencyMs! * 0.6 + elapsedMs * 0.4).round();
    _statuses[domain] = prev.copyWith(
      latencyMs: smoothed.clamp(1, 60000),
      reachable: true,
      consecutiveFailures: 0,
      lastCheckedAt: now,
      clearCooldown: true,
    );

    // 若之前选中的源失败了，或当前源明显更快，立即自动切到该可用源
    final activeStatus = _statuses[_activeDomain];
    final activeUnhealthy = activeStatus == null ||
        activeStatus.reachable == false ||
        activeStatus.isInCooldown;
    if (domain != _activeDomain &&
        (activeUnhealthy ||
            (activeStatus.latencyMs != null &&
                smoothed + _switchHysteresisMs < activeStatus.latencyMs!))) {
      _activeDomain = domain;
    }
    _emitSnapshot();
  }

  void _recordRequestFailure(String domain) {
    final now = DateTime.now();
    final prev = _statuses[domain]!;
    final fails = prev.consecutiveFailures + 1;
    _statuses[domain] = prev.copyWith(
      reachable: false,
      consecutiveFailures: fails,
      lastCheckedAt: now,
      cooldownUntil: now.add(_cooldownForFailures(fails)),
    );
    _selectBestActiveDomain();
    _emitSnapshot();
  }

  // ── 按域名独立限频（故障切换到备用源时零等待） ──
  Future<void> _rateLimitForDomain(String domain) async {
    final minIntervalMs =
        domain == SCPConstants.scpPrimaryDomain ? 1200 : 600;
    final last = _lastRequestByDomain[domain];
    if (last != null) {
      final diff = DateTime.now().difference(last).inMilliseconds;
      if (diff < minIntervalMs) {
        await Future.delayed(Duration(milliseconds: minIntervalMs - diff));
      }
    }
    _lastRequestByDomain[domain] = DateTime.now();
  }

  Map<String, String> get _headers => {
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
        'Accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.5',
        'Accept-Encoding': 'gzip, deflate',
        'Cache-Control': 'no-cache',
        'Pragma': 'no-cache',
      };

  String _pageUrl(String domain, String path) {
    final name = path.startsWith('/') ? path.substring(1) : path;
    return 'https://$domain/$name';
  }

  bool _isChallengePage(String body) {
    if (body.length > 30000) return false;
    return body.contains('Just a moment...') ||
        body.contains('cf-browser-verification') ||
        body.contains('Attention Required! | Cloudflare') ||
        body.contains('challenge-platform');
  }

  // ═════════════════════════════════════════════════════════
  //  核心获取方法（多源自动测速择优 + 实时故障切换）
  // ═════════════════════════════════════════════════════════

  /// 获取页面 HTML — 优先走当前最快数据源，异常时自动无缝切换至备用地址
  Future<String> fetchRawPage(String path) async {
    // 超过复测周期时在后台静默刷新各节点延迟，不阻塞本次加载
    if (_lastProbeAt == null ||
        DateTime.now().difference(_lastProbeAt!) >= _defaultProbeInterval) {
      unawaited(probeAllMirrors());
    }

    final candidates = _orderedCandidates();
    for (int i = 0; i < candidates.length; i++) {
      final domain = candidates[i];
      await _rateLimitForDomain(domain);
      final url = _pageUrl(domain, path);
      final timeoutSec = i < candidates.length - 1 ? 10 : 15;
      final sw = Stopwatch()..start();
      final result = await _tryFetch(url, _headers, timeoutSec);
      sw.stop();

      if (result != null) {
        _recordRequestSuccess(domain, sw.elapsedMilliseconds);
        return result;
      }
      _recordRequestFailure(domain);
    }

    throw Exception('主站与所有备用镜像均无法连接，请检查网络: $path');
  }

  /// 尝试一次 HTTP GET
  ///
  /// 返回 null 表示失败。校验逻辑：
  /// 1. statusCode == 200
  /// 2. body 包含 <html> / <rss> 或有效正文，且非 Cloudflare 拦截质询页
  Future<String?> _tryFetch(
      String url, Map<String, String> headers, int timeoutSec) async {
    try {
      final resp = await _client
          .get(Uri.parse(url), headers: headers)
          .timeout(Duration(seconds: timeoutSec));
      if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
        // Wikidot 返回 UTF-8 但可能不指定 charset，显式解码避免 Latin-1 乱码
        final decoded = utf8.decode(resp.bodyBytes, allowMalformed: true);
        if (_isChallengePage(decoded)) return null;
        if (decoded.contains('<html') ||
            decoded.contains('<rss') ||
            decoded.length > 100) {
          return decoded;
        }
      }
    } catch (_) {
      // 网络不可达、超时、DNS 解析失败等
    }
    return null;
  }

  // ═════════════════════════════════════════════════════════
  //  最近更新
  // ═════════════════════════════════════════════════════════

  /// 获取最近更新页面列表
  ///
  /// 来源：RSS Feed → 系列页 → list-all-pages（均为Wikidot直连）
  Future<List<WikidotPageInfo>> getRecentChanges({int limit = 20}) async {
    // 1. RSS Feed（最新页面变更）
    try {
      final rssXml = await fetchRawPage('feed/site-changes.xml');
      final results = _parseRecentFromRss(rssXml, limit);
      if (results.isNotEmpty) return results;
    } catch (_) {}

    // 2. 系列页（SCP 条目按评分排序）
    try {
      final results = await _fetchFromSeriesPages(limit);
      if (results.isNotEmpty) return results;
    } catch (_) {}

    // 3. list-all-pages
    try {
      final html = await fetchRawPage('system:list-all-pages');
      final results = _parsePageLinks(html, limit);
      if (results.isNotEmpty) return results;
    } catch (_) {}

    return [];
  }

  /// 从系列页获取最新条目
  Future<List<WikidotPageInfo>> _fetchFromSeriesPages(int limit) async {
    // 从最新的系列页获取条目（scp-series-8 是 7000-7999，最新加入的在末尾）
    final results = <WikidotPageInfo>[];
    final seriesPages = ['scp-series-8', 'scp-series-cn-2'];
    final seen = <String>{};

    for (final series in seriesPages) {
      try {
        final html = await fetchRawPage(series);
        final doc = html_parser.parse(html);
        for (final item in doc.querySelectorAll('.list-pages-item a')) {
          final href = item.attributes['href'] ?? '';
          final title = item.text.trim();
          if (!href.startsWith('/') || href.length <= 1) continue;
          final name = href.substring(1);
          if (name.startsWith('fragment:') || name.startsWith('system:')) continue;
          if (seen.add(name)) {
            results.add(WikidotPageInfo(fullname: name, title: title));
          }
        }
      } catch (_) {}
    }
    // 倒序返回（最新添加的在后面）
    return results.reversed.take(limit).toList();
  }

  /// 从 RSS XML 中解析最近变更页面
  List<WikidotPageInfo> _parseRecentFromRss(String xml, int limit) {
    final results = <WikidotPageInfo>[];
    try {
      final doc = html_parser.parse(xml);
      // RSS item 为 <item><title>...</title><link>http://...</link>...
      for (final item in doc.querySelectorAll('item')) {
        final titleEl = item.querySelector('title');
        final linkEl = item.querySelector('link');
        if (titleEl == null || linkEl == null) continue;

        final titleText = titleEl.text.trim();
        final linkUrl = linkEl.text.trim();

        // 从链接提取页面名：http://scp-wiki-cn.wikidot.com/scp-xx → scp-xx
        final uri = Uri.tryParse(linkUrl);
        if (uri == null || uri.path.isEmpty) continue;
        final pageName = uri.path.startsWith('/')
            ? uri.path.substring(1)
            : uri.path;
        if (pageName.isEmpty) continue;

        // 过滤 fragment/user 等非正文页面
        if (pageName.startsWith('fragment:') ||
            pageName.startsWith('user:') ||
            pageName.startsWith('_') ||
            pageName.startsWith('admin') ||
            pageName.startsWith('system:')) continue;

        // 从标题提取名称（去除引号和变更类型）
        // 格式: "SCP-7826" - 新页面
        final cleanTitle = titleText
            .replaceAll('&quot;', '')
            .replaceAll('"', '')
            .replaceAll('&amp;', '&')
            .trim();
        // 去掉尾部的 " - 新页面" 或 " - 源代码变更" 等
        final dashIdx = cleanTitle.lastIndexOf(' - ');
        final displayTitle =
            dashIdx > 0 ? cleanTitle.substring(0, dashIdx).trim() : cleanTitle;

        if (displayTitle.isEmpty) continue;

        // 去重
        if (!results.any((r) => r.fullname == pageName)) {
          results.add(WikidotPageInfo(fullname: pageName, title: displayTitle));
          if (results.length >= limit) break;
        }
      }
    } catch (_) {}
    return results;
  }

  /// 从页面中提取所有链接（常见的系统页面格式）
  List<WikidotPageInfo> _parsePageLinks(String html, int limit) {
    final results = <WikidotPageInfo>[];
    try {
      final doc = html_parser.parse(html);
      for (final a in doc.querySelectorAll('a')) {
        final href = a.attributes['href'] ?? '';
        if (_isValidPageLink(href) &&
            !results.any((r) => r.fullname == href.substring(1))) {
          results.add(WikidotPageInfo(
            fullname: href.substring(1),
            title: a.text.trim(),
          ));
          if (results.length >= limit) break;
        }
      }
    } catch (_) {}
    return results;
  }

  bool _isValidPageLink(String href) {
    return href.length > 1 &&
        href.startsWith('/') &&
        !href.startsWith('/system:') &&
        !href.startsWith('/admin') &&
        !href.startsWith('/search') &&
        !href.startsWith('/template') &&
        !href.startsWith('/nav:') &&
        !href.startsWith('/_') &&
        !href.contains(':') && // 排除组件页/模块页
        href != '/';
  }

  // ═════════════════════════════════════════════════════════
  //  搜索 — 本地目录已实现，Wikidot 搜索需 POST 不支持
  // ═════════════════════════════════════════════════════════

  /// 注意：Wikidot 站内搜索需要 POST 请求 + wikidot_token7
  /// 从 Flutter 端直接调用过于复杂，建议使用 DatabaseHelper.searchScpByTitle
  /// 此方法保留接口但返回空列表
  Future<List<WikidotPageInfo>> search(String query, {int limit = 30}) async {
    return [];
  }

  // ═════════════════════════════════════════════════════════
  //  随机页面 — 从本地数据库取更可靠
  // ═════════════════════════════════════════════════════════

  /// 获取随机页面
  ///
  /// 注意：Wikidot 的 random:random-scp 使用 JavaScript 重定向
  /// HTTP 客户端无法跟随，改用 ListPages 随机排序方案
  Future<WikidotPageInfo> getRandomPage() async {
    try {
      final pages = await _tryFetchRandomFromListPages();
      if (pages.isNotEmpty) return pages[_random.nextInt(pages.length)];
    } catch (_) {}

    throw Exception('获取随机页面失败');
  }

  Future<List<WikidotPageInfo>> _tryFetchRandomFromListPages() async {
    // 方案1: 从 list-all-pages 随机抽样
    try {
      final html = await fetchRawPage('system:list-all-pages');
      final all = _parsePageLinks(html, 200);
      if (all.length > 10) return all;
    } catch (_) {}
    return [];
  }

  // ═════════════════════════════════════════════════════════
  //  最新原创 & 最新翻译
  // ═════════════════════════════════════════════════════════

  /// 最新原创: /most-recently-created-cn/p/{page}
  Future<List<WikidotPageInfo>> fetchLatestOriginal({int page = 1, int limit = 30}) async {
    try {
      final html = await fetchRawPage('most-recently-created-cn/p/$page');
      return _parseTablePage(html, limit);
    } catch (_) {
      return [];
    }
  }

  /// 最新翻译: /most-recently-created-translated/p/{page}
  Future<List<WikidotPageInfo>> fetchLatestTranslated({int page = 1, int limit = 30}) async {
    try {
      final html = await fetchRawPage('most-recently-created-translated/p/$page');
      return _parseTablePage(html, limit);
    } catch (_) {
      return [];
    }
  }

  /// 通用表格解析: <tr><td><a href="/xxx">Title</a></td>...</tr>
  List<WikidotPageInfo> _parseTablePage(String html, int limit) {
    final results = <WikidotPageInfo>[];
    try {
      final doc = html_parser.parse(html);
      for (final row in doc.querySelectorAll('tr')) {
        final linkEl = row.querySelector('a');
        if (linkEl == null) continue;
        final href = linkEl.attributes['href'] ?? '';
        final title = linkEl.text.trim();
        if (!href.startsWith('/') || href.length <= 1) continue;
        final name = href.substring(1);
        if (name.startsWith('fragment:') || name.startsWith('user:') ||
            name.startsWith('adult:') || name.startsWith('_')) continue;
        results.add(WikidotPageInfo(fullname: name, title: title));
        if (results.length >= limit) break;
      }
    } catch (_) {}
    return results;
  }

  /// 获取高分排行页面
  ///
  /// 来源: /top-rated-pages（Wikidot 按评分排序）
  /// 分类: all / scp / tale / wanderers / goiformat
  Future<List<WikidotPageInfo>> fetchTopRated({
    String category = 'scp',
    int page = 1,
    int limit = 30,
  }) async {
    final path = switch (category) {
      'all' => 'top-rated-pages/all_p/$page',
      'scp' => 'top-rated-pages/pagescp_limit/$page/all_range/-/scp_range/others',
      'tale' => 'top-rated-pages/pagetale_limit/$page/all_range/-/tale_range/others',
      'goiformat' => 'top-rated-pages/pagegoiformat_limit/$page/all_range/-/goiformat_range/others',
      'wanderers' => 'top-rated-pages/pagewanderers_limit/$page/all_range/-/wanderers_range/others',
      _ => 'top-rated-pages/all_p/$page',
    };
    try {
      final html = await fetchRawPage(path);
      return _parseTopRated(html, limit);
    } catch (_) {
      return [];
    }
  }

  /// 解析 top-rated-pages 表格
  ///
  /// 表格结构:
  /// <tr>
  ///   <td><a href="/xxx">Title</a></td>
  ///   <td style="text-align:center;">RATING</td>
  ///   <td style="text-align:center;">COMMENTS</td>
  /// </tr>
  List<WikidotPageInfo> _parseTopRated(String html, int limit) {
    final results = <WikidotPageInfo>[];
    try {
      final doc = html_parser.parse(html);

      // 找所有行
      final rows = doc.querySelectorAll('tr');
      for (final row in rows) {
        final cells = row.querySelectorAll('td');
        if (cells.length < 2) continue;

        // 第一列: 链接
        final linkEl = cells[0].querySelector('a');
        if (linkEl == null) continue;
        final href = linkEl.attributes['href'] ?? '';
        final title = linkEl.text.trim();
        if (!href.startsWith('/') || href.length <= 1) continue;
        final name = href.substring(1);

        // 跳过 fragment / user / adult 等
        if (name.startsWith('fragment:') ||
            name.startsWith('user:') ||
            name.startsWith('adult:') ||
            name.startsWith('_')) continue;

        // 第二列: 评分（纯数字）
        final ratingText = cells[1].text.trim();
        final rating = double.tryParse(ratingText);

        results.add(WikidotPageInfo(
          fullname: name,
          title: title,
          rating: rating?.toString(),
        ));

        if (results.length >= limit) break;
      }
    } catch (_) {}
    return results;
  }

  // ═════════════════════════════════════════════════════════
  //  标签相关
  // ═════════════════════════════════════════════════════════

  Future<List<WikidotPageInfo>> getPagesByTag(String tag,
      {int limit = 50}) async {
    try {
      final html =
          await fetchRawPage('system:page-tags/tag/$tag');
      final results = _parsePageLinks(html, limit);
      if (results.isNotEmpty) return results;
    } catch (_) {}
    return [];
  }

  // ═════════════════════════════════════════════════════════
  //  HTML 解析工具
  // ═════════════════════════════════════════════════════════

  String extractContent(String html) {
    try {
      final doc = html_parser.parse(html);
      return doc.getElementById('page-content')?.innerHtml ??
          doc.body?.innerHtml ??
          html;
    } catch (_) {
      return html;
    }
  }

  List<String> extractTags(String html) {
    try {
      final doc = html_parser.parse(html);
      final tagsEl = doc.getElementById('page-tags');
      if (tagsEl != null) {
        return tagsEl
            .querySelectorAll('.wiki-tag')
            .map((e) => e.text.trim())
            .where((t) => t.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return [];
  }

  String extractTitle(String html) {
    try {
      final doc = html_parser.parse(html);
      return doc.querySelector('title')?.text.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  void dispose() => _client.close();

  // ═════════════════════════════════════════════════════════
  //  首页站点公告（走同一套多源测速与故障切换体系）
  // ═════════════════════════════════════════════════════════

  /// 获取 SCP-CN 首页活动公告与横幅（排除顶部固定安全提示，截止到「想要发布新作品」）
  Future<HomeAnnouncement?> fetchHomeAnnouncement({
    bool forceRefresh = false,
  }) async {
    final cached = _cachedAnnouncement;
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.fetchedAt) <
            const Duration(minutes: 15)) {
      return cached;
    }

    final html = await fetchRawPage('/');
    final doc = html_parser.parse(html);
    final pageContent = doc.querySelector('#page-content');
    if (pageContent == null) return null;

    final paragraphs = <List<AnnouncementSpan>>[];
    final banners = <AnnouncementBanner>[];

    for (final child in pageContent.children) {
      final text = child.text.replaceAll(RegExp(r'\s+'), ' ').trim();

      // 到达「想要发布新作品？」折叠块或最近更新区后停止
      if (child.querySelector('.collapsible-block') != null ||
          text.contains('想要发布新作品') ||
          text.contains('最近新增')) {
        break;
      }

      // 跳过顶部的「高度机密」警告、空容器及固定的 HTTPS / 站内私信安全提示
      if (text.contains('高度机密') ||
          text.contains('严禁未经授权') ||
          text.contains('Wikidot所有站点均已启用https链接') ||
          text.contains('请不要点击任何来自你不认识的站内私信')) {
        continue;
      }

      // 提取活动横幅图片（排除隐藏 0px 图标与头像）
      for (final img in child.querySelectorAll('img')) {
        final rawSrc = (img.attributes['src'] ?? '').trim();
        if (rawSrc.isEmpty) continue;
        final lowerSrc = rawSrc.toLowerCase();
        if (lowerSrc.contains('avatar.php') ||
            lowerSrc.contains('userkarma.php') ||
            lowerSrc.contains('logo_250.png') ||
            img.attributes['width'] == '0' ||
            img.attributes['height'] == '0') {
          continue;
        }
        final imageUrl = _normalizeExternalOrMirrorUrl(rawSrc);
        String? bannerLink;
        dom.Element? cur = img.parent;
        while (cur != null && cur != child.parent) {
          if (cur.localName == 'a') {
            bannerLink = _normalizeAnnouncementLink(cur.attributes['href']);
            break;
          }
          cur = cur.parent;
        }
        final alt = (img.attributes['alt'] ?? '').trim();
        banners.add(AnnouncementBanner(
          imageUrl: imageUrl,
          link: bannerLink,
          alt: alt,
        ));
      }

      // 提取公告正文段落（保留内联链接与用户名）
      final pNodes = child.querySelectorAll('p');
      if (pNodes.isNotEmpty) {
        for (final p in pNodes) {
          final spans = _extractAnnouncementSpans(p);
          if (spans.isNotEmpty) paragraphs.add(spans);
        }
      } else if (text.isNotEmpty) {
        final spans = _extractAnnouncementSpans(child);
        if (spans.isNotEmpty) paragraphs.add(spans);
      }
    }

    final result = HomeAnnouncement(
      paragraphs: paragraphs,
      banners: banners,
      sourceDomain: activeDomain,
      fetchedAt: DateTime.now(),
    );
    if (!result.isEmpty) {
      _cachedAnnouncement = result;
    }
    return result;
  }

  List<AnnouncementSpan> _extractAnnouncementSpans(dom.Element root) {
    final spans = <AnnouncementSpan>[];

    void walk(dom.Node node, {String? link, bool bold = false}) {
      if (node is dom.Text) {
        final cleaned = node.text.replaceAll(RegExp(r'\s+'), ' ');
        if (cleaned.trim().isEmpty && spans.isEmpty) return;
        if (cleaned.isNotEmpty) {
          spans.add(AnnouncementSpan(text: cleaned, link: link, bold: bold));
        }
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName?.toLowerCase() ?? '';
      if (tag == 'img' || tag == 'script' || tag == 'style') return;
      if (tag == 'br') {
        spans.add(const AnnouncementSpan(text: '\n'));
        return;
      }
      // Wikidot printuser 包含头像链接 + 用户名链接，仅保留一次干净用户名
      if (tag == 'span' && node.classes.contains('printuser')) {
        final userName = node.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (userName.isNotEmpty) {
          spans.add(AnnouncementSpan(text: userName, isUser: true));
        }
        return;
      }
      final nextBold = bold || tag == 'strong' || tag == 'b';
      String? nextLink = link;
      if (tag == 'a') {
        nextLink = _normalizeAnnouncementLink(node.attributes['href']) ?? link;
      }
      for (final child in node.nodes) {
        walk(child, link: nextLink, bold: nextBold);
      }
    }

    for (final child in root.nodes) {
      walk(child);
    }

    // 清理首尾空白
    while (spans.isNotEmpty && spans.first.text.trim().isEmpty) {
      spans.removeAt(0);
    }
    while (spans.isNotEmpty && spans.last.text.trim().isEmpty) {
      spans.removeLast();
    }
    return spans;
  }


  // ═════════════════════════════════════════════════════════
  //  讨论区评论抓取（仅走官方主站 + Android CookieManager HttpOnly 登录态）
  // ═════════════════════════════════════════════════════════

  static const String _mainSiteOrigin = 'https://scp-wiki-cn.wikidot.com';

  Future<DiscussionFetchResult> fetchDiscussionComments(
    String pagePath, {
    String? knownThreadUrl,
    int page = 1,
  }) async {
    // 1. 合并本地保存的 Cookie 与 Android WebView CookieManager 完整 Cookie（含 HttpOnly WIKIDOT_SESSION_ID）
    final savedCookie = PreferenceService.getCookie().trim();
    final liveWebViewCookie = await NativeReaderBridge.getWebViewCookies(const [
      'https://www.wikidot.com/',
      'http://www.wikidot.com/',
      'https://scp-wiki-cn.wikidot.com/',
      'http://scp-wiki-cn.wikidot.com/',
    ]);
    var cookie = NativeReaderBridge.mergeCookieStrings([
      savedCookie,
      liveWebViewCookie,
    ]);
    if (cookie.isEmpty) {
      return const DiscussionFetchResult(
        status: DiscussionFetchStatus.loginRequired,
      );
    }
    if (liveWebViewCookie.isNotEmpty && cookie != savedCookie) {
      PreferenceService.setCookie(cookie);
    }

    // 确保存在 wikidot_token7（ajax-module-connector.php 双提交校验所需）
    var token7 = _extractCookieValue(cookie, 'wikidot_token7');
    if (token7.isEmpty) {
      token7 = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
      cookie = NativeReaderBridge.mergeCookieStrings([
        cookie,
        'wikidot_token7=$token7',
      ]);
    }

    final authHeaders = <String, String>{
      ..._headers,
      'Cookie': cookie,
      'Referer': '$_mainSiteOrigin/',
      'Origin': _mainSiteOrigin,
    };

    String? threadPath = knownThreadUrl?.trim();
    String? articleAuthor;

    try {
      // 2. 仅通过官方主站获取文档页的 #discuss-button（镜像站无登录态且讨论区链接不可靠）
      if (threadPath == null || threadPath.isEmpty) {
        final cleanPath = pagePath.startsWith('/') ? pagePath : '/$pagePath';
        final pageHtml = await _fetchMainSiteOnly(cleanPath, authHeaders);
        if (pageHtml == null) {
          return const DiscussionFetchResult(
            status: DiscussionFetchStatus.error,
            errorMessage: '讨论区仅支持通过官方主站（scp-wiki-cn.wikidot.com）加载，当前主站连接失败，请检查网络或代理',
          );
        }
        final doc = html_parser.parse(pageHtml);
        final discussBtn = doc.querySelector('#discuss-button, a[href*="/forum/t-"]');
        threadPath = discussBtn?.attributes['href']?.trim();
        final credit = doc.querySelector('#u-credit-view .modalbox, .credit');
        if (credit != null) {
          final m = RegExp(r'作者[：:]\s*([^\n\r<]+)').firstMatch(credit.text);
          if (m != null) articleAuthor = m.group(1)?.trim();
        }
      }

      if (threadPath == null || threadPath.isEmpty || !threadPath.contains('/forum/')) {
        return const DiscussionFetchResult(
          status: DiscussionFetchStatus.noThread,
        );
      }

      final normalizedThread = threadPath.startsWith('http')
          ? Uri.parse(threadPath).path
          : (threadPath.startsWith('/') ? threadPath : '/$threadPath');
      final fullThreadUrl = '$_mainSiteOrigin$normalizedThread';
      final threadIdMatch = RegExp(r'/forum/t-(\d+)').firstMatch(normalizedThread);
      final threadId = threadIdMatch?.group(1) ?? '';

      String? postsHtml;
      bool loggedOut = false;

      // 3. 当指定分页 > 1 或主站页面为动态加载外壳时，直接调用主站 ForumViewThreadPostsModule AJAX 接口
      if (page > 1 && threadId.isNotEmpty) {
        postsHtml = await _fetchForumPostsAjax(
          threadId: threadId,
          pageNo: page,
          token7: token7,
          threadUrl: fullThreadUrl,
          authHeaders: authHeaders,
        );
      }

      if (postsHtml == null) {
        final threadHtml = await _fetchMainSiteOnly(normalizedThread, authHeaders);
        if (threadHtml == null) {
          return DiscussionFetchResult(
            status: DiscussionFetchStatus.error,
            threadUrl: fullThreadUrl,
            errorMessage: '官方主站讨论区加载超时，可点击右上角切换「主站视图」直接浏览',
          );
        }
        final doc = html_parser.parse(threadHtml);
        final hasUser = doc.querySelector('#login-status .printuser') != null;
        final hasSignIn =
            doc.querySelector('#login-status .login-status-sign-in') != null;
        loggedOut = !hasUser && hasSignIn;

        final existingPosts = doc.querySelectorAll(
          '#thread-container-posts .post, .thread-container .post, .post-container > .post',
        );
        if (existingPosts.isNotEmpty) {
          postsHtml = threadHtml;
        } else if (threadId.isNotEmpty) {
          // 主站页面骨架不含帖子时，主动拉取 ForumViewThreadPostsModule
          postsHtml = await _fetchForumPostsAjax(
            threadId: threadId,
            pageNo: page,
            token7: token7,
            threadUrl: fullThreadUrl,
            authHeaders: authHeaders,
          ) ?? threadHtml;
        } else {
          postsHtml = threadHtml;
        }
      }

      final doc = html_parser.parse(postsHtml);
      final postNodes = doc.querySelectorAll(
        '#thread-container-posts .post, .thread-container .post, .post-container > .post, div.post[id^="post-"]',
      );

      if (postNodes.isEmpty && loggedOut) {
        return DiscussionFetchResult(
          status: DiscussionFetchStatus.sessionExpired,
          threadUrl: fullThreadUrl,
        );
      }

      // 解析分页信息（如 "page 1 of 12"）
      var currentPage = page;
      var totalPages = 1;
      final pagerText = doc.querySelector('.pager .pager-no')?.text ?? '';
      final pagerMatch = RegExp(r'page\s+(\d+)\s+of\s+(\d+)', caseSensitive: false)
          .firstMatch(pagerText);
      if (pagerMatch != null) {
        currentPage = int.tryParse(pagerMatch.group(1) ?? '') ?? page;
        totalPages = int.tryParse(pagerMatch.group(2) ?? '') ?? 1;
      }

      final comments = <DiscussionComment>[];
      final seenIds = <String>{};
      String? firstPoster;

      for (final postEl in postNodes) {
        final pid = postEl.id.isNotEmpty ? postEl.id : '${comments.length}';
        if (!seenIds.add(pid)) continue;

        final longEl = postEl.querySelector('.long') ?? postEl;
        final userEl = longEl.querySelector('.info .printuser a:last-child, .info .printuser');
        final username = (userEl?.text ?? '匿名用户').trim();
        firstPoster ??= username;

        final timeEl = longEl.querySelector('.info .odate');
        final time = (timeEl?.text ?? '').trim();
        final titleEl = longEl.querySelector('.head .title');
        final title = (titleEl?.text ?? '').trim();
        final contentEl = longEl.querySelector('.content');
        final content = _extractCleanPostText(contentEl);
        if (content.isEmpty && title.isEmpty) continue;

        var depth = 0;
        var parent = postEl.parent;
        while (parent != null) {
          if (parent.classes.contains('post-container')) depth++;
          parent = parent.parent;
        }
        // 顶层 post-container 计为 0 缩进
        depth = (depth - 1).clamp(0, 3);

        final isAuthor = (articleAuthor != null &&
                articleAuthor.isNotEmpty &&
                username.toLowerCase() == articleAuthor.toLowerCase()) ||
            (comments.isEmpty &&
                page == 1 &&
                (title.contains('作者') ||
                    title.contains('声明') ||
                    content.contains('作者自述') ||
                    content.contains('作者注'))) ||
            (articleAuthor == null &&
                page == 1 &&
                firstPoster == username &&
                comments.isEmpty);

        comments.add(DiscussionComment(
          id: pid,
          username: username,
          time: time,
          title: title,
          content: content,
          depth: depth,
          isAuthor: isAuthor,
        ));
      }

      return DiscussionFetchResult(
        status: DiscussionFetchStatus.ok,
        threadUrl: fullThreadUrl,
        articleAuthor: articleAuthor ?? firstPoster,
        comments: comments,
        currentPage: currentPage,
        totalPages: totalPages,
      );
    } catch (e) {
      return DiscussionFetchResult(
        status: DiscussionFetchStatus.error,
        threadUrl: threadPath != null && threadPath.contains('/forum/')
            ? (threadPath.startsWith('http')
                ? threadPath
                : '$_mainSiteOrigin${threadPath.startsWith('/') ? threadPath : '/$threadPath'}')
            : null,
        errorMessage: '主站讨论区解析异常：$e',
      );
    }
  }

  /// 仅向官方主站发起请求（绝不回退到无登录态的镜像站）
  Future<String?> _fetchMainSiteOnly(
    String path,
    Map<String, String> headers,
  ) async {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    for (final scheme in const ['https', 'http']) {
      await _rateLimitForDomain('scp-wiki-cn.wikidot.com');
      final url = '$scheme://scp-wiki-cn.wikidot.com$cleanPath';
      final html = await _tryFetch(url, headers, 16);
      if (html != null) return html;
    }
    return null;
  }

  /// 调用 Wikidot 主站 ajax-module-connector.php 获取讨论帖分页内容
  Future<String?> _fetchForumPostsAjax({
    required String threadId,
    required int pageNo,
    required String token7,
    required String threadUrl,
    required Map<String, String> authHeaders,
  }) async {
    try {
      await _rateLimitForDomain('scp-wiki-cn.wikidot.com');
      final resp = await _client
          .post(
            Uri.parse('$_mainSiteOrigin/ajax-module-connector.php'),
            headers: {
              ...authHeaders,
              'Referer': threadUrl,
              'X-Requested-With': 'XMLHttpRequest',
              'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
            },
            body: {
              't': threadId,
              'pageNo': '$pageNo',
              'order': '',
              'moduleName': 'forum/ForumViewThreadPostsModule',
              'callbackIndex': '1',
              'wikidot_token7': token7,
            },
          )
          .timeout(const Duration(seconds: 16));
      if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
        final decoded = utf8.decode(resp.bodyBytes, allowMalformed: true);
        final j = jsonDecode(decoded);
        if (j is Map && j['body'] is String && (j['body'] as String).isNotEmpty) {
          return j['body'] as String;
        }
      }
    } catch (_) {}
    return null;
  }

  String _extractCookieValue(String cookieHeader, String key) {
    for (final part in cookieHeader.split(';')) {
      final t = part.trim();
      final eq = t.indexOf('=');
      if (eq > 0 && t.substring(0, eq).trim() == key) {
        return t.substring(eq + 1).trim();
      }
    }
    return '';
  }

  /// 将讨论帖 .content DOM 提取为保留分段换行的清晰文本
  String _extractCleanPostText(dom.Element? contentEl) {
    if (contentEl == null) return '';
    final buf = StringBuffer();
    void walk(dom.Node node) {
      if (node is dom.Text) {
        buf.write(node.text);
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName?.toLowerCase() ?? '';
      if (tag == 'script' || tag == 'style') return;
      if (tag == 'br') {
        buf.write('\n');
        return;
      }
      final isBlock = const {
        'p', 'div', 'blockquote', 'li', 'h1', 'h2', 'h3', 'h4', 'tr', 'hr',
      }.contains(tag);
      if (tag == 'blockquote') buf.write('\n「');
      for (final c in node.nodes) {
        walk(c);
      }
      if (tag == 'blockquote') buf.write('」\n');
      if (isBlock) buf.write('\n');
    }

    walk(contentEl);
    return buf
        .toString()
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  String _normalizeExternalOrMirrorUrl(String raw) {
    if (raw.startsWith('//')) return 'https:$raw';
    if (raw.startsWith('http://')) return 'https://${raw.substring(7)}';
    if (raw.startsWith('/')) return 'https://$activeDomain$raw';
    return raw;
  }

  String? _normalizeAnnouncementLink(String? href) {
    if (href == null) return null;
    final trimmed = href.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('javascript:') ||
        trimmed.startsWith('#')) {
      return null;
    }
    if (trimmed.startsWith('/')) return trimmed;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    for (final ep in endpoints) {
      if (host == ep.domain.toLowerCase()) {
        final path = uri.path.isEmpty ? '/' : uri.path;
        return path.startsWith('/') ? path : '/$path';
      }
    }
    return trimmed;
  }
}

class WikidotPageInfo {
  final String fullname;
  final String title;
  final String? rating;
  String get link => fullname;
  WikidotPageInfo({
    required this.fullname,
    required this.title,
    this.rating,
  });
}

/// 首页公告内联文本片段
@immutable
class AnnouncementSpan {
  final String text;
  final String? link;
  final bool bold;
  final bool isUser;

  const AnnouncementSpan({
    required this.text,
    this.link,
    this.bold = false,
    this.isUser = false,
  });
}

/// 首页公告横幅图片
@immutable
class AnnouncementBanner {
  final String imageUrl;
  final String? link;
  final String alt;

  const AnnouncementBanner({
    required this.imageUrl,
    this.link,
    this.alt = '',
  });
}

/// SCP-CN 首页站点公告数据
@immutable
class HomeAnnouncement {
  final List<List<AnnouncementSpan>> paragraphs;
  final List<AnnouncementBanner> banners;
  final String sourceDomain;
  final DateTime fetchedAt;

  const HomeAnnouncement({
    required this.paragraphs,
    required this.banners,
    required this.sourceDomain,
    required this.fetchedAt,
  });

  bool get isEmpty => paragraphs.isEmpty && banners.isEmpty;
}


enum DiscussionFetchStatus {
  ok,
  loginRequired,
  sessionExpired,
  noThread,
  error,
}

@immutable
class DiscussionComment {
  final String id;
  final String username;
  final String time;
  final String title;
  final String content;
  final int depth;
  final bool isAuthor;

  const DiscussionComment({
    required this.id,
    required this.username,
    required this.time,
    required this.title,
    required this.content,
    this.depth = 0,
    this.isAuthor = false,
  });
}

@immutable
class DiscussionFetchResult {
  final DiscussionFetchStatus status;
  final String? threadUrl;
  final String? articleAuthor;
  final List<DiscussionComment> comments;
  final String? errorMessage;
  final int currentPage;
  final int totalPages;

  const DiscussionFetchResult({
    required this.status,
    this.threadUrl,
    this.articleAuthor,
    this.comments = const [],
    this.errorMessage,
    this.currentPage = 1,
    this.totalPages = 1,
  });
}
