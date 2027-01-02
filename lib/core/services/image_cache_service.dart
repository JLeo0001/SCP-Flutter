import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'preference_service.dart';

/// 图片缓存统计
class ImageCacheStats {
  final int fileCount;
  final int totalBytes;

  const ImageCacheStats({required this.fileCount, required this.totalBytes});

  String get formattedSize {
    if (totalBytes < 1024) return '$totalBytes B';
    if (totalBytes < 1024 * 1024) {
      return '${(totalBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// 离线正文图片缓存 + 本地回环代理服务（127.0.0.1）
///
/// 工作原理：
/// 1. 阅读页把外链图片指向 `http://127.0.0.1:<port>/img?u=<encodedUrl>`。
/// 2. 命中本地磁盘缓存时毫秒级直出（支持完全断网图文阅读）。
/// 3. 未命中时在线拉取（对慢速外链静态图优先走 wsrv.nl WebP 压缩加速，失败自动回退原图直链），
///    拉取成功后落盘缓存并按容量上限自动 LRU 清理。
class ImageCacheService {
  ImageCacheService._();
  static final ImageCacheService instance = ImageCacheService._();

  HttpServer? _server;
  int _port = 0;
  Directory? _cacheDir;
  bool _pruning = false;
  final Map<String, Future<_CachedImage?>> _inflight = {};

  int get port => _port;
  String? get baseUrl => _port > 0 ? 'http://127.0.0.1:$_port' : null;

  /// 构建代理 URL；若服务未就绪则返回 null
  String? buildProxyUrl(String originalUrl) {
    if (_port <= 0) return null;
    return 'http://127.0.0.1:$_port/img?u=${Uri.encodeQueryComponent(originalUrl)}';
  }

  Future<Directory> _ensureDir() async {
    if (_cacheDir != null && _cacheDir!.existsSync()) return _cacheDir!;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'scp_img_cache'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    _cacheDir = dir;
    return dir;
  }

  /// 确保本地回环代理已启动（幂等）
  Future<int> ensureStarted() async {
    if (_server != null && _port > 0) return _port;
    await _ensureDir();
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      _port = server.port;
      server.listen(_handleRequest, onError: (_) {});
    } catch (e) {
      debugPrint('ImageCacheService start failed: $e');
    }
    return _port;
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      req.response.headers.set('Access-Control-Allow-Origin', '*');
      if (req.uri.path != '/img') {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      final rawUrl = req.uri.queryParameters['u'] ?? '';
      if (rawUrl.isEmpty ||
          (!rawUrl.startsWith('http://') && !rawUrl.startsWith('https://'))) {
        req.response.statusCode = HttpStatus.badRequest;
        await req.response.close();
        return;
      }

      final cached = await getOrFetch(rawUrl);
      if (cached == null || cached.bytes.isEmpty) {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
        return;
      }

      req.response.statusCode = HttpStatus.ok;
      req.response.headers.set(HttpHeaders.contentTypeHeader, cached.mimeType);
      req.response.headers
          .set(HttpHeaders.cacheControlHeader, 'public, max-age=31536000');
      req.response.headers.contentLength = cached.bytes.length;
      req.response.add(cached.bytes);
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }

  String _keyForUrl(String url) {
    // 64-bit FNV-1a double-hash -> 32 hex chars, collision-free for cache keys
    var h1 = 0xcbf29ce484222325;
    var h2 = 0x84222325cbf29ce4;
    for (final b in utf8.encode(url)) {
      h1 ^= b;
      h1 = (h1 * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
      h2 ^= (b ^ 0x5A);
      h2 = (h2 * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return '${h1.toRadixString(16).padLeft(16, '0')}${h2.toRadixString(16).padLeft(16, '0')}';
  }

  bool _shouldAccelerate(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('wsrv.nl') ||
        lower.endsWith('.gif') ||
        lower.contains('.gif?') ||
        lower.endsWith('.svg') ||
        lower.contains('.svg?')) {
      return false;
    }
    return lower.contains('wdfiles.com') ||
        lower.contains('wikidot.com') ||
        lower.contains('scp-wiki') ||
        lower.contains('imgur.com') ||
        lower.contains('wikimedia.org');
  }

  /// 读取本地缓存，未命中则在线拉取并可选落盘
  Future<_CachedImage?> getOrFetch(String originalUrl) async {
    final key = _keyForUrl(originalUrl);
    final dir = await _ensureDir();
    final dataFile = File(p.join(dir.path, '$key.bin'));
    final metaFile = File(p.join(dir.path, '$key.meta'));

    if (dataFile.existsSync()) {
      try {
        final bytes = await dataFile.readAsBytes();
        if (bytes.isNotEmpty) {
          final mime = metaFile.existsSync()
              ? (await metaFile.readAsString()).trim()
              : _guessMime(originalUrl, bytes);
          // 刷新修改时间用于 LRU
          unawaited(dataFile.setLastModified(DateTime.now()).catchError((_) => dataFile));
          return _CachedImage(bytes: bytes, mimeType: mime.isEmpty ? 'image/jpeg' : mime);
        }
      } catch (_) {}
    }

    // 去重并发请求
    final existing = _inflight[key];
    if (existing != null) return existing;

    final future = _fetchAndCache(originalUrl, dataFile, metaFile);
    _inflight[key] = future;
    try {
      return await future;
    } finally {
      _inflight.remove(key);
    }
  }

  Future<_CachedImage?> _fetchAndCache(
    String originalUrl,
    File dataFile,
    File metaFile,
  ) async {
    final candidates = <String>[];
    if (_shouldAccelerate(originalUrl)) {
      candidates.add(
        'https://wsrv.nl/?url=${Uri.encodeQueryComponent(originalUrl)}&w=1280&q=82&we&output=webp',
      );
    }
    candidates.add(originalUrl);

    for (final target in candidates) {
      try {
        final resp = await http.get(
          Uri.parse(target),
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36',
            'Accept': 'image/webp,image/avif,image/*,*/*;q=0.8',
          },
        ).timeout(const Duration(seconds: 12));

        if (resp.statusCode >= 200 &&
            resp.statusCode < 300 &&
            resp.bodyBytes.isNotEmpty) {
          final rawCt = resp.headers['content-type'] ?? '';
          if (rawCt.contains('text/html')) continue;
          final mime = rawCt.split(';').first.trim().isNotEmpty
              ? rawCt.split(';').first.trim()
              : _guessMime(target, resp.bodyBytes);

          if (PreferenceService.getImageCacheEnabled() &&
              resp.bodyBytes.length <= 12 * 1024 * 1024) {
            try {
              await dataFile.writeAsBytes(resp.bodyBytes, flush: false);
              await metaFile.writeAsString(mime, flush: false);
              unawaited(_pruneIfNeeded());
            } catch (_) {}
          }
          return _CachedImage(bytes: resp.bodyBytes, mimeType: mime);
        }
      } catch (_) {
        // 尝试下一个候选源（wsrv 失败时回退原图）
      }
    }
    return null;
  }

  /// 从文章 HTML 提取图片 URL 并预缓存到本地（供批量离线缓存调用）
  Future<int> prefetchArticleImages(String html, {int maxImages = 24}) async {
    if (!PreferenceService.getImageCacheEnabled()) return 0;
    final urls = extractImageUrls(html).take(maxImages).toList();
    if (urls.isEmpty) return 0;
    var ok = 0;
    for (final u in urls) {
      final res = await getOrFetch(u);
      if (res != null) ok++;
    }
    return ok;
  }

  /// 提取 HTML 中所有有效的外部图片 URL
  static List<String> extractImageUrls(String html) {
    final re = RegExp(
      r'''<img[^>]+src=["'](https?://[^"']+)["']''',
      caseSensitive: false,
    );
    final seen = <String>{};
    final out = <String>[];
    for (final m in re.allMatches(html)) {
      var u = m.group(1)?.trim() ?? '';
      if (u.isEmpty) continue;
      u = u.replaceAll('&amp;', '&');
      if (seen.add(u)) out.add(u);
    }
    return out;
  }

  Future<void> _pruneIfNeeded() async {
    if (_pruning) return;
    _pruning = true;
    try {
      final dir = await _ensureDir();
      final maxBytes = PreferenceService.getImageCacheMaxMb() * 1024 * 1024;
      final files = <File>[];
      var total = 0;
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.bin')) {
          final stat = await entity.stat();
          total += stat.size;
          files.add(entity);
        }
      }
      if (total <= maxBytes) return;

      // 按最后修改时间升序删除最旧条目至 80% 水位
      final targetBytes = (maxBytes * 0.8).round();
      final pairs = <({File file, DateTime mtime, int size})>[];
      for (final f in files) {
        final st = await f.stat();
        pairs.add((file: f, mtime: st.modified, size: st.size));
      }
      pairs.sort((a, b) => a.mtime.compareTo(b.mtime));
      for (final item in pairs) {
        if (total <= targetBytes) break;
        try {
          await item.file.delete();
          final meta = File(item.file.path.replaceAll('.bin', '.meta'));
          if (meta.existsSync()) await meta.delete();
          total -= item.size;
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      _pruning = false;
    }
  }

  Future<ImageCacheStats> getStats() async {
    try {
      final dir = await _ensureDir();
      var count = 0;
      var bytes = 0;
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.bin')) {
          count++;
          bytes += (await entity.stat()).size;
        }
      }
      return ImageCacheStats(fileCount: count, totalBytes: bytes);
    } catch (_) {
      return const ImageCacheStats(fileCount: 0, totalBytes: 0);
    }
  }

  Future<void> clearCache() async {
    try {
      final dir = await _ensureDir();
      await for (final entity in dir.list()) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  String _guessMime(String url, Uint8List bytes) {
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45) {
      return 'image/webp';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return 'image/gif';
    }
    final lower = url.toLowerCase();
    if (lower.contains('.png')) return 'image/png';
    if (lower.contains('.webp')) return 'image/webp';
    if (lower.contains('.gif')) return 'image/gif';
    if (lower.contains('.svg')) return 'image/svg+xml';
    return 'image/jpeg';
  }
}

class _CachedImage {
  final Uint8List bytes;
  final String mimeType;
  const _CachedImage({required this.bytes, required this.mimeType});
}
