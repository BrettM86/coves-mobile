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

import '../test_helpers/semantics_helpers.dart';
import '../test_helpers/test_mocks.dart';
import 'a11y_helpers.dart';

void main() {
  late MockAuthProvider auth;
  late MockVoteProvider votes;
  late BlockProvider blocks;

  setUp(() {
    auth = MockAuthProvider();
    votes = MockVoteProvider();
    // Signed in as someone other than the author, so the menu carries the
    // moderation items.
    when(auth.isAuthenticated).thenReturn(true);
    when(auth.did).thenReturn('did:plc:viewer999');
    when(votes.isLiked(any)).thenReturn(false);
    when(votes.getVoteState(any)).thenReturn(null);
    when(votes.isPending(any)).thenReturn(false);
    when(votes.getAdjustedScore(any, any))
        .thenAnswer((invocation) => invocation.positionalArguments[1] as int);
    blocks = BlockProvider(
      apiService: MockCovesApiService(),
      authProvider: auth,
    );
  });

  Future<void> pumpCard(
    WidgetTester tester, {
    VoidCallback? onTap,
    bool showThreadLine = true,
    int depth = 0,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<VoteProvider>.value(value: votes),
          ChangeNotifierProvider<BlockProvider>.value(value: blocks),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: CommentCard(
              comment: CommentView(
                uri: 'at://did:plc:commenter789/social.coves.community.comment/3kcmt001',
                cid: 'cid-comment',
                record: const CommentRecord(content: 'A comment'),
                createdAt: DateTime(2025),
                indexedAt: DateTime(2025),
                author: AuthorView(
                  did: 'did:plc:commenter789',
                  handle: 'bob.coves.social',
                ),
                post: CommentRef(
                  uri: 'at://did:plc:author123/social.coves.community.postv2/3kabcxyz',
                  cid: 'cid123',
                ),
                stats: const CommentStats(upvotes: 5, downvotes: 1, score: 4),
              ),
              sessionStamp: null,
              onTap: onTap,
              showThreadLine: showThreadLine,
              depth: depth,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder trigger() => find.byTooltip('Comment options');
  final icon = find.byIcon(Icons.more_horiz);

  testWidgets('B2 Comment options is at least 48x48 and opens the menu', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpCard(tester);

    expectTapTargetAtLeast48(tester, trigger());

    activateBySemantics(tester, trigger());
    await tester.pumpAndSettle();
    expect(find.text('Report comment'), findsOneWidget);
    await tester.tapAt(const Offset(390, 790));
    await tester.pumpAndSettle();
    expect(find.text('Report comment'), findsNothing);

    await tapInsideAddedArea(
      tester,
      trigger(),
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(icon),
        width: 18,
        height: 18,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Report comment'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('Comment options stays at the content edge without Reply', (
    tester,
  ) async {
    await pumpCard(tester);
    expect(tester.getTopLeft(icon).dx, 20);
  });

  testWidgets('Comment options stays at the content edge, 18px before Reply', (
    tester,
  ) async {
    var replies = 0;
    await pumpCard(tester, onTap: () => replies++);
    final reply = find.bySemanticsLabel('Reply to comment');
    final replyIcon = find.descendant(
      of: reply,
      matching: find.byType(CustomPaint),
    );
    final menuIcon = tester.getRect(icon);
    expect(menuIcon.left, 20);
    expect(menuIcon.width, 18);
    expect(tester.getTopLeft(replyIcon).dx - menuIcon.right, 18);

    expectTapTargetAtLeast48(tester, trigger());
    expectTapTargetAtLeast48(tester, reply);
    final target = tester.getRect(trigger());
    expect(target.overlaps(tester.getRect(reply)), isFalse);
    await tester.tapAt(target.centerLeft + const Offset(1, 0));
    await tester.pumpAndSettle();
    expect(find.text('Report comment'), findsOneWidget);
    expect(replies, 0);
  });

  testWidgets('Nested replies retain the 18px gap at the indented edge', (
    tester,
  ) async {
    await pumpCard(tester, depth: 5, onTap: () {});
    final menuIcon = tester.getRect(icon);
    final reply = find.bySemanticsLabel('Reply to comment');
    final replyIcon = find.descendant(
      of: reply,
      matching: find.byType(CustomPaint),
    );
    expect(menuIcon.left, 50);
    expect(tester.getTopLeft(replyIcon).dx - menuIcon.right, 18);
    expectTapTargetAtLeast48(tester, trigger());
    expect(tester.getRect(trigger()).overlaps(tester.getRect(reply)), isFalse);
  });

  testWidgets('Comment options touch target opens the menu beside Reply', (
    tester,
  ) async {
    var replies = 0;
    await pumpCard(tester, onTap: () => replies++);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();

    final reply = find.bySemanticsLabel('Reply to comment');
    expectTapTargetAtLeast48(tester, trigger());
    expect(tester.getRect(trigger()).overlaps(tester.getRect(reply)), isFalse);
    await tester.tapAt(
      tester.getRect(trigger()).bottomRight - const Offset(2, 2),
    );
    await tester.pumpAndSettle();
    expect(find.text('Report comment'), findsOneWidget);
    expect(replies, 0);
  });

  testWidgets('Reply button is at least 48x48 and invokes onTap once', (
    tester,
  ) async {
    var taps = 0;
    await pumpCard(tester, onTap: () => taps++);

    final reply = find.bySemanticsLabel('Reply to comment');
    expect(reply, findsOneWidget);
    expect(find.text('Reply'), findsOneWidget);
    expectTapTargetAtLeast48(tester, reply);

    await tester.tap(reply);
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets(
    'Flat comments hide Reply and align the menu at the content edge',
    (tester) async {
      await pumpCard(tester, onTap: () {}, showThreadLine: false);

      expect(tester.getTopLeft(icon).dx, 16);
      expectTapTargetAtLeast48(tester, trigger());
      expect(find.text('Reply'), findsNothing);
      expect(find.bySemanticsLabel('Reply to comment'), findsNothing);
    },
  );
}
