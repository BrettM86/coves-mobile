// An open community feed shows a withheld post as its tombstone in the
// post's own place, and a replacement puts the live post back there.

import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/test_mocks.dart';

const String _middleUri = 'at://did:plc:author/social.coves.community.post/mid';
const String _removedCopy = '[Removed by community moderator]';

void main() {
  late MockCovesApiService apiService;

  setUp(() {
    apiService = MockCovesApiService();
    when(apiService.getCommunity(community: anyNamed('community')))
        .thenAnswer((_) async => buildFeedTestCommunity());
    when(
      apiService.getCommunityFeed(
        community: anyNamed('community'),
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer(
      (_) async => TimelineResponse(
        feed: [
          buildFeedTestPost(rkey: 'first', title: 'First neighbour'),
          buildFeedTestPost(rkey: 'mid', title: 'Middle post'),
          buildFeedTestPost(rkey: 'last', title: 'Last neighbour'),
        ],
      ),
    );
  });

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  testWidgets('B3 a withheld post shows as its tombstone between its '
      'neighbours, and its replacement puts the live post back there', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final broadcast = PostChangeBroadcast();
    await pumpCommunityFeedScreen(
      tester,
      apiService,
      postChangeBroadcast: broadcast,
    );
    await tester.pumpAndSettle();
    expect(find.text('First neighbour'), findsOneWidget);
    expect(find.text('Middle post'), findsOneWidget);
    expect(find.text('Last neighbour'), findsOneWidget);

    // A uri that is not in the feed changes nothing.
    broadcast.withholdPost(
      const PostGetCommunityRemoved(
        uri: 'at://did:plc:author/social.coves.community.post/not-loaded',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('First neighbour'), findsOneWidget);
    expect(find.text('Middle post'), findsOneWidget);
    expect(find.text('Last neighbour'), findsOneWidget);
    expect(find.text(_removedCopy), findsNothing);

    broadcast.withholdPost(const PostGetCommunityRemoved(uri: _middleUri));
    await tester.pumpAndSettle();
    expect(find.text('Middle post'), findsNothing);
    expect(find.text(_removedCopy), findsOneWidget);
    expect(top(tester, 'First neighbour'), lessThan(top(tester, _removedCopy)));
    expect(top(tester, _removedCopy), lessThan(top(tester, 'Last neighbour')));

    broadcast.replacePost(
      buildFeedTestPost(rkey: 'mid', title: 'Restored live title').post,
    );
    await tester.pumpAndSettle();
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
