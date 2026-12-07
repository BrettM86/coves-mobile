import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/main.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/notification.dart';
import 'package:coves_flutter/models/notification_preferences.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/community_guidelines_provider.dart';
import 'package:coves_flutter/providers/display_preferences_provider.dart';
import 'package:coves_flutter/providers/eula_provider.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/providers/notification_preferences_change_signal.dart';
import 'package:coves_flutter/providers/sign_in_progress_tracker.dart';
import 'package:coves_flutter/providers/unread_notification_count_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/screens/settings/settings_screen.dart';
import 'package:coves_flutter/services/comment_service.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/utils/pending_link_destination.dart';
import 'package:coves_flutter/utils/platform_link_routing.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import 'bluesky_import_test_helpers.dart';
import 'fake_providers.dart';
import 'first_sign_in_test_helpers.dart';
import 'reply_notification_fixture.dart';
import 'sign_in_flow_fakes.dart';
import 'test_mocks.dart';

void useShellViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Finder phoneNavItem(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is Semantics &&
      (widget.properties.label?.startsWith(label) ?? false),
);

/// The app-level shell registrations used beneath the production router.
List<SingleChildWidget> routerShellProviders({
  required AuthProvider auth,
  required CovesApiService api,
  required MultiFeedProvider feeds,
  NotificationPreferencesChangeSignal? notificationPreferencesChangeSignal,
  SignInProgressTracker? signInTracker,
}) => [
  ...profileScreenProviders(
    auth: auth,
    apiService: api,
    commentService: MockCommentService(),
    notificationPreferencesChangeSignal: notificationPreferencesChangeSignal,
    signInTracker: signInTracker,
  ),
  ChangeNotifierProvider<MultiFeedProvider>.value(value: feeds),
  ChangeNotifierProvider<DisplayPreferencesProvider>(
    create: (_) => DisplayPreferencesProvider(),
  ),
  // Per-post comment threads, as lib/main.dart registers them; a loaded
  // post detail screen reads it.
  Provider<CommentsProviderCache>(
    create: (context) => CommentsProviderCache(
      authProvider: auth,
      voteProvider: context.read<VoteProvider>(),
      commentService: context.read<CommentService>(),
      apiService: api,
    ),
    dispose: (_, cache) => cache.dispose(),
  ),
];

