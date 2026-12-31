import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'config/oauth_config.dart';
import 'constants/app_theme.dart';
import 'constants/app_typography.dart';
import 'models/community.dart';
import 'providers/auth_provider.dart';
import 'providers/block_provider.dart';
import 'providers/bluesky_profile_import_offer_provider.dart';
import 'providers/community_guidelines_provider.dart';
import 'providers/community_subscription_provider.dart';
import 'providers/display_preferences_provider.dart';
import 'providers/eula_provider.dart';
import 'providers/first_sign_in_provider.dart';
import 'providers/multi_feed_provider.dart';
import 'providers/notification_preferences_change_signal.dart';
import 'providers/notification_preferences_provider.dart';
import 'providers/notifications_list_provider.dart';
import 'providers/saves_provider.dart';
import 'providers/sign_in_progress_tracker.dart';
import 'providers/unread_notification_count_provider.dart';
import 'providers/viewer_authority_provider.dart';
import 'providers/vote_provider.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/signup_screen.dart';
import 'screens/community/community_feed_screen.dart';
import 'screens/community/create_community_screen.dart';
import 'screens/community/mod_tools_screen.dart';
import 'screens/community_guidelines_screen.dart';
import 'screens/eula_screen.dart';
import 'screens/home/communities_admin_panel.dart';
import 'screens/home/global_search.dart';
import 'screens/home/main_shell_screen.dart';
import 'screens/home/post_detail_loader.dart';
import 'screens/home/profile_screen.dart';
import 'screens/landing_screen.dart';
import 'screens/moderation/modlog_screen.dart';
import 'screens/saved_screen.dart';
import 'screens/settings/settings_screen.dart';
import 'services/comment_change_broadcast.dart';
import 'services/comment_service.dart';
import 'services/comments_provider_cache.dart';
import 'services/coves_api_service.dart';
import 'services/link_sharer.dart';
import 'services/media_saver.dart';
import 'services/post_change_broadcast.dart';
import 'services/profile_cache.dart';
import 'services/seen_reporter.dart';
import 'services/streamable_service.dart';
import 'services/viewer_state_hydrator.dart';
import 'services/vote_service.dart';
import 'theme/coves_palette.dart';
import 'utils/app_route_observer.dart';
import 'utils/image_preparation.dart';
import 'utils/pending_link_destination.dart';
import 'utils/platform_link_routing.dart';
import 'utils/post_detail_route.dart';
import 'utils/route_information_observer_errors.dart';
import 'widgets/icons/lucide_paths.dart';
import 'widgets/loading_error_states.dart';

Future<void> main() async {
  // Prepared image files modified before this are from an earlier process.
  final processStart = DateTime.now();
  await SentryFlutter.init(
    (options) {
      options
        ..dsn = const String.fromEnvironment('SENTRY_DSN')
        ..tracesSampleRate = kDebugMode ? 1.0 : 0.2
        ..environment = kDebugMode ? 'development' : 'production'
        ..sendDefaultPii = false
        // Saved rows and their cards use private subject URIs as widget keys.
        ..reportViewHierarchyIdentifiers = false
        ..attachScreenshot = true
        // Kept from sentry 8.x; the API is flagged experimental in 9.x.
        // ignore: experimental_member_use
        ..attachViewHierarchy = true;
    },
    appRunner: () async {
      WidgetsFlutterBinding.ensureInitialized();

      // Sentry's FlutterError handler is installed before appRunner runs.
      // Default observers that fail to decode a non-UTF-8 platform link
      // report noise; go_router still routes the link.
      FlutterError.onError = dropRouteInformationObserverDecodeErrors(
        FlutterError.onError,
      );

      // Deletes converted images a killed earlier process left behind.
      unawaited(() async {
        try {
          await sweepStalePreparedImageFiles(
            directory: await getTemporaryDirectory(),
            processStart: processStart,
          );
        } on Exception {
          // No temp directory (MissingPlatformDirectoryException,
          // PlatformException): nothing to sweep.
        }
      }());

      // The design-system fonts are bundled, so their OFL text ships too.
      AppTypography.registerLicenses();
      LucidePaths.registerLicense();

      // Set system UI overlay style (Android navigation bar)
      SystemChrome.setSystemUIOverlayStyle(AppTheme.navigationBarStyle);

      runApp(await bootstrapCovesApp());
    },
  );
}

