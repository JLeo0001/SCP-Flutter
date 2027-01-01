import 'dart:io';

/// 本地回环字体文件服务（127.0.0.1 随机端口）
///
/// 避免将数 MB ~ 数十 MB 的中文字体文件以 Base64 内联到 WebView HTML 中，
/// 彻底解决 Android WebView `loadDataWithBaseURL` 因 HTML 体积超限导致的白屏与内存飙升问题。
class LocalFontServer {
  LocalFontServer._();
  static final LocalFontServer instance = LocalFontServer._();

  HttpServer? _server;
  Future<void>? _starting;
  final Map<String, String> _tokenToPath = {};
  final Map<String, String> _pathToToken = {};
  int _seq = 0;

  /// 注册本地字体文件并返回可供 WebView `@font-face` 加载的本地 HTTP URL
  Future<String?> registerFont(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return null;

    await _ensureStarted();
    final port = _server?.port;
    if (port == null) return null;

    final existing = _pathToToken[filePath];
    if (existing != null) {
      return 'http://127.0.0.1:$port/$existing';
    }

    final lower = filePath.toLowerCase();
    final ext = lower.endsWith('.otf') ? 'otf' : 'ttf';
    final token = 'font_${++_seq}.$ext';
    _tokenToPath[token] = filePath;
    _pathToToken[filePath] = token;
    return 'http://127.0.0.1:$port/$token';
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
    final token = segs.isNotEmpty ? segs.first : '';
    final path = _tokenToPath[token];
    if (path == null) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }

    final file = File(path);
    if (!await file.exists()) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }

    try {
      final isOtf = path.toLowerCase().endsWith('.otf');
      final length = await file.length();
      res.statusCode = HttpStatus.ok;
      res.headers
        ..set(HttpHeaders.contentTypeHeader, isOtf ? 'font/otf' : 'font/ttf')
        ..set(HttpHeaders.cacheControlHeader, 'public, max-age=86400')
        ..set(HttpHeaders.contentLengthHeader, length.toString());
      await file.openRead().pipe(res);
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }
}
