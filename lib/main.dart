import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'core/services/preference_service.dart';
import 'core/services/database_helper.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/permissions.dart';
import 'app.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 预热液态玻璃着色器，避免首帧回退。
  await LiquidGlassWidgets.initialize();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  await PreferenceService.init();
  AppTheme.init();

  // 预初始化数据库
  try {
    await DatabaseHelper.getCatalogDb();
    await DatabaseHelper.getDataDb();
  } catch (_) {}

  // 后台申请存储权限（静默，不阻塞）
  if (!await hasStoragePermission()) {
    requestStoragePermission();
  }

  runApp(LiquidGlassWidgets.wrap(
    theme: const GlassThemeData.ios27(),
    brightnessResolver: Theme.maybeBrightnessOf,
    child: const ScpApp(),
  ));
}