/// Initializes providers and services and returns the root app widget.
///
/// Extracted from [main] so integration tests can pump the real app without
/// [SentryFlutter.init], whose FlutterError.onError override the test
/// binding rejects. Mirrors the [createRouter] @visibleForTesting pattern.
@visibleForTesting
Future<Widget> bootstrapCovesApp() async {
  // The startup reads are independent (secure storage for the session,
  // shared_preferences for the acceptance flags and display settings), so
  // run them concurrently instead of paying for each one before the first
  // frame.
  // Feed cards measure their visibility for seen reporting; coalescing
  // updates over 100 ms keeps that cheap while scrolling and shifts the
  // one-second dwell by at most that much.
  VisibilityDetectorController.instance.updateInterval = const Duration(
    milliseconds: 100,
  );

  final authProvider = AuthProvider();
  final eulaProvider = EulaProvider();
  final communityGuidelinesProvider = CommunityGuidelinesProvider();
  final displayPreferencesProvider = DisplayPreferencesProvider();
  await Future.wait([
    _initializeGuarded(authProvider.initialize, phase: 'auth_initialization'),
    // Note: initialize() handles errors internally (fail-closed design)
    _initializeGuarded(eulaProvider.initialize, phase: 'eula_initialization'),
    _initializeGuarded(
      communityGuidelinesProvider.initialize,
      phase: 'community_guidelines_initialization',
    ),
    // A failed read keeps the defaults.
    _initializeGuarded(
      displayPreferencesProvider.initialize,
      phase: 'display_preferences_initialization',
    ),
  ]);

  // Single app-wide Coves API client (one Dio stack / connection pool).
  // Constructed once here and injected everywhere — providers via
  // constructor, widgets via Provider<CovesApiService>. Never construct
  // ad-hoc instances elsewhere: they would miss future auth wiring and
  // leak their Dio stack. This instance lives for the whole app and is
  // intentionally never disposed; CovesApiService.dispose() exists for
  // test-local instances only.
  Object? currentSessionKey() {
    final session = authProvider.session;
    return session == null
        ? null
        : (did: session.did, sessionId: session.sessionId);
  }

  final apiService = CovesApiService(
    sessionKeyOf: currentSessionKey,
    tokenGetter: authProvider.getAccessToken,
    tokenRefresher: authProvider.refreshToken,
    signOutHandler: authProvider.signOut,
  );
  final viewerAuthorityProvider = ViewerAuthorityProvider(
    apiService: apiService,
    authProvider: authProvider,
  );
  final unreadNotificationCountProvider = UnreadNotificationCountProvider(
    apiService: apiService,
    authProvider: authProvider,
  );
  final notificationsListProvider = NotificationsListProvider(
    apiService: apiService,
    authProvider: authProvider,
    sessionKeyOf: () => viewerAuthorityProvider.sessionKey,
    unreadNotificationCountProvider: unreadNotificationCountProvider,
  );

  // Initialize vote service with auth callbacks
  // Votes go through the Coves backend (which proxies to PDS with DPoP)
  // Includes token refresh and sign-out handlers for automatic 401 recovery
  final voteService = VoteService(
    sessionKeyOf: currentSessionKey,
    sessionGetter: () async => authProvider.session,
    didGetter: () => authProvider.did,
    tokenRefresher: authProvider.refreshToken,
    signOutHandler: authProvider.signOut,
  );

  // Initialize comment service with auth callbacks
  // Comments go through the Coves backend (which proxies to PDS with DPoP)
  final commentService = CommentService(
    sessionKeyOf: currentSessionKey,
    sessionGetter: () async => authProvider.session,
    tokenRefresher: authProvider.refreshToken,
    signOutHandler: authProvider.signOut,
  );

  // The feed stack is built here rather than lazily in the provider tree so
  // a restored session can start fetching its feeds before the first frame:
  // the request then overlaps runApp, the router redirect and the shell's
  // first layout instead of starting after them. All four live for the
  // whole app, like the API client above. Built after auth init so the
  // subscription provider's auth listener doesn't see the restore.
  final voteProvider = VoteProvider(
    voteService: voteService,
    authProvider: authProvider,
  );
  final subscriptionProvider = CommunitySubscriptionProvider(
    authProvider: authProvider,
    apiService: apiService,
  );
  // One hydrator for every fetch path that seeds viewer state (votes,
  // community subscriptions) from a response.
  final hydrator = ViewerStateHydrator(
    authProvider: authProvider,
    voteProvider: voteProvider,
    subscriptionProvider: subscriptionProvider,
  );
  final postChangeBroadcast = PostChangeBroadcast();
  final commentChangeBroadcast = CommentChangeBroadcast();
  final feedProvider = MultiFeedProvider(
    authProvider,
    apiService: apiService,
    postChangeBroadcast: postChangeBroadcast,
    hydrator: hydrator,
    sessionKeyOf: () => viewerAuthorityProvider.sessionKey,
  );
  // Only a signed-in user whose acceptances are done lands on /feed
  // directly; everyone else sees a gate or the landing screen first.
  if (authProvider.isAuthenticated &&
      eulaProvider.hasAccepted &&
      communityGuidelinesProvider.hasAccepted) {
    feedProvider.loadInitialFeeds();
  }

  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: authProvider),
      ChangeNotifierProvider.value(value: eulaProvider),
      ChangeNotifierProvider.value(value: communityGuidelinesProvider),
      // Outlive CovesApp.build, so a rebuilt router still follows a held
      // link and a sign-in outlives the screen that started it.
      Provider<PendingLinkDestination>(create: (_) => PendingLinkDestination()),
      ChangeNotifierProvider<SignInProgressTracker>(
        create: (_) => SignInProgressTracker(),
      ),
      ChangeNotifierProvider.value(value: displayPreferencesProvider),
      ChangeNotifierProvider.value(value: voteProvider),
      ChangeNotifierProvider(
        create: (_) => SavesProvider(
          apiService: apiService,
          authProvider: authProvider,
          postChangeBroadcast: postChangeBroadcast,
          commentChangeBroadcast: commentChangeBroadcast,
        ),
      ),
      // Expose the shared API client so screens/widgets can context.read it
      Provider<CovesApiService>.value(value: apiService),
      Provider<PostChangeBroadcast>.value(value: postChangeBroadcast),
      Provider<CommentChangeBroadcast>.value(value: commentChangeBroadcast),
      // Expose the shared comment service for per-screen profile providers
      Provider<CommentService>.value(value: commentService),
      ChangeNotifierProvider.value(value: subscriptionProvider),
      ChangeNotifierProvider.value(value: viewerAuthorityProvider),
      ChangeNotifierProvider.value(value: notificationsListProvider),
      ChangeNotifierProvider.value(value: unreadNotificationCountProvider),
      ChangeNotifierProvider(
        create: (_) => NotificationPreferencesChangeSignal(),
      ),
      // App-wide so a toggle queue outlives the Settings screen.
      ChangeNotifierProvider(
        create: (context) => NotificationPreferencesProvider(
          apiService: apiService,
          authProvider: authProvider,
          sessionKeyOf: () => viewerAuthorityProvider.sessionKey,
          unreadNotificationCountProvider: unreadNotificationCountProvider,
          changeSignal: context.read<NotificationPreferencesChangeSignal>(),
        ),
      ),
      ChangeNotifierProvider(
        create: (_) =>
            BlockProvider(apiService: apiService, authProvider: authProvider),
      ),
      Provider<ViewerStateHydrator>.value(value: hydrator),
      ChangeNotifierProvider.value(value: feedProvider),
      // CommentsProviderCache manages per-post CommentsProvider instances
      // with LRU eviction, cleared whenever the signed-in account changes
      Provider<CommentsProviderCache>(
        create: (_) => CommentsProviderCache(
          authProvider: authProvider,
          voteProvider: voteProvider,
          commentService: commentService,
          apiService: apiService,
          hydrator: hydrator,
          sessionKeyOf: () => viewerAuthorityProvider.sessionKey,
          commentChangeBroadcast: commentChangeBroadcast,
        ),
        dispose: (_, cache) => cache.dispose(),
      ),
      // One app-wide reporter of the signed-in viewer's seen and
      // clickthrough feed interactions, read by every feed card's
      // SeenTracker. Sends through the shared API client, which it never
      // disposes.
      Provider<SeenReporter>(
        create: (_) => _createSeenReporter(apiService, authProvider),
        dispose: (_, reporter) => _disposeSeenReporter(reporter, authProvider),
      ),
      // StreamableService for video embeds
      Provider<StreamableService>(create: (_) => StreamableService()),
      // Share sheet dispatch for outbound web links
      Provider<LinkSharer>(create: (_) => const SharePlusLinkSharer()),
      // MediaSaver for saving viewer images to the photo library
      Provider<MediaSaver>(create: (_) => GalMediaSaver()),
      // Profile cache shared by every profile screen's provider
      Provider<ProfileCache>(
        create: (_) => ProfileCache(authProvider),
        dispose: (_, cache) => cache.dispose(),
      ),
      // App-wide so the automatic Bluesky import offer is checked once per
      // signed-in session, whichever screen is showing.
      ChangeNotifierProvider(
        create: (context) => BlueskyProfileImportOfferProvider(
          apiService: apiService,
          authProvider: authProvider,
          sessionKeyOf: () => viewerAuthorityProvider.sessionKey,
          profileCache: context.read<ProfileCache>(),
        ),
      ),
      // App-wide so the first-sign-in flow is checked once per signed-in
      // session; the flow waits for the Bluesky import offer to settle.
      ChangeNotifierProvider(
        create: (_) => FirstSignInProvider(
          apiService: apiService,
          authProvider: authProvider,
          sessionKeyOf: () => viewerAuthorityProvider.sessionKey,
        ),
      ),
    ],
    child: const CovesApp(),
  );
}

