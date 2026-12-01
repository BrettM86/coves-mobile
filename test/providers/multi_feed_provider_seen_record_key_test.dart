// MultiFeedProvider stamps every loaded item with the seen-reporting record
// key of the request that loaded it, and keeps each page's own reqId and
// feedContext.

import 'dart:async';

import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

/// Every feed request gets its own completer, so a test decides when each
/// response lands.
class _Harness {
  _Harness({String? signedInDid})
    : authProvider = FakeAuthProvider(signedInDid: signedInDid) {
    when(
      apiService.getDiscover(
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) {
      final request = Completer<TimelineResponse>();
      discoverRequests.add(request);
      return request.future;
    });
    when(
      apiService.getTimeline(
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) {
      final request = Completer<TimelineResponse>();
      timelineRequests.add(request);
      return request.future;
    });

    provider = MultiFeedProvider(
      authProvider,
      apiService: apiService,
      postChangeBroadcast: PostChangeBroadcast(),
      sessionKeyOf: unchangingSessionKey,
    );
  }

  final FakeAuthProvider authProvider;
  final MockCovesApiService apiService = MockCovesApiService();
  final List<Completer<TimelineResponse>> discoverRequests = [];
  final List<Completer<TimelineResponse>> timelineRequests = [];
  late final MultiFeedProvider provider;

  /// (rkey, seenRecordKey, reqId, feedContext) of every post in [type].
  List<(String, String?, String?, String?)> stamps(FeedType type) => [
    for (final post in provider.getState(type).posts)
      (post.post.rkey, post.seenRecordKey, post.reqId, post.feedContext),
  ];

  void dispose() {
    provider.dispose();
    authProvider.dispose();
  }
}

/// An item as TimelineResponse.fromJson builds it: the envelope's reqId
/// copied on, and the item's own feedContext.
FeedViewPost _feedPost(String id, {String? reqId, String? feedContext}) {
  return FeedViewPost(
    post: PostView(
      uri: 'at://did:plc:author/social.coves.community.post/$id',
      cid: 'cid-$id',
      rkey: id,
      author: AuthorView(did: 'did:plc:author', handle: 'author.test'),
      community: CommunityRef(did: 'did:plc:community', name: 'testcove'),
      createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
      indexedAt: DateTime.parse('2026-01-01T00:00:00Z'),
      record: PostRecord(title: 'Post $id', content: 'Body $id'),
      stats: PostStats(upvotes: 1, downvotes: 0, score: 1, commentCount: 0),
    ),
    reqId: reqId,
    feedContext: feedContext,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Discover items carry the key of the request that loaded them: '
      'discover-hot until the new-sort page lands, then new', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);

    unawaited(harness.provider.loadFeed(FeedType.discover, refresh: true));
    harness.discoverRequests.last.complete(
      TimelineResponse(
        feed: [_feedPost('hot-post', reqId: 'r-hot', feedContext: 'c-hot')],
        reqId: 'r-hot',
      ),
    );
    await pumpEventQueue();

    expect(harness.stamps(FeedType.discover), [
      ('hot-post', 'discover-hot', 'r-hot', 'c-hot'),
    ]);

    harness.provider.setSort('new');
    unawaited(harness.provider.loadFeed(FeedType.discover));
    await pumpEventQueue();

    // The new-sort page is still in flight: the hot items on screen keep
    // the key of their own request.
    expect(harness.discoverRequests, hasLength(2));
    expect(harness.stamps(FeedType.discover), [
      ('hot-post', 'discover-hot', 'r-hot', 'c-hot'),
    ]);

    harness.discoverRequests.last.complete(
      TimelineResponse(
        feed: [_feedPost('new-post', reqId: 'r-new', feedContext: 'c-new')],
        reqId: 'r-new',
      ),
    );
    await pumpEventQueue();

    expect(harness.stamps(FeedType.discover), [
      ('new-post', 'new', 'r-new', 'c-new'),
    ]);
  });

  test('each Discover page keeps its own reqId and feedContext', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);

    unawaited(harness.provider.loadFeed(FeedType.discover, refresh: true));
    harness.discoverRequests.last.complete(
      TimelineResponse(
        feed: [
          _feedPost('a', reqId: 'r1', feedContext: 'c1-a'),
          _feedPost('b', reqId: 'r1', feedContext: 'c1-b'),
        ],
        cursor: 'page-2',
        reqId: 'r1',
      ),
    );
    await pumpEventQueue();

    unawaited(harness.provider.loadMore(FeedType.discover));
    harness.discoverRequests.last.complete(
      TimelineResponse(
        feed: [_feedPost('c', reqId: 'r2', feedContext: 'c2-c')],
        reqId: 'r2',
      ),
    );
    await pumpEventQueue();

    expect(harness.stamps(FeedType.discover), [
      ('a', 'discover-hot', 'r1', 'c1-a'),
      ('b', 'discover-hot', 'r1', 'c1-b'),
      ('c', 'discover-hot', 'r2', 'c2-c'),
    ]);
  });

  test('For You items carry the hot key', () async {
    final harness = _Harness(signedInDid: 'did:plc:viewer');
    addTearDown(harness.dispose);

    unawaited(harness.provider.loadFeed(FeedType.forYou, refresh: true));
    harness.timelineRequests.last.complete(
      TimelineResponse(
        feed: [_feedPost('home-post', reqId: 'r-home')],
        reqId: 'r-home',
      ),
    );
    await pumpEventQueue();

    expect(harness.stamps(FeedType.forYou), [
      ('home-post', 'hot', 'r-home', null),
    ]);
  });
}
