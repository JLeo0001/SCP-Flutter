import 'package:flutter/material.dart';
import 'app_theme.dart';
import 'liquid_glass.dart';

/// Apple HIG Size Class（按可用空间而非设备类型决定布局）。
/// 参考：https://developer.apple.com/design/human-interface-guidelines/layout
enum HigSizeClass { compact, regular }

/// 三段式窗口宽度等级：紧凑（手机竖屏）/ 中等（手机横屏·小平板）/ 宽展（大平板·桌面）。
enum HigWindowClass { compact, medium, expanded }

/// BuildContext 上的 HIG 布局自适应扩展（支持竖屏、手机横屏与平板大屏）。
extension HigLayoutContext on BuildContext {
  Size get _screenSize => MediaQuery.sizeOf(this);

  /// 三段式窗口宽度等级。
  HigWindowClass get windowClass {
    final w = _screenSize.width;
    if (w >= 960) return HigWindowClass.expanded;
    if (w >= 600) return HigWindowClass.medium;
    return HigWindowClass.compact;
  }

  /// 水平尺寸类别：>= 680pt 视为 regular（平板/分屏/横屏宽窗），否则 compact。
  HigSizeClass get horizontalSizeClass =>
      _screenSize.width >= 680 ? HigSizeClass.regular : HigSizeClass.compact;

  /// 垂直尺寸类别：>= 500pt 视为 regular，否则 compact（手机横屏）。
  HigSizeClass get verticalSizeClass =>
      _screenSize.height >= 500 ? HigSizeClass.regular : HigSizeClass.compact;

  bool get isRegularWidth => horizontalSizeClass == HigSizeClass.regular;
  bool get isLandscape => _screenSize.width > _screenSize.height;
  bool get isCompactHeight => _screenSize.height < 500;
  bool get isLargeScreen => _screenSize.width >= 960;

  /// 是否应使用侧边栏导航（手机横屏与平板均切至左侧，释放纵向空间）。
  bool get useSidebarNavigation =>
      _screenSize.width >= 600 || (isLandscape && _screenSize.width >= 540);

  /// 大屏平板/桌面展开为完整侧边栏（带图标与文字并排 + 品牌标题）。
  bool get useExtendedSidebar =>
      _screenSize.width >= 1024 && _screenSize.height >= 540;

  /// 是否启用双栏内容排布（首页双列动态、个人页双栏等）。
  bool get isTwoColumnLayout => _screenSize.width >= 720;

  /// 阅读页是否在大屏上支持常驻/可切换的右侧目录分栏。
  bool get supportsSplitToc => _screenSize.width >= 920 && _screenSize.height >= 480;

  /// HIG 自适应水平边距（compact: 16pt, medium: 24pt, expanded: 32pt）。
  double get higHorizontalMargin {
    switch (windowClass) {
      case HigWindowClass.expanded:
        return 32;
      case HigWindowClass.medium:
        return 24;
      case HigWindowClass.compact:
        return HIG.marginH;
    }
  }

  /// 首页 6 个快速入口的自适应列数：宽屏/横屏一行排满 6 列，竖屏 3×2，避免 4+2 断行。
  int get higGridColumns => _screenSize.width >= 640 ? 6 : 3;

  /// 卡片列表页的自适应列数（手机 1 列，横屏/平板 2 列，超大屏 3 列）。
  int get higCardGridColumns {
    final w = _screenSize.width;
    if (w >= 1160) return 3;
    if (w >= 680) return 2;
    return 1;
  }

  /// HIG 单栏可读宽度上限（避免宽屏下文字行过长难以扫视）。
  double get higReadableMaxWidth => isRegularWidth ? 820 : double.infinity;

  /// 多栏/仪表盘页面容器宽度上限。
  double get higWideMaxWidth {
    switch (windowClass) {
      case HigWindowClass.expanded:
        return 1160;
      case HigWindowClass.medium:
        return 920;
      case HigWindowClass.compact:
        return double.infinity;
    }
  }
}

