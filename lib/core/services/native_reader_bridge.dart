import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 原生阅读器桥接：
/// 1. 相册图片保存（Android MediaStore，Android 10+ 零权限写入 Pictures/SCP基金会）
/// 2. 离线 TTS 原生 AudioTrack + Android 前台媒体通知栏控制（支持息屏/切后台听书）
class NativeReaderBridge {
  static const MethodChannel _mediaSaveChannel =
      MethodChannel('scp_app/media_save');
  static const MethodChannel _ttsAudioChannel =
      MethodChannel('scp_app/tts_audio');

  static bool _ttsHandlerBound = false;
  static void Function(String action)? _onTtsControl;
  static void Function(int id)? _onTtsComplete;

  static bool get supportsNativeTtsAudio => !kIsWeb && Platform.isAndroid;

  /// 保存 PNG / JPEG 字节到系统相册（非 Android 回退到应用文档目录）
  static Future<String> saveImageToGallery(
    Uint8List bytes, {
    required String fileName,
    String mimeType = 'image/png',
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      final path = await _mediaSaveChannel.invokeMethod<String>('saveImage', {
        'bytes': bytes,
        'name': fileName,
        'mimeType': mimeType,
      });
      return path ?? 'Pictures/SCP基金会/$fileName';
    }
    final dir = await getApplicationDocumentsDirectory();
    final outDir = Directory(p.join(dir.path, 'SCP_Images'));
    if (!outDir.existsSync()) {
      await outDir.create(recursive: true);
    }
    final outFile = File(p.join(outDir.path, fileName));
    await outFile.writeAsBytes(bytes, flush: true);
    return outFile.path;
  }

  /// 绑定原生 TTS 播放回调（通知栏上一句/暂停/下一句/停止 + 单句播放完成）
  static void bindTtsCallbacks({
    required void Function(String action) onControl,
    required void Function(int id) onComplete,
  }) {
    _onTtsControl = onControl;
    _onTtsComplete = onComplete;
    if (!_ttsHandlerBound) {
      _ttsHandlerBound = true;
      _ttsAudioChannel.setMethodCallHandler((call) async {
        if (call.method == 'onControl') {
          final action = (call.arguments as Map?)?['action']?.toString() ?? '';
          if (action.isNotEmpty) _onTtsControl?.call(action);
        } else if (call.method == 'onComplete') {
          final id = ((call.arguments as Map?)?['id'] as num?)?.toInt() ?? 0;
          _onTtsComplete?.call(id);
        }
      });
    }
  }

  static void unbindTtsCallbacks() {
    _onTtsControl = null;
    _onTtsComplete = null;
  }