/// Builds the app's [SeenReporter]: the viewer is the signed-in account and
/// generator uris come from the AppView's describeFeedGenerator. The reporter
/// is registered to flush when the app goes to the background and to drop
/// its queue whenever the account changes; [_disposeSeenReporter] undoes
/// both.
SeenReporter _createSeenReporter(
  CovesApiService apiService,
  AuthProvider authProvider,
) {
  final resolver = FeedGeneratorResolver(apiService.describeFeedGeneratorUris);
  final reporter = SeenReporter(
    send: (feedUri, interactions) =>
        apiService.sendInteractions(feed: feedUri, interactions: interactions),
    resolveFeed: resolver.resolve,
    viewer: () => authProvider.isAuthenticated ? authProvider.did : null,
  );
  WidgetsBinding.instance.addObserver(reporter);
  authProvider.addListener(reporter.viewerChanged);
  return reporter;
}

void _disposeSeenReporter(SeenReporter reporter, AuthProvider authProvider) {
  WidgetsBinding.instance.removeObserver(reporter);
  authProvider.removeListener(reporter.viewerChanged);
  reporter.dispose();
}

/// Runs one startup initializer, reporting (not rethrowing) its failure so
/// the others and app start still proceed - the user can retry login.
Future<void> _initializeGuarded(
  Future<void> Function() initialize, {
  required String phase,
}) async {
  try {
    await initialize();
  } on Exception catch (error, stackTrace) {
    await Sentry.captureException(
      error,
      stackTrace: stackTrace,
      withScope: (scope) {
        scope.setTag('phase', phase);
      },
    );
  }
}

