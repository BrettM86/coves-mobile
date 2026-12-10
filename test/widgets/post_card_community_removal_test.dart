// The author's feed card for a post the community's moderators removed shows
// the removal notice, its code as text, and the moderator's message.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';

const _title = "Removed by the community's moderators";
const _message = 'Please read rule 3';

void main() {
  Future<void> pumpCard(WidgetTester tester, FeedViewPost post) async {
    // PostCard's subtree navigates with go_router, so it needs a router.
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) =>
              Scaffold(body: PostCard(post: post, sessionStamp: null)),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: postCardProviders(auth: FakeAuthProvider()),
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
    await tester.pump();
  }

  FeedViewPost makePost(CommunityRemoval? removal) {
    return FeedViewPost(
      post: PostView(
        uri: 'at://did:plc:author/social.coves.community.post/aaa',
        cid: 'cid-aaa',
        rkey: 'aaa',
        author: AuthorView(did: 'did:plc:author', handle: 'author.test'),
        community: CommunityRef(
          did: 'did:plc:community',
          name: 'test-community',
        ),
        createdAt: DateTime(2024),
        indexedAt: DateTime(2024),
        record: const PostRecord(
          title: 'A post the moderators removed',
          content: 'Text-only body',
        ),
        stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
        communityRemoval: removal,
      ),
    );
  }

  testWidgets('shows the notice, the code text and the moderator message', (
    tester,
  ) async {
    await pumpCard(
      tester,
      makePost(const CommunityRemoval(code: 'spam', reason: _message)),
    );

    expect(find.text(_title), findsOneWidget);
    expect(find.text('Spam'), findsOneWidget);
    expect(find.textContaining(_message), findsOneWidget);
  });

  // Negative case: passes on the stub too.
  testWidgets('a post without communityRemoval shows no notice', (
    tester,
  ) async {
    await pumpCard(tester, makePost(null));

    expect(find.text('A post the moderators removed'), findsOneWidget);
    expect(find.text(_title), findsNothing);
  });
}
