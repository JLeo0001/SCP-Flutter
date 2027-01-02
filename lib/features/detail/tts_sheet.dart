import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/services/lvdou_tts_engine.dart';
import '../../core/services/native_reader_bridge.dart';
import '../../core/services/preference_service.dart';
import '../../core/services/tts_queue_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/liquid_glass.dart';

/// 阅读页离线朗读（绿豆 TTS）控制面板
class ReadingTtsSheet extends StatefulWidget {
  final String docTitle;
  final ValueNotifier<LvdouTtsState> state;
  final ValueNotifier<String?> sleepCountdown;
  final int initialSleepMinutes; // 0=关, -1=播完本篇, >0=分钟数
  final String initialVoice;
  final double initialSpeed;
  final double initialPitch;
  final VoidCallback onTogglePlay;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onStop;
  final VoidCallback onOpenLexicon;
  final void Function(int minutes) onSetSleepTimer;
  final void Function({String? voice, double? speed, double? pitch})
      onConfigChanged;

  const ReadingTtsSheet({
    super.key,
    required this.docTitle,
    required this.state,
    required this.sleepCountdown,
    required this.initialSleepMinutes,
    required this.initialVoice,
    required this.initialSpeed,
    required this.initialPitch,
    required this.onTogglePlay,
    required this.onPrev,
    required this.onNext,
    required this.onStop,
    required this.onOpenLexicon,
    required this.onSetSleepTimer,
    required this.onConfigChanged,
  });

  @override
  State<ReadingTtsSheet> createState() => _ReadingTtsSheetState();
}

class _ReadingTtsSheetState extends State<ReadingTtsSheet> {
  late String _voice = widget.initialVoice;
  late double _speed = widget.initialSpeed;
  late double _pitch = widget.initialPitch;
  late int _sleepMode = widget.initialSleepMinutes;
  late bool _autoNext = PreferenceService.getTtsAutoNext();