class CovesApp extends StatefulWidget {
  const CovesApp({super.key});

  @override
  State<CovesApp> createState() => _CovesAppState();
}

class _CovesAppState extends State<CovesApp> {
  // One router for the app's lifetime: CovesApp rebuilds when display
  // preferences change, and a new router would drop the navigation stack.
  late final GoRouter _router = createRouter(
    context.read<AuthProvider>(),
    context.read<EulaProvider>(),
    context.read<CommunityGuidelinesProvider>(),
    pendingDestination: context.read<PendingLinkDestination>(),
    signInTracker: context.read<SignInProgressTracker>(),
  );
  late final RouterConfig<RouteMatchList> _routerConfig =
      platformLinkRouterConfig(_router);

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = context.select<DisplayPreferencesProvider, ThemeMode>(
      (display) => display.themeMode,
    );

    return MaterialApp.router(
      title: 'Coves',
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      builder: (context, child) => _SystemUiForTheme(
        brightness: Theme.of(context).brightness,
        child: child!,
      ),
      routerConfig: _routerConfig,
      restorationScopeId: 'app',
      debugShowCheckedModeBanner: false,
    );
  }
}

/// Applies the system bar style for [brightness] when it first builds and
/// whenever the brightness changes. Set once rather than through an
/// AnnotatedRegion, which would reassert itself every frame and override
/// screens that style the bars themselves, such as the zoomed image viewer.
class _SystemUiForTheme extends StatefulWidget {
  const _SystemUiForTheme({required this.brightness, required this.child});

  final Brightness brightness;
  final Widget child;

  @override
  State<_SystemUiForTheme> createState() => _SystemUiForThemeState();
}

