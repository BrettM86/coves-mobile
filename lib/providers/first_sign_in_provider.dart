import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/email_verification.dart';
import '../services/api_exceptions.dart';
import '../services/coves_api_service.dart';
import 'auth_provider.dart';

/// A first-sign-in flow to show for the account [did].
class FirstSignInFlowRequest {
  const FirstSignInFlowRequest({
    required this.did,
    required this.includeEmailStep,
  });

  final String did;
  final bool includeEmailStep;
}

/// Checks once per signed-in session whether to show the first-sign-in flow
/// and the verify-email banner.
///
/// [settled] turns true once the check answered "don't show", failed, or the
/// shown flow finished. The flow itself waits for the Bluesky import offer
/// (BlueskyProfileImportOfferProvider.settled), not the other way round.
class FirstSignInProvider with ChangeNotifier {
  FirstSignInProvider({
    required this._apiService,
    required this._authProvider,
    required this._sessionKeyOf,
  }) {
    _sessionKey = _sessionKeyOf();
    _authProvider.addListener(_onAuthChanged);
    if (_sessionKey != null) {
      unawaited(_check());
    }
  }

  final CovesApiService _apiService;
  final AuthProvider _authProvider;
  final Object? Function() _sessionKeyOf;
  Object? _sessionKey;
  int _checkGeneration = 0;
  bool _isDisposed = false;

  /// The account the latest check ran for.
  String? _checkedDid;
  FirstSignInFlowRequest? _pendingFlow;
  bool _settled = false;
  bool _needsEmailVerification = false;

  /// Accounts whose banner was dismissed while this provider lives.
  final Set<String> _bannerDismissedDids = {};

  /// The flow waiting to be shown, or null.
  FirstSignInFlowRequest? get pendingFlow => _pendingFlow;

  bool get settled => _settled;

  bool get showVerifyEmailBanner =>
      _needsEmailVerification && !_bannerDismissedDids.contains(_checkedDid);

  /// Clears the pending flow without settling, so it is shown only once.
  void markShown() {
    if (_pendingFlow == null) {
      return;
    }
    _pendingFlow = null;
    _notify();
  }

  /// Tells the server [flow] is done and settles the check. Dismiss errors
  /// are logged and ignored. Does nothing when [flow] belongs to an account
  /// that is no longer the current one.
  Future<void> finishFlow(FirstSignInFlowRequest flow) async {
    if (_sessionKey == null || flow.did != _checkedDid) {
      return;
    }
    final generation = _checkGeneration;
    try {
      await _apiService.dismissFirstSignIn();
    } on ApiException catch (e) {
      if (kDebugMode) {
        debugPrint('⚠️ Failed to dismiss first sign-in: ${e.statusCode}');
      }
    }
    if (_isDisposed || generation != _checkGeneration) {
      return;
    }
    _pendingFlow = null;
    _settled = true;
    _notify();
  }

  /// Hides the verify-email banner for the current account until restart.
  void dismissVerifyEmailBanner() {
    final did = _checkedDid;
    if (did == null || !_bannerDismissedDids.add(did)) {
      return;
    }
    _notify();
  }

  /// Records that [did] verified its email: hides the banner and drops the
  /// email step from an unshown pending flow. Does nothing when [did] is not
  /// the current account.
  void markEmailVerified(String did) {
    if (did != _checkedDid) {
      return;
    }
    _needsEmailVerification = false;
    final flow = _pendingFlow;
    if (flow != null && flow.includeEmailStep) {
      _pendingFlow = FirstSignInFlowRequest(
        did: flow.did,
        includeEmailStep: false,
      );
    }
    _notify();
  }

  void _onAuthChanged() {
    final sessionKey = _sessionKeyOf();
    if (sessionKey == _sessionKey) {
      return;
    }
    _sessionKey = sessionKey;
    _checkGeneration++;
    _checkedDid = null;
    _pendingFlow = null;
    _settled = false;
    _needsEmailVerification = false;
    _notify();
    if (sessionKey != null) {
      unawaited(_check());
    }
  }

  Future<void> _check() async {
    final did = _authProvider.did;
    if (did == null) {
      return;
    }
    final generation = ++_checkGeneration;
    _checkedDid = did;
    final verifiedMethods = _fetchVerifiedMethods();
    bool show;
    try {
      show = await _apiService.getFirstSignIn();
    } on ApiException {
      // A 404 AccountNotFound or any failure means no flow this session.
      show = false;
    }
    final needsEmail = needsEmailVerification(await verifiedMethods);
    if (_isDisposed || generation != _checkGeneration) {
      return;
    }
    _needsEmailVerification = needsEmail;
    if (show) {
      _pendingFlow = FirstSignInFlowRequest(
        did: did,
        includeEmailStep: needsEmail,
      );
    } else {
      _settled = true;
    }
    _notify();
  }

  /// Verified methods, or null ("not offered") when the lookup fails.
  Future<List<String>?> _fetchVerifiedMethods() async {
    try {
      return await _apiService.getVerifiedMethods();
    } on ApiException {
      return null;
    }
  }

  void _notify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _checkGeneration++;
    _authProvider.removeListener(_onAuthChanged);
    super.dispose();
  }
}
