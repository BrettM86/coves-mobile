import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/signup.dart';
import 'api_exceptions.dart';
import 'coves_http.dart';

const _checkHandleAvailabilityPath =
    '/xrpc/social.coves.actor.checkHandleAvailability';
const _requestSignupEmailCodePath =
    '/xrpc/social.coves.actor.requestSignupEmailCode';
const _createAccountPath = '/xrpc/social.coves.actor.createAccount';

/// Client for the unauthenticated sign-up XRPC endpoints.
///
/// Request and response bodies carry the email, password, code and ticket,
/// so this client logs only method, path and status (debug builds).
class SignupApiService {
  SignupApiService({Dio? dio})
    : _dio =
          dio ?? createCovesDio(headers: {'Content-Type': 'application/json'}) {
    if (kDebugMode) {
      _dio.interceptors.add(_SignupLogInterceptor());
    }
  }

  final Dio _dio;

  /// Asks whether [handle] (the full handle, suffix included) is free.
  Future<HandleAvailabilityResult> checkHandleAvailability(String handle) {
    return _send('check handle availability', () async {
      final response = await _dio.get<Object?>(
        _checkHandleAvailabilityPath,
        queryParameters: {'handle': handle},
      );
      final data = _bodyMap(response.data);
      final available = data['available'];
      if (available is! bool) {
        throw _malformed();
      }
      return HandleAvailabilityResult(
        available: available,
        reason: _optionalString(data['reason']),
        message: _optionalString(data['message']),
      );
    });
  }

  /// Sends a sign-up code to [email]; returns the ticket createAccount spends.
  Future<SignupTicket> requestSignupEmailCode({
    required String email,
    required String turnstileToken,
  }) {
    return _send('request sign-up email code', () async {
      final response = await _dio.post<Object?>(
        _requestSignupEmailCodePath,
        data: {'email': email, 'turnstileToken': turnstileToken},
      );
      final data = _bodyMap(response.data);
      final ticket = data['signupTicket'];
      final verification = switch (data['verification']) {
        'codeSent' => SignupVerification.codeSent,
        'skipped' => SignupVerification.skipped,
        _ => null,
      };
      if (ticket is! String || ticket.isEmpty || verification == null) {
        throw _malformed();
      }
      return SignupTicket(value: ticket, verification: verification);
    });
  }

  /// Creates the account. [emailCode] is left out of the body when null
  /// (the backend skipped email verification).
  Future<CreatedAccount> createAccount({
    required String handle,
    required String email,
    required String password,
    required String acceptedTermsVersion,
    required String signupTicket,
    String? emailCode,
  }) {
    return _send('create account', () async {
      final response = await _dio.post<Object?>(
        _createAccountPath,
        data: {
          'handle': handle,
          'email': email,
          'password': password,
          'acceptedTermsVersion': acceptedTermsVersion,
          'signupTicket': signupTicket,
          'emailCode': ?emailCode,
        },
      );
      final data = _bodyMap(response.data);
      final did = data['did'];
      final createdHandle = data['handle'];
      if (did is! String ||
          did.isEmpty ||
          createdHandle is! String ||
          createdHandle.isEmpty) {
        throw _malformed();
      }
      return CreatedAccount(did: did, handle: createdHandle);
    });
  }

  /// Closes this client's [Dio]. The shared connection pools stay open.
  void dispose() => _dio.close();

  Future<T> _send<T>(String operation, Future<T> Function() request) async {
    try {
      return await request();
    } on DioException catch (error) {
      throw mapDioException(error, operation: operation);
    }
  }

  static Map<String, dynamic> _bodyMap(Object? data) {
    if (data is Map<String, dynamic>) {
      return data;
    }
    throw _malformed();
  }

  static String? _optionalString(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  static ApiException _malformed() =>
      ApiException('Unexpected response from server');
}

/// Logs method, path (without query) and status only.
class _SignupLogInterceptor extends Interceptor {
  static String _describe(RequestOptions options) =>
      '${options.method} ${options.path.split('?').first}';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    debugPrint(_describe(options));
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    debugPrint('${_describe(response.requestOptions)} ${response.statusCode}');
    handler.next(response);
  }

  @override
  void onError(DioException error, ErrorInterceptorHandler handler) {
    debugPrint(
      '${_describe(error.requestOptions)} '
      '${error.response?.statusCode ?? 'no status'}',
    );
    handler.next(error);
  }
}
