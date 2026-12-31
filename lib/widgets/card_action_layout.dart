import 'package:flutter/material.dart';

/// Lets the menu use part of the card margin for taps.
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
  // Each 48px target is wider than an icon plus its gap. In a trio,
  // inset Menu twice, Share once and Save not at all.
  static const _step = kMinInteractiveDimension - menuIconSize - _iconGap;
  static const menuPadding = EdgeInsets.only(left: _step);
  static const trioMenuPadding = EdgeInsets.only(left: 2 * _step);
  static const trioSharePadding = EdgeInsets.only(left: _step);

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
