import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:stunning_ui/stunning_ui.dart' as sui;

import 'app_theme.dart';
import 'shadcn_shell.dart';

// ═══════════════════════════════════════════════════════════
//  主题入口
// ═══════════════════════════════════════════════════════════

/// 构建 Stunning UI 主题：
/// - Material 层使用 StunningTheme 自动派生的 ColorScheme
///   （动态取色 seed 与普通主题一致，品牌色不变）
/// - 同时注册 StunningTheme 扩展，供 AppStunning* 适配器路由判断
ThemeData buildStunningTheme(ColorScheme cs, Brightness brightness) {
  final ext = stunningThemeFromScheme(cs, brightness);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ext.colorScheme ?? cs,
    pageTransitionsTheme: appPageTransitionsTheme,
    extensions: <ThemeExtension<dynamic>>[ext],
    scaffoldBackgroundColor: brightness == Brightness.dark
        ? const Color(0xFF0E0E13)
        : const Color(0xFFF7F7FA),
    appBarTheme: AppBarTheme(
      centerTitle: true, elevation: 0,
      backgroundColor: Colors.transparent,
      foregroundColor: ext.textPrimary,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: ext.surfaceGlass,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: DividerThemeData(color: ext.borderColor, space: 1),
  );
}

/// 由本项目的 Material ColorScheme 派生 StunningTheme（保持品牌主色一致）。
sui.StunningTheme stunningThemeFromScheme(ColorScheme cs, Brightness brightness) {
  return sui.StunningTheme.generate(
    seedColor: cs.primary,
    brightness: brightness,
    style: sui.StunningUIStyle.minimal,
  );
}

// ═══════════════════════════════════════════════════════════
//  上下文取扩展
// ═══════════════════════════════════════════════════════════

/// 从当前 Theme 取 StunningTheme 扩展；未注册时按 brightness 兜底生成，
/// 保证适配器在任何主题下都能安全调用。
extension StunningContext on BuildContext {
  sui.StunningTheme get suiTheme =>
      Theme.of(this).extension<sui.StunningTheme>() ??
      stunningThemeFromScheme(Theme.of(this).colorScheme, Theme.of(this).brightness);

  /// 当前是否应以 Stunning 样式渲染组件。
  bool get stunningEnabled => AppTheme.isStunning;
}

// ═══════════════════════════════════════════════════════════
//  适配器：与 AppGlass* 同参同语义，Stunning 样式生效时走 stunning_ui
// ═══════════════════════════════════════════════════════════

/// AppBar：Stunning 模式用 StunningAppBar（毛玻璃 + 底部描边）。
class AppStunningAppBar extends StatelessWidget implements PreferredSizeWidget {
  const AppStunningAppBar({
    super.key,
    this.title,
    this.leading,
    this.actions,
    this.automaticallyImplyLeading = true,
    this.bottom,
    this.centerTitle,
    this.backgroundColor,
    this.foregroundColor,
    this.elevation,
    this.toolbarHeight,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget>? actions;
  final bool automaticallyImplyLeading;
  final PreferredSizeWidget? bottom;
  final bool? centerTitle;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double? elevation;
  final double? toolbarHeight;

  @override
  Size get preferredSize {
    final h = toolbarHeight ?? kToolbarHeight;
    return Size.fromHeight(h + (bottom?.preferredSize.height ?? 0));
  }

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return AppBar(
        title: title, leading: leading, actions: actions,
        automaticallyImplyLeading: automaticallyImplyLeading,
        bottom: bottom, centerTitle: centerTitle,
        backgroundColor: backgroundColor, foregroundColor: foregroundColor,
        elevation: elevation, toolbarHeight: toolbarHeight,
      );
    }
    final bar = _StunningAppBarProxy(
      title: title,
      leading: leading,
      actions: actions,
      automaticallyImplyLeading: automaticallyImplyLeading,
      centerTitle: centerTitle,
      backgroundColor: backgroundColor,
      toolbarHeight: toolbarHeight ?? kToolbarHeight,
    );
    if (bottom == null) return bar;
    // StunningAppBar 本身不带 bottom；这里纵向拼接并保持 PreferredSize 语义
    return _AppBarWithBottom(bar: bar, bottom: bottom!);
  }
}

class _AppBarWithBottom extends StatelessWidget implements PreferredSizeWidget {
  const _AppBarWithBottom({required this.bar, required this.bottom});
  final PreferredSizeWidget bar;
  final PreferredSizeWidget bottom;
  @override
  Size get preferredSize => Size.fromHeight(
      bar.preferredSize.height + bottom.preferredSize.height);
  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [bar, bottom]);
}

