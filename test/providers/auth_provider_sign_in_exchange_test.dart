import 'dart:convert';

import 'package:coves_flutter/config/environment_config.dart';
import 'package:coves_flutter/models/coves_session.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers/sign_in_exchange_harness.dart';

const _code = 'code-b9-4e1f';
const _forgedState = 'forged-state-91c2';
const _forgedToken = 'forged-token-5d7e';
const _currentToken = 'current-sealed-b9';
const _attackerParameterName = 'evil_name';

const _currentSession = CovesSession(
  token: _currentToken,
  did: 'did:plc:alice',
  sessionId: 'current-session-b9',
  handle: 'alice.test',
);

/// One failure scenario: the callback the browser returns with, how the
/// token endpoint answers (echoing the request's code and verifier back),
/// and what signIn throws / reauthenticate returns.
typedef _Row = ({
  String name,
  Map<String, String> Function(String appState) callback,
  int tokenStatus,
  List<String> parameters,
  int otherParameterCount,
  TypeMatcher<Object> thrown,
  ReauthenticationResult result,
});

final _rows = <_Row>[
  (
    name: 'state mismatch (forged error with a token)',
    callback: (_) => {
      'error': 'access_denied',
      'state': _forgedState,
      'token': _forgedToken,
      _attackerParameterName: 'evil-value-3b1',
    },
    tokenStatus: 200,
    parameters: ['error', 'state', 'token'],
    otherParameterCount: 1,
    thrown: isA<SignInStateMismatchException>(),
    result: ReauthenticationResult.stateMismatch,
  ),
  (
    name: 'code rejected (400 invalid_grant)',
    callback: (appState) => {'code': _code, 'state': appState},
    tokenStatus: 400,
    parameters: ['code', 'state'],
    otherParameterCount: 0,
    thrown: isA<SignInCodeRejectedException>(),
    result: ReauthenticationResult.codeRejected,
  ),
  (
    name: 'redemption failed (500)',
    callback: (appState) => {
      'code': _code,
      'state': appState,
      _attackerParameterName: 'evil-value-3b1',
    },
    tokenStatus: 500,
    parameters: ['code', 'state'],
    otherParameterCount: 1,
    thrown: isA<SignInRedemptionFailedException>(),
    result: ReauthenticationResult.redemptionFailed,
  ),
];

/// Answers the token endpoint with [status], its body echoing the request's
/// code and verifier; `/api/me` (the restored-session probe) with 200.
BackendAnswer _echoingBackend(int status) => (options) {
  if (options.uri.path == mobileTokenPath) {
    final request = options.data is Map
        ? options.data as Map
        : jsonDecode('${options.data}') as Map;
    return jsonAnswer(status, {
      'error': status == 400 ? 'invalid_grant' : 'server_error',
      'error_description':
          'code ${request['code']} verifier ${request['code_verifier']}',
      if (status == 200) ...aliceRedemption,
    });
  }
  return jsonAnswer(200, {'did': 'did:plc:alice'});
};

/// Every value the callback, the redemption and the sessions carried.
List<String> _secretValues(
  SignInExchangeHarness h,
  Map<String, String> callback,
) {
  final verifiers = [
    for (final post in h.backend.tokenPosts)
      (jsonDecode(post.body) as Map<String, dynamic>)['code_verifier']
          as String,
  ];
  return [
    ...callback.values,
    ...verifiers,
    _code,
    _currentToken,
    aliceRedemption['sealed_token']!,
  ];
}

void _expectOneRedactedReport(
  List<SentryEvent> captured,
  List<String> parameters,
  int otherParameterCount,
  List<String> secrets,
) {
  expect(captured, hasLength(1), reason: 'one Sentry event');
  final event = captured.single;
  expect(event.contexts['sign_in_callback'], {
    'parameters': parameters,
    'other_parameter_count': otherParameterCount,
  });
  final serialized = jsonEncode(event.toJson());
  expect(
    serialized,
    isNot(contains(_attackerParameterName)),
    reason: 'an attacker-chosen parameter name is only counted',
  );
  for (final secret in secrets) {
    expect(
      serialized.contains(secret),
      isFalse,
      reason: 'the Sentry event carries a callback, verifier or token value',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<SentryEvent> captured;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    captured = <SentryEvent>[];
    await Sentry.init(
      (options) => options
        ..dsn = 'https://public@example.invalid/1'
        ..beforeSend = (event, hint) {
          captured.add(event);
          return null;
        },
    );
  });

  tearDown(() async {
    await Sentry.close();
    CovesAuthService.resetInstance();
  });

  group('AuthProvider.signIn reports the failure to Sentry by parameter '
      'names', () {
    for (final row in _rows) {
      test(row.name, () async {
        final h = SignInExchangeHarness()
          ..backend.answer = _echoingBackend(row.tokenStatus);
        late Map<String, String> callback;

        final error = await h.signInWith((appState) {
          return callback = row.callback(appState);
        });
        await pumpEventQueue();

        _expectOneRedactedReport(
          captured,
          row.parameters,
          row.otherParameterCount,
          _secretValues(h, callback),
        );
        expect(error, row.thrown);
      });
    }
  });

  group('AuthProvider.reauthenticate reports the failure to Sentry by '
      'parameter names and keeps the current session', () {
    for (final row in _rows) {
      test(row.name, () async {
        FlutterSecureStorage.setMockInitialValues({
          'coves_session_${EnvironmentConfig.current.environment.name}':
              _currentSession.toJsonString(),
        });
        final h = SignInExchangeHarness()
          ..backend.answer = _echoingBackend(row.tokenStatus);
        await h.provider.initialize();
        await pumpEventQueue();
        expect(h.provider.session?.token == _currentToken, isTrue);
        late Map<String, String> callback;

        final result = await h.reauthenticateWith((appState) {
          return callback = row.callback(appState);
        });
        await pumpEventQueue();

        _expectOneRedactedReport(
          captured,
          row.parameters,
          row.otherParameterCount,
          _secretValues(h, callback),
        );
        expect(result, row.result);
        expect(h.provider.session?.token == _currentToken, isTrue);
        expect(h.service.session?.token == _currentToken, isTrue);
        expect(h.provider.isAuthenticated, isTrue);
      });
    }
  });
}
