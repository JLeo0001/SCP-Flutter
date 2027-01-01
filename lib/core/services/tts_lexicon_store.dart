import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/tts_lexicon_entry.dart';

/// 离线朗读自定义语音词库持久化存储
class TtsLexiconStore {
  static const String _kGlobalEnabled = 'tts_lexicon_enabled';
  static const String _kCustomEntries = 'tts_lexicon_custom';
  static const String _kDisabledBuiltins = 'tts_lexicon_disabled_builtins';

  static SharedPreferences? _prefs;

  static Future<SharedPreferences> _ensurePrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  static Future<bool> isGlobalEnabled() async {
    final p = await _ensurePrefs();
    return p.getBool(_kGlobalEnabled) ?? true;
  }

  static Future<void> setGlobalEnabled(bool v) async {
    final p = await _ensurePrefs();
    await p.setBool(_kGlobalEnabled, v);
  }

  static Future<List<TtsLexiconEntry>> loadCustom() async {
    final p = await _ensurePrefs();
    final raw = p.getString(_kCustomEntries);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((m) => TtsLexiconEntry.fromJson(Map<String, dynamic>.from(m)))
          .where((e) => e.source.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<Set<String>> _loadDisabledBuiltins() async {
    final p = await _ensurePrefs();
    return (p.getStringList(_kDisabledBuiltins) ?? const []).toSet();
  }

  /// 返回全部词条（自定义置顶，内置按默认顺序排列）
  static Future<List<TtsLexiconEntry>> loadAll() async {
    final custom = await loadCustom();
    final disabled = await _loadDisabledBuiltins();
    final builtins = kDefaultTtsLexicon
        .map((e) => e.copyWith(enabled: !disabled.contains(e.id)))
        .toList();
    return [...custom, ...builtins];
  }

  /// 返回当前生效的运行时词条列表（按原文长度降序，自定义优先覆盖同名内置词条）
  static Future<List<Map<String, String>>> loadActiveRuntimeMaps() async {
    if (!await isGlobalEnabled()) return const [];
    final all = await loadAll();
    final seen = <String>{};
    final active = <TtsLexiconEntry>[];
    for (final e in all) {
      if (!e.enabled || e.source.isEmpty || e.target.isEmpty) continue;
      final key = e.source.toLowerCase();
      if (seen.add(key)) active.add(e);
    }
    active.sort((a, b) => b.source.length.compareTo(a.source.length));
    return active.map((e) => e.toRuntimeMap()).toList();
  }

  static Future<void> saveCustom(List<TtsLexiconEntry> list) async {
    final p = await _ensurePrefs();
    final payload = list.where((e) => !e.isBuiltin).map((e) => e.toJson()).toList();
    await p.setString(_kCustomEntries, jsonEncode(payload));
  }

  static Future<void> upsertCustom(TtsLexiconEntry entry) async {
    final list = await loadCustom();
    final idx = list.indexWhere((e) => e.id == entry.id);
    if (idx >= 0) {
      list[idx] = entry.copyWith(isBuiltin: false);
    } else {
      list.insert(0, entry.copyWith(isBuiltin: false));
    }
    await saveCustom(list);
  }

  static Future<void> deleteCustom(String id) async {
    final list = await loadCustom();
    list.removeWhere((e) => e.id == id);
    await saveCustom(list);
  }

  static Future<void> toggleEntry(TtsLexiconEntry entry, bool enabled) async {
    if (entry.isBuiltin) {
      final p = await _ensurePrefs();
      final disabled = await _loadDisabledBuiltins();
      if (enabled) {
        disabled.remove(entry.id);
      } else {
        disabled.add(entry.id);
      }
      await p.setStringList(_kDisabledBuiltins, disabled.toList());
    } else {
      await upsertCustom(entry.copyWith(enabled: enabled));
    }
  }

  static Future<void> resetBuiltinSwitches() async {
    final p = await _ensurePrefs();
    await p.remove(_kDisabledBuiltins);
  }

  static Future<String> exportCustomJson() async {
    final list = await loadCustom();
    return const JsonEncoder.withIndent('  ')
        .convert(list.map((e) => e.toJson()).toList());
  }

  /// 导入自定义词库 JSON，返回新增/更新条数
  static Future<int> importCustomJson(String raw) async {
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('JSON 顶层必须是词条数组');
    }
    final existing = await loadCustom();
    final bySource = {for (final e in existing) e.source.toLowerCase(): e};
    var count = 0;
    for (final item in decoded) {
      if (item is! Map) continue;
      final parsed = TtsLexiconEntry.fromJson(Map<String, dynamic>.from(item));
      if (parsed.source.isEmpty || parsed.target.isEmpty) continue;
      bySource[parsed.source.toLowerCase()] = parsed;
      count++;
    }
    await saveCustom(bySource.values.toList());
    return count;
  }
}
