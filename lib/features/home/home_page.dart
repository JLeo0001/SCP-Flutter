import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';
import 'home_page_content.dart';
import '../search/search_page.dart';
import '../direct/direct_page.dart';
import '../random/random_page.dart';

/// 首页 — 搜索框占顶栏，遵循 Apple HIG 44pt 触控高度与控件分层规范
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final glass = context.liquidGlass.enabled;
    return Scaffold(
      extendBodyBehindAppBar: glass,
      appBar: AppGlassAppBar(
        title: AppPressable(
          pressedScale: 0.98,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SearchPage()),
          ),
          child: _searchField(context, cs),
        ),
        actions: [
          AppGlassIconButton(
            icon: const Icon(Icons.tag),
            tooltip: '编号直达',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DirectPage()),
            ),
          ),
          AppGlassIconButton(
            icon: const Icon(Icons.shuffle),
            tooltip: '随机',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const RandomPage()),
            ),
          ),
        ],
      ),
      body: const HomePageContent(),
    );
  }

  /// 搜索框：最小高度 40-44pt 保证易触达，液态玻璃模式下使用玻璃容器。
  Widget _searchField(BuildContext context, ColorScheme cs) {
    final glass = context.liquidGlass.enabled;
    final content = Row(
      children: [
        Icon(Icons.search, size: 18, color: cs.onSurface.withValues(alpha: 0.55)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '搜索SCP文章…',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: HIG.subhead,
              color: cs.onSurface.withValues(alpha: 0.45),
            ),
          ),
        ),
      ],
    );
    if (!glass) {
      return Container(
        height: 40,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: content,
      );
    }
    return lg.GlassContainer(
      height: 40,
      shape: const lg.LiquidRoundedSuperellipse(borderRadius: 20),
      quality: context.liquidGlass.quality,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: content,
    );
  }
}
