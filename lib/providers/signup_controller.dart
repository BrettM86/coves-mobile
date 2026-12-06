import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../constants/signup_constants.dart';
import '../models/signup.dart';
import '../services/api_exceptions.dart';
import '../services/coves_auth_service.dart';
import '../services/signup_api_service.dart';

/// The three sign-up cards: account, email, code.
enum SignupCard { account, email, code }

/// The username availability line on card 1.
enum AvailabilityState {
  idle,
  checking,
  available,
  taken,
  invalid,
  invalidCharacters,
  tooLong,
  reserved,
  unknown,
}

/// What went wrong, mapped from the backend's error codes.
enum SignupErrorCode {
  handleTaken,
  handleInvalid,
  weakPassword,
  invalidEmail,
  captcha,
  invalidCode,
  expiredCode,
  expiredTicket,
  rateLimited,
  alreadyRegistered,
  setupIncomplete,
  generic,
}

/// An error shown on [card].
class SignupError {
  const SignupError({
    required this.card,
    required this.code,
    this.message,
    this.resend = false,
  });

  final SignupCard card;
  final SignupErrorCode code;
  final String? message;

  /// True when a failed resend stays on card 3, where the error shows inside
  /// the "Didn't get a code?" section.
  final bool resend;
}

/// The native sign-up flow, mirroring the web client's `SignupFlow`.
///
/// Three cards: account (handle and password), email and Turnstile, then the
/// emailed code. The account is created only once a ticket is held; a
/// refusal of the handle or password keeps the ticket so fixing card 1
/// resubmits without a new code. A ticket that can never succeed again
/// (expired, invalid, spent or refused email) is dropped, and so is any
/// ticket when Back leaves card 2. Once the account exists the flow is
/// finished and every submit does nothing.
/// After a successful create the app's native sign-in runs for the handle
/// the server returned; after AccountSetupIncomplete it runs when the user
/// taps Log in ([retrySignIn]).
///
/// The password is held in memory only (this object and the screen's text
/// field) and never persisted.
class SignupController extends ChangeNotifier {
  SignupController({
    required this._api,
    required this._signIn,
    required this._handleSuffix,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final SignupApiService _api;
  final Future<void> Function(String handle) _signIn;
  final String _handleSuffix;
  final DateTime Function() _now;

  SignupCard _card = SignupCard.account;
  String _username = '';
  String _password = '';
  String _email = '';
  String _emailCode = '';
  AvailabilityState _availability = AvailabilityState.idle;
  String? _availabilityMessage;
  String? _disallowedCharacters;
  DateTime? _codeSentAt;
  SignupError? _error;
  bool _busy = false;
  bool _finished = false;
  bool _signedIn = false;
  String? _codeSentTo;

  /// The ticket and the address it was issued for; createAccount sends that
  /// address.
  ({SignupTicket ticket, String email})? _ticket;

  /// The handle the account was created with, once it exists.
  String? _createdHandle;

  bool _disposed = false;
  Timer? _availabilityTimer;
  int _availabilityRequest = 0;

  SignupCard get card => _card;
  String get username => _username;
  String get password => _password;
  String get email => _email;
  String get emailCode => _emailCode;
  AvailabilityState get availability => _availability;

  /// The server's explanation when [availability] is invalid.
  String? get availabilityMessage => _availabilityMessage;

  /// The formatted list of disallowed characters when [availability] is
  /// [AvailabilityState.invalidCharacters].
  String? get disallowedCharacters => _disallowedCharacters;

  /// When the last code was sent, for the Resend cooldown.
  DateTime? get codeSentAt => _codeSentAt;

  SignupError? get error => _error;
  bool get busy => _busy;

  /// True once the account exists; nothing more is submitted.
  bool get finished => _finished;

  /// True once the native sign-in for the new account succeeded.
  bool get signedIn => _signedIn;

  /// The address the last code was sent to; kept after the ticket is spent
  /// so card 3 still names it.
  String? get codeSentTo => _codeSentTo;

  /// The handle suffix (e.g. `.coves.social`) appended to the username.
  String get handleSuffix => _handleSuffix;

  String get handle => _username.trim().toLowerCase() + _handleSuffix;

  /// Whole seconds until Resend is allowed again; 0 when it is allowed now.
  int resendWaitSeconds(DateTime now) {
    final sentAt = _codeSentAt;
    if (sentAt == null) {
      return 0;
    }
    final remainingMs = sentAt
        .add(SignupConstants.resendCooldown)
        .difference(now)
        .inMilliseconds;
    if (remainingMs <= 0) {
      return 0;
    }
    return (remainingMs / 1000).ceil();
  }

  bool get canContinueAccount =>
      _username.trim().isNotEmpty &&
      _availability != AvailabilityState.taken &&
      _availability != AvailabilityState.invalid &&
      _availability != AvailabilityState.invalidCharacters &&
      _availability != AvailabilityState.tooLong &&
      _availability != AvailabilityState.reserved &&
      _password.length >= SignupConstants.passwordMinLength;

  /// Whether card 3 can submit: a code was sent and nothing is pending.
  bool get canSubmitCode =>
      _ticket?.ticket.verification == SignupVerification.codeSent &&
      !_finished &&
      !_busy;

  void setUsername(String value) {
    _username = value;
    _availabilityTimer?.cancel();
    final request = ++_availabilityRequest;
    _availabilityMessage = null;
    _disallowedCharacters = null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _availability = AvailabilityState.idle;
    } else {
      final characters = disallowedHandleCharacters(value);
      if (characters.isNotEmpty) {
        _availability = AvailabilityState.invalidCharacters;
        _disallowedCharacters = characters;
      } else if (trimmed.length > SignupConstants.usernameMaxLength) {
        _availability = AvailabilityState.tooLong;
      } else {
        _availability = AvailabilityState.checking;
        _availabilityTimer = Timer(
          SignupConstants.availabilityDebounce,
          () => _checkAvailability(request),
        );
      }
    }
    _notify();
  }

  void setPassword(String value) {
    _password = value;
    _notify();
  }

  void setEmail(String value) {
    _email = value;
    _notify();
  }

  void setEmailCode(String value) {
    _emailCode = value;
    _notify();
  }

  Future<void> _checkAvailability(int request) async {
    AvailabilityState availability;
    String? message;
    try {
      final result = await _api.checkHandleAvailability(handle);
      if (result.available) {
        availability = AvailabilityState.available;
      } else if (result.reason == 'invalid' &&
          RegExp(
            'reserved',
            caseSensitive: false,
          ).hasMatch(result.message ?? '')) {
        availability = AvailabilityState.reserved;
      } else if (result.reason == 'invalid') {
        availability = AvailabilityState.invalid;
        message = result.message;
      } else if (result.reason == 'taken') {
        availability = AvailabilityState.taken;
      } else {
        availability = AvailabilityState.unknown;
      }
    } on Exception {
      availability = AvailabilityState.unknown;
    }
    if (_disposed || request != _availabilityRequest) {
      return;
    }
    _availability = availability;
    _availabilityMessage = message;
    _notify();
  }

  /// Card 1 Continue: moves to card 2 with no ticket, otherwise resubmits
  /// createAccount with the held ticket.
  Future<void> submitAccount() async {
    if (_busy || _finished || !canContinueAccount) {
      return;
    }
    if (_ticket == null) {
      _error = null;
      _card = SignupCard.email;
      _notify();
      return;
    }
    await _run(_createAccount);
  }

  /// Sends a sign-up code, spending [turnstileToken]. A `skipped` reply
  /// creates the account at once.
  Future<void> requestCode(String turnstileToken) async {
    if (_busy || _finished) {
      return;
    }
    await _run(() async {
      // A resend from card 3 goes to the address the code was sent to, not
      // an edit made to the email field while the first request was pending.
      final email = _card == SignupCard.code && _codeSentTo != null
          ? _codeSentTo!
          : _email.trim();
      // Cleared as the request starts, so a code typed while it is pending
      // (the new email can land first) survives the reply.
      _emailCode = '';
      _notify();
      final SignupTicket ticket;
      try {
        ticket = await _api.requestSignupEmailCode(
          email: email,
          turnstileToken: turnstileToken,
        );
      } on Exception catch (error) {
        if (_disposed) {
          return;
        }
        _routeCodeRequestError(error);
        return;
      }
      if (_disposed) {
        return;
      }
      _ticket = (ticket: ticket, email: email);
      final isCodeSent = ticket.verification == SignupVerification.codeSent;
      _codeSentTo = isCodeSent ? email : null;
      if (isCodeSent) {
        _codeSentAt = _now();
      }
      _error = null;
      if (ticket.verification == SignupVerification.skipped) {
        // No code was sent, so card 3 has nothing to submit. A resend that
        // lands here moves to card 2, where a retryable create failure leaves
        // Continue able to make a fresh request.
        _card = SignupCard.email;
        await _createAccount();
        return;
      }
      _card = SignupCard.code;
    });
  }

  /// Card 3: creates the account with the typed code.
  Future<void> submitCode() async {
    if (!canSubmitCode) {
      return;
    }
    await _run(_createAccount);
  }

  /// Drops the ticket, code and address and returns to card 2. Does nothing
  /// while a request is in flight or once the account exists.
  void changeEmail() {
    if (_finished || _busy) {
      return;
    }
    _ticket = null;
    _codeSentTo = null;
    _emailCode = '';
    _error = null;
    _card = SignupCard.email;
    _notify();
  }

  /// Back on card 2: returns to card 1. False when back should leave the
  /// screen's normal handling alone (another card, busy or finished).
  bool backToAccount() {
    if (_card != SignupCard.email || _busy || _finished) {
      return false;
    }
    _ticket = null;
    _error = null;
    _card = SignupCard.account;
    _notify();
    return true;
  }

  /// Runs the native sign-in for the created handle again after it was
  /// cancelled or failed.
  Future<void> retrySignIn() async {
    final handle = _createdHandle;
    if (!_finished || _signedIn || _busy || handle == null) {
      return;
    }
    await _run(() => _signInCreated(handle));
  }

  @override
  void dispose() {
    _disposed = true;
    _availabilityTimer?.cancel();
    _availabilityRequest++;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Runs a step with busy set.
  Future<void> _run(Future<void> Function() step) async {
    _busy = true;
    _notify();
    try {
      await step();
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _fail(
    SignupCard card,
    SignupErrorCode code, [
    String? message,
    bool resend = false,
  ]) {
    _card = card;
    _error = SignupError(
      card: card,
      code: code,
      message: message,
      resend: resend,
    );
    _notify();
  }

  void _routeCodeRequestError(Exception error) {
    final status = error is ApiException ? error.statusCode : null;
    final errorCode = error is ApiException ? error.errorCode : null;
    final isResend = _card == SignupCard.code;
    if (status == 429) {
      _fail(_card, SignupErrorCode.rateLimited, null, isResend);
    } else if (errorCode == 'InvalidEmail') {
      _fail(SignupCard.email, SignupErrorCode.invalidEmail);
    } else if (errorCode == 'InvalidCaptcha') {
      // A failed resend keeps card 3: the code already sent still works.
      _fail(
        isResend ? SignupCard.code : SignupCard.email,
        SignupErrorCode.captcha,
        null,
        isResend,
      );
    } else {
      _reportServerError(error, 'request_code');
      _fail(_card, SignupErrorCode.generic, null, isResend);
    }
  }

  /// Creates the account with the held ticket, then signs it in.
  Future<void> _createAccount() async {
    final held = _ticket;
    if (held == null) {
      return;
    }
    final handle = this.handle;
    final codeSent = held.ticket.verification == SignupVerification.codeSent;
    final CreatedAccount created;
    try {
      created = await _api.createAccount(
        handle: handle,
        email: held.email,
        password: _password,
        acceptedTermsVersion: SignupConstants.termsVersion,
        signupTicket: held.ticket.value,
        emailCode: codeSent ? _emailCode.trim() : null,
      );
    } on Exception catch (error) {
      if (_disposed) {
        return;
      }
      final errorCode = error is ApiException ? error.errorCode : null;
      if (errorCode == 'AccountSetupIncomplete') {
        _finish(handle);
      }
      _routeAccountError(error, codeSent: codeSent, handle: handle);
      return;
    }
    if (_disposed) {
      return;
    }
    _finish(created.handle);
    _error = null;
    _notify();
    await _signInCreated(created.handle);
  }

  /// The account exists: the ticket is spent and nothing more is sent.
  void _finish(String handle) {
    _finished = true;
    _createdHandle = handle;
    _ticket = null;
  }

  /// Routes a createAccount failure for [handle], the handle that was sent.
  void _routeAccountError(
    Exception error, {
    required bool codeSent,
    required String handle,
  }) {
    final status = error is ApiException ? error.statusCode : null;
    final errorCode = error is ApiException ? error.errorCode : null;
    // Without a server message ApiException falls back to the error code;
    // the alert then shows only the friendly copy.
    final serverMessage = error is ApiException ? error.message : null;
    final message =
        serverMessage == null ||
            serverMessage.isEmpty ||
            serverMessage == errorCode
        ? null
        : serverMessage;
    if (status == 429) {
      _fail(_card, SignupErrorCode.rateLimited);
      return;
    }
    switch (errorCode) {
      case 'HandleNotAvailable':
        // Only when the username still names the refused handle; a pending
        // or in-flight check for it must not overwrite the answer.
        if (this.handle == handle) {
          _availabilityTimer?.cancel();
          _availabilityRequest++;
          _availability = AvailabilityState.taken;
          _availabilityMessage = null;
        }
        _fail(SignupCard.account, SignupErrorCode.handleTaken);
      case 'InvalidHandle':
        _fail(SignupCard.account, SignupErrorCode.handleInvalid, message);
      case 'WeakPassword':
        _fail(SignupCard.account, SignupErrorCode.weakPassword, message);
      case 'InvalidEmail':
        _ticket = null;
        _fail(SignupCard.email, SignupErrorCode.invalidEmail);
      case 'InvalidEmailCode':
        _fail(SignupCard.code, SignupErrorCode.invalidCode);
      case 'ExpiredSignupTicket' || 'InvalidSignupTicket':
        // Retrying can never succeed: a new code or a new check is needed.
        _ticket = null;
        if (codeSent) {
          _fail(SignupCard.code, SignupErrorCode.expiredCode);
        } else {
          _fail(SignupCard.email, SignupErrorCode.expiredTicket);
        }
      case 'EmailAlreadyRegistered':
        _ticket = null;
        _fail(_card, SignupErrorCode.alreadyRegistered);
      case 'AccountSetupIncomplete':
        _reportServerError(error, 'create_account');
        _fail(_card, SignupErrorCode.setupIncomplete);
      default:
        _reportServerError(error, 'create_account');
        _fail(_card, SignupErrorCode.generic);
    }
  }

  /// Reports a failure that has no specific copy to Sentry. The report
  /// carries only the action, status and error code: never the email,
  /// handle, code, ticket, password or server message.
  void _reportServerError(Exception error, String action) {
    final status = error is ApiException ? error.statusCode : null;
    final errorCode = error is ApiException ? error.errorCode : null;
    unawaited(
      Sentry.captureMessage(
        'Sign-up request failed',
        level: SentryLevel.error,
        withScope: (scope) {
          scope
            ..setTag('screen', 'signup')
            ..setTag('action', action)
            ..setTag('status', '${status ?? 'none'}')
            ..setTag('error_code', errorCode ?? 'none')
            ..setTag('error_type', error.runtimeType.toString());
        },
      ),
    );
  }

  /// Runs the app's sign-in for [handle]; a throw (cancelled browser sheet
  /// or failed OAuth) shows setupIncomplete on the current card.
  Future<void> _signInCreated(String handle) async {
    try {
      await _signIn(handle);
    } on Object catch (error) {
      if (_disposed) {
        return;
      }
      if (kDebugMode) {
        debugPrint('Sign-in after sign-up failed: ${error.runtimeType}');
      }
      if (error is! SignInCancelledException) {
        // The exception's text can name the handle, so only its type is sent.
        unawaited(
          Sentry.captureMessage(
            'Sign-in after sign-up failed',
            level: SentryLevel.error,
            withScope: (scope) {
              scope
                ..setTag('screen', 'signup')
                ..setTag('action', 'sign_in_after_create')
                ..setTag('error_type', error.runtimeType.toString());
            },
          ),
        );
      }
      _fail(_card, SignupErrorCode.setupIncomplete);
      return;
    }
    if (_disposed) {
      return;
    }
    _signedIn = true;
    _error = null;
    _notify();
  }
}

/// The characters a username may not hold, each listed once in typing order.
/// A username is one handle label: letters, digits and hyphens. Case is
/// folded before the check, as `SignupController.handle` lowercases it.
String disallowedHandleCharacters(String username) {
  final found = <String>[];
  final valid = RegExp('[a-z0-9-]');
  for (final rune in username.trim().toLowerCase().runes) {
    final character = String.fromCharCode(rune);
    if (!valid.hasMatch(character) && !found.contains(character)) {
      found.add(character);
    }
  }
  return found
      .map((character) => character == ' ' ? 'spaces' : '“$character”')
      .join(', ');
}

// The HTML standard's rule for a valid email address (what type="email"
// checks), plus a dot in the domain, since a sign-up address must be on the
// public internet. The server still has the final say.
final _emailPattern = RegExp(
  r"^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$",
);

/// Whether [value] looks like a valid email address on the public internet.
bool looksLikeEmail(String value) => _emailPattern.hasMatch(value.trim());