  static Future<bool> playTtsPcm({
    required Uint8List pcm16,
    int sampleRate = 24000,
    required String title,
    required String subtitle,
    required int utteranceId,
  }) async {
    if (!supportsNativeTtsAudio) return false;
    try {
      final ok = await _ttsAudioChannel.invokeMethod<bool>('playPcm', {
        'pcm': pcm16,
        'sampleRate': sampleRate,
        'title': title,
        'subtitle': subtitle,
        'id': utteranceId,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> pauseTtsAudio() async {
    if (!supportsNativeTtsAudio) return;
    try {
      await _ttsAudioChannel.invokeMethod('pause');
    } catch (_) {}
  }

  static Future<void> resumeTtsAudio() async {
    if (!supportsNativeTtsAudio) return;
    try {
      await _ttsAudioChannel.invokeMethod('resume');
    } catch (_) {}
  }

  static Future<void> stopTtsAudio() async {
    if (!supportsNativeTtsAudio) return;
    try {
      await _ttsAudioChannel.invokeMethod('stop');
    } catch (_) {}
  }

  static Future<void> updateTtsMeta({
    required String title,
    required String subtitle,
    required bool playing,
  }) async {
    if (!supportsNativeTtsAudio) return;
    try {
      await _ttsAudioChannel.invokeMethod('updateMeta', {
        'title': title,
        'subtitle': subtitle,
        'playing': playing,
      });
    } catch (_) {}
  }

  static const MethodChannel _readerKeysChannel =
      MethodChannel('scp_app/reader_keys');
  static const MethodChannel _homeWidgetChannel =
      MethodChannel('scp_app/home_widget');

  static bool _keysHandlerBound = false;
  static void Function(bool isDown)? _onVolumeKey;
  static bool _widgetHandlerBound = false;
  static void Function(String action, String link, String title)? _onWidgetAction;

  /// 开启或关闭 Android 实体音量键翻屏
  static Future<void> setVolumeKeyPaging({
    required bool enabled,
    void Function(bool isDown)? onPage,
  }) async {
    _onVolumeKey = enabled ? onPage : null;
    if (!kIsWeb && Platform.isAndroid) {
      if (!_keysHandlerBound) {
        _keysHandlerBound = true;
        _readerKeysChannel.setMethodCallHandler((call) async {
          if (call.method == 'onVolumeKey') {
            final dir = (call.arguments as Map?)?['dir']?.toString() ?? 'down';
            _onVolumeKey?.call(dir == 'down');
          }
        });
      }
      try {
        await _readerKeysChannel
            .invokeMethod('setVolumeKeyPaging', {'enabled': enabled});
      } catch (_) {}
    }
  }

  /// 更新 Android 桌面小组件的「继续阅读」内容
  static Future<void> updateHomeWidgetLastRead({
    required String title,
    required String link,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _homeWidgetChannel.invokeMethod('updateLastRead', {
        'title': title,
        'link': link,
      });
    } catch (_) {}
  }

  /// 绑定桌面小组件点击事件并消费冷启动待处理动作
  static Future<void> bindHomeWidgetActions(
    void Function(String action, String link, String title) onAction,
  ) async {
    _onWidgetAction = onAction;
    if (kIsWeb || !Platform.isAndroid) return;
    if (!_widgetHandlerBound) {
      _widgetHandlerBound = true;
      _homeWidgetChannel.setMethodCallHandler((call) async {
        if (call.method == 'onWidgetAction' && call.arguments is Map) {
          final m = call.arguments as Map;
          _onWidgetAction?.call(
            (m['action'] ?? '').toString(),
            (m['link'] ?? '').toString(),
            (m['title'] ?? '').toString(),
          );
        }
      });
    }
    try {
      final pending =
          await _homeWidgetChannel.invokeMethod<dynamic>('consumePendingAction');
      if (pending is Map) {
        onAction(
          (pending['action'] ?? '').toString(),
          (pending['link'] ?? '').toString(),
          (pending['title'] ?? '').toString(),
        );
      }
    } catch (_) {}
  }

  static const MethodChannel _cookieChannel =
      MethodChannel('scp_app/webview_cookies');

  /// 读取 Android WebView CookieManager 完整 Cookie（包含 HttpOnly 的 WIKIDOT_SESSION_ID）
  static Future<String> getWebViewCookies(List<String> urls) async {
    if (kIsWeb || !Platform.isAndroid) return '';
    try {
      final res = await _cookieChannel.invokeMethod<String>(
        'getCookies',
        {'urls': urls},
      );
      return (res ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  /// 清空 Android WebView Cookie（退出 Wikidot 登录时调用）
  static Future<void> clearWebViewCookies() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _cookieChannel.invokeMethod('clearCookies');
    } catch (_) {}
  }

  /// 合并多段 Cookie 字符串（后者覆盖同名键）
  static String mergeCookieStrings(List<String> sources) {
    final map = <String, String>{};
    for (final src in sources) {
      if (src.trim().isEmpty) continue;
      for (final part in src.split(';')) {
        final t = part.trim();
        final eq = t.indexOf('=');
        if (eq > 0) {
          final k = t.substring(0, eq).trim();
          final v = t.substring(eq + 1).trim();
          if (k.isNotEmpty) map[k] = v;
        }
      }
    }
    return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }
}
