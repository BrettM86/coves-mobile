import 'dart:async';
import 'dart:io';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/main.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/providers/sign_in_progress_tracker.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:coves_flutter/screens/auth/signup_screen.dart';
import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_loader.dart';
import 'package:coves_flutter/screens/landing_screen.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/profile_cache.dart';
import 'package:coves_flutter/widgets/loading_error_states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/bluesky_import_test_helpers.dart';
import '../test_helpers/fake_http_client.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/fake_webview_platform.dart';
import '../test_helpers/first_sign_in_test_helpers.dart';
import '../test_helpers/sign_in_flow_fakes.dart';
import '../test_helpers/test_mocks.dart';

// Where /signup comes from and where finishing it leads, through the
// production router. Login's and the landing page's Create account open
// /signup; a sign-up that ends signed in leaves as a normal sign-in does
// (back to where sign-in started, or /feed), and the footer Log in goes to
// the login screen. The screen runs with its production defaults: the
// SignupApiService it builds itself (answered by a fake HttpClient) and the
// WebView Turnstile (on a fake WebView platform).

const _signedInDid = 'did:plc:alice';
const _missingPostUri = 'at://did:plc:author/social.coves.community.post/gone';
const _checkPath = '/xrpc/social.coves.actor.checkHandleAvailability';
const _requestCodePath = '/xrpc/social.coves.actor.requestSignupEmailCode';
const _createPath = '/xrpc/social.coves.actor.createAccount';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

/// The backend's sign-up endpoints: the handle is free, the code step is
/// skipped, and the account is created.
({int status, Object? body}) _signupBackend(FakeHttpRequest request) {
  return switch (request.uri.path) {
    _checkPath => (status: 200, body: {'available': true}),
    _requestCodePath => (
      status: 200,
      body: {'signupTicket': 'TICKET-1', 'verification': 'skipped'},
    ),
    _createPath => (
      status: 200,
      body: {'did': _signedInDid, 'handle': 'alice.coves.social'},
    ),
    _ => (status: 404, body: {'error': 'NotFound'}),
  };
}

/// The production router over the providers /, /login, /signup, /feed and
/// a cold /post resolve.
class _SignupNavigationHarness {
  _SignupNavigationHarness() {
    feeds = IdleFeedProvider(auth, apiService: api);
    router = createRouter(auth, eula, guidelines, signInTracker: signInTracker);
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    when(api.getUnreadCount()).thenAnswer((_) async => 0);
    stubNoBlueskyProfileImport(api);
    stubNoFirstSignIn(api);
    provideDummy<PostGetResult>(const PostGetNotFound(_missingPostUri));
    when(api.getPost(any))
        .thenAnswer((_) async => const PostGetNotFound(_missingPostUri));
  }

  final auth = GatedSignInAuthProvider();
  final eula = AcceptedEulaProvider();
  final guidelines = AcceptedGuidelinesProvider();
  final signInTracker = SignInProgressTracker();
  final api = MockCovesApiService();
  late final MultiFeedProvider feeds;
  late final GoRouter router;

  Widget app() {
    return MultiProvider(
      providers: [
        Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<SignInProgressTracker>.value(
          value: signInTracker,
        ),
        ChangeNotifierProvider<MultiFeedProvider>.value(value: feeds),
        Provider<CovesApiService>.value(value: api),
        viewerAuthorityRegistration(auth: auth, apiService: api),
        unreadNotificationCountRegistration(auth: auth, apiService: api),
        Provider<ProfileCache>(
          create: (_) => ProfileCache(auth),
          dispose: (_, profileCache) => profileCache.dispose(),
        ),
        blueskyImportOfferRegistration(auth: auth, apiService: api),
        firstSignInRegistration(auth: auth, apiService: api),
      ],
      child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
    );
  }

  String get location => router.routerDelegate.currentConfiguration.uri.path;

  List<String> get stack => router.routerDelegate.currentConfiguration.matches
      .map((match) => match.matchedLocation)
      .toList();

