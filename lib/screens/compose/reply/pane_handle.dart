import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../theme/coves_palette.dart';
import '../../../widgets/icons/lucide_icon_painter.dart';
import '../../../widgets/icons/lucide_paths.dart';
import 'reply_layout.dart';

const _expandContext = CustomSemanticsAction(label: 'Expand context');
const _collapseContext = CustomSemanticsAction(label: 'Collapse context');

/// The row between the context pane and the editor. A tap switches Peek
/// and Split; a drag resizes the pane and
/// snaps on release.
class PaneHandle extends StatefulWidget {
  const PaneHandle({required this.controller, super.key});

  final ReplyPaneController controller;

  @override
  State<PaneHandle> createState() => _PaneHandleState();
}

class _PaneHandleState extends State<PaneHandle> {
  /// The drag's own velocity: the stock fling check ignores a short flick.
  VelocityTracker? _velocity;

  void _track(Duration? timeStamp, Offset position) {
    if (timeStamp != null) {
      _velocity?.addPosition(timeStamp, position);
    }
  }

  void _onDragStart(DragStartDetails details) {
    _velocity = VelocityTracker.withKind(
      details.kind ?? PointerDeviceKind.touch,
    );
    _track(details.sourceTimeStamp, details.globalPosition);
    widget.controller.dragStart();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _track(details.sourceTimeStamp, details.globalPosition);
    widget.controller.dragUpdate(details.delta.dy);
  }

  void _onDragEnd(DragEndDetails details) {
    final tracked = _velocity?.getVelocity().pixelsPerSecond.dy;
    _velocity = null;
    widget.controller.dragEnd(tracked ?? details.velocity.pixelsPerSecond.dy);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final palette = context.palette;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) {
        final isSplit = controller.state == ContextPaneState.split;
        return Semantics(
          container: true,
          button: true,
          label: isSplit ? 'Collapse conversation' : 'Expand conversation',
          onTap: controller.toggle,
          customSemanticsActions: {
            isSplit ? _collapseContext : _expandContext: isSplit
                ? controller.collapse
                : controller.expand,
          },
          child: child,
        );
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        // The whole drag counts, the touch slop included
        dragStartBehavior: DragStartBehavior.down,
        onTap: controller.toggle,
        onVerticalDragStart: _onDragStart,
        onVerticalDragUpdate: _onDragUpdate,
        onVerticalDragEnd: _onDragEnd,
        onVerticalDragCancel: () => controller.dragEnd(0),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(height: 1, color: palette.border),
            Container(
              width: 44,
              height: 22,
              decoration: BoxDecoration(
                color: palette.recessed,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: RotationTransition(
                turns: Tween<double>(
                  begin: 0,
                  end: .5,
                ).animate(controller.expansion),
                child: LucideGlyph(
                  LucidePaths.chevronDown,
                  size: 16,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
