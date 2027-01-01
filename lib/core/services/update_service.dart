import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'preference_service.dart';

/// GitHub Release 下载源定义
@immutable
class UpdateDownloadSource {
  final String id;
  final String name;
  final String displayUrl;

  /// 代理前缀（官方直连为空字符串，代理源以 `/` 结尾）
  final String proxyPrefix;

  const UpdateDownloadSource({
    required this.id,
    required this.name,
    required this.displayUrl,
    required this.proxyPrefix,
  });

  /// 将原始 GitHub 下载链接转换为当前下载源链接
  String apply(String rawGithubUrl) {
    if (proxyPrefix.isEmpty) return rawGithubUrl;
    final prefix = proxyPrefix.endsWith('/') ? proxyPrefix : '$proxyPrefix/';
    return '$prefix$rawGithubUrl';
  }
}

/// GitHub Release 正式版信息
@immutable
class ReleaseUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String tagName;
  final String releaseName;
  final String releaseNotes;
  final String htmlUrl;
  final String? downloadUrl;
  final String? assetName;
  final int? assetSizeBytes;
  final DateTime? publishedAt;

  const ReleaseUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releaseName,
    required this.releaseNotes,
    required this.htmlUrl,
    this.downloadUrl,
    this.assetName,
    this.assetSizeBytes,
    this.publishedAt,
  });

  /// 获取经过指定下载源加速后的下载地址（若无附件则跳到 Release 页面）
  String resolvedDownloadUrl(UpdateDownloadSource source) {
    final target = (downloadUrl != null && downloadUrl!.isNotEmpty)
        ? downloadUrl!
        : htmlUrl;
    return source.apply(target);
  }
}

/// 检查更新结果
@immutable
class UpdateCheckResult {
  final bool hasUpdate;
  final String currentVersion;
  final ReleaseUpdateInfo? release;
  final String? error;

  const UpdateCheckResult({
    required this.hasUpdate,
    required this.currentVersion,
    this.release,
    this.error,
  });
}

/// 应用自动/手动检查更新服务 — 比对 GitHub Releases 最新正式版版本号
class UpdateService {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const String repoOwner = 'JLeo0001';
  static const String repoName = 'SCP-Flutter';
  static const String _latestApiUrl =
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';
  static const String _releasesAtomUrl =
      'https://github.com/$repoOwner/$repoName/releases.atom';

  /// 支持用户自主选择的全部下载源
  static const List<UpdateDownloadSource> downloadSources = [
    UpdateDownloadSource(
      id: 'github_direct',
      name: 'GitHub 官方',
      displayUrl: 'github.com',
      proxyPrefix: '',
    ),
    UpdateDownloadSource(
      id: 'gh_proxy_com',
      name: 'GH Proxy',
      displayUrl: 'https://gh-proxy.com/',
      proxyPrefix: 'https://gh-proxy.com/',
    ),
    UpdateDownloadSource(
      id: 'ghproxy_net',
      name: 'GHProxy Net',
      displayUrl: 'https://ghproxy.net/',
      proxyPrefix: 'https://ghproxy.net/',
    ),
    UpdateDownloadSource(
      id: 'ghproxy_homeboyc',
      name: 'Homeboyc 镜像',
      displayUrl: 'https://ghproxy.homeboyc.cn/',
      proxyPrefix: 'https://ghproxy.homeboyc.cn/',
    ),
    UpdateDownloadSource(
      id: 'toolwa_github',
      name: 'Toolwa 加速',
      displayUrl: 'http://toolwa.com/github/',
      proxyPrefix: 'http://toolwa.com/github/',
    ),
    UpdateDownloadSource(
      id: 'github_akams',
      name: 'Akams 镜像',
      displayUrl: 'https://github.akams.cn/',
      proxyPrefix: 'https://github.akams.cn/',
    ),
  ];

  final http.Client _client = http.Client();
  bool _autoCheckedThisSession = false;

  /// 获取当前选中的下载源
  UpdateDownloadSource get selectedSource {
    final savedId = PreferenceService.getUpdateDownloadSource();
    for (final s in downloadSources) {
      if (s.id == savedId) return s;
    }
    return downloadSources.first;
  }

  /// 保存用户选择的下载源
  void selectSource(String sourceId) {
    PreferenceService.setUpdateDownloadSource(sourceId);
  }

  /// 是否已在本会话执行过自动检查
  bool get hasAutoChecked => _autoCheckedThisSession;

  /// 标记本会话已完成自动检查
  void markAutoChecked() => _autoCheckedThisSession = true;

