import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:flutter_test/flutter_test.dart';

const _postUri = 'at://did:plc:author/social.coves.community.post/3abc';

/// Literal removedPost item as served by the backend, plus [extra] keys.
Map<String, dynamic> _removedPostJson([
  Map<String, dynamic> extra = const {},
]) => <String, dynamic>{
  r'$type': 'social.coves.community.post.defs#removedPost',
  'uri': _postUri,
  'removed': true,
  'code': 'spam',
  ...extra,
};

/// Literal moderatedPost item as served by the backend, plus [extra] keys.
Map<String, dynamic> _moderatedPostJson([
  Map<String, dynamic> extra = const {},
]) => <String, dynamic>{
  r'$type': 'social.coves.community.post.defs#moderatedPost',
  'uri': _postUri,
  'moderation': <String, dynamic>{
    'state': 'removed',
    'sources': <dynamic>[
      <String, dynamic>{
        'authorityDid': 'did:web:coves.social',
        'scope': <String, dynamic>{'kind': 'instance'},
      },
    ],
  },
  ...extra,
};

/// The community capabilities parsed from [json], whichever tombstone it is.
Set<CommunityModerationCapability> _communityCapabilities(
  Map<String, dynamic> json,
) {
  final result = PostGetResult.fromJson(json);
  return switch (result) {
    PostGetCommunityRemoved(:final viewerCommunityModeration) =>
      viewerCommunityModeration,
    PostGetModerated(:final viewerCommunityModeration) =>
      viewerCommunityModeration,
    _ => fail('expected a tombstone, got $result'),
  };
}

void main() {
  final tombstones =
      <String, Map<String, dynamic> Function(Map<String, dynamic>)>{
        'removedPost': _removedPostJson,
        'moderatedPost': _moderatedPostJson,
      };

  for (final MapEntry(key: kind, value: build) in tombstones.entries) {
    group('$kind viewer.communityModeration', () {
      test('B1 ["restore", "zzz"] parses to {restore}', () {
        expect(
          _communityCapabilities(
            build({
              'viewer': <String, dynamic>{
                'communityModeration': <dynamic>['restore', 'zzz'],
              },
            }),
          ),
          {CommunityModerationCapability.restore},
        );
      });

      final emptyRows = <String, Map<String, dynamic>>{
        'no viewer': {},
        'viewer without communityModeration': {
          'viewer': <String, dynamic>{'saved': true},
        },
        'communityModeration not a list': {
          'viewer': <String, dynamic>{'communityModeration': 'restore'},
        },
      };

      for (final MapEntry(key: name, value: extra) in emptyRows.entries) {
        test('B1 $name parses to no capabilities', () {
          expect(_communityCapabilities(build(extra)), isEmpty);
        });
      }
    });
  }

  test('B1 a moderatedPost keeps viewer.moderation beside '
      'viewer.communityModeration', () {
    final result = PostGetResult.fromJson(
      _moderatedPostJson({
        'viewer': <String, dynamic>{
          'moderation': <dynamic>['restore'],
          'communityModeration': <dynamic>['restore'],
        },
      }),
    );

    expect(result, isA<PostGetModerated>());
    final moderated = result as PostGetModerated;
    expect(moderated.viewerModeration, {ModerationCapability.restore});
    expect(moderated.viewerCommunityModeration, {
      CommunityModerationCapability.restore,
    });
  });
}
