import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'core/theme/app_motion.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/hig_layout.dart';
import 'core/theme/liquid_glass.dart';
import 'core/theme/shadcn_shell.dart';
import 'core/backend/backend_service.dart';
import 'core/services/native_reader_bridge.dart';
import 'core/services/webdav_sync_service.dart';
import 'features/detail/detail_page.dart';

import 'core/services/preference_service.dart';
import 'core/services/update_service.dart';
import 'core/utils/route_observer.dart';
import 'features/home/home_page.dart';
import 'features/later/later_page.dart';
import 'features/user/user_page.dart';
import 'features/user/update_dialog.dart';

final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

/// 主应用 — 支持平滑日夜/风格切换、HIG 尺寸类别自适应导航与统一流体动效
class ScpApp extends StatefulWidget {
  const ScpApp({super.key});

  @override
  State<ScpApp> createState() => _ScpAppState();
}

class _ScpAppState extends State<ScpApp> with WidgetsBindingObserver {
  int _currentIndex = 0;

  /// 底部/侧边 tab 索引通知 — 供各页面感知「回到本页」并刷新数据
  final ValueNotifier<int> _tabIndex = ValueNotifier<int>(0);

  
  late final List<Widget> _pages = [
    const HomePage(),
    const LaterPage(),
    UserPage(tabIndex: _tabIndex),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppTheme.setOnChanged(_onThemeChanged);
    // 启动嵌入式后端
    BackendService.instance.init();
    WebDavSyncService.instance.autoBackupIfDue();
    NativeReaderBridge.bindHomeWidgetActions(_handleWidgetAction);
  }


  Future<void> _handleWidgetAction(
    String action,
    String link,
    String title,
  ) async {
    final nav = _navKey.currentState;
    if (nav == null) return;
    if (action == 'continue' && link.isNotEmpty) {
      nav.push(MaterialPageRoute(
        builder: (_) => DetailPage(
          link: link,
          title: title.isNotEmpty ? title : link,
        ),
      ));
    } else if (action == 'random') {
      try {
        final item = await BackendService.instance.getRandom();
        _navKey.currentState?.push(MaterialPageRoute(
          builder: (_) => DetailPage(
            link: item.link,
            title: item.title,
          ),
        ));
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppTheme.setOnChanged(() {});
    _tabIndex.dispose();
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (AppTheme.currentTheme == ThemeModeOption.system && mounted) {
      setState(() {});
    }
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  void _handleTabChange(int i) {
    if (i == _currentIndex) return;
    HapticFeedback.selectionClick();
    setState(() => _currentIndex = i);
    _tabIndex.value = i;
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        final light = lightDynamic ??
            ColorScheme.fromSeed(
              seedColor: const Color(0xFFF0A1A8),
              brightness: Brightness.light,
            );
        final dark = darkDynamic ??
            ColorScheme.fromSeed(
              seedColor: const Color(0xFFF0A1A8),
              brightness: Brightness.dark,
            );
        // 不使用变化 key 销毁 MaterialApp，保留导航栈与状态，同时激活平滑主题插值动画。
        return _ThemeApp(
          lightScheme: light,
          darkScheme: dark,
          currentIndex: _currentIndex,
          onTabChange: _handleTabChange,
          pages: _pages,
        );
      },
    );
  }
}

/// 主题壳：响应外观模式与风格切换，并提供 HIG 自适应导航（紧凑底栏 / 宽屏侧栏）。
class _ThemeApp extends StatelessWidget {
  final ColorScheme lightScheme;
  final ColorScheme darkScheme;
  final int currentIndex;
  final ValueChanged<int> onTabChange;
  final List<Widget> pages;

  const _ThemeApp({
    required this.lightScheme,
    required this.darkScheme,
    required this.currentIndex,
    required this.onTabChange,
    required this.pages,
  });

