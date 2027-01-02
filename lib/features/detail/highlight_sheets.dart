import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/reading_highlight.dart';
import '../../core/theme/app_theme.dart';

/// 划线高亮与个人批注编辑器（新建或编辑已有高亮）
class HighlightEditorSheet extends StatefulWidget {
  final String quote;
  final String initialColorKey;
  final String initialNote;
  final bool isEditing;
  final VoidCallback? onDelete;
  final VoidCallback? onShareCard;
  final void Function(String colorKey, String note) onSave;

  const HighlightEditorSheet({
    super.key,
    required this.quote,
    this.initialColorKey = 'amber',
    this.initialNote = '',
    this.isEditing = false,
    this.onDelete,
    this.onShareCard,
    required this.onSave,
  });

  @override
  State<HighlightEditorSheet> createState() => _HighlightEditorSheetState();
}

class _HighlightEditorSheetState extends State<HighlightEditorSheet> {
  late String _colorKey = widget.initialColorKey;
  late final TextEditingController _noteCtrl =
      TextEditingController(text: widget.initialNote);

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = ReadingHighlight.colorOf(_colorKey);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  widget.isEditing ? '编辑划线与批注' : '划线高亮与批注',
                  style: TextStyle(
                    fontSize: HIG.title3,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
                const Spacer(),
                if (widget.onShareCard != null)
                  IconButton(
                    tooltip: '生成金句卡片',
                    icon: const Icon(Icons.style_outlined, size: 20),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onShareCard?.call();
                    },
                  ),
                if (widget.isEditing && widget.onDelete != null)
                  IconButton(
                    tooltip: '删除划线',
                    icon: Icon(Icons.delete_outline_rounded,
                        size: 20, color: cs.error),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onDelete?.call();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),

            // 原文摘录预览
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border(
                  left: BorderSide(color: accent, width: 3.5),
                ),
              ),
              child: Text(
                widget.quote.trim(),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: HIG.subhead,
                  height: 1.5,
                  color: cs.onSurface,
                ),
              ),
            ),

            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '荧光笔颜色',
                  style: TextStyle(
                    fontSize: HIG.footnote,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                ...ReadingHighlight.palette.map((p) {
                  final selected = _colorKey == p.key;
                  return Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _colorKey = p.key);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: p.color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected ? cs.onSurface : Colors.transparent,
                            width: 2.2,
                          ),
                        ),
                        child: selected
                            ? const Icon(Icons.check_rounded,
                                size: 15, color: Colors.white)
                            : null,
                      ),
                    ),
                  );
                }),
              ],
            ),

            const SizedBox(height: 12),
            TextField(
              controller: _noteCtrl,
              maxLines: 4,
              minLines: 2,
              decoration: const InputDecoration(
                labelText: '个人批注 / 想法（可选）',
                hintText: '记录伏笔、收容逻辑或阅读感想…',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () {
                HapticFeedback.selectionClick();
                Navigator.pop(context);
                widget.onSave(_colorKey, _noteCtrl.text.trim());
              },
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('保存划线'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 当前文档的全部划线与批注列表面板
class ArticleHighlightsSheet extends StatelessWidget {
  final List<ReadingHighlight> highlights;
  final void Function(ReadingHighlight h) onJump;
  final void Function(ReadingHighlight h) onEdit;
  final void Function(ReadingHighlight h) onDelete;
  final void Function(ReadingHighlight h) onShareCard;

  const ArticleHighlightsSheet({
    super.key,
    required this.highlights,
    required this.onJump,
    required this.onEdit,
    required this.onDelete,
    required this.onShareCard,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
              child: Row(
                children: [
                  Text(
                    '本文划线与批注 (${highlights.length})',
                    style: TextStyle(
                      fontSize: HIG.title3,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            if (highlights.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 36),
                child: Column(
                  children: [
                    Icon(Icons.border_color_outlined,
                        size: 36, color: cs.onSurfaceVariant),
                    const SizedBox(height: 10),
                    Text(
                      '暂无划线批注\n长按选中正文文字即可高亮划线或写笔记',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: HIG.subhead,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  itemCount: highlights.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final h = highlights[i];
                    final accent = ReadingHighlight.colorOf(h.colorKey);
                    return Material(
                      color: cs.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.pop(context);
                          onJump(h);
                        },
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: cs.outlineVariant.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.only(left: 10),
                                decoration: BoxDecoration(
                                  border: Border(
                                    left: BorderSide(color: accent, width: 3),
                                  ),
                                ),
                                child: Text(
                                  h.quote,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: HIG.subhead,
                                    height: 1.45,
                                    color: cs.onSurface,
                                  ),
                                ),
                              ),
                              if (h.note.trim().isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  h.note.trim(),
                                  style: TextStyle(
                                    fontSize: HIG.footnote,
                                    height: 1.4,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact),
                                    onPressed: () {
                                      Navigator.pop(context);
                                      onShareCard(h);
                                    },
                                    icon: const Icon(Icons.style_outlined,
                                        size: 15),
                                    label: const Text('金句卡'),
                                  ),
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact),
                                    onPressed: () {
                                      Navigator.pop(context);
                                      onEdit(h);
                                    },
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 15),
                                    label: const Text('编辑'),
                                  ),
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      foregroundColor: cs.error,
                                    ),
                                    onPressed: () {
                                      Navigator.pop(context);
                                      onDelete(h);
                                    },
                                    icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 15),
                                    label: const Text('删除'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