/// StunningAppBar 不支持 automaticallyImplyLeading，这里包一层补返回键。
class _StunningAppBarProxy extends StatelessWidget implements PreferredSizeWidget {
  const _StunningAppBarProxy({
    this.title,
    this.leading,
    this.actions,
    this.automaticallyImplyLeading = true,
    this.centerTitle,
    this.backgroundColor,
    this.toolbarHeight = kToolbarHeight,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget>? actions;
  final bool automaticallyImplyLeading;
  final bool? centerTitle;
  final Color? backgroundColor;
  final double toolbarHeight;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight);

  @override
  Widget build(BuildContext context) {
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    final effectiveLeading = leading ??
        (automaticallyImplyLeading && canPop
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.maybePop(context),
              )
            : null);
    return sui.StunningAppBar(
      title: title,
      leading: effectiveLeading,
      actions: actions,
      centerTitle: centerTitle ?? true,
      backgroundColor: backgroundColor,
    );
  }
}

/// 文本输入框：Stunning 模式用 StunningTextField（只映射 hint/prefixIcon 等部分字段）。
class AppStunningTextField extends StatelessWidget {
  const AppStunningTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.enabled,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.maxLines,
    this.minLines,
    this.expands = false,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.style,
    this.cursorColor,
    this.textAlignVertical,
    this.decoration,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool? enabled;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final int? maxLines;
  final int? minLines;
  final bool expands;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextStyle? style;
  final Color? cursorColor;
  final TextAlignVertical? textAlignVertical;
  final InputDecoration? decoration;

  @override
  Widget build(BuildContext context) {
    final d = decoration;
    if (!context.stunningEnabled) {
      return TextField(
        controller: controller, focusNode: focusNode, enabled: enabled,
        obscureText: obscureText, keyboardType: keyboardType,
        textInputAction: textInputAction, maxLines: maxLines, minLines: minLines,
        expands: expands, autofocus: autofocus, onChanged: onChanged,
        onSubmitted: onSubmitted, style: style, cursorColor: cursorColor,
        textAlignVertical: textAlignVertical, decoration: decoration,
      );
    }
    final field = sui.StunningTextField(
      controller: controller,
      hintText: d?.hintText ?? d?.labelText ?? '',
      prefixIcon: d?.prefixIcon is Icon ? (d!.prefixIcon as Icon).icon : null,
      obscureText: obscureText,
      keyboardType: keyboardType ?? TextInputType.text,
    );
    final helper = d?.helperText;
    if (helper == null || helper.isEmpty) return field;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        field,
        Padding(
          padding: const EdgeInsets.only(left: 12, top: 4),
          child: Text(helper, style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          )),
        ),
      ],
    );
  }
}

/// 列表行：Stunning 模式用 Tappable 玻璃行。
class AppStunningListTile extends StatelessWidget {
  const AppStunningListTile({
    super.key,
    this.leading,
    this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.contentPadding,
    this.dense = false,
    this.selected = false,
    this.shape,
    this.visualDensity,
  });

  final Widget? leading;
  final Widget? title;
  final Widget? subtitle;
  final Widget? trailing;
  final GestureTapCallback? onTap;
  final GestureLongPressCallback? onLongPress;
  final EdgeInsetsGeometry? contentPadding;
  final bool dense;
  final bool selected;
  final ShapeBorder? shape;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return ListTile(
        leading: leading, title: title, subtitle: subtitle, trailing: trailing,
        onTap: onTap, onLongPress: onLongPress, contentPadding: contentPadding,
        dense: dense, selected: selected, shape: shape, visualDensity: visualDensity,
      );
    }
    final tk = context.suiTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: sui.StunningTappable(
        onPressed: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: contentPadding ??
              EdgeInsets.symmetric(horizontal: 12, vertical: dense ? 8 : 12),
          decoration: BoxDecoration(
            color: selected ? tk.primaryBrand.withValues(alpha: 0.12) : tk.surfaceGlass,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? tk.primaryBrand : tk.borderColor),
          ),
          child: Row(children: [
            if (leading != null) ...[leading!, const SizedBox(width: 12)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                DefaultTextStyle(
                  style: TextStyle(fontSize: 14, color: tk.textPrimary),
                  child: title ?? const SizedBox.shrink(),
                ),
                if (subtitle != null)
                  DefaultTextStyle(
                    style: TextStyle(fontSize: 12, color: tk.textSecondary),
                    child: subtitle!,
                  ),
              ]),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ]),
        ),
      ),
    );
  }
}