  @override
  Widget build(BuildContext context) {
    final glass = AppTheme.isLiquidGlass;
    return MaterialApp(
      navigatorKey: _navKey,
      title: 'SCP基金会',
      debugShowCheckedModeBanner: false,
      navigatorObservers: [RouteObservers.observer],
      theme: _buildThemeData(lightScheme, Brightness.light, glass),
      darkTheme: _buildThemeData(darkScheme, Brightness.dark, glass),
      themeMode: _resolveThemeMode(),
      // 液态玻璃背景放在 Navigator 之上，所有 push 出来的页面都能透出同一张背景。
      builder: (context, child) {
        final content = AppShadShell(child: child ?? const SizedBox.shrink());
        if (!AppTheme.isLiquidGlass) return content;
        return LiquidGlassBackdrop(child: content);
      },
      themeAnimationDuration: AppMotion.theme,
      themeAnimationCurve: AppMotion.effectsCurve,
      home: _AdaptiveHomeShell(
        glass: glass,
        currentIndex: currentIndex,
        onTabChange: onTabChange,
        pages: pages,
      ),
    );
  }

  ThemeMode _resolveThemeMode() {
    switch (AppTheme.currentTheme) {
      case ThemeModeOption.light:
        return ThemeMode.light;
      case ThemeModeOption.dark:
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  ThemeData _buildThemeData(ColorScheme cs, Brightness brightness, bool glass) {
    if (glass) return buildLiquidGlassTheme(cs, brightness);
    final dark = brightness == Brightness.dark;
    // HIG 布局令牌：系统分组背景 + 次级分组表面 + 细分隔线
    final groupedBg = HIG.groupedBg(brightness);
    final groupedCard = HIG.groupedCard(brightness);
    final separator = HIG.separator(brightness);
    // iOS 字阶（SF Pro 尺度）映射到 Material TextTheme
    final baseText = ThemeData(brightness: brightness).textTheme;
    final higText = baseText.copyWith(
      displayLarge: baseText.displayLarge?.copyWith(fontSize: HIG.largeTitle, fontWeight: FontWeight.w700, letterSpacing: 0.37),
      displayMedium: baseText.displayMedium?.copyWith(fontSize: HIG.title1, fontWeight: FontWeight.w700, letterSpacing: 0.36),
      displaySmall: baseText.displaySmall?.copyWith(fontSize: HIG.title2, fontWeight: FontWeight.w700, letterSpacing: 0.35),
      headlineLarge: baseText.headlineLarge?.copyWith(fontSize: HIG.title2, fontWeight: FontWeight.w700),
      headlineMedium: baseText.headlineMedium?.copyWith(fontSize: HIG.title3, fontWeight: FontWeight.w600),
      headlineSmall: baseText.headlineSmall?.copyWith(fontSize: HIG.headline, fontWeight: FontWeight.w600),
      titleLarge: baseText.titleLarge?.copyWith(fontSize: HIG.headline, fontWeight: FontWeight.w600),
      titleMedium: baseText.titleMedium?.copyWith(fontSize: HIG.callout, fontWeight: FontWeight.w600),
      titleSmall: baseText.titleSmall?.copyWith(fontSize: HIG.subhead, fontWeight: FontWeight.w600),
      bodyLarge: baseText.bodyLarge?.copyWith(fontSize: HIG.body),
      bodyMedium: baseText.bodyMedium?.copyWith(fontSize: HIG.callout),
      bodySmall: baseText.bodySmall?.copyWith(fontSize: HIG.footnote),
      labelLarge: baseText.labelLarge?.copyWith(fontSize: HIG.subhead, fontWeight: FontWeight.w600),
      labelMedium: baseText.labelMedium?.copyWith(fontSize: HIG.caption1),
      labelSmall: baseText.labelSmall?.copyWith(fontSize: HIG.caption2),
    ).apply(bodyColor: cs.onSurface, displayColor: cs.onSurface);

    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      textTheme: higText,
      pageTransitionsTheme: appPageTransitionsTheme,
      scaffoldBackgroundColor: groupedBg,
      appBarTheme: AppBarTheme(
        centerTitle: true,
        elevation: 0,
        // HIG: 控件与内容区分，导航栏融入分组背景，滚动时轻微提亮
        backgroundColor: groupedBg,
        foregroundColor: cs.onSurface,
        scrolledUnderElevation: 1,
        surfaceTintColor: cs.surfaceTint,
        titleTextStyle: higText.headlineSmall,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: groupedCard,
        surfaceTintColor: Colors.transparent,
        indicatorColor: cs.primaryContainer,
        elevation: 0,
        height: 64,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: groupedCard,
        indicatorColor: cs.primaryContainer,
        selectedIconTheme: IconThemeData(color: cs.primary),
        unselectedIconTheme: IconThemeData(color: cs.onSurfaceVariant),
        selectedLabelTextStyle: TextStyle(
          fontSize: HIG.caption1,
          fontWeight: FontWeight.w600,
          color: cs.primary,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontSize: HIG.caption1,
          color: cs.onSurfaceVariant,
        ),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: groupedCard,
        selectedItemColor: cs.primary,
        unselectedItemColor: cs.onSurfaceVariant,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        // HIG 分组列表：平面次级表面卡、连续圆角、无边框阴影
        elevation: 0,
        color: groupedCard,
        margin: const EdgeInsets.symmetric(horizontal: HIG.marginH, vertical: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HIG.cardRadius)),
      ),
      listTileTheme: ListTileThemeData(
        minTileHeight: HIG.minRowHeight,
        contentPadding: const EdgeInsets.symmetric(horizontal: HIG.marginH),
        iconColor: cs.onSurfaceVariant,
        titleTextStyle: TextStyle(fontSize: HIG.subhead, fontWeight: FontWeight.w400, color: cs.onSurface),
        subtitleTextStyle: TextStyle(fontSize: HIG.footnote, color: cs.onSurfaceVariant),
        dense: false,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: groupedCard,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HIG.dialogRadius)),
        titleTextStyle: TextStyle(fontSize: HIG.headline, fontWeight: FontWeight.w600, color: cs.onSurface),
        contentTextStyle: TextStyle(fontSize: HIG.subhead, color: cs.onSurface),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: dark ? const Color(0xFF2C2C2E) : const Color(0xFF1D1D1F),
        contentTextStyle: TextStyle(fontSize: HIG.subhead, color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HIG.cardRadius)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: groupedCard,
        showDragHandle: false,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(HIG.sheetRadius)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: separator,
        thickness: 0.5,
        space: 0.5,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: cs.primary,
        unselectedLabelColor: cs.onSurfaceVariant,
        indicatorColor: cs.primary,
        dividerColor: separator,
      ),
      radioTheme: RadioThemeData(fillColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? cs.primary : cs.onSurfaceVariant)),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? cs.primary : Colors.transparent),
        side: BorderSide(color: cs.onSurfaceVariant, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) => Colors.white),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? cs.primary : cs.onSurfaceVariant.withValues(alpha: 0.3)),
      ),
    );
  }
}

