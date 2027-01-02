import '../models/favorite_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 偏好设置服务 — 所有持久化配置
class PreferenceService {
  static late SharedPreferences _prefs;
  static bool _initialized = false;

  static Future<void> init() async {
    if (!_initialized) {
      _prefs = await SharedPreferences.getInstance();
      _initialized = true;
      _migrateThemeSettings();
    }
  }

  /// 旧版本把「液态玻璃」存成了 currentTheme = 3。
  /// 现在拆成两项：currentTheme（0 跟随系统 / 1 日间 / 2 夜间）+ theme_style（0 默认 / 1 液态玻璃）。
  static void _migrateThemeSettings() {
    if (_prefs.containsKey('theme_style')) return;
    final legacy = _prefs.getInt('currentTheme') ?? 0;
    if (legacy == 3) {
      _prefs.setInt('currentTheme', 0);
      _prefs.setInt('theme_style', 1);
    } else {
      _prefs.setInt('theme_style', 0);
    }
  }

  // ═══════════════════════════════════════
  //  阅读设置
  // ═══════════════════════════════════════

  // ── 字号 ──
  static String getDetailTextSize() => _prefs.getString('detail_text_size') ?? '16px';
  static void setDetailTextSize(String v) => _prefs.setString('detail_text_size', v);

  // ── 字体 ──
  static int getFontFamily() => _prefs.getInt('font_family') ?? 0; // 0=系统 1=衬线 2=等宽
  static void setFontFamily(int v) => _prefs.setInt('font_family', v);

  // ── 行高 ──
  static double getLineHeight() => _prefs.getDouble('line_height') ?? 1.8;
  static void setLineHeight(double v) => _prefs.setDouble('line_height', v);

  // ── 显示图片 ──

  // ── 显示图片 ──
  static bool getShowImages() => _prefs.getBool('show_images') ?? true;
  static void setShowImages(bool v) => _prefs.setBool('show_images', v);

  // ── 自动滚动 ──
  static bool getAutoScroll() => _prefs.getBool('auto_scroll') ?? false;
  static void setAutoScroll(bool v) => _prefs.setBool('auto_scroll', v);
  static double getAutoScrollSpeed() => _prefs.getDouble('auto_scroll_speed') ?? 2.0;
  static void setAutoScrollSpeed(double v) => _prefs.setDouble('auto_scroll_speed', v);

  // ── 离线朗读（绿豆 TTS） ──
  static String getTtsVoice() => _prefs.getString('tts_voice') ?? 'lvdou';
  static void setTtsVoice(String v) => _prefs.setString('tts_voice', v);

  static double getTtsSpeed() => _prefs.getDouble('tts_speed') ?? 1.0;
  static void setTtsSpeed(double v) => _prefs.setDouble('tts_speed', v);

  static double getTtsPitch() => _prefs.getDouble('tts_pitch') ?? 0.0;
  static void setTtsPitch(double v) => _prefs.setDouble('tts_pitch', v);

  // ── 常亮(防止休眠) ──
  static bool getKeepScreenOn() => _prefs.getBool('keep_screen_on') ?? false;
  static void setKeepScreenOn(bool v) => _prefs.setBool('keep_screen_on', v);

  // ── 全屏阅读 ──
  static bool getFullScreen() => _prefs.getBool('full_screen') ?? false;
  static void setFullScreen(bool v) => _prefs.setBool('full_screen', v);

  // ── 保留原样式 ──
  static bool getKeepOriginalStyle() => _prefs.getBool('keep_original_style') ?? false;
  static void setKeepOriginalStyle(bool v) => _prefs.setBool('keep_original_style', v);
  static int getHanzType() => _prefs.getInt('detail_hanz_type') ?? 0;
  static void setHanzType(int v) => _prefs.setInt('detail_hanz_type', v);

  // ── 阅读主题 (0=auto 1=light 2=sepia 3=dark 4=pure_dark) ──
  static int getReadingTheme() => _prefs.getInt('reading_theme') ?? 0;
  static void setReadingTheme(int v) => _prefs.setInt('reading_theme', v);

  // ── 对齐方式 (0=left 1=justify) ──
  static int getTextAlign() => _prefs.getInt('text_align') ?? 1;
  static void setTextAlign(int v) => _prefs.setInt('text_align', v);

  // ── 段落间距倍率 (0.5~2.5) ──
  static double getParagraphSpacing() => _prefs.getDouble('para_spacing') ?? 1.0;
  static void setParagraphSpacing(double v) => _prefs.setDouble('para_spacing', v);

  // ── 页面边距 (0=narrow 1=normal 2=wide) ──
  static int getPagePadding() => _prefs.getInt('page_padding') ?? 1;
  static void setPagePadding(int v) => _prefs.setInt('page_padding', v);

