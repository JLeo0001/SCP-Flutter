import 'package:flutter/material.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'core/theme/app_theme.dart';
import 'core/theme/liquid_glass.dart';
import 'core/theme/shadcn_shell.dart';
import 'core/backend/backend_service.dart';
import 'core/utils/route_observer.dart';
import 'features/home/home_page.dart';
import 'features/later/later_page.dart';
import 'features/user/user_page.dart';

/// 主应用 — 日夜切换带动画
class ScpApp extends StatefulWidget {
  const ScpApp({super.key});

  @override
  State<ScpApp> createState() => _ScpAppState();
}

class _ScpAppState extends State<ScpApp> with WidgetsBindingObserver {
  int _currentIndex = 0;
  int _themeTick = 0; // 每次主题变化 +1，触发热区外重建

  /// 底部 tab 索引通知 — 供各页面感知"回到本页"并刷新数据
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
    if (AppTheme.currentTheme == ThemeModeOption.system) {
      setState(() => _themeTick++);
    }
  }

  void _onThemeChanged() {
    if (mounted) setState(() => _themeTick++);
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        final light = lightDynamic ??
            ColorScheme.fromSeed(seedColor: const Color(0xFFF0A1A8), brightness: Brightness.light);
        final dark = darkDynamic ??
            ColorScheme.fromSeed(seedColor: const Color(0xFFF0A1A8), brightness: Brightness.dark);
        // 用 _themeTick 触发 DynamicColorBuilder 重建，但不销毁 MaterialApp
        return _ThemeApp(
          key: ValueKey('t$_themeTick'),
          lightScheme: light,
          darkScheme: dark,
          currentIndex: _currentIndex,
          onTabChange: (i) {
            setState(() => _currentIndex = i);
            _tabIndex.value = i;
          },
          pages: _pages,
        );
      },
    );
  }
}

/// 分离出来的主题 App，key 变化时整体重建=动画
class _ThemeApp extends StatelessWidget {
  final ColorScheme lightScheme;
  final ColorScheme darkScheme;
  final int currentIndex;
  final ValueChanged<int> onTabChange;
  final List<Widget> pages;

  const _ThemeApp({
    super.key,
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
      themeAnimationDuration: const Duration(milliseconds: 500),
      themeAnimationCurve: Curves.easeInOut,
      home: glass ? _buildGlassHome(context) : _buildHome(),
    );
  }

  /// 默认主题的首页壳。
  Widget _buildHome() {
    return Scaffold(
      body: IndexedStack(index: currentIndex, children: pages),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: currentIndex,
        onTap: onTabChange,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.home_outlined), activeIcon: Icon(Icons.home), label: '首页'),
          BottomNavigationBarItem(icon: Icon(Icons.bookmark_border), activeIcon: Icon(Icons.bookmark), label: '待读'),
          BottomNavigationBarItem(icon: Icon(Icons.person_outline), activeIcon: Icon(Icons.person), label: '我的'),
        ],
      ),
    );
  }

  /// 液态玻璃主题的首页壳：使用 liquid_glass_widgets 的 GlassScaffold + GlassTabBar。
  Widget _buildGlassHome(BuildContext context) {
    return lg.GlassScaffold(
      backgroundColor: Colors.transparent,
      extendBody: false,
      body: IndexedStack(index: currentIndex, children: pages),
      bottomBar: lg.GlassTabBar.bottom(
        selectedIndex: currentIndex,
        onTabSelected: onTabChange,
        tabs: const [
          lg.GlassTab(icon: Icon(Icons.home_outlined), activeIcon: Icon(Icons.home), label: '首页'),
          lg.GlassTab(icon: Icon(Icons.bookmark_border), activeIcon: Icon(Icons.bookmark), label: '待读'),
          lg.GlassTab(icon: Icon(Icons.person_outline), activeIcon: Icon(Icons.person), label: '我的'),
        ],
      ),
    );
  }

  ThemeMode _resolveThemeMode() {
    switch (AppTheme.currentTheme) {
      case ThemeModeOption.light: return ThemeMode.light;
      case ThemeModeOption.dark: return ThemeMode.dark;
      default: return ThemeMode.system;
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
        centerTitle: true, elevation: 0,
        // HIG: 控件与内容区分，导航栏融入分组背景，滚动时轻微提亮
        backgroundColor: groupedBg,
        foregroundColor: cs.onSurface,
        scrolledUnderElevation: 1,
        titleTextStyle: higText.headlineSmall,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: groupedBg, selectedItemColor: cs.primary,
        unselectedItemColor: cs.onSurfaceVariant, type: BottomNavigationBarType.fixed,
      ),
      cardTheme: CardThemeData(
        // HIG 分组列表：平面次级表面卡、连续圆角、无边框阴影
        elevation: 0,
        color: groupedCard,
        margin: const EdgeInsets.symmetric(horizontal: HIG.marginH, vertical: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HIG.cardRadius)),
      ),
      listTileTheme: ListTileThemeData(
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
        color: separator, thickness: 0.5, space: 0.5,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: cs.primary, unselectedLabelColor: cs.onSurfaceVariant,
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
        thumbColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? Colors.white : Colors.white),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? cs.primary : cs.onSurfaceVariant.withValues(alpha: 0.3)),
      ),
    );
  }
}
