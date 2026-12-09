import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/test_mocks.dart';

/// A comment by an aggregator (an automated account) shows a "Bot account"
/// bot icon beside the author's handle; a comment by a person shows none.
///
/// The finder matches the label anywhere in a semantics node, so it holds
/// whether the icon is its own node or is merged into the tappable author
/// link's announcement.
final _botBadge = find.bySemanticsLabel(RegExp(r'\bBot account\b'));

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

  CommentView comment({required bool aggregator}) => CommentView(
    uri: 'at://did:plc:bot/social.coves.community.comment/1',
    cid: 'cid-1',
    record: const CommentRecord(content: 'Summary attached.'),
    createdAt: DateTime(2025),
    indexedAt: DateTime(2025),
    author: AuthorView(
      did: 'did:plc:bot',
      handle: 'tldr-bot.coves.social',
      displayName: 'TLDR Bot',
      aggregator: aggregator,
    ),
    post: CommentRef(uri: 'at://did:plc:test/post/123', cid: 'post-cid'),
    stats: const CommentStats(upvotes: 5, downvotes: 1, score: 4),
  );

  Future<void> pumpComment(WidgetTester tester, CommentView comment) {
    return tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: mockAuthProvider),
          ChangeNotifierProvider<VoteProvider>.value(value: mockVoteProvider),
          ChangeNotifierProvider<BlockProvider>.value(value: blockProvider),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: CommentCard(comment: comment, sessionStamp: null),
          ),
        ),
      ),
    );
  }

  group('CommentCard author line', () {
    testWidgets('an aggregator author shows one Bot account icon', (
      tester,
    ) async {
      await pumpComment(tester, comment(aggregator: true));

      expect(find.text('@tldr-bot.coves.social'), findsOneWidget);
      expect(_botBadge, findsOneWidget);
    });

    testWidgets('a plain author shows no Bot account icon', (tester) async {
      await pumpComment(tester, comment(aggregator: false));

      expect(find.text('@tldr-bot.coves.social'), findsOneWidget);
      expect(_botBadge, findsNothing);
    });
  });
}
