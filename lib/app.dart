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
import 'core/services/preference_service.dart';
import 'core/services/update_service.dart';
import 'core/utils/route_observer.dart';
import 'features/home/home_page.dart';
import 'features/later/later_page.dart';
import 'features/user/user_page.dart';
import 'features/user/update_dialog.dart';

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


/// 液态玻璃模式专用侧边导航栏 — 替代 Material NavigationRail，保持与底栏胶囊一致的玻璃质感与配色。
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
    final radius = extended ? 24.0 : (compactH ? 28.0 : 32.0);
    final width = extended ? 204.0 : (compactH ? 66.0 : 76.0);

    final activeFill = dark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.78);
    final activeBorder = dark
        ? Colors.white.withValues(alpha: 0.24)
        : Colors.white.withValues(alpha: 0.92);

    return SafeArea(
      right: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          compactH ? 10 : 12,
          compactH ? 10 : 12,
          4,
          compactH ? 10 : 12,
        ),
        child: lg.GlassContainer(
          width: width,
          shape: lg.LiquidRoundedSuperellipse(borderRadius: radius),
          quality: glassTheme.quality,
          padding: EdgeInsets.symmetric(
            horizontal: extended ? 10 : 6,
            vertical: compactH ? 10 : 14,
          ),
          child: Column(
            mainAxisAlignment:
                compactH && !extended ? MainAxisAlignment.center : MainAxisAlignment.start,
            children: [
              if (leadingHeader != null) leadingHeader!,
              for (int i = 0; i < _items.length; i++) ...[
                if (i > 0) SizedBox(height: compactH ? 6 : 10),
                _buildItem(
                  context,
                  index: i,
                  item: _items[i],
                  selected: i == currentIndex,
                  activeFill: activeFill,
                  activeBorder: activeBorder,
                  activeColor: t.accent,
                  inactiveColor: t.textMuted,
                  dark: dark,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildItem(
    BuildContext context, {
    required int index,
    required ({IconData icon, IconData activeIcon, String label}) item,
    required bool selected,
    required Color activeFill,
    required Color activeBorder,
    required Color activeColor,
    required Color inactiveColor,
    required bool dark,
  }) {
    final color = selected ? activeColor : inactiveColor;
    final showLabel = extended || !compactH || selected;

    return Tooltip(
      message: item.label,
      waitDuration: const Duration(milliseconds: 500),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTabChange(index),
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.spatialCurve,
          width: double.infinity,
          padding: extended
              ? const EdgeInsets.symmetric(horizontal: 14, vertical: 11)
              : EdgeInsets.symmetric(horizontal: 4, vertical: compactH ? 9 : 10),
          decoration: BoxDecoration(
            color: selected ? activeFill : Colors.transparent,
            borderRadius: BorderRadius.circular(extended ? 16 : 22),
            border: selected
                ? Border.all(color: activeBorder, width: 0.8)
                : Border.all(color: Colors.transparent, width: 0.8),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.24 : 0.06),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : const [],
          ),
          child: extended
              ? Row(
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
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      selected ? item.activeIcon : item.icon,
                      size: 22,
                      color: color,
                    ),
                    if (showLabel) ...[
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
                  ],
                ),
        ),
      ),
    );
  }
}
