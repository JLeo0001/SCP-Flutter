import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TtsQueueItem {
  final String link;
  final String title;
  final int scpType;

  const TtsQueueItem({
    required this.link,
    required this.title,
    this.scpType = 0,
  });

  Map<String, dynamic> toJson() => {
        'link': link,
        'title': title,
        'scpType': scpType,
      };

  factory TtsQueueItem.fromJson(Map<String, dynamic> m) => TtsQueueItem(
        link: (m['link'] ?? '').toString(),
        title: (m['title'] ?? '').toString(),
        scpType: (m['scpType'] as num?)?.toInt() ?? 0,
      );
}

/// 听书连播队列持久化仓库
class TtsQueueStore extends ChangeNotifier {
  TtsQueueStore._();
  static final TtsQueueStore instance = TtsQueueStore._();

  static const _prefsKey = 'tts_play_queue_v1';
  List<TtsQueueItem> _items = [];
  bool _loaded = false;

  List<TtsQueueItem> get items => List.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey) ?? '';
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _items = [
            for (final e in decoded)
              if (e is Map<String, dynamic>) TtsQueueItem.fromJson(e),
          ];
        }
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode(_items.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
    notifyListeners();
  }

  Future<void> enqueue(TtsQueueItem item) async {
    await ensureLoaded();
    if (_items.any((e) => e.link == item.link)) return;
    _items.add(item);
    await _save();
  }

  Future<void> enqueueAll(List<TtsQueueItem> list, {bool replace = false}) async {
    await ensureLoaded();
    if (replace) {
      _items = List.of(list);
    } else {
      for (final item in list) {
        if (!_items.any((e) => e.link == item.link)) {
          _items.add(item);
        }
      }
    }
    await _save();
  }

  Future<void> removeAt(int index) async {
    await ensureLoaded();
    if (index < 0 || index >= _items.length) return;
    _items.removeAt(index);
    await _save();
  }

  Future<void> clear() async {
    await ensureLoaded();
    _items.clear();
    await _save();
  }

  /// 取出队列中下一篇待听文章（跳过当前正在听的文章本身）
  Future<TtsQueueItem?> popNext(String currentLink) async {
    await ensureLoaded();
    final norm = currentLink.replaceAll(RegExp(r'^/+'), '');
    while (_items.isNotEmpty) {
      final first = _items.removeAt(0);
      if (first.link.replaceAll(RegExp(r'^/+'), '') != norm) {
        await _save();
        return first;
      }
    }
    await _save();
    return null;
  }
}
