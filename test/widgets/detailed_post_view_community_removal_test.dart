// The author's view of a post the community's moderators removed: the detail
// view shows the removal notice, its code as text, and the moderator's message.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/services/streamable_service.dart';
import 'package:coves_flutter/widgets/detailed_post_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _title = "Removed by the community's moderators";
const _messageKey = Key('community-removal-message');
const _message = 'Please read rule 3';

void main() {
  /// A tall phone surface; DetailedPostView is an unbounded Column scrolled
  /// like the real SliverList in post_detail_screen.dart.
  Future<void> pumpDetail(WidgetTester tester, FeedViewPost post) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<StreamableService>.value(value: StreamableService()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: SingleChildScrollView(child: DetailedPostView(post: post)),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  FeedViewPost makePost(CommunityRemoval? removal) {
    const uri = 'at://did:plc:author/social.coves.community.post/aaa';
    return FeedViewPost(
      post: PostView(
        uri: uri,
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
    await pumpDetail(
      tester,
      makePost(const CommunityRemoval(code: 'spam', reason: _message)),
    );

    expect(find.text(_title), findsOneWidget);
    expect(find.text('Spam'), findsOneWidget);
    expect(find.textContaining(_message), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(_messageKey),
        matching: find.textContaining(_message),
        matchRoot: true,
      ),
      findsOneWidget,
    );
  });

  testWidgets('with no moderator message shows no message line', (
    tester,
  ) async {
    await pumpDetail(tester, makePost(const CommunityRemoval(code: 'spam')));

    expect(find.text(_title), findsOneWidget);
    expect(find.text('Spam'), findsOneWidget);
    expect(find.byKey(_messageKey), findsNothing);
  });
}