  void disposeOnTearDown() {
    addTearDown(() {
      router.dispose();
      feeds.dispose();
      guidelines.dispose();
      eula.dispose();
      auth.dispose();
      signInTracker.dispose();
    });
  }
}

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(590, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _expectNoErrors(WidgetTester tester, String phase) {
  expect(tester.takeException(), isNull, reason: 'exception $phase');
  expect(
    find.byType(ErrorWidget, skipOffstage: false),
    findsNothing,
    reason: 'error widget $phase',
  );
}

Future<void> _pumpTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await _pumpTransition(tester);
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(_key(key));
  await tester.enterText(_key(key), text);
  await tester.pump();
}

/// Taps the visible "Create account" button and expects /signup on top.
Future<void> _openSignup(WidgetTester tester) async {
  final createAccount = find.text('Create account');
  expect(createAccount, findsOneWidget);
  await _tap(tester, createAccount);
  await tester.pumpAndSettle();
  _expectNoErrors(tester, 'after opening sign-up');
  expect(
    find.byType(SignupScreen),
    findsOneWidget,
    reason: 'Create account must open the native sign-up screen',
  );
}

/// Fills the sign-up cards, takes a Turnstile token from the WebView page,
/// lets the backend skip the code and create the account, and finishes the
/// OAuth sign-in the screen then starts, or fails it with [signInError].
Future<void> _finishSignup(
  WidgetTester tester,
  _SignupNavigationHarness harness,
  FakeWebViewPlatform webView, {
  Object? signInError,
}) async {
  await _enter(tester, 'signup-username', 'alice');
  await tester.pump(const Duration(milliseconds: 450));
  await _pumpTransition(tester);
  await _enter(tester, 'signup-password', 'correct-horse-9');
  await _tap(tester, _key('signup-account-continue'));
  await _enter(tester, 'signup-email', 'alice@example.test');
  final pages = [
    for (final controller in webView.controllers)
      if (controller.channels.containsKey('Turnstile')) controller,
  ];
  expect(pages, isNotEmpty, reason: 'the email card shows the Turnstile page');
  for (final page in pages) {
    page.postMessage('Turnstile', 'tok-1');
  }
  await tester.pump();
  await _tap(tester, _key('signup-email-continue'));

  expect(
    harness.auth.isAwaitingOAuth,
    isTrue,
    reason: 'the created account must be signed in',
  );
  if (signInError == null) {
    harness.auth.completeOAuth(_signedInDid);
  } else {
    harness.auth.failOAuth(signInError);
  }
  await tester.pump();
  await tester.pumpAndSettle();
  _expectNoErrors(tester, 'after the sign-in settled');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final backend = FakeHttpOverrides()..responder = _signupBackend;
  HttpOverrides.global = backend;

  late FakeWebViewPlatform webView;

  setUp(() {
    backend.requests.clear();
    webView = installFakeWebViewPlatform();
  });

  testWidgets('B13a given /login pushed over a post, when Create account '
      'ends signed in, then the user is back on the post', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupNavigationHarness()..disposeOnTearDown();
    final postLocation = '/post/${Uri.encodeComponent(_missingPostUri)}';
    await tester.pumpWidget(harness.app());
    harness.router.go('/feed');
    await tester.pumpAndSettle();
    unawaited(harness.router.push(postLocation));
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundError), findsOneWidget);
    final postState = tester.state(find.byType(PostDetailLoader));
    unawaited(harness.router.push('/login'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);

    await _openSignup(tester);
    expect(harness.stack, ['/feed', postLocation, '/login', '/signup']);

    await _finishSignup(tester, harness, webView);

    expect(harness.auth.did, _signedInDid);
    expect(find.byType(SignupScreen, skipOffstage: false), findsNothing);
    expect(find.byType(LoginScreen, skipOffstage: false), findsNothing);
    expect(tester.state(find.byType(PostDetailLoader)), same(postState));
    expect(harness.stack, ['/feed', postLocation]);
  });

  testWidgets('B13b given the landing screen, when Create account ends '
      'signed in, then the app lands on /feed', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupNavigationHarness()..disposeOnTearDown();
    await tester.pumpWidget(harness.app());
    await tester.pumpAndSettle();
    expect(find.byType(LandingScreen), findsOneWidget);

    await _openSignup(tester);
    expect(harness.stack, ['/', '/signup']);

    await _finishSignup(tester, harness, webView);

    expect(harness.auth.did, _signedInDid);
    expect(find.byType(SignupScreen, skipOffstage: false), findsNothing);
    expect(find.byType(LandingScreen, skipOffstage: false), findsNothing);
    expect(find.byType(MainShellScreen), findsOneWidget);
    expect(harness.location, '/feed');
    expect(harness.router.canPop(), isFalse);
  });

  testWidgets('B13c given sign-up opened from the landing screen, when the '
      'footer Log in is tapped, then the login screen opens', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupNavigationHarness()..disposeOnTearDown();
    await tester.pumpWidget(harness.app());
    await tester.pumpAndSettle();
    await _openSignup(tester);

    await _tap(tester, _key('signup-log-in'));
    await tester.pumpAndSettle();

    _expectNoErrors(tester, 'after Log in');
    expect(find.byType(SignupScreen, skipOffstage: false), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(harness.stack, ['/', '/login']);
    expect(backend.requests, isEmpty);
  });

  testWidgets('B13d given /signup opened with nothing below it, when sign-up '
      'ends signed in, then the app goes to /feed', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupNavigationHarness()..disposeOnTearDown();
    await tester.pumpWidget(harness.app());
    await tester.pumpAndSettle();
    harness.router.go('/signup');
    await tester.pumpAndSettle();
    expect(find.byType(SignupScreen), findsOneWidget);
    expect(harness.router.canPop(), isFalse);

    await _finishSignup(tester, harness, webView);

    expect(harness.auth.did, _signedInDid);
    expect(find.byType(SignupScreen, skipOffstage: false), findsNothing);
    expect(find.byType(MainShellScreen), findsOneWidget);
    expect(harness.location, '/feed');
  });

  testWidgets('F3 given sign-up opened from the landing screen, when the '
      'footer Log in is tapped, then the app opens the login screen', (
    tester,
  ) async {
    _usePhoneViewport(tester);
    final harness = _SignupNavigationHarness()..disposeOnTearDown();
    await tester.pumpWidget(harness.app());
    await tester.pumpAndSettle();
    expect(find.byType(LandingScreen), findsOneWidget);
    await _openSignup(tester);

    await _tap(tester, _key('signup-log-in'));
    await tester.pumpAndSettle();

    _expectNoErrors(tester, 'after Log in');
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(SignupScreen), findsNothing);
  });

  testWidgets('F12 given sign-up opened from the login screen, when it is '
      'left by system back or the footer Log in, then the login screen is on '
      'top and Create account opens sign-up again', (tester) async {
    _usePhoneViewport(tester);
    final harness = _SignupNavigationHarness()..disposeOnTearDown();
    await tester.pumpWidget(harness.app());
    await tester.pumpAndSettle();
    unawaited(harness.router.push('/login'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);

    final observed = <(String, bool, bool)>[];
    for (final exit in [
      'system back',
      'footer Log in',
      'system back after a cancelled sign-in',
    ]) {
      await _openSignup(tester);
      if (exit == 'system back') {
        await tester.binding.handlePopRoute();
        await _pumpTransition(tester);
      } else if (exit == 'footer Log in') {
        await _tap(tester, _key('signup-log-in'));
      } else {
        await _finishSignup(
          tester,
          harness,
          webView,
          signInError: const SignInCancelledException(),
        );
        await tester.binding.handlePopRoute();
        await _pumpTransition(tester);
      }
      await tester.pumpAndSettle();
      _expectNoErrors(tester, 'after $exit');
      observed.add((
        exit,
        find.byType(LoginScreen).evaluate().isNotEmpty,
        find.byType(SignupScreen).evaluate().isEmpty,
      ));
    }
    await _openSignup(tester);

    expect(observed, [
      ('system back', true, true),
      ('footer Log in', true, true),
      ('system back after a cancelled sign-in', true, true),
    ]);
    expect(find.byType(SignupScreen), findsOneWidget);
  });
}