/// Shared shell dependencies; pending pages are completed explicitly by tests.
class NotificationsShellHarness {
  NotificationsShellHarness({
    required this.count,
    this.pendingPages = false,
    this.notificationPreferencesChangeSignal,
  }) {
    when(api.getUnreadCount()).thenAnswer((_) async => count);
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    stubNoBlueskyProfileImport(api);
    stubNoFirstSignIn(api);
    when(api.updateNotificationsSeen(seenAt: anyNamed('seenAt')))
        .thenAnswer((call) async {
          seenAt.add(call.namedArguments[#seenAt] as String);
        });
    when(api.listNotifications(cursor: anyNamed('cursor'))).thenAnswer((call) {
      cursors.add(call.namedArguments[#cursor] as String?);
      requestDids.add(auth.did);
      final response = Completer<NotificationPage>();
      pages.add(response);
      if (!pendingPages) {
        response.complete(
          NotificationPage.fromJson({
            'notifications': <Map<String, dynamic>>[],
            'cursor': null,
          }),
        );
      }
      return response.future;
    });
    when(
      api.getDiscover(
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => TimelineResponse(feed: const []));
    when(
      api.getTimeline(
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => TimelineResponse(feed: const []));
    when(
      api.listCommunities(
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
        sort: anyNamed('sort'),
        subscribed: anyNamed('subscribed'),
      ),
    ).thenAnswer((_) async => CommunitiesResponse(communities: const []));
    when(api.getProfile(actor: 'did:plc:alice')).thenAnswer(
      (_) async => UserProfile(did: 'did:plc:alice', handle: 'alice.test'),
    );
    when(
      api.getAuthorPosts(
        actor: 'did:plc:alice',
        filter: anyNamed('filter'),
        community: anyNamed('community'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => TimelineResponse(feed: const []));
  }

  int count;
  final bool pendingPages;
  final NotificationPreferencesChangeSignal?
  notificationPreferencesChangeSignal;
  final auth = FakeAuthProvider(signedInDid: 'did:plc:alice');
  final api = MockCovesApiService();
  final pages = <Completer<NotificationPage>>[];
  final cursors = <String?>[];

  /// The signed-in DID when each `listNotifications` was sent.
  final requestDids = <String?>[];
  final seenAt = <String>[];

  /// Mounts the shell; [extraProviders] are registered beneath the
  /// app-level ones, so they can read them.
  Future<void> mount(
    WidgetTester tester, {
    List<SingleChildWidget> extraProviders = const [],
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ...profileScreenProviders(
            auth: auth,
            apiService: api,
            commentService: MockCommentService(),
            notificationPreferencesChangeSignal:
                notificationPreferencesChangeSignal,
          ),
          ...extraProviders,
        ],
        child: MaterialApp(theme: AppTheme.dark, home: const MainShellScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    auth.dispose();
  }
}

const notificationRootUri =
    'at://did:plc:writer/social.coves.community.post/root';

NotificationPage notificationRows(List<(String, String)> rows) =>
    NotificationPage.fromJson({
      'notifications': [
        for (final (suffix, sortAt) in rows)
          replyNotificationWireFor(
            recordUri:
                'at://did:plc:writer/social.coves.community.comment/$suffix',
            rootUri: notificationRootUri,
          )..['sortAt'] = sortAt,
      ],
      'cursor': null,
    });

/// Pumps the frames a router change takes to settle; [afterEachPump] runs
/// after every one, for assertions that must hold at each step.
Future<void> holdRouterFrames(
  WidgetTester tester, {
  void Function()? afterEachPump,
}) async {
  Future<void> pump([Duration? duration]) async {
    await tester.pump(duration);
    afterEachPump?.call();
  }

  await pump();
  await pump(const Duration(milliseconds: 400));
  await pump(const Duration(milliseconds: 400));
  for (var frame = 0; frame < 4; frame++) {
    await pump();
  }
}

/// Production router over shared shell dependencies, with controllable pages.
class NotificationsRouterHarness {
  /// [allowExternalRawRoutes] false builds the release router.
  ///
  /// [auth], [eula] and [guidelines] replace the defaults (the shell's
  /// signed-in fake, both acceptances given); the harness disposes them.
  /// [signedIn] applies to the default auth only. The router and the
  /// provider tree share one [pendingDestination] and one [signInTracker],
  /// as the app does.
  NotificationsRouterHarness({
    int count = 0,
    bool signedIn = true,
    bool allowExternalRawRoutes = !kReleaseMode,
    AuthProvider? auth,
    EulaProvider? eula,
    CommunityGuidelinesProvider? guidelines,
    PendingLinkDestination? pendingDestination,
    SignInProgressTracker? signInTracker,
  }) : shell = NotificationsShellHarness(count: count, pendingPages: true),
       eula = eula ?? AcceptedEulaProvider(),
       guidelines = guidelines ?? AcceptedGuidelinesProvider(),
       pendingDestination = pendingDestination ?? PendingLinkDestination(),
       signInTracker = signInTracker ?? SignInProgressTracker() {
    if (!signedIn) {
      shell.auth.setSignedInDid(null);
    }
    this.auth = auth ?? shell.auth;
    feeds = IdleFeedProvider(this.auth, apiService: shell.api);
    router = createRouter(
      this.auth,
      this.eula,
      this.guidelines,
      pendingDestination: this.pendingDestination,
      signInTracker: this.signInTracker,
    );
    routerConfig = platformLinkRouterConfig(
      router,
      allowExternalRawRoutes: allowExternalRawRoutes,
    );
    provideDummy<PostGetResult>(const PostGetNotFound(notificationRootUri));
    when(shell.api.getPost(notificationRootUri))
        .thenAnswer((_) async => const PostGetNotFound(notificationRootUri));
  }

  final NotificationsShellHarness shell;
  final signal = NotificationPreferencesChangeSignal();

  /// The auth the router and the provider tree use: the constructor's, or
  /// the shell's fake.
  late final AuthProvider auth;
  final EulaProvider eula;
  final CommunityGuidelinesProvider guidelines;
  final PendingLinkDestination pendingDestination;
  final SignInProgressTracker signInTracker;
  late final IdleFeedProvider feeds;
  late final GoRouter router;

  /// [router] with platform links resolved as in the app.
  late final RouterConfig<RouteMatchList> routerConfig;
  final settingsPuts = <Completer<NotificationPreferences>>[];

  void stubSettings() {
    when(shell.api.getNotificationPreferences()).thenAnswer(
      (_) async => const NotificationPreferences(
        postReply: true,
        commentReply: false,
        mention: true,
        upvote: false,
      ),
    );
    when(
      shell.api.putNotificationPreferences(
        postReply: anyNamed('postReply'),
        commentReply: anyNamed('commentReply'),
        mention: anyNamed('mention'),
        upvote: anyNamed('upvote'),
      ),
    ).thenAnswer((_) {
      final response = Completer<NotificationPreferences>();
      settingsPuts.add(response);
      return response.future;
    });
  }

  Future<void> openSettings(WidgetTester tester) async {
    unawaited(router.push('/settings'));
    await holdRouterFrames(tester);
    expect(router.state.uri.path, '/settings');
    expect(find.byType(SettingsScreen), findsOneWidget);
  }

  UnreadNotificationCountProvider countProvider(WidgetTester tester) => tester
      .element(find.byType(MainShellScreen, skipOffstage: false))
      .read<UnreadNotificationCountProvider>();

  /// Mounts at /feed; [keepInitialLocation] keeps the platform's initial
  /// location instead (a cold start on a link). [extraProviders] are
  /// registered beneath the app-level ones. With [keepInitialLocation],
  /// [afterEachPump] runs after every frame of the mount.
  Future<void> mount(
    WidgetTester tester, {
    bool keepInitialLocation = false,
    List<SingleChildWidget> extraProviders = const [],
    void Function()? afterEachPump,
  }) async {
    useShellViewport(tester, const Size(590, 1200));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ...routerShellProviders(
            auth: auth,
            api: shell.api,
            feeds: feeds,
            notificationPreferencesChangeSignal: signal,
            signInTracker: signInTracker,
          ),
          ...extraProviders,
        ],
        child: MaterialApp.router(
          theme: AppTheme.dark,
          routerConfig: routerConfig,
        ),
      ),
    );
    if (keepInitialLocation) {
      afterEachPump?.call();
      await holdRouterFrames(tester, afterEachPump: afterEachPump);
      return;
    }
    router.go('/feed');
    await holdRouterFrames(tester);
    expect(router.state.uri.path, '/feed');
    expect(find.byType(MainShellScreen), findsOneWidget);
  }

  Future<void> select(WidgetTester tester, String label) async {
    await tester.tap(phoneNavItem(label));
    await holdRouterFrames(tester);
  }

  Future<void> showPage(
    WidgetTester tester,
    int index,
    List<(String, String)> rows,
  ) async {
    shell.pages[index].complete(notificationRows(rows));
    await holdRouterFrames(tester);
    for (final (suffix, _) in rows) {
      expect(
        find.text('at://did:plc:writer/social.coves.community.comment/$suffix'),
        findsOneWidget,
      );
    }
  }

  Future<void> pushPost(WidgetTester tester) async {
    unawaited(router.push('/post/${Uri.encodeComponent(notificationRootUri)}'));
    await holdRouterFrames(tester);
    expect(
      router.state.uri.toString(),
      '/post/at%3A%2F%2Fdid%3Aplc%3Awriter%2Fsocial.coves.community.post%2Froot',
    );
  }

  Future<void> pop(WidgetTester tester) async {
    router.pop();
    await holdRouterFrames(tester);
    expect(router.state.uri.path, '/feed');
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    feeds.dispose();
    guidelines.dispose();
    eula.dispose();
    signInTracker.dispose();
    if (!identical(auth, shell.auth)) {
      auth.dispose();
    }
    shell.auth.dispose();
    signal.dispose();
  }
}
