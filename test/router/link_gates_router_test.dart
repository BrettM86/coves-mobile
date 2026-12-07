import 'package:coves_flutter/main.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/community_guidelines_provider.dart';
import 'package:coves_flutter/providers/eula_provider.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/community_guidelines_screen.dart';
import 'package:coves_flutter/screens/eula_screen.dart';
import 'package:coves_flutter/screens/home/profile_screen.dart';
import 'package:coves_flutter/utils/pending_link_destination.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../test_helpers/link_delivery.dart';
import '../test_helpers/notifications_shell_harness.dart';
import '../test_helpers/sign_in_flow_fakes.dart';

// A link that arrives before the app can open it waits: while auth, EULA or
// guidelines state loads the loading screen shows, and behind the EULA and
// guidelines gates the destination is kept, then opened once after both are
// accepted, even across a new router. Signed out, a link opens without a
// sign-in prompt. Runs through the production router and its platform-link
// wrapper.

const _communityLink = 'https://coves.social/c/gaming';
const _profileLink = 'https://coves.social/profile/alice.coves.social';
const _unsupportedLink = 'social.coves:/c/secretname/settings';
const _unopenableMessage = "This link can't be opened in the app";

/// Whether [screen] is built at all, on or off stage.
Finder _built(Type screen) => find.byType(screen, skipOffstage: false);

void _expectNotBuilt(Type screen) => expect(_built(screen), findsNothing);

/// The production router over the given providers (the harness defaults
/// otherwise), with the linked screens stubbed.
NotificationsRouterHarness _harness(
  WidgetTester tester, {
  bool signedIn = true,
  AuthProvider? auth,
  EulaProvider? eula,
  CommunityGuidelinesProvider? guidelines,
}) {
  final harness = NotificationsRouterHarness(
    signedIn: signedIn,
    auth: auth,
    eula: eula,
    guidelines: guidelines,
  );
  stubLinkTargets(harness.shell.api);
  addTearDown(() => harness.dispose(tester));
  return harness;
}

/// Delivers [link] cold or warm through a new harness from [build].
/// Cold mounts on the link; warm mounts first, on /eula when [onEula] (the
/// gate a fresh start lands on) or on /feed, then delivers. [afterEachPump]
/// runs after every frame from the link's arrival on.
Future<NotificationsRouterHarness> _arrive(
  WidgetTester tester,
  String link, {
  required LinkDelivery delivery,
  required NotificationsRouterHarness Function() build,
  bool onEula = false,
  void Function()? afterEachPump,
}) async {
  switch (delivery) {
    case LinkDelivery.cold:
      setColdLink(tester, link);
      final harness = build();
      await harness.mount(
        tester,
        keepInitialLocation: true,
        afterEachPump: afterEachPump,
      );
      return harness;
    case LinkDelivery.warm:
      final harness = build();
      await harness.mount(tester, keepInitialLocation: onEula);
      if (onEula) {
        expect(find.byType(EulaScreen), findsOneWidget);
      }
      await deliverWarmLink(tester, link, afterEachPump: afterEachPump);
      return harness;
  }
}

/// Accepts the EULA then the guidelines, checking the gate each acceptance
/// leads to and that [held] is not built at any step.
Future<void> _acceptGates(
  WidgetTester tester,
  SettableEulaProvider eula,
  SettableGuidelinesProvider guidelines, {
  required Type held,
}) async {
  expect(find.byType(EulaScreen), findsOneWidget);
  _expectNotBuilt(held);

  await eula.acceptEula();
  await holdRouterFrames(tester, afterEachPump: () => _expectNotBuilt(held));
  expect(find.byType(CommunityGuidelinesScreen), findsOneWidget);

  await guidelines.accept();
  await holdRouterFrames(tester);
}