  // ── 首行缩进 ──
  static bool getFirstLineIndent() => _prefs.getBool('first_line_indent') ?? false;
  static void setFirstLineIndent(bool v) => _prefs.setBool('first_line_indent', v);

  // ── 字重 (0=normal 1=medium 2=semibold 3=bold) ──
  static int getFontWeight() => _prefs.getInt('font_weight') ?? 0;
  static void setFontWeight(int v) => _prefs.setInt('font_weight', v);

  // ── 代码字号倍率 (0.7~1.3) ──
  static double getCodeFontScale() => _prefs.getDouble('code_font_scale') ?? 0.9;
  static void setCodeFontScale(double v) => _prefs.setDouble('code_font_scale', v);

  // ── 标题字号倍率 (1.0~1.6) ──
  static double getHeadingScale() => _prefs.getDouble('heading_scale') ?? 1.0;
  static void setHeadingScale(double v) => _prefs.setDouble('heading_scale', v);

  // ── 阅读标尺 ──
  static bool getReadingRuler() => _prefs.getBool('reading_ruler') ?? false;
  static void setReadingRuler(bool v) => _prefs.setBool('reading_ruler', v);

  // ── 图片宽度 (0=full 1=contained 2=compact) ──
  static int getImageWidth() => _prefs.getInt('image_width') ?? 0;
  static void setImageWidth(int v) => _prefs.setInt('image_width', v);

  // ── 引用块样式 (0=accent 1=subtle 2=modern) ──
  static int getBlockquoteStyle() => _prefs.getInt('bq_style') ?? 0;
  static void setBlockquoteStyle(int v) => _prefs.setInt('bq_style', v);

  // ── 自定义字体列表 (名称以 | 分隔) ──
  static String getCustomFontNames() => _prefs.getString('custom_font_names') ?? '';
  static void setCustomFontNames(String v) => _prefs.setString('custom_font_names', v);
  static String getCustomFontPaths() => _prefs.getString('custom_font_paths') ?? '';
  static void setCustomFontPaths(String v) => _prefs.setString('custom_font_paths', v);
  /// 解析为列表
  static List<String> get customFontNameList => getCustomFontNames().split('|').where((s) => s.isNotEmpty).toList();
  static List<String> get customFontPathList => getCustomFontPaths().split('|').where((s) => s.isNotEmpty).toList();

  // ═══════════════════════════════════════
  //  App 设置
  // ═══════════════════════════════════════

  static bool isFirstInstall() => _prefs.getBool('firstInstall') ?? true;
  static void setFirstInstall() => _prefs.setBool('firstInstall', false);

  static bool hasCheckPrivacy() => _prefs.getBool('checkPrivacy') ?? false;
  static void setCheckPrivacy() => _prefs.setBool('checkPrivacy', true);

  static String getNotice() => _prefs.getString('notice') ?? '';
  static void setNotice(String v) => _prefs.setString('notice', v);
  static bool getShowNotice() => _prefs.getBool('show_notice') ?? true;
  static void setShowNotice(bool v) => _prefs.setBool('show_notice', v);

  static String getApiUrl() => _prefs.getString('api_url') ?? '';
  static void setApiUrl(String v) => _prefs.setString('api_url', v);
  static int getAppMode() => _prefs.getInt('app_mode') ?? 0;
  static void setAppMode(int v) => _prefs.setInt('app_mode', v);
  static String getCookie() => _prefs.getString('cookie') ?? '';
  static void setCookie(String v) => _prefs.setString('cookie', v);
  static String getAgent() => _prefs.getString('agent') ?? '';
  static void setAgent(String v) => _prefs.setString('agent', v);

  static int getCurrentTheme() => _prefs.getInt('currentTheme') ?? 0;
  static void setCurrentTheme(int v) => _prefs.setInt('currentTheme', v);

  /// 主题样式：0 = 默认（Material），1 = 液态玻璃。与日间/夜间/跟随系统相互独立。
  static int getThemeStyle() => _prefs.getInt('theme_style') ?? 0;
  static void setThemeStyle(int v) => _prefs.setInt('theme_style', v);

  /// 液态玻璃渲染质量：0 = 轻量省电 (minimal)，1 = 标准 (standard)，2 = 高画质 (premium)。
  static int getGlassQuality() => _prefs.getInt('glass_quality') ?? 1;
  static void setGlassQuality(int v) => _prefs.setInt('glass_quality', v);

  static int getPoint() => _prefs.getInt('point') ?? 0;
  static void addPoints(int p) => _prefs.setInt('point', getPoint() + p);
  static String getNickname() => _prefs.getString('nickname') ?? '';
  static void saveNickname(String n) => _prefs.setString('nickname', n);
  static String getJob() => _prefs.getString('job') ?? '';
  static void setJob(String j) => _prefs.setString('job', j);
  static String getUserId() => _prefs.getString('user_id') ?? '';
  static void setUserId(String id) => _prefs.setString('user_id', id);

