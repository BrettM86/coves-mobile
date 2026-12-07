import 'dart:async';

import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/home/profile_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/link_delivery.dart';
import '../test_helpers/notifications_shell_harness.dart';

// A link that arrives while a sign-out is in progress is held (auth is
// loading). When the sign-out finishes, the held link opens once and the
// profile screen's own move to /login does not cover it.
// Runs through the production router and its platform-link wrapper.

const _communityLink = 'https://coves.social/c/gaming';

/// Signed-in AuthProvider whose sign-out has the real provider's
/// notification shape: it notifies with [isLoading] set while still signed
/// in, waits for the test to call [finishSignOut], then notifies signed out
/// with loading cleared.
class _GatedSignOutAuthProvider extends FakeAuthProvider {
  _GatedSignOutAuthProvider() : super(signedInDid: 'did:plc:alice');

  bool _isLoading = false;
  Completer<void>? _pendingSignOut;

  @override
  bool get isLoading => _isLoading;

  /// Whether a sign-out is waiting on [finishSignOut].
  bool get isAwaitingSignOut =>
      _pendingSignOut != null && !_pendingSignOut!.isCompleted;

  @override
  Future<void> signOut() async {
    final pendingSignOut = Completer<void>();
    _pendingSignOut = pendingSignOut;
    _isLoading = true;
    notifyListeners();
    try {
      await pendingSignOut.future;
      setSignedInDid(null);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Finishes the pending sign-out, signing out.
  void finishSignOut() => _pendingSignOut!.complete();
}

/// Whether [screen] is built at all, on or off stage.
Finder _built(Type screen) => find.byType(screen, skipOffstage: false);

void main() {
  testWidgets('a link during a sign-out is held, then opens once when the '
      'sign-out finishes, not covered by /login', (tester) async {
    final auth = _GatedSignOutAuthProvider();
    final harness = NotificationsRouterHarness(auth: auth)..stubSettings();
    stubLinkTargets(harness.shell.api);
    addTearDown(() => harness.dispose(tester));
    await harness.mount(tester);

    await harness.select(tester, 'Me');
    expect(find.byType(ProfileScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Menu'));
    await holdRouterFrames(tester);
    await tester.tap(find.text('Sign Out'));
    await tester.pump();
    expect(auth.isAwaitingSignOut, isTrue);

    await deliverWarmLink(
      tester,
      _communityLink,
      afterEachPump: () => expect(_built(CommunityFeedScreen), findsNothing),
    );
    expect(harness.router.state.uri.path, '/feed');

    auth.finishSignOut();
    await holdRouterFrames(tester);

    expect(auth.isAuthenticated, isFalse);
    expect(harness.router.state.uri.path, '/community/gaming');
    expect(_built(LoginScreen), findsNothing);
    await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
  });

  testWidgets('a sign-out with no link held lands on /login', (tester) async {
    final auth = _GatedSignOutAuthProvider();
    final harness = NotificationsRouterHarness(auth: auth)..stubSettings();
    addTearDown(() => harness.dispose(tester));
    await harness.mount(tester);

    await harness.select(tester, 'Me');
    await tester.tap(find.byTooltip('Menu'));
    await holdRouterFrames(tester);
    await tester.tap(find.text('Sign Out'));
    await tester.pump();

    auth.finishSignOut();
    await holdRouterFrames(tester);

    expect(auth.isAuthenticated, isFalse);
    expect(harness.router.state.uri.path, '/login');
    expect(find.byType(LoginScreen), findsOneWidget);
  });
}