void main() {
  testWidgets('B8 an unopenable link behind the EULA gate shows its message '
      'and reports, keeps the EULA screen, and the held link still opens '
      'once after both gates are accepted', (tester) async {
    final captured = await recordSentryEvents(tester);
    final eula = SettableEulaProvider();
    final guidelines = SettableGuidelinesProvider();
    final harness = await _arrive(
      tester,
      _communityLink,
      delivery: LinkDelivery.warm,
      onEula: true,
      build: () => _harness(tester, eula: eula, guidelines: guidelines),
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );

    await deliverWarmLink(
      tester,
      _unsupportedLink,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );

    expect(find.text(_unopenableMessage), findsOneWidget);
    expect(captured, hasLength(1));
    expect(captured.single.message!.formatted, contains('/c/*'));
    expect(find.byType(EulaScreen), findsOneWidget);
    expect(harness.router.state.uri.path, '/eula');

    await _acceptGates(tester, eula, guidelines, held: CommunityFeedScreen);

    await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
  });

  group('B9 a cold link while state loads shows the loading screen, then '
      'opens once loading ends', () {
    final rows = [
      (
        name: 'auth restoring',
        setUp: () {
          final auth = RestoringAuthProvider(signedInDid: 'did:plc:alice');
          return (
            auth: auth as AuthProvider?,
            eula: SettableEulaProvider(hasAccepted: true),
            guidelines: SettableGuidelinesProvider(hasAccepted: true),
            finishLoading: auth.finishRestore,
          );
        },
      ),
      (
        name: 'EULA loading',
        setUp: () {
          final eula = SettableEulaProvider(isLoading: true);
          return (
            auth: null as AuthProvider?,
            eula: eula,
            guidelines: SettableGuidelinesProvider(hasAccepted: true),
            finishLoading: () => eula.finishLoading(hasAccepted: true),
          );
        },
      ),
      (
        name: 'guidelines loading',
        setUp: () {
          final guidelines = SettableGuidelinesProvider(isLoading: true);
          return (
            auth: null as AuthProvider?,
            eula: SettableEulaProvider(hasAccepted: true),
            guidelines: guidelines,
            finishLoading: () => guidelines.finishLoading(hasAccepted: true),
          );
        },
      ),
    ];
    for (final row in rows) {
      testWidgets(row.name, (tester) async {
        final state = row.setUp();
        final harness = await _arrive(
          tester,
          _communityLink,
          delivery: LinkDelivery.cold,
          build: () => _harness(
            tester,
            auth: state.auth,
            eula: state.eula,
            guidelines: state.guidelines,
          ),
          afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        state.finishLoading();
        await holdRouterFrames(tester);

        await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
      });
    }
  });

  group('B10 a link behind the EULA gate opens once after the EULA and the '
      'guidelines are accepted', () {
    for (final delivery in LinkDelivery.values) {
      testWidgets(delivery.name, (tester) async {
        final eula = SettableEulaProvider();
        final guidelines = SettableGuidelinesProvider();
        final harness = await _arrive(
          tester,
          _communityLink,
          delivery: delivery,
          onEula: true,
          build: () => _harness(tester, eula: eula, guidelines: guidelines),
          afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
        );

        await _acceptGates(tester, eula, guidelines, held: CommunityFeedScreen);

        await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
      });
    }
  });

  testWidgets('B11 a link behind the EULA gate still opens after CovesApp '
      'builds a new router', (tester) async {
    useShellViewport(tester, const Size(590, 1200));
    setColdLink(tester, _communityLink);
    final eula = SettableEulaProvider();
    final guidelines = SettableGuidelinesProvider();
    final harness = _harness(tester, eula: eula, guidelines: guidelines);

    Widget app(Key key) => MultiProvider(
      providers: [
        ...routerShellProviders(
          auth: harness.auth,
          api: harness.shell.api,
          feeds: harness.feeds,
          notificationPreferencesChangeSignal: harness.signal,
          signInTracker: harness.signInTracker,
        ),
        ChangeNotifierProvider<EulaProvider>.value(value: eula),
        ChangeNotifierProvider<CommunityGuidelinesProvider>.value(
          value: guidelines,
        ),
        Provider<PendingLinkDestination>.value(
          value: harness.pendingDestination,
        ),
      ],
      child: CovesApp(key: key),
    );

    await tester.pumpWidget(app(const ValueKey('first')));
    await holdRouterFrames(
      tester,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );
    expect(find.byType(EulaScreen), findsOneWidget);

    // The new router starts on /eula, so only the kept destination can
    // bring the link back.
    tester.platformDispatcher.defaultRouteNameTestValue = '/eula';
    await tester.pumpWidget(app(const ValueKey('second')));
    await holdRouterFrames(
      tester,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );

    await _acceptGates(tester, eula, guidelines, held: CommunityFeedScreen);

    expect(_built(CommunityFeedScreen), findsOneWidget);
    final router = GoRouter.of(
      tester.element(find.byType(CommunityFeedScreen)),
    );
    await expectOpenedOnce(tester, router, CommunityFeedScreen);
  });

  group('B12 signed out with both gates accepted, a link opens without a '
      'sign-in prompt', () {
    for (final delivery in LinkDelivery.values) {
      testWidgets(delivery.name, (tester) async {
        final harness = await _arrive(
          tester,
          _communityLink,
          delivery: delivery,
          build: () => _harness(tester, signedIn: false),
        );

        expect(harness.auth.isAuthenticated, isFalse);
        expect(find.byType(CommunityFeedScreen), findsOneWidget);
        _expectNotBuilt(LoginScreen);
      });
    }
  });

  group('B13 of two links behind the EULA gate, only the second opens', () {
    for (final first in LinkDelivery.values) {
      testWidgets('${first.name} then warm', (tester) async {
        final eula = SettableEulaProvider();
        final guidelines = SettableGuidelinesProvider();
        final harness = await _arrive(
          tester,
          _communityLink,
          delivery: first,
          onEula: true,
          build: () => _harness(tester, eula: eula, guidelines: guidelines),
          afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
        );
        await deliverWarmLink(
          tester,
          _profileLink,
          afterEachPump: () {
            _expectNotBuilt(CommunityFeedScreen);
            _expectNotBuilt(ProfileScreen);
          },
        );

        await _acceptGates(tester, eula, guidelines, held: CommunityFeedScreen);
        _expectNotBuilt(CommunityFeedScreen);

        expect(_built(ProfileScreen), findsOneWidget);
        expect(
          tester.widget<ProfileScreen>(find.byType(ProfileScreen)).actor,
          'alice.coves.social',
        );
        await expectOpenedOnce(tester, harness.router, ProfileScreen);
        _expectNotBuilt(CommunityFeedScreen);
      });
    }
  });
}
