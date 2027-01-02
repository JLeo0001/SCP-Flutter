import 'package:flutter/material.dart';

/// 正文划线高亮与批注模型
class ReadingHighlight {
  final String id;
  final String link;
  final String title;
  final String quote;
  final String note;

  /// amber | mint | sky | rose
  final String colorKey;
  final int createdAt;
  final int updatedAt;

  const ReadingHighlight({
    required this.id,
    required this.link,
    required this.title,
    required this.quote,
    this.note = '',
    this.colorKey = 'amber',
    required this.createdAt,
    required this.updatedAt,
  });

  ReadingHighlight copyWith({
    String? quote,
    String? note,
    String? colorKey,
    int? updatedAt,
  }) {
    return ReadingHighlight(
      id: id,
      link: link,
      title: title,
      quote: quote ?? this.quote,
      note: note ?? this.note,
      colorKey: colorKey ?? this.colorKey,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'link': link,
        'title': title,
        'quote': quote,
        'note': note,
        'color_key': colorKey,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory ReadingHighlight.fromMap(Map<String, dynamic> m) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return ReadingHighlight(
      id: (m['id'] ?? '').toString(),
      link: (m['link'] ?? '').toString(),
      title: (m['title'] ?? '').toString(),
      quote: (m['quote'] ?? '').toString(),
      note: (m['note'] ?? '').toString(),
      colorKey: (m['color_key'] ?? m['colorKey'] ?? 'amber').toString(),
      createdAt: (m['created_at'] as num?)?.toInt() ??
          (m['createdAt'] as num?)?.toInt() ??
          now,
      updatedAt: (m['updated_at'] as num?)?.toInt() ??
          (m['updatedAt'] as num?)?.toInt() ??
          now,
    );
  }

  static const List<({String key, String label, Color color})> palette = [
    (key: 'amber', label: '琥珀', color: Color(0xFFF59E0B)),
    (key: 'mint', label: '薄荷', color: Color(0xFF10B981)),
    (key: 'sky', label: '天蓝', color: Color(0xFF3B82F6)),
    (key: 'rose', label: '玫瑰', color: Color(0xFFF43F5E)),
  ];

  static Color colorOf(String key) {
    for (final p in palette) {
      if (p.key == key) return p.color;
    }
    return palette.first.color;
  }
}
