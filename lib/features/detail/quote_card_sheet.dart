import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../core/services/native_reader_bridge.dart';
import '../../core/theme/app_theme.dart';

class _CardStyle {
  final String id;
  final String name;
  final Color bg;
  final Color bgEnd;
  final Color fg;
  final Color sub;
  final Color accent;
  final Color border;

  const _CardStyle({
    required this.id,
    required this.name,
    required this.bg,
    required this.bgEnd,
    required this.fg,
    required this.sub,
    required this.accent,
    required this.border,
  });
}

const List<_CardStyle> _kQuoteCardStyles = [
  _CardStyle(
    id: 'dossier',
    name: '基金会档案',
    bg: Color(0xFF161518),
    bgEnd: Color(0xFF21181B),
    fg: Color(0xFFF3EFEA),
    sub: Color(0xFFA89F97),
    accent: Color(0xFFC83232),
    border: Color(0xFF3A2A2D),
  ),
  _CardStyle(
    id: 'parchment',
    name: '羊皮手札',
    bg: Color(0xFFF6EFE2),
    bgEnd: Color(0xFFEDE2CE),
    fg: Color(0xFF2E261E),
    sub: Color(0xFF7B6B58),
    accent: Color(0xFF9A3412),
    border: Color(0xFFD8C9B1),
  ),
  _CardStyle(
    id: 'minimal',
    name: '极简白瓷',
    bg: Color(0xFFFFFFFF),
    bgEnd: Color(0xFFF5F6F8),
    fg: Color(0xFF18181B),
    sub: Color(0xFF71717A),
    accent: Color(0xFF18181B),
    border: Color(0xFFE4E4E7),
  ),
  _CardStyle(
    id: 'midnight',
    name: '深海蓝黑',
    bg: Color(0xFF0B132B),
    bgEnd: Color(0xFF1C2541),
    fg: Color(0xFFF1F5F9),
    sub: Color(0xFF94A3B8),
    accent: Color(0xFF38BDF8),
    border: Color(0xFF2E3B5E),
  ),
];

/// 金句分享卡片生成器：支持 4 套排版主题，一键渲染 3× 高清 PNG 保存到相册
class QuoteCardSheet extends StatefulWidget {
  final String quote;
  final String sourceTitle;
  final String sourceLink;

  const QuoteCardSheet({
    super.key,
    required this.quote,
    required this.sourceTitle,
    this.sourceLink = '',
  });

  @override
  State<QuoteCardSheet> createState() => _QuoteCardSheetState();
}

class _QuoteCardSheetState extends State<QuoteCardSheet> {
  final GlobalKey _repaintKey = GlobalKey();
  int _styleIdx = 0;
  bool _saving = false;

  Future<void> _exportCard() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final boundary = _repaintKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) throw Exception('无法捕获卡片画面');
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) throw Exception('图片编码失败');
      final bytes = byteData.buffer.asUint8List();
      final name = 'scp_quote_${DateTime.now().millisecondsSinceEpoch}.png';
      final saved = await NativeReaderBridge.saveImageToGallery(
        bytes,
        fileName: name,
        mimeType: 'image/png',
      );
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('金句卡片已保存至相册：$saved'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('导出失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = _kQuoteCardStyles[_styleIdx];
    final codeLabel = widget.sourceLink
        .replaceFirst(RegExp(r'^/+'), '')
        .toUpperCase();

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  '金句分享卡片',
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
            const SizedBox(height: 8),

            // ── 预览与导出区域 ──
            RepaintBoundary(
              key: _repaintKey,
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [style.bg, style.bgEnd],
                  ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: style.border, width: 1.2),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 4,
                          height: 18,
                          decoration: BoxDecoration(
                            color: style.accent,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          codeLabel.isNotEmpty
                              ? 'ARCHIVE // $codeLabel'
                              : 'SCP FOUNDATION // EXCERPT',
                          style: TextStyle(
                            fontSize: 11,
                            letterSpacing: 1.3,
                            fontWeight: FontWeight.w700,
                            color: style.accent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      '“',
                      style: TextStyle(
                        fontSize: 40,
                        height: 0.7,
                        fontWeight: FontWeight.w800,
                        color: style.accent.withValues(alpha: 0.55),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.quote.trim(),
                      style: TextStyle(
                        fontSize: 16.5,
                        height: 1.75,
                        color: style.fg,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Container(
                      height: 1,
                      color: style.border.withValues(alpha: 0.8),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.sourceTitle.trim().isEmpty
                                ? 'SCP 基金会中国分部'
                                : '—— ${widget.sourceTitle.trim()}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: style.sub,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'SCP-CN',
                          style: TextStyle(
                            fontSize: 11,
                            letterSpacing: 1.0,
                            fontWeight: FontWeight.w700,
                            color: style.sub.withValues(alpha: 0.75),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: List.generate(_kQuoteCardStyles.length, (i) {
                final st = _kQuoteCardStyles[i];
                return ChoiceChip(
                  label: Text(st.name),
                  selected: _styleIdx == i,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    setState(() => _styleIdx = i);
                  },
                );
              }),
            ),

            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _saving ? null : _exportCard,
              icon: _saving
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: cs.onPrimary,
                      ),
                    )
                  : const Icon(Icons.save_alt_rounded, size: 18),
              label: Text(_saving ? '正在生成高清图片…' : '保存高清卡片至相册'),
            ),
          ],
        ),
      ),
    );
  }
}
