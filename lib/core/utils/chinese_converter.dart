import 'dart:convert';
import 'dart:isolate';
import 'package:flutter/services.dart';

/// 简繁转换器 — 基于 OpenCC 官方词典（Apache-2.0）
///
/// 词典文件（assets/data/，来自 BYVoid/OpenCC 发布版 opencc-data 1.4.1）：
///   - TSCharacters.txt / TSPhrases.txt  : 繁→简（单字 + 短语）
///   - STCharacters.txt / STPhrases.txt  : 简→繁（单字 + 短语）
/// 优化：4 份词典并行读取 + Dart 3 Isolate.run 后台解析，避免 1.1MB 词典阻塞 UI 主线程。
class ChineseConverter {
  static const _assetDir = 'assets/data';

  // 繁→简
  static Map<String, String>? _t2sChars;
  static Map<String, String>? _t2sPhrases;
  // 简→繁
  static Map<String, String>? _s2tChars;
  static Map<String, String>? _s2tPhrases;

  static int _maxPhraseLen = 1;
  static Set<String>? _phraseStarts;
  static bool _loaded = false;
  static Future<void>? _loading;

  /// 确保词典已加载（幂等；首次调用并行异步解析，之后直接返回）。
  static Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _load();
  }

  static Future<void> _load() async {
    try {
      // 并行读取全部 4 份 OpenCC 词典资产
      final raw = await Future.wait<String>([
        rootBundle.loadString('$_assetDir/TSPhrases.txt'),
        rootBundle.loadString('$_assetDir/TSCharacters.txt'),
        rootBundle.loadString('$_assetDir/STPhrases.txt'),
        rootBundle.loadString('$_assetDir/STCharacters.txt'),
      ]);

      // 将词典解析与前缀索引构建移至后台 Isolate，避免主线程掉帧
      final parsed = await Isolate.run<_ParsedDicts>(() => _parseAll(raw));
      _t2sPhrases = parsed.t2sPhrases;
      _t2sChars = parsed.t2sChars;
      _s2tPhrases = parsed.s2tPhrases;
      _s2tChars = parsed.s2tChars;
      _maxPhraseLen = parsed.maxPhraseLen;
      _phraseStarts = parsed.phraseStarts;
      _loaded = true;
    } finally {
      _loading = null;
    }
  }

  static _ParsedDicts _parseAll(List<String> raw) {
    final t2sPhrases = _parseDictText(raw[0]);
    final t2sChars = _parseDictText(raw[1]);
    final s2tPhrases = _parseDictText(raw[2]);
    final s2tChars = _parseDictText(raw[3]);

    var maxLen = 1;
    final starts = <String>{};
    for (final map in [t2sPhrases, s2tPhrases]) {
      for (final key in map.keys) {
        if (key.length > maxLen) maxLen = key.length;
        starts.add(key[0]);
      }
    }
    return _ParsedDicts(
      t2sPhrases: t2sPhrases,
      t2sChars: t2sChars,
      s2tPhrases: s2tPhrases,
      s2tChars: s2tChars,
      maxPhraseLen: maxLen,
      phraseStarts: starts,
    );
  }

  /// 解析 OpenCC 词典文本：`key\tvalue1 value2 ...`，取第一个映射。
  static Map<String, String> _parseDictText(String text) {
    final map = <String, String>{};
    final lines = const LineSplitter().convert(text);
    for (final line in lines) {
      if (line.isEmpty || line.startsWith('#')) continue;
      final tab = line.indexOf('\t');
      if (tab <= 0) continue;
      final key = line.substring(0, tab);
      final rest = line.substring(tab + 1);
      final sp = rest.indexOf(' ');
      map[key] = sp == -1 ? rest : rest.substring(0, sp);
    }
    return map;
  }

  static String toTraditional(String text) {
    if (!_loaded) return text;
    return _convert(text, _s2tPhrases!, _s2tChars!);
  }

  static String toSimplified(String text) {
    if (!_loaded) return text;
    return _convert(text, _t2sPhrases!, _t2sChars!);
  }

  static String _convert(
      String text, Map<String, String> phrases, Map<String, String> chars) {
    final buf = StringBuffer();
    final starts = _phraseStarts!;
    final n = text.length;
    int i = 0;
    while (i < n) {
      if (starts.contains(text[i])) {
        final maxTry = (n - i) < _maxPhraseLen ? (n - i) : _maxPhraseLen;
        String? hit;
        for (int l = maxTry; l >= 2; l--) {
          final v = phrases[text.substring(i, i + l)];
          if (v != null) {
            hit = v;
            buf.write(v);
            i += l;
            break;
          }
        }
        if (hit != null) continue;
      }
      final c = text[i];
      buf.write(chars[c] ?? c);
      i++;
    }
    return buf.toString();
  }
}

class _ParsedDicts {
  const _ParsedDicts({
    required this.t2sPhrases,
    required this.t2sChars,
    required this.s2tPhrases,
    required this.s2tChars,
    required this.maxPhraseLen,
    required this.phraseStarts,
  });

  final Map<String, String> t2sPhrases;
  final Map<String, String> t2sChars;
  final Map<String, String> s2tPhrases;
  final Map<String, String> s2tChars;
  final int maxPhraseLen;
  final Set<String> phraseStarts;
}
