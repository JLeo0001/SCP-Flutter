import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models/reading_stat_day.dart';
import '../../core/services/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';

/// 阅读统计页：累计时长、已读篇数、连续阅读天数、12 周日历热力图、近 7 日柱状图与权限等级
class ReadingStatsPage extends StatefulWidget {
  const ReadingStatsPage({super.key});

  @override
  State<ReadingStatsPage> createState() => _ReadingStatsPageState();
}

class _ReadingStatsPageState extends State<ReadingStatsPage> {
  bool _loading = true;
  int _totalSeconds = 0;
  int _readCount = 0;
  int _streakDays = 0;
  int _highlightCount = 0;
  Map<String, ReadingStatDay> _byDay = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      DatabaseHelper.getTotalReadingSeconds(),
      DatabaseHelper.getReadCount(),
      DatabaseHelper.getReadingStreakDays(),
      DatabaseHelper.getHighlightCount(),
      DatabaseHelper.getAllReadingStats(),
    ]);
    if (!mounted) return;
    final list = results[4] as List<ReadingStatDay>;
    setState(() {
      _totalSeconds = results[0] as int;
      _readCount = results[1] as int;
      _streakDays = results[2] as int;
      _highlightCount = results[3] as int;
      _byDay = {for (final d in list) d.dayKey: d};
      _loading = false;
    });
  }

  String _formatDuration(int sec) {
    if (sec < 60) return '$sec 秒';
    final mins = sec ~/ 60;
    if (mins < 60) return '$mins 分钟';
    final h = mins ~/ 60;
    final rem = mins % 60;
    return rem == 0 ? '$h 小时' : '$h 小时 $rem 分';
  }

  ({String rank, String desc}) _clearanceRank(int readCount) {
    if (readCount >= 200) {
      return (rank: 'O5 议会观察员', desc: '已审阅 200+ 份异常档案，洞察基金会深层机密');
    }
    if (readCount >= 100) {
      return (rank: '4 级 · 站点主管', desc: '已审阅 100+ 份异常档案，具备高级收容权限');
    }
    if (readCount >= 50) {
      return (rank: '3 级 · 高级研究员', desc: '已审阅 50+ 份异常档案，熟悉各类异常收容规程');
    }
    if (readCount >= 20) {
      return (rank: '2 级 · 外勤特工', desc: '已审阅 20+ 份异常档案，持续探索异常世界');
    }
    if (readCount >= 5) {
      return (rank: '1 级 · 见习研究员', desc: '已审阅 5+ 份异常档案，正式开启收容档案阅读');
    }
    return (rank: '0 级 · 新入职人员', desc: '开始阅读更多 SCP 档案以提升安全许可等级');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rank = _clearanceRank(_readCount);

    return Scaffold(
      appBar: const AppGlassAppBar(title: Text('阅读统计')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                // ── 安全许可等级横幅 ──
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        cs.primaryContainer,
                        cs.secondaryContainer.withValues(alpha: 0.7),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: cs.primary.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(Icons.verified_user_rounded,
                            color: cs.primary, size: 26),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rank.rank,
                              style: TextStyle(
                                fontSize: HIG.title3,
                                fontWeight: FontWeight.w700,
                                color: cs.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              rank.desc,
                              style: TextStyle(
                                fontSize: HIG.footnote,
                                color: cs.onPrimaryContainer
                                    .withValues(alpha: 0.8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                // ── 四项核心 KPI ──
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 1.9,
                  children: [
                    _kpiCard(
                      cs,
                      icon: Icons.timer_outlined,
                      label: '累计阅读时长',
                      value: _formatDuration(_totalSeconds),
                    ),
                    _kpiCard(
                      cs,
                      icon: Icons.task_alt_rounded,
                      label: '已读档案',
                      value: '$_readCount 篇',
                    ),
                    _kpiCard(
                      cs,
                      icon: Icons.local_fire_department_rounded,
                      label: '连续阅读',
                      value: '$_streakDays 天',
                    ),
                    _kpiCard(
                      cs,
                      icon: Icons.border_color_outlined,
                      label: '划线批注',
                      value: '$_highlightCount 条',
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // ── 近 12 周阅读日历热力图 ──
                _sectionCard(
                  cs,
                  title: '近 12 周阅读热力图',
                  subtitle: '按每日阅读时长深浅着色',
                  child: _buildHeatmap(cs),
                ),

                const SizedBox(height: 14),

                // ── 近 7 天每日柱状图 ──
                _sectionCard(
                  cs,
                  title: '近 7 天阅读时长（分钟）',
                  subtitle: '仅统计在前台活跃阅读的有效时间',
                  child: _buildLast7DaysChart(cs),
                ),
              ],
            ),
    );
  }

  Widget _kpiCard(
    ColorScheme cs, {
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard(
    ColorScheme cs, {
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: HIG.subhead,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _buildHeatmap(ColorScheme cs) {
    final today = DateTime.now();
    const weeks = 12;
    final start = today.subtract(const Duration(days: weeks * 7 - 1));

    Color levelColor(int sec) {
      if (sec <= 0) return cs.surfaceContainerHighest.withValues(alpha: 0.65);
      if (sec < 300) return cs.primary.withValues(alpha: 0.25);
      if (sec < 900) return cs.primary.withValues(alpha: 0.50);
      if (sec < 1800) return cs.primary.withValues(alpha: 0.75);
      return cs.primary;
    }

    return LayoutBuilder(
      builder: (_, constraints) {
        const gap = 4.0;
        final cellSize =
            ((constraints.maxWidth - gap * (weeks - 1)) / weeks).clamp(10.0, 22.0);
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: List.generate(weeks, (w) {
            return Column(
              children: List.generate(7, (d) {
                final date = start.add(Duration(days: w * 7 + d));
                final key = ReadingStatDay.formatDayKey(date);
                final stat = _byDay[key];
                final sec = stat?.seconds ?? 0;
                return Padding(
                  padding: EdgeInsets.only(bottom: d < 6 ? gap : 0),
                  child: Tooltip(
                    message: '$key · ${_formatDuration(sec)}',
                    child: Container(
                      width: cellSize,
                      height: cellSize,
                      decoration: BoxDecoration(
                        color: levelColor(sec),
                        borderRadius: BorderRadius.circular(3.5),
                      ),
                    ),
                  ),
                );
              }),
            );
          }),
        );
      },
    );
  }

  Widget _buildLast7DaysChart(ColorScheme cs) {
    final today = DateTime.now();
    final days = List.generate(7, (i) {
      final dt = today.subtract(Duration(days: 6 - i));
      final key = ReadingStatDay.formatDayKey(dt);
      final mins = ((_byDay[key]?.seconds ?? 0) / 60.0);
      return (label: '${dt.month}/${dt.day}', mins: mins);
    });
    final maxMins = math.max(
      10.0,
      days.fold<double>(0, (prev, e) => math.max(prev, e.mins)),
    );

    return SizedBox(
      height: 130,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: days.map((d) {
          final h = (d.mins / maxMins) * 86;
          return Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  d.mins >= 1 ? d.mins.round().toString() : '',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 4),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  width: 18,
                  height: math.max(4, h),
                  decoration: BoxDecoration(
                    color: d.mins > 0
                        ? cs.primary
                        : cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  d.label,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}
