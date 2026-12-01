import 'package:coves_flutter/models/post.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> postJson(String rkey) => {
  'uri': 'at://did:plc:author/social.coves.community.post/$rkey',
  'cid': 'cid-$rkey',
  'rkey': rkey,
  'author': {'did': 'did:plc:author', 'handle': 'test.user'},
  'community': {'did': 'did:plc:community', 'name': 'testcove'},
  'createdAt': '2025-01-01T12:00:00Z',
  'indexedAt': '2025-01-01T12:00:00Z',
  'record': {'title': 'Post $rkey', 'content': 'Body'},
  'stats': {'upvotes': 0, 'downvotes': 0, 'score': 0, 'commentCount': 0},
};

void main() {
  test('B10 fromJson copies the envelope reqId onto items and parses '
      'feedContext per item', () {
    final response = TimelineResponse.fromJson({
      'reqId': 'req-1',
      'cursor': 'cursor-1',
      'feed': [
        {'post': postJson('a'), 'feedContext': 'ctx-a'},
        {'post': postJson('b')},
      ],
    });

    expect(response.reqId, 'req-1');
    expect(
      [
        for (final item in response.feed)
          (item.post.uri, item.reqId, item.feedContext, item.seenRecordKey),
      ],
      [
        (
          'at://did:plc:author/social.coves.community.post/a',
          'req-1',
          'ctx-a',
          null,
        ),
        (
          'at://did:plc:author/social.coves.community.post/b',
          'req-1',
          null,
          null,
        ),
      ],
    );
  });

  test('B10 copyWith keeps feedContext, reqId and seenRecordKey', () {
    final original = FeedViewPost.fromJson({'post': postJson('a')});
    final stamped = FeedViewPost(
      post: original.post,
      feedContext: 'ctx-a',
      reqId: 'req-1',
      seenRecordKey: 'discover-hot',
    );
    final replacement = FeedViewPost.fromJson({'post': postJson('b')}).post;

    final copied = stamped.copyWith(post: replacement);
    final restamped = stamped.copyWith(seenRecordKey: 'new');

    expect(
      (copied.post.uri, copied.feedContext, copied.reqId, copied.seenRecordKey),
      (
        'at://did:plc:author/social.coves.community.post/b',
        'ctx-a',
        'req-1',
        'discover-hot',
      ),
    );
    expect(
      (restamped.feedContext, restamped.reqId, restamped.seenRecordKey),
      ('ctx-a', 'req-1', 'new'),
    );
  });
}
