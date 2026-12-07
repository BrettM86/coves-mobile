import 'package:flutter/foundation.dart';

/// The library and context WidgetsBinding reports an observer failure under
/// while it dispatches a pushed route (Flutter 3.47 `binding.dart`,
/// `handlePushRoute` and `_handlePushRouteInformation`).
const _dispatchLibrary = 'widgets library';
const _dispatchContext =
    'while dispatching notifications for '
    'WidgetsBindingObserver.didPushRouteInformation';

/// Whether [details] is a default `didPushRouteInformation` failing to
/// decode a pushed link.
///
/// Observers that keep the SDK's default implementation (Sentry's own
/// binding observer, and app observers registered before go_router's) call
/// `Uri.decodeComponent` on the link, which throws [FormatException] when a
/// percent escape is not UTF-8 (`/profile/%FF`). go_router's parser still
/// handles that link, so each such report is noise.
bool isRouteInformationObserverDecodeError(FlutterErrorDetails details) {
  return details.exception is FormatException &&
      details.library == _dispatchLibrary &&
      details.context?.toDescription() == _dispatchContext;
}

/// Wraps [previous] so it no longer receives
/// [isRouteInformationObserverDecodeError] reports; every other report is
/// forwarded unchanged.
FlutterExceptionHandler dropRouteInformationObserverDecodeErrors(
  FlutterExceptionHandler? previous,
) {
  return (details) {
    if (isRouteInformationObserverDecodeError(details)) {
      return;
    }
    previous?.call(details);
  };
}
