import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Claims taps on pointer up, before a double-tap timeout or another
/// recognizer below this one. Drags past the touch slop still win.
/// The caller supplies any accessibility action separately.
class ImmediateTapDetector extends StatelessWidget {
  const ImmediateTapDetector({
    required this.onTap,
    required this.behavior,
    this.child,
    super.key,
  });

  final VoidCallback onTap;
  final HitTestBehavior behavior;
  final Widget? child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: behavior,
    excludeFromSemantics: true,
    gestures: {
      _ImmediateTapRecognizer:
          GestureRecognizerFactoryWithHandlers<_ImmediateTapRecognizer>(
            _ImmediateTapRecognizer.new,
            (recognizer) => recognizer.onTap = onTap,
          ),
    },
    child: child,
  );
}

class _ImmediateTapRecognizer extends TapGestureRecognizer {
  @override
  void handlePrimaryPointer(PointerEvent event) {
    if (event is PointerUpEvent) {
      resolve(GestureDisposition.accepted);
    }
    super.handlePrimaryPointer(event);
  }
}