/// HIG 自适应导航壳：
/// - 紧凑宽度（手机竖屏）：底部 Tab 栏（液态玻璃使用 GlassTabBar.bottom，默认使用 M3 NavigationBar）
/// - 常规宽屏（平板/横屏/桌面）：自动切换为左侧 Sidebar（NavigationRail），遵循 Apple HIG Layout 建议
class _AdaptiveHomeShell extends StatefulWidget {
  const _AdaptiveHomeShell({
    required this.glass,
    required this.currentIndex,
    required this.onTabChange,
    required this.pages,
  });

  final bool glass;
  final int currentIndex;
  final ValueChanged<int> onTabChange;
  final List<Widget> pages;

  @override
  State<_AdaptiveHomeShell> createState() => _AdaptiveHomeShellState();
}

class _AdaptiveHomeShellState extends State<_AdaptiveHomeShell> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduleAutoUpdateCheck();
    });
  }

  Future<void> _scheduleAutoUpdateCheck() async {
    if (!PreferenceService.getAutoCheckUpdate()) return;
    if (UpdateService.instance.hasAutoChecked) return;
    UpdateService.instance.markAutoChecked();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    await checkAndPromptUpdate(context, silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final glass = widget.glass;
    final currentIndex = widget.currentIndex;
    final onTabChange = widget.onTabChange;
    final body =
        AppAnimatedTabSwitcher(index: currentIndex, children: widget.pages);

    if (context.useSidebarNavigation) {
      return _buildSidebarShell(context, body);
    }

    if (glass) {
      return lg.GlassScaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        edgeFade: true,
        edgeStyle: lg.GlassScrollEdgeStyle.soft,
        body: body,
        bottomBar: lg.GlassTabBar.bottom(
          selectedIndex: currentIndex,
          onTabSelected: onTabChange,
          quality: context.liquidGlass.quality,
          tabs: const [
            lg.GlassTab(icon: Icon(Icons.home_outlined), activeIcon: Icon(Icons.home), label: '首页'),
            lg.GlassTab(icon: Icon(Icons.bookmark_border), activeIcon: Icon(Icons.bookmark), label: '待读'),
            lg.GlassTab(icon: Icon(Icons.person_outline), activeIcon: Icon(Icons.person), label: '我的'),
          ],
        ),
      );
    }

    final brightness = Theme.of(context).brightness;
    return Scaffold(
      body: body,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: HIG.separator(brightness), width: 0.5),
          ),
        ),
        child: NavigationBar(
          selectedIndex: currentIndex,
          onDestinationSelected: onTabChange,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: '首页',
            ),
            NavigationDestination(
              icon: Icon(Icons.bookmark_border),
              selectedIcon: Icon(Icons.bookmark),
              label: '待读',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: '我的',
            ),
          ],
        ),
      ),
    );
  }

  /// 宽屏与手机横屏侧边栏布局（Apple HIG Sidebar）：
  /// - 手机横屏 / 中等宽屏：紧凑 NavigationRail（短高屏居中排布，避免底栏占用纵向空间）
  /// - 大屏平板 / 桌面（>= 1024pt）：展开式 Sidebar（图标 + 文字并排 + 顶部品牌标头）
  Widget _buildSidebarShell(BuildContext context, Widget body) {
    final glass = widget.glass;
    final currentIndex = widget.currentIndex;
    final onTabChange = widget.onTabChange;
    final extended = context.useExtendedSidebar;
    final compactH = context.isCompactHeight;
    final cs = Theme.of(context).colorScheme;

    final Widget? leadingHeader = extended
        ? Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/icons/scp.png',
                    width: 30,
                    height: 30,
                    errorBuilder: (_, __, ___) => Icon(
                      Icons.shield_outlined,
                      size: 26,
                      color: cs.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  'SCP 基金会',
                  style: TextStyle(
                    fontSize: HIG.headline,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                    letterSpacing: -0.2,
                  ),
                ),
              ],
            ),
          )
        : null;

    final rail = NavigationRail(
      extended: extended,
      minWidth: compactH ? 64 : 76,
      minExtendedWidth: 204,
      groupAlignment: compactH ? 0.0 : -0.85,
      leading: leadingHeader,
      selectedIndex: currentIndex,
      onDestinationSelected: onTabChange,
      labelType: extended
          ? NavigationRailLabelType.none
          : (compactH
              ? NavigationRailLabelType.selected
              : NavigationRailLabelType.all),
      backgroundColor: glass ? Colors.transparent : null,
      destinations: const [
        NavigationRailDestination(
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home),
          label: Text('首页'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.bookmark_border),
          selectedIcon: Icon(Icons.bookmark),
          label: Text('待读'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person),
          label: Text('我的'),
        ),
      ],
    );

    final sidebar = glass
        ? _LiquidGlassSidebar(
            extended: extended,
            compactH: compactH,
            currentIndex: currentIndex,
            onTabChange: onTabChange,
            leadingHeader: leadingHeader,
          )
        : SafeArea(
            right: false,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                rail,
                const VerticalDivider(width: 0.5, thickness: 0.5),
              ],
            ),
          );

    return Scaffold(
      backgroundColor: glass ? Colors.transparent : null,
      body: Row(
        children: [
          sidebar,
          Expanded(child: body),
        ],
      ),
    );
  }
}


