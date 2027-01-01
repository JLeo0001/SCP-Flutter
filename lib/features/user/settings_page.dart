import 'package:flutter/material.dart';
import '../../core/services/preference_service.dart';
import '../../core/services/update_service.dart';
import '../../core/services/wikidot_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';
import 'update_dialog.dart';

/// 设置页 — Apple HIG Inset Grouped 分组排版
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _hideFinished = false;
  double _textSize = 16;
  bool _autoCheckUpdate = true;
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    _hideFinished = PreferenceService.getHideFinished();
    _textSize = (double.tryParse(PreferenceService.getDetailTextSize().replaceAll('px', '')) ?? 16).clamp(12, 32);
    _autoCheckUpdate = PreferenceService.getAutoCheckUpdate();
  }

  Future<void> _handleCheckUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      await checkAndPromptUpdate(context, silent: false);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  void _showFontSizeDialog() {
    double temp = _textSize;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AppGlassAlertDialog(
          title: const Text('默认阅读字号'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${temp.toInt()} px',
                style: const TextStyle(
                  fontSize: HIG.title2,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              AppGlassSlider(
                value: temp,
                min: 12,
                max: 32,
                divisions: 10,
                label: '${temp.toInt()}px',
                onChanged: (v) => setDialogState(() => temp = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            AppGlassFilledButton(
              label: '确定',
              height: 40,
              onPressed: () {
                PreferenceService.setDetailTextSize('${temp.toInt()}px');
                setState(() => _textSize = temp);
                Navigator.pop(ctx);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final marginH = context.higHorizontalMargin;
    final glass = context.liquidGlass.enabled;
    return Scaffold(
      extendBodyBehindAppBar: glass,
      appBar: AppGlassAppBar(title: const Text('阅读设置')),
      body: Builder(
        builder: (bodyCtx) => SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            marginH,
            16 + bodyCtx.glassFloatingTopInset,
            marginH,
            32 + MediaQuery.paddingOf(bodyCtx).bottom,
          ),
        child: HigContentContainer(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const HigSectionHeader(title: '列表与显示'),
              HigGroupedSection(
                dividerIndent: 16,
                children: [
                  AppGlassSwitchTile(
                    title: const Text('隐藏已读文档'),
                    subtitle: const Text('在列表中隐藏已标记为已读的文档'),
                    value: _hideFinished,
                    onChanged: (v) {
                      PreferenceService.setHideFinished(v);
                      setState(() => _hideFinished = v);
                    },
                  ),
                  AppGlassListTile(
                    title: const Text('字体大小'),
                    subtitle: Text('当前: ${_textSize.toInt()} px'),
                    trailing: const Icon(Icons.chevron_right, size: 18),
                    onTap: _showFontSizeDialog,
                  ),
                  AppGlassListTile(
                    title: const Text('简体 / 繁体'),
                    subtitle: Text(
                      PreferenceService.getHanzType() == 0 ? '简体中文' : '繁体中文',
                    ),
                    trailing: const Icon(Icons.swap_horiz, size: 20),
                    onTap: () {
                      final newType =
                          PreferenceService.getHanzType() == 0 ? 1 : 0;
                      PreferenceService.setHanzType(newType);
                      setState(() {});
                    },
                  ),
                ],
              ),
              const SizedBox(height: HIG.groupSpacing),
              const HigSectionHeader(title: '在线数据源（自动测速切换）'),
              ValueListenableBuilder<WikidotSourceSnapshot>(
                valueListenable: WikidotClient.instance.sourceNotifier,
                builder: (context, snap, _) {
                  final cs = Theme.of(context).colorScheme;
                  return HigGroupedSection(
                    dividerIndent: 16,
                    children: [
                      for (final status in snap.statuses)
                        _buildMirrorTile(
                          context,
                          cs,
                          status,
                          isActive: status.endpoint.domain == snap.activeDomain,
                        ),
                      AppGlassListTile(
                        title: Text(snap.probing ? '正在后台测速…' : '立即测速并择优切换'),
                        subtitle: Text(
                          snap.lastProbeAt == null
                              ? '应用会在后台定期自动测速，异常时自动切换备用源'
                              : '上次测速: ${_formatTime(snap.lastProbeAt!)} · 当前优先: ${snap.activeDomain}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: snap.probing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: AppGlassCircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(Icons.speed_rounded, size: 20, color: cs.primary),
                        onTap: snap.probing
                            ? null
                            : () => WikidotClient.instance.probeAllMirrors(force: true),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: HIG.groupSpacing),
              const HigSectionHeader(title: '应用更新'),
              Builder(
                builder: (context) {
                  final cs = Theme.of(context).colorScheme;
                  final source = UpdateService.instance.selectedSource;
                  return HigGroupedSection(
                    dividerIndent: 16,
                    children: [
                      AppGlassSwitchTile(
                        title: const Text('启动时自动检查更新'),
                        subtitle: const Text('仅比对 GitHub Releases 最新正式版，有新版时提示'),
                        value: _autoCheckUpdate,
                        onChanged: (v) {
                          PreferenceService.setAutoCheckUpdate(v);
                          setState(() => _autoCheckUpdate = v);
                        },
                      ),
                      AppGlassListTile(
                        title: const Text('更新下载源'),
                        subtitle: Text(
                          '${source.name} · ${source.displayUrl}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: () async {
                          final picked = await showDownloadSourcePicker(context);
                          if (picked != null && mounted) {
                            setState(() {});
                          }
                        },
                      ),
                      AppGlassListTile(
                        title: Text(_checkingUpdate ? '正在检查更新…' : '立即检查更新'),
                        subtitle: const Text('手动检查 GitHub Releases 最新正式版'),
                        trailing: _checkingUpdate
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: AppGlassCircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(Icons.system_update_rounded, size: 20, color: cs.primary),
                        onTap: _checkingUpdate ? null : _handleCheckUpdate,
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }
  Widget _buildMirrorTile(
    BuildContext context,
    ColorScheme cs,
    WikidotMirrorStatus status, {
    required bool isActive,
  }) {
    final Color badgeColor;
    final String badgeText;
    if (status.reachable == true && status.latencyMs != null) {
      final ms = status.latencyMs!;
      badgeText = '$ms ms';
      badgeColor = ms < 600
          ? const Color(0xFF2E9E5B)
          : (ms < 1500 ? const Color(0xFFE08B19) : Colors.redAccent);
    } else if (status.reachable == false) {
      badgeText = '不可达';
      badgeColor = Colors.redAccent;
    } else {
      badgeText = '待测速';
      badgeColor = cs.onSurfaceVariant;
    }

    return AppGlassListTile(
      title: Row(
        children: [
          Flexible(
            child: Text(
              status.endpoint.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isActive) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '当前使用',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: cs.primary,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        status.endpoint.domain,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: badgeColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          badgeText,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: badgeColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
}
