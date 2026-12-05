import 'dart:async';

import 'package:flutter/foundation.dart';

import '../constants/signup_constants.dart';
import '../models/signup.dart';
import '../services/api_exceptions.dart';
import '../services/signup_api_service.dart';

/// The three sign-up cards: account, email, code.
enum SignupCard { account, email, code }

/// The username availability line on card 1.
enum AvailabilityState { idle, checking, available, taken, invalid, unknown }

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
  const SignupError({required this.card, required this.code, this.message});

  final SignupCard card;
  final SignupErrorCode code;
  final String? message;
}

/// The native sign-up flow, mirroring the web client's `SignupFlow`.
///
/// Three cards: account (handle and password), email with terms and
/// Turnstile, then the emailed code. The account is created only once a
/// ticket is held; a refusal of the handle or password keeps the ticket so
/// fixing card 1 resubmits without a new code. A ticket that can never
/// succeed again (expired, invalid, spent or refused email) is dropped. Once
/// the account exists the flow is finished and every submit does nothing;
/// the app's native sign-in then runs for the new handle.
///
/// The password lives only in this object's memory.
class SignupController extends ChangeNotifier {
  SignupController({
    required this._api,
    required this._signIn,
    required this._handleSuffix,
  });

  final SignupApiService _api;
  final Future<void> Function(String handle) _signIn;
  final String _handleSuffix;

  SignupCard _card = SignupCard.account;
  String _username = '';
  String _password = '';
  String _email = '';
  String _emailCode = '';
  bool _acceptedTerms = false;
  AvailabilityState _availability = AvailabilityState.idle;
  String? _availabilityMessage;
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
  bool get acceptedTerms => _acceptedTerms;
  AvailabilityState get availability => _availability;

  /// The server's explanation when [availability] is invalid.
  String? get availabilityMessage => _availabilityMessage;
  SignupError? get error => _error;
  bool get busy => _busy;

  /// True once the account exists; nothing more is submitted.
  bool get finished => _finished;

  /// True once the native sign-in for the new account succeeded.
  bool get signedIn => _signedIn;

  /// The address the last code was sent to; kept after the ticket is spent
  /// so card 3 still names it.
  String? get codeSentTo => _codeSentTo;

  String get handle => _username.trim().toLowerCase() + _handleSuffix;

  bool get canContinueAccount =>
      _username.trim().isNotEmpty &&
      _availability != AvailabilityState.taken &&
      _availability != AvailabilityState.invalid &&
      _password.length >= SignupConstants.passwordMinLength;

  /// Whether card 3 can submit: a code was sent and nothing is pending.
  bool get canSubmitCode =>
      _ticket?.ticket.verification == SignupVerification.codeSent &&
      !_finished &&
      !_busy;

  void setUsername(String v) {
    _username = v;
    _availabilityTimer?.cancel();
    final request = ++_availabilityRequest;
    _availabilityMessage = null;
    if (v.trim().isEmpty) {
      _availability = AvailabilityState.idle;
    } else {
      _availability = AvailabilityState.checking;
      _availabilityTimer = Timer(
        SignupConstants.availabilityDebounce,
        () => _checkAvailability(request),
      );
    }
    _notify();
  }

  void setPassword(String v) {
    _password = v;
    _notify();
  }

  void setEmail(String v) {
    _email = v;
    _notify();
  }

  void setEmailCode(String v) {
    _emailCode = v;
    _notify();
  }

  // ignore: avoid_positional_boolean_parameters
  void setAcceptedTerms(bool v) {
    _acceptedTerms = v;
    _notify();
  }

  Future<void> _checkAvailability(int request) async {
    AvailabilityState availability;
    String? message;
    try {
      final result = await _api.checkHandleAvailability(handle);
      if (result.available) {
        availability = AvailabilityState.available;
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
    if (_busy || _finished || !_acceptedTerms) {
      return;
    }
    await _run(() async {
      // A resend from card 3 goes to the address the code was sent to, not
      // an edit made to the email field while the first request was pending.
      final email = _card == SignupCard.code && _codeSentTo != null
          ? _codeSentTo!
          : _email;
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
      _codeSentTo = ticket.verification == SignupVerification.codeSent
          ? email
          : null;
      _error = null;
      if (ticket.verification == SignupVerification.skipped) {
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

  /// Drops the ticket, code and address and returns to card 2.
  void changeEmail() {
    if (_finished) {
      return;
    }
    _ticket = null;
    _codeSentTo = null;
    _emailCode = '';
    _error = null;
    _card = SignupCard.email;
    _notify();
  }

  /// System back on card 2: returns to card 1. False when back should leave
  /// the screen's normal handling alone (another card, busy or finished).
  bool backToAccount() {
    if (_card != SignupCard.email || _busy || _finished) {
      return false;
    }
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

  void _fail(SignupCard card, SignupErrorCode code, [String? message]) {
    _card = card;
    _error = SignupError(card: card, code: code, message: message);
    _notify();
  }

  void _routeCodeRequestError(Exception error) {
    final status = error is ApiException ? error.statusCode : null;
    final errorCode = error is ApiException ? error.errorCode : null;
    if (status == 429) {
      _fail(_card, SignupErrorCode.rateLimited);
    } else if (errorCode == 'InvalidEmail') {
      _fail(SignupCard.email, SignupErrorCode.invalidEmail);
    } else if (errorCode == 'InvalidCaptcha') {
      // A failed resend keeps card 3: the code already sent still works.
      _fail(
        _card == SignupCard.code ? SignupCard.code : SignupCard.email,
        SignupErrorCode.captcha,
      );
    } else {
      _fail(_card, SignupErrorCode.generic);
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
    try {
      await _api.createAccount(
        handle: handle,
        email: held.email,
        password: _password,
        acceptedTermsVersion: SignupConstants.termsVersion,
        signupTicket: held.ticket.value,
        emailCode: codeSent ? _emailCode : null,
      );
    } on Exception catch (error) {
      if (_disposed) {
        return;
      }
      final errorCode = error is ApiException ? error.errorCode : null;
      if (errorCode == 'AccountSetupIncomplete') {
        _finish(handle);
      }
      _routeAccountError(error, codeSent: codeSent);
      return;
    }
    if (_disposed) {
      return;
    }
    _finish(handle);
    _error = null;
    _notify();
    await _signInCreated(handle);
  }

  /// The account exists: the ticket is spent and nothing more is sent.
  void _finish(String handle) {
    _finished = true;
    _createdHandle = handle;
    _ticket = null;
  }

  void _routeAccountError(Exception error, {required bool codeSent}) {
    final status = error is ApiException ? error.statusCode : null;
    final errorCode = error is ApiException ? error.errorCode : null;
    final message = error is ApiException ? error.message : null;
    if (status == 429) {
      _fail(_card, SignupErrorCode.rateLimited);
      return;
    }
    switch (errorCode) {
      case 'HandleNotAvailable':
        _availability = AvailabilityState.taken;
        _availabilityMessage = null;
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
        _fail(_card, SignupErrorCode.setupIncomplete);
      default:
        _fail(_card, SignupErrorCode.generic);
    }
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
