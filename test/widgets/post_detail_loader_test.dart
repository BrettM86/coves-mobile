import 'dart:async';
import 'dart:convert';

import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/post_detail_loader.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comment_service.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/vote_service.dart';
import 'package:coves_flutter/widgets/loading_error_states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart' show viewerAuthorityRegistration;

// Fake AuthProvider for testing (same convention as feed_screen_test.dart)
class FakeAuthProvider extends AuthProvider {
  bool _isAuthenticated = false;

  @override
  bool get isAuthenticated => _isAuthenticated;

  @override
  bool get isLoading => false;

  void setAuthenticated({required bool value}) {
    _isAuthenticated = value;
    notifyListeners();
  }
}

void main() {
  const testUri = 'at://did:plc:test/social.coves.community.post/abc123';

  /// Asserts a full-screen terminal state renders [title] in its app bar
  /// and once more in the body content (NotFoundError shows it in both).
  void expectScreenTitle(String title) {
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text(title)),
      findsOneWidget,
      reason: 'app bar should show "$title"',
    );
    expect(
      find.descendant(of: find.byType(Center), matching: find.text(title)),
      findsOneWidget,
      reason: 'body should show "$title"',
    );
  }

  /// Registers the app-wide ViewerAuthorityProvider, signed out, which the
  /// loader reads to stamp each request with its session.
  Widget withSignedOutAuthority(Widget child) => MultiProvider(
    providers: [
      viewerAuthorityRegistration(
        auth: FakeAuthProvider(),
        apiService: CovesApiService(
          sessionKeyOf: () => null,
          tokenGetter: () async => null,
        ),
      ),
    ],
    child: child,
  );

  /// Pumps the loader with an injectable fetcher.
  ///
  /// No providers are needed for non-success paths: the loader touches
  /// AuthProvider only when building its default fetcher (replaced by the
  /// injected one) or when seeding vote state after a successful fetch.
  Future<void> pumpLoader(
    WidgetTester tester, {
    required PostFetcher fetchPost,
    String postUri = testUri,
  }) async {
    await tester.pumpWidget(
      withSignedOutAuthority(
        MaterialApp(
          home: PostDetailLoader(postUri: postUri, fetchPost: fetchPost),
        ),
      ),
    );
  }

  /// Builds a minimal PostView for success-path tests
  PostView createMockPostView({ViewerState? viewer}) {
    return PostView(
      viewer: viewer,
      uri: testUri,
      cid: 'test-cid',
      rkey: 'abc123',
      author: AuthorView(
        did: 'did:plc:author',
        handle: 'test.user',
        displayName: 'Test User',
      ),
      community: CommunityRef(
        did: 'did:plc:community',
        name: 'test-community',
        handle: 'test-community.community.coves.social',
      ),
      createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
      indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
      record: const PostRecord(
        content: 'Test body',
        title: 'Cold Loaded Post',
        facets: [],
      ),
      stats: PostStats(score: 42, upvotes: 50, downvotes: 8, commentCount: 5),
    );
  }

  testWidgets('shows loading state with back button while fetching', (
    tester,
  ) async {
    // Fetcher that never completes keeps the loader in its loading state
    final completer = Completer<PostGetResult>();
    await pumpLoader(tester, fetchPost: (_) => completer.future);

    expect(find.byType(FullScreenLoading), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);

    // Complete so the pending timer/future doesn't leak into other tests
    completer.complete(const PostGetNotFound(testUri));
    await tester.pumpAndSettle();
  });

  testWidgets('shows not-found state when post does not exist', (tester) async {
    await pumpLoader(
      tester,
      fetchPost: (_) async => const PostGetNotFound(testUri),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NotFoundError), findsOneWidget);
    expectScreenTitle('Post Not Found');
  });

  testWidgets('renders PostDetailScreen on successful fetch', (tester) async {
    final fakeAuthProvider = FakeAuthProvider();
    final voteProvider = VoteProvider(
      voteService: VoteService(
        sessionKeyOf: () => null,
        sessionGetter: () async => null,
        didGetter: () => null,
      ),
      authProvider: fakeAuthProvider,
    );
    final commentsCache = CommentsProviderCache(
      authProvider: fakeAuthProvider,
      voteProvider: voteProvider,
      commentService: CommentService(sessionKeyOf: () => null),
      apiService: CovesApiService(sessionKeyOf: () => null),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
          ChangeNotifierProvider<AuthProvider>.value(value: fakeAuthProvider),
          ChangeNotifierProvider<VoteProvider>.value(value: voteProvider),
          Provider<CommentsProviderCache>.value(value: commentsCache),
          viewerAuthorityRegistration(
            auth: fakeAuthProvider,
            apiService: CovesApiService(sessionKeyOf: () => null),
          ),
        ],
        child: MaterialApp(
          home: PostDetailLoader(
            postUri: testUri,
            fetchPost: (_) async => PostGetSuccess(createMockPostView()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The loader's job ends at handing the post to PostDetailScreen.
    // (The screen's comments fetch fails at the test HTTP layer and shows
    // its own error state, so post content assertions belong to screen
    // tests with a stubbed comments pipeline.)
    expect(find.byType(PostDetailScreen), findsOneWidget);
    expect(find.byType(NotFoundError), findsNothing);

    // Unmount explicitly and assert clean disposal: PostDetailScreen.dispose
    // used to context.read during tree finalization and throw a FlutterError;
    // it now removes its auth listener via a stored reference.
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
  });

  testWidgets('a withhold broadcast while the cold load is in flight keeps '
      'the tombstone when the older fetch lands', (tester) async {
    final fakeAuthProvider = FakeAuthProvider();
    final voteProvider = VoteProvider(
      voteService: VoteService(
        sessionKeyOf: () => null,
        sessionGetter: () async => null,
        didGetter: () => null,
      ),
      authProvider: fakeAuthProvider,
    );
    final commentsCache = CommentsProviderCache(
      authProvider: fakeAuthProvider,
      voteProvider: voteProvider,
      commentService: CommentService(sessionKeyOf: () => null),
      apiService: CovesApiService(sessionKeyOf: () => null),
    );
    final broadcast = PostChangeBroadcast();
    final fetch = Completer<PostGetResult>();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PostChangeBroadcast>.value(value: broadcast),
          ChangeNotifierProvider<AuthProvider>.value(value: fakeAuthProvider),
          ChangeNotifierProvider<VoteProvider>.value(value: voteProvider),
          Provider<CommentsProviderCache>.value(value: commentsCache),
          viewerAuthorityRegistration(
            auth: fakeAuthProvider,
            apiService: CovesApiService(sessionKeyOf: () => null),
          ),
        ],
        child: MaterialApp(
          home: PostDetailLoader(
            postUri: testUri,
            fetchPost: (_) => fetch.future,
          ),
        ),
      ),
    );
    expect(find.byType(FullScreenLoading), findsOneWidget);

    broadcast.withholdPost(
      const PostGetModerated(
        uri: testUri,
        moderation: ModerationView(
          state: ModerationState.removed,
          sources: [
            ModerationSource(
              authorityDid: 'did:web:coves.social',
              scope: ModerationScope(kind: ModerationScopeKind.instance),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('[Removed by server admin]'), findsWidgets);

    fetch.complete(PostGetSuccess(createMockPostView()));
    await tester.pumpAndSettle();

    expect(find.textContaining('[Removed by server admin]'), findsWidgets);
    expect(find.byType(PostDetailScreen), findsNothing);

    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    await tester.pumpAndSettle();
  });

  testWidgets('cold load seeds VoteProvider from the post viewer state', (
    tester,
  ) async {
    const coldVoteUri = 'at://did:plc:me/social.coves.feed.vote/cold1';

    final fakeAuthProvider = FakeAuthProvider()..setAuthenticated(value: true);
    final voteProvider = VoteProvider(
      voteService: VoteService(
        sessionKeyOf: () => null,
        sessionGetter: () async => null,
        didGetter: () => null,
      ),
      authProvider: fakeAuthProvider,
    );
    final commentsCache = CommentsProviderCache(
      authProvider: fakeAuthProvider,
      voteProvider: voteProvider,
      commentService: CommentService(sessionKeyOf: () => null),
      apiService: CovesApiService(sessionKeyOf: () => null),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
          ChangeNotifierProvider<AuthProvider>.value(value: fakeAuthProvider),
          ChangeNotifierProvider<VoteProvider>.value(value: voteProvider),
          Provider<CommentsProviderCache>.value(value: commentsCache),
          viewerAuthorityRegistration(
            auth: fakeAuthProvider,
            apiService: CovesApiService(sessionKeyOf: () => null),
          ),
        ],
        child: MaterialApp(
          home: PostDetailLoader(
            postUri: testUri,
            fetchPost: (_) async => PostGetSuccess(
              createMockPostView(
                viewer: ViewerState(vote: 'up', voteUri: coldVoteUri),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // A deep-linked post the user already voted on renders a lit heart:
    // the loader must apply the fresh viewer state before rendering.
    expect(find.byType(PostDetailScreen), findsOneWidget);
    expect(voteProvider.isLiked(testUri), true);
    expect(voteProvider.getVoteState(testUri)?.uri, coldVoteUri);

    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    await tester.pumpAndSettle();
  });

  testWidgets('a server-admin-removed post shows a content-free tombstone '
      'with its community', (tester) async {
    const moderatedPostWire =
        r'{"$type":"social.coves.community.post.defs#moderatedPost",'
        '"uri":"at://did:plc:author/social.coves.community.post/3abc",'
        '"moderation":{"state":"removed","sources":[{"authorityDid":'
        '"did:web:coves.social","scope":{"kind":"instance"}}]},'
        '"authorDid":"did:plc:author",'
        '"community":{"did":"did:plc:comm","handle":"c-gaming.coves.social",'
        '"name":"gaming"}}';

    await pumpLoader(
      tester,
      postUri: 'at://did:plc:author/social.coves.community.post/3abc',
      fetchPost: (_) async => PostGetResult.fromJson(
        jsonDecode(moderatedPostWire) as Map<String, dynamic>,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('[Removed by server admin]'), findsWidgets);
    expect(find.textContaining('gaming'), findsWidgets);
    expect(find.textContaining('Post Not Found'), findsNothing);
    expect(find.textContaining('did:plc:author'), findsNothing);
    expect(find.textContaining('did:plc:comm'), findsNothing);
    expect(find.textContaining('c-gaming.coves.social'), findsNothing);
    expect(find.byType(PostDetailScreen), findsNothing);
  });

  testWidgets('a removed post names who removed it instead of "not found"', (
    tester,
  ) async {
    ModerationView removedBy(ModerationScopeKind kind) => ModerationView(
      state: ModerationState.removed,
      sources: [
        ModerationSource(
          authorityDid: 'did:web:coves.social',
          scope: ModerationScope(kind: kind),
        ),
      ],
    );

    final cases = <(String, PostGetResult, String)>[
      (
        'community removal',
        const PostGetCommunityRemoved(uri: testUri, code: 'spam'),
        '[Removed by community moderator]',
      ),
      (
        'instance removal with only uri and moderation',
        PostGetModerated(
          uri: testUri,
          moderation: removedBy(ModerationScopeKind.instance),
        ),
        '[Removed by server admin]',
      ),
      (
        'removal whose only source has an unknown scope',
        PostGetModerated(
          uri: testUri,
          moderation: removedBy(ModerationScopeKind.unknown),
        ),
        '[Removed by moderator]',
      ),
    ];

    for (final (description, result, expectedCopy) in cases) {
      // Unmount the previous row so each loader fetches afresh.
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpLoader(tester, fetchPost: (_) async => result);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: description);
      expect(
        find.textContaining(expectedCopy),
        findsWidgets,
        reason: description,
      );
      expect(
        find.textContaining('Post Not Found'),
        findsNothing,
        reason: description,
      );
    }
  });

  testWidgets('shows blocked-author message for blocked posts', (tester) async {
    await pumpLoader(
      tester,
      fetchPost: (_) async =>
          const PostGetBlocked(uri: testUri, blockedBy: BlockedBy.author),
    );
    await tester.pumpAndSettle();

    expectScreenTitle('Post Unavailable');
    expect(
      find.text("This post is from an account you've blocked."),
      findsOneWidget,
    );
  });

  testWidgets('shows moderator message for moderator-blocked posts', (
    tester,
  ) async {
    await pumpLoader(
      tester,
      fetchPost: (_) async =>
          const PostGetBlocked(uri: testUri, blockedBy: BlockedBy.moderator),
    );
    await tester.pumpAndSettle();

    expectScreenTitle('Post Unavailable');
    expect(find.text('This post was removed by moderators.'), findsOneWidget);
  });

  testWidgets('shows generic blocked message for unknown blockedBy', (
    tester,
  ) async {
    await pumpLoader(
      tester,
      fetchPost: (_) async =>
          const PostGetBlocked(uri: testUri, blockedBy: BlockedBy.unknown),
    );
    await tester.pumpAndSettle();

    expectScreenTitle('Post Unavailable');
    expect(
      find.text(
        "This post is unavailable because it's from a blocked "
        'source.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('shows error state with retry, and retry re-fetches', (
    tester,
  ) async {
    var fetchCount = 0;
    await pumpLoader(
      tester,
      fetchPost: (_) async {
        fetchCount++;
        if (fetchCount == 1) {
          throw NetworkException('No connection');
        }
        return const PostGetNotFound(testUri);
      },
    );
    await tester.pumpAndSettle();

    // First fetch failed - error state with retry button
    expect(fetchCount, 1);
    expect(find.byType(FullScreenError), findsOneWidget);
    expect(find.text('Failed to load post'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    // Retry re-invokes the fetcher; second attempt resolves to not-found
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(fetchCount, 2);
    expectScreenTitle('Post Not Found');
  });

  testWidgets('5xx from the server shows error state with retry', (
    tester,
  ) async {
    // A server error is transient - the loader must offer a retry rather
    // than collapsing to not-found (which only 400 should)
    await pumpLoader(
      tester,
      fetchPost: (_) async =>
          throw ServerException('Server error', statusCode: 500),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FullScreenError), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(NotFoundError), findsNothing);
  });

  testWidgets('a thrown Error surfaces as error state, not forever-spinner', (
    tester,
  ) async {
    // Errors (TypeError, ArgumentError, ...) are not Exceptions; without a
    // broad catch they'd escape the fire-and-forget fetch and leave the
    // loader stuck on the spinner
    await pumpLoader(
      tester,
      fetchPost: (_) async => throw ArgumentError('bad parse'),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FullScreenLoading), findsNothing);
    expect(find.byType(FullScreenError), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('400 from the server shows not-found instead of retry', (
    tester,
  ) async {
    // Backend returns InvalidRequest (400) for malformed AT-URIs - retrying
    // can never succeed, so the loader must not offer a retry
    await pumpLoader(
      tester,
      fetchPost: (_) async =>
          throw ApiException('Invalid URI', statusCode: 400),
    );
    await tester.pumpAndSettle();

    expectScreenTitle('Post Not Found');
    expect(find.byType(FullScreenError), findsNothing);
  });

  testWidgets('invalid URI shows not-found without calling the fetcher', (
    tester,
  ) async {
    var fetchCount = 0;
    await pumpLoader(
      tester,
      postUri: 'https://example.com/not-an-at-uri',
      fetchPost: (_) async {
        fetchCount++;
        return const PostGetNotFound(testUri);
      },
    );
    await tester.pumpAndSettle();

    expect(fetchCount, 0);
    expectScreenTitle('Post Not Found');
  });

  testWidgets('navigating to a new postUri refetches (didUpdateWidget)', (
    tester,
  ) async {
    const secondUri = 'at://did:plc:test/social.coves.community.post/def456';
    const loaderKey = ValueKey('loader');

    final fetchedUris = <String>[];
    // First URI's fetch never completes until we say so - lets us verify
    // the staleness guard below
    final firstFetch = Completer<PostGetResult>();

    Future<PostGetResult> fetchPost(String uri) {
      fetchedUris.add(uri);
      if (uri == testUri) {
        return firstFetch.future;
      }
      return Future.value(const PostGetNotFound(secondUri));
    }

    await tester.pumpWidget(
      withSignedOutAuthority(
        MaterialApp(
          home: PostDetailLoader(
            key: loaderKey,
            postUri: testUri,
            fetchPost: fetchPost,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(fetchedUris, [testUri]);

    // Same key/position: the State is reused, so didUpdateWidget must
    // detect the new URI and refetch
    await tester.pumpWidget(
      withSignedOutAuthority(
        MaterialApp(
          home: PostDetailLoader(
            key: loaderKey,
            postUri: secondUri,
            fetchPost: fetchPost,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(fetchedUris, [testUri, secondUri]);
    expectScreenTitle('Post Not Found');

    // Stale first fetch completing late must NOT overwrite the newer result
    firstFetch.complete(
      const PostGetBlocked(uri: testUri, blockedBy: BlockedBy.author),
    );
    await tester.pumpAndSettle();

    expectScreenTitle('Post Not Found');
    expect(find.text('Post Unavailable'), findsNothing);
  });

  testWidgets('default fetcher resolves the shared CovesApiService '
      'from the widget tree', (tester) async {
    // No injected fetcher: the loader must read the app-wide
    // Provider<CovesApiService>. The test HTTP client fails every request,
    // so the loader should land in a terminal (error or not-found) state
    // via a real fetch attempt - never hang on the loading state.
    final fakeAuthProvider = FakeAuthProvider();
    final apiService = CovesApiService(
      sessionKeyOf: () => null,
      tokenGetter: () async => null,
    );
    addTearDown(apiService.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
          ChangeNotifierProvider<AuthProvider>.value(value: fakeAuthProvider),
          Provider<CovesApiService>.value(value: apiService),
          viewerAuthorityRegistration(
            auth: fakeAuthProvider,
            apiService: apiService,
          ),
        ],
        child: const MaterialApp(home: PostDetailLoader(postUri: testUri)),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(FullScreenLoading), findsNothing);
    final reachedTerminalState =
        tester.any(find.byType(NotFoundError)) ||
        tester.any(find.byType(FullScreenError));
    expect(reachedTerminalState, isTrue);
  });

  testWidgets('missing Provider<CovesApiService> degrades to the error '
      'state instead of crashing', (tester) async {
    // Documents (rather than accidentally blesses) the DI-misconfiguration
    // mode: without the provider, _resolveFetcher throws
    // ProviderNotFoundException, which _fetch's broad catch converts into
    // the terminal error UI.
    final fakeAuthProvider = FakeAuthProvider();

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: fakeAuthProvider,
        child: withSignedOutAuthority(
          const MaterialApp(home: PostDetailLoader(postUri: testUri)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(FullScreenError), findsOneWidget);
  });

  group('PostDetailScreen.displayedCommentCount', () {
    // The server-side commentCount includes comments the viewer never sees
    // (deleted, blocked, filtered). Only a fully resolved-but-empty thread
    // may show the header's empty state.
    test('shows 0 when the thread resolved empty with no more pages', () {
      expect(
        PostDetailScreen.displayedCommentCount(
          serverCount: 7,
          isLoading: false,
          hasError: false,
          hasComments: false,
          hasMore: false,
        ),
        0,
      );
    });

    test('keeps the server count while loading', () {
      expect(
        PostDetailScreen.displayedCommentCount(
          serverCount: 7,
          isLoading: true,
          hasError: false,
          hasComments: false,
          hasMore: false,
        ),
        7,
      );
    });

    test('keeps the server count when loading errored', () {
      expect(
        PostDetailScreen.displayedCommentCount(
          serverCount: 7,
          isLoading: false,
          hasError: true,
          hasComments: false,
          hasMore: false,
        ),
        7,
      );
    });

    test('keeps the server count while more pages may exist', () {
      expect(
        PostDetailScreen.displayedCommentCount(
          serverCount: 7,
          isLoading: false,
          hasError: false,
          hasComments: false,
          hasMore: true,
        ),
        7,
      );
    });

    test('keeps the server count when comments rendered', () {
      expect(
        PostDetailScreen.displayedCommentCount(
          serverCount: 7,
          isLoading: false,
          hasError: false,
          hasComments: true,
          hasMore: false,
        ),
        7,
      );
    });
  });
}
