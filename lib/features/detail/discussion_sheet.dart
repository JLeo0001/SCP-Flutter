import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/services/preference_service.dart';
import '../../core/services/wikidot_client.dart';
import '../../core/theme/app_theme.dart';
import '../user/wikidot_login_page.dart';

/// 双主题讨论区与作者自述抽屉（支持默认 Material/HIG & 液态玻璃主题）
///
/// 讨论区仅通过官方主站（scp-wiki-cn.wikidot.com）加载：
/// - 原生模式：携带 Android CookieManager 完整登录态调用主站页面与 ForumViewThreadPostsModule（支持分页与「仅看作者」）。
/// - 主站视图模式：一键切换为内嵌主站 WebView 直接浏览（复用已登录会话，兜底任意网络/样式差异）。
class DiscussionSheet extends StatefulWidget {
  final String pagePath;
  final String articleTitle;
  final String? knownThreadUrl;

  const DiscussionSheet({
    super.key,
    required this.pagePath,
    required this.articleTitle,
    this.knownThreadUrl,
  });

  static Future<void> show(
    BuildContext context, {
    required String pagePath,
    required String articleTitle,
    String? knownThreadUrl,
  }) {
    final glass = AppTheme.isLiquidGlass;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: glass ? Colors.transparent : null,
      useSafeArea: true,
      builder: (_) => DiscussionSheet(
        pagePath: pagePath,
        articleTitle: articleTitle,
        knownThreadUrl: knownThreadUrl,
      ),
    );
  }

  @override
  State<DiscussionSheet> createState() => _DiscussionSheetState();
}

class _DiscussionSheetState extends State<DiscussionSheet> {
  bool _loading = true;
  bool _authorOnly = false;
  bool _webViewMode = false;
  int _page = 1;
  DiscussionFetchResult? _result;
  WebViewController? _webCtrl;
  bool _webLoading = true;

  @override
  void initState() {
    super.initState();
    _load(page: 1);
  }

  Future<void> _load({int? page}) async {
    final targetPage = page ?? _page;
    setState(() {
      _loading = true;
      _page = targetPage;
    });
    final res = await WikidotClient.instance.fetchDiscussionComments(
      widget.pagePath,
      knownThreadUrl: _result?.threadUrl ?? widget.knownThreadUrl,
      page: targetPage,
    );
    if (mounted) {
      setState(() {
        _result = res;
        _page = res.currentPage;
        _loading = false;
      });
    }
  }

