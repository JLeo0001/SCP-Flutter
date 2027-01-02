import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'backup_service.dart';
import 'preference_service.dart';

/// WebDAV 操作结果
class WebDavResult {
  final bool ok;
  final String message;
  final RestoreResult? restoreResult;

  const WebDavResult({
    required this.ok,
    required this.message,
    this.restoreResult,
  });
}

/// WebDAV 云同步服务（兼容坚果云 / Nextcloud / OwnCloud / Alist 等标准 WebDAV）
class WebDavSyncService {
  WebDavSyncService._();
  static final WebDavSyncService instance = WebDavSyncService._();

  static const String jianguoyunUrl = 'https://dav.jianguoyun.com/dav/';

  bool get isConfigured =>
      PreferenceService.getWebdavUrl().trim().isNotEmpty &&
      PreferenceService.getWebdavUsername().trim().isNotEmpty &&
      PreferenceService.getWebdavPassword().isNotEmpty;

  Map<String, String> _authHeaders(String user, String pass) {
    final token = base64Encode(utf8.encode('$user:$pass'));
    return {
      'Authorization': 'Basic $token',
      'User-Agent': 'SCP-Flutter-WebDAV/1.0',
    };
  }

  Uri _resolveUri(String baseUrl, String remotePath) {
    final base = baseUrl.trim().endsWith('/')
        ? baseUrl.trim().substring(0, baseUrl.trim().length - 1)
        : baseUrl.trim();
    final path = remotePath.trim().startsWith('/')
        ? remotePath.trim()
        : '/${remotePath.trim()}';
    return Uri.parse('$base$path');
  }

