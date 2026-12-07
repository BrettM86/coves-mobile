import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../models/coves_session.dart';
import '../services/coves_auth_service.dart';

/// Outcome of [AuthProvider.reauthenticate].
///
/// Only [success] replaces the session; every other outcome leaves the
/// current session as it was.
enum ReauthenticationResult {
  /// Signed in again as the current account; the new session is stored.
  success,

  /// The user backed out of the sign-in flow.
  cancelled,

  /// The sign-in flow or storing its session failed.
  failed,

  /// The sign-in completed for an account other than the current one; its
  /// session was discarded.
  differentAccount,

  /// The sign-in callback did not carry this sign-in's state.
  stateMismatch,

  /// The token endpoint rejected the callback's one-time code.
  codeRejected,

  /// The callback's one-time code could not be redeemed (network error,
  /// server error, or an incomplete answer).
  redemptionFailed,
}

/// Authentication Provider
///
/// Manages authentication state using the Coves backend OAuth flow.
/// Uses ChangeNotifier for reactive state updates across the app.
///
/// Key features:
/// - Uses CovesAuthService for backend-managed OAuth
/// - Tokens are sealed (AES-256-GCM encrypted) and opaque to the client
/// - Backend handles DPoP, PKCE, and token refresh internally
/// - Session stored securely (iOS Keychain / Android EncryptedSharedPreferences)
class AuthProvider with ChangeNotifier {
  /// Constructor with optional auth service for dependency injection
  AuthProvider({CovesAuthService? authService})
    : _authService = authService ?? CovesAuthService();
  final CovesAuthService _authService;

  // Session state
  CovesSession? _session;
  bool _isAuthenticated = false;
  bool _isLoading = true;
  String? _error;
  int _restoredSessionRecoveryCount = 0;
  // The restored token until the startup probe accepts it or a refresh
  // replaces it; null once it is settled or when nothing was restored.
  String? _unverifiedRestoredToken;

  // Getters
  CovesSession? get session => _session;
  bool get isAuthenticated => _isAuthenticated;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get did => _session?.did;
  String? get handle => _session?.handle;

  /// Bumped once when a refresh replaces the restored session's token before
  /// the startup probe accepted it, keeping the same DID. Either refresh
  /// caller counts: the probe after a rejected verdict, or [refreshToken]
  /// driven by a 401 from another startup request.
  ///
  /// Reads sent with the rejected token were served anonymously (the read
  /// endpoints are OptionalAuth, so a dead token degrades to anonymous
  /// instead of failing), which means any viewer state they carried is
  /// wrong. Listeners holding such reads refetch when this changes.
  /// Refreshes of a session the probe accepted, or of a new sign-in, leave
  /// it alone.
  int get restoredSessionRecoveryCount => _restoredSessionRecoveryCount;

  /// Get the current access token (sealed token)
  ///
  /// Returns the sealed token for API authentication.
  /// The token is opaque to the client - backend handles everything.
  Future<String?> getAccessToken() async {
    if (_session == null) {
      return null;
    }

    // Return the sealed token directly
    // Token refresh is handled by the backend when the token is used
    return _session!.token;
  }

