import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/services/preference_service.dart';
import '../../core/services/wikidot_client.dart';
import '../../core/theme/app_theme.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import '../user/wikidot_login_page.dart';

/// 双主题讨论区与作者自述抽屉（支持默认 Material/HIG & 液态玻璃主题）
///
/// SCP 中文分部讨论区需要登录 Wikidot 账号后方可查看：
/// - 未登录或登录态过期时展示清晰的登录引导并支持一键跳转登录页，登录完成后自动刷新。
/// - 登录后支持「全部 / 仅看作者」切换，自动高亮作者自述与回复楼层。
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
  DiscussionFetchResult? _result;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await WikidotClient.instance.fetchDiscussionComments(
      widget.pagePath,
      knownThreadUrl: widget.knownThreadUrl,
    );
    if (mounted) {
      setState(() {
        _result = res;
        _loading = false;
      });
    }
  }

  Future<void> _openLogin() async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const WikidotLoginPage()),
    );
    if (ok == true && mounted) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final glass = AppTheme.isLiquidGlass;
    final maxHeight = MediaQuery.of(context).size.height * 0.82;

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
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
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
                if (_result?.threadUrl != null)
                  IconButton(
                    tooltip: '在浏览器打开讨论帖',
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
                  onPressed: _loading ? null : _load,
                ),
              ],
            ),
          ),
          if (_result?.status == DiscussionFetchStatus.ok &&
              _result!.comments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  _FilterChip(
                    label: '全部 (${_result!.comments.length})',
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
          Expanded(child: _buildBody(context, isDark)),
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
                ? Colors.black.withValues(alpha: 0.42)
                : Colors.white.withValues(alpha: 0.62),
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

  Widget _buildBody(BuildContext context, bool isDark) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 2.5),
            SizedBox(height: 12),
            Text('正在加载讨论区…', style: TextStyle(fontSize: 13)),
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
                expired ? 'Wikidot 登录态已过期' : '登录后即可查看讨论区',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'SCP 基金会中文分部的讨论区与作者自述需要登录 Wikidot 账号后才可见。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _openLogin,
                icon: const Icon(Icons.login_rounded, size: 18),
                label: Text(expired ? '重新登录 Wikidot' : '登录 Wikidot 账号'),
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
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('重试'),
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
          _authorOnly ? '暂未匹配到作者回复' : '讨论区暂无回复',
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
            ? theme.colorScheme.primary.withValues(alpha: isDark ? 0.14 : 0.07)
            : (isDark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.black.withValues(alpha: 0.035));
        final borderColor = item.isAuthor
            ? theme.colorScheme.primary.withValues(alpha: 0.4)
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
                if (item.title.isNotEmpty && item.title != 'Re: ${widget.articleTitle}') ...[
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
