import 'package:flutter/gestures.dart' show computeHitSlop;
import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../constants/app_motion.dart';

/// Navigation springs back on release. [SquishOnPress.subtle] gives smaller
/// controls a 3% press and a soft return without overshoot.
///
/// Tap handling stays with the child: this only listens to raw pointer
/// events, so it never competes in the gesture arena. A tap that started on
/// the child still lands, and the child's hit area keeps its full size
/// while it is drawn smaller. When the platform asks for reduced motion,
/// [child] is shown without any animation.
class SquishOnPress extends StatefulWidget {
  const SquishOnPress({required this.child, super.key})
    : enabled = true,
      _subtle = false;

  const SquishOnPress.subtle({
    required this.child,
    this.enabled = true,
    super.key,
  }) : _subtle = true;

  final bool enabled;
  final bool _subtle;

  final Widget child;

  @override
  State<SquishOnPress> createState() => _SquishOnPressState();
}

class _SquishOnPressState extends State<SquishOnPress>
    with SingleTickerProviderStateMixin {
  // Scale the child reaches while held down.
  double get _pressedScale => widget._subtle ? 0.97 : 0.88;

  // Underdamped, so the release overshoots full size once and settles.
  static final _releaseSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 500,
    ratio: 0.6,
  );

  // 0 is at rest, 1 is fully pressed. Unbounded so the spring can carry the
  // value below 0, which draws the child slightly larger than full size.
  late final AnimationController _press = AnimationController.unbounded(
    vsync: this,
  );

  // Pointers currently down on the child. The spring back starts only when
  // the last one lifts.
  final Map<int, Offset> _activePointers = {};
  bool _animationsDisabled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animationsDisabled = MediaQuery.disableAnimationsOf(context);
    if (_animationsDisabled) {
      _activePointers.clear();
      _press.value = 0;
    }
  }

  @override
  void didUpdateWidget(SquishOnPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Let a normal release finish when a tap starts a submission.
    if (!widget.enabled && _activePointers.isNotEmpty) {
      _activePointers.clear();
      _press.value = 0;
    }
  }

  @override
  void dispose() {
    _activePointers.clear();
    _press.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_animationsDisabled || !widget.enabled) {
      return;
    }
    _activePointers[event.pointer] = event.position;
    _press.animateTo(1, duration: AppMotion.press, curve: Curves.easeOut);
  }

  // A scroll wins the gesture arena without cancelling raw pointer events.
  // Release the visual press once the pointer travels beyond tap tolerance.
  void _onPointerMove(PointerMoveEvent event) {
    final origin = _activePointers[event.pointer];
    if (origin == null) {
      return;
    }
    final slop = computeHitSlop(
      event.kind,
      MediaQuery.gestureSettingsOf(context),
    );
    if ((event.position - origin).distance > slop) {
      _onPointerReleased(event);
    }
  }

  void _onPointerReleased(PointerEvent event) {
    if (_activePointers.remove(event.pointer) == null ||
        _activePointers.isNotEmpty) {
      return;
    }
    if (widget._subtle) {
      _press.animateTo(0, duration: AppMotion.release, curve: Curves.easeOut);
      return;
    }
    _press.animateWith(
      SpringSimulation(_releaseSpring, _press.value, 0, 0, snapToEnd: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The tree keeps one shape whether or not animations are disabled, so
    // toggling reduced motion keeps the child's state instead of recreating
    // it.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: widget._subtle ? _onPointerMove : null,
      onPointerUp: _onPointerReleased,
      onPointerCancel: _onPointerReleased,
      child: AnimatedBuilder(
        animation: _press,
        builder: (context, child) => Transform.scale(
          // Only the drawing shrinks; the tap target keeps its full size.
          transformHitTests: false,
          scale: 1 - (1 - _pressedScale) * _press.value,
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}
