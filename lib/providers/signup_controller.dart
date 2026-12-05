// ignore_for_file: avoid_unused_constructor_parameters
import 'package:flutter/foundation.dart';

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
class SignupController extends ChangeNotifier {
  SignupController({
    required SignupApiService api,
    required Future<void> Function(String handle) signIn,
    required String handleSuffix,
  });

  SignupCard get card => throw UnimplementedError();
  String get username => throw UnimplementedError();
  String get password => throw UnimplementedError();
  String get email => throw UnimplementedError();
  String get emailCode => throw UnimplementedError();
  bool get acceptedTerms => throw UnimplementedError();
  AvailabilityState get availability => throw UnimplementedError();
  String? get availabilityMessage => throw UnimplementedError();
  SignupError? get error => throw UnimplementedError();
  bool get busy => throw UnimplementedError();
  bool get finished => throw UnimplementedError();
  bool get signedIn => throw UnimplementedError();
  String? get codeSentTo => throw UnimplementedError();
  String get handle => throw UnimplementedError();
  bool get canContinueAccount => throw UnimplementedError();
  bool get canSubmitCode => throw UnimplementedError();

  void setUsername(String v) => throw UnimplementedError();
  void setPassword(String v) => throw UnimplementedError();
  void setEmail(String v) => throw UnimplementedError();
  void setEmailCode(String v) => throw UnimplementedError();
  // ignore: avoid_positional_boolean_parameters
  void setAcceptedTerms(bool v) => throw UnimplementedError();
  Future<void> submitAccount() => throw UnimplementedError();
  Future<void> requestCode(String turnstileToken) => throw UnimplementedError();
  Future<void> submitCode() => throw UnimplementedError();
  void changeEmail() => throw UnimplementedError();
  bool backToAccount() => throw UnimplementedError();
  Future<void> retrySignIn() => throw UnimplementedError();
}
