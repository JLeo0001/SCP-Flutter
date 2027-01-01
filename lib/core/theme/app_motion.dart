import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 全应用统一动效系统（适用于默认主题与液态玻璃所有明暗模式）。
///
/// 设计融合：
/// - Material 3 Expressive 弹簧物理体系（Spatial 空间动效带轻微过冲 + Effects 零过冲）
/// - Apple HIG 流畅触控微交互（按压回弹 + 轻触觉反馈 + 交错入场）
/// - 无障碍：自动遵循系统「减弱动态效果」(MediaQuery.maybeDisableAnimationsOf)
class AppMotion {
  AppMotion._();

  // ── 时长令牌 ──
  static const Duration fast = Duration(milliseconds: 180);
  static const Duration medium = Duration(milliseconds: 300);
  static const Duration slow = Duration(milliseconds: 420);
  static const Duration page = Duration(milliseconds: 340);
  static const Duration theme = Duration(milliseconds: 360);

  // ── 曲线令牌 ──
  /// 空间位移动效（M3 Expressive / iOS 流体弹簧感，带柔和收尾）
  static const Curve spatialCurve = Cubic(0.22, 1.0, 0.36, 1.0);

  /// 带轻弹性的强调曲线（用于按压回弹、开关与胶囊滑块）
  static const Curve springBounce = Cubic(0.34, 1.32, 0.64, 1.0);

  /// 敏捷交互曲线（用于按钮缩放、展开收起）
  static const Curve snappyCurve = Cubic(0.2, 0.0, 0.0, 1.0);

  /// 效果类零过冲曲线（用于透明度、颜色、主题切换）
  static const Curve effectsCurve = Curves.easeOutCubic;

  /// 检查当前上下文是否开启「减弱动态效果」
  static bool reduceMotion(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

/// 统一按压微交互容器：GPU 合成层缩放 + 轻触觉反馈，零布局重排。
/// 所有主题模式（默认日/夜、液态玻璃日/夜）均可直接复用。
class AppPressable extends StatefulWidget {
  const AppPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.enableHaptics = false,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final bool enableHaptics;
  final bool enabled;

  @override
  State<AppPressable> createState() => _AppPressableState();
}

class _AppPressableState extends State<AppPressable> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (!widget.enabled || _pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = AppMotion.reduceMotion(context);
    final active = _pressed && widget.enabled && !reduce;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: widget.enabled ? (_) => _setPressed(true) : null,
      onTapUp: widget.enabled ? (_) => _setPressed(false) : null,
      onTapCancel: widget.enabled ? () => _setPressed(false) : null,
      onTap: widget.enabled && widget.onTap != null
          ? () {
              if (widget.enableHaptics) {
                HapticFeedback.selectionClick();
              }
              widget.onTap!();
            }
          : null,
      onLongPress: widget.enabled ? widget.onLongPress : null,
      child: AnimatedScale(
        scale: active ? widget.pressedScale : 1.0,
        duration: reduce ? Duration.zero : AppMotion.fast,
        curve: active ? AppMotion.snappyCurve : AppMotion.springBounce,
        child: AnimatedOpacity(
          opacity: active ? 0.88 : 1.0,
          duration: reduce ? Duration.zero : const Duration(milliseconds: 120),
          curve: AppMotion.effectsCurve,
          child: widget.child,
        ),
      ),
    );
  }
}

/// 列表/网格交错入场动效（纯合成层 Fade + Slide，限制最大延迟防长列表拖沓）。
class AppStaggeredEntrance extends StatefulWidget {
  const AppStaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.slideOffset = const Offset(0, 0.06),
  });

  final Widget child;
  final int index;
  final Offset slideOffset;

  @override
  State<AppStaggeredEntrance> createState() => _AppStaggeredEntranceState();
}

class _AppStaggeredEntranceState extends State<AppStaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.medium,
    );
    final curved = CurvedAnimation(
      parent: _controller,
      curve: AppMotion.spatialCurve,
    );
    _opacity = CurvedAnimation(
      parent: _controller,
      curve: AppMotion.effectsCurve,
    );
    _slide = Tween<Offset>(
      begin: widget.slideOffset,
      end: Offset.zero,
    ).animate(curved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (AppMotion.reduceMotion(context)) {
      _controller.value = 1.0;
      return;
    }
    final delayMs = (widget.index.clamp(0, 8)) * 32;
    if (delayMs == 0) {
      _controller.forward();
    } else {
      Future<void>.delayed(Duration(milliseconds: delayMs), () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(
        position: _slide,
        child: widget.child,
      ),
    );
  }
}

/// 保持页面状态的底部/侧边 Tab 流畅切换器：
/// 保留 IndexedStack 的全部状态，同时赋予轻微缩放 + 淡入过渡，
/// 适用于默认主题与液态玻璃主题。
class AppAnimatedTabSwitcher extends StatelessWidget {
  const AppAnimatedTabSwitcher({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final reduce = AppMotion.reduceMotion(context);
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 240);

    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < children.length; i++)
          IgnorePointer(
            ignoring: i != index,
            child: TickerMode(
              enabled: i == index,
              child: AnimatedOpacity(
                opacity: i == index ? 1.0 : 0.0,
                duration: duration,
                curve: AppMotion.effectsCurve,
                child: AnimatedScale(
                  scale: i == index ? 1.0 : 0.985,
                  duration: duration,
                  curve: AppMotion.spatialCurve,
                  child: children[i],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
