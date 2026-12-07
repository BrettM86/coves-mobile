import 'dart:async';
import 'dart:convert';

import 'package:coves_flutter/models/coves_session.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers/fake_web_auth_platform.dart';
import '../test_helpers/sign_in_exchange_harness.dart';

const _code = 'code-7f3a';
const _sealedToken = 'sealed-from-exchange';
const _legacyToken = 'legacy-url-token';

const _redeemed = aliceRedemption;

const _legacyTokenParameters = {
  'token': _legacyToken,
  'did': 'did:plc:alice',
  'session_id': 'sess-1',
  'handle': 'alice.test',
};

final _base64UrlUnpadded = RegExp(r'^[A-Za-z0-9_-]+$');
final _verifierAlphabet = RegExp(r'^[A-Za-z0-9._~-]{43}$');

Matcher _isRedeemedSession() => isA<CovesSession>()
    .having((s) => s.token, 'token', _sealedToken)
    .having((s) => s.did, 'did', 'did:plc:alice')
    .having((s) => s.sessionId, 'sessionId', 'sess-1')
    .having((s) => s.handle, 'handle', 'alice.test');

String _s256(String verifier) => base64Url
    .encode(sha256.convert(ascii.encode(verifier)).bytes)
    .replaceAll('=', '');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(CovesAuthService.resetInstance);

  // B1
  test('each authenticate() sends a fresh S256 challenge and state to '
      '/oauth/mobile/login', () async {
    final h = SignInExchangeHarness();
    final logins = <Uri>[];
    for (var i = 0; i < 2; i++) {
      final attempt = h.service.authenticate('alice.test');
      final cancelled = expectLater(
        attempt,
        throwsA(isA<SignInCancelledException>()),
      );
      logins.add(await h.loginUrl(i));
      h.browser.fail(PlatformException(code: 'CANCELED'));
      await cancelled;
    }

    for (final login in logins) {
      final query = login.queryParameters;
      expect(login.path, '/oauth/mobile/login');
      expect(query['code_challenge_method'], 'S256');
      expect(query['code_challenge'], hasLength(43));
      expect(query['code_challenge'], matches(_base64UrlUnpadded));
      expect(query['state'], hasLength(22));
      expect(query['state'], matches(_base64UrlUnpadded));
      expect(query['redirect_uri'], 'social.coves:/callback');
      expect(query['handle'], 'alice.test');
    }
    expect(
      logins[0].queryParameters['code_challenge'],
      isNot(logins[1].queryParameters['code_challenge']),
    );
    expect(
      logins[0].queryParameters['state'],
      isNot(logins[1].queryParameters['state']),
    );
  });

  // B2
  test('codeChallengeFor matches the RFC 7636 Appendix B vector', () {
    expect(
      CovesAuthService.codeChallengeFor(
        'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk',
      ),
      'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    );
  });

  // B3
  group('a callback without the app state is a state mismatch', () {
    final rows = <(String, Map<String, String> Function(String))>[
      ('code, no state', (_) => {'code': _code}),
      (
        'code, different state',
        (_) => {'code': _code, 'state': 'not-the-app-state'},
      ),
      ('error=access_denied, no state', (_) => {'error': 'access_denied'}),
      (
        'error=access_denied, different state',
        (_) => {'error': 'access_denied', 'state': 'not-the-app-state'},
      ),
      ('legacy token, no state', (_) => {..._legacyTokenParameters}),
      (
        'legacy token, different state',
        (_) => {..._legacyTokenParameters, 'state': 'not-the-app-state'},
      ),
    ];
    for (final (name, callback) in rows) {
      test(name, () async {
        final h = SignInExchangeHarness();

        final error = await h.signInWith(callback);

        expect(error, isA<SignInStateMismatchException>());
        expect(h.backend.requests, isEmpty, reason: 'backend not called');
        await h.expectNoSession();
      });
    }
  });

  // B4
  test('matching state with error=access_denied cancels before reading the '
      'code', () async {
    final h = SignInExchangeHarness();

    final error = await h.signInWith(
      (state) => {'state': state, 'error': 'access_denied', 'code': _code},
    );

    expect(error, isA<SignInCancelledException>());
    expect(h.backend.tokenPosts, isEmpty);
    await h.expectNoSession();
  });

  // B5
  test('matching state with a code redeems it once at /oauth/mobile/token '
      'and stores the returned session', () async {
    final h = SignInExchangeHarness();
    late String challenge;

    final error = await h.signInWith((state) {
      challenge =
          Uri.parse(h.browser.requests.last.url)
              .queryParameters['code_challenge'] ??
          '';
      return {'code': _code, 'state': state};
    });

    expect(h.backend.tokenPosts, hasLength(1));
    final post = h.backend.tokenPosts.single;
    expect(post.contentType, startsWith('application/json'));
    final body = jsonDecode(post.body) as Map<String, dynamic>;
    expect(body.keys, unorderedEquals(['code', 'code_verifier']));
    expect(body['code'], _code);
    final verifier = body['code_verifier'] as String;
    expect(verifier, matches(_verifierAlphabet));
    expect(_s256(verifier), challenge);

    expect(error, isNull);
    final stored = await h.stored();
    expect(stored, hasLength(1));
    expect(
      CovesSession.fromJsonString(stored.values.single),
      _isRedeemedSession(),
    );
    expect(h.service.session, _isRedeemedSession());
    expect(h.provider.session, _isRedeemedSession());
    expect(h.provider.isAuthenticated, isTrue);
  });

  // B5: the handle is optional; the spent code must not be discarded for it.
  group('a 200 without a handle stores the session with a null handle', () {
    final rows = <(String, Map<String, Object?>)>[
      ('empty handle', {...aliceRedemption, 'handle': ''}),
      ('missing handle', {...aliceRedemption}..remove('handle')),
    ];
    for (final (name, body) in rows) {
      test(name, () async {
        final h = SignInExchangeHarness()
          ..backend.answer = (_) => jsonAnswer(200, body);

        final error = await h.signInWith(
          (state) => {'code': _code, 'state': state},
        );

        expect(error, isNull);
        expect(h.backend.tokenPosts, hasLength(1));
        final withoutHandle = isA<CovesSession>()
            .having((s) => s.token, 'token', _sealedToken)
            .having((s) => s.did, 'did', 'did:plc:alice')
            .having((s) => s.sessionId, 'sessionId', 'sess-1')
            .having((s) => s.handle, 'handle', isNull);
        final stored = await h.stored();
        expect(stored, hasLength(1));
        expect(
          CovesSession.fromJsonString(stored.values.single),
          withoutHandle,
        );
        expect(h.service.session, withoutHandle);
        expect(h.provider.session, withoutHandle);
        expect(h.provider.isAuthenticated, isTrue);
      });
    }
  });

  test('a sign-in before initialize() fails with a typed exception before '
      'the browser opens', () async {
    final browser = installFakeWebAuthPlatform();
    final service = CovesAuthService(storage: const FlutterSecureStorage());

    Object? thrown;
    try {
      await service.signIn('alice.test');
    } on Exception catch (e) {
      thrown = e;
    }

    expect(thrown, isA<SignInRedemptionFailedException>());
    expect(browser.requests, isEmpty, reason: 'browser not opened');
    expect(service.session, isNull);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });

  // B6
  test('a token parameter beside the code is ignored', () async {
    final h = SignInExchangeHarness();

    final error = await h.signInWith(
      (state) => {..._legacyTokenParameters, 'code': _code, 'state': state},
    );

    expect(h.provider.session?.token, _sealedToken);
    expect(error, isNull);
    final stored = await h.stored();
    expect(stored.values.join(), isNot(contains(_legacyToken)));
    expect(h.service.session, _isRedeemedSession());
  });

  test('a token parameter without a code stores nothing and calls no '
      'backend', () async {
    final h = SignInExchangeHarness();

    final error = await h.signInWith(
      (state) => {..._legacyTokenParameters, 'state': state},
    );

    expect(error, isNotNull, reason: 'token-in-URL must not sign in');
    expect(error, isNot(isA<SignInCancelledException>()));
    expect(h.backend.requests, isEmpty);
    await h.expectNoSession();
  });

  // B7
  group('redemption failure', () {
    final rows = <(String, BackendAnswer, TypeMatcher<Object>)>[
      (
        '400 invalid_grant',
        (_) => jsonAnswer(400, {'error': 'invalid_grant'}),
        isA<SignInCodeRejectedException>(),
      ),
      (
        '400 invalid_request',
        (_) => jsonAnswer(400, {'error': 'invalid_request'}),
        isA<SignInCodeRejectedException>(),
      ),
      (
        '500 server_error',
        (_) => jsonAnswer(500, {'error': 'server_error'}),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        '503',
        (_) => textAnswer(503, 'Service Unavailable'),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        '429 from the limiter',
        (_) => textAnswer(429, 'Too Many Requests'),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        '413',
        (_) => jsonAnswer(413, {'error': 'invalid_request'}),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        '415',
        (_) => jsonAnswer(415, {'error': 'invalid_request'}),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        'connection error',
        (options) => throw DioException.connectionError(
          requestOptions: options,
          reason: 'Connection reset by peer',
        ),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        'receive timeout',
        (options) => throw DioException.receiveTimeout(
          timeout: const Duration(seconds: 30),
          requestOptions: options,
        ),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        'connection timeout',
        (options) => throw DioException.connectionTimeout(
          timeout: const Duration(seconds: 10),
          requestOptions: options,
        ),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        'send timeout',
        (options) => throw DioException.sendTimeout(
          timeout: const Duration(seconds: 10),
          requestOptions: options,
        ),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        '200 without sealed_token',
        (_) => jsonAnswer(200, {
          'did': 'did:plc:alice',
          'session_id': 'sess-1',
          'handle': 'alice.test',
        }),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        '200 with an empty did',
        (_) => jsonAnswer(200, {...aliceRedemption, 'did': ''}),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        '200 without did',
        (_) => jsonAnswer(200, {...aliceRedemption}..remove('did')),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        '200 with an empty session_id',
        (_) => jsonAnswer(200, {...aliceRedemption, 'session_id': ''}),
        isA<SignInRedemptionFailedException>(),
      ),
      (
        '200 without session_id',
        (_) => jsonAnswer(200, {...aliceRedemption}..remove('session_id')),
        isA<SignInRedemptionFailedException>(),
      ),
    ];
    for (final (name, answer, expected) in rows) {
      test('$name: one POST, typed exception, nothing stored', () async {
        final h = SignInExchangeHarness()..backend.answer = answer;

        final error = await h.signInWith(
          (state) => {'code': _code, 'state': state},
        );

        expect(error, expected);
        expect(h.backend.tokenPosts, hasLength(1), reason: 'no retry');
        await h.expectNoSession();
      });
    }
  });

  // B8
  group('verifier, code and state are never logged or persisted', () {
    final rows = <(String, BackendAnswer)>[
      ('successful redemption', (_) => jsonAnswer(200, _redeemed)),
      ('rejected code', (_) => jsonAnswer(400, {'error': 'invalid_grant'})),
    ];
    for (final (name, answer) in rows) {
      test(name, () async {
        final h = SignInExchangeHarness()..backend.answer = answer;
        final printed = <String>[];
        late String appState;

        await runZoned(
          () => h.signInWith((state) {
            appState = state;
            return {'code': _code, 'state': state};
          }),
          zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) => printed.add(line),
          ),
        );

        expect(
          printed.where((line) => line.contains(_code)),
          isEmpty,
          reason: 'code printed',
        );
        expect(h.backend.tokenPosts, hasLength(1));
        final body = jsonDecode(
          h.backend.tokenPosts.single.body,
        ) as Map<String, dynamic>;
        final verifier = body['code_verifier'] as String;
        for (final (label, value) in [
          ('state', appState),
          ('verifier', verifier),
          ('sealed token', _sealedToken),
        ]) {
          expect(
            printed.where((line) => line.contains(value)),
            isEmpty,
            reason: '$label printed',
          );
        }

        final secure = await h.stored();
        final prefs = await SharedPreferences.getInstance();
        final persisted = [
          ...secure.keys,
          ...secure.values,
          for (final key in prefs.getKeys()) ...[key, '${prefs.get(key)}'],
        ].join('\n');
        for (final (label, value) in [
          ('code', _code),
          ('state', appState),
          ('verifier', verifier),
        ]) {
          expect(persisted, isNot(contains(value)), reason: '$label stored');
        }
      });
    }
  });
}
