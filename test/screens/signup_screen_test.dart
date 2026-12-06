import 'dart:async';
import 'dart:convert';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/screens/auth/signup_screen.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:coves_flutter/services/signup_api_service.dart';
import 'package:coves_flutter/widgets/turnstile_challenge.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/mock_url_launcher_platform.dart';
import '../test_helpers/pump_helpers.dart';

// SignupScreen wiring: the real SignupController over a real
// SignupApiService whose Dio is answered by a DioAdapter, a fake Turnstile
// widget, and an AuthProvider that records sign-ins. The controller's rules
// (error table, availability, ticket reuse) are unit-tested in
// test/providers/signup_controller_test.dart; these cases check that each
// surface is wired to them once.

const _checkPath = '/xrpc/social.coves.actor.checkHandleAvailability';
const _requestCodePath = '/xrpc/social.coves.actor.requestSignupEmailCode';
const _createPath = '/xrpc/social.coves.actor.createAccount';

const _username = 'alice';
const _handle = 'alice.coves.social';
const _password = 'correct-horse-9';
const _email = 'alice@example.test';
const _code = '123456';

/// AuthProvider that records each sign-in and throws the queued [failures]
/// in order before succeeding.
class _RecordingAuthProvider extends FakeAuthProvider {
  final List<String> signIns = [];
  final List<Exception> failures = [];

  @override
  Future<void> signIn(String handle) async {
    signIns.add(handle);
    if (failures.isNotEmpty) {
      throw failures.removeAt(0);
    }
  }
}

/// Turnstile stand-in: each widget instance renders 'Solve' (a fresh token
/// per press: tok-1, tok-2, …), 'Fail' and 'Expire'. [instances] counts the
/// widget states created, so a test can see the screen rebuild the
/// challenge. [solveInBrowser] runs [browserSolve] (returns null, the sheet
/// closed, when unset) and counts the calls in [browserSolves];
/// [holdBrowserSolve] keeps each solve open until the test completes it.
class _FakeTurnstile implements TurnstileChallenge {
  int instances = 0;
  int _tokens = 0;
  int browserSolves = 0;
  Future<String?> Function()? browserSolve;

  /// Makes the next browser solves stay open until the returned completer
  /// is completed (a token or null) or completed with an error.
  Completer<String?> holdBrowserSolve() {
    final pending = Completer<String?>();
    browserSolve = () => pending.future;
    return pending;
  }

  String _nextToken() => 'tok-${++_tokens}';

  @override
  Widget build({
    Key? key,
    required ValueChanged<String> onToken,
    required VoidCallback onError,
    required VoidCallback onExpired,
  }) {
    return _FakeTurnstileWidget(
      key: key,
      owner: this,
      onToken: onToken,
      onError: onError,
      onExpired: onExpired,
    );
  }

  @override
  Future<String?> solveInBrowser() async {
    browserSolves++;
    final solve = browserSolve;
    return solve == null ? null : solve();
  }
}

class _FakeTurnstileWidget extends StatefulWidget {
  const _FakeTurnstileWidget({
    super.key,
    required this.owner,
    required this.onToken,
    required this.onError,
    required this.onExpired,
  });

  final _FakeTurnstile owner;
  final ValueChanged<String> onToken;
  final VoidCallback onError;
  final VoidCallback onExpired;

  @override
  State<_FakeTurnstileWidget> createState() => _FakeTurnstileWidgetState();
}

class _FakeTurnstileWidgetState extends State<_FakeTurnstileWidget> {
  @override
  void initState() {
    super.initState();
    widget.owner.instances++;
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          onPressed: () => widget.onToken(widget.owner._nextToken()),
          child: const Text('Solve'),
        ),
        TextButton(onPressed: widget.onError, child: const Text('Fail')),
        TextButton(onPressed: widget.onExpired, child: const Text('Expire')),
      ],
    );
  }
}

/// The JSON body a request carried, whether Dio got a Map or a string.
Object? _bodyOf(RequestOptions options) {
  final data = options.data;
  return data is String ? jsonDecode(data) : data;
}

