import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/feed_state.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/community_subscription_provider.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/providers/notification_preferences_change_signal.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/create_post_screen.dart';
import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/services/comment_service.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/profile_cache.dart';
import 'package:coves_flutter/services/viewer_state_hydrator.dart';
import 'package:coves_flutter/services/vote_service.dart';
import 'package:coves_flutter/widgets/icons/app_icons.dart';
import 'package:coves_flutter/widgets/sign_in_dialog.dart';
import 'package:coves_flutter/widgets/squish_on_press.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../test_helpers/bluesky_import_test_helpers.dart';
import '../test_helpers/community_feed_harness.dart' show buildFeedTestPost;
import '../test_helpers/fake_providers.dart'
    show
        notificationPreferencesRegistration,
        notificationsListRegistration,
        unchangingSessionKey,
        unreadNotificationCountRegistration,
        viewerAuthorityRegistration;
import '../test_helpers/first_sign_in_test_helpers.dart';

// Fake AuthProvider for testing (see test/widgets/feed_screen_test.dart).
// Unauthenticated by default: FeedScreen shows the Discover empty state and
// ProfileScreen shows the sign-in prompt, so no network is touched. A test
// that uses the Create tab sets [signedIn] first, since a guest's tap on
// Create asks them to sign in instead of opening the composer.
class FakeAuthProvider extends AuthProvider {
  bool signedIn = false;

  @override
  bool get isAuthenticated => signedIn;

  @override
  String? get did => signedIn ? 'did:plc:shellviewer' : null;

  @override
  bool get isLoading => false;
}

// Fake VoteProvider for testing
class FakeVoteProvider extends VoteProvider {
  FakeVoteProvider()
    : super(
        voteService: VoteService(
          sessionKeyOf: () => null,
          sessionGetter: () async => null,
          didGetter: () => null,
        ),
        authProvider: FakeAuthProvider(),
      );

  @override
  bool isLiked(String postUri) => false;
}

// Fake CommunitySubscriptionProvider that never touches the network
class FakeCommunitySubscriptionProvider extends CommunitySubscriptionProvider {
  FakeCommunitySubscriptionProvider({required super.authProvider})
    : super(apiService: CovesApiService(sessionKeyOf: () => null));

  @override
  Future<void> loadSubscribedCommunities() async {
    // No-op for testing - avoids network calls and pending timers
  }
}

// Fake MultiFeedProvider that never touches the network
class FakeMultiFeedProvider extends MultiFeedProvider {
  FakeMultiFeedProvider(super.authProvider)
    : super(
        apiService: CovesApiService(sessionKeyOf: () => null),
        postChangeBroadcast: PostChangeBroadcast(),
        sessionKeyOf: unchangingSessionKey,
      );

  FeedState discover = FeedState.initial();

  @override
  FeedState getState(FeedType type) =>
      type == FeedType.discover ? discover : FeedState.initial();

  @override
  Future<void> loadFeed(FeedType type, {bool refresh = false}) async {}

  @override
  Future<void> retry(FeedType type) async {}

  @override
  Future<void> loadMore(FeedType type) async {}

  @override
  void saveScrollPosition(FeedType type, double position) {}
}