/// 图标按钮：Stunning 模式用 Tappable 圆形玻璃按压按钮。
class AppStunningIconButton extends StatelessWidget {
  const AppStunningIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.tooltip,
    this.constraints,
    this.padding,
    this.visualDensity,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry? padding;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return IconButton(
        icon: icon, onPressed: onPressed, tooltip: tooltip,
        constraints: constraints, padding: padding, visualDensity: visualDensity,
      );
    }
    final tk = context.suiTheme;
    final button = sui.StunningTappable(
      onPressed: onPressed,
      minTargetSize: 40,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: IconTheme.merge(
          data: IconThemeData(color: tk.iconColor, size: 20),
          child: icon,
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

/// 开关：Stunning 模式用 StunningSwitch（弹性物理动画）。
class AppStunningSwitch extends StatelessWidget {
  const AppStunningSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final cb = onChanged;
    if (!context.stunningEnabled || cb == null) {
      // StunningSwitch 不支持禁用态；禁用时回退 Material 以保持灰显语义
      return Switch(value: value, onChanged: onChanged);
    }
    return sui.StunningSwitch(value: value, onChanged: cb);
  }
}

/// 复选框：Stunning 模式用 StunningCheckbox。
class AppStunningCheckbox extends StatelessWidget {
  const AppStunningCheckbox({
    super.key,
    this.value = false,
    this.tristate = false,
    required this.onChanged,
  });

  final bool? value;
  final bool tristate;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return Checkbox(value: value, tristate: tristate, onChanged: onChanged);
    }
    return sui.StunningCheckbox(
      value: value ?? false,
      onChanged: onChanged == null ? null : (v) => onChanged!(v),
    );
  }
}

/// 滑块：Stunning 模式用 StunningSlider。
class AppStunningSlider extends StatelessWidget {
  const AppStunningSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.label,
    this.onChangeEnd,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return Slider(
        value: value, onChanged: onChanged, min: min, max: max,
        divisions: divisions, label: label, onChangeEnd: onChangeEnd,
      );
    }
    return sui.StunningSlider(
      value: value.clamp(min, max), min: min, max: max, divisions: divisions,
      onChanged: onChanged, activeColor: context.suiTheme.primaryBrand,
    );
  }
}

/// 圆形进度：Stunning 模式用 StunningProgressRing。
class AppStunningCircularProgressIndicator extends StatelessWidget {
  const AppStunningCircularProgressIndicator({
    super.key,
    this.value,
    this.color,
    this.strokeWidth,
  });

  final double? value;
  final Color? color;
  final double? strokeWidth;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return CircularProgressIndicator(
        value: value, color: color, strokeWidth: strokeWidth ?? 4.0,
      );
    }
    return sui.StunningProgressRing(
      value: value,
      size: 24,
      strokeWidth: strokeWidth ?? 3,
      color: color,
    );
  }
}

/// 线性进度：Stunning 模式用 StunningProgressBar。
class AppStunningLinearProgressIndicator extends StatelessWidget {
  const AppStunningLinearProgressIndicator({super.key, this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return LinearProgressIndicator(value: value);
    }
    return sui.StunningProgressBar(value: value);
  }
}

/// 加载骨架：Stunning 模式提供脉冲骨架块。
class AppStunningSkeleton extends StatelessWidget {
  const AppStunningSkeleton({super.key, this.width = 48, this.height = 48, this.borderRadius = 12});

  final double width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return Container(
        width: width, height: height,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(borderRadius),
        ),
      );
    }
    return sui.StunningSkeleton(width: width, height: height, borderRadius: borderRadius);
  }
}

/// 徽标：Stunning 模式用 StunningBadge。
class AppStunningBadge extends StatelessWidget {
  const AppStunningBadge({
    super.key,
    required this.label,
    this.color,
    this.show = true,
  });

  final String label;
  final Color? color;
  final bool show;

  @override
  Widget build(BuildContext context) {
    if (!show) return const SizedBox.shrink();
    if (!context.stunningEnabled) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: (color ?? Theme.of(context).colorScheme.primary).withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, color: color ?? Theme.of(context).colorScheme.primary)),
      );
    }
    return sui.StunningBadge(label: label, color: color, show: true);
  }
}

// ═══════════════════════════════════════════════════════════
//  弹层辅助
// ═══════════════════════════════════════════════════════════

