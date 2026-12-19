import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/services/link_sharer.dart';
import 'package:coves_flutter/widgets/icons/reply_icon.dart';
import 'package:coves_flutter/widgets/icons/share_icon.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/semantics_helpers.dart';
import 'a11y_helpers.dart';

class _RecordingLinkSharer implements LinkSharer {
  final List<String> sharedUrls = [];

  @override
  Future<void> shareLink(
    String url, {
    required Rect sharePositionOrigin,
  }) async {
    sharedUrls.add(url);
  }
}

FeedViewPost _post({int commentCount = 7}) => FeedViewPost(
  post: PostView(
    uri: 'at://did:plc:author123/social.coves.community.postv2/3kabcxyz',
    cid: 'cid123',
    rkey: '3kabcxyz',
    author: AuthorView(did: 'did:plc:author123', handle: 'alice.coves.social'),
    community: CommunityRef(
      did: 'did:plc:community456',
      name: 'Gaming',
      origin: 'coves.social',
    ),
    createdAt: DateTime(2024),
    indexedAt: DateTime(2024),
    record: const PostRecord(content: 'Body text', title: 'A post title'),
    stats: PostStats(
      upvotes: 12,
      downvotes: 0,
      score: 12,
      commentCount: commentCount,
    ),
  ),
);

void main() {
  late FakeAuthProvider auth;
  late _RecordingLinkSharer linkSharer;

  setUp(() {
    auth = FakeAuthProvider(signedInDid: 'did:plc:viewer');
    linkSharer = _RecordingLinkSharer();
  });

  Future<void> pumpCard(WidgetTester tester, FeedViewPost post) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) =>
              Scaffold(body: PostCard(post: post, sessionStamp: null)),
        ),
        GoRoute(
          path: '/post/:uri',
          builder: (context, state) =>
              const Scaffold(body: Text('DETAIL SCREEN')),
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
          ...postCardProviders(auth: auth),
          Provider<LinkSharer>.value(value: linkSharer),
        ],
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder share() => find.bySemanticsLabel('Share post');

  testWidgets('the card opens from its title without merging the controls', (
    tester,
  ) async {
    await pumpCard(tester, _post());
    final card = find.bySemanticsLabel(RegExp('A post title'));
    final node = tester.getSemantics(card);
    expect(node, isSemantics(hasTapAction: true));
    expect(node.label, contains('Body text'));
    expect(node.label, isNot(contains('Share post')));
    expect(node.label, isNot(contains('Upvote post')));
    activateBySemantics(tester, card);
    await tester.pumpAndSettle();
    expect(find.text('DETAIL SCREEN'), findsOneWidget);
  });

  testWidgets('Feed title starts at the 16px content inset', (tester) async {
    await pumpCard(tester, _post());
    expect(tester.getTopLeft(find.text('A post title')).dx, 16);
  });

  testWidgets('Post options stays aligned with the title, 18px before Share', (
    tester,
  ) async {
    await pumpCard(tester, _post());
    final icon = tester.getRect(find.byIcon(Icons.more_horiz));
    final shareIcon = tester.getRect(find.byType(ShareIcon));
    expect(icon.left, tester.getTopLeft(find.text('A post title')).dx);
    expect(icon.width, 18);
    expect(shareIcon.left - icon.right, 18);

    final options = find.byTooltip('Post options');
    expectTapTargetAtLeast48(tester, options);
    expectTapTargetAtLeast48(tester, share());
    final target = tester.getRect(options);
    expect(target.overlaps(tester.getRect(share())), isFalse);
    await tester.tapAt(target.centerLeft + const Offset(1, 0));
    await tester.pumpAndSettle();
    expect(find.text('Report post'), findsOneWidget);
    expect(linkSharer.sharedUrls, isEmpty);
  });

  testWidgets('Post options touch target opens the menu beside Share', (
    tester,
  ) async {
    await pumpCard(tester, _post());
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();

    final options = find.byTooltip('Post options');
    expectTapTargetAtLeast48(tester, options);
    expect(tester.getRect(options).overlaps(tester.getRect(share())), isFalse);
    await tester.tapAt(
      tester.getRect(options).bottomRight - const Offset(2, 2),
    );
    await tester.pumpAndSettle();
    expect(find.text('Report post'), findsOneWidget);
    expect(linkSharer.sharedUrls, isEmpty);
  });

  testWidgets('B1 Share post is at least 48x48 and its whole area shares', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpCard(tester, _post());

    expectTapTargetAtLeast48(tester, share());

    activateBySemantics(tester, share());
    await tester.pumpAndSettle();
    expect(linkSharer.sharedUrls, hasLength(1));

    await tapInsideAddedArea(
      tester,
      share(),
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(find.byType(ShareIcon)),
        width: 34,
        height: 38,
      ),
    );
    await tester.pumpAndSettle();
    expect(linkSharer.sharedUrls, hasLength(2));
    handle.dispose();
  });

  testWidgets('B3 card comment button announces the count once', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpCard(tester, _post());

    final button = find.bySemanticsLabel(RegExp('^View 7 comments'));
    expect(tester.getSemantics(button).label, 'View 7 comments');
    expect(
      tester.getSemantics(button),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expect(announcedLabels(tester, button), isNot(contains('7')));

    activateBySemantics(tester, button);
    await tester.pumpAndSettle();
    expect(find.text('DETAIL SCREEN'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('B3 card comment button singular label', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpCard(tester, _post(commentCount: 1));

    final button = find.bySemanticsLabel(RegExp('^View 1 comment'));
    expect(tester.getSemantics(button).label, 'View 1 comment');
    // The reply icon is still drawn: only the announcement changes.
    expect(find.byType(ReplyIcon), findsOneWidget);
    handle.dispose();
  });

  testWidgets('B5 the avatar initial is not a separate tappable node', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpCard(tester, _post());

    final anyNode = find.bySemanticsLabel('Share post');
    expect(activatableLabels(tester, anyNode), isNot(contains('G')));
    expect(announcedLabels(tester, anyNode), isNot(contains('G')));
    expect(unlabeledActivatableNodes(tester, anyNode), isEmpty);
    handle.dispose();
  });

  testWidgets('B5 guard: the community name stays announced and navigates', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpCard(tester, _post());

    final community = find.bySemanticsLabel(RegExp('Gaming'));
    expect(tester.getSemantics(community), isSemantics(hasTapAction: true));

    activateBySemantics(tester, community);
    await tester.pumpAndSettle();
    expect(find.text('COMMUNITY SCREEN'), findsOneWidget);
    handle.dispose();
  });
}
