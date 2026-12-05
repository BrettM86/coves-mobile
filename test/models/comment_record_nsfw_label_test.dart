// B4: the edit screen's NSFW switch turns the stored comment record's nsfw
// self-label on or off, keeping every other self-label value.

import 'package:coves_flutter/models/comment.dart';
import 'package:flutter_test/flutter_test.dart';

const _selfLabelsType = 'com.atproto.label.defs#selfLabels';

void main() {
  test('B4 withNsfwSelfLabel adds or removes only the nsfw self-label', () {
    final rows = <({String name, Map<String, dynamic>? labels, bool enabled})>[
      (
        name: 'off on nsfw and spoiler keeps spoiler',
        labels: {
          r'$type': _selfLabelsType,
          'values': [
            {'val': 'nsfw'},
            {'val': 'spoiler'},
          ],
        },
        enabled: false,
      ),
      (
        name: 'off on nsfw alone drops the labels',
        labels: {
          r'$type': _selfLabelsType,
          'values': [
            {'val': 'nsfw'},
          ],
        },
        enabled: false,
      ),
      (name: 'on for an unlabelled record', labels: null, enabled: true),
      (
        name: 'on when already nsfw and spoiler is unchanged',
        labels: {
          r'$type': _selfLabelsType,
          'values': [
            {'val': 'nsfw'},
            {'val': 'spoiler'},
          ],
        },
        enabled: true,
      ),
      (
        name: 'off on an unlabelled record is unchanged',
        labels: null,
        enabled: false,
      ),
      (
        name: 'F8 on for spoiler keeps spoiler and the other keys',
        labels: {
          r'$type': _selfLabelsType,
          'extra': 'kept',
          'values': [
            {'val': 'spoiler'},
          ],
        },
        enabled: true,
      ),
      (
        name: 'F8 on over a negated nsfw replaces the negation',
        labels: {
          r'$type': _selfLabelsType,
          'extra': 'kept',
          'values': [
            {'val': 'nsfw', 'neg': true},
            {'val': 'spoiler'},
          ],
        },
        enabled: true,
      ),
    ];

    final observed = {
      for (final row in rows)
        row.name: CommentRecord(
          content: 'Stored text',
          langs: const ['en'],
          labels: row.labels,
        ).withNsfwSelfLabel(enabled: row.enabled).labels,
    };

    expect(observed, {
      'off on nsfw and spoiler keeps spoiler': {
        r'$type': _selfLabelsType,
        'values': [
          {'val': 'spoiler'},
        ],
      },
      'off on nsfw alone drops the labels': null,
      'on for an unlabelled record': {
        r'$type': _selfLabelsType,
        'values': [
          {'val': 'nsfw'},
        ],
      },
      'on when already nsfw and spoiler is unchanged': {
        r'$type': _selfLabelsType,
        'values': [
          {'val': 'nsfw'},
          {'val': 'spoiler'},
        ],
      },
      'off on an unlabelled record is unchanged': null,
      'F8 on for spoiler keeps spoiler and the other keys': {
        r'$type': _selfLabelsType,
        'extra': 'kept',
        'values': [
          {'val': 'nsfw'},
          {'val': 'spoiler'},
        ],
      },
      'F8 on over a negated nsfw replaces the negation': {
        r'$type': _selfLabelsType,
        'extra': 'kept',
        'values': [
          {'val': 'nsfw'},
          {'val': 'spoiler'},
        ],
      },
    });
  });

  test('B4 withNsfwSelfLabel keeps the content, embed and langs', () {
    const record = CommentRecord(
      content: 'Stored text',
      embed: {r'$type': 'social.coves.embed.images', 'images': <Object>[]},
      langs: ['en'],
    );

    final labelled = record.withNsfwSelfLabel(enabled: true);

    expect(
      {
        'content': labelled.content,
        'embed': labelled.embed,
        'langs': labelled.langs,
        'labels': labelled.labels,
      },
      {
        'content': 'Stored text',
        'embed': {r'$type': 'social.coves.embed.images', 'images': <Object>[]},
        'langs': ['en'],
        'labels': {
          r'$type': _selfLabelsType,
          'values': [
            {'val': 'nsfw'},
          ],
        },
      },
    );
  });
}
