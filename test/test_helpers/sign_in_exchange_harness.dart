import 'dart:async';
import 'dart:convert';

import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:coves_flutter/services/coves_http.dart';
import 'package:coves_flutter/services/retry_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_web_auth_platform.dart';

const mobileTokenPath = '/oauth/mobile/token';

/// The token endpoint's 200 body for Alice.
const aliceRedemption = {
  'sealed_token': 'sealed-from-exchange',
  'did': 'did:plc:alice',
  'session_id': 'sess-1',
  'handle': 'alice.test',
};

/// What the backend answers a request with; may throw a [DioException] to
/// stand for a transport failure.
typedef BackendAnswer = ResponseBody Function(RequestOptions options);

ResponseBody jsonAnswer(int status, Map<String, Object?> body) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

ResponseBody textAnswer(int status, String body) => ResponseBody.fromString(
  body,
  status,
  headers: {
    Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
  },
);

typedef SeenRequest = ({
  String method,
  String path,
  String? contentType,
  String body,
});

/// The backend at the HTTP boundary: records every request the auth Dio
/// sends, after its interceptors, and answers it with [answer].
class FakeAuthBackend implements HttpClientAdapter {
  final requests = <SeenRequest>[];
  BackendAnswer answer = (options) => jsonAnswer(200, aliceRedemption);

  List<SeenRequest> get tokenPosts => requests
      .where((r) => r.method == 'POST' && r.path == mobileTokenPath)
      .toList();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = requestStream == null
        ? <int>[]
        : await requestStream.expand((chunk) => chunk).toList();
    requests.add((
      method: options.method,
      path: options.uri.path,
      contentType: options.contentType,
      body: utf8.decode(bytes),
    ));
    return answer(options);
  }

  @override
  void close({bool force = false}) {}
}

/// The real [CovesAuthService] and [AuthProvider] over a production-shaped
/// auth Dio answered by [backend], with the sign-in browser faked by
/// [browser]. Construct inside a test: it registers a tear-down.
class SignInExchangeHarness {
  SignInExchangeHarness() {
    final dio = createCovesDio()..httpClientAdapter = backend;
    // Built as CovesAuthService.initialize() builds it, so the retry
    // interceptor sees every failure.
    dio.interceptors.add(
      RetryInterceptor(
        dio: dio,
        serviceName: 'CovesAuthService',
        initialDelay: const Duration(milliseconds: 1),
      ),
    );
    service = CovesAuthService.createTestInstance(dio: dio, storage: storage);
    provider = AuthProvider(authService: service);
  }

  final browser = installFakeWebAuthPlatform();
  final backend = FakeAuthBackend();
  final storage = const FlutterSecureStorage();
  late final CovesAuthService service;
  late final AuthProvider provider;

  /// Waits for the browser to open login URL number [index] (from 0).
  Future<Uri> loginUrl(int index) async {
    for (var i = 0; i < 200 && browser.requests.length <= index; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    if (browser.requests.length <= index) {
      fail('the sign-in browser was never opened');
    }
    return Uri.parse(browser.requests[index].url);
  }

  /// Starts [start], then returns the browser it opens to the callback whose
  /// query parameters [callback] builds from the login URL's `state`.
  Future<T> deliverCallback<T>(
    Future<T> Function() start,
    Map<String, String> Function(String appState) callback,
  ) => deliverCallbackUrl(
    start,
    (appState) => Uri(
      scheme: 'social.coves',
      path: '/callback',
      queryParameters: callback(appState),
    ).toString(),
  );

  /// [deliverCallback] for a raw callback URL, which may be malformed.
  Future<T> deliverCallbackUrl<T>(
    Future<T> Function() start,
    String Function(String appState) callbackUrl,
  ) async {
    final index = browser.requests.length;
    final outcome = start();
    final login = await loginUrl(index);
    final appState = login.queryParameters['state'] ?? '';
    browser.complete(callbackUrl(appState));
    return outcome;
  }

  /// Runs `CovesAuthService.authenticate('alice.test')` against the raw
  /// callback URL [callbackUrl] builds. Returns what it threw, or null.
  Future<Object?> authenticateWithUrl(
    String Function(String appState) callbackUrl,
  ) => deliverCallbackUrl(
    () => service
        .authenticate('alice.test')
        .then<Object?>((_) => null, onError: (Object error) => error),
    callbackUrl,
  );

  /// Runs `AuthProvider.signIn('alice.test')` against the callback [callback]
  /// builds. Returns what signIn threw, or null.
  Future<Object?> signInWith(
    Map<String, String> Function(String appState) callback,
  ) => deliverCallback(
    () => provider
        .signIn('alice.test')
        .then<Object?>((_) => null, onError: (Object error) => error),
    callback,
  );

  /// Runs `AuthProvider.reauthenticate()` against the callback [callback]
  /// builds.
  Future<ReauthenticationResult> reauthenticateWith(
    Map<String, String> Function(String appState) callback,
  ) => deliverCallback(provider.reauthenticate, callback);

  Future<Map<String, String>> stored() => storage.readAll();

  Future<void> expectNoSession() async {
    expect(await stored(), isEmpty, reason: 'no session may be stored');
    expect(service.session, isNull);
    expect(provider.isAuthenticated, isFalse);
    expect(provider.session, isNull);
  }
}
