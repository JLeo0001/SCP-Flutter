import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'core/services/preference_service.dart';
import 'core/services/database_helper.dart';
import 'core/services/wikidot_client.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/permissions.dart';
import 'app.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // HIG 边缘延展：全屏内容可延伸至状态栏与手势条下方，由 SafeArea 保护交互区。
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
  ));

  // 并行初始化着色器预热与偏好设置，缩短冷启动首帧等待时间。
  await Future.wait<void>([
    LiquidGlassWidgets.initialize(),
    PreferenceService.init(),
  ]);
  AppTheme.init();

  // 数据库预热改为后台并行执行，不阻塞首帧渲染（所有查询均懒初始化且幂等）。
  unawaited(
    Future.wait<dynamic>([
      DatabaseHelper.getCatalogDb(),
      DatabaseHelper.getDataDb(),
    ]).catchError((_) => <dynamic>[]),
  );

  // 后台启动在线数据源自动测速与择优切换（静默，不阻塞首帧）
  WikidotClient.instance.startAutoProbe();

  // 后台申请存储权限（静默，不阻塞）
  unawaited(() async {
    try {
      if (!await hasStoragePermission()) {
        await requestStoragePermission();
      }
    } catch (_) {}
  }());

  runApp(LiquidGlassWidgets.wrap(
    theme: const GlassThemeData.ios27(),
    brightnessResolver: Theme.maybeBrightnessOf,
    child: const ScpApp(),
  ));
}
