import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/main.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/screens/landing_screen.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/profile_cache.dart';
import 'package:coves_flutter/widgets/primary_button.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/bluesky_import_test_helpers.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/fake_web_auth_platform.dart';
import '../test_helpers/sign_in_flow_fakes.dart';
import '../test_helpers/test_mocks.dart';

// "Create account" on the login screen opens the web sign-up page in the
// sign-in browser session. A session handed back signs the user in; closing
// the browser, denying, or 300 seconds without an answer leaves them on the
// login screen with a note that a created account can now sign in. Runs the
// real AuthProvider and CovesAuthService through the production router.

const _missingPostUri = 'at://did:plc:author/social.coves.community.post/gone';
const _successCallback =
    'social.coves:/callback?token=abc123&did=did:plc:test123'
    '&session_id=sess456&handle=test.user';

/// The production router over a real AuthProvider whose CovesAuthService
/// talks to [browser] and in-memory secure storage.
class _CreateAccountHarness {
  _CreateAccountHarness() {
    FlutterSecureStorage.setMockInitialValues({});
    browser = installFakeWebAuthPlatform();
    auth = AuthProvider(
      authService: CovesAuthService.createTestInstance(
        dio: Dio(),
        storage: const FlutterSecureStorage(),
      ),
    );
    feeds = IdleFeedProvider(auth, apiService: api);
    router = createRouter(auth, eula, guidelines);
    when(api.getViewerAuthority()).thenAnswer((_) async => false);
    when(api.getUnreadCount()).thenAnswer((_) async => 0);
    stubNoBlueskyProfileImport(api);
    provideDummy<PostGetResult>(const PostGetNotFound(_missingPostUri));
  }

  late final FakeWebAuthPlatform browser;
  late final AuthProvider auth;
  final eula = AcceptedEulaProvider();
  final guidelines = AcceptedGuidelinesProvider();
  final api = MockCovesApiService();
  late final MultiFeedProvider feeds;
  late final GoRouter router;

  Widget app() {
    return MultiProvider(
      providers: [
        Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<MultiFeedProvider>.value(value: feeds),
        Provider<CovesApiService>.value(value: api),
        viewerAuthorityRegistration(auth: auth, apiService: api),
        unreadNotificationCountRegistration(auth: auth, apiService: api),
        Provider<ProfileCache>(
          create: (_) => ProfileCache(auth),
          dispose: (_, profileCache) => profileCache.dispose(),
        ),
        blueskyImportOfferRegistration(auth: auth, apiService: api),
      ],
      child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
    );
  }

  String get location => router.routerDelegate.currentConfiguration.uri.path;

  void disposeOnTearDown() {
    addTearDown(() {
      router.dispose();
      feeds.dispose();
      guidelines.dispose();
      eula.dispose();
      auth.dispose();
    });
  }