/// 对话框：Stunning 模式用 showStunningDialog 的玻璃卡（标题/内容/双按钮），
/// 其余主题走原样 AlertDialog（保持 actions 的完整语义）。
Future<T?> showAppStunningDialog<T>({
  required BuildContext context,
  Widget? title,
  Widget? content,
  List<Widget>? actions,
}) {
  if (!context.stunningEnabled) {
    return showDialog<T>(
      context: context,
      builder: (_) => AlertDialog(title: title, content: content, actions: actions),
    );
  }
  String? titleText;
  String? messageText;
  if (title is Text) titleText = title.data ?? '';
  if (content is Text) messageText = content.data;
  // content 含富文本（单选列表等）时放进 content 槽，保留交互
  final contentWidget = (content is Text) ? null : content;
  return sui.showStunningDialog<T>(
    context: context,
    title: titleText ?? '提示',
    message: contentWidget == null ? (messageText ?? '') : null,
    content: contentWidget,
    primaryAction: (actions != null && actions.isNotEmpty)
        ? _dialogAction(context, actions.last)
        : null,
    secondaryAction: (actions != null && actions.length > 1)
        ? _dialogAction(context, actions.first)
        : null,
  );
}

/// 把 AlertDialog 的 TextButton 动作映射成 StunningButton。
Widget? _dialogAction(BuildContext context, Widget action) {
  if (action is TextButton) {
    final label = action.child is Text ? (action.child as Text).data : null;
    return sui.StunningButton(
      text: label,
      onPressed: action.onPressed == null ? null : () => action.onPressed!(),
      variant: sui.StunningButtonVariant.ghost,
      size: sui.StunningButtonSize.small,
    );
  }
  return null;
}

/// 底部弹层：Stunning 模式下用玻璃面板承载，其余主题原样 showModalBottomSheet。
Future<T?> showAppStunningBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  ShapeBorder? shape,
  bool? showDragHandle,
  BoxConstraints? constraints,
  Color? backgroundColor,
}) {
  if (!context.stunningEnabled) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      shape: shape,
      showDragHandle: showDragHandle,
      constraints: constraints,
      backgroundColor: backgroundColor,
      builder: builder,
    );
  }
  final st = context.suiTheme;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: constraints,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: Container(
        decoration: BoxDecoration(
          color: st.surfaceGlass,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: st.borderColor)),
        ),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: st.glassBlurSigma, sigmaY: st.glassBlurSigma),
            child: builder(ctx),
          ),
        ),
      ),
    ),
  );
}

/// 全局 Toast：Stunning 模式用 StunningToast，其余主题回落 SnackBar。
void showAppToast(BuildContext context, String message, {IconData? icon}) {
  if (context.stunningEnabled) {
    sui.StunningToast.show(context: context, message: message, icon: icon);
  } else {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(milliseconds: 1200)),
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  主页壳与导航（供 app.dart 使用）
// ═══════════════════════════════════════════════════════════

/// Stunning 风格的首页壳：用 StunningTappable + 主题令牌构建
/// 带图标+文字的玻璃拟态底部导航（保留 Material 底栏的全部语义）。
class AppStunningHomeShell extends StatelessWidget {
  const AppStunningHomeShell({
    super.key,
    required this.currentIndex,
    required this.onTabChange,
    required this.pages,
  });

  final int currentIndex;
  final ValueChanged<int> onTabChange;
  final List<Widget> pages;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: currentIndex, children: pages),
      bottomNavigationBar: _StunningNav(
        currentIndex: currentIndex,
        onTap: onTabChange,
      ),
    );
  }
}

class _StunningNav extends StatelessWidget {
  const _StunningNav({required this.currentIndex, required this.onTap});

  final int currentIndex;
  final ValueChanged<int> onTap;

  static const _icons = [
    Icons.home_outlined, Icons.bookmark_border, Icons.person_outline,
  ];
  static const _activeIcons = [Icons.home, Icons.bookmark, Icons.person];
  static const _labels = ['首页', '待读', '我的'];