  static String getDraftContent() => _prefs.getString('draft_content') ?? '';
  static void saveDraftContent(String c) => _prefs.setString('draft_content', c);
  static String getDraftTitle() => _prefs.getString('draft_title') ?? '';
  static void saveDraftTitle(String t) => _prefs.setString('draft_title', t);

  // ═══════════════════════════════════════
  //  自由收藏 (JSON 列表,见 core/models/favorite_model.dart)
  // ═══════════════════════════════════════

  static const String _favoriteKey = 'favorite_entries';

  /// 公开键名常量(备份模块用)
  static const String favoriteKey = _favoriteKey;
  static const String aiSettingsKey = 'ai_settings';

  /// 导出全部偏好(含阅读设置/用户信息等;调用方自行排除 AI 与收藏等大块数据)
  static Map<String, dynamic> exportAll() =>
      {for (final k in _prefs.getKeys()) k: _prefs.get(k)};

  /// 从备份恢复偏好:以现有键的类型为准做强制转换(JSON 往返可能把 2.0 变 int),返回恢复条数
  static Future<int> importMap(Map<String, dynamic> data) async {
    var n = 0;
    for (final e in data.entries) {
      try {
        final v = e.value;
        switch (_prefs.get(e.key)) {
          case final int _:
            if (v is num) {
              await _prefs.setInt(e.key, v.toInt());
              n++;
            }
          case final double _:
            if (v is num) {
              await _prefs.setDouble(e.key, v.toDouble());
              n++;
            }
          case final bool _:
            if (v is bool) {
              await _prefs.setBool(e.key, v);
              n++;
            }
          case final String _:
            if (v is String) {
              await _prefs.setString(e.key, v);
              n++;
            }
          case final List _:
            if (v is List) {
              await _prefs
                  .setStringList(e.key, [for (final x in v) x.toString()]);
              n++;
            }
          default:
            // 新键:按 JSON 类型兜底写入
            if (v is bool) {
              await _prefs.setBool(e.key, v);
              n++;
            } else if (v is String) {
              await _prefs.setString(e.key, v);
              n++;
            } else if (v is List) {
              await _prefs
                  .setStringList(e.key, [for (final x in v) x.toString()]);
              n++;
            }
        }
      } catch (_) {}
    }
    return n;
  }

  /// 从备份恢复自由收藏;merge=true 按 id 去重合并,否则整表替换。返回恢复条数
  static Future<int> importFavorites(List<dynamic> raw,
      {required bool merge}) async {
    final list = [
      for (final e in raw)
        if (e is Map<String, dynamic>) FavoriteEntry.fromJson(e),
    ];
    if (!merge) {
      await _saveFavorites(list);
      return list.length;
    }
    final exist = getFavorites();
    final ids = exist.map((e) => e.id).toSet();
    final merged = [...exist, ...list.where((e) => !ids.contains(e.id))];
    await _saveFavorites(merged);
    return merged.length - exist.length;
  }

  static List<FavoriteEntry> getFavorites() =>
      FavoriteEntry.listFromJsonString(_prefs.getString(_favoriteKey) ?? '');

  static Future<void> _saveFavorites(List<FavoriteEntry> list) =>
      _prefs.setString(_favoriteKey, FavoriteEntry.listToJsonString(list));

  /// 新增收藏(插到最前);与最近一条内容相同则视为重复点击,跳过
  static Future<bool> addFavorite(FavoriteEntry e) async {
    final list = getFavorites();
    if (list.isNotEmpty && list.first.content.trim() == e.content.trim()) {
      return false;
    }
    await _saveFavorites([e, ...list]);
    return true;
  }

  /// 撤销删除时按原位置放回
  static Future<void> insertFavoriteAt(int index, FavoriteEntry e) async {
    final list = getFavorites();
    final at = index.clamp(0, list.length);
    await _saveFavorites([...list.sublist(0, at), e, ...list.sublist(at)]);
  }

  static Future<void> removeFavorite(String id) async {
    await _saveFavorites(getFavorites().where((e) => e.id != id).toList());
  }

  static Future<void> updateFavoriteContent(String id, String content) async {
    await _saveFavorites([
      for (final e in getFavorites())
        if (e.id == id) e.copyWith(content: content) else e,
    ]);
  }

  static Future<void> clearFavorites() => _saveFavorites(const []);


  static bool getHideFinished() => _prefs.getBool('hide_finished_article') ?? false;
  static void setHideFinished(bool v) => _prefs.setBool('hide_finished_article', v);