  /// Restores no session, shows the landing screen and opens /login from
  /// its Sign in button.
  Future<void> openLoginFromLanding(WidgetTester tester) async {
    await auth.initialize();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byType(LandingScreen), findsOneWidget);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
  }

  /// Taps "Create account" and lets the browser session open.
  Future<void> tapCreateAccount(WidgetTester tester) async {
    final createAccount = find.text('Create account');
    expect(createAccount, findsOneWidget);
    await tester.ensureVisible(createAccount);
    await tester.tap(createAccount);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Forces the phone layout, as the other login screen tests do.
void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(590, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('given /login opened from the landing screen, when Create '
      'account returns a session from the sign-up page, then the app is '
      'signed in and lands on /feed', (tester) async {
    _usePhoneViewport(tester);
    final harness = _CreateAccountHarness()..disposeOnTearDown();
    await harness.openLoginFromLanding(tester);

    await harness.tapCreateAccount(tester);

    expect(harness.browser.requests, hasLength(1));
    expect(Uri.parse(harness.browser.requests.single.url).path, '/signup');

    harness.browser.complete(_successCallback);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(harness.auth.isAuthenticated, isTrue);
    expect(harness.auth.did, 'did:plc:test123');
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.byType(MainShellScreen), findsOneWidget);
    expect(harness.location, '/feed');
    expect(tester.takeException(), isNull);
  });

  for (final (ending, endBrowserSession)
      in <(String, Future<void> Function(WidgetTester, FakeWebAuthPlatform))>[
        (
          'the user closes the browser',
          (tester, browser) async {
            browser.fail(PlatformException(code: 'CANCELED'));
            await tester.pump();
          },
        ),
        (
          'the sign-up page returns access_denied',
          (tester, browser) async {
            browser.complete('social.coves:/callback?error=access_denied');
            await tester.pump();
          },
        ),
        (
          'the browser does not return within 300 seconds',
          (tester, browser) async {
            await tester.pump(const Duration(seconds: 300));
          },
        ),
      ]) {
    testWidgets('given Create account opened the sign-up page, when $ending, '
        'then the user stays on the login screen signed out, told they can '
        'sign in, with both buttons usable', (tester) async {
      _usePhoneViewport(tester);
      final harness = _CreateAccountHarness()..disposeOnTearDown();
      await harness.openLoginFromLanding(tester);
      await harness.tapCreateAccount(tester);
      expect(harness.browser.isOpen, isTrue);

      await endBrowserSession(tester, harness.browser);
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(harness.auth.isAuthenticated, isFalse);
      expect(harness.auth.error, isNull);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining('can now sign in'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<PrimaryButton>(
              find.widgetWithText(PrimaryButton, 'Sign in'),
            )
            .disabled,
        isFalse,
      );

      await harness.tapCreateAccount(tester);
      expect(
        harness.browser.requests,
        hasLength(2),
        reason: 'Create account opens the sign-up page again',
      );
      expect(harness.browser.isOpen, isTrue);
      // Ends the second session so no timer is left pending.
      harness.browser.fail(PlatformException(code: 'CANCELED'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('given Create account opened the sign-up page, when the page '
      'returns server_error, then the user stays on the login screen signed '
      'out with the create-account failure message and both buttons '
      'usable', (tester) async {
    _usePhoneViewport(tester);
    final harness = _CreateAccountHarness()..disposeOnTearDown();
    await harness.openLoginFromLanding(tester);
    await harness.tapCreateAccount(tester);
    expect(harness.browser.isOpen, isTrue);

    harness.browser.complete(
      'social.coves:/callback?error=server_error'
      '&error_description=account%20not%20found',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(harness.auth.isAuthenticated, isFalse);
    expect(harness.auth.error, isNotNull);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(
          'Something went wrong. If you created an account, you can now '
          'sign in.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Sign in'))
          .disabled,
      isFalse,
    );
    expect(
      tester
          .widget<PrimaryButton>(
            find.widgetWithText(PrimaryButton, 'Create account'),
          )
          .disabled,
      isFalse,
    );
    // Lets the SnackBar time out so no timer is left pending.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('given Create account opened the sign-up page, when Create '
      'account is tapped again, then no second browser session opens and '
      'Sign in is disabled', (tester) async {
    _usePhoneViewport(tester);
    final harness = _CreateAccountHarness()..disposeOnTearDown();
    await harness.openLoginFromLanding(tester);
    await harness.tapCreateAccount(tester);
    expect(harness.browser.requests, hasLength(1));

    await harness.tapCreateAccount(tester);

    expect(harness.browser.requests, hasLength(1));
    expect(
      tester
          .widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Sign in'))
          .disabled,
      isTrue,
    );
    // Ends the session so no timer is left pending.
    harness.browser.fail(PlatformException(code: 'CANCELED'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('given the login screen, when Create account is tapped twice '
      'in the same frame, then one browser session opens', (tester) async {
    _usePhoneViewport(tester);
    final harness = _CreateAccountHarness()..disposeOnTearDown();
    await harness.openLoginFromLanding(tester);
    final createAccount = find.text('Create account');
    await tester.ensureVisible(createAccount);

    await tester.tap(createAccount);
    await tester.tap(createAccount);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(harness.browser.requests, hasLength(1));
    // Ends the session so no timer is left pending.
    harness.browser.fail(PlatformException(code: 'CANCELED'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the "What is a handle?" dialog does not send users to '
      'bsky.app', (tester) async {
    _usePhoneViewport(tester);
    final harness = _CreateAccountHarness()..disposeOnTearDown();
    await harness.openLoginFromLanding(tester);

    await tester.tap(find.text('What is a handle?'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('bsky.app'),
      ),
      findsNothing,
    );
  });
}
