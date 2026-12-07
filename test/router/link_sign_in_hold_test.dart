import 'dart:async';

import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/screens/home/profile_screen.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:coves_flutter/widgets/sign_in_again_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/link_delivery.dart';
import '../test_helpers/notifications_shell_harness.dart';
import '../test_helpers/sign_in_flow_fakes.dart';

// A link that arrives while a sign-in is in progress (the login screen's
// sign-in, or the sign-in-again dialog's) is held: the current screen stays
// and the linked screen is not built. When the sign-in finishes, whatever
// its outcome, the held link opens once. Only the latest held link opens.
// Runs through the production router and its platform-link wrapper.

const _communityLink = 'https://coves.social/c/gaming';
const _profileLink = 'https://coves.social/profile/alice.coves.social';
const _unsupportedLink = 'social.coves:/c/secretname/settings';
const _unopenableMessage = "This link can't be opened in the app";

final _dialog = find.byKey(const Key('sign-in-again-dialog'));

/// Whether [screen] is built at all, on or off stage.
Finder _built(Type screen) => find.byType(screen, skipOffstage: false);

void _expectNotBuilt(Type screen) => expect(_built(screen), findsNothing);

/// The production router over [auth], with the linked screens stubbed.
NotificationsRouterHarness _harness(WidgetTester tester, AuthProvider auth) {
  final harness = NotificationsRouterHarness(auth: auth)..stubSettings();
  stubLinkTargets(harness.shell.api);
  addTearDown(() => harness.dispose(tester));
  return harness;
}

/// Mounts at /feed and pushes /login over it, as a sign-in prompt does.
Future<void> _openLogin(
  WidgetTester tester,
  NotificationsRouterHarness harness,
) async {
  await harness.mount(tester);
  unawaited(harness.router.push('/login'));
  await holdRouterFrames(tester);
  expect(find.byType(LoginScreen), findsOneWidget);
}

/// Submits a handle on the login screen; its sign-in then waits on OAuth.
Future<void> _submitHandle(
  WidgetTester tester,
  GatedSignInAuthProvider auth,
) async {
  final login = find.byType(LoginScreen);
  await tester.enterText(
    find.descendant(of: login, matching: find.byType(TextFormField)),
    'alice.test',
  );
  await tester.tap(find.descendant(of: login, matching: find.text('Sign in')));
  await tester.pump();
  expect(auth.isAwaitingOAuth, isTrue);
}

/// Mounts signed in at /feed, opens the sign-in-again dialog over it and
/// taps Sign in; its reauthentication then waits on the test.
Future<void> _tapSignInAgain(
  WidgetTester tester,
  NotificationsRouterHarness harness,
  GatedReauthenticationAuthProvider auth,
) async {
  await harness.mount(tester);
  unawaited(
    showSignInAgainDialog(
      tester.element(find.byType(MainShellScreen)),
      authProvider: auth,
    ),
  );
  await holdRouterFrames(tester);
  expect(_dialog, findsOneWidget);
  await tester.tap(
    find.descendant(of: _dialog, matching: find.text('Sign in')),
  );
  await tester.pump();
  expect(auth.reauthenticateCalls, 1);
}

/// Delivers [link] warm and checks at every step that [held] is not built.
Future<void> _deliverHeld(WidgetTester tester, String link, Type held) =>
    deliverWarmLink(tester, link, afterEachPump: () => _expectNotBuilt(held));

