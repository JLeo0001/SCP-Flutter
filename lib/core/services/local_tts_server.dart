import 'dart:io';
import 'package:flutter/services.dart';

/// 本地回环离线 TTS 资源服务（127.0.0.1 随机端口）
///
/// 仅在阅读页首次开启离线朗读时按需启动，将随包内置的绿豆 TTS 与芝麻 G2P
/// WASM 引擎及模型（总计约 129 KB）以标准 HTTP + CORS 提供给阅读页 WebView 加载，
/// 彻底避免将二进制模型以 Base64 内联到 HTML 中。
class LocalTtsServer {
  LocalTtsServer._();
  static final LocalTtsServer instance = LocalTtsServer._();

  static const Map<String, ({String asset, String mime})> _routes = {
    'lvdou.wasm': (asset: 'assets/tts/lvdou.wasm', mime: 'application/wasm'),
    'lvdou.lvd': (asset: 'assets/tts/lvdou.lvd', mime: 'application/octet-stream'),
    'g2p.wasm': (asset: 'assets/tts/g2p.wasm', mime: 'application/wasm'),
    'g2p.zg2u': (asset: 'assets/tts/g2p.zg2u', mime: 'application/octet-stream'),
  };

  HttpServer? _server;
  Future<void>? _starting;
  final Map<String, Uint8List> _cache = {};

  /// 启动服务并返回基础 URL（无尾斜杠，如 `http://127.0.0.1:54321`）
  Future<String?> ensureBaseUrl() async {
    await _ensureStarted();
    final port = _server?.port;
    if (port == null) return null;
    return 'http://127.0.0.1:$port';
  }

  Future<void> _ensureStarted() async {
    if (_server != null) return;
    if (_starting != null) {
      await _starting;
      return;
    }
    _starting = _start();
    try {
      await _starting;
    } finally {
      _starting = null;
    }
  }

  Future<void> _start() async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      server.listen(_handleRequest, onError: (_) {});
    } catch (_) {
      _server = null;
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    res.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Methods', 'GET, OPTIONS')
      ..set('Access-Control-Allow-Headers', '*');

    if (req.method == 'OPTIONS') {
      res.statusCode = HttpStatus.noContent;
      await res.close();
      return;
    }

    final segs = req.uri.pathSegments;
    final key = segs.isNotEmpty ? segs.first : '';
    final route = _routes[key];
    if (route == null) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }

    try {
      var bytes = _cache[key];
      if (bytes == null) {
        final data = await rootBundle.load(route.asset);
        bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        _cache[key] = bytes;
      }
      res.statusCode = HttpStatus.ok;
      res.headers
        ..set(HttpHeaders.contentTypeHeader, route.mime)
        ..set(HttpHeaders.cacheControlHeader, 'public, max-age=86400')
        ..set(HttpHeaders.contentLengthHeader, bytes.length.toString());
      res.add(bytes);
      await res.close();
    } catch (_) {
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {}
    }
  }
}