  /// Initialize the provider and restore any existing session
  ///
  /// This is called on app startup to:
  /// 1. Initialize the auth service
  /// 2. Restore session from secure storage if available
  Future<void> initialize() async {
    try {
      _isLoading = true;
      _error = null;
      notifyListeners();

      // Initialize auth service
      await _authService.initialize();

      // Try to restore a previous session from secure storage
      final restoredSession = await _authService.restoreSession();

      if (restoredSession != null) {
        _session = restoredSession;
        _unverifiedRestoredToken = restoredSession.token;
        _isAuthenticated = true;

        if (kDebugMode) {
          print('Restored session');
          print('   DID: ${restoredSession.did}');
          print('   Handle: ${restoredSession.handle}');
        }

        // Validate the restored session in the background (never block cold
        // start on the network). All read endpoints are OptionalAuth and
        // silently degrade a dead session to anonymous, so without this
        // probe a browsing-only user would stay half-authed forever.
        unawaited(_validateRestoredSession());
      } else {
        if (kDebugMode) {
          print('No stored session found - user not logged in');
        }
      }
    } on Object catch (e) {
      // Catch all errors to prevent app crashes during initialization
      _error = e.toString();
      if (kDebugMode) {
        print('Failed to initialize auth: $e');
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Validate a just-restored session against the backend (GET /api/me)
  ///
  /// Runs in the background after [initialize] optimistically restores the
  /// session, so a dead session is detected and cleared instead of degrading
  /// silently to anonymous browsing:
  /// - valid: nothing to do
  /// - invalid (401): attempt a token refresh. A refresh 401
  ///   ([SessionExpiredException]) means the session is definitively dead:
  ///   sign out, which flips [isAuthenticated] and rebuilds listeners into
  ///   the signed-out state. (The router deliberately allows anonymous
  ///   browsing, so there is no forced navigation to sign-in — the user
  ///   simply sees signed-out UI.) Any other refresh failure is treated as
  ///   transient: keep the session and let the next cold start retry, so a
  ///   backend blip can never destroy a live session.
  /// - indeterminate (offline, timeout, 5xx): keep the session — being
  ///   offline is not evidence the session is dead
  Future<void> _validateRestoredSession() async {
    // Capture the token so a sign-out or re-login that races the probe
    // can't be clobbered by a stale verdict.
    final validatedToken = _session?.token;
    if (validatedToken == null) {
      return;
    }

    try {
      final result = await _authService.validateSession();

      if (_session?.token != validatedToken) {
        // Session changed while the probe was in flight - verdict is stale.
        return;
      }

      if (result != SessionValidationResult.invalid) {
        // Reads sent with this token were authenticated, so a refresh that
        // lands after this verdict (say, a 401 on a request racing the
        // probe) is treated as a later, ordinary expiry. Indeterminate also
        // settles it: keeping the window open could reset the feeds on the
        // first routine refresh, long after startup.
        _unverifiedRestoredToken = null;
        if (kDebugMode) {
          if (result == SessionValidationResult.valid) {
            print('Restored session validated against /api/me');
          }
        }
        return;
      }

      if (kDebugMode) {
        print('Restored session rejected by backend - attempting refresh');
      }

      // Call the service directly rather than [refreshToken] so this probe
      // can distinguish the race-discard case and keep its own logging;
      // both paths sign out only on [SessionExpiredException].
      try {
        final refreshedSession = await _authService.refreshToken();
        if (_session?.token != validatedToken) {
          // Signed out / re-logged-in mid-refresh; verdict is stale.
          return;
        }
        _adoptRefreshedSession(refreshedSession);
        if (kDebugMode) {
          print('Restored session refreshed after rejected probe');
        }
      } on SessionExpiredException {
        // The service already removed the expired credentials locally.
        _clearExpiredSessionState();
      } on SessionRefreshDiscardedException {
        // Sign-out or re-login raced the refresh; nothing to do.
      } on Exception catch (e) {
        // Transient refresh failure (network, 5xx): keep the session.
        if (kDebugMode) {
          print('Probe refresh failed transiently (session kept): $e');
        }
      }
      // This is the outermost guard of a fire-and-forget startup task: no
      // throwable may escape, or it becomes an unhandled async error (a
      // sign-out race can surface Error types like StateError here).
    } on Object catch (e) {
      if (kDebugMode) {
        print('Session validation error (ignored): $e');
      }
    }
  }

  /// Sign in with an atProto handle
  ///
  /// Opens the system browser to the backend's OAuth endpoint.
  /// The backend handles:
  /// - Handle -> DID resolution
  /// - PDS discovery
  /// - OAuth authorization with PKCE/DPoP
  /// - Token sealing
  ///
  /// Works with ANY handle on ANY PDS:
  /// - alice.bsky.social -> Bluesky PDS
  /// - bob.custom-pds.com -> Custom PDS
  /// - did:plc:abc123 -> Direct DID
  Future<void> signIn(String handle) async {
    try {
      _isLoading = true;
      _error = null;
      notifyListeners();

      // Validate handle format
      final trimmedHandle = handle.trim();
      if (trimmedHandle.isEmpty) {
        throw Exception('Please enter a valid handle');
      }

      // Perform OAuth sign in via backend
      final session = await _authService.signIn(trimmedHandle);

      // Update state
      _session = session;
      _isAuthenticated = true;

      if (kDebugMode) {
        print('Successfully signed in');
        print('   Handle: ${session.handle ?? trimmedHandle}');
        print('   DID: ${session.did}');
      }
    } on SignInCancelledException {
      // Cancel is not an error: don't record _error or flip auth state.
      // The finally block still clears _isLoading.
      rethrow;
    } on Object catch (e, stackTrace) {
      if (e is SignInExchangeException) {
        _reportSignInExchangeFailure(e, stackTrace, action: 'sign_in');
      }
      _error = e.toString();
      _isAuthenticated = false;
      _session = null;

      if (kDebugMode) {
        print('Sign in failed: $e');
      }

      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Signs in again as the current account, for a session that lacks a
  /// permission it needs (such as uploading images).
  ///
  /// Runs the sign-in flow for the current handle, or the DID when there is
  /// none. The new session replaces the current one, in storage too, only
  /// when it is for the same DID. Any other outcome keeps the current
  /// session and sets no [error], and [isAuthenticated] never changes.
  Future<ReauthenticationResult> reauthenticate() async {
    final current = _session;
    if (current == null) {
      return ReauthenticationResult.failed;
    }

    final CovesSession session;
    try {
      session = await _authService.authenticate(current.handle ?? current.did);
    } on SignInCancelledException {
      return ReauthenticationResult.cancelled;
    } on SignInExchangeException catch (e, stackTrace) {
      _reportSignInExchangeFailure(e, stackTrace, action: 'reauthenticate');
      return switch (e) {
        SignInStateMismatchException() => ReauthenticationResult.stateMismatch,
        SignInCodeRejectedException() => ReauthenticationResult.codeRejected,
        SignInRedemptionFailedException() =>
          ReauthenticationResult.redemptionFailed,
      };
    } on Object catch (e) {
      if (kDebugMode) {
        print('Reauthentication failed (${e.runtimeType})');
      }
      return ReauthenticationResult.failed;
    }

    // Signed out, expired, or replaced by another account during the flow. A
    // token refresh of the same account keeps the DID, so it does not count.
    if (_session?.did != current.did) {
      return ReauthenticationResult.failed;
    }
    if (session.did != current.did) {
      return ReauthenticationResult.differentAccount;
    }

    // The service commits only while its session is still this account, so
    // once this returns the new session is the current one there and in
    // storage, even if a refresh landed during the write.
    try {
      await _authService.replaceSession(session);
    } on Object catch (e) {
      if (kDebugMode) {
        print('Storing the reauthenticated session failed (${e.runtimeType})');
      }
      return ReauthenticationResult.failed;
    }

    _session = session;
    notifyListeners();
    return ReauthenticationResult.success;
  }

  /// Sign out and clear session
  ///
  /// This:
  /// 1. Calls the backend's logout endpoint (revokes session server-side)
  /// 2. Clears session from secure storage
  /// 3. Resets the provider state
  Future<void> signOut() async {
    try {
      _isLoading = true;
      notifyListeners();

      // Call auth service signOut (handles server + local cleanup)
      await _authService.signOut();

      // Clear state
      _session = null;
      _isAuthenticated = false;
      _error = null;

      if (kDebugMode) {
        print('Successfully signed out');
      }
    } on Object {
      // This UI boundary also handles storage-plugin Errors. Keep the session
      // available for another revocation attempt without exposing raw errors.
      _error = "Couldn't sign out. Please try again.";
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Refresh the current session token
  ///
  /// Calls the backend's /oauth/refresh endpoint.
  /// The backend handles the actual PDS token refresh internally.
  ///
  /// Returns true if refresh succeeded, false otherwise. Owns the
  /// sign-out decision: signs out only when the backend definitively
  /// rejects the session ([SessionExpiredException]); transient failures
  /// (network, 5xx) keep the session. Callers must not sign out on a
  /// false return - a false may just mean the network blipped.
  Future<bool> refreshToken() async {
    if (_session == null) {
      return false;
    }

    try {
      final refreshedSession = await _authService.refreshToken();
      if (_session == null) {
        // Signed out while the refresh was in flight - don't resurrect.
        return false;
      }
      _adoptRefreshedSession(refreshedSession);

      if (kDebugMode) {
        print('Token refreshed successfully');
      }

      return true;
    } on SessionRefreshDiscardedException {
      // Sign-out or re-login raced the refresh; the result was discarded.
      // The session state is already whatever the race winner made it -
      // signing out here would destroy a freshly created session.
      return false;
    } on SessionExpiredException {
      // The backend definitively rejected the session (refresh 401):
      // it is dead and only a new sign-in can recover.
      if (kDebugMode) {
        print('Session expired - signing out');
      }
      _clearExpiredSessionState();
      return false;
    } on Exception catch (e) {
      // Transient failure (network drop, timeout, 5xx): the session may
      // still be perfectly valid, so keep it. The caller's request fails
      // like any other network error and the next 401 retriggers refresh.
      if (kDebugMode) {
        print('Token refresh failed transiently (session kept): $e');
      }
      return false;
    }
  }

  /// Reports [error] to Sentry with the allowlisted names of the callback's
  /// parameters and a count of the others. Never their values: [error]
  /// carries only those names and the count.
  void _reportSignInExchangeFailure(
    SignInExchangeException error,
    StackTrace stackTrace, {
    required String action,
  }) {
    unawaited(
      Sentry.captureException(
        error,
        stackTrace: stackTrace,
        withScope: (scope) {
          scope
            ..setTag('action', action)
            ..setContexts('sign_in_callback', {
              'parameters': error.callbackParameters,
              'other_parameter_count': error.otherCallbackParameterCount,
            });
        },
      ),
    );
  }

  // The probe and [refreshToken] can await the same shared refresh; whichever
  // adopts it first replaces the restored token and bumps the count, and the
  // other finds the token already replaced. Sign-out and re-login change the
  // token too, so they end the window without a bump.
  void _adoptRefreshedSession(CovesSession refreshedSession) {
    final recoversRestoredSession =
        _unverifiedRestoredToken != null &&
        _session?.token == _unverifiedRestoredToken;
    _session = refreshedSession;
    if (recoversRestoredSession) {
      _unverifiedRestoredToken = null;
      _restoredSessionRecoveryCount++;
    }
    notifyListeners();
  }

  // Only called after a definitive refresh rejection; never for network errors.
  void _clearExpiredSessionState() {
    _session = null;
    _isAuthenticated = false;
    _error = null;
    notifyListeners();
  }

  /// Clear error message
  void clearError() {
    _error = null;
    notifyListeners();
  }
}