/// A GoRouter whose '/' pushes '/signup' and records the result it pops
/// with; '/feed' and '/login' are placeholders.
class _SignupHarness {
  _SignupHarness() {
    dio = Dio(BaseOptions(baseUrl: 'https://api.test.coves.social'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add([
            options.method,
            options.path,
            if (options.method == 'GET')
              options.queryParameters
            else
              _bodyOf(options),
          ]);
          handler.next(options);
        },
      ),
    );
    adapter = DioAdapter(dio: dio);
    api = SignupApiService(dio: dio);
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  results.add(await context.push<SignupResult>('/signup'));
                },
                child: const Text('Open sign-up'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/signup',
          builder: (context, state) => SignupScreen(
            turnstile: turnstile,
            api: api,
            now: () => currentTime,
            savePassword: () {
              savePasswordCalls++;
              return savePasswordDone?.future ?? Future<void>.value();
            },
          ),
        ),
        GoRoute(
          path: '/feed',
          builder: (context, state) => const Scaffold(body: Text('feed')),
        ),
        GoRoute(
          path: '/login',
          builder: (context, state) => const Scaffold(body: Text('login')),
        ),
      ],
    );
    answerAvailable(_username);
  }

  late final Dio dio;
  late final DioAdapter adapter;
  late final SignupApiService api;
  late final GoRouter router;
  final auth = _RecordingAuthProvider();
  final turnstile = _FakeTurnstile();
  DateTime currentTime = DateTime(2026, 12, 5, 12);
  final results = <SignupResult?>[];
  final requests = <List<Object?>>[];

  /// How often the screen offered the credentials to the password manager.
  int savePasswordCalls = 0;

  /// Holds that offer open until completed; null finishes it at once.
  Completer<void>? savePasswordDone;

  void answerAvailable(String username) {
    adapter.onGet(
      _checkPath,
      (server) => server.reply(200, {'available': true}),
      queryParameters: {'handle': '$username.coves.social'},
    );
  }

  void answerCodeRequest({String ticket = 'TICKET-1'}) {
    adapter.onPost(
      _requestCodePath,
      (server) => server.reply(200, {
        'signupTicket': ticket,
        'verification': 'codeSent',
      }),
      data: Matchers.any,
    );
  }

  void answerCodeRequestError(int status, Map<String, Object?> body) {
    adapter.onPost(
      _requestCodePath,
      (server) => server.reply(status, body),
      data: Matchers.any,
    );
  }

  void answerCreate(int status, Map<String, Object?> body, {Duration? delay}) {
    adapter.onPost(
      _createPath,
      (server) => server.reply(status, body, delay: delay),
      data: Matchers.any,
    );
  }

  /// Requests to [path], in order.
  List<Object?> bodiesTo(String path) => [
    for (final [_, requestPath, body] in requests)
      if (requestPath == path) body,
  ];

  void disposeOnTearDown() {
    addTearDown(() {
      router.dispose();
      auth.dispose();
    });
  }

  /// Pumps the app and opens the sign-up screen from '/'.
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
    await tester.tap(find.text('Open sign-up'));
    await pumpFrames(tester);
    expect(find.byType(SignupScreen), findsOneWidget);
    expect(find.text('Step 1 of 3'), findsOneWidget);
  }
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// The TextField at or under the widget keyed [key].
TextField _textFieldOf(WidgetTester tester, String key) {
  return tester.widget<TextField>(
    find.descendant(
      of: _key(key),
      matching: find.byType(TextField),
      matchRoot: true,
    ),
  );
}

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await pumpFrames(tester);
}

/// Expects the text-field semantics node inside [field] to be named by
/// [label]; a hint may follow on later lines.
void _expectNamedField(WidgetTester tester, Finder field, String label) {
  final node = tester.getSemantics(
    find.descendant(of: field, matching: find.byType(EditableText)),
  );
  expect(node, isSemantics(isTextField: true), reason: label);
  expect(node.label.split('\n').first, label);
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(_key(key));
  await tester.enterText(_key(key), text);
  await tester.pump();
}

/// Taps Solve on the Turnstile of the visible card.
Future<void> _solve(WidgetTester tester) async {
  final solve = find.text('Solve');
  expect(solve, findsOneWidget, reason: 'one Turnstile on the visible card');
  await _tap(tester, solve);
}

void _expectEnabled(
  WidgetTester tester,
  String key,
  bool enabled, {
  required String reason,
}) {
  expect(_key(key), findsOneWidget, reason: reason);
  expect(
    tester.getSemantics(_key(key)),
    isSemantics(hasEnabledState: true, isEnabled: enabled),
    reason: reason,
  );
}

/// Fills card 1 and waits out the availability debounce.
Future<void> _fillAccount(WidgetTester tester) async {
  await _enter(tester, 'signup-username', _username);
  await tester.pump(const Duration(milliseconds: 450));
  await pumpFrames(tester);
  await _enter(tester, 'signup-password', _password);
}

Future<void> _toEmailCard(WidgetTester tester) async {
  await _fillAccount(tester);
  await _tap(tester, _key('signup-account-continue'));
  expect(find.text('Step 2 of 3'), findsOneWidget);
}

Future<void> _fillEmailCard(WidgetTester tester) async {
  await _enter(tester, 'signup-email', _email);
  await _solve(tester);
}

Future<void> _toCodeCard(WidgetTester tester, _SignupHarness harness) async {
  harness.answerCodeRequest();
  await _toEmailCard(tester);
  await _fillEmailCard(tester);
  await _tap(tester, _key('signup-email-continue'));
  expect(find.text('Step 3 of 3'), findsOneWidget);
}

