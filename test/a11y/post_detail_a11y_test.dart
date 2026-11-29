import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/widgets/comments_header.dart';
import 'package:coves_flutter/widgets/detailed_post_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/semantics_helpers.dart';
import '../test_helpers/test_mocks.dart';
import 'a11y_helpers.dart';

const _postUri = 'at://did:plc:author/social.coves.community.post/p1';

FeedViewPost _post() => FeedViewPost(
  post: PostView(
    uri: _postUri,
    cid: 'cid-p1',
    rkey: 'p1',
    author: AuthorView(did: 'did:plc:author', handle: 'test.user'),
    community: CommunityRef(did: 'did:plc:community', name: 'testcove'),
    createdAt: DateTime(2024),
    indexedAt: DateTime(2024),
    record: const PostRecord(title: 'A post title', content: 'Body text'),
    stats: PostStats(upvotes: 12, downvotes: 0, score: 12, commentCount: 7),
  ),
);

void main() {
  group('post detail app bar', () {
    late MockAuthProvider auth;
    late MockVoteProvider votes;
    late MockCovesApiService api;

    setUp(() {
      auth = MockAuthProvider();
      votes = MockVoteProvider();
      api = MockCovesApiService();
      when(auth.isAuthenticated).thenReturn(false);
      when(auth.did).thenReturn(null);
      when(votes.isLiked(any)).thenReturn(false);
      when(votes.getVoteState(any)).thenReturn(null);
      when(votes.isPending(any)).thenReturn(false);
      when(votes.getAdjustedScore(any, any))
          .thenAnswer((invocation) => invocation.positionalArguments[1] as int);
      when(
        api.getComments(
          postUri: anyNamed('postUri'),
          sort: anyNamed('sort'),
          timeframe: anyNamed('timeframe'),
          depth: anyNamed('depth'),
          limit: anyNamed('limit'),
          cursor: anyNamed('cursor'),
          parentRkey: anyNamed('parentRkey'),
        ),
      ).thenAnswer((_) async => CommentsResponse(post: null, comments: []));
    });

    Future<void> pumpDetail(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final blocks = BlockProvider(apiService: api, authProvider: auth);
      final cache = CommentsProviderCache(
        authProvider: auth,
        voteProvider: votes,
        commentService: MockCommentService(),
        apiService: api,
      );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => context.push('/post'),
                  child: const Text('Open post'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/post',
            builder: (context, state) =>
                PostDetailScreen(sessionStamp: null, post: _post()),
          ),
          GoRoute(
            path: '/community/:did',
            builder: (context, state) =>
                const Scaffold(body: Text('COMMUNITY SCREEN')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<VoteProvider>.value(value: votes),
            ChangeNotifierProvider<BlockProvider>.value(value: blocks),
            Provider<CommentsProviderCache>.value(value: cache),
          ],
          child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
        ),
      );
      await tester.tap(find.text('Open post'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('B5 community title does not announce the avatar initial', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpDetail(tester);

      final title = find.bySemanticsLabel(RegExp('!testcove'));
      final label = tester.getSemantics(title).label;
      expect(label.split('\n'), isNot(contains('T')));
      expect(label.split('\n'), contains('!testcove'));
      expect(announcedLabels(tester, title), isNot(contains('T')));
      expect(unlabeledActivatableNodes(tester, title), isEmpty);

      activateBySemantics(tester, title);
      await tester.pumpAndSettle();
      expect(find.text('COMMUNITY SCREEN'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      handle.dispose();
    });
  });

  testWidgets('B6 byline does not announce the dot separator', (tester) async {
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: SingleChildScrollView(
              child: DetailedPostView(
                post: _post(),
                currentTime: DateTime(2025, 1, 2),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/profile/:did',
          builder: (context, state) =>
              const Scaffold(body: Text('PROFILE SCREEN')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
    );
    await tester.pump();

    final byline = find.bySemanticsLabel(RegExp('@test.user'));
    expect(tester.getSemantics(byline).label, '@test.user\n1yr');
    expect(announcedLabels(tester, byline), isNot(contains('•')));

    activateBySemantics(tester, byline);
    await tester.pumpAndSettle();
    expect(find.text('PROFILE SCREEN'), findsOneWidget);
    handle.dispose();
  });

  group('B7 comment sort control', () {
    Future<List<String>> pumpHeader(WidgetTester tester) async {
      final selected = <String>[];
      var sort = 'hot';
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => CommentsHeader(
                commentCount: 7,
                currentSort: sort,
                onSortChanged: (value) {
                  selected.add(value);
                  setState(() => sort = value);
                },
              ),
            ),
          ),
        ),
      );
      return selected;
    }

    Finder control() => find.bySemanticsLabel(RegExp('7 Comments'));

    testWidgets('announces the current sort and moves when it changes', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final selected = await pumpHeader(tester);

      expect(tester.getSemantics(control()).label, '7 Comments, sorted by Hot');
      expect(
        tester.getSemantics(control()),
        isSemantics(isButton: true, hasTapAction: true),
      );

      activateBySemantics(tester, control());
      await tester.pumpAndSettle();
      await tester.tap(find.text('New').last);
      await tester.pumpAndSettle();
      expect(selected, ['new']);

      expect(tester.getSemantics(control()).label, '7 Comments, sorted by New');
      handle.dispose();
    });

    testWidgets('is at least 48 tall and a tap in the added area opens the '
        'sort menu', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpHeader(tester);

      expect(
        tester.getSemantics(control()).rect.height,
        greaterThanOrEqualTo(48),
      );

      // The visible row is about 21 tall around the count text.
      await tapInsideAddedArea(
        tester,
        control(),
        oldBounds: Rect.fromCenter(
          center: tester.getCenter(find.text('7 Comments')),
          width: 2000,
          height: 22,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Top'),
        findsOneWidget,
        reason: 'the tap must open the sort menu',
      );
      handle.dispose();
    });
  });
}
