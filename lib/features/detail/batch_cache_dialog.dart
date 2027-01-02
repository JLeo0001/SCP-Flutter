import 'package:flutter/material.dart';

import '../../core/services/batch_cache_service.dart';

/// 批量离线缓存进度弹窗（用于「稍后再看」或自定义书单）
Future<BatchCacheProgress?> showBatchCacheDialog(
  BuildContext context, {
  required String listName,
  required List<({String link, String title})> items,
}) {
  return showDialog<BatchCacheProgress>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BatchCacheDialog(listName: listName, items: items),
  );
}

class _BatchCacheDialog extends StatefulWidget {
  final String listName;
  final List<({String link, String title})> items;

  const _BatchCacheDialog({
    required this.listName,
    required this.items,
  });

  @override
  State<_BatchCacheDialog> createState() => _BatchCacheDialogState();
}

class _BatchCacheDialogState extends State<_BatchCacheDialog> {
  bool _cancelled = false;
  bool _finished = false;
  late BatchCacheProgress _progress = BatchCacheProgress(
    done: 0,
    total: widget.items.length,
    cached: 0,
    skipped: 0,
    failed: 0,
    currentTitle: '准备缓存…',
  );

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final res = await BatchCacheService.cacheArticles(
      widget.items,
      skipExisting: true,
      isCancelled: () => _cancelled,
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
    );
    if (!mounted) return;
    setState(() {
      _progress = res;
      _finished = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(_finished ? '离线缓存完成' : '正在缓存「${widget.listName}」'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(value: _progress.ratio),
          const SizedBox(height: 12),
          Text(
            '进度：${_progress.done} / ${_progress.total}',
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _finished
                ? '新增缓存 ${_progress.cached} 篇 · 已有跳过 ${_progress.skipped} 篇 · 失败 ${_progress.failed} 篇'
                : '正在处理：${_progress.currentTitle}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
          ),
        ],
      ),
      actions: [
        if (!_finished)
          TextButton(
            onPressed: () => setState(() => _cancelled = true),
            child: const Text('取消'),
          )
        else
          FilledButton(
            onPressed: () => Navigator.pop(context, _progress),
            child: const Text('完成'),
          ),
      ],
    );
  }
}
