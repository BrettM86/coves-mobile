import 'package:flutter/material.dart';

/// Lets the menu use part of the card margin for taps. The matching
/// [menuPadding] keeps its icon aligned with the content above it.
class CardActionLayout extends StatelessWidget {
  const CardActionLayout({
    required this.padding,
    required this.actions,
    required this.child,
    this.pairedMenu = true,
    super.key,
  });

  static const menuIconSize = 18.0;
  static const _iconGap = 18.0;
  static const menuPadding = EdgeInsets.only(
    left: kMinInteractiveDimension - menuIconSize - _iconGap,
  );

  final EdgeInsets padding;
  final Widget? actions;
  final Widget child;
  final bool pairedMenu;

  @override
  Widget build(BuildContext context) {
    if (actions == null) {
      return Padding(padding: padding, child: child);
    }

    final inset = pairedMenu ? menuPadding.left : 0.0;
    return Padding(
      padding: padding.copyWith(left: padding.left - inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(left: inset),
            child: child,
          ),
          actions!,
        ],
      ),
    );
  }
}
