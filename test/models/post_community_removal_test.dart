// PostView.communityRemoval: the community removal notice the appview serves
// only on the author's own view of a removed post.
import 'package:coves_flutter/models/post.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> postJson({Object? communityRemoval}) {
    return <String, dynamic>{
      'uri': 'at://did:plc:author/social.coves.community.post/123',
      'cid': 'bafypostcid',
      'rkey': '123',
      'author': <String, dynamic>{
        'did': 'did:plc:author',
        'handle': 'author.test',
      },
      'community': <String, dynamic>{
        'did': 'did:plc:community',
        'name': 'testcove',
      },
      'createdAt': '2025-01-01T12:00:00Z',
      'indexedAt': '2025-01-01T12:00:05Z',
      'record': <String, dynamic>{'title': 'Title', 'content': 'Body'},
      'communityRemoval': ?communityRemoval,
      'stats': <String, dynamic>{
        'upvotes': 0,
        'downvotes': 0,
        'score': 0,
        'commentCount': 0,
      },
    };
  }

  group('PostView.fromJson communityRemoval', () {
    test('parses a served removal with its code and message', () {
      final post = PostView.fromJson(
        postJson(
          communityRemoval: <String, dynamic>{'code': 'spam', 'reason': 'x'},
        ),
      );

      expect(post.communityRemoval?.code, 'spam');
      expect(post.communityRemoval?.reason, 'x');
    });

    test('keeps a code the app does not know yet', () {
      final post = PostView.fromJson(
        postJson(communityRemoval: <String, dynamic>{'code': 'zzz-new'}),
      );

      expect(post.communityRemoval?.code, 'zzz-new');
      expect(post.communityRemoval?.reason, null);
    });

    // Negative rows: these pass against the stub too, since it never parses.
    final nullRows = <String, Object?>{
      'absent': null,
      'not a map': 'spam',
      'missing code': <String, dynamic>{'reason': 'x'},
    };
    for (final MapEntry(key: name, value: raw) in nullRows.entries) {
      test('is null when communityRemoval is $name', () {
        final post = PostView.fromJson(postJson(communityRemoval: raw));
        expect(post.communityRemoval, null);
      });
    }
  });

  group('PostView.copyWith communityRemoval', () {
    test('keeps communityRemoval when another field changes', () {
      final post = PostView(
        uri: 'at://did:plc:author/social.coves.community.post/123',
        cid: 'bafypostcid',
        rkey: '123',
        author: AuthorView(did: 'did:plc:author', handle: 'author.test'),
        community: CommunityRef(did: 'did:plc:community', name: 'testcove'),
        createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
        indexedAt: DateTime.parse('2025-01-01T12:00:05Z'),
        record: const PostRecord(title: 'Title', content: 'Body'),
        stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
        communityRemoval: const CommunityRemoval(code: 'spam', reason: 'x'),
      );

      final copy = post.copyWith(
        stats: PostStats(upvotes: 5, downvotes: 0, score: 5, commentCount: 0),
      );

      expect(copy.stats.upvotes, 5);
      expect(copy.communityRemoval?.code, 'spam');
      expect(copy.communityRemoval?.reason, 'x');
    });
  });
}
