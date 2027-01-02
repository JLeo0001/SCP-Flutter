import '../backend/backend_service.dart';
import 'database_helper.dart';
import 'image_cache_service.dart';

/// 批量离线缓存进度快照
class BatchCacheProgress {
  final int done;
  final int total;
  final int cached;
  final int skipped;
  final int failed;
  final String currentTitle;
  final bool cancelled;

  const BatchCacheProgress({
    required this.done,
    required this.total,
    required this.cached,
    required this.skipped,
    required this.failed,
    required this.currentTitle,
    this.cancelled = false,
  });

  double get ratio => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);
}

/// 稍后再看 / 自定义书单批量离线缓存服务
class BatchCacheService {
  /// 将一组 (link, title) 批量抓取并写入 `page_cache`
  static Future<BatchCacheProgress> cacheArticles(
    List<({String link, String title})> items, {
    bool skipExisting = true,
    bool cacheImages = true,
    required bool Function() isCancelled,
    void Function(BatchCacheProgress progress)? onProgress,
  }) async {
    int done = 0;
    int cached = 0;
    int skipped = 0;
    int failed = 0;
    final total = items.length;

    for (final item in items) {
      if (isCancelled()) {
        final snap = BatchCacheProgress(
          done: done,
          total: total,
          cached: cached,
          skipped: skipped,
          failed: failed,
          currentTitle: item.title,
          cancelled: true,
        );
        onProgress?.call(snap);
        return snap;
      }

      onProgress?.call(BatchCacheProgress(
        done: done,
        total: total,
        cached: cached,
        skipped: skipped,
        failed: failed,
        currentTitle: item.title.isEmpty ? item.link : item.title,
      ));

      try {
        if (skipExisting) {
          final existing = await DatabaseHelper.getCachedPage(item.link);
          if (existing != null &&
              existing.detail != null &&
              existing.detail!.isNotEmpty) {
            skipped++;
            done++;
            continue;
          }
        }
        final page = await BackendService.instance.getPage(item.link);
        if (page.html.isNotEmpty) {
          await DatabaseHelper.cachePage(
            item.link,
            page.html,
            page.tags.join(','),
          );
          if (cacheImages) {
            await ImageCacheService.instance.prefetchArticleImages(page.html);
          }
          cached++;
        } else {
          failed++;
        }
      } catch (_) {
        failed++;
      }
      done++;
    }

    final finalSnap = BatchCacheProgress(
      done: done,
      total: total,
      cached: cached,
      skipped: skipped,
      failed: failed,
      currentTitle: '完成',
    );
    onProgress?.call(finalSnap);
    return finalSnap;
  }
}