  String _statusLabel(LvdouTtsState s) {
    switch (s.status) {
      case 'loading':
        return '加载模型';
      case 'synthesizing':
        return '正在合成';
      case 'playing':
        return '朗读中';
      case 'paused':
        return '已暂停';
      case 'error':
        return '出错';
      default:
        return '就绪';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glass = context.liquidGlass.enabled;
    final cardBg = glass
        ? cs.surface.withValues(alpha: isDark ? 0.84 : 0.88)
        : cs.surfaceContainerLowest;
    final cardBorder = isDark
        ? Colors.white.withValues(alpha: glass ? 0.12 : 0.08)
        : Colors.black.withValues(alpha: glass ? 0.08 : 0.06);

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: ValueListenableBuilder<LvdouTtsState>(
          valueListenable: widget.state,
          builder: (context, s, _) {
            final progress = s.total > 0 && s.index >= 0
                ? '第 ${s.index + 1} / ${s.total} 段'
                : '离线就绪';
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── 顶栏标题 ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 0, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '离线朗读',
                                  style: TextStyle(
                                    fontSize: HIG.title3,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3,
                                    color: cs.onSurface,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: s.isPlaying
                                        ? cs.primary.withValues(alpha: 0.16)
                                        : cs.surfaceContainerHighest
                                            .withValues(alpha: 0.75),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    '${_statusLabel(s)} · $progress',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: s.isPlaying
                                          ? cs.primary
                                          : cs.onSurfaceVariant,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (widget.docTitle.trim().isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                widget.docTitle.trim(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: HIG.footnote,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          Navigator.pop(context);
                          widget.onOpenLexicon();
                        },
                        icon: const Icon(Icons.menu_book_rounded, size: 16),
                        label: const Text('词库'),
                      ),
                      const SizedBox(width: 4),
                      Tooltip(
                        message: '关闭',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => Navigator.pop(context),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest
                                  .withValues(alpha: isDark ? 0.7 : 0.8),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Icon(Icons.close_rounded,
                                size: 18, color: cs.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // ── 当前朗读段落预览与播控 ──
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: cardBorder, width: 0.8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        s.error != null && s.error!.isNotEmpty
                            ? s.error!
                            : (s.preview.isNotEmpty
                                ? s.preview
                                : '点击播放将从当前屏幕位置开始离线朗读；也可划词选择「从此处朗读」'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: HIG.subhead,
                          height: 1.4,
                          color: s.error != null && s.error!.isNotEmpty
                              ? cs.error
                              : cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          IconButton.filledTonal(
                            tooltip: '上一段',
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              widget.onPrev();
                            },
                            icon: const Icon(Icons.skip_previous_rounded),
                          ),
                          SizedBox(
                            width: 56,
                            height: 56,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                padding: EdgeInsets.zero,
                                shape: const CircleBorder(),
                              ),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                widget.onTogglePlay();
                              },
                              child: s.isBusy
                                  ? SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: cs.onPrimary,
                                      ),
                                    )
                                  : Icon(
                                      s.isPlaying
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      size: 30,
                                    ),
                            ),
                          ),
                          IconButton.filledTonal(
                            tooltip: '下一段',
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              widget.onNext();
                            },
                            icon: const Icon(Icons.skip_next_rounded),
                          ),
                          IconButton.outlined(
                            tooltip: '停止',
                            onPressed: s.isActive
                                ? () {
                                    HapticFeedback.selectionClick();
                                    widget.onStop();
                                  }
                                : null,
                            icon: const Icon(Icons.stop_rounded),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // ── 睡眠定时关闭 ──
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: cardBorder, width: 0.8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.bedtime_outlined,
                              size: 15, color: cs.onSurfaceVariant),
                          const SizedBox(width: 6),
                          Text(
                            '睡眠定时',
                            style: TextStyle(
                              fontSize: HIG.footnote,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const Spacer(),
                          ValueListenableBuilder<String?>(
                            valueListenable: widget.sleepCountdown,
                            builder: (_, label, __) {
                              if (label == null || label.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              return Text(
                                label,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: cs.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: const [
                          (val: 0, label: '关闭'),
                          (val: 15, label: '15 分钟'),
                          (val: 30, label: '30 分钟'),
                          (val: 60, label: '60 分钟'),
                          (val: -1, label: '播完本篇'),
                        ].map((opt) {
                          return ChoiceChip(
                            label: Text(opt.label),
                            selected: _sleepMode == opt.val,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) {
                              HapticFeedback.selectionClick();
                              setState(() => _sleepMode = opt.val);
                              widget.onSetSleepTimer(opt.val);
                            },
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // ── 音色与参数 ──
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: cardBorder, width: 0.8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '音色',
                        style: TextStyle(
                          fontSize: HIG.footnote,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: kLvdouVoices.map((v) {
                          final selected = _voice == v.id;
                          return ChoiceChip(
                            label: Text(v.name),
                            selected: selected,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) {
                              HapticFeedback.selectionClick();
                              setState(() => _voice = v.id);
                              widget.onConfigChanged(voice: v.id);
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          SizedBox(
                            width: 44,
                            child: Text(
                              '语速',
                              style: TextStyle(
                                fontSize: HIG.footnote,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: _speed,
                              min: 0.6,
                              max: 1.8,
                              divisions: 24,
                              onChanged: (v) => setState(() => _speed = v),
                              onChangeEnd: (v) =>
                                  widget.onConfigChanged(speed: v),
                            ),
                          ),
                          SizedBox(
                            width: 44,
                            child: Text(
                              '${_speed.toStringAsFixed(2)}×',
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          SizedBox(
                            width: 44,
                            child: Text(
                              '音高',
                              style: TextStyle(
                                fontSize: HIG.footnote,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: _pitch,
                              min: -12,
                              max: 12,
                              divisions: 24,
                              onChanged: (v) => setState(() => _pitch = v),
                              onChangeEnd: (v) =>
                                  widget.onConfigChanged(pitch: v),
                            ),
                          ),
                          SizedBox(
                            width: 44,
                            child: Text(
                              '${_pitch >= 0 ? '+' : ''}${_pitch.round()}',
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: cs.onSurface.withValues(alpha: 0.045),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Icon(Icons.playlist_play_rounded,
                              size: 18, color: cs.primary),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              '播完自动连播下一篇',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w500),
                            ),
                          ),
                          Switch.adaptive(
                            value: _autoNext,
                            onChanged: (v) {
                              PreferenceService.setTtsAutoNext(v);
                              setState(() => _autoNext = v);
                            },
                          ),
                        ],
                      ),
                      ListenableBuilder(
                        listenable: TtsQueueStore.instance,
                        builder: (ctx, _) {
                          final q = TtsQueueStore.instance.items;
                          if (q.isEmpty) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '听书队列为空：未加入队列时将自动顺延至下一编号 SCP',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    '待播队列（${q.length} 篇）',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                  const Spacer(),
                                  TextButton(
                                    onPressed: () =>
                                        TtsQueueStore.instance.clear(),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6),
                                      minimumSize: const Size(0, 24),
                                    ),
                                    child: const Text('清空',
                                        style: TextStyle(fontSize: 11.5)),
                                  ),
                                ],
                              ),
                              for (var i = 0; i < q.length && i < 4; i++)
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${i + 1}. ${q[i].title.isNotEmpty ? q[i].title : q[i].link}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.close_rounded,
                                          size: 15),
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                          minWidth: 24, minHeight: 24),
                                      onPressed: () =>
                                          TtsQueueStore.instance.removeAt(i),
                                    ),
                                  ],
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  NativeReaderBridge.supportsNativeTtsAudio
                      ? '已启用原生音频与通知栏媒控（支持后台/息屏播放）· 绿豆 TTS 离线引擎'
                      : '内置离线引擎：绿豆 TTS（di404/lvdou-tts · 约 129 KB 含拼音模型，仅限非商业用途）',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.4,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
