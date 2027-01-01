import 'package:flutter/services.dart';

/// 系统窗口标志通道 — 由原生 MainActivity 操作 window flags
class SystemFlags {
  static const MethodChannel _channel = MethodChannel('scp_app/system_flags');

  /// FLAG_KEEP_SCREEN_ON：阅读时防止屏幕自动休眠
  static Future<void> setKeepScreenOn(bool on) async {
    try {
      await _channel.invokeMethod('setKeepScreenOn', {'value': on});
    } catch (_) {
      // 通道不可用时静默失败，常亮属于增强功能
    }
  }
}
