import 'package:flutter/material.dart';

/// Keeps the visual child compact. Place inside the interactive widget
/// so the entire padded area responds to taps.
class AppTouchTarget extends StatelessWidget {
  const AppTouchTarget({
    required this.child,
    this.alignment = Alignment.center,
    super.key,
  });

  static const constraints = BoxConstraints(
    minWidth: kMinInteractiveDimension,
    minHeight: kMinInteractiveDimension,
  );

  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: constraints,
    child: Align(
      alignment: alignment,
      widthFactor: 1,
      heightFactor: 1,
      child: child,
    ),
  );
}
