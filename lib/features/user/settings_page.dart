import 'package:flutter/material.dart';
import '../../core/services/preference_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';

/// 设置页 — Apple HIG Inset Grouped 分组排版
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _hideFinished = false;
  double _textSize = 16;

  @override
  void initState() {
    super.initState();
    _hideFinished = PreferenceService.getHideFinished();
    _textSize = (double.tryParse(PreferenceService.getDetailTextSize().replaceAll('px', '')) ?? 16).clamp(12, 32);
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
            ],
          ),
          ),
        ),
      ),
    );
  }
}
