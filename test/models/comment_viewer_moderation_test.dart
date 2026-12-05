import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('B2 comment viewer parses known capabilities and retains vote', () {
    final voted = CommentViewerState.fromJson({
      'vote': 'down',
      'voteUri': 'at://did:plc:viewer/social.coves.community.vote/v2',
      'moderation': ['remove', 'x'],
    });
    expect(voted.moderation, {ModerationCapability.remove});
    expect(voted.vote, 'down');
    expect(voted.voteUri, 'at://did:plc:viewer/social.coves.community.vote/v2');

    final restored = CommentViewerState.fromJson({
      'moderation': ['restore', 'label', 'retract-label'],
    });
    expect(restored.moderation, {
      ModerationCapability.restore,
      ModerationCapability.label,
      ModerationCapability.retractLabel,
    });
    expect(CommentViewerState.fromJson({}).moderation, isEmpty);
    expect(
      CommentViewerState.fromJson({'moderation': 'remove'}).moderation,
      isEmpty,
    );
  });

  test('T5 withAppliedModeration takes the new moderation, drops the viewer '
      'moderation tokens and keeps the vote', () {
    const nsfw = ModerationView(
      state: ModerationState.clear,
      contentLabels: [ContentLabelView(value: 'nsfw')],
    );
    final comment = CommentView(
      uri: 'at://did:plc:author/social.coves.community.comment/c1',
      cid: 'cid-c1',
      record: const CommentRecord(content: 'Body'),
      createdAt: DateTime.utc(2025),
      indexedAt: DateTime.utc(2025),
      author: AuthorView(did: 'did:plc:author', handle: 'author.test'),
      post: CommentRef(uri: 'at://did:plc:test/post/1', cid: 'cid-post'),
      stats: const CommentStats(upvotes: 2, score: 2),
      viewer: CommentViewerState(
        vote: 'up',
        voteUri: 'at://did:plc:viewer/social.coves.community.vote/v1',
        moderation: const {
          ModerationCapability.label,
          ModerationCapability.remove,
        },
      ),
    );

    final applied = comment.withAppliedModeration(nsfw);

    expect(applied.moderation?.contentLabels.single.value, 'nsfw');
    expect(applied.isSensitive, isTrue);
    expect(applied.viewer?.moderation, isEmpty);
    expect(applied.viewer?.vote, 'up');
    expect(
      applied.viewer?.voteUri,
      'at://did:plc:viewer/social.coves.community.vote/v1',
    );
    expect(
      applied.uri,
      'at://did:plc:author/social.coves.community.comment/c1',
    );
    expect(applied.record?.content, 'Body');
  });
}