  @override
  Widget build(BuildContext context) {
    final tk = context.suiTheme;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: tk.surfaceGlass,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: tk.borderColor),
          boxShadow: [tk.glowingShadow],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: tk.glassBlurSigma,
              sigmaY: tk.glassBlurSigma,
            ),
            child: Row(
              children: List.generate(3, (i) {
                final active = i == currentIndex;
                return Expanded(
                  child: sui.StunningTappable(
                    onPressed: () => onTap(i),
                    selected: active,
                    borderRadius: BorderRadius.circular(18),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(
                          active ? _activeIcons[i] : _icons[i],
                          size: 22,
                          color: active ? tk.primaryBrand : tk.textSecondary,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _labels[i],
                          style: TextStyle(
                            fontSize: 11,
                            color: active ? tk.primaryBrand : tk.textSecondary,
                            fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                      ]),
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}

/// 对话框卡片：与 AppGlassAlertDialog 同参，Stunning 模式渲染玻璃对话卡。
class AppStunningAlertDialog extends StatelessWidget {
  const AppStunningAlertDialog({super.key, this.title, this.content, this.actions});

  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return AlertDialog(title: title, content: content, actions: actions);
    }
    final tk = context.suiTheme;
    final theme = Theme.of(context);
    final titleStyle = theme.dialogTheme.titleTextStyle ?? theme.textTheme.headlineSmall;
    final contentStyle = theme.dialogTheme.contentTextStyle ?? theme.textTheme.bodyMedium;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: tk.glassBlurSigma, sigmaY: tk.glassBlurSigma),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: tk.surfaceGlass,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: tk.borderColor),
              boxShadow: [tk.glowingShadow],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title != null)
                  DefaultTextStyle(style: titleStyle ?? const TextStyle(),
                      child: title!),
                if (title != null && content != null) const SizedBox(height: 16),
                if (content != null)
                  Flexible(
                    child: SingleChildScrollView(
                      child: DefaultTextStyle(style: contentStyle ?? const TextStyle(),
                          child: content!),
                    ),
                  ),
                if (actions != null && actions!.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: 8,
                    overflowSpacing: 8,
                    children: actions!,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// chip 共用实现：Stunning 模式渲染玻璃药丸按钮。
class _SuiPill extends StatelessWidget {
  const _SuiPill({required this.label, this.icon, required this.selected, this.onTap});

  final Widget label;
  final Widget? icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tk = context.suiTheme;
    final labelColor = selected ? Colors.white : tk.textPrimary;
    Widget content = Row(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) ...[
        IconTheme.merge(data: IconThemeData(size: 16, color: labelColor), child: icon!),
        const SizedBox(width: 6),
      ],
      DefaultTextStyle(
        style: TextStyle(fontSize: 12, color: labelColor),
        child: label,
      ),
    ]);
    content = Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7), child: content);
    return sui.StunningTappable(
      onPressed: onTap,
      selected: selected,
      minTargetSize: 32,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(0),
        decoration: BoxDecoration(
          color: selected ? tk.primaryBrand : tk.surfaceGlass,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: selected ? tk.primaryBrand : tk.borderColor),
        ),
        child: content,
      ),
    );
  }
}

/// ActionChip 适配（文本标签走玻璃药丸，其余回退 Material）。
class AppStunningActionChip extends StatelessWidget {
  const AppStunningActionChip({
    super.key,
    required this.label,
    this.avatar,
    this.backgroundColor,
    this.labelStyle,
    this.onPressed,
    this.side,
    this.visualDensity,
  });

  final Widget label;
  final Widget? avatar;
  final Color? backgroundColor;
  final TextStyle? labelStyle;
  final VoidCallback? onPressed;
  final BorderSide? side;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled || _textOf(label) == null) {
      return ActionChip(
        label: label, avatar: avatar, backgroundColor: backgroundColor,
        labelStyle: labelStyle, onPressed: onPressed, side: side,
        visualDensity: visualDensity,
      );
    }
    return _SuiPill(label: label, icon: avatar, selected: false, onTap: onPressed);
  }
}

/// ChoiceChip 适配。
class AppStunningChoiceChip extends StatelessWidget {
  const AppStunningChoiceChip({
    super.key,
    required this.label,
    this.avatar,
    required this.selected,
    this.onSelected,
    this.selectedColor,
  });

  final Widget label;
  final Widget? avatar;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  final Color? selectedColor;

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled || _textOf(label) == null) {
      return ChoiceChip(
        label: label, avatar: avatar, selected: selected,
        onSelected: onSelected, selectedColor: selectedColor,
      );
    }
    return _SuiPill(
      label: label, icon: avatar, selected: selected,
      onTap: onSelected == null ? null : () => onSelected!(!selected),
    );
  }
}

String? _textOf(Widget w) => w is Text ? w.data : null;

/// TabBar：Stunning 模式下用玻璃容器包裹原生 TabBar（保留 TabController 语义）。
class AppStunningTabBar extends StatelessWidget implements PreferredSizeWidget {
  const AppStunningTabBar({
    super.key,
    this.controller,
    this.isScrollable = false,
    required this.tabs,
  });

  final TabController? controller;
  final bool isScrollable;
  final List<Widget> tabs;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    if (!context.stunningEnabled) {
      return TabBar(controller: controller, isScrollable: isScrollable, tabs: tabs);
    }
    final tk = context.suiTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Container(
        decoration: BoxDecoration(
          color: tk.surfaceGlass,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: tk.borderColor),
        ),
        child: TabBar(controller: controller, isScrollable: isScrollable, tabs: tabs),
      ),
    );
  }
}