  void _openWebViewMode() {
    final cleanPath =
        widget.pagePath.startsWith('/') ? widget.pagePath : '/${widget.pagePath}';
    final targetUrl = _result?.threadUrl ??
        widget.knownThreadUrl ??
        'https://scp-wiki-cn.wikidot.com$cleanPath';
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _webLoading = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _webLoading = false);
          },
        ),
      )
      ..loadRequest(Uri.parse(targetUrl));
    setState(() {
      _webCtrl = ctrl;
      _webLoading = true;
      _webViewMode = true;
    });
  }

  Future<void> _openLogin() async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const WikidotLoginPage()),
    );
    if (ok == true && mounted) {
      await _load(page: 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final glass = AppTheme.isLiquidGlass;
    final maxHeight = MediaQuery.of(context).size.height * 0.84;

    final inner = SizedBox(
      height: maxHeight,
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Row(
              children: [
                Icon(Icons.forum_outlined,
                    size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '讨论区与作者自述',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        widget.articleTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: _webViewMode ? '切回原生卡片视图' : '主站内嵌视图',
                  icon: Icon(
                    _webViewMode
                        ? Icons.view_agenda_outlined
                        : Icons.web_outlined,
                    size: 19,
                  ),
                  onPressed: () {
                    if (_webViewMode) {
                      setState(() => _webViewMode = false);
                    } else {
                      _openWebViewMode();
                    }
                  },
                ),
                if (_result?.threadUrl != null)
                  IconButton(
                    tooltip: '在外部浏览器打开',
                    icon: const Icon(Icons.open_in_new_rounded, size: 19),
                    onPressed: () {
                      final uri = Uri.tryParse(_result!.threadUrl!);
                      if (uri != null) {
                        launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
                  ),
                IconButton(
                  tooltip: '刷新',
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  onPressed: _webViewMode
                      ? () => _webCtrl?.reload()
                      : (_loading ? null : () => _load()),
                ),
              ],
            ),
          ),
          if (!_webViewMode &&
              _result?.status == DiscussionFetchStatus.ok &&
              _result!.comments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  _FilterChip(
                    label: '本页 (${_result!.comments.length})',
                    selected: !_authorOnly,
                    onTap: () => setState(() => _authorOnly = false),
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
                    label:
                        '仅看作者 (${_result!.comments.where((c) => c.isAuthor).length})',
                    selected: _authorOnly,
                    onTap: () => setState(() => _authorOnly = true),
                  ),
                  const Spacer(),
                  if (PreferenceService.getWikidotUsername().isNotEmpty)
                    Text(
                      PreferenceService.getWikidotUsername(),
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          Divider(
            height: 1,
            color: theme.dividerColor.withValues(alpha: 0.4),
          ),
          Expanded(
            child: _webViewMode
                ? _buildWebViewBody()
                : _buildBody(context, isDark),
          ),
          if (!_webViewMode &&
              _result?.status == DiscussionFetchStatus.ok &&
              (_result?.totalPages ?? 1) > 1)
            _buildPagerBar(context),
        ],
      ),
    );

    if (glass) {
      return lg.GlassContainer(
        useOwnLayer: true,
        shape: const lg.LiquidRoundedSuperellipse(borderRadius: 24),
        child: Container(
          decoration: BoxDecoration(
            color: isDark
                ? Colors.black.withValues(alpha: 0.46)
                : Colors.white.withValues(alpha: 0.68),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: inner,
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: inner,
    );
  }

  Widget _buildWebViewBody() {
    if (_webCtrl == null) return const SizedBox.shrink();
    return Column(
      children: [
        if (_webLoading) const LinearProgressIndicator(minHeight: 2),
        Expanded(child: WebViewWidget(controller: _webCtrl!)),
      ],
    );
  }

  Widget _buildPagerBar(BuildContext context) {
    final res = _result!;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: theme.dividerColor.withValues(alpha: 0.35)),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          TextButton.icon(
            onPressed: (_loading || res.currentPage <= 1)
                ? null
                : () => _load(page: res.currentPage - 1),
            icon: const Icon(Icons.chevron_left_rounded, size: 18),
            label: const Text('上一页'),
          ),
          Text(
            '第 ${res.currentPage} / ${res.totalPages} 页',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          TextButton.icon(
            onPressed: (_loading || res.currentPage >= res.totalPages)
                ? null
                : () => _load(page: res.currentPage + 1),
            icon: const Icon(Icons.chevron_right_rounded, size: 18),
            label: const Text('下一页'),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, bool isDark) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 2.5),
            SizedBox(height: 12),
            Text('正在从主站加载讨论区…', style: TextStyle(fontSize: 13)),
          ],
        ),
      );
    }

    final res = _result;
    if (res == null) return const SizedBox.shrink();

    if (res.status == DiscussionFetchStatus.loginRequired ||
        res.status == DiscussionFetchStatus.sessionExpired) {
      final expired = res.status == DiscussionFetchStatus.sessionExpired;
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.lock_person_outlined,
                size: 46,
                color: theme.colorScheme.primary.withValues(alpha: 0.85),
              ),
              const SizedBox(height: 14),
              Text(
                expired ? 'Wikidot 主站登录态已过期' : '登录后即可查看讨论区',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'SCP 基金会中文分部讨论区仅支持通过官方主站登录后查看。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _openLogin,
                    icon: const Icon(Icons.login_rounded, size: 18),
                    label: Text(expired ? '重新登录 Wikidot' : '登录 Wikidot 账号'),
                  ),
                  if (res.threadUrl != null)
                    OutlinedButton.icon(
                      onPressed: _openWebViewMode,
                      icon: const Icon(Icons.web_outlined, size: 17),
                      label: const Text('主站视图打开'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (res.status == DiscussionFetchStatus.noThread) {
      return Center(
        child: Text(
          '该文档暂未开启讨论帖',
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
      );
    }

    if (res.status == DiscussionFetchStatus.error) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                res.errorMessage ?? '加载失败',
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _load(),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('重试'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _openWebViewMode,
                    icon: const Icon(Icons.web_outlined, size: 16),
                    label: const Text('用主站视图打开'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final list = _authorOnly
        ? res.comments.where((c) => c.isAuthor).toList()
        : res.comments;

    if (list.isEmpty) {
      return Center(
        child: Text(
          _authorOnly ? '本页暂未匹配到作者回复' : '讨论区暂无回复',
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final item = list[index];
        final indent = item.depth * 14.0;
        final cardBg = item.isAuthor
            ? theme.colorScheme.primary.withValues(alpha: isDark ? 0.16 : 0.08)
            : (isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.04));
        final borderColor = item.isAuthor
            ? theme.colorScheme.primary.withValues(alpha: 0.45)
            : Colors.transparent;

        return Padding(
          padding: EdgeInsets.only(left: indent),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor, width: 0.9),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 11,
                      backgroundColor:
                          theme.colorScheme.primary.withValues(alpha: 0.16),
                      child: Text(
                        item.username.isNotEmpty
                            ? item.username.characters.first.toUpperCase()
                            : '?',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        item.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (item.isAuthor) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '作者',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onPrimary,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (item.time.isNotEmpty)
                      Text(
                        item.time,
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                if (item.title.isNotEmpty &&
                    item.title != 'Re: ${widget.articleTitle}') ...[
                  const SizedBox(height: 6),
                  Text(
                    item.title,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                SelectableText(
                  item.content,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.55,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.92),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: 0.16)
              : theme.colorScheme.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary.withValues(alpha: 0.5)
                : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
