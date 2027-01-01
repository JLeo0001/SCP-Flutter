/// 离线朗读（绿豆 TTS）自定义语音词库条目
enum TtsLexiconMode {
  /// 文本替换：在送入 g2p.wasm 前替换为目标读法文本（适合英文分级、缩写、专有名词）
  replace,

  /// 指定拼音：跳过 g2p.wasm，直接输出带声调拼音（1–4 四声，5 轻声；适合多音字纠音）
  pinyin,
}

class TtsLexiconEntry {
  final String id;
  final String source;
  final String target;
  final TtsLexiconMode mode;
  final bool enabled;
  final bool isBuiltin;

  const TtsLexiconEntry({
    required this.id,
    required this.source,
    required this.target,
    this.mode = TtsLexiconMode.replace,
    this.enabled = true,
    this.isBuiltin = false,
  });

  TtsLexiconEntry copyWith({
    String? id,
    String? source,
    String? target,
    TtsLexiconMode? mode,
    bool? enabled,
    bool? isBuiltin,
  }) {
    return TtsLexiconEntry(
      id: id ?? this.id,
      source: source ?? this.source,
      target: target ?? this.target,
      mode: mode ?? this.mode,
      enabled: enabled ?? this.enabled,
      isBuiltin: isBuiltin ?? this.isBuiltin,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'source': source,
        'target': target,
        'mode': mode.name,
        'enabled': enabled,
      };

  /// 传递给 WebView 运行时的精简格式
  Map<String, String> toRuntimeMap() => {
        's': source,
        't': target,
        'm': mode.name,
      };

  factory TtsLexiconEntry.fromJson(Map<String, dynamic> m) {
    final modeStr = (m['mode'] ?? 'replace').toString();
    return TtsLexiconEntry(
      id: (m['id'] ?? 'c_${DateTime.now().microsecondsSinceEpoch}').toString(),
      source: (m['source'] ?? '').toString().trim(),
      target: (m['target'] ?? '').toString().trim(),
      mode: modeStr == 'pinyin' ? TtsLexiconMode.pinyin : TtsLexiconMode.replace,
      enabled: m['enabled'] is bool ? m['enabled'] as bool : true,
      isBuiltin: false,
    );
  }
}

/// 内置 SCP 基金会常用默认语音词库
const List<TtsLexiconEntry> kDefaultTtsLexicon = [
  // ── 收容等级 ──
  TtsLexiconEntry(id: 'b_keter', source: 'Keter', target: '克特尔', isBuiltin: true),
  TtsLexiconEntry(id: 'b_euclid', source: 'Euclid', target: '欧几里得', isBuiltin: true),
  TtsLexiconEntry(id: 'b_safe', source: 'Safe', target: '安全', isBuiltin: true),
  TtsLexiconEntry(id: 'b_thaumiel', source: 'Thaumiel', target: '陶米尔', isBuiltin: true),
  TtsLexiconEntry(id: 'b_apollyon', source: 'Apollyon', target: '阿波利翁', isBuiltin: true),
  TtsLexiconEntry(id: 'b_archon', source: 'Archon', target: '执政官', isBuiltin: true),
  TtsLexiconEntry(id: 'b_neutralized', source: 'Neutralized', target: '无效化', isBuiltin: true),
  TtsLexiconEntry(id: 'b_explained', source: 'Explained', target: '已解明', isBuiltin: true),

  // ── 常见缩写与机构术语 ──
  TtsLexiconEntry(id: 'b_mtf', source: 'MTF', target: '机动特遣队', isBuiltin: true),
  TtsLexiconEntry(id: 'b_goi', source: 'GOI', target: '相关组织', isBuiltin: true),
  TtsLexiconEntry(id: 'b_poi', source: 'POI', target: '相关人员', isBuiltin: true),
  TtsLexiconEntry(id: 'b_o5', source: 'O5', target: '欧五', isBuiltin: true),
  TtsLexiconEntry(id: 'b_site', source: 'Site-', target: '站点 ', isBuiltin: true),
  TtsLexiconEntry(id: 'b_area', source: 'Area-', target: '区域 ', isBuiltin: true),
  TtsLexiconEntry(id: 'b_dr', source: 'Dr.', target: '博士 ', isBuiltin: true),
  TtsLexiconEntry(id: 'b_foundation', source: 'Foundation', target: '基金会', isBuiltin: true),

  // ── 常见希腊字母（机动特遣队 / 协议名） ──
  TtsLexiconEntry(id: 'b_alpha', source: 'Alpha', target: '阿尔法', isBuiltin: true),
  TtsLexiconEntry(id: 'b_beta', source: 'Beta', target: '贝塔', isBuiltin: true),
  TtsLexiconEntry(id: 'b_gamma', source: 'Gamma', target: '伽马', isBuiltin: true),
  TtsLexiconEntry(id: 'b_delta', source: 'Delta', target: '德尔塔', isBuiltin: true),
  TtsLexiconEntry(id: 'b_epsilon', source: 'Epsilon', target: '艾普西隆', isBuiltin: true),
  TtsLexiconEntry(id: 'b_sigma', source: 'Sigma', target: '西格玛', isBuiltin: true),
  TtsLexiconEntry(id: 'b_omega', source: 'Omega', target: '欧米茄', isBuiltin: true),
  TtsLexiconEntry(id: 'b_tau', source: 'Tau', target: '陶', isBuiltin: true),

  // ── 常见 SCP 中文多音字与术语纠音（指定拼音） ──
  TtsLexiconEntry(
    id: 'b_py_chongshourong',
    source: '重收容',
    target: 'chong2 shou1 rong2',
    mode: TtsLexiconMode.pinyin,
    isBuiltin: true,
  ),
  TtsLexiconEntry(
    id: 'b_py_chongdingyi',
    source: '重定义',
    target: 'chong2 ding4 yi4',
    mode: TtsLexiconMode.pinyin,
    isBuiltin: true,
  ),
  TtsLexiconEntry(
    id: 'b_py_moyin',
    source: '模因',
    target: 'mo2 yin1',
    mode: TtsLexiconMode.pinyin,
    isBuiltin: true,
  ),
  TtsLexiconEntry(
    id: 'b_py_nimoyin',
    source: '逆模因',
    target: 'ni4 mo2 yin1',
    mode: TtsLexiconMode.pinyin,
    isBuiltin: true,
  ),
  TtsLexiconEntry(
    id: 'b_py_tansuo',
    source: '坍缩',
    target: 'tan1 suo1',
    mode: TtsLexiconMode.pinyin,
    isBuiltin: true,
  ),
  TtsLexiconEntry(
    id: 'b_py_ezhi',
    source: '遏制',
    target: 'e4 zhi4',
    mode: TtsLexiconMode.pinyin,
    isBuiltin: true,
  ),
  TtsLexiconEntry(
    id: 'b_py_xingzong',
    source: '行踪',
    target: 'xing2 zong1',
    mode: TtsLexiconMode.pinyin,
    isBuiltin: true,
  ),
  TtsLexiconEntry(
    id: 'b_py_chuli',
    source: '处理',
    target: 'chu3 li3',
    mode: TtsLexiconMode.pinyin,
    isBuiltin: true,
  ),
];
