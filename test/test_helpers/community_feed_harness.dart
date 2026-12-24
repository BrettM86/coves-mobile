// Shared harness for CommunityFeedScreen widget tests: the provider tree the
// screen needs, wired to a MockCovesApiService, plus community and post
// fixtures.

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/main.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/community_subscription_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/profile_cache.dart';
import 'package:coves_flutter/services/seen_reporter.dart';
import 'package:coves_flutter/services/streamable_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'fake_providers.dart';
import 'sign_in_flow_fakes.dart';
import 'test_mocks.dart';
import 'theme_pump.dart';

const String communityFeedTestDid = 'did:plc:community';
const String communityFeedTestHandle = 'testcove';

CommunityView buildFeedTestCommunity() {
  return CommunityView(
    did: communityFeedTestDid,
    name: communityFeedTestHandle,
    displayName: 'Test Cove',
  );
}

FeedViewPost buildFeedTestPost({required String rkey, required String title}) {
  return FeedViewPost(
    post: PostView(
      uri: 'at://did:plc:author/social.coves.community.post/$rkey',
      cid: 'cid-$rkey',
      rkey: rkey,
      author: AuthorView(did: 'did:plc:author', handle: 'test.user'),
      community: CommunityRef(
        did: communityFeedTestDid,
        name: communityFeedTestHandle,
      ),
      createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
      indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
      record: PostRecord(title: title, content: 'Body'),
      stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
    ),
  );
}

/// The text the stand-in `/profile/:actor` page shows for [actor].
String profileRoutePageText(String actor) => 'Profile page: $actor';

/// Pumps the screen for [communityFeedTestDid], without settling, so the
/// caller decides when requests land. Signed out unless [auth] is given (a
/// signed-in [auth] needs `getViewerAuthority` stubbed). [community] is
/// passed to the screen as its preloaded community. A [seenReporter] is
/// provided above the screen when given; [postChangeBroadcast] replaces the
/// screen's own broadcast when given, so the caller can dispatch post
/// changes.
///
/// With [withProfileRoute] the screen is the first route of a GoRouter that
/// also has `/profile/:actor`, a stand-in page showing
/// [profileRoutePageText]; the router is returned. Otherwise null.
///
/// [invitationMarker] is passed to the screen. With [productionLocation]
/// the screen is not built here: the production router (`createRouter`,
/// acceptances done) is opened at that location and returned, so the
/// route's own wiring builds the screen.
Future<GoRouter?> pumpCommunityFeedScreen(
  WidgetTester tester,
  MockCovesApiService apiService, {
  SeenReporter? seenReporter,
  PostChangeBroadcast? postChangeBroadcast,
  FakeAuthProvider? auth,
  CommunityView? community,
  bool withProfileRoute = false,
  bool invitationMarker = false,
  String? productionLocation,
}) async {
  final authProvider = auth ?? FakeAuthProvider();
  final votes = FakeVoteProvider(authProvider);
  addTearDown(votes.dispose);
  final subscriptions = FakeSubscriptionProvider(
    authProvider: authProvider,
    apiService: apiService,
  );
  addTearDown(subscriptions.dispose);
  final blocks = BlockProvider(
    apiService: apiService,
    authProvider: authProvider,
  );
  addTearDown(blocks.dispose);

  final screen = CommunityFeedScreen(
    identifier: communityFeedTestDid,
    community: community,
    invitationMarker: invitationMarker,
  );

  Widget withProviders(Widget child) => MultiProvider(
    providers: [
      Provider<CovesApiService>.value(value: apiService),
      ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
      ChangeNotifierProvider<VoteProvider>.value(value: votes),
      ChangeNotifierProvider<CommunitySubscriptionProvider>.value(
        value: subscriptions,
      ),
      ChangeNotifierProvider<BlockProvider>.value(value: blocks),
      Provider<StreamableService>(create: (_) => StreamableService()),
      Provider<ProfileCache>(
        create: (_) => ProfileCache(authProvider),
        dispose: (_, cache) => cache.dispose(),
      ),
      Provider<CommentsProviderCache>(
        create: (_) => CommentsProviderCache(
          authProvider: authProvider,
          voteProvider: votes,
          commentService: MockCommentService(),
          apiService: apiService,
        ),
        dispose: (_, cache) => cache.dispose(),
      ),
      if (postChangeBroadcast != null)
        Provider<PostChangeBroadcast>.value(value: postChangeBroadcast)
      else
        Provider<PostChangeBroadcast>(create: (_) => PostChangeBroadcast()),
      viewerAuthorityRegistration(auth: authProvider, apiService: apiService),
      unloadedMultiFeedProvider(auth: authProvider, apiService: apiService),
      if (seenReporter != null)
        Provider<SeenReporter>.value(value: seenReporter),
    ],
    child: child,
  );

  GoRouter? router;
  if (productionLocation != null) {
    final eula = AcceptedEulaProvider();
    final guidelines = AcceptedGuidelinesProvider();
    router = createRouter(authProvider, eula, guidelines)
      ..go(productionLocation);
    addTearDown(() {
      router!.dispose();
      guidelines.dispose();
      eula.dispose();
    });
    await tester.pumpWidget(
      withProviders(
        MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
  } else if (withProfileRoute) {
    router = GoRouter(
      initialLocation: '/community',
      routes: [
        GoRoute(path: '/community', builder: (_, _) => screen),
        GoRoute(
          path: '/profile/:actor',
          builder: (_, state) => Scaffold(
            body: Center(
              child: Text(profileRoutePageText(state.pathParameters['actor']!)),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      withProviders(
        MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
  } else {
    await pumpUnderAppTheme(tester, withProviders(screen));
  }
  // Runs the post-frame callback that starts the community and feed loads.
  await tester.pump();
  return router;
}
