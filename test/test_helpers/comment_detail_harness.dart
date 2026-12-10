// The real PostDetailScreen over a MockCovesApiService for the comment
// moderation tests: providers for one signed-in viewer, the thread served
// by getComments, and teardown inside the test body.

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/streamable_service.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import 'comment_removal_fixtures.dart';
import 'fake_providers.dart';
import 'test_mocks.dart';

/// The comment card showing the comment at [uri].
Finder commentCardOf(String uri) => find.byWidgetPredicate(
  (widget) => widget is CommentCard && widget.comment.uri == uri,
);

/// The "Comment options" trigger of the card for [uri].
Finder commentOptionsOf(String uri) => find.descendant(
  of: commentCardOf(uri),
  matching: find.byTooltip('Comment options'),
);

/// Answers getComments with C served as [targets] in turn: the first call
/// (the thread's first load) serves `targets[0]`, each later call the next
/// one, and the last one repeats. A request for C's replies (parent rkey
/// `c`) serves C's subtree; any other request serves the whole thread.
void answerTargetVersionsInOrder(
  MockCovesApiService api,
  List<CommentView> targets,
) => answerTargetReadsInOrder(api, [
  for (final target in targets) () async => target,
]);

/// Answers getComments as [answerTargetVersionsInOrder] does, with C
/// served by [reads] in turn; a read that throws fails that request.
void answerTargetReadsInOrder(
  MockCovesApiService api,
  List<Future<CommentView> Function()> reads,
) {
  var calls = 0;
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
    final read = reads[calls < reads.length ? calls : reads.length - 1];
    calls++;
    final target = await read();
    final parentRkey = invocation.namedArguments[#parentRkey] as String?;
    return CommentsResponse(
      post: null,
      comments: parentRkey == 'c'
          ? [targetThreadOf(target)]
          : threadsWithTarget(target),
    );
  });
}

/// The providers of one signed-in viewer around the post detail of
/// [removalPost].
class CommentDetailHarness {
  CommentDetailHarness({required this.api, required String viewerDid})
    : auth = FakeAuthProvider(
        signedInDid: viewerDid,
        signedInHandle: '${viewerDid.split(':').last}.coves.test',
      ) {
    authority = ViewerAuthorityProvider(apiService: api, authProvider: auth);
    votes = FakeVoteProvider(auth);
    blocks = BlockProvider(apiService: api, authProvider: auth);
    cache = CommentsProviderCache(
      authProvider: auth,
      voteProvider: votes,
      commentService: MockCommentService(),
      apiService: api,
      sessionKeyOf: () => authority.sessionKey,
    );
  }

  final MockCovesApiService api;
  final FakeAuthProvider auth;
  late final ViewerAuthorityProvider authority;
  late final VoteProvider votes;
  late final BlockProvider blocks;
  late final CommentsProviderCache cache;

  /// Pumps the post detail screen in a [size] view and lets the thread
  /// load.
  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1080, 2400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
          Provider<CovesApiService>.value(value: api),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<ViewerAuthorityProvider>.value(
            value: authority,
          ),
          ChangeNotifierProvider<VoteProvider>.value(value: votes),
          ChangeNotifierProvider<BlockProvider>.value(value: blocks),
          Provider<CommentsProviderCache>.value(value: cache),
          Provider<StreamableService>.value(value: StreamableService()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: PostDetailScreen(sessionStamp: null, post: removalPost()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Unmounts the tree and disposes the providers. Call it inside the test
  /// body: the comments provider's periodic timer must be cancelled before
  /// the binding checks for pending timers.
  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    cache.dispose();
    blocks.dispose();
    votes.dispose();
    authority.dispose();
    auth.dispose();
  }
}
