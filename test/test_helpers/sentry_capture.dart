import 'package:sentry_flutter/sentry_flutter.dart';

/// Records app events locally and drops them before transport.
Future<List<SentryEvent>> startSentryCapture() async {
  final captured = <SentryEvent>[];
  await Sentry.init(
    (options) => options
      ..dsn = 'https://public@example.invalid/1'
      ..beforeSend = (event, hint) {
        captured.add(event);
        return null;
      },
  );
  // Sentry's first Linux event reads /proc/meminfo in a subprocess. Finish
  // that I/O before the test starts pumping the Dart event queue.
  await Sentry.captureMessage('Initialize device context');
  captured.clear();
  return captured;
}
