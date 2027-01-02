import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'about_page.dart';
import 'draft_list_page.dart';
import 'backup_page.dart';
import 'favorite_list_page.dart';
import 'highlights_list_page.dart';
import 'reading_lists_page.dart';
import 'reading_stats_page.dart';
import 'download_page.dart';
import 'wikidot_login_page.dart';
import '../later/later_page.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';
import '../../core/services/native_reader_bridge.dart';
import '../../core/services/preference_service.dart';
import '../../core/services/database_helper.dart';
import '../../core/utils/route_observer.dart';
import '../../core/constants.dart';
import '../ai/ai_settings_page.dart';
import '../detail/detail_page.dart';

/// 用户页 — 采用 Apple HIG Inset Grouped 分组布局与全覆盖液态玻璃控件
class UserPage extends StatefulWidget {
  /// 主框架底部/侧边 tab 索引通知 — 用于切回本页时刷新统计数据
  final ValueNotifier<int>? tabIndex;

  const UserPage({super.key, this.tabIndex});

  @override
  State<UserPage> createState() => _UserPageState();
}

class _UserPageState extends State<UserPage>
    with WidgetsBindingObserver, RouteAware {
  File? _avatarFile;
  int _readCount = 0;
  int _laterCount = 0;
  final List<Map<String, String>> _recentHistory = [];

  static const _jobs = [
    '收容专家',
    '研究员',
    '安全人员',
    '战术反应人员',
    '外勤特工',
    '机动特遣队作业员',
  ];

  static const _jobRanks = [
    ['实习', '支援', '助理', '', '独立', '特级'],
    ['见习', '助理', '副', '', '高级', '主管'],
    ['实习', '一级', '二级', '组长', '参谋', '保安官'],
    ['实习', '支援', '一级', '二级', '三级', '小组组长'],
    ['实习', '支援', '辅助', '', '独立', '特级'],
    ['实习', '支援', '参谋', '队长', '指挥官', '主管'],
  ];

  static const _jobSuffix = [
    '收容技师',
    '研究员',
    '守卫',
    '战术反应人员',
    '外勤特工',
    '机动特遣队作业员',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.tabIndex?.addListener(_onTabChanged);
    _userId = _initUserId();
    _loadAvatar();
    _loadStats();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      RouteObservers.observer.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    RouteObservers.observer.unsubscribe(this);
    widget.tabIndex?.removeListener(_onTabChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadStats();
    }
  }

  /// 从详情页等上层路由返回时刷新
  @override
  void didPopNext() {
    _loadStats();
  }

  /// 仅在切回「我的」Tab（index == 2）时刷新，避免其他 Tab 切换触发多余 SQLite 查询
  void _onTabChanged() {
    if (mounted && widget.tabIndex?.value == 2) {
      _loadStats();
    }
  }

  void _loadAvatar() {
    getApplicationDocumentsDirectory().then((dir) {
      final file = File('${dir.path}/user_head.jpg');
      if (file.existsSync() && mounted) {
        setState(() => _avatarFile = file);
      }
    });
  }

  /// 并行读取统计与最近历史，降低数据库等待延迟
  Future<void> _loadStats() async {
    try {
      final results = await Future.wait<dynamic>([
        DatabaseHelper.getReadCount(),
        DatabaseHelper.getRecordCount(SCPConstants.laterType),
        DatabaseHelper.getRecords(SCPConstants.historyType),
      ]);
      final rc = results[0] as int;
      final lc = results[1] as int;
      final records = results[2] as List;
      if (mounted) {
        setState(() {
          _readCount = rc;
          _laterCount = lc;
          _recentHistory
            ..clear()
            ..addAll(records.take(3).map((r) => {
                  'title': r.title as String,
                  'link': r.link as String,
                  'time': r.showTime as String,
                }));
        });
      }
    } catch (_) {}
  }

  String _getRank(int point) {
    final job = PreferenceService.getJob();
    final jobIdx = _jobs.indexOf(job);
    if (jobIdx < 0) return 'D级人员';

    int level;
    if (point < 200) {
      level = 0;
    } else if (point < 700) {
      level = 1;
    } else if (point < 1500) {
      level = 2;
    } else if (point < 2500) {
      level = 3;
    } else if (point < 4000) {
      level = 4;
    } else {
      level = 5;
    }

    final rank = _jobRanks[jobIdx][level];
    final suffix = _jobSuffix[jobIdx];
    final levelLabel = level >= 3 ? '${['C', 'B', 'A'][level - 3]}级' : '';
    return '$levelLabel$rank$suffix';
  }

  String _userId = '000';

  String _initUserId() {
    var id = PreferenceService.getUserId();
    if (id.isEmpty) {
      id = DateTime.now()
          .microsecondsSinceEpoch
          .remainder(600)
          .abs()
          .toString()
          .padLeft(3, '0');
      PreferenceService.setUserId(id);
    }
    return id;
  }

  void _showNicknameDialog() {
    final controller =
        TextEditingController(text: PreferenceService.getNickname());
    showDialog(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('欢迎来到SCP基金会，调查员'),
        content: AppGlassTextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: '请输入你的名字',
            border: OutlineInputBorder(),
          ),
          autofocus: true,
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
              PreferenceService.saveNickname(controller.text.trim());
              Navigator.pop(ctx);
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  void _showJobDialog() {
    final current = PreferenceService.getJob();
    showDialog(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: Text(
          '欢迎来到SCP基金会，${PreferenceService.getNickname().isEmpty ? '调查员' : PreferenceService.getNickname()}',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: _jobs.map((job) {
            return AppGlassRadioTile<String>(
              title: Text(job),
              value: job,
              groupValue: current,
              onChanged: (v) {
                PreferenceService.setJob(v!);
                Navigator.pop(ctx);
                setState(() {});
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  Future<void> _pickAvatar() async {
    final picker = ImagePicker();
    final xFile = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
    );
    if (xFile != null) {
      final dir = await getApplicationDocumentsDirectory();
      final dest = File('${dir.path}/user_head.jpg');
      await dest.writeAsBytes(await xFile.readAsBytes());
      if (mounted) setState(() => _avatarFile = dest);
    }
  }

  /// 外观模式：跟随系统 / 日间 / 夜间（与主题样式分开）
  void _showAppearanceDialog() {
    final current = AppTheme.currentTheme;
    const options = ['跟随系统', '日间模式', '夜间模式'];
    const icons = [Icons.brightness_auto, Icons.light_mode, Icons.dark_mode];

    showDialog(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('外观模式'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(options.length, (i) {
            return AppGlassRadioTile<int>(
              leading: Icon(icons[i], size: 20),
              title: Text(options[i]),
              value: i,
              groupValue: current,
              onChanged: (v) {
                AppTheme.setTheme(v!);
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('已切换为${options[v]}'),
                    duration: const Duration(milliseconds: 900),
                  ),
                );
              },
            );
          }),
        ),
      ),
    );
  }

  /// 主题样式：默认主题 / 液态玻璃（与明暗无关）
  void _showThemeStyleDialog() {
    final current = AppTheme.currentStyle;
    const options = ['默认主题', '液态玻璃'];
    const icons = [Icons.palette_outlined, Icons.lens_blur];

    showDialog(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('主题样式'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(options.length, (i) {
            return AppGlassRadioTile<int>(
              leading: Icon(icons[i], size: 20),
              title: Text(options[i]),
              value: i,
              groupValue: current,
              onChanged: (v) {
                AppTheme.setThemeStyle(v!);
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('已切换为${options[v]}'),
                    duration: const Duration(milliseconds: 900),
                  ),
                );
              },
            );
          }),
        ),
      ),
    );
  }

  /// 液态玻璃渲染质量：轻量省电 / 标准 / 高画质
  void _showGlassQualityDialog() {
    final current = AppTheme.glassQuality;
    const options = [
      (title: '轻量省电', desc: '原生磨砂模糊，零着色器，最省电且兼容性最佳', icon: Icons.bolt_rounded),
      (title: '标准（推荐）', desc: '轻量片段着色器，兼顾通透质感与流畅帧率', icon: Icons.auto_fix_high_rounded),
      (title: '高画质', desc: '完整折射与高光着色器，视觉最佳（推荐旗舰设备）', icon: Icons.diamond_outlined),
    ];

    showDialog(
      context: context,
      builder: (ctx) => AppGlassAlertDialog(
        title: const Text('液态玻璃质量'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(options.length, (i) {
            final opt = options[i];
            return AppGlassRadioTile<int>(
              leading: Icon(opt.icon, size: 20),
              title: Text(opt.title),
              subtitle: Text(opt.desc),
              value: i,
              groupValue: current,
              onChanged: (v) {
                AppTheme.setGlassQuality(v!);
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('液态玻璃质量已切换为${AppTheme.glassQualityLabel}'),
                    duration: const Duration(milliseconds: 900),
                  ),
                );
              },
            );
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final nickname = PreferenceService.getNickname();
    final job = PreferenceService.getJob();
    final hasName = nickname.isNotEmpty;
    final marginH = context.higHorizontalMargin;
    final twoCol = context.isTwoColumnLayout;

    final profileColumn = <Widget>[
      AppStaggeredEntrance(
        index: 0,
        child: _buildUserCard(cs, nickname, job, hasName),
      ),
      if (_recentHistory.isNotEmpty) ...[
        const SizedBox(height: 22),
        HigSectionHeader(
          title: '最近阅读',
          actionLabel: '更多',
          onAction: () => Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => const LaterPage(initialTab: 1)),
          ),
        ),
        AppStaggeredEntrance(
          index: 1,
          child: HigGroupedSection(
            dividerIndent: 16,
            children: _recentHistory
                .map((item) => AppGlassListTile(
                      title: Text(
                        item['title'] ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: HIG.subhead),
                      ),
                      trailing: Text(
                        item['time'] ?? '',
                        style: TextStyle(
                          fontSize: HIG.caption1,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => DetailPage(
                            link: item['link'] ?? '',
                            title: item['title'] ?? '',
                          ),
                        ),
                      ),
                    ))
                .toList(),
          ),
        ),
      ],
    ];

    final settingsColumn = <Widget>[
      const HigSectionHeader(title: '内容与数据'),
      AppStaggeredEntrance(
        index: 2,
        child: HigGroupedSection(
          children: [
            _buildMenuItem(Icons.edit_note, '草稿箱', () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const DraftListPage()),
              );
            }),
            _buildMenuItem(Icons.folder_special_outlined, '自定义书单', () {
              Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const ReadingListsPage()),
              );
            }),
            _buildMenuItem(Icons.border_color_outlined, '划线与批注', () {
              Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const HighlightsListPage()),
              );
            }),
            _buildMenuItem(Icons.bar_chart_rounded, '阅读统计', () {
              Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const ReadingStatsPage()),
              );
            }),
            _buildMenuItem(Icons.bookmarks_outlined, '自由收藏', () {
              Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const FavoriteListPage()),
              );
            }),
            _buildMenuItem(
              Icons.account_circle_outlined,
              'Wikidot 账号（讨论区）',
              _handleWikidotAccount,
              trailingValue: PreferenceService.isWikidotLoggedIn
                  ? (PreferenceService.getWikidotUsername().isNotEmpty
                      ? PreferenceService.getWikidotUsername()
                      : '已登录')
                  : '未登录',
            ),
            _buildMenuItem(Icons.backup_outlined, '备份与恢复', () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const BackupPage()),
              );
            }),
            _buildMenuItem(Icons.download_outlined, '文档缓存 / 本地数据', () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const DownloadPage()),
              );
            }),
          ],
        ),
      ),
      const SizedBox(height: 22),
      const HigSectionHeader(title: '外观与助手'),
      AppStaggeredEntrance(
        index: 3,
        child: HigGroupedSection(
          children: [
            _buildMenuItem(
              Icons.auto_awesome,
              'AI 设置',
              () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const AiSettingsPage()),
                );
              },
            ),
            _buildMenuItem(
              _themeIcon(),
              '外观模式',
              _showAppearanceDialog,
              trailingValue: AppTheme.appearanceLabel,
            ),
            _buildMenuItem(
              AppTheme.isLiquidGlass
                  ? Icons.lens_blur
                  : Icons.palette_outlined,
              '主题样式',
              _showThemeStyleDialog,
              trailingValue: AppTheme.styleLabel,
            ),
            if (AppTheme.isLiquidGlass)
              _buildMenuItem(
                Icons.tune_rounded,
                '液态玻璃质量',
                _showGlassQualityDialog,
                trailingValue: AppTheme.glassQualityLabel,
              ),
            _buildMenuItem(Icons.info_outline, '关于', () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AboutPage()),
              );
            }),
          ],
        ),
      ),
    ];

    final glass = context.liquidGlass.enabled;
    final bottomPad = context.useSidebarNavigation ? 0.0 : context.glassFloatingBottomInset;
    return Scaffold(
      extendBodyBehindAppBar: glass,
      appBar: AppGlassAppBar(title: const Text('我的')),
      body: Builder(
        builder: (bodyCtx) {
          final topPad = bodyCtx.glassFloatingTopInset;
          return SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.fromLTRB(marginH, 16 + topPad, marginH, 36 + bottomPad),
        child: HigContentContainer(
          maxWidth: twoCol ? 1120 : 820,
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (twoCol)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: profileColumn,
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      flex: 6,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: settingsColumn,
                      ),
                    ),
                  ],
                )
              else ...[
                ...profileColumn,
                const SizedBox(height: 22),
                ...settingsColumn,
              ],
              const SizedBox(height: 28),
              Center(
                child: Text(
                  '控制 · 收容 · 保护',
                  style: TextStyle(
                    fontSize: HIG.footnote,
                    color: theme.disabledColor,
                    letterSpacing: 4,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
        },
      ),
    );
  }

  Widget _buildUserCard(
      ColorScheme cs, String nickname, String job, bool hasName) {
    return GlassCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                AppPressable(
                  enableHaptics: true,
                  pressedScale: 0.94,
                  onTap: _pickAvatar,
                  child: CircleAvatar(
                    radius: 34,
                    backgroundColor: cs.primaryContainer,
                    backgroundImage:
                        _avatarFile != null ? FileImage(_avatarFile!) : null,
                    child: _avatarFile == null
                        ? Icon(Icons.person,
                            size: 34, color: cs.onPrimaryContainer)
                        : null,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onTap: _showNicknameDialog,
                        child: Text(
                          hasName ? '代号：$nickname' : '代号：点击设置',
                          style: const TextStyle(
                            fontSize: HIG.title3,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      GestureDetector(
                        onTap: _showJobDialog,
                        child: Text(
                          '编号：$_userId · 职务：${hasName ? _getRank(PreferenceService.getPoint()) : '点击设置'}',
                          style: TextStyle(
                            fontSize: HIG.footnote,
                            color: cs.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _statChip(cs, Icons.menu_book_outlined, '已研究', _readCount, 2),
                const SizedBox(width: 12),
                _statChip(cs, Icons.bookmark_border, '已跟踪', _laterCount, 0),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 统计胶囊 — 点击跳转至对应列表页（2=已读, 0=待读），带弹性按压反馈
  Widget _statChip(
      ColorScheme cs, IconData icon, String label, int count, int initialTab) {
    final glass = context.liquidGlass.enabled;
    return Expanded(
      child: AppPressable(
        enableHaptics: true,
        pressedScale: 0.96,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => LaterPage(initialTab: initialTab)),
        ),
        child: Container(
          constraints: const BoxConstraints(minHeight: HIG.minRowHeight),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          decoration: BoxDecoration(
            color: glass
                ? context.liquidGlass.tokens.well
                : cs.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(HIG.cardRadius),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: cs.primary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '$label：$count',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: HIG.footnote,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _themeIcon() {
    switch (AppTheme.currentTheme) {
      case ThemeModeOption.light:
        return Icons.light_mode;
      case ThemeModeOption.dark:
        return Icons.dark_mode;
      default:
        return Icons.brightness_auto;
    }
  }

  Widget _buildMenuItem(
    IconData icon,
    String title,
    VoidCallback onTap, {
    String? trailingValue,
  }) {
    final cs = Theme.of(context).colorScheme;
    return AppGlassListTile(
      leading: Icon(icon, size: 22),
      title: Text(title),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (trailingValue != null) ...[
            Text(
              trailingValue,
              style: TextStyle(
                fontSize: HIG.subhead,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 4),
          ],
          Icon(
            Icons.chevron_right,
            size: 18,
            color: cs.onSurfaceVariant.withValues(alpha: 0.6),
          ),
        ],
      ),
      onTap: onTap,
    );
  }

  Future<void> _handleWikidotAccount() async {
    if (!PreferenceService.isWikidotLoggedIn) {
      final ok = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => const WikidotLoginPage()),
      );
      if (ok == true && mounted) setState(() {});
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Wikidot 账号'),
        content: Text(
          '当前已登录：${PreferenceService.getWikidotUsername().isEmpty ? "Wikidot 用户" : PreferenceService.getWikidotUsername()}\n登录态用于查看 SCP-CN 讨论区与作者自述。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'logout'),
            child: const Text('退出登录'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'relogin'),
            child: const Text('重新登录'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (action == 'logout') {
      await PreferenceService.clearWikidotSession();
      await NativeReaderBridge.clearWebViewCookies();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已退出 Wikidot 登录态')),
        );
      }
    } else if (action == 'relogin' && mounted) {
      final ok = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => const WikidotLoginPage()),
      );
      if (ok == true && mounted) setState(() {});
    }
  }
}
