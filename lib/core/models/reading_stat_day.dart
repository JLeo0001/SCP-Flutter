/// 每日阅读统计模型（按 YYYY-MM-DD 聚合）
class ReadingStatDay {
  final String dayKey;
  final int seconds;
  final int articlesCount;

  const ReadingStatDay({
    required this.dayKey,
    this.seconds = 0,
    this.articlesCount = 0,
  });

  Map<String, dynamic> toMap() => {
        'day_key': dayKey,
        'seconds': seconds,
        'articles_count': articlesCount,
      };

  factory ReadingStatDay.fromMap(Map<String, dynamic> m) {
    return ReadingStatDay(
      dayKey: (m['day_key'] ?? m['dayKey'] ?? '').toString(),
      seconds: (m['seconds'] as num?)?.toInt() ?? 0,
      articlesCount: (m['articles_count'] as num?)?.toInt() ??
          (m['articlesCount'] as num?)?.toInt() ??
          0,
    );
  }

  static String formatDayKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
