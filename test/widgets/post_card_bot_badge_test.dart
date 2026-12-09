import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/widgets/detailed_post_view.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';

/// A post by an aggregator (an automated account) shows a "Bot account" bot
/// icon beside the author's handle on every post author line; a post by a
/// person shows none.
///
/// The finder matches the label anywhere in a semantics node, so it holds
/// whether the icon is its own node or is merged into the tappable author
/// link's announcement.
final _botBadge = find.bySemanticsLabel(RegExp(r'\bBot account\b'));

FeedViewPost _post({required bool aggregator}) => FeedViewPost(
  post: PostView(
    uri: 'at://did:plc:kagi/social.coves.community.postv2/3kpost',
    cid: 'cid-post',
    rkey: '3kpost',
    author: AuthorView(
      did: 'did:plc:kagi',
      handle: 'kagi-news.coves.social',
      displayName: 'Kagi News',
      aggregator: aggregator,
    ),
    community: CommunityRef(did: 'did:plc:community', name: 'worldnews'),
    createdAt: DateTime(2024),
    indexedAt: DateTime(2024),
    record: const PostRecord(content: 'body', title: 'Morning briefing'),
    stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
  ),
);

void main() {
  late FakeAuthProvider auth;

  setUp(() {
    auth = FakeAuthProvider();
  });

  Future<void> pumpPostCard(
    WidgetTester tester,
    FeedViewPost post, {
    bool showHeader = true,
    bool showAuthorFooter = false,
  }) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: PostCard(
              post: post,
              sessionStamp: null,
              showHeader: showHeader,
              showAuthorFooter: showAuthorFooter,
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: postCardProviders(auth: auth),
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
  }

  group('PostCard feed header author line', () {
    testWidgets('an aggregator author shows one Bot account icon', (
      tester,
    ) async {
      await pumpPostCard(tester, _post(aggregator: true));

      expect(find.text('@kagi-news.coves.social'), findsOneWidget);
      expect(_botBadge, findsOneWidget);
    });

    testWidgets('a plain author shows no Bot account icon', (tester) async {
      await pumpPostCard(tester, _post(aggregator: false));

      expect(find.text('@kagi-news.coves.social'), findsOneWidget);
      expect(_botBadge, findsNothing);
    });
  });

  group('PostCard author footer line', () {
    testWidgets('an aggregator author shows one Bot account icon', (
      tester,
    ) async {
      await pumpPostCard(
        tester,
        _post(aggregator: true),
        showHeader: false,
        showAuthorFooter: true,
      );

      expect(find.text('@kagi-news.coves.social'), findsOneWidget);
      expect(_botBadge, findsOneWidget);
    });

    testWidgets('a plain author shows no Bot account icon', (tester) async {
      await pumpPostCard(
        tester,
        _post(aggregator: false),
        showHeader: false,
        showAuthorFooter: true,
      );

      expect(find.text('@kagi-news.coves.social'), findsOneWidget);
      expect(_botBadge, findsNothing);
    });
  });

  group('DetailedPostView author row', () {
    Future<void> pumpDetail(WidgetTester tester, FeedViewPost post) async {
      tester.view.physicalSize = const Size(400, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: SingleChildScrollView(child: DetailedPostView(post: post)),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('an aggregator author shows one Bot account icon', (
      tester,
    ) async {
      await pumpDetail(tester, _post(aggregator: true));

      expect(find.text('@kagi-news.coves.social'), findsOneWidget);
      expect(_botBadge, findsOneWidget);
    });

    testWidgets('a plain author shows no Bot account icon', (tester) async {
      await pumpDetail(tester, _post(aggregator: false));

      expect(find.text('@kagi-news.coves.social'), findsOneWidget);
      expect(_botBadge, findsNothing);
    });
  });
}
