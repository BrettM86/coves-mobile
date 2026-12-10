import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('B3 post viewer parses community capabilities, '
      'skipping unknown tokens and non-lists', () {
    expect(
      ViewerState.fromJson({
        'communityModeration': ['remove', 'zzz'],
      }).communityModeration,
      {CommunityModerationCapability.remove},
    );
    expect(ViewerState.fromJson({}).communityModeration, isEmpty);
    expect(
      ViewerState.fromJson({'communityModeration': 'remove'})
          .communityModeration,
      isEmpty,
    );
  });

  test('B1 post viewer parses the label and retract-label community '
      'capabilities, skipping unknown tokens', () {
    expect(
      ViewerState.fromJson({
        'communityModeration': ['label', 'retract-label', 'x'],
      }).communityModeration,
      {
        CommunityModerationCapability.label,
        CommunityModerationCapability.retractLabel,
      },
    );
  });
}
