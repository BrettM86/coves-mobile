import 'dart:async';

import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/community_guidelines_provider.dart';
import 'package:coves_flutter/providers/eula_provider.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';

import 'fake_providers.dart';

/// Test doubles for driving a sign-in through the production router
/// (`createRouter` in main.dart).

/// AuthProvider whose sign-in has the real provider's notification shape:
/// it notifies with [isLoading] set while still signed out, waits for the
/// OAuth step the test finishes with [completeOAuth] or [failOAuth], then
/// notifies again with loading cleared.
class GatedSignInAuthProvider extends AuthProvider {
  String? _signedInDid;
  bool _isLoading = false;
  Completer<String>? _pendingOAuth;

  @override
  bool get isAuthenticated => _signedInDid != null;

  @override
  bool get isLoading => _isLoading;

  @override
  String? get did => _signedInDid;

  /// Whether a sign-in is waiting on [completeOAuth] or [failOAuth].
  bool get isAwaitingOAuth =>
      _pendingOAuth != null && !_pendingOAuth!.isCompleted;

  /// How many times [signIn] was called.
  int signInCalls = 0;

  @override
  Future<void> signIn(String handle) async {
    signInCalls++;
    final pendingOAuth = Completer<String>();
    _pendingOAuth = pendingOAuth;
    _isLoading = true;
    notifyListeners();
    try {
      _signedInDid = await pendingOAuth.future;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Finishes the pending OAuth step, signing in as [did].
  void completeOAuth(String did) => _pendingOAuth!.complete(did);

  /// Ends the pending OAuth step with [error], which [signIn] rethrows
  /// while staying signed out, as a cancelled or failed sign-in does.
  void failOAuth(Object error) => _pendingOAuth!.completeError(error);

  /// Changes the signed-in account in place, as an account switch does.
  void switchAccount(String? did) {
    _signedInDid = did;
    notifyListeners();
  }
}

/// Signed-in AuthProvider whose [reauthenticate] waits for the test to
/// finish it with [finishReauthentication], leaving the session unchanged
/// whatever the result.
class GatedReauthenticationAuthProvider extends FakeAuthProvider {
  GatedReauthenticationAuthProvider({required String signedInDid})
    : super(signedInDid: signedInDid);

  final _pending = <Completer<ReauthenticationResult>>[];

  /// How many times [reauthenticate] was called.
  int get reauthenticateCalls => _pending.length;

  @override
  Future<ReauthenticationResult> reauthenticate() {
    final result = Completer<ReauthenticationResult>();
    _pending.add(result);
    return result.future;
  }

  /// Completes the latest [reauthenticate] call with [result].
  void finishReauthentication(ReauthenticationResult result) =>
      _pending.last.complete(result);
}

/// EulaProvider with the EULA already accepted, so the router doesn't
/// redirect to /eula.
class AcceptedEulaProvider extends EulaProvider {
  @override
  bool get hasAccepted => true;

  @override
  bool get isLoading => false;
}

/// CommunityGuidelinesProvider with the guidelines already accepted.
class AcceptedGuidelinesProvider extends CommunityGuidelinesProvider {
  @override
  bool get hasAccepted => true;

  @override
  bool get isLoading => false;

  /// Refreshes the router without an auth notification.
  void notifyWithoutChange() => notifyListeners();
}

/// Signed-in or signed-out AuthProvider still restoring its session at
/// start ([isLoading] true) until the test calls [finishRestore].
class RestoringAuthProvider extends FakeAuthProvider {
  RestoringAuthProvider({super.signedInDid});

  bool _isLoading = true;

  @override
  bool get isLoading => _isLoading;

  /// Ends the session restore and notifies.
  void finishRestore() {
    _isLoading = false;
    notifyListeners();
  }
}

/// EulaProvider whose loading and acceptance the test sets. [acceptEula]
/// accepts and notifies, as a successful acceptance does.
class SettableEulaProvider extends EulaProvider {
  SettableEulaProvider({this._isLoading = false, this._hasAccepted = false});

  bool _isLoading;
  bool _hasAccepted;

  @override
  bool get isLoading => _isLoading;

  @override
  bool get hasAccepted => _hasAccepted;

  /// Ends loading with the stored acceptance [hasAccepted] and notifies.
  void finishLoading({required bool hasAccepted}) {
    _isLoading = false;
    _hasAccepted = hasAccepted;
    notifyListeners();
  }

  @override
  Future<void> acceptEula() async {
    _hasAccepted = true;
    notifyListeners();
  }
}

/// CommunityGuidelinesProvider whose loading and acceptance the test sets.
/// [accept] accepts and notifies, as a successful acceptance does.
class SettableGuidelinesProvider extends CommunityGuidelinesProvider {
  SettableGuidelinesProvider({
    this._isLoading = false,
    this._hasAccepted = false,
  });

  bool _isLoading;
  bool _hasAccepted;

  @override
  bool get isLoading => _isLoading;

  @override
  bool get hasAccepted => _hasAccepted;

  /// Ends loading with the stored acceptance [hasAccepted] and notifies.
  void finishLoading({required bool hasAccepted}) {
    _isLoading = false;
    _hasAccepted = hasAccepted;
    notifyListeners();
  }

  @override
  Future<void> accept() async {
    _hasAccepted = true;
    notifyListeners();
  }
}

/// Feed provider that never loads, so /feed renders its empty state.
class IdleFeedProvider extends MultiFeedProvider {
  IdleFeedProvider(super.authProvider, {required super.apiService})
    : super(
        postChangeBroadcast: PostChangeBroadcast(),
        sessionKeyOf: unchangingSessionKey,
      );

  @override
  Future<void> loadFeed(FeedType type, {bool refresh = false}) async {}

  @override
  Future<void> loadMore(FeedType type) async {}

  @override
  Future<void> retry(FeedType type) async {}
}
