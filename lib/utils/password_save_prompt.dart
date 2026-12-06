import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// How long the password manager gets to show its save prompt before
/// [savePasswordAndWait] gives up waiting for it.
const passwordSavePromptAppearWithin = Duration(milliseconds: 1500);

/// Tells the password manager the credential fields were used, so it offers
/// to save them, and completes once that offer is out of the way.
///
/// The save prompt is a system window over the app: on Android it is
/// dropped unsaved as soon as another activity, such as the sign-in
/// browser, opens. The prompt takes focus while it shows, so the app goes
/// inactive. This waits [appearWithin] for that to happen; if it does, it
/// waits until the app is resumed again (the prompt was answered or
/// dismissed), otherwise it completes when [appearWithin] runs out. An app
/// that is not resumed when this starts is treated the same way, so the
/// sign-in browser never opens while the app is in the background.
Future<void> savePasswordAndWait({
  Duration appearWithin = passwordSavePromptAppearWithin,
}) {
  final completer = Completer<void>();
  final state = WidgetsBinding.instance.lifecycleState;
  var promptShown = state != null && state != AppLifecycleState.resumed;
  Timer? timer;
  AppLifecycleListener? listener;

  void finish() {
    timer?.cancel();
    listener?.dispose();
    listener = null;
    if (!completer.isCompleted) {
      completer.complete();
    }
  }

  listener = AppLifecycleListener(
    onStateChange: (state) {
      if (state == AppLifecycleState.resumed) {
        if (promptShown) {
          finish();
        }
      } else {
        promptShown = true;
        timer?.cancel();
      }
    },
  );
  if (!promptShown) {
    timer = Timer(appearWithin, finish);
  }
  TextInput.finishAutofillContext();
  return completer.future;
}
