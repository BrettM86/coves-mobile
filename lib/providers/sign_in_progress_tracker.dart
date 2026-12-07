import 'package:flutter/foundation.dart';

/// Whether a sign-in started from the UI is still running. The router holds
/// platform links while it is, then opens the latest one.
///
/// Created once per app run, outside `CovesApp.build`, so a sign-in outlives
/// the screen that started it.
class SignInProgressTracker extends ChangeNotifier {
  int _running = 0;
  bool _disposed = false;

  /// Whether at least one tracked future is unfinished.
  bool get isInProgress => _running > 0;

  /// Returns [future]'s result or rethrows its error unchanged, reporting a
  /// sign-in in progress until it completes, whether or not the caller is
  /// still mounted.
  Future<T> track<T>(Future<T> future) async {
    if (_running++ == 0) {
      notifyListeners();
    }
    try {
      return await future;
    } finally {
      // The app tree that owns the tracker can be torn down while a
      // tracked future is still running.
      if (--_running == 0 && !_disposed) {
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