void main() {
  group('MainShellScreen system back matrix', () {
    late FakeAuthProvider fakeAuthProvider;
    late FakeMultiFeedProvider fakeFeedProvider;
    late FakeVoteProvider fakeVoteProvider;
    late CommunitySubscriptionProvider subscriptionProvider;
    late BlockProvider blockProvider;
    late ProfileCache profileCache;
    late GlobalKey<NavigatorState> navigatorKey;

    setUp(() {
      fakeAuthProvider = FakeAuthProvider();
      fakeFeedProvider = FakeMultiFeedProvider(fakeAuthProvider);
      fakeVoteProvider = FakeVoteProvider();
      subscriptionProvider = FakeCommunitySubscriptionProvider(
        authProvider: fakeAuthProvider,
      );
      blockProvider = BlockProvider(
        apiService: CovesApiService(sessionKeyOf: () => null),
        authProvider: fakeAuthProvider,
      );
      profileCache = ProfileCache(fakeAuthProvider);
      navigatorKey = GlobalKey<NavigatorState>();
    });

    tearDown(() {
      subscriptionProvider.dispose();
      blockProvider.dispose();
      profileCache.dispose();
      fakeVoteProvider.dispose();
      fakeFeedProvider.dispose();
      fakeAuthProvider.dispose();
    });

    /// Pumps a base route and pushes MainShellScreen on top of it, so a
    /// successful system back visibly pops (back to the base route) while a
    /// blocked back leaves the shell in place.
    Future<void> pumpShell(
      WidgetTester tester, {
      bool useAppTheme = false,
    }) async {
      final apiService = CovesApiService(sessionKeyOf: () => null);
      // Force the phone layout (bottom navigation bar): shortestSide < 600
      tester.view.physicalSize = const Size(540, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<CovesApiService>(
              create: (_) => apiService,
              dispose: (_, service) => service.dispose(),
            ),
            ChangeNotifierProvider<AuthProvider>.value(value: fakeAuthProvider),
            // App-level dependencies of the Notifications and Profile tabs
            ChangeNotifierProvider<NotificationPreferencesChangeSignal>(
              create: (_) => NotificationPreferencesChangeSignal(),
            ),
            viewerAuthorityRegistration(
              auth: fakeAuthProvider,
              apiService: apiService,
            ),
            unreadNotificationCountRegistration(
              auth: fakeAuthProvider,
              apiService: apiService,
            ),
            notificationsListRegistration(
              auth: fakeAuthProvider,
              apiService: apiService,
            ),
            notificationPreferencesRegistration(
              auth: fakeAuthProvider,
              apiService: apiService,
            ),
            ChangeNotifierProvider<MultiFeedProvider>.value(
              value: fakeFeedProvider,
            ),
            ChangeNotifierProvider<VoteProvider>.value(value: fakeVoteProvider),
            ChangeNotifierProvider<CommunitySubscriptionProvider>.value(
              value: subscriptionProvider,
            ),
            ChangeNotifierProvider<BlockProvider>.value(value: blockProvider),
            // App-level dependencies the Profile tab builds its own
            // UserProfileProvider from
            Provider<CommentService>(
              create: (_) => CommentService(sessionKeyOf: () => null),
            ),
            Provider<ViewerStateHydrator>(
              create: (_) => ViewerStateHydrator(
                authProvider: fakeAuthProvider,
                voteProvider: fakeVoteProvider,
              ),
            ),
            Provider<ProfileCache>.value(value: profileCache),
            Provider<PostChangeBroadcast>(create: (_) => PostChangeBroadcast()),
            blueskyImportOfferRegistration(
              auth: fakeAuthProvider,
              apiService: apiService,
            ),
            firstSignInRegistration(
              auth: fakeAuthProvider,
              apiService: apiService,
            ),
          ],
          child: MaterialApp(
            theme: useAppTheme ? AppTheme.light : null,
            darkTheme: useAppTheme ? AppTheme.dark : null,
            navigatorKey: navigatorKey,
            home: const Scaffold(body: Text('base route')),
          ),
        ),
      );

      unawaited(
        navigatorKey.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const MainShellScreen()),
        ),
      );
      await tester.pump();
      // Let post-frame loads (communities/profile) resolve to error/empty
      // states against the test HTTP client
      await tester.pump(const Duration(seconds: 1));
    }

    /// Taps a bottom-nav item by its Semantics label ('Home', 'Create', ...)
    Future<void> tapNavItem(WidgetTester tester, String label) async {
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == label,
        ),
      );
      await tester.pump();
    }

    /// Simulates the Android system back button (same path as a real
    /// hardware/gesture back: WidgetsApp -> root navigator maybePop).
    Future<void> systemBack(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pump();
      // Let a potential route pop transition run to completion (the zoom
      // page transition takes 500ms)
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump();
    }

    /// The shell's tab IndexedStack (the first one under MainShellScreen -
    /// DropdownButton in the composer owns a nested IndexedStack of its own)
    int stackIndex(WidgetTester tester) {
      final stack = tester.widget<IndexedStack>(
        find
            .descendant(
              of: find.byType(MainShellScreen),
              matching: find.byType(IndexedStack),
            )
            .first,
      );
      return stack.index!;
    }

    Future<void> dirtyComposer(WidgetTester tester) async {
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Unsaved draft',
      );
      await tester.pump();
    }

    testWidgets('status bar follows theme changes across shell tabs', (
      tester,
    ) async {
      fakeAuthProvider.signedIn = true;
      profileCache.put(
        UserProfile(did: fakeAuthProvider.did!, handle: 'viewer.coves.test'),
      );
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      final platform = tester.platformDispatcher
        ..platformBrightnessTestValue = Brightness.dark;
      addTearDown(platform.clearPlatformBrightnessTestValue);
      await pumpShell(tester, useAppTheme: true);

      for (final mode in [Brightness.light, Brightness.dark]) {
        await tapNavItem(tester, 'Me');
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(SliverAppBar), findsOneWidget);
        platform.platformBrightnessTestValue = mode;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final icons = mode == Brightness.light
            ? Brightness.dark
            : Brightness.light;

        void expectStatusBar(String tab) {
          // Sample where the engine reads the visible status bar style.
          final style = tester.binding.renderViews.single.debugLayer!
              .find<SystemUiOverlayStyle>(const Offset(270, 12));
          expect(style?.statusBarIconBrightness, icons, reason: tab);
          expect(style?.statusBarBrightness, mode, reason: tab);
        }

        expectStatusBar('Me');
        for (final tab in ['Home', 'Communities']) {
          await tapNavItem(tester, tab);
          await tester.pump(const Duration(milliseconds: 500));
          expectStatusBar(tab);
        }
      }
    });

    testWidgets(
      'reduced motion returns to the top on the first Home retap frame',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        fakeFeedProvider.discover = FeedState(
          posts: List.generate(
            12,
            (index) =>
                buildFeedTestPost(rkey: 'post$index', title: 'Post $index'),
          ),
          hasMore: false,
        );
        await pumpShell(tester);

        final controller =
            tester.widget<ListView>(find.byType(ListView)).controller!
              ..jumpTo(300);
        await tester.pumpAndSettle();
        expect(controller.offset, 300);
        await tapNavItem(tester, 'Home');
        expect(controller.offset, 0);
      },
    );

    testWidgets('reduced motion switches feed pages and navigation colors '
        'on the first frame', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      fakeAuthProvider.signedIn = true;
      await pumpShell(tester);

      final controller = tester
          .widget<PageView>(find.byType(PageView))
          .controller!;
      expect(controller.page, 0);
      await tester.tap(find.text('Subscribed'));
      await tester.pump();
      expect(controller.page, 1);
      expect(fakeFeedProvider.currentFeedType, FeedType.forYou);

      Color tint(String label) => tester
          .widget<AppIcon>(
            find.descendant(
              of: find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics && widget.properties.label == label,
              ),
              matching: find.byType(AppIcon),
            ),
          )
          .color;
      final selected = tint('Home');
      final unselected = tint('Communities');
      expect(selected, isNot(unselected));
      await tapNavItem(tester, 'Communities');
      expect(tint('Home'), unselected);
      expect(tint('Communities'), selected);
      await tester.pumpAndSettle();
    });

    testWidgets('every bottom-nav item squishes on press', (tester) async {
      await pumpShell(tester);
      for (final label in [
        'Home',
        'Communities',
        'Create',
        'Notifications',
        'Me',
      ]) {
        expect(
          find.descendant(
            of: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.label == label,
            ),
            matching: find.byType(SquishOnPress),
          ),
          findsOneWidget,
          reason: label,
        );
      }
    });

    testWidgets('Home tab: back pops normally (exits the shell)', (
      tester,
    ) async {
      await pumpShell(tester);
      expect(stackIndex(tester), 0);

      await systemBack(tester);

      expect(find.byType(MainShellScreen), findsNothing);
      expect(find.text('base route'), findsOneWidget);
    });

    for (final (label, index) in [
      ('Communities', 1),
      ('Create', 2),
      ('Notifications', 3),
      ('Me', 4),
    ]) {
      testWidgets('$label tab: back switches to the Home tab, and a second '
          'back pops', (tester) async {
        // Only a signed-in viewer can open the Create tab.
        fakeAuthProvider.signedIn = label == 'Create';
        await pumpShell(tester);

        await tapNavItem(tester, label);
        expect(stackIndex(tester), index);

        await systemBack(tester);

        expect(find.byType(MainShellScreen), findsOneWidget);
        expect(find.text('base route'), findsNothing);
        expect(stackIndex(tester), 0);

        await systemBack(tester);

        expect(find.byType(MainShellScreen), findsNothing);
        expect(find.text('base route'), findsOneWidget);
      });
    }

    testWidgets('Create tab + dirty composer: back switches to Home and the '
        'draft stays alive', (tester) async {
      fakeAuthProvider.signedIn = true;
      await pumpShell(tester);

      await tapNavItem(tester, 'Create');
      await dirtyComposer(tester);

      await systemBack(tester);

      expect(find.byType(MainShellScreen), findsOneWidget);
      expect(stackIndex(tester), 0);

      await tapNavItem(tester, 'Create');
      expect(find.text('Unsaved draft'), findsOneWidget);

      // Runs out timers still pending once the signed-in shell unmounts.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('guest on the Communities tab taps Create and cancels the '
        'sign-in prompt: the Communities tab stays and no composer opens', (
      tester,
    ) async {
      await pumpShell(tester);
      await tapNavItem(tester, 'Communities');
      expect(stackIndex(tester), 1);

      await tapNavItem(tester, 'Create');
      // Let the dialog's entrance run.
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(SignInDialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SignInDialog),
          matching: find.text('You need to sign in to create posts.'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(SignInDialog), findsNothing);
      expect(stackIndex(tester), 1);
      expect(find.byType(CreatePostScreen, skipOffstage: false), findsNothing);
    });

    testWidgets('route pushed over a non-Home tab: back pops that route '
        'first and keeps the tab', (tester) async {
      await pumpShell(tester);

      await tapNavItem(tester, 'Communities');
      unawaited(
        navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('pushed route')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('pushed route'), findsOneWidget);

      await systemBack(tester);

      expect(find.text('pushed route'), findsNothing);
      expect(find.byType(MainShellScreen), findsOneWidget);
      expect(stackIndex(tester), 1);

      await systemBack(tester);

      expect(find.byType(MainShellScreen), findsOneWidget);
      expect(stackIndex(tester), 0);
    });
  });
}
