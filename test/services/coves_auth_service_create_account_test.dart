import 'package:coves_flutter/models/coves_session.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/fake_web_auth_platform.dart';

// CovesAuthService.createAccount opens the web sign-up page in the sign-in
// browser session and, when the page hands back a session, signs in with it.

const _storageKey = 'coves_session_test';
const _signupUrl =
    'https://coves.social/signup?mobile=1'
    '&redirect_uri=social.coves%3A%2Fcallback';
const _successCallback =
    'social.coves:/callback?token=abc123&did=did:plc:test123'
    '&session_id=sess456&handle=test.user';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeWebAuthPlatform browser;
  late CovesAuthService authService;
  const storage = FlutterSecureStorage();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    browser = installFakeWebAuthPlatform();
    authService = CovesAuthService.createTestInstance(
      dio: Dio(),
      storage: storage,
    );
  });

  test('given the sign-up page returns a session, when createAccount runs, '
      'then it opened the sign-up URL in the sign-in browser session and '
      'that session is current and stored', () async {
    final result = authService.createAccount();
    await pumpEventQueue();

    expect(browser.requests, hasLength(1));
    final request = browser.requests.single;
    expect(request.url, _signupUrl);
    expect(request.callbackUrlScheme, 'social.coves');
    expect(request.options['preferEphemeral'], isTrue);
    expect(request.options['timeout'], 300);

    browser.complete(_successCallback);
    final session = await result;

    expect(session.did, 'did:plc:test123');
    expect(session.token, 'abc123');
    expect(authService.isAuthenticated, isTrue);
    expect(authService.session?.did, 'did:plc:test123');
    final stored = await storage.read(key: _storageKey);
    expect(stored, isNotNull);
    expect(CovesSession.fromJsonString(stored!).did, 'did:plc:test123');
  });

  test('given the user closes the browser, when createAccount runs, then it '
      'throws SignInCancelledException and no session is current or '
      'stored', () async {
    final result = authService.createAccount();
    await pumpEventQueue();
    expect(browser.isOpen, isTrue);

    browser.fail(PlatformException(code: 'CANCELED'));

    await expectLater(result, throwsA(isA<SignInCancelledException>()));
    expect(authService.isAuthenticated, isFalse);
    expect(await storage.read(key: _storageKey), isNull);
  });

  test('given the browser never returns, when 300 seconds pass, then '
      'createAccount throws SignInCancelledException, ends the browser '
      'session, and a callback arriving afterwards signs nobody in', () {
    fakeAsync((async) {
      Object? error;
      var finished = false;
      authService.createAccount().then<void>(
        (_) {
          finished = true;
        },
        onError: (Object e) {
          error = e;
          finished = true;
        },
      );
      async.flushMicrotasks();
      expect(browser.isOpen, isTrue);

      async.elapse(const Duration(seconds: 299));
      expect(finished, isFalse, reason: 'still waiting at 299 seconds');

      async.elapse(const Duration(seconds: 1));
      expect(finished, isTrue, reason: 'gave up at 300 seconds');
      expect(error, isA<SignInCancelledException>());
      expect(browser.clearAllDanglingCallsCount, greaterThan(0));

      browser.complete(_successCallback);
      async.flushMicrotasks();

      expect(authService.isAuthenticated, isFalse);
      String? stored;
      storage.read(key: _storageKey).then((value) => stored = value);
      async.flushMicrotasks();
      expect(stored, isNull);
    });
  });

  test('given the browser never returns and the platform never answers the '
      'request to drop the pending call, when 300 seconds pass, then '
      'createAccount still throws SignInCancelledException', () {
    fakeAsync((async) {
      browser.clearAllDanglingCallsNeverCompletes = true;
      Object? error;
      var finished = false;
      authService.createAccount().then<void>(
        (_) {
          finished = true;
        },
        onError: (Object e) {
          error = e;
          finished = true;
        },
      );
      async.flushMicrotasks();
      expect(browser.isOpen, isTrue);

      async.elapse(const Duration(seconds: 300));

      expect(finished, isTrue, reason: 'gave up at 300 seconds');
      expect(error, isA<SignInCancelledException>());
      expect(authService.isAuthenticated, isFalse);
    });
  });
}
