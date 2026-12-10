// The own profile's Posts and Likes tabs show a withheld post as its
// tombstone in the post's own place, and a replacement puts the live post
// back there.

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/liked_item.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/screens/home/profile_screen.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const String _myDid = 'did:plc:me';
const String _removedCopy = '[Removed by community moderator]';

FeedViewPost _post(String rkey, String title) {
  return FeedViewPost(
    post: PostView(
      uri: 'at://did:plc:me/social.coves.community.post/$rkey',
      cid: 'cid-$rkey',
      rkey: rkey,
      author: AuthorView(did: _myDid, handle: 'me.coves.test'),
      community: CommunityRef(did: 'did:plc:community', name: 'testcove'),
      createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
      indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
      record: PostRecord(title: title, content: 'body'),
      stats: PostStats(upvotes: 1, downvotes: 0, score: 1, commentCount: 0),
    ),
  );
}

final _feed = [
  _post('first', 'First neighbour'),
  _post('mid', 'Middle post'),
  _post('last', 'Last neighbour'),
];

void main() {
  late FakeAuthProvider auth;
  late MockCovesApiService api;

  setUp(() {
    auth = FakeAuthProvider(signedInDid: _myDid, signedInHandle: 'me.test');
    api = MockCovesApiService();
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    when(api.getProfile(actor: _myDid))
        .thenAnswer((_) async => UserProfile(did: _myDid, handle: 'me.test'));
    when(
      api.getAuthorPosts(
        actor: _myDid,
        filter: anyNamed('filter'),
        community: anyNamed('community'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => TimelineResponse(feed: _feed));
    when(
      api.getActorLikes(
        actor: anyNamed('actor'),
        filter: anyNamed('filter'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer(
      (_) async =>
          LikesResponse(feed: [for (final post in _feed) LikedPost(post)]),
    );
  });
  tearDown(() => auth.dispose());

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  for (final tab in ['Posts', 'Likes']) {
    testWidgets('B9 on the $tab tab a withheld post shows as its tombstone '
        'between its neighbours, and its replacement puts the live post back '
        'there', (tester) async {
      tester.view.physicalSize = const Size(540, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final broadcast = PostChangeBroadcast();
      await tester.pumpWidget(
        MultiProvider(
          providers: profileScreenProviders(
            auth: auth,
            apiService: api,
            commentService: MockCommentService(),
            postChangeBroadcast: broadcast,
          ),
          child: MaterialApp(theme: AppTheme.dark, home: const ProfileScreen()),
        ),
      );
      await pumpFrames(tester);
      await tester.tap(find.text(tab));
      await pumpFrames(tester);
      expect(find.text('First neighbour'), findsOneWidget);
      expect(find.text('Middle post'), findsOneWidget);
      expect(find.text('Last neighbour'), findsOneWidget);

      broadcast.withholdPost(
        const PostGetCommunityRemoved(
          uri: 'at://did:plc:me/social.coves.community.post/mid',
        ),
      );
      await pumpFrames(tester);
      expect(find.text('Middle post'), findsNothing);
      expect(find.text(_removedCopy), findsOneWidget);
      expect(
        top(tester, 'First neighbour'),
        lessThan(top(tester, _removedCopy)),
      );
      expect(
        top(tester, _removedCopy),
        lessThan(top(tester, 'Last neighbour')),
      );

      broadcast.replacePost(_post('mid', 'Restored live title').post);
      await pumpFrames(tester);
      expect(find.text(_removedCopy), findsNothing);
      expect(find.text('Restored live title'), findsOneWidget);
      expect(
        top(tester, 'First neighbour'),
        lessThan(top(tester, 'Restored live title')),
      );
      expect(
        top(tester, 'Restored live title'),
        lessThan(top(tester, 'Last neighbour')),
      );
      expect(tester.takeException(), isNull);
    });
  }
}
