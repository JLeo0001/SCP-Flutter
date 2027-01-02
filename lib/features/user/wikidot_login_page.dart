import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/services/native_reader_bridge.dart';
import '../../core/services/preference_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';

/// Wikidot 账号登录页（用于解锁 SCP-CN 讨论区与作者自述）
class WikidotLoginPage extends StatefulWidget {
  const WikidotLoginPage({super.key});

  @override
  State<WikidotLoginPage> createState() => _WikidotLoginPageState();
}

class _WikidotLoginPageState extends State<WikidotLoginPage> {
  static const _loginUrl =
      'https://www.wikidot.com/default--flow/login__LoginPopupScreen?originSiteId=530812&openerUri=https://scp-wiki-cn.wikidot.com';
  static const _cnSiteUrl = 'https://scp-wiki-cn.wikidot.com/';

  late final WebViewController _controller;
  bool _loading = true;
  String _currentUrl = _loginUrl;
  bool _captured = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (mounted) {
              setState(() {
                _loading = true;
                _currentUrl = url;
              });
            }
          },
          onPageFinished: (url) async {
            if (mounted) {
              setState(() {
                _loading = false;
                _currentUrl = url;
              });
            }
            await _tryCaptureSession(silent: true);
          },
        ),
      )
      ..loadRequest(Uri.parse(_loginUrl));
  }

  Future<void> _tryCaptureSession({bool silent = false}) async {
    if (_captured) return;
    try {
      final rawCookie = await _controller.runJavaScriptReturningResult(
        'document.cookie || ""',
      );
      final jsCookie = _unquoteJs(rawCookie.toString()).trim();
      final nativeCookie = await NativeReaderBridge.getWebViewCookies(const [
        'https://www.wikidot.com/',
        'http://www.wikidot.com/',
        'https://scp-wiki-cn.wikidot.com/',
        'http://scp-wiki-cn.wikidot.com/',
      ]);
      final cookieStr = NativeReaderBridge.mergeCookieStrings([
        jsCookie,
        nativeCookie,
      ]);

      final rawUser = await _controller.runJavaScriptReturningResult('''
        (function(){
          var u = document.querySelector('#login-status .printuser a:last-child, #login-status .printuser, .account-menu .printuser');
          return u ? (u.textContent || '').trim() : '';
        })()
      ''');
      final username = _unquoteJs(rawUser.toString()).trim();

      final hasAuthCookie = cookieStr.contains('WIKIDOT_SESSION_ID') ||
          cookieStr.contains('wikidot_udsession');
      final hasSession = hasAuthCookie ||
          (username.isNotEmpty && cookieStr.isNotEmpty && _currentUrl.contains('scp-wiki-cn.wikidot.com'));

      if (hasSession) {
        _captured = true;
        PreferenceService.setCookie(cookieStr);
        await PreferenceService.setWikidotUsername(
          username.isNotEmpty ? username : 'Wikidot 用户',
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              username.isNotEmpty ? '已登录 Wikidot：$username' : '已获取 Wikidot 登录态',
            ),
          ),
        );
        Navigator.pop(context, true);
        return;
      }

      if (!silent && mounted) {
        // 若刚在 www.wikidot.com 登录完，跳转到 scp-wiki-cn 同步站点 Cookie
        if (_currentUrl.contains('www.wikidot.com')) {
          await _controller.loadRequest(Uri.parse(_cnSiteUrl));
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('正在跳转至 SCP 中文分部同步登录状态…')),
            );
          }
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('暂未检测到登录态，请先完成登录后再点同步')),
          );
        }
      }
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('读取登录态失败：$e')),
        );
      }
    }
  }

  String _unquoteJs(String s) {
    if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
      return s
          .substring(1, s.length - 1)
          .replaceAll(r'\"', '"')
          .replaceAll(r'\\', r'\');
    }
    if (s == 'null' || s == 'undefined') return '';
    return s;
  }

  Future<void> _showManualCookieDialog() async {
    final cookieCtrl = TextEditingController(text: PreferenceService.getCookie());
    final nameCtrl =
        TextEditingController(text: PreferenceService.getWikidotUsername());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('手动填入 Cookie'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '若内置浏览器受网络限制，可从外部浏览器登录 scp-wiki-cn.wikidot.com 后复制 Cookie 粘贴到此处。',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: '昵称（选填）',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: cookieCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Cookie（含 WIKIDOT_SESSION_ID）',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok == true && cookieCtrl.text.trim().isNotEmpty) {
      PreferenceService.setCookie(cookieCtrl.text.trim());
      await PreferenceService.setWikidotUsername(
        nameCtrl.text.trim().isEmpty ? 'Wikidot 用户' : nameCtrl.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    }
    cookieCtrl.dispose();
    nameCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glass = AppTheme.isLiquidGlass;

    return Scaffold(
      backgroundColor: glass ? Colors.transparent : null,
      appBar: AppGlassAppBar(
        title: const Text('登录 Wikidot 账号'),
        actions: [
          IconButton(
            tooltip: '手动填入 Cookie',
            icon: const Icon(Icons.key_rounded, size: 20),
            onPressed: _showManualCookieDialog,
          ),
          TextButton(
            onPressed: () => _tryCaptureSession(silent: false),
            child: const Text('完成同步'),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.04),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded, size: 15),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '登录后自动捕获会话用于查看讨论区；若未自动返回请点击右上角「完成同步」。',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      _controller.loadRequest(Uri.parse(_cnSiteUrl)),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  child: const Text('去中分首页', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: WebViewWidget(controller: _controller)),
        ],
      ),
    );
  }
}