  static bool getShowMeal() => _prefs.getBool('show_meal') ?? false;
  static void setShowMeal(bool v) => _prefs.setBool('show_meal', v);

  // ═══════════════════════════════════════
  //  AI 助手设置 (存储 JSON,模型见 core/ai/ai_models.dart)
  // ═══════════════════════════════════════

  static String getAiSettingsJson() => _prefs.getString('ai_settings') ?? '';
  static Future<void> setAiSettingsJson(String v) => _prefs.setString('ai_settings', v);

  // ═══════════════════════════════════════
  //  离线数据优先
  // ═══════════════════════════════════════

  /// 联网状态下优先使用离线数据（省流量、更快）
  static bool getPreferOffline() => _prefs.getBool('prefer_offline') ?? true;
  static void setPreferOffline(bool v) => _prefs.setBool('prefer_offline', v);

  // ═══════════════════════════════════════
  //  应用更新设置
  // ═══════════════════════════════════════

  /// 启动时自动检查 GitHub Release 最新正式版
  static bool getAutoCheckUpdate() => _prefs.getBool('auto_check_update') ?? true;
  static void setAutoCheckUpdate(bool v) => _prefs.setBool('auto_check_update', v);

  /// 更新下载源 ID（默认 github_direct）
  static String getUpdateDownloadSource() =>
      _prefs.getString('update_download_source') ?? 'github_direct';
  static void setUpdateDownloadSource(String id) =>
      _prefs.setString('update_download_source', id);

  /// 用户在自动提示中选择忽略的版本号
  static String getIgnoredUpdateVersion() =>
      _prefs.getString('ignored_update_version') ?? '';
  static void setIgnoredUpdateVersion(String v) =>
      _prefs.setString('ignored_update_version', v);

  // ═══════════════════════════════════════
  //  Wikidot 登录账号（讨论区需要登录态）
  // ═══════════════════════════════════════

  static String getWikidotUsername() => _prefs.getString('wikidot_username') ?? '';
  static Future<void> setWikidotUsername(String v) =>
      _prefs.setString('wikidot_username', v);
  static bool get isWikidotLoggedIn => getCookie().trim().isNotEmpty;

  static Future<void> clearWikidotSession() async {
    await _prefs.remove('cookie');
    await _prefs.remove('wikidot_username');
  }

  // ═══════════════════════════════════════
  //  离线图片缓存
  // ═══════════════════════════════════════

  static bool getImageCacheEnabled() =>
      _prefs.getBool('image_cache_enabled') ?? true;
  static void setImageCacheEnabled(bool v) =>
      _prefs.setBool('image_cache_enabled', v);

  static int getImageCacheMaxMb() => _prefs.getInt('image_cache_max_mb') ?? 300;
  static void setImageCacheMaxMb(int mb) =>
      _prefs.setInt('image_cache_max_mb', mb.clamp(50, 2048));

  // ═══════════════════════════════════════
  //  阅读交互与听书连播
  // ═══════════════════════════════════════

  static bool getVolumeKeyPaging() =>
      _prefs.getBool('volume_key_paging') ?? false;
  static void setVolumeKeyPaging(bool v) =>
      _prefs.setBool('volume_key_paging', v);

  static bool getTtsAutoNext() => _prefs.getBool('tts_auto_next') ?? false;
  static void setTtsAutoNext(bool v) => _prefs.setBool('tts_auto_next', v);

  // ═══════════════════════════════════════
  //  WebDAV 云同步
  // ═══════════════════════════════════════

  static String getWebdavUrl() => _prefs.getString('webdav_url') ?? '';
  static Future<void> setWebdavUrl(String v) => _prefs.setString('webdav_url', v);

  static String getWebdavUsername() => _prefs.getString('webdav_username') ?? '';
  static Future<void> setWebdavUsername(String v) =>
      _prefs.setString('webdav_username', v);

  static String getWebdavPassword() => _prefs.getString('webdav_password') ?? '';
  static Future<void> setWebdavPassword(String v) =>
      _prefs.setString('webdav_password', v);

  static String getWebdavPath() =>
      _prefs.getString('webdav_path') ?? '/SCP-Flutter/backup.json';
  static Future<void> setWebdavPath(String v) =>
      _prefs.setString('webdav_path', v);

  static bool getWebdavAutoBackup() =>
      _prefs.getBool('webdav_auto_backup') ?? false;
  static Future<void> setWebdavAutoBackup(bool v) =>
      _prefs.setBool('webdav_auto_backup', v);

  static int getWebdavLastSync() => _prefs.getInt('webdav_last_sync') ?? 0;
  static Future<void> setWebdavLastSync(int epochMs) =>
      _prefs.setInt('webdav_last_sync', epochMs);
}