/// Fills the email card and makes its Turnstile report a load error, so the
/// unavailable card with Retry and Verify in browser shows.
Future<void> _toUnavailableEmailCard(WidgetTester tester) async {
  await _toEmailCard(tester);
  await _enter(tester, 'signup-email', _email);
  await _tap(tester, find.text('Fail'));
  expect(_key('signup-captcha-unavailable'), findsOneWidget);
}

/// Taps [key] once and lets a frame pass without settling, for a control
/// that may be disabled.
Future<void> _tapOnce(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key), warnIfMissed: false);
  await tester.pump();
}

/// The one visible alert, which must contain [text].
void _expectAlert(String text) {
  expect(_key('signup-alert'), findsOneWidget);
  expect(
    find.descendant(
      of: _key('signup-alert'),
      matching: find.textContaining(text),
    ),
    findsOneWidget,
  );
}

void main() {
  testWidgets('B8 the happy path creates the account, signs in as the new '
      'handle and pops signedIn', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCreate(200, {'did': 'did:plc:alice', 'handle': _handle});
    await harness.open(tester);

    await _fillAccount(tester);
    expect(find.text('Handle'), findsOneWidget);
    expect(find.text('Username'), findsNothing);
    expect(_textFieldOf(tester, 'signup-username').controller!.text, _handle);
    expect(_key('signup-availability-mark-available'), findsOneWidget);
    await _tap(tester, _key('signup-account-continue'));
    expect(find.text('Step 2 of 3'), findsOneWidget);

    harness.answerCodeRequest();
    await _fillEmailCard(tester);
    await _tap(tester, _key('signup-email-continue'));
    expect(find.text('Step 3 of 3'), findsOneWidget);
    expect(
      find.text('Enter the 6-digit code sent to alice@example.test.'),
      findsOneWidget,
    );

    await _enter(tester, 'signup-code', _code);
    await _tap(tester, _key('signup-code-submit'));

    expect(harness.requests, [
      [
        'GET',
        _checkPath,
        {'handle': _handle},
      ],
      [
        'POST',
        _requestCodePath,
        {'email': _email, 'turnstileToken': 'tok-1'},
      ],
      [
        'POST',
        _createPath,
        {
          'handle': _handle,
          'email': _email,
          'password': _password,
          'acceptedTermsVersion': '2026-11-14',
          'signupTicket': 'TICKET-1',
          'emailCode': _code,
        },
      ],
    ]);
    expect(harness.auth.signIns, [_handle]);
    expect(harness.results, [SignupResult.signedIn]);
    expect(find.byType(SignupScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an edit that lands inside the handle suffix never doubles '
      'the suffix', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _enter(tester, 'signup-username', 'alice');
    final username = _textFieldOf(tester, 'signup-username').controller!;
    expect(username.text, 'alice.coves.social');

    // Forward-delete at the end of the local part removes the suffix's dot.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'alicecoves.social',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await tester.pump();
    expect(username.text, 'alice.coves.social');

    // A character the keyboard put after the suffix joins the local part.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'alice.coves.socialx',
        selection: TextSelection.collapsed(offset: 19),
      ),
    );
    await tester.pump();
    expect(username.text, 'alicex.coves.social');

    // Replacing the whole handle keeps every typed character, even ones
    // that match the end of the suffix.
    for (final replacement in ['michael', 'social']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: replacement,
          selection: TextSelection.collapsed(offset: replacement.length),
        ),
      );
      await tester.pump();
      expect(username.text, '$replacement.coves.social');
    }
  });

  testWidgets('every sign-up field is announced by its visible label', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final semantics = tester.ensureSemantics();
    try {
      final harness = _SignupHarness()
        ..disposeOnTearDown()
        ..answerCreate(200, {'did': 'did:plc:alice', 'handle': _handle});
      await harness.open(tester);

      for (final (key, label) in [
        ('signup-username', 'Handle'),
        ('signup-password', 'Password'),
      ]) {
        _expectNamedField(tester, _key(key), label);
      }

      await _toEmailCard(tester);
      _expectNamedField(tester, _key('signup-email'), 'Email');
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('B9 account Continue waits for a username and an 8-character '
      'password', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);

    _expectEnabled(
      tester,
      'signup-account-continue',
      false,
      reason: 'empty form',
    );
    await _enter(tester, 'signup-username', _username);
    await tester.pump(const Duration(milliseconds: 450));
    await pumpFrames(tester);
    await _enter(tester, 'signup-password', '1234567');
    _expectEnabled(
      tester,
      'signup-account-continue',
      false,
      reason: '7-character password',
    );
    await _enter(tester, 'signup-password', '12345678');
    _expectEnabled(
      tester,
      'signup-account-continue',
      true,
      reason: 'username and 8-character password',
    );
  });

  testWidgets('B9 email Continue needs a valid-looking email and a '
      'Turnstile token', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _toEmailCard(tester);

    await _enter(tester, 'signup-email', _email);
    _expectEnabled(
      tester,
      'signup-email-continue',
      false,
      reason: 'no Turnstile token yet',
    );
    await _solve(tester);
    _expectEnabled(
      tester,
      'signup-email-continue',
      true,
      reason: 'valid email and token',
    );
    await _enter(tester, 'signup-email', 'not-an-email');
    _expectEnabled(
      tester,
      'signup-email-continue',
      false,
      reason: 'invalid email format',
    );
    await _enter(tester, 'signup-email', '');
    _expectEnabled(
      tester,
      'signup-email-continue',
      false,
      reason: 'email empty',
    );
    expect(harness.bodiesTo(_requestCodePath), isEmpty);
  });

  testWidgets('B9+ Create account waits for 6 code characters and Resend '
      'waits for its Turnstile token and the 60s cooldown', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _toCodeCard(tester, harness);

    await _enter(tester, 'signup-code', '12345');
    _expectEnabled(
      tester,
      'signup-code-submit',
      false,
      reason: '5-character code',
    );
    await _enter(tester, 'signup-code', _code);
    _expectEnabled(
      tester,
      'signup-code-submit',
      true,
      reason: '6-character code',
    );

    await _tap(tester, _key('signup-resend-help'));
    _expectEnabled(
      tester,
      'signup-resend',
      false,
      reason: 'the card-3 Turnstile has not given a token and cooldown active',
    );
    await _solve(tester);
    _expectEnabled(
      tester,
      'signup-resend',
      false,
      reason: '60-second cooldown is still running',
    );
    expect(find.text('Resend in 1:00'), findsOneWidget);
    harness.currentTime = harness.currentTime.add(const Duration(seconds: 61));
    await tester.pump(const Duration(seconds: 1));
    await pumpFrames(tester);
    _expectEnabled(
      tester,
      'signup-resend',
      true,
      reason: 'cooldown finished and card-3 Turnstile gave a token',
    );
    expect(find.text('Resend code'), findsOneWidget);
  });

  testWidgets('collapsing Didn\'t get a code? drops the solved token, so '
      'reopening needs a fresh check before Resend enables', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    harness.currentTime = harness.currentTime.add(const Duration(seconds: 61));

    await _tap(tester, _key('signup-resend-help'));
    await _solve(tester);
    await tester.pump(const Duration(seconds: 1));
    await pumpFrames(tester);
    _expectEnabled(tester, 'signup-resend', true, reason: 'solved');

    await _tap(tester, _key('signup-resend-help'));
    await _tap(tester, _key('signup-resend-help'));
    _expectEnabled(
      tester,
      'signup-resend',
      false,
      reason:
          'the collapsed check could not report expiry, so its token '
          'is gone',
    );
  });

  testWidgets('B9+ field configuration: username without autocorrect or '
      'capitals, password obscured, code numeric with one-time-code '
      'autofill', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);

    final username = _textFieldOf(tester, 'signup-username');
    expect(username.autocorrect, isFalse);
    expect(username.textCapitalization, TextCapitalization.none);
    expect(
      username.autofillHints,
      containsAll([AutofillHints.newUsername, AutofillHints.username]),
    );
    expect(username.decoration?.hintText, '.coves.social');

    // Entering a local username stores the full handle in the field for
    // password managers, keeps selection before the suffix, avoids doubling a
    // pasted full handle, and clears back to empty when deleted.
    await _enter(tester, 'signup-username', 'alice');
    expect(username.controller!.text, 'alice.coves.social');
    expect(username.controller!.selection.extentOffset, 5);

    await _enter(tester, 'signup-username', 'alice.coves.social');
    expect(username.controller!.text, 'alice.coves.social');
    expect(username.controller!.selection.extentOffset, 5);

    await _enter(tester, 'signup-username', '');
    expect(username.controller!.text, isEmpty);

    // Card 1 credentials live in their own AutofillGroup so offscreen email
    // and OTP fields do not pollute Step 1's autofill classification, and
    // Step 2 triggers its own autofill request for email.
    final accountGroup = find.ancestor(
      of: _key('signup-username'),
      matching: find.byType(AutofillGroup),
    );
    final passwordGroup = find.ancestor(
      of: _key('signup-password'),
      matching: find.byType(AutofillGroup),
    );
    final emailGroup = find.ancestor(
      of: _key('signup-email'),
      matching: find.byType(AutofillGroup),
    );
    expect(accountGroup, findsOneWidget);
    expect(
      tester.widget<AutofillGroup>(accountGroup),
      same(tester.widget<AutofillGroup>(passwordGroup)),
    );
    expect(emailGroup, findsNothing);

    final password = _textFieldOf(tester, 'signup-password');
    expect(password.obscureText, isTrue);
    expect(password.keyboardType, TextInputType.visiblePassword);
    expect(
      password.autofillHints,
      containsAll([AutofillHints.newPassword, AutofillHints.password]),
    );
    await _tap(tester, _key('signup-password-toggle'));
    expect(_textFieldOf(tester, 'signup-password').obscureText, isFalse);
    await _tap(tester, _key('signup-password-toggle'));
    expect(_textFieldOf(tester, 'signup-password').obscureText, isTrue);

    await _toCodeCard(tester, harness);
    final code = _textFieldOf(tester, 'signup-code');
    expect(code.keyboardType, TextInputType.number);
    expect(code.maxLength, 6);
    expect(code.autofillHints, contains(AutofillHints.oneTimeCode));
  });

  testWidgets('B10 HandleNotAvailable from the code card shows the alert on '
      'the account card', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCreate(400, {
        'error': 'HandleNotAvailable',
        'message': 'handle is not available',
      });
    await harness.open(tester);
    await _toCodeCard(tester, harness);

    await _enter(tester, 'signup-code', _code);
    await _tap(tester, _key('signup-code-submit'));

    expect(find.text('Step 1 of 3'), findsOneWidget);
    _expectAlert('That handle is already taken. Choose another username.');
    expect(harness.auth.signIns, isEmpty);
  });

  testWidgets('B10 EmailAlreadyRegistered alert: Log in pops logIn', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCreate(400, {
        'error': 'EmailAlreadyRegistered',
        'message': 'email already registered',
      });
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    await _enter(tester, 'signup-code', _code);
    await _tap(tester, _key('signup-code-submit'));
    _expectAlert('An account already uses this email.');

    await _tap(tester, _key('signup-alert-log-in'));

    expect(harness.results, [SignupResult.logIn]);
    expect(find.byType(SignupScreen), findsNothing);
    expect(harness.auth.signIns, isEmpty);
  });

  testWidgets('B8b the sign-in browser waits until the password manager\'s '
      'save offer is done, so it does not cover and drop it', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCreate(200, {'did': 'did:plc:alice', 'handle': _handle})
      ..savePasswordDone = Completer<void>();
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    await _enter(tester, 'signup-code', _code);
    expect(harness.savePasswordCalls, 0, reason: 'no account exists yet');

    await _tap(tester, _key('signup-code-submit'));

    expect(harness.savePasswordCalls, 1);
    expect(harness.auth.signIns, isEmpty);
    expect(find.byType(SignupScreen), findsOneWidget);

    harness.savePasswordDone!.complete();
    await pumpFrames(tester);

    expect(harness.auth.signIns, [_handle]);
    expect(harness.savePasswordCalls, 1);
    expect(harness.results, [SignupResult.signedIn]);
  });

  testWidgets('B10 a failed sign-in after the account exists shows the '
      'setup-incomplete alert, and its Log in retries the sign-in for the '
      'same handle', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCreate(200, {'did': 'did:plc:alice', 'handle': _handle});
    harness.auth.failures.add(const SignInCancelledException());
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    await _enter(tester, 'signup-code', _code);
    await _tap(tester, _key('signup-code-submit'));

    expect(harness.auth.signIns, [_handle]);
    _expectAlert(
      'Your account was created, but signing in didn’t finish. '
      'Log in to continue.',
    );
    expect(find.byType(SignupScreen), findsOneWidget);

    await _tap(tester, _key('signup-alert-log-in'));

    expect(harness.auth.signIns, [_handle, _handle]);
    expect(harness.savePasswordCalls, 1);
    expect(harness.bodiesTo(_createPath), hasLength(1));
    expect(harness.results, [SignupResult.signedIn]);
    expect(find.byType(SignupScreen), findsNothing);
  });

  testWidgets('B11 a Turnstile load error shows the unavailable message; '
      'Retry builds a new challenge and hides it', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _toEmailCard(tester);
    final instancesBefore = harness.turnstile.instances;

    await _tap(tester, find.text('Fail'));

    expect(_key('signup-captcha-unavailable'), findsOneWidget);
    expect(
      find.text(
        'The verification check couldn’t load. Check your connection and '
        'try again.',
      ),
      findsOneWidget,
    );

    await _tap(tester, _key('signup-captcha-retry'));

    expect(_key('signup-captcha-unavailable'), findsNothing);
    expect(harness.turnstile.instances, instancesBefore + 1);
    expect(find.text('Solve'), findsOneWidget);
  });

  testWidgets('B11 a token is used once: after the code request, Change '
      'email returns to a card that needs a new token', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    expect(harness.bodiesTo(_requestCodePath), [
      {'email': _email, 'turnstileToken': 'tok-1'},
    ]);

    await _tap(tester, _key('signup-change-email'));

    expect(find.text('Step 2 of 3'), findsOneWidget);
    _expectEnabled(
      tester,
      'signup-email-continue',
      false,
      reason: 'the spent token must not be offered again',
    );
    await _solve(tester);
    _expectEnabled(
      tester,
      'signup-email-continue',
      true,
      reason: 'a new token from the rebuilt challenge',
    );
  });

  testWidgets('B12 the guidelines and privacy links open the web pages in the '
      'in-app browser view', (tester) async {
    _usePhoneViewport(tester);
    final launcher = MockUrlLauncherPlatform();
    final previousLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);

    final modes = <PreferredLaunchMode?>[];
    await _tap(tester, _key('signup-guidelines-link'));
    modes.add(launcher.lastLaunchMode);
    await _tap(tester, _key('signup-privacy-link'));
    modes.add(launcher.lastLaunchMode);

    expect(launcher.launchedUrls, [
      'https://coves.social/community-guidelines',
      'https://coves.social/privacy',
    ]);
    expect(modes, [
      PreferredLaunchMode.inAppBrowserView,
      PreferredLaunchMode.inAppBrowserView,
    ]);
  });

  testWidgets('B12 system back on the email card returns to the account card '
      'without leaving the screen', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _toEmailCard(tester);

    await tester.binding.handlePopRoute();
    await pumpFrames(tester);

    expect(find.byType(SignupScreen), findsOneWidget);
    expect(find.text('Step 1 of 3'), findsOneWidget);
    expect(harness.results, isEmpty);
  });

  testWidgets('F4 the agreement line on card 1 keeps the two links separate', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);

    expect(_key('signup-agreement'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Community Guidelines')),
      isSemantics(label: 'Community Guidelines', isLink: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Privacy Policy')),
      isSemantics(label: 'Privacy Policy', isLink: true),
    );
  });

  testWidgets('F5 the code field keeps digits only', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _toCodeCard(tester, harness);

    await _enter(tester, 'signup-code', '12 3-4a56');

    expect(_textFieldOf(tester, 'signup-code').controller!.text, '123456');
  });

  testWidgets('F10 while a request is in flight the screen cannot be left: '
      'system back does nothing', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCreate(200, {
        'did': 'did:plc:alice',
        'handle': _handle,
      }, delay: const Duration(seconds: 5));
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    await _enter(tester, 'signup-code', _code);
    await tester.ensureVisible(_key('signup-code-submit'));
    await tester.pump();
    await tester.tap(_key('signup-code-submit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(SignupScreen), findsOneWidget);
    expect(harness.results, isEmpty);

    await tester.pump(const Duration(seconds: 5));
    await pumpFrames(tester);
  });

  testWidgets('F11 a jump from the code card to the account card does not '
      'slide the email card across the visible area', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCreate(400, {
        'error': 'HandleNotAvailable',
        'message': 'handle is not available',
      });
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    await _enter(tester, 'signup-code', _code);
    await tester.ensureVisible(_key('signup-code-submit'));
    await tester.pump();

    await tester.tap(_key('signup-code-submit'));
    for (
      var i = 0;
      i < 30 && find.text('Step 1 of 3').evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(find.text('Step 1 of 3'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 150));

    // The visible area: the nearest clip shared by the account and email
    // cards.
    final emailClips = find
        .ancestor(of: _key('signup-email'), matching: find.byType(ClipRect))
        .evaluate()
        .toList();
    final sharedClip = find
        .ancestor(of: _key('signup-username'), matching: find.byType(ClipRect))
        .evaluate()
        .firstWhere(emailClips.contains);
    final visible = tester.getRect(
      find.byElementPredicate((element) => element == sharedClip),
    );
    final emailCard = tester.getRect(_key('signup-email'));
    final overlaps =
        emailCard.right > visible.left && emailCard.left < visible.right;

    expect(
      overlaps,
      isFalse,
      reason:
          'email card at $emailCard must stay outside the visible $visible '
          'halfway through the jump',
    );
    await pumpFrames(tester);
  });

  testWidgets('T1 a code request refused with InvalidCaptcha spends the token: '
      'Continue waits for a new Solve on a new challenge', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCodeRequestError(403, {
        'error': 'InvalidCaptcha',
        'message': 'captcha failed',
      });
    await harness.open(tester);
    await _toEmailCard(tester);
    await _fillEmailCard(tester);
    final instancesBefore = harness.turnstile.instances;

    await _tap(tester, _key('signup-email-continue'));

    expect(find.text('Step 2 of 3'), findsOneWidget);
    _expectAlert('The verification check failed. Try again.');
    expect(harness.turnstile.instances, instancesBefore + 1);
    _expectEnabled(
      tester,
      'signup-email-continue',
      false,
      reason: 'the token was spent on the refused request',
    );
    await _solve(tester);
    _expectEnabled(
      tester,
      'signup-email-continue',
      true,
      reason: 'a new token from the new challenge',
    );
  });

  testWidgets('T2 Change email clears the code field', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    await _enter(tester, 'signup-code', _code);

    await _tap(tester, _key('signup-change-email'));

    expect(find.text('Step 2 of 3'), findsOneWidget);
    expect(_textFieldOf(tester, 'signup-code').controller!.text, '');
  });

  testWidgets('T3 WeakPassword with a server message shows the friendly copy '
      'and the message in the account card alert', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCreate(400, {'error': 'WeakPassword', 'message': 'Too short.'});
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    await _enter(tester, 'signup-code', _code);

    await _tap(tester, _key('signup-code-submit'));

    expect(find.text('Step 1 of 3'), findsOneWidget);
    _expectAlert('Choose a stronger password.');
    _expectAlert('Too short.');
  });

  testWidgets('AP1 an expired token disables email Continue until a new '
      'token arrives', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);
    await _toEmailCard(tester);
    await _fillEmailCard(tester);
    _expectEnabled(
      tester,
      'signup-email-continue',
      true,
      reason: 'email, terms and token',
    );

    await _tap(tester, find.text('Expire'));

    _expectEnabled(
      tester,
      'signup-email-continue',
      false,
      reason: 'the expired token must be dropped',
    );
    await _solve(tester);
    _expectEnabled(
      tester,
      'signup-email-continue',
      true,
      reason: 'a new token after the expiry',
    );
  });

  testWidgets('AP2 Verify in browser: a browser token enables Continue and '
      'is sent with the code request', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCodeRequest();
    harness.turnstile.browserSolve = () async => 'browser-token';
    await harness.open(tester);
    await _toEmailCard(tester);
    await _enter(tester, 'signup-email', _email);
    await _tap(tester, find.text('Fail'));
    expect(_key('signup-captcha-browser'), findsOneWidget);

    await _tap(tester, _key('signup-captcha-browser'));

    expect(harness.turnstile.browserSolves, 1);
    _expectEnabled(
      tester,
      'signup-email-continue',
      true,
      reason: 'the browser token is held like a WebView token',
    );
    await _tap(tester, _key('signup-email-continue'));
    expect(find.text('Step 3 of 3'), findsOneWidget);
    expect(harness.bodiesTo(_requestCodePath), [
      {'email': _email, 'turnstileToken': 'browser-token'},
    ]);
  });

  testWidgets('AP2 Verify in browser closed without a token leaves Continue '
      'disabled', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    harness.turnstile.browserSolve = () async => null;
    await harness.open(tester);
    await _toEmailCard(tester);
    await _enter(tester, 'signup-email', _email);
    await _tap(tester, find.text('Fail'));

    await _tap(tester, _key('signup-captcha-browser'));

    expect(harness.turnstile.browserSolves, 1);
    expect(_key('signup-captcha-unavailable'), findsOneWidget);
    _expectEnabled(
      tester,
      'signup-email-continue',
      false,
      reason: 'the browser sheet was closed without a token',
    );
  });

  testWidgets('AP2 Verify in browser failing shows a SnackBar and keeps the '
      'unavailable card', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    harness.turnstile.browserSolve = () async =>
        throw Exception('browser unavailable');
    await harness.open(tester);
    await _toEmailCard(tester);
    await _enter(tester, 'signup-email', _email);
    await _tap(tester, find.text('Fail'));

    await _tap(tester, _key('signup-captcha-browser'));

    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(
          'The verification check couldn’t be completed. Try again.',
        ),
      ),
      findsOneWidget,
    );
    expect(_key('signup-captcha-unavailable'), findsOneWidget);
    _expectEnabled(
      tester,
      'signup-email-continue',
      false,
      reason: 'no token from the failed browser check',
    );
  });

  testWidgets('AF1 a create request in flight on the code card disables '
      'Verify in browser', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCreate(400, {
        'error': 'HandleNotAvailable',
        'message': 'handle is not available',
      }, delay: const Duration(seconds: 5));
    harness.turnstile.browserSolve = () async => 'browser-token';
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    await _tap(tester, _key('signup-resend-help'));
    await _tap(tester, find.text('Fail'));
    expect(_key('signup-captcha-browser'), findsOneWidget);
    await _enter(tester, 'signup-code', _code);
    await _tapOnce(tester, 'signup-code-submit');
    await tester.pump(const Duration(milliseconds: 100));

    _expectEnabled(
      tester,
      'signup-captcha-browser',
      false,
      reason: 'createAccount is in flight',
    );
    await _tapOnce(tester, 'signup-captcha-browser');
    expect(harness.turnstile.browserSolves, 0);

    await tester.pump(const Duration(seconds: 5));
    await pumpFrames(tester);
  });

  testWidgets('AF1 while a browser solve is open, Create account and Retry '
      'are disabled and system back does nothing', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    final pending = harness.turnstile.holdBrowserSolve();
    await harness.open(tester);
    await _toCodeCard(tester, harness);
    await _tap(tester, _key('signup-resend-help'));
    await _tap(tester, find.text('Fail'));
    await _enter(tester, 'signup-code', _code);
    _expectEnabled(
      tester,
      'signup-code-submit',
      true,
      reason: '6-character code, no browser solve yet',
    );

    await _tapOnce(tester, 'signup-captcha-browser');
    expect(harness.turnstile.browserSolves, 1);

    _expectEnabled(
      tester,
      'signup-code-submit',
      false,
      reason: 'a browser solve is open',
    );
    _expectEnabled(
      tester,
      'signup-captcha-retry',
      false,
      reason: 'a browser solve is open',
    );
    await tester.binding.handlePopRoute();
    await pumpFrames(tester);
    expect(find.byType(SignupScreen), findsOneWidget);
    expect(find.text('Step 3 of 3'), findsOneWidget);
    expect(harness.results, isEmpty);
    expect(harness.bodiesTo(_createPath), isEmpty);

    pending.complete(null);
    await pumpFrames(tester);
  });

  testWidgets('AF5 a held browser solve disables Verify in browser and a '
      'second tap does not start another', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    final pending = harness.turnstile.holdBrowserSolve();
    await harness.open(tester);
    await _toUnavailableEmailCard(tester);

    await _tapOnce(tester, 'signup-captcha-browser');
    _expectEnabled(
      tester,
      'signup-captcha-browser',
      false,
      reason: 'a browser solve is open',
    );
    await _tapOnce(tester, 'signup-captcha-browser');

    expect(harness.turnstile.browserSolves, 1);
    pending.complete(null);
    await pumpFrames(tester);
  });

  testWidgets('AF4 a browser token shows "Verified in browser." in place of '
      'Retry and Verify in browser; once spent, the unavailable card '
      'returns', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()
      ..disposeOnTearDown()
      ..answerCodeRequestError(403, {
        'error': 'InvalidCaptcha',
        'message': 'captcha failed',
      });
    harness.turnstile.browserSolve = () async => 'browser-token';
    await harness.open(tester);
    await _toUnavailableEmailCard(tester);

    await _tap(tester, _key('signup-captcha-browser'));

    expect(
      find.descendant(
        of: _key('signup-captcha-verified'),
        matching: find.text('Verified in browser.'),
      ),
      findsOneWidget,
    );
    expect(_key('signup-captcha-retry'), findsNothing);
    expect(_key('signup-captcha-browser'), findsNothing);
    expect(
      find.text(
        'The verification check couldn’t load. Check your connection and '
        'try again.',
      ),
      findsNothing,
    );

    await _tap(tester, _key('signup-email-continue'));

    expect(harness.bodiesTo(_requestCodePath), [
      {'email': _email, 'turnstileToken': 'browser-token'},
    ]);
    expect(find.text('Step 2 of 3'), findsOneWidget);
    expect(_key('signup-captcha-verified'), findsNothing);
    expect(_key('signup-captcha-unavailable'), findsOneWidget);
    expect(_key('signup-captcha-retry'), findsOneWidget);
    expect(_key('signup-captcha-browser'), findsOneWidget);
  });

  testWidgets('frontend design: step labels, card titles, email blur check, '
      'and Back button on card 2', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupHarness()..disposeOnTearDown();
    await harness.open(tester);

    expect(find.text('Step 1 of 3'), findsOneWidget);
    expect(find.text('Choose a username and password'), findsOneWidget);
    expect(_key('signup-log-in'), findsOneWidget);
    expect(_key('signup-agreement'), findsOneWidget);

    await _toEmailCard(tester);
    expect(find.text('Step 2 of 3'), findsOneWidget);
    expect(find.text('Add your email'), findsOneWidget);
    expect(_key('signup-log-in'), findsNothing);
    expect(_key('signup-agreement'), findsNothing);

    await _enter(tester, 'signup-email', 'not-an-email');
    expect(_key('signup-email-invalid'), findsNothing);
    FocusManager.instance.primaryFocus?.unfocus();
    await pumpFrames(tester);
    expect(_key('signup-email-invalid'), findsOneWidget);

    await _tap(tester, _key('signup-email-back'));
    expect(find.text('Step 1 of 3'), findsOneWidget);
    expect(find.text('Choose a username and password'), findsOneWidget);

    await _tap(tester, _key('signup-account-continue'));
    await _enter(tester, 'signup-email', _email);
    harness.answerCodeRequest();
    await _solve(tester);
    await _tap(tester, _key('signup-email-continue'));
    expect(find.text('Step 3 of 3'), findsOneWidget);
    expect(find.text('Check your inbox'), findsOneWidget);
    expect(_key('signup-change-email'), findsOneWidget);
  });
}
