import 'package:flutter/material.dart';

/// 自定义书单 / 收藏分组模型
class ReadingListModel {
  final String id;
  final String name;
  final String description;
  final String colorKey;
  final int createdAt;
  final int updatedAt;
  final int itemCount;

  const ReadingListModel({
    required this.id,
    required this.name,
    this.description = '',
    this.colorKey = 'crimson',
    required this.createdAt,
    required this.updatedAt,
    this.itemCount = 0,
  });

  ReadingListModel copyWith({
    String? name,
    String? description,
    String? colorKey,
    int? updatedAt,
    int? itemCount,
  }) {
    return ReadingListModel(
      id: id,
      name: name ?? this.name,
      description: description ?? this.description,
      colorKey: colorKey ?? this.colorKey,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      itemCount: itemCount ?? this.itemCount,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'description': description,
        'color_key': colorKey,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory ReadingListModel.fromMap(Map<String, dynamic> m) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return ReadingListModel(
      id: (m['id'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      description: (m['description'] ?? '').toString(),
      colorKey: (m['color_key'] ?? m['colorKey'] ?? 'crimson').toString(),
      createdAt: (m['created_at'] as num?)?.toInt() ??
          (m['createdAt'] as num?)?.toInt() ??
          now,
      updatedAt: (m['updated_at'] as num?)?.toInt() ??
          (m['updatedAt'] as num?)?.toInt() ??
          now,
      itemCount: (m['item_count'] as num?)?.toInt() ?? 0,
    );
  }

  static const List<({String key, String label, Color color})> palette = [
    (key: 'crimson', label: '深红', color: Color(0xFFB91C1C)),
    (key: 'indigo', label: '靛蓝', color: Color(0xFF4F46E5)),
    (key: 'emerald', label: '翠绿', color: Color(0xFF059669)),
    (key: 'amber', label: '琥珀', color: Color(0xFFD97706)),
    (key: 'violet', label: '紫罗兰', color: Color(0xFF7C3AED)),
    (key: 'slate', label: '石板灰', color: Color(0xFF475569)),
  ];

  static Color colorOf(String key) {
    for (final p in palette) {
      if (p.key == key) return p.color;
    }
    return palette.first.color;
  }
}

/// 书单中的单个条目
class ReadingListItem {
  final String listId;
  final String link;
  final String title;
  final int addedAt;

  const ReadingListItem({
    required this.listId,
    required this.link,
    required this.title,
    required this.addedAt,
  });

  Map<String, dynamic> toMap() => {
        'list_id': listId,
        'link': link,
        'title': title,
        'added_at': addedAt,
      };

  factory ReadingListItem.fromMap(Map<String, dynamic> m) {
    return ReadingListItem(
      listId: (m['list_id'] ?? m['listId'] ?? '').toString(),
      link: (m['link'] ?? '').toString(),
      title: (m['title'] ?? '').toString(),
      addedAt: (m['added_at'] as num?)?.toInt() ??
          (m['addedAt'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }
}
