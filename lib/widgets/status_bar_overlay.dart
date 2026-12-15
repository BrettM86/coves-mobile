import 'package:flutter/material.dart';

import '../theme/coves_palette.dart';

/// A solid color overlay for the status bar area
///
/// Prevents content from showing through the transparent status bar when
/// scrolling. Use with a Stack widget, positioned at the top.
///
/// Example:
/// ```dart
/// Stack(
///   children: [
///     // Your scrollable content
///     CustomScrollView(...),
///     // Status bar overlay
///     const StatusBarOverlay(),
///   ],
/// )
/// ```
class StatusBarOverlay extends StatelessWidget {
  const StatusBarOverlay({this.color, super.key});

  /// Keep the strip above the scrolling page even after its toolbar leaves
  /// the viewport. The expanded and collapsed extents both include the top
  /// inset, so it cancels out when measuring the collapse distance.
  static Widget overScrollingBanner({
    required ScrollController controller,
    required double expandedHeight,
    required Widget child,
  }) {
    final distance = expandedHeight - kToolbarHeight;
    return Stack(
      children: [
        child,
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final offset = controller.hasClients ? controller.offset : 0.0;
            final opacity = (offset / distance).clamp(0.0, 1.0);
            return StatusBarOverlay(
              color: context.palette.canvas.withValues(alpha: opacity),
            );
          },
        ),
      ],
    );
  }

  /// The color to fill the status bar area with (defaults to `palette.canvas`).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final statusBarHeight = MediaQuery.paddingOf(context).top;

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: statusBarHeight,
      // Let the Scaffold handle iOS taps on the status bar.
      child: IgnorePointer(
        child: ColoredBox(color: color ?? context.palette.canvas),
      ),
    );
  }
}