class _SystemUiForThemeState extends State<_SystemUiForTheme> {
  @override
  void initState() {
    super.initState();
    _applyAfterFrame();
  }

  @override
  void didUpdateWidget(_SystemUiForTheme oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.brightness != widget.brightness) {
      _applyAfterFrame();
    }
  }

  // After the frame: compositing applies the visible AppBar's region, which
  // would replace a style set during build before it reaches the platform.
  void _applyAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        SystemChrome.setSystemUIOverlayStyle(
          AppTheme.systemUiOverlayStyleFor(widget.brightness),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Widget _postLinkBuilder(BuildContext context, GoRouterState state) {
  final params = state.pathParameters;
  final commentRkey = params['commentRkey'];
  return PostDetailLoader.byOwner(
    postLink: (owner: params['owner']!, rkey: params['rkey']!),
    commentLink: commentRkey == null
        ? null
        : (commenter: params['commenter'], commentRkey: commentRkey),
  );
}

// GoRouter configuration factory
@visibleForTesting
GoRouter createRouter(
  AuthProvider authProvider,
  EulaProvider eulaProvider,
  CommunityGuidelinesProvider guidelinesProvider, {
  PendingLinkDestination? pendingDestination,
  SignInProgressTracker? signInTracker,
}) {
  final pending = pendingDestination ?? PendingLinkDestination();
  // Platform links wait while auth state loads, behind either legal gate
  // (which also covers EULA and guidelines state loading: neither is
  // accepted until it has loaded), and during a sign-in.
  bool linksMustWait() =>
      authProvider.isLoading ||
      !eulaProvider.hasAccepted ||
      !guidelinesProvider.hasAccepted ||
      (signInTracker?.isInProgress ?? false);

  // A sign-in also sets the auth state loading, so only the legal gates
  // tell a wait for the sign-in apart from a wait for app state.
  bool linksWaitOnlyForSignIn() =>
      (signInTracker?.isInProgress ?? false) &&
      eulaProvider.hasAccepted &&
      guidelinesProvider.hasAccepted;

  // Screens a held link replaces rather than opens over.
  bool isGateOrWaitLocation(String path) =>
      path == '/eula' ||
      path == '/community-guidelines' ||
      path == platformLinkWaitLocation;

  // Sign-in screens that leave on their own once their sign-in succeeds.
  const signInPaths = {'/login', '/signup'};
  // Frames a held link waits for a sign-in screen to leave before it opens
  // over it anyway: a login screen covered by a dialog does not leave.
  const signInScreenLeaveFrameBound = 10;

  late final GoRouter router;
  var heldLinkReleasing = false;
  var signInScreenFramesLeft = 0;

  // Checks after each frame whether the held link can open, and pushes it
  // once it can. A signed-in user's sign-in screen leaves a few frames after
  // its sign-in finishes (a sign-up screen pops first, then the login
  // screen), and a push before that would be the route it pops, so the
  // link waits while a sign-in screen is the top route, for at most
  // [signInScreenLeaveFrameBound] frames. Navigating from a post-frame
  // callback keeps it out of the redirect that started the release.
  void releaseHeldLinkAfterFrame() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        // A sign-in or gate that started since then holds it again; the
        // redirect replaces the stack with it once a gate is passed. A link
        // that opened since then, or a redirect, took it.
        if (linksMustWait() ||
            !pending.holdsLinkOpeningOnTop ||
            router.routerDelegate.navigatorKey.currentState == null) {
          heldLinkReleasing = false;
          return;
        }
        final configuration = router.routerDelegate.currentConfiguration;
        final signInScreenOnTop =
            configuration.isNotEmpty &&
            signInPaths.contains(router.state.uri.path);
        if (signInScreenOnTop &&
            authProvider.isAuthenticated &&
            signInScreenFramesLeft > 0) {
          signInScreenFramesLeft--;
          releaseHeldLinkAfterFrame();
          return;
        }
        heldLinkReleasing = false;
        final held = pending.take()!;
        if (isGateOrWaitLocation(configuration.uri.path)) {
          router.go(held);
        } else {
          unawaited(router.push(held));
        }
      })
      ..scheduleFrame();
  }

  // Pushes a warm link held only for a sign-in over the current screen once
  // links can open, as a warm link that did not wait is pushed, so a
  // composer under the sign-in is kept and Back returns to it.
  void openHeldLinkOnTop() {
    if (heldLinkReleasing) {
      return;
    }
    heldLinkReleasing = true;
    signInScreenFramesLeft = signInScreenLeaveFrameBound;
    releaseHeldLinkAfterFrame();
  }

  router = GoRouter(
    observers: [appRouteObserver],
    routes: [
      GoRoute(path: '/', builder: (context, state) => const LandingScreen()),
      GoRoute(
        path: platformLinkWaitLocation,
        builder: (context, state) => Scaffold(
          backgroundColor: context.palette.canvas,
          body: Center(
            child: CircularProgressIndicator(color: context.palette.accent),
          ),
        ),
      ),
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(
        path: '/signup',
        // Opened from the landing screen, Log in replaces sign-up with
        // /login instead of returning a result to the landing screen.
        builder: (context, state) => SignupScreen(
          logInReplacesScreen: state.uri.queryParameters['from'] == 'landing',
        ),
      ),
      GoRoute(
        path: '/eula',
        builder: (context, state) {
          final viewOnly = state.uri.queryParameters['viewOnly'] == 'true';
          return EulaScreen(viewOnly: viewOnly);
        },
      ),
      GoRoute(
        path: '/community-guidelines',
        builder: (context, state) {
          final viewOnly = state.uri.queryParameters['viewOnly'] == 'true';
          return CommunityGuidelinesScreen(viewOnly: viewOnly);
        },
      ),
      GoRoute(
        path: '/feed',
        builder: (context, state) => const MainShellScreen(),
      ),
      GoRoute(
        path: '/search',
        builder: (context, state) => const GlobalSearchScreen(),
      ),
      GoRoute(
        path: '/modlog',
        builder: (context, state) {
          final subject = state.uri.queryParameters['subject'];
          final community = state.uri.queryParameters['community'];
          return ModlogScreen(
            subject: subject == null || subject.isEmpty ? null : subject,
            community: community == null || community.isEmpty
                ? null
                : community,
          );
        },
      ),
      GoRoute(path: '/saved', builder: (_, _) => const SavedScreen()),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(
        path: '/communities/create',
        builder: (_, _) => const CreateCommunityScreen(),
      ),
      GoRoute(
        path: '/admin/communities',
        builder: (_, _) => const CommunitiesAdminPanel(),
      ),
      GoRoute(
        path: '/profile/:actor',
        builder: (context, state) {
          final actor = state.pathParameters['actor']!;
          return ProfileScreen(actor: actor);
        },
      ),
      GoRoute(
        path: '/community/:identifier',
        builder: (context, state) {
          final identifier = state.pathParameters['identifier']!;
          final community = state.extra as CommunityView?;
          return CommunityFeedScreen(
            identifier: identifier,
            community: community,
            invitationMarker: state.uri.queryParameters['invitation'] == '1',
          );
        },
      ),
      GoRoute(
        path: '/community/:identifier/mod-tools',
        builder: (context, state) {
          final identifier = state.pathParameters['identifier']!;
          return ModToolsScreen(
            key: ValueKey(identifier),
            identifier: identifier,
            initialSection: state.uri.queryParameters['section'] == 'reports'
                ? ModToolsSection.reports
                : null,
          );
        },
      ),
      // Post and comment links (WebLinkParser): the loader resolves the
      // owner and commenter and finds the post by owner and record key.
      GoRoute(path: '/post/:owner/:rkey', builder: _postLinkBuilder),
      GoRoute(
        path: '/post/:owner/:rkey/comment/:commentRkey',
        builder: _postLinkBuilder,
      ),
      GoRoute(
        path: '/post/:owner/:rkey/comment/:commenter/:commentRkey',
        builder: _postLinkBuilder,
      ),
      GoRoute(
        path: '/post/:postUri',
        builder: (context, state) {
          // Fast path: the post and the session it was loaded under, passed
          // via state.extra (in-app navigation). The loader shows it without
          // a fetch and fetches it again if it is removed.
          final loadedPost = state.extra as PostDetailRouteExtra?;
          // Optional `?comment=<at-uri>` scrolls to and highlights a comment
          // (used by profile → "your comment" links).
          final focusCommentUri = state.uri.queryParameters['comment'];
          if (loadedPost != null) {
            return PostDetailLoader(
              postUri: loadedPost.post.post.uri,
              loadedPost: loadedPost,
              focusCommentUri: focusCommentUri,
            );
          }

          // Cold path: no extra (state restoration, deep links) - load the
          // post by its AT-URI from the path parameter. go_router has
          // already percent-decoded path parameters, so use it as-is.
          final postUri = state.pathParameters['postUri'];
          if (postUri == null || postUri.isEmpty) {
            if (kDebugMode) {
              debugPrint('⚠️ PostDetailScreen: No post URI in route');
            }
            // Show not found screen with option to go back
            return NotFoundError(
              title: 'Post Not Found',
              message:
                  'This post could not be loaded. It may have been '
                  'deleted or the link is invalid.',
              onBackPressed: () {
                // Navigate back to feed
                context.go('/feed');
              },
            );
          }

          if (kDebugMode) {
            debugPrint('🔄 PostDetailScreen: Cold-loading post from URI');
          }
          return PostDetailLoader(
            postUri: postUri,
            focusCommentUri: focusCommentUri,
          );
        },
      ),
    ],
    refreshListenable: Listenable.merge([
      authProvider,
      eulaProvider,
      guidelinesProvider,
      ?signInTracker,
    ]),
    redirect: (context, state) {
      final isAuthenticated = authProvider.isAuthenticated;
      final isAuthLoading = authProvider.isLoading;
      final eulaAccepted = eulaProvider.hasAccepted;
      final isEulaLoading = eulaProvider.isLoading;
      final guidelinesAccepted = guidelinesProvider.hasAccepted;
      final isGuidelinesLoading = guidelinesProvider.isLoading;
      final currentPath = state.uri.path;

      // Don't redirect while loading initial state
      if (isAuthLoading || isEulaLoading || isGuidelinesLoading) {
        return null;
      }

      // EULA must be accepted first before anything else
      if (!eulaAccepted && currentPath != '/eula') {
        return '/eula';
      }

      // Community guidelines must be accepted after EULA
      if (eulaAccepted &&
          !guidelinesAccepted &&
          currentPath != '/community-guidelines' &&
          currentPath != '/eula') {
        return '/community-guidelines';
      }

      // Follow a held link once it can open. Must run only where the taken
      // location is returned. A warm link held only for a sign-in is pushed
      // over the current screen instead, unless a gate or the wait screen
      // has since replaced that screen.
      if (!linksMustWait()) {
        if (pending.holdsLinkOpeningOnTop &&
            !isGateOrWaitLocation(currentPath)) {
          openHeldLinkOnTop();
        } else {
          final held = pending.take();
          if (held != null) {
            return held;
          }
        }
        if (currentPath == platformLinkWaitLocation) {
          return '/';
        }
      }

      // Prevent navigating to acceptance screens in accept mode after
      // already accepting
      final isViewOnly = state.uri.queryParameters['viewOnly'] == 'true';
      if (!isViewOnly) {
        if (eulaAccepted && currentPath == '/eula') {
          // Go straight to community guidelines if not yet accepted
          return guidelinesAccepted ? '/' : '/community-guidelines';
        }
        if (guidelinesAccepted && currentPath == '/community-guidelines') {
          return '/';
        }
      }

      // Native web authentication owns the callback payload. Flutter can also
      // deliver its URL to the router; keep a valid screen while authentication
      // completes.
      if (state.uri.scheme == OAuthConfig.customScheme &&
          currentPath == '/callback') {
        return isAuthenticated ? '/feed' : '/login';
      }

      // If authenticated and on landing/login screen, redirect to feed
      if (isAuthenticated && (currentPath == '/' || currentPath == '/login')) {
        if (kDebugMode) {
          print('🔄 User authenticated, redirecting to /feed');
        }
        return '/feed';
      }

      // Creating a community, and the admin tools, need an account.
      if (!isAuthenticated &&
          (currentPath == '/saved' ||
              currentPath == '/communities/create' ||
              currentPath == '/admin/communities')) {
        return '/login';
      }

      // Allow anonymous users to access /feed for browsing
      // Sign-out redirect is handled explicitly in the sign-out action
      return null;
    },
    errorBuilder: (context, state) {
      // For other errors, show landing page
      if (kDebugMode) {
        print('⚠️ Router could not resolve the requested route');
      }
      return const LandingScreen();
    },
  );
  waitPlatformLinks(
    router,
    pending,
    mustWait: linksMustWait,
    waitsOnlyForSignIn: linksWaitOnlyForSignIn,
  );
  return router;
}