/// 液态玻璃模式专用侧边导航栏 — 与竖屏 GlassTabBar.bottom 保持一致的悬浮玻璃胶囊与滑动指示器风格。
class _LiquidGlassSidebar extends StatelessWidget {
  const _LiquidGlassSidebar({
    required this.extended,
    required this.compactH,
    required this.currentIndex,
    required this.onTabChange,
    this.leadingHeader,
  });

  final bool extended;
  final bool compactH;
  final int currentIndex;
  final ValueChanged<int> onTabChange;
  final Widget? leadingHeader;

  static const _items = [
    (icon: Icons.home_outlined, activeIcon: Icons.home, label: '首页'),
    (icon: Icons.bookmark_border, activeIcon: Icons.bookmark, label: '待读'),
    (icon: Icons.person_outline, activeIcon: Icons.person, label: '我的'),
  ];

  @override
  Widget build(BuildContext context) {
    final glassTheme = context.liquidGlass;
    final t = glassTheme.tokens;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // 与 GlassTabBar.bottom 对齐的配色与指示器透明度
    final activeColor = t.accent;
    final inactiveColor = dark
        ? Colors.white.withValues(alpha: 0.84)
        : Colors.black.withValues(alpha: 0.72);
    final indicatorColor = dark
        ? Colors.black.withValues(alpha: 0.30)
        : Colors.black.withValues(alpha: 0.08);

    if (extended) {
      return SafeArea(
        right: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
          child: lg.GlassContainer(
            width: 204,
            shape: const lg.LiquidRoundedSuperellipse(borderRadius: 28),
            quality: glassTheme.quality,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (leadingHeader != null) leadingHeader!,
                for (int i = 0; i < _items.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  _buildExtendedItem(
                    index: i,
                    item: _items[i],
                    selected: i == currentIndex,
                    activeColor: activeColor,
                    inactiveColor: inactiveColor,
                    indicatorColor: indicatorColor,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    // 横屏紧凑态：紧贴 3 个 Tab 的悬浮竖向玻璃胶囊，与竖屏 GlassTabBar.bottom 互为横竖镜像
    const double outerRadius = 32.0;
    const double innerPad = 4.0;
    final double barWidth = compactH ? 68.0 : 74.0;
    final double itemHeight = compactH ? 62.0 : 68.0;
    final double totalHeight = itemHeight * _items.length;

    return SafeArea(
      right: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(compactH ? 10 : 12, 8, 4, 8),
        child: Center(
          widthFactor: 1.0,
          child: lg.GlassContainer(
            width: barWidth,
            shape: const lg.LiquidRoundedSuperellipse(borderRadius: outerRadius),
            quality: glassTheme.quality,
            padding: const EdgeInsets.all(innerPad),
            child: SizedBox(
              height: totalHeight,
              child: Stack(
                children: [
                  // 与 GlassTabBar.bottom 一致的平滑滑动半透明指示器胶囊
                  AnimatedPositioned(
                    duration: AppMotion.medium,
                    curve: AppMotion.spatialCurve,
                    top: currentIndex * itemHeight,
                    left: 0,
                    right: 0,
                    height: itemHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: indicatorColor,
                        borderRadius: BorderRadius.circular(outerRadius - innerPad),
                      ),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (int i = 0; i < _items.length; i++)
                        SizedBox(
                          height: itemHeight,
                          width: double.infinity,
                          child: _buildCompactItem(
                            index: i,
                            item: _items[i],
                            selected: i == currentIndex,
                            activeColor: activeColor,
                            inactiveColor: inactiveColor,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactItem({
    required int index,
    required ({IconData icon, IconData activeIcon, String label}) item,
    required bool selected,
    required Color activeColor,
    required Color inactiveColor,
  }) {
    final color = selected ? activeColor : inactiveColor;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTabChange(index),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            selected ? item.activeIcon : item.icon,
            size: 22,
            color: color,
          ),
          const SizedBox(height: 3),
          Text(
            item.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExtendedItem({
    required int index,
    required ({IconData icon, IconData activeIcon, String label}) item,
    required bool selected,
    required Color activeColor,
    required Color inactiveColor,
    required Color indicatorColor,
  }) {
    final color = selected ? activeColor : inactiveColor;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTabChange(index),
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.spatialCurve,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? indicatorColor : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Icon(
              selected ? item.activeIcon : item.icon,
              size: 22,
              color: color,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: HIG.subhead,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
