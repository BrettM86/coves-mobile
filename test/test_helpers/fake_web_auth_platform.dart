import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_web_auth_2_platform_interface/flutter_web_auth_2_platform_interface.dart';

/// One browser session the app asked [FakeWebAuthPlatform] to open.
typedef WebAuthRequest = ({
  String url,
  String callbackUrlScheme,
  Map<String, dynamic> options,
});

/// Stands in for the in-app browser session of flutter_web_auth_2.
///
/// Each [authenticate] stays open until the test ends it with [complete]
/// (the browser returned to the callback URL) or [fail] (for example
/// PlatformException(code: 'CANCELED')). [clearAllDanglingCalls] only
/// records that the app ended the session; it leaves the pending call open
/// so a test can still deliver a late callback. With
/// [clearAllDanglingCallsNeverCompletes] set, the future it returns never
/// completes, like a platform that does not answer.
class FakeWebAuthPlatform extends FlutterWebAuth2Platform {
  final requests = <WebAuthRequest>[];
  int clearAllDanglingCallsCount = 0;
  bool clearAllDanglingCallsNeverCompletes = false;
  Completer<String>? _pending;

  /// Whether a session is open and has not been completed or failed.
  bool get isOpen => _pending != null && !_pending!.isCompleted;

  @override
  Future<String> authenticate({
    required String url,
    required String callbackUrlScheme,
    required Map<String, dynamic> options,
  }) {
    requests.add((
      url: url,
      callbackUrlScheme: callbackUrlScheme,
      options: options,
    ));
    final pending = Completer<String>();
    _pending = pending;
    return pending.future;
  }

  @override
  Future<void> clearAllDanglingCalls() {
    clearAllDanglingCallsCount++;
    if (clearAllDanglingCallsNeverCompletes) {
      return Completer<void>().future;
    }
    return Future<void>.value();
  }

  /// The browser returns to [callbackUrl].
  void complete(String callbackUrl) => _pending!.complete(callbackUrl);

  /// The browser session ends with [error].
  void fail(Object error) => _pending!.completeError(error);
}

/// Installs a new [FakeWebAuthPlatform] as [FlutterWebAuth2Platform.instance]
/// and restores the previous instance on tear-down.
FakeWebAuthPlatform installFakeWebAuthPlatform() {
  final previous = FlutterWebAuth2Platform.instance;
  final fake = FakeWebAuthPlatform();
  FlutterWebAuth2Platform.instance = fake;
  addTearDown(() => FlutterWebAuth2Platform.instance = previous);
  return fake;
}
