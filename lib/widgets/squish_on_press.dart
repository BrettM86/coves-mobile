import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// Shrinks [child] while a pointer is down on it, then springs it back to
/// full size with a small overshoot when the pointer lifts.
///
/// Tap handling stays with the child: this only listens to raw pointer
/// events, so it never competes in the gesture arena. A tap that started on
/// the child still lands, and the child's hit area keeps its full size
/// while it is drawn smaller. When the platform asks for reduced motion,
/// [child] is shown without any animation.
class SquishOnPress extends StatefulWidget {
  const SquishOnPress({required this.child, super.key});

  final Widget child;

  @override
  State<SquishOnPress> createState() => _SquishOnPressState();
}

class _SquishOnPressState extends State<SquishOnPress>
    with SingleTickerProviderStateMixin {
  static const _pressDuration = Duration(milliseconds: 90);

  // Scale the child reaches while held down.
  static const _pressedScale = 0.88;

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
  final Set<int> _activePointers = {};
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
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_animationsDisabled) {
      return;
    }
    _activePointers.add(event.pointer);
    _press.animateTo(1, duration: _pressDuration, curve: Curves.easeOut);
  }

  void _onPointerReleased(PointerEvent event) {
    if (!_activePointers.remove(event.pointer) || _activePointers.isNotEmpty) {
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
