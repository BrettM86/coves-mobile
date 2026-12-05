// B1: CommentView.isSensitive classifies a comment from its record's
// self-labels and its moderation content labels.

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _selfLabels(List<String> values) => {
  r'$type': 'com.atproto.label.defs#selfLabels',
  'values': [
    for (final value in values) {'val': value},
  ],
};

ModerationView _contentLabels(List<String> values) => ModerationView(
  state: ModerationState.clear,
  contentLabels: [
    for (final value in values)
      ContentLabelView(
        value: value,
        sources: const [
          ModerationSource(
            authorityDid: 'did:web:coves.test',
            scope: ModerationScope(kind: ModerationScopeKind.instance),
          ),
        ],
      ),
  ],
);

CommentView _comment({
  Map<String, dynamic>? labels,
  ModerationView? moderation,
}) => CommentView(
  uri: 'at://did:plc:author/social.coves.community.comment/c1',
  cid: 'cid-c1',
  record: CommentRecord(content: 'A comment', labels: labels),
  createdAt: DateTime.utc(2025),
  indexedAt: DateTime.utc(2025),
  author: AuthorView(did: 'did:plc:author', handle: 'author.coves.test'),
  post: CommentRef(
    uri: 'at://did:plc:author/social.coves.community.post/p',
    cid: 'cid-p',
  ),
  stats: const CommentStats(),
  moderation: moderation,
);

void main() {
  test('B1 isSensitive is true for an nsfw self-label or an nsfw content '
      'label, false otherwise', () {
    final rows = <String, CommentView>{
      'self-labelled nsfw': _comment(labels: _selfLabels(['nsfw'])),
      'nsfw content label': _comment(moderation: _contentLabels(['nsfw'])),
      'no labels': _comment(),
      'only a spoiler self-label': _comment(labels: _selfLabels(['spoiler'])),
      'a non-nsfw content label': _comment(
        moderation: _contentLabels(['graphic-media']),
      ),
    };

    expect(
      {for (final row in rows.entries) row.key: row.value.isSensitive},
      {
        'self-labelled nsfw': true,
        'nsfw content label': true,
        'no labels': false,
        'only a spoiler self-label': false,
        'a non-nsfw content label': false,
      },
    );
  });
}
