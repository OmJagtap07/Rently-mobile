import 'package:flutter/material.dart';

abstract final class OfferentlyDashboardColors {
  static const background = Color(0xFFFAF9F6);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceLow = Color(0xFFF4F3F1);
  static const surfaceContainer = Color(0xFFEFEEEB);
  static const primary = Color(0xFF00322C);
  static const primaryContainer = Color(0xFF0C4A42);
  static const secondary = Color(0xFF006A61);
  static const text = Color(0xFF1A1C1A);
  static const muted = Color(0xFF404946);
  static const outline = Color(0xFF707976);
  static const outlineVariant = Color(0xFFBFC8C5);
  static const success = Color(0xFF059669);
  static const successBackground = Color(0xFFECFDF5);
  static const successText = Color(0xFF065F46);
  static const warning = Color(0xFFD97706);
  static const warningBackground = Color(0xFFFFFBEB);
  static const warningText = Color(0xFF92400E);
  static const warningBorder = Color(0xFFFDE68A);
  static const error = Color(0xFFE11D48);
  static const errorBackground = Color(0xFFFFF1F2);
  static const errorText = Color(0xFF9F1239);
  static const errorBorder = Color(0xFFFECDD3);
}

class OfferentlyDashboardCard extends StatelessWidget {
  const OfferentlyDashboardCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color = OfferentlyDashboardColors.surface,
    this.borderRadius = 16,
    this.borderColor = const Color(0x140C4A42),
    this.accentColor,
    this.onTap,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final double borderRadius;
  final Color borderColor;
  final Color? accentColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor),
        boxShadow: const [
          BoxShadow(
            color: Color(0x080C4A42),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: accentColor == null
          ? child
          : Stack(
              children: [
                Padding(padding: const EdgeInsets.only(left: 12), child: child),
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: 0,
                  child: Container(
                    width: 4,
                    decoration: BoxDecoration(
                      color: accentColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ],
            ),
    );
    if (onTap == null) return card;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(borderRadius),
        onTap: onTap,
        child: card,
      ),
    );
  }
}

class OfferentlyDashboardNavItem {
  const OfferentlyDashboardNavItem({
    required this.icon,
    required this.label,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final bool enabled;
}

class OfferentlyDashboardNavigationBar extends StatelessWidget {
  const OfferentlyDashboardNavigationBar({
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    super.key,
  });

  final List<OfferentlyDashboardNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final safeIndex = items.isEmpty
        ? 0
        : selectedIndex.clamp(0, items.length - 1);

    return Container(
      decoration: const BoxDecoration(
        color: OfferentlyDashboardColors.background,
        boxShadow: [
          BoxShadow(
            color: Color(0x0C00322C),
            blurRadius: 16,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final itemWidth = items.isEmpty
                  ? 0.0
                  : constraints.maxWidth / items.length;
              return Stack(
                children: [
                  if (items.isNotEmpty)
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      left: safeIndex * itemWidth,
                      top: 0,
                      bottom: 0,
                      width: itemWidth,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: OfferentlyDashboardColors.primaryContainer,
                          borderRadius: BorderRadius.circular(32),
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      for (var index = 0; index < items.length; index++)
                        Expanded(
                          child: _DashboardNavigationItem(
                            item: items[index],
                            selected: index == safeIndex,
                            onTap: items[index].enabled
                                ? () => onSelected(index)
                                : null,
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DashboardNavigationItem extends StatelessWidget {
  const _DashboardNavigationItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final OfferentlyDashboardNavItem item;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final targetForeground = selected
        ? OfferentlyDashboardColors.surface
        : item.enabled
        ? OfferentlyDashboardColors.muted
        : OfferentlyDashboardColors.outlineVariant;
    return Semantics(
      button: true,
      selected: selected,
      enabled: item.enabled,
      label: item.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(32),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: targetForeground),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            builder: (context, foreground, _) {
              final resolvedColor = foreground ?? targetForeground;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedScale(
                    scale: selected ? 1.06 : 1.0,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: Icon(item.icon, size: 21, color: resolvedColor),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      height: 1.15,
                      color: resolvedColor,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

TextStyle offerentlyDashboardTextStyle({
  double fontSize = 14,
  FontWeight fontWeight = FontWeight.w400,
  Color color = OfferentlyDashboardColors.text,
  bool monospace = false,
  double? height,
  double? letterSpacing,
}) {
  return TextStyle(
    fontFamily: monospace ? 'monospace' : 'Plus Jakarta Sans',
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
  );
}

BoxDecoration offerentlyDashboardCardDecoration({
  required Color color,
  double radius = 16,
  Color borderColor = const Color(0x140C4A42),
}) {
  return BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: borderColor),
    boxShadow: const [
      BoxShadow(color: Color(0x080C4A42), blurRadius: 12, offset: Offset(0, 3)),
    ],
  );
}
