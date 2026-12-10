import 'dart:ui' show FlutterView;

import 'package:flutter/material.dart';

/// Unfocuses the active text field when the soft keyboard closes while the app
/// is in the foreground.
///
/// On Android, dismissing the soft keyboard via the back gesture or keyboard
/// hide button leaves Flutter's [FocusNode] focused with a blinking caret.
/// Watching [WidgetsBindingObserver.didChangeMetrics] for the bottom view
/// inset dropping from non-zero to zero ends editing automatically, while
/// ignoring inset drops that happen as the app leaves the foreground.
class KeyboardDismissScope extends StatefulWidget {
  const KeyboardDismissScope({super.key, required this.child});

  final Widget child;

  @override
  State<KeyboardDismissScope> createState() => _KeyboardDismissScopeState();
}

class _KeyboardDismissScopeState extends State<KeyboardDismissScope>
    with WidgetsBindingObserver {
  FlutterView? _view;
  double? _bottomInset;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = View.of(context);
    _view = view;
    _bottomInset ??= view.viewInsets.bottom;
  }

  @override
  void didChangeMetrics() {
    final view = _view;
    if (!mounted || view == null) {
      return;
    }
    final bottomInset = view.viewInsets.bottom;
    final keyboardClosed = (_bottomInset ?? 0) > 0 && bottomInset == 0;
    _bottomInset = bottomInset;
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    final resumed =
        lifecycleState == null || lifecycleState == AppLifecycleState.resumed;
    if (keyboardClosed && resumed) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
