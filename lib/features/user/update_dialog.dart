import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/services/preference_service.dart';
import '../../core/services/update_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';

/// 统一检查更新并按需弹窗：
/// - [silent] = true（自动检查）：有新正式版才弹出更新提示，无更新或网络异常均不显示任何提示
/// - [silent] = false（手动检查）：无更新或失败时通过 SnackBar 明确反馈
Future<void> checkAndPromptUpdate(
  BuildContext context, {
  required bool silent,
}) async {
  final result = await UpdateService.instance.checkForUpdate(
    respectIgnored: silent,
  );
  if (!context.mounted) return;

  if (result.hasUpdate && result.release != null) {
    await showAppUpdateDialog(context, result.release!, isAuto: silent);
    return;
  }

  if (silent) return;

  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        result.error ?? '当前已是最新版本 (v${result.currentVersion})',
      ),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// 弹出「发现新版本」更新对话框（双主题 HIG + 液态玻璃适配，内置下载源切换）
Future<void> showAppUpdateDialog(
  BuildContext context,
  ReleaseUpdateInfo info, {
  bool isAuto = false,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _UpdateDialog(info: info, isAuto: isAuto),
  );
}

/// 弹出下载源选择底部表单（Apple HIG Inset Grouped 风格，适配默认与液态玻璃主题）
Future<UpdateDownloadSource?> showDownloadSourcePicker(BuildContext context) {
  final current = UpdateService.instance.selectedSource;
  return showAppGlassBottomSheet<UpdateDownloadSource>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      final glass = ctx.liquidGlass.enabled;
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final cardBg = glass
          ? cs.surface.withValues(alpha: isDark ? 0.84 : 0.88)
          : cs.surfaceContainerLowest;
      final dividerColor = cs.outlineVariant.withValues(alpha: isDark ? 0.32 : 0.45);

      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
                child: Row(
                  children: [
                    Text(
                      '选择更新下载源',
                      style: TextStyle(
                        fontSize: HIG.title3,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: Container(
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: dividerColor, width: 0.6),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < UpdateService.downloadSources.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 0.5,
                              thickness: 0.5,
                              indent: 16,
                              color: dividerColor,
                            ),
                          _buildSourceOption(
                            ctx,
                            cs,
                            UpdateService.downloadSources[i],
                            selected: UpdateService.downloadSources[i].id == current.id,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Widget _buildSourceOption(
  BuildContext ctx,
  ColorScheme cs,
  UpdateDownloadSource source, {
  required bool selected,
}) {
  return InkWell(
    onTap: () {
      HapticFeedback.selectionClick();
      UpdateService.instance.selectSource(source.id);
      Navigator.pop(ctx, source);
    },
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  source.name,
                  style: TextStyle(
                    fontSize: HIG.body,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? cs.primary : cs.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  source.displayUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: HIG.footnote,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (selected)
            Icon(Icons.check_circle_rounded, size: 20, color: cs.primary),
        ],
      ),
    ),
  );
}

class _UpdateDialog extends StatefulWidget {
  final ReleaseUpdateInfo info;
  final bool isAuto;

  const _UpdateDialog({required this.info, required this.isAuto});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  late UpdateDownloadSource _source = UpdateService.instance.selectedSource;

  String _formatSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  Future<void> _startDownload() async {
    final targetUrl = widget.info.resolvedDownloadUrl(_source);
    final uri = Uri.tryParse(targetUrl);
    if (uri == null) return;
    Navigator.of(context).pop();
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final info = widget.info;
    final sizeText = _formatSize(info.assetSizeBytes);

    return AppGlassAlertDialog(
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.system_update_rounded, size: 20, color: cs.primary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('发现新版本', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text(
                  'v${info.currentVersion} → v${info.latestVersion}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (info.assetName != null && info.assetName!.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.android_rounded, size: 16, color: cs.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      info.assetName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: cs.onSurface),
                    ),
                  ),
                  if (sizeText.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      sizeText,
                      style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (info.releaseNotes.isNotEmpty) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: SingleChildScrollView(
                child: Text(
                  info.releaseNotes,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: cs.onSurface.withValues(alpha: 0.88),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ] else ...[
            Text(
              'GitHub Releases 已发布最新正式版 ${info.tagName}，建议更新以获取最新功能与体验优化。',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: cs.onSurface.withValues(alpha: 0.85),
              ),
            ),
            const SizedBox(height: 14),
          ],
          // 下载源选择器
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () async {
              final picked = await showDownloadSourcePicker(context);
              if (picked != null && mounted) {
                setState(() => _source = picked);
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: cs.primary.withValues(alpha: 0.22),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.cloud_download_outlined, size: 17, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '下载源 · ${_source.name}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                        Text(
                          _source.displayUrl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '切换',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 16, color: cs.primary),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        if (widget.isAuto)
          TextButton(
            onPressed: () {
              PreferenceService.setIgnoredUpdateVersion(info.latestVersion);
              Navigator.of(context).pop();
            },
            child: Text(
              '忽略此版',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('稍后再说'),
        ),
        AppGlassFilledButton(
          label: '立即下载',
          onPressed: _startDownload,
        ),
      ],
    );
  }
}