/// HIG 可读内容容器：在宽屏/平板上居中并限制可读宽度，在紧凑屏上应用标准安全边距。
class HigContentContainer extends StatelessWidget {
  const HigContentContainer({
    super.key,
    required this.child,
    this.maxWidth = 820,
    this.padding,
  });

  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final marginH = context.higHorizontalMargin;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: padding ?? EdgeInsets.symmetric(horizontal: marginH),
          child: child,
        ),
      ),
    );
  }
}

/// 自适应卡片列表/网格：窄屏单列 ListView，横屏/平板自动切换为多列 GridView。
class HigAdaptiveCardList extends StatelessWidget {
  const HigAdaptiveCardList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.maxWidth = 1080,
    this.mainAxisExtent = 74,
    this.crossAxisSpacing = 12,
    this.mainAxisSpacing = 8,
    this.topPadding = 12,
    this.bottomPadding = 32,
    this.maxColumns = 2,
    this.physics = const BouncingScrollPhysics(),
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double maxWidth;
  final double mainAxisExtent;
  final double crossAxisSpacing;
  final double mainAxisSpacing;
  final double topPadding;
  final double bottomPadding;
  final int maxColumns;
  final ScrollPhysics physics;

  @override
  Widget build(BuildContext context) {
    final marginH = context.higHorizontalMargin;
    final cols = context.higCardGridColumns.clamp(1, maxColumns);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: cols <= 1
            ? ListView.separated(
                physics: physics,
                padding: EdgeInsets.fromLTRB(marginH, topPadding, marginH, bottomPadding),
                itemCount: itemCount,
                separatorBuilder: (_, __) => SizedBox(height: mainAxisSpacing),
                itemBuilder: itemBuilder,
              )
            : GridView.builder(
                physics: physics,
                padding: EdgeInsets.fromLTRB(marginH, topPadding, marginH, bottomPadding),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: crossAxisSpacing,
                  mainAxisSpacing: mainAxisSpacing,
                  mainAxisExtent: mainAxisExtent,
                ),
                itemCount: itemCount,
                itemBuilder: itemBuilder,
              ),
      ),
    );
  }
}

/// HIG 视觉层级区块标题：靠前对齐 + 可选右侧渐进披露操作按钮（如「更多 ›」）。
class HigSectionHeader extends StatelessWidget {
  const HigSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.padding,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: padding ?? const EdgeInsets.only(left: 4, right: 4, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: HIG.headline,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                        letterSpacing: -0.2,
                      ) ??
                      TextStyle(
                        fontSize: HIG.headline,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: HIG.caption1,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 36),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    actionLabel!,
                    style: TextStyle(
                      fontSize: HIG.subhead,
                      fontWeight: FontWeight.w500,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.chevron_right, size: 16, color: cs.primary),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// HIG Inset Grouped 分组卡片容器：
/// - 将相关条目组织在统一圆角表面内
/// - 子项之间自动插入 HIG 细缩进分隔线（0.5pt），传达清晰的关联与层级
/// - 液态玻璃模式下自动切换为 GlassCard，默认模式下采用 iOS 二级分组表面
class HigGroupedSection extends StatelessWidget {
  const HigGroupedSection({
    super.key,
    required this.children,
    this.dividerIndent = 52,
    this.margin,
    this.padding = EdgeInsets.zero,
  });

  final List<Widget> children;
  final double dividerIndent;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final brightness = Theme.of(context).brightness;
    final sepColor = context.liquidGlass.enabled
        ? context.liquidGlass.tokens.textMuted.withValues(alpha: 0.16)
        : HIG.separator(brightness);

    final spaced = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      spaced.add(children[i]);
      if (i < children.length - 1) {
        spaced.add(
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: dividerIndent,
            endIndent: 16,
            color: sepColor,
          ),
        );
      }
    }

    return RepaintBoundary(
      child: GlassCard(
        margin: margin ?? EdgeInsets.zero,
        padding: padding,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(
            context.liquidGlass.enabled ? 24 : HIG.cardRadius,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: spaced,
          ),
        ),
      ),
    );
  }
}
