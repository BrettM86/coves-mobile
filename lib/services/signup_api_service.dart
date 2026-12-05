import 'package:dio/dio.dart';

import '../models/signup.dart';

/// Client for the unauthenticated sign-up XRPC endpoints.
class SignupApiService {
  // ignore: avoid_unused_constructor_parameters
  SignupApiService({Dio? dio});

  Future<HandleAvailabilityResult> checkHandleAvailability(String handle) =>
      throw UnimplementedError();

  Future<SignupTicket> requestSignupEmailCode({
    required String email,
    required String turnstileToken,
  }) => throw UnimplementedError();

  Future<CreatedAccount> createAccount({
    required String handle,
    required String email,
    required String password,
    required String acceptedTermsVersion,
    required String signupTicket,
    String? emailCode,
  }) => throw UnimplementedError();

  void dispose() {}
}