  /// 获取当前安装的版本号（不含 +buildNumber）
  Future<String> getCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return normalizeVersion(info.version);
    } catch (_) {
      return '1.0.0';
    }
  }

  /// 检查 GitHub Releases 最新正式版
  ///
  /// [respectIgnored] 为 true（自动检查）时，若用户已选择忽略该版本则返回无更新。
  Future<UpdateCheckResult> checkForUpdate({bool respectIgnored = false}) async {
    final currentVersion = await getCurrentVersion();

    try {
      final release = await _fetchLatestOfficialRelease(currentVersion);
      if (release == null) {
        return UpdateCheckResult(
          hasUpdate: false,
          currentVersion: currentVersion,
        );
      }

      final isNewer = compareVersions(release.latestVersion, currentVersion) > 0;
      if (!isNewer) {
        return UpdateCheckResult(
          hasUpdate: false,
          currentVersion: currentVersion,
          release: release,
        );
      }

      if (respectIgnored &&
          PreferenceService.getIgnoredUpdateVersion() == release.latestVersion) {
        return UpdateCheckResult(
          hasUpdate: false,
          currentVersion: currentVersion,
          release: release,
        );
      }

      return UpdateCheckResult(
        hasUpdate: true,
        currentVersion: currentVersion,
        release: release,
      );
    } catch (e) {
      return UpdateCheckResult(
        hasUpdate: false,
        currentVersion: currentVersion,
        error: '检查更新失败，请检查网络连接',
      );
    }
  }

  Future<ReleaseUpdateInfo?> _fetchLatestOfficialRelease(
      String currentVersion) async {
    // 1. 优先请求 GitHub Releases API（/releases/latest 仅返回最新正式版）
    final apiRelease = await _tryFetchFromApi(_latestApiUrl, currentVersion);
    if (apiRelease != null) return apiRelease;

    // 2. 若直连 api.github.com 受阻，回退通过用户所选下载源及其他代理读取 Atom Feed
    final proxyCandidates = <UpdateDownloadSource>[
      if (selectedSource.proxyPrefix.isNotEmpty) selectedSource,
      for (final s in downloadSources)
        if (s.proxyPrefix.isNotEmpty && s.id != selectedSource.id) s,
    ];

    for (final proxy in proxyCandidates) {
      final atomRelease = await _tryFetchFromAtom(
        proxy.apply(_releasesAtomUrl),
        currentVersion,
      );
      if (atomRelease != null) return atomRelease;
    }

    // 3. 最后尝试直连 Atom Feed
    final directAtom = await _tryFetchFromAtom(_releasesAtomUrl, currentVersion);
    if (directAtom != null) return directAtom;

    throw Exception('无法访问 GitHub Releases');
  }

  Future<ReleaseUpdateInfo?> _tryFetchFromApi(
      String url, String currentVersion) async {
    try {
      final resp = await _client
          .get(
            Uri.parse(url),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'SCP-Flutter-Updater',
            },
          )
          .timeout(const Duration(seconds: 8));

      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      final data = jsonDecode(utf8.decode(resp.bodyBytes));
      if (data is! Map<String, dynamic>) return null;

      // 严格排除草稿与预发布版本
      if (data['draft'] == true || data['prerelease'] == true) return null;

      final tagName = (data['tag_name'] as String? ?? '').trim();
      if (tagName.isEmpty || isPreReleaseTag(tagName)) return null;

      final latestVersion = normalizeVersion(tagName);
      if (latestVersion.isEmpty) return null;

      final releaseName = (data['name'] as String? ?? '').trim();
      final body = (data['body'] as String? ?? '').trim();
      final htmlUrl = (data['html_url'] as String? ?? '').trim().isNotEmpty
          ? (data['html_url'] as String).trim()
          : 'https://github.com/$repoOwner/$repoName/releases/tag/$tagName';
      final publishedAt =
          DateTime.tryParse(data['published_at'] as String? ?? '');

      // 挑选最合适的安装包附件（优先 arm64 / 通用 APK）
      String? bestUrl;
      String? bestName;
      int? bestSize;
      final assets = data['assets'];
      if (assets is List) {
        final apkAssets = <Map<String, dynamic>>[];
        for (final a in assets) {
          if (a is Map<String, dynamic>) {
            final name = (a['name'] as String? ?? '').toLowerCase();
            final dl = (a['browser_download_url'] as String? ?? '').trim();
            if (dl.isNotEmpty && name.endsWith('.apk')) {
              apkAssets.add(a);
            }
          }
        }
        Map<String, dynamic>? picked;
        if (apkAssets.isNotEmpty) {
          picked = apkAssets.firstWhere(
            (a) {
              final n = (a['name'] as String? ?? '').toLowerCase();
              return n.contains('arm64') || n.contains('universal');
            },
            orElse: () => apkAssets.first,
          );
        } else {
          for (final a in assets) {
            if (a is Map<String, dynamic>) {
              final dl = (a['browser_download_url'] as String? ?? '').trim();
              if (dl.isNotEmpty) {
                picked = a;
                break;
              }
            }
          }
        }
        if (picked != null) {
          bestUrl = (picked['browser_download_url'] as String?)?.trim();
          bestName = (picked['name'] as String?)?.trim();
          bestSize = (picked['size'] as num?)?.toInt();
        }
      }

      return ReleaseUpdateInfo(
        currentVersion: currentVersion,
        latestVersion: latestVersion,
        tagName: tagName,
        releaseName: releaseName.isNotEmpty ? releaseName : tagName,
        releaseNotes: body,
        htmlUrl: htmlUrl,
        downloadUrl: bestUrl,
        assetName: bestName,
        assetSizeBytes: bestSize,
        publishedAt: publishedAt,
      );
    } catch (_) {
      return null;
    }
  }

  /// 通过 releases.atom 解析最新正式版（用于 api.github.com 不可达时的回退）
  Future<ReleaseUpdateInfo?> _tryFetchFromAtom(
      String url, String currentVersion) async {
    try {
      final resp = await _client
          .get(
            Uri.parse(url),
            headers: const {'User-Agent': 'SCP-Flutter-Updater'},
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      final xml = utf8.decode(resp.bodyBytes, allowMalformed: true);
      if (!xml.contains('<entry>')) return null;

      final entryMatches = RegExp(r'<entry>([\s\S]*?)</entry>').allMatches(xml);
      for (final m in entryMatches) {
        final entry = m.group(1) ?? '';
        final hrefMatch =
            RegExp(r'href="(https://github\.com/[^"]+/releases/tag/([^"]+))"')
                .firstMatch(entry);
        if (hrefMatch == null) continue;

        final htmlUrl = hrefMatch.group(1)!;
        final tagName = Uri.decodeComponent(hrefMatch.group(2)!).trim();
        if (tagName.isEmpty || isPreReleaseTag(tagName)) continue;

        final latestVersion = normalizeVersion(tagName);
        if (latestVersion.isEmpty) continue;

        final titleMatch =
            RegExp(r'<title[^>]*>([\s\S]*?)</title>').firstMatch(entry);
        final updatedMatch =
            RegExp(r'<updated>([^<]+)</updated>').firstMatch(entry);
        final rawTitle = _decodeXmlEntities(titleMatch?.group(1)?.trim() ?? '');

        return ReleaseUpdateInfo(
          currentVersion: currentVersion,
          latestVersion: latestVersion,
          tagName: tagName,
          releaseName: rawTitle.isNotEmpty ? rawTitle : tagName,
          releaseNotes: '',
          htmlUrl: htmlUrl,
          publishedAt: DateTime.tryParse(updatedMatch?.group(1) ?? ''),
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static String _decodeXmlEntities(String s) {
    return s
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  }

  /// 判断标签是否为预发布版（alpha / beta / rc / dev / pre）
  static bool isPreReleaseTag(String tag) {
    final lower = tag.toLowerCase();
    return RegExp(r'(?:^|[-._])(alpha|beta|rc|dev|pre|preview|snapshot)(?:[-._\d]|$)')
        .hasMatch(lower);
  }

  /// 标准化版本号：去除前缀 v/V 与 +build 后缀，提取数字主版本号
  static String normalizeVersion(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx >= 0) s = s.substring(0, plusIdx);
    final dashIdx = s.indexOf('-');
    if (dashIdx >= 0) s = s.substring(0, dashIdx);
    final m = RegExp(r'^\d+(?:\.\d+)*').firstMatch(s.trim());
    return m?.group(0) ?? '';
  }

  /// 语义化版本号比较：a > b 返回 1，a < b 返回 -1，相等返回 0
  static int compareVersions(String a, String b) {
    final pa = normalizeVersion(a)
        .split('.')
        .where((e) => e.isNotEmpty)
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final pb = normalizeVersion(b)
        .split('.')
        .where((e) => e.isNotEmpty)
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va > vb ? 1 : -1;
    }
    return 0;
  }
}
