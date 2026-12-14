import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/op_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/test_mocks.dart';

final _opSemantics = find.bySemanticsLabel(RegExp(r'\bOriginal poster\b'));

void main() {
  late MockAuthProvider mockAuthProvider;
  late MockVoteProvider mockVoteProvider;
  late MockCovesApiService mockApiService;
  late BlockProvider blockProvider;

  setUp(() {
    mockAuthProvider = MockAuthProvider();
    mockVoteProvider = MockVoteProvider();
    mockApiService = MockCovesApiService();
    blockProvider = BlockProvider(
      apiService: mockApiService,
      authProvider: mockAuthProvider,
    );

    when(mockAuthProvider.isAuthenticated).thenReturn(false);
    when(mockVoteProvider.isLiked(any)).thenReturn(false);
    when(mockVoteProvider.getVoteState(any)).thenReturn(null);
    when(mockVoteProvider.isPending(any)).thenReturn(false);
    when(mockVoteProvider.getAdjustedScore(any, any))
        .thenAnswer((invocation) => invocation.positionalArguments[1] as int);
  });

  PostView parentPost({String authorDid = 'did:plc:op'}) => PostView(
    uri: 'at://did:plc:op/social.coves.community.postv2/123',
    cid: 'post-cid',
    rkey: '123',
    author: AuthorView(did: authorDid, handle: 'op.coves.social'),
    community: CommunityRef(
      did: 'did:plc:comm',
      name: 'atproto-dev',
      origin: 'coves.social',
    ),
    createdAt: DateTime(2025),
    indexedAt: DateTime(2025),
    record: const PostRecord(content: 'Post body', title: 'Post title'),
    stats: PostStats(upvotes: 10, downvotes: 0, score: 10, commentCount: 1),
  );

  CommentView comment({
    String authorDid = 'did:plc:op',
    String handle = 'op.coves.social',
    bool isDeleted = false,
  }) => CommentView(
    uri: 'at://did:plc:op/social.coves.community.comment/1',
    cid: 'cid-1',
    record: isDeleted ? null : const CommentRecord(content: 'Thanks!'),
    createdAt: DateTime(2025),
    indexedAt: DateTime(2025),
    isDeleted: isDeleted,
    author: isDeleted ? null : AuthorView(did: authorDid, handle: handle),
    post: CommentRef(
      uri: 'at://did:plc:op/social.coves.community.postv2/123',
      cid: 'post-cid',
    ),
    stats: const CommentStats(upvotes: 3, score: 3),
  );

  Future<void> pumpComment(
    WidgetTester tester, {
    required CommentView comment,
    PostView? parentPost,
    ThemeData? theme,
  }) {
    return tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: mockAuthProvider),
          ChangeNotifierProvider<VoteProvider>.value(value: mockVoteProvider),
          ChangeNotifierProvider<BlockProvider>.value(value: blockProvider),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.dark,
          home: Scaffold(
            body: CommentCard(
              comment: comment,
              parentPost: parentPost,
              sessionStamp: null,
            ),
          ),
        ),
      ),
    );
  }

  group('CommentCard OP badge', () {
    testWidgets(
      'shows OP badge with Original poster semantics for post author',
      (tester) async {
        await pumpComment(tester, comment: comment(), parentPost: parentPost());

        expect(find.byType(OpBadge), findsOneWidget);
        expect(find.text('OP'), findsOneWidget);
        expect(_opSemantics, findsOneWidget);
      },
    );

    testWidgets('renders cleanly in light mode as well', (tester) async {
      await pumpComment(
        tester,
        comment: comment(),
        parentPost: parentPost(),
        theme: AppTheme.light,
      );

      expect(find.byType(OpBadge), findsOneWidget);
      expect(find.text('OP'), findsOneWidget);
    });

    testWidgets('hides OP badge when comment author differs from post author', (
      tester,
    ) async {
      await pumpComment(
        tester,
        comment: comment(authorDid: 'did:plc:other', handle: 'other.social'),
        parentPost: parentPost(),
      );

      expect(find.byType(OpBadge), findsNothing);
      expect(_opSemantics, findsNothing);
    });

    testWidgets('hides OP badge when parentPost is null', (tester) async {
      await pumpComment(tester, comment: comment());

      expect(find.byType(OpBadge), findsNothing);
    });

    testWidgets('hides OP badge on deleted/tombstoned comments', (
      tester,
    ) async {
      await pumpComment(
        tester,
        comment: comment(isDeleted: true),
        parentPost: parentPost(),
      );

      expect(find.byType(OpBadge), findsNothing);
    });
  });
}
