import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('B1 comment viewer community capabilities', () {
    for (final row
        in <
          ({
            String name,
            Map<String, dynamic> json,
            Set<CommunityModerationCapability> expected,
          })
        >[
          (
            name: 'known token kept, unknown token skipped',
            json: {
              'communityModeration': ['remove', 'x'],
            },
            expected: {CommunityModerationCapability.remove},
          ),
          (
            name: 'B1 label and retract-label kept, unknown token skipped',
            json: {
              'communityModeration': ['label', 'retract-label', 'x'],
            },
            expected: {
              CommunityModerationCapability.label,
              CommunityModerationCapability.retractLabel,
            },
          ),
          (name: 'missing', json: {}, expected: {}),
          (
            name: 'not a list',
            json: {'communityModeration': 'remove'},
            expected: {},
          ),
          (
            name: 'a list with no known string token',
            json: {
              'communityModeration': [7],
            },
            expected: {},
          ),
        ]) {
      test(row.name, () {
        expect(
          CommentViewerState.fromJson(row.json).communityModeration,
          row.expected,
        );
      });
    }
  });
}