  /// 测试连接（发送 PROPFIND Depth:0 到根目录）
  Future<WebDavResult> testConnection({
    String? url,
    String? username,
    String? password,
  }) async {
    final u = (url ?? PreferenceService.getWebdavUrl()).trim();
    final user = (username ?? PreferenceService.getWebdavUsername()).trim();
    final pass = password ?? PreferenceService.getWebdavPassword();
    if (u.isEmpty || user.isEmpty || pass.isEmpty) {
      return const WebDavResult(ok: false, message: '请先填写完整的服务器地址、账号与授权码');
    }
    final client = http.Client();
    try {
      final req = http.Request('PROPFIND', Uri.parse(u));
      req.headers.addAll(_authHeaders(user, pass));
      req.headers['Depth'] = '0';
      final resp =
          await client.send(req).timeout(const Duration(seconds: 15));
      if (resp.statusCode == 207 ||
          resp.statusCode == 200 ||
          resp.statusCode == 204) {
        return const WebDavResult(ok: true, message: '连接成功');
      }
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        return WebDavResult(
          ok: false,
          message: '鉴权失败（HTTP ${resp.statusCode}），坚果云请使用应用专用密码',
        );
      }
      return WebDavResult(
        ok: false,
        message: '服务器返回异常状态：HTTP ${resp.statusCode}',
      );
    } catch (e) {
      return WebDavResult(ok: false, message: '连接失败：$e');
    } finally {
      client.close();
    }
  }

  /// 确保远程父目录存在（逐级 MKCOL）
  Future<void> _ensureParentDirs(
    http.Client client,
    String baseUrl,
    String remotePath,
    Map<String, String> headers,
  ) async {
    final clean = remotePath.trim().replaceAll(RegExp(r'^/+'), '');
    final segments = clean.split('/');
    if (segments.length <= 1) return;
    var acc = '';
    for (var i = 0; i < segments.length - 1; i++) {
      if (segments[i].isEmpty) continue;
      acc = '$acc/${segments[i]}';
      try {
        final req = http.Request('MKCOL', _resolveUri(baseUrl, '$acc/'));
        req.headers.addAll(headers);
        await client.send(req).timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
  }

  /// 将当前全量备份上传到 WebDAV
  Future<WebDavResult> uploadBackup({BackupOptions? options}) async {
    final u = PreferenceService.getWebdavUrl().trim();
    final user = PreferenceService.getWebdavUsername().trim();
    final pass = PreferenceService.getWebdavPassword();
    final remotePath = PreferenceService.getWebdavPath().trim().isEmpty
        ? '/SCP-Flutter/backup.json'
        : PreferenceService.getWebdavPath().trim();

    if (u.isEmpty || user.isEmpty || pass.isEmpty) {
      return const WebDavResult(ok: false, message: '请先配置 WebDAV 账号信息');
    }

    final client = http.Client();
    try {
      final jsonStr = await BackupService.export(
        options ?? const BackupOptions(),
      );
      final headers = _authHeaders(user, pass);
      await _ensureParentDirs(client, u, remotePath, headers);

      final uri = _resolveUri(u, remotePath);
      final resp = await client
          .put(
            uri,
            headers: {
              ...headers,
              'Content-Type': 'application/json; charset=utf-8',
            },
            body: utf8.encode(jsonStr),
          )
          .timeout(const Duration(seconds: 30));

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        await PreferenceService.setWebdavLastSync(
          DateTime.now().millisecondsSinceEpoch,
        );
        final kb = (utf8.encode(jsonStr).length / 1024).toStringAsFixed(1);
        return WebDavResult(ok: true, message: '已上传云端备份（$kb KB）');
      }
      return WebDavResult(
        ok: false,
        message: '上传失败：HTTP ${resp.statusCode}',
      );
    } catch (e) {
      return WebDavResult(ok: false, message: '上传异常：$e');
    } finally {
      client.close();
    }
  }

  /// 从 WebDAV 下载并恢复备份
  Future<WebDavResult> downloadAndRestore({
    required bool merge,
    BackupOptions? options,
  }) async {
    final u = PreferenceService.getWebdavUrl().trim();
    final user = PreferenceService.getWebdavUsername().trim();
    final pass = PreferenceService.getWebdavPassword();
    final remotePath = PreferenceService.getWebdavPath().trim().isEmpty
        ? '/SCP-Flutter/backup.json'
        : PreferenceService.getWebdavPath().trim();

    if (u.isEmpty || user.isEmpty || pass.isEmpty) {
      return const WebDavResult(ok: false, message: '请先配置 WebDAV 账号信息');
    }

    final client = http.Client();
    try {
      final uri = _resolveUri(u, remotePath);
      final resp = await client
          .get(uri, headers: _authHeaders(user, pass))
          .timeout(const Duration(seconds: 30));

      if (resp.statusCode == 404) {
        return const WebDavResult(ok: false, message: '云端尚无备份文件，请先上传');
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return WebDavResult(
          ok: false,
          message: '下载失败：HTTP ${resp.statusCode}',
        );
      }

      final text = utf8.decode(resp.bodyBytes);
      final parsed = BackupService.tryParse(text);
      if (parsed == null) {
        return const WebDavResult(ok: false, message: '云端文件格式无效或版本不兼容');
      }
      final report = await BackupService.restore(
        parsed,
        cats: options ?? const BackupOptions(),
        merge: merge,
      );
      await PreferenceService.setWebdavLastSync(
        DateTime.now().millisecondsSinceEpoch,
      );
      return WebDavResult(
        ok: true,
        message: report.summary.isNotEmpty
            ? '已恢复：${report.summary}'
            : '云端恢复完成',
        restoreResult: report,
      );
    } catch (e) {
      return WebDavResult(ok: false, message: '恢复失败：$e');
    } finally {
      client.close();
    }
  }

  /// 应用启动时若开启了自动备份且距上次超过 12 小时，静默上传一次
  Future<void> autoBackupIfDue() async {
    if (!PreferenceService.getWebdavAutoBackup() || !isConfigured) return;
    final last = PreferenceService.getWebdavLastSync();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < const Duration(hours: 12).inMilliseconds) return;
    try {
      await uploadBackup();
    } catch (e) {
      debugPrint('WebDAV autoBackup skipped: $e');
    }
  }
}
