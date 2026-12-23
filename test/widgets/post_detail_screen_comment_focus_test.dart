import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/comments_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/focused_thread_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/post_action_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/test_mocks.dart';

void main() {
  const postUri = 'at://did:plc:author/social.coves.community.post/post';
  const postCid = 'post-cid';
  const targetContent = 'Early profile comment target';
  const savedOffset = 4500.0;
  const failureMessage =
      "Couldn't find that comment. It may have been deleted.";

  late MockAuthProvider auth;
  late MockVoteProvider votes;
  late MockCovesApiService api;
  late BlockProvider blocks;
  late CommentsProviderCache cache;
  late CommentsProvider comments;
  late ThreadViewComment target;
  late List<ThreadViewComment> threads;
  late List<String?> requests;
  Completer<CommentsResponse>? refresh;
  // First-page responses consumed in order before falling back to [refresh].
  late List<Completer<CommentsResponse>> firstPages;
  Completer<CommentsResponse>? nextPage;
  late Completer<CommentsResponse> overlap;
  Completer<CommentsResponse>? heldTarget;
  var failSubtree = false;

  final subtrees = <String, CommentsResponse>{};

  ThreadViewComment thread(
    String rkey, {
    List<ThreadViewComment>? replies,
    String? parent,
  }) {
    return ThreadViewComment(
      comment: CommentView(
        uri: 'at://did:plc:author/social.coves.community.comment/$rkey',
        cid: 'cid-$rkey',
        record: CommentRecord(
          content: rkey == 'target' ? targetContent : 'Comment $rkey',
        ),
        createdAt: DateTime(2025),
        indexedAt: DateTime(2025),
        author: AuthorView(did: 'did:plc:author', handle: 'author.test'),
        parent: parent == null
            ? null
            : CommentRef(
                uri:
                    'at://did:plc:author/social.coves.community.comment/$parent',
                cid: 'cid-$parent',
              ),
        post: CommentRef(uri: postUri, cid: postCid),
        stats: CommentStats(replyCount: replies?.length ?? 0),
      ),
      replies: replies,
    );
  }

  CommentsResponse response(List<ThreadViewComment> items, {String? cursor}) =>
      CommentsResponse(post: null, comments: items, cursor: cursor);

  ThreadViewComment targetAtDepth(int depth) {
    var nested = target;
    for (var currentDepth = depth - 1; currentDepth >= 0; currentDepth--) {
      nested = thread('depth-$currentDepth', replies: [nested]);
    }
    return nested;
  }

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
    blocks = BlockProvider(apiService: api, authProvider: auth);
    cache = CommentsProviderCache(
      authProvider: auth,
      voteProvider: votes,
      commentService: MockCommentService(),
      apiService: api,
    );
    requests = [];
    subtrees.clear();
    refresh = null;
    firstPages = [];
    nextPage = null;
    heldTarget = null;
    failSubtree = false;
    target = thread('target');
    threads = [
      target,
      ...List.generate(80, (index) => thread('filler-$index')),
    ];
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
    ).thenAnswer((invocation) async {
      final parent = invocation.namedArguments[#parentRkey] as String?;
      final cursor = invocation.namedArguments[#cursor] as String?;
      requests.add(parent);
      if (parent != null) {
        if (parent == 'target' && heldTarget != null) {
          return heldTarget!.future;
        }
        if (failSubtree) {
          throw Exception('Subtree fetch failed');
        }
        return subtrees[cursor ?? parent] ?? response([target]);
      }
      if (cursor != null) {
        if (cursor == 'overlap') {
          return overlap.future;
        }
        return nextPage == null ? response([]) : await nextPage!.future;
      }
      if (firstPages.isNotEmpty) {
        return firstPages.removeAt(0).future;
      }
      return refresh == null ? response(threads) : await refresh!.future;
    });
  });

  Widget app({String? focusCommentUri}) => MultiProvider(
    providers: [
      Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<VoteProvider>.value(value: votes),
      ChangeNotifierProvider<BlockProvider>.value(value: blocks),
      Provider<CommentsProviderCache>.value(value: cache),
    ],
    child: MaterialApp(
      theme: AppTheme.dark,
      home: PostDetailScreen(
        sessionStamp: null,
        focusCommentUri: focusCommentUri,
        post: FeedViewPost(
          post: PostView(
            uri: postUri,
            cid: postCid,
            rkey: 'post',
            author: AuthorView(did: 'did:plc:author', handle: 'author.test'),
            community: CommunityRef(did: 'did:plc:community', name: 'test'),
            createdAt: DateTime(2025),
            indexedAt: DateTime(2025),
            record: const PostRecord(content: 'Profile navigation post'),
            stats: PostStats(
              upvotes: 0,
              downvotes: 0,
              score: 0,
              commentCount: 81,
            ),
          ),
        ),
      ),
    ),
  );

  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  void testCachedVisit(
    String description,
    Future<void> Function(WidgetTester) body,
  ) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        // Dispose the provider's timer before test invariants run,
        // and unmount both routes before disposing their shared cache.
        await tester.pumpWidget(const SizedBox.shrink());
        if (refresh != null && !refresh!.isCompleted) {
          refresh!.complete(response(threads));
          await tester.pump();
        }
        cache.dispose();
        blocks.dispose();
      }
    });
  }

  Future<void> cacheScrolledVisit(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    comments = cache.peekProvider(postUri)!;
    expect(requests, [null]);
    position(tester).jumpTo(savedOffset);
    await tester.pumpAndSettle();
    expect(position(tester).pixels, closeTo(savedOffset, 1));
    // The early target is outside both the viewport and lazy sliver cache.
    expect(find.text(targetContent), findsNothing);
    expect(comments.scrollPosition, closeTo(savedOffset, 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(comments.isStale, isFalse);
    requests.clear();
  }

  Future<void> reopenFocused(WidgetTester tester) async {
    refresh = Completer<CommentsResponse>();
    await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
    expect(identical(cache.peekProvider(postUri), comments), isTrue);
    expect(requests, [null], reason: 'A fresh cache must still force refresh');
    expect(comments.isLoading, isTrue);
    refresh!.complete(response(threads));
    // Allow the lazy-sliver scan and route/scroll animations to finish.
    // Keep elapsed time below the failure snackbar dismissal duration.
    for (var frame = 0; frame < 100; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(comments.isLoading, isFalse);
  }

  testCachedVisit('no-focus revisit preserves the cached scroll position', (
    tester,
  ) async {
    await cacheScrolledVisit(tester);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(identical(cache.peekProvider(postUri), comments), isTrue);
    expect(position(tester).pixels, closeTo(savedOffset, 1));
    expect(find.text(targetContent), findsNothing);
    expect(requests, isEmpty);
  });

  testCachedVisit(
    'focused revisit reveals an early target above cached scroll',
    (tester) async {
      await cacheScrolledVisit(tester);
      await reopenFocused(tester);

      expect(find.byType(FocusedThreadScreen), findsNothing);
      expect(requests, [
        null,
      ], reason: 'An ordinary in-tree target needs no subtree');
      final targetFinder = find.text(targetContent);
      expect(targetFinder, findsOneWidget);
      final targetRect = tester.getRect(targetFinder);
      final viewport = tester.getRect(find.byType(CustomScrollView));
      final actionBar = tester.getRect(find.byType(PostActionBar));
      expect(
        targetRect.top,
        greaterThanOrEqualTo(viewport.top + kToolbarHeight),
      );
      expect(targetRect.bottom, lessThanOrEqualTo(actionBar.top));
      expect(targetFinder.hitTestable(), findsOneWidget);
    },
  );

  testCachedVisit('a liked reply under a hidden parent opens inline', (
    tester,
  ) async {
    target = thread('target', parent: 'parent');
    final parent = thread('parent', parent: 'middle', replies: [target]);
    final middle = thread('middle', parent: 'branch');
    final siblings = List.generate(5, (i) => thread('sibling-$i'));
    threads = [
      ...List.generate(12, (i) => thread('earlier-$i')),
      thread('branch', replies: siblings).copyWith(hasMore: true),
    ];
    subtrees['parent'] = response([parent]);
    subtrees['middle'] = response([
      middle.copyWith(replies: [thread('parent', parent: 'middle')]),
    ]);
    subtrees['branch'] = response([
      thread('branch', replies: [...siblings, middle]),
    ]);
    await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
    await tester.pumpAndSettle();

    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(find.text('Comment parent').hitTestable(), findsOneWidget);
    expect(find.text(targetContent).hitTestable(), findsOneWidget);
    final highlighted = tester
        .widgetList<CommentCard>(find.byType(CommentCard))
        .where((card) => card.isHighlighted);
    expect(highlighted.single.comment.uri, target.comment.uri);
  });

  testCachedVisit('focus follows a second page of direct replies', (
    tester,
  ) async {
    target = thread('target', parent: 'branch');
    final branch = thread('branch', replies: [thread('sibling')]);
    threads = [branch.copyWith(hasMore: true)];
    subtrees['branch'] = response([branch], cursor: 'more');
    subtrees['more'] = response([
      thread('branch', replies: [target]),
    ]);
    await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
    await tester.pumpAndSettle();

    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(find.text('Comment sibling'), findsOneWidget);
    expect(find.text(targetContent).hitTestable(), findsOneWidget);
  });

  testCachedVisit('focus expands only the target and its collapsed ancestors', (
    tester,
  ) async {
    threads = [
      thread('other'),
      thread(
        'ancestor',
        replies: [...List.generate(15, (i) => thread('sibling-$i')), target],
      ),
    ];
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    comments = cache.peekProvider(postUri)!
      ..toggleCollapsed(target.comment.uri)
      ..toggleCollapsed(threads.first.comment.uri)
      ..toggleCollapsed(threads.last.comment.uri);
    await tester.pumpWidget(const SizedBox.shrink());
    requests.clear();
    await reopenFocused(tester);

    expect(comments.collapsedComments, {threads.first.comment.uri});
    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(requests, [null]);
    expect(find.text(targetContent).hitTestable(), findsOneWidget);
  });

  testCachedVisit(
    'focus joins an in-flight page and follows an advancing duplicate page',
    (tester) async {
      threads.removeAt(0);
      firstPages.add(
        Completer<CommentsResponse>()
          ..complete(response(threads, cursor: 'overlap')),
      );
      heldTarget = Completer<CommentsResponse>();
      overlap = Completer<CommentsResponse>();
      nextPage = Completer<CommentsResponse>();
      await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
      await tester.pumpAndSettle();
      comments = cache.peekProvider(postUri)!;
      final pending = comments.loadMoreComments();
      heldTarget!.complete(response([target]));
      await tester.pump();
      expect(comments.isLoadingMore, isTrue);
      overlap.complete(response([threads.last], cursor: 'next'));
      await pending;
      nextPage!.complete(response([target]));
      await tester.pumpAndSettle();
      expect(find.byType(FocusedThreadScreen), findsNothing);
      expect(find.text(targetContent).hitTestable(), findsOneWidget);
    },
  );

  testCachedVisit('a refreshed target above the ongoing scan stays inline', (
    tester,
  ) async {
    threads = [...threads.skip(1), target];
    await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(position(tester).pixels, greaterThan(1000));
    threads = [target, ...threads.take(80)];
    await cache.peekProvider(postUri)!.refreshComments();
    await tester.pumpAndSettle();
    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(find.text(targetContent).hitTestable(), findsOneWidget);
    expect(requests, [null, null]);
  });

  Future<void> holdMissingTarget(WidgetTester tester) async {
    threads.removeAt(0);
    heldTarget = Completer<CommentsResponse>();
    await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
    await tester.pumpAndSettle();
    expect(requests, [null, 'target']);
    comments = cache.peekProvider(postUri)!;
  }

  testCachedVisit('refreshes cannot restart the automatic lookup budget', (
    tester,
  ) async {
    await holdMissingTarget(tester);
    for (var attempt = 0; attempt < 20; attempt++) {
      await comments.refreshComments();
      final stale = heldTarget!;
      heldTarget = Completer<CommentsResponse>();
      stale.complete(response([target]));
      await tester.pump();
      await tester.pump();
    }
    expect(requests.whereType<String>(), hasLength(20));
    expect(find.text(failureMessage), findsOneWidget);
    expect(find.byType(FocusedThreadScreen), findsNothing);
  });

  testCachedVisit('a quiet refresh settles before standalone navigation', (
    tester,
  ) async {
    await holdMissingTarget(tester);
    refresh = Completer<CommentsResponse>();
    final pending = comments.loadComments(refresh: true, quiet: true);
    heldTarget!.complete(response([target]));
    await tester.pumpAndSettle();
    expect(find.byType(FocusedThreadScreen), findsNothing);
    refresh!.complete(response([...threads, target]));
    await pending;
    await tester.pumpAndSettle();
    expect(find.text(targetContent).hitTestable(), findsOneWidget);
    expect(requests, [null, 'target', null]);
  });

  testCachedVisit('a stale error cannot hide a refreshed comment', (
    tester,
  ) async {
    await holdMissingTarget(tester);
    threads.add(target);
    await comments.refreshComments();
    heldTarget!.completeError(ApiException('Stale request'));
    await tester.pumpAndSettle();
    expect(find.text(failureMessage), findsNothing);
    expect(find.text(targetContent).hitTestable(), findsOneWidget);
  });

  testCachedVisit('post removal cancels a pending comment lookup', (
    tester,
  ) async {
    await holdMissingTarget(tester);
    tester
        .element(find.byType(PostDetailScreen))
        .read<PostChangeBroadcast>()
        .removePost(postUri);
    heldTarget!.complete(response([target]));
    await tester.pumpAndSettle();
    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(find.text(failureMessage), findsNothing);
  });

  testCachedVisit('post disappearing during context lookup stops navigation', (
    tester,
  ) async {
    threads.removeAt(0);
    firstPages.add(
      Completer<CommentsResponse>()
        ..complete(response(threads, cursor: 'next')),
    );
    nextPage = Completer<CommentsResponse>();
    await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
    await tester.pumpAndSettle();
    nextPage!.completeError(
      ApiException('Post not found', errorCode: 'RootNotFound'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(find.text(targetContent), findsNothing);
  });

  testCachedVisit('a later top-level comment beyond 60 screens opens inline', (
    tester,
  ) async {
    firstPages.add(
      Completer<CommentsResponse>()..complete(
        response(
          List.generate(310, (i) => thread('earlier-$i')),
          cursor: 'next',
        ),
      ),
    );
    nextPage = Completer<CommentsResponse>()..complete(response([target]));
    await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
    await tester.pumpAndSettle();

    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(
      position(tester).pixels,
      greaterThan(60 * position(tester).viewportDimension),
    );
    expect(find.text(targetContent).hitTestable(), findsOneWidget);
  });

  testCachedVisit('focus finds a reply whose parent is on a later page', (
    tester,
  ) async {
    target = thread('target', parent: 'late');
    final lateParent = thread('late', replies: [target]);
    subtrees['late'] = response([lateParent]);
    firstPages.add(
      Completer<CommentsResponse>()
        ..complete(response(threads.skip(1).toList(), cursor: 'next')),
    );
    nextPage = Completer<CommentsResponse>()..complete(response([lateParent]));
    await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
    await tester.pumpAndSettle();

    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(find.text('Comment late').hitTestable(), findsOneWidget);
    expect(find.text(targetContent).hitTestable(), findsOneWidget);
  });

  testCachedVisit('target beyond max depth is highlighted inline', (
    tester,
  ) async {
    threads = [
      targetAtDepth(9),
      ...List.generate(80, (index) => thread('filler-$index')),
    ];
    await cacheScrolledVisit(tester);
    await reopenFocused(tester);

    expect(requests, [null]);
    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(find.text(targetContent).hitTestable(), findsOneWidget);
    final card = tester.widget<CommentCard>(
      find.ancestor(
        of: find.text(targetContent),
        matching: find.byType(CommentCard),
      ),
    );
    expect(card.isHighlighted, isTrue);
    expect(card.depth, 6);
  });

  testCachedVisit('missing target fetch failure shows the existing snackbar', (
    tester,
  ) async {
    await cacheScrolledVisit(tester);
    threads.removeAt(0);
    failSubtree = true;
    await reopenFocused(tester);

    expect(find.byType(FocusedThreadScreen), findsNothing);
    expect(find.text(failureMessage), findsOneWidget);
    expect(requests.whereType<String>(), contains('target'));
  });

  group('focused revisit while the cached thread is still loading', () {
    // The target was posted after the thread was cached, so only the
    // refresh the focused revisit starts can put it in the tree. A focus
    // attempt against the cached tree would miss it and fall back to
    // fetching the target's subtree. It lands below the first viewport, so
    // seeing it proves the focus scroll ran.
    late List<ThreadViewComment> cachedThreads;
    late List<ThreadViewComment> refreshedThreads;

    setUp(() {
      cachedThreads = List.generate(80, (index) => thread('filler-$index'));
      refreshedThreads = [
        ...cachedThreads.take(40),
        target,
        ...cachedThreads.skip(40),
      ];
    });

    Future<void> cacheVisitWithMorePages(WidgetTester tester) async {
      firstPages.add(
        Completer<CommentsResponse>()
          ..complete(response(cachedThreads, cursor: 'page-2')),
      );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      comments = cache.peekProvider(postUri)!;
      expect(comments.hasMore, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      requests.clear();
    }

    Future<void> reopenFocusedAndLand(WidgetTester tester) async {
      final focusedRefresh = Completer<CommentsResponse>();
      firstPages.add(focusedRefresh);
      await tester.pumpWidget(app(focusCommentUri: target.comment.uri));
      expect(identical(cache.peekProvider(postUri), comments), isTrue);
      // The first frame runs the post-frame focus attempt.
      await tester.pump();
      focusedRefresh.complete(response(refreshedThreads));
      for (var frame = 0; frame < 100; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    void expectFocusedInRefreshedTree(WidgetTester tester) {
      expect(
        requests.whereType<String>(),
        isEmpty,
        reason: 'the refreshed tree holds the target; no subtree fetch',
      );
      expect(find.byType(FocusedThreadScreen), findsNothing);
      expect(find.text(failureMessage), findsNothing);
      expect(position(tester).pixels, greaterThan(0));
      expect(find.text(targetContent).hitTestable(), findsOneWidget);
    }

    testCachedVisit('with a load-more in flight', (tester) async {
      await cacheVisitWithMorePages(tester);
      nextPage = Completer<CommentsResponse>();
      unawaited(comments.loadMoreComments());
      expect(comments.isLoadingMore, isTrue);

      await reopenFocusedAndLand(tester);

      expectFocusedInRefreshedTree(tester);
      nextPage!.complete(response([thread('late-page')]));
      await tester.pump();
      expect(
        comments.comments.length,
        refreshedThreads.length,
        reason: 'the superseded next page must not append',
      );
    });

    testCachedVisit('with a quiet refresh in flight', (tester) async {
      await cacheVisitWithMorePages(tester);
      final quietRefresh = Completer<CommentsResponse>();
      firstPages.add(quietRefresh);
      unawaited(comments.loadComments(refresh: true, quiet: true));
      expect(comments.isLoading, isFalse);

      await reopenFocusedAndLand(tester);

      expectFocusedInRefreshedTree(tester);
      quietRefresh.complete(response(cachedThreads));
      await tester.pump();
      expect(
        find.text(targetContent).hitTestable(),
        findsOneWidget,
        reason: 'the superseded quiet response must not replace the tree',
      );
    });
  });
}