void main() {
  testWidgets('B2 the sign-in stays in progress after the login screen is '
      'removed, until the sign-in finishes', (tester) async {
    final auth = GatedSignInAuthProvider();
    final harness = _harness(tester, auth);
    await _openLogin(tester, harness);
    await _submitHandle(tester, auth);

    expect(harness.signInTracker.isInProgress, isTrue);

    harness.router.pop();
    await holdRouterFrames(tester);
    expect(_built(LoginScreen), findsNothing);

    expect(harness.signInTracker.isInProgress, isTrue);

    auth.completeOAuth('did:plc:alice');
    await holdRouterFrames(tester);

    expect(harness.signInTracker.isInProgress, isFalse);
  });

  testWidgets('B3 a link during the login screen sign-in is held, then opens '
      'once after a successful sign-in', (tester) async {
    final auth = GatedSignInAuthProvider();
    final harness = _harness(tester, auth);
    await _openLogin(tester, harness);
    await _submitHandle(tester, auth);

    await _deliverHeld(tester, _communityLink, CommunityFeedScreen);
    await holdRouterFrames(
      tester,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );
    expect(find.byType(LoginScreen), findsOneWidget);

    auth.completeOAuth('did:plc:alice');
    await holdRouterFrames(tester);

    expect(auth.did, 'did:plc:alice');
    expect(auth.signInCalls, 1);
    await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
  });

  group('B4 a link held during a login screen sign-in that does not sign in '
      'opens signed out, after the existing feedback', () {
    final rows = [
      (
        name: 'cancelled',
        error: const SignInCancelledException() as Object,
        message: 'Sign in cancelled.',
      ),
      (
        name: 'failed',
        error: Exception('boom') as Object,
        message: 'Sign in failed. Please try again later.',
      ),
    ];
    for (final row in rows) {
      testWidgets(row.name, (tester) async {
        final auth = GatedSignInAuthProvider();
        final harness = _harness(tester, auth);
        await _openLogin(tester, harness);
        await _submitHandle(tester, auth);
        await _deliverHeld(tester, _communityLink, CommunityFeedScreen);
        expect(find.byType(LoginScreen), findsOneWidget);

        auth.failOAuth(row.error);
        await holdRouterFrames(tester);

        expect(find.text(row.message), findsOneWidget);
        expect(auth.isAuthenticated, isFalse);
        expect(auth.signInCalls, 1);
        await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
      });
    }
  });

  testWidgets('B5 a link during the sign-in-again dialog is held, then opens '
      'once after the sign-in succeeds', (tester) async {
    final auth = GatedReauthenticationAuthProvider(
      signedInDid: 'did:plc:alice',
    );
    final harness = _harness(tester, auth);
    await _tapSignInAgain(tester, harness, auth);

    await _deliverHeld(tester, _communityLink, CommunityFeedScreen);
    await holdRouterFrames(
      tester,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );
    expect(_dialog, findsOneWidget);

    auth.finishReauthentication(ReauthenticationResult.success);
    await holdRouterFrames(tester);

    expect(_dialog, findsNothing);
    expect(auth.reauthenticateCalls, 1);
    await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
  });

  group('B6 a link held during the sign-in-again dialog', () {
    testWidgets('cancelled: the dialog closes and the link opens once, the '
        'session unchanged', (tester) async {
      final auth = GatedReauthenticationAuthProvider(
        signedInDid: 'did:plc:alice',
      );
      final harness = _harness(tester, auth);
      await _tapSignInAgain(tester, harness, auth);
      await _deliverHeld(tester, _communityLink, CommunityFeedScreen);
      expect(_dialog, findsOneWidget);

      auth.finishReauthentication(ReauthenticationResult.cancelled);
      await holdRouterFrames(tester);

      expect(_dialog, findsNothing);
      expect(auth.did, 'did:plc:alice');
      expect(auth.reauthenticateCalls, 1);
      await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
    });

    final rows = [
      (
        result: ReauthenticationResult.failed,
        messageKey: const Key('sign-in-again-failed'),
      ),
      (
        result: ReauthenticationResult.differentAccount,
        messageKey: const Key('sign-in-again-different-account'),
      ),
    ];
    for (final row in rows) {
      testWidgets('${row.result.name}: the dialog stays with its message and '
          'the link waits; closing the dialog opens it once, the session '
          'unchanged', (tester) async {
        final auth = GatedReauthenticationAuthProvider(
          signedInDid: 'did:plc:alice',
        );
        final harness = _harness(tester, auth);
        await _tapSignInAgain(tester, harness, auth);
        await _deliverHeld(tester, _communityLink, CommunityFeedScreen);

        auth.finishReauthentication(row.result);
        await holdRouterFrames(
          tester,
          afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
        );

        expect(_dialog, findsOneWidget);
        expect(find.byKey(row.messageKey), findsOneWidget);

        await tester.tap(
          find.descendant(of: _dialog, matching: find.text('Cancel')),
        );
        await holdRouterFrames(tester);

        expect(_dialog, findsNothing);
        expect(auth.did, 'did:plc:alice');
        expect(auth.reauthenticateCalls, 1);
        await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
      });
    }

    testWidgets('failed, then Sign in again succeeds: the link opens once and '
        'the sign-in is no longer in progress', (tester) async {
      final auth = GatedReauthenticationAuthProvider(
        signedInDid: 'did:plc:alice',
      );
      final harness = _harness(tester, auth);
      await _tapSignInAgain(tester, harness, auth);
      await _deliverHeld(tester, _communityLink, CommunityFeedScreen);

      auth.finishReauthentication(ReauthenticationResult.failed);
      await holdRouterFrames(
        tester,
        afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
      );
      expect(find.byKey(const Key('sign-in-again-failed')), findsOneWidget);

      await tester.tap(
        find.descendant(of: _dialog, matching: find.text('Sign in')),
      );
      await tester.pump();
      expect(auth.reauthenticateCalls, 2);
      _expectNotBuilt(CommunityFeedScreen);

      auth.finishReauthentication(ReauthenticationResult.success);
      await holdRouterFrames(tester);

      expect(_dialog, findsNothing);
      expect(harness.signInTracker.isInProgress, isFalse);
      expect(auth.did, 'did:plc:alice');
      await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
    });
  });

  testWidgets('B8 an unopenable link during a login screen sign-in shows '
      'its message and reports, keeps the login screen, and the held link '
      'still opens once after a successful sign-in', (tester) async {
    final captured = await recordSentryEvents(tester);
    final auth = GatedSignInAuthProvider();
    final harness = _harness(tester, auth);
    await _openLogin(tester, harness);
    await _submitHandle(tester, auth);
    await _deliverHeld(tester, _communityLink, CommunityFeedScreen);

    await _deliverHeld(tester, _unsupportedLink, CommunityFeedScreen);

    expect(find.text(_unopenableMessage), findsOneWidget);
    expect(captured, hasLength(1));
    expect(captured.single.message!.formatted, contains('/c/*'));
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(harness.router.state.uri.path, '/login');

    auth.completeOAuth('did:plc:alice');
    await holdRouterFrames(tester);

    expect(auth.did, 'did:plc:alice');
    expect(auth.signInCalls, 1);
    await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
  });

  testWidgets('B7 of two links during a login screen sign-in, only the '
      'second opens', (tester) async {
    final auth = GatedSignInAuthProvider();
    final harness = _harness(tester, auth);
    await _openLogin(tester, harness);
    await _submitHandle(tester, auth);

    await _deliverHeld(tester, _communityLink, CommunityFeedScreen);
    await deliverWarmLink(
      tester,
      _profileLink,
      afterEachPump: () {
        _expectNotBuilt(CommunityFeedScreen);
        _expectNotBuilt(ProfileScreen);
      },
    );
    expect(find.byType(LoginScreen), findsOneWidget);

    auth.completeOAuth('did:plc:alice');
    await holdRouterFrames(
      tester,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );

    expect(auth.signInCalls, 1);
    expect(
      tester.widget<ProfileScreen>(find.byType(ProfileScreen)).actor,
      'alice.coves.social',
    );
    await expectOpenedOnce(tester, harness.router, ProfileScreen);
    _expectNotBuilt(CommunityFeedScreen);
  });
  testWidgets('a link that arrives after a sign-in finishes, before the held '
      'link opens, opens instead of it on top of the current screen', (
    tester,
  ) async {
    final auth = GatedReauthenticationAuthProvider(
      signedInDid: 'did:plc:alice',
    );
    final harness = _harness(tester, auth);
    await harness.mount(tester);
    final signIn = Completer<void>();
    unawaited(harness.signInTracker.track(signIn.future));
    await _deliverHeld(tester, _communityLink, CommunityFeedScreen);

    signIn.complete();
    await Future<void>.value();
    expect(harness.signInTracker.isInProgress, isFalse);
    expect(harness.pendingDestination.holdsLinkOpeningOnTop, isTrue);

    await deliverWarmLink(
      tester,
      _profileLink,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );
    await holdRouterFrames(
      tester,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );

    expect(harness.router.state.uri.path, '/profile/alice.coves.social');
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(harness.pendingDestination.take(), isNull);

    await tester.binding.handlePopRoute();
    await holdRouterFrames(tester);
    expect(harness.router.state.uri.path, '/feed');
    _expectNotBuilt(ProfileScreen);
    _expectNotBuilt(CommunityFeedScreen);
  });

  testWidgets('a link held during a sign-in waits for a login screen that '
      'leaves three frames after the sign-in finishes, then opens on top '
      'of the screen under it', (tester) async {
    final auth = GatedSignInAuthProvider();
    final harness = _harness(tester, auth);
    await _openLogin(tester, harness);
    // Signs in without the login screen, which then leaves only when the
    // test pops it, as a login screen under a sign-up screen does.
    unawaited(harness.signInTracker.track(auth.signIn('alice.test')));
    await tester.pump();
    await _deliverHeld(tester, _communityLink, CommunityFeedScreen);

    auth.completeOAuth('did:plc:alice');
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump();
    }
    expect(harness.signInTracker.isInProgress, isFalse);
    expect(harness.router.state.uri.path, '/login');
    _expectNotBuilt(CommunityFeedScreen);

    harness.router.pop();
    await holdRouterFrames(tester);

    _expectNotBuilt(LoginScreen);
    expect(find.byType(CommunityFeedScreen), findsOneWidget);
    expect(harness.pendingDestination.take(), isNull);

    await tester.binding.handlePopRoute();
    await holdRouterFrames(tester);
    _expectNotBuilt(CommunityFeedScreen);
    _expectNotBuilt(LoginScreen);
    expect(harness.router.state.uri.path, '/feed');
  });
}
