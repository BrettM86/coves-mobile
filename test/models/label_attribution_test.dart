// B6: who a subject's NSFW label is attributed to, and the line shown for
// each attribution. B7: whether the viewer may appeal the label.
import 'package:coves_flutter/models/label_attribution.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:flutter_test/flutter_test.dart';

const _authorDid = 'did:plc:author';

const _instance = ModerationSource(
  authorityDid: 'did:web:coves.test',
  scope: ModerationScope(kind: ModerationScopeKind.instance),
);
const _community = ModerationSource(
  authorityDid: 'did:plc:communitymod',
  scope: ModerationScope(
    kind: ModerationScopeKind.community,
    communityDid: 'did:plc:community',
  ),
);
const _otherCommunity = ModerationSource(
  authorityDid: 'did:plc:othermod',
  scope: ModerationScope(
    kind: ModerationScopeKind.community,
    communityDid: 'did:plc:other',
  ),
);
const _unknown = ModerationSource(
  authorityDid: 'did:plc:someone',
  scope: ModerationScope(kind: ModerationScopeKind.unknown),
);

ContentLabelView _nsfw(List<ModerationSource> sources) =>
    ContentLabelView(value: 'nsfw', sources: sources);

void main() {
  test('B6 labelAttributions lists the author first, then one entry per '
      'distinct source scope of the nsfw content label', () {
    final rows =
        <
          ({
            String name,
            List<String> selfLabels,
            List<ContentLabelView> contentLabels,
            List<LabelAttribution> expected,
          })
        >[
          (name: 'no labels', selfLabels: [], contentLabels: [], expected: []),
          (
            name: 'only a spoiler self-label and an instance spoiler label',
            selfLabels: ['spoiler'],
            contentLabels: [
              const ContentLabelView(value: 'spoiler', sources: [_instance]),
            ],
            expected: [],
          ),
          (
            name: 'author self-label only',
            selfLabels: ['nsfw'],
            contentLabels: [],
            expected: [LabelAttribution.author],
          ),
          (
            name: 'instance source only',
            selfLabels: [],
            contentLabels: [
              _nsfw([_instance]),
            ],
            expected: [LabelAttribution.instance],
          ),
          (
            name: 'community source only',
            selfLabels: [],
            contentLabels: [
              _nsfw([_community]),
            ],
            expected: [LabelAttribution.community],
          ),
          (
            name: 'unknown scope',
            selfLabels: [],
            contentLabels: [
              _nsfw([_unknown]),
            ],
            expected: [LabelAttribution.moderators],
          ),
          (
            name: 'nsfw content label without sources',
            selfLabels: [],
            contentLabels: [_nsfw([])],
            expected: [LabelAttribution.moderators],
          ),
          (
            name: 'author and instance',
            selfLabels: ['nsfw'],
            contentLabels: [
              _nsfw([_instance]),
            ],
            expected: [LabelAttribution.author, LabelAttribution.instance],
          ),
          (
            name: 'community listed before instance, two communities',
            selfLabels: ['spoiler', 'nsfw'],
            contentLabels: [
              _nsfw([_community, _instance, _otherCommunity]),
            ],
            expected: [
              LabelAttribution.author,
              LabelAttribution.instance,
              LabelAttribution.community,
            ],
          ),
        ];

    for (final row in rows) {
      expect(
        labelAttributions(
          selfLabels: row.selfLabels,
          contentLabels: row.contentLabels,
        ),
        row.expected,
        reason: row.name,
      );
    }
  });

  test('B6 labelAttributionLine gives each attribution its line', () {
    final rows = <(LabelAttribution, String)>[
      (LabelAttribution.author, 'Labeled by the author.'),
      (LabelAttribution.instance, 'Labeled by Coves moderation.'),
      (LabelAttribution.community, 'Labeled by community moderators.'),
      (LabelAttribution.moderators, 'Labeled by moderators.'),
    ];
    for (final (attribution, line) in rows) {
      expect(labelAttributionLine(attribution), line, reason: '$attribution');
    }
  });

  test('B7 isLabelAppealEligible only for the author of content carrying an '
      'instance-scoped nsfw label', () {
    final rows =
        <
          ({
            String name,
            String? viewerDid,
            List<ContentLabelView> contentLabels,
            bool expected,
          })
        >[
          (
            name: 'author, instance nsfw',
            viewerDid: _authorDid,
            contentLabels: [
              _nsfw([_instance]),
            ],
            expected: true,
          ),
          (
            name: 'author, community and instance nsfw',
            viewerDid: _authorDid,
            contentLabels: [
              _nsfw([_community, _instance]),
            ],
            expected: true,
          ),
          (
            name: 'author, self-label only (no content labels)',
            viewerDid: _authorDid,
            contentLabels: [],
            expected: false,
          ),
          (
            name: 'another viewer, instance nsfw',
            viewerDid: 'did:plc:someoneelse',
            contentLabels: [
              _nsfw([_instance]),
            ],
            expected: false,
          ),
          (
            name: 'signed out, instance nsfw',
            viewerDid: null,
            contentLabels: [
              _nsfw([_instance]),
            ],
            expected: false,
          ),
          (
            name: 'author, community-only nsfw',
            viewerDid: _authorDid,
            contentLabels: [
              _nsfw([_community]),
            ],
            expected: false,
          ),
          (
            name: 'author, unknown-scope nsfw',
            viewerDid: _authorDid,
            contentLabels: [
              _nsfw([_unknown]),
            ],
            expected: false,
          ),
          (
            name: 'author, instance spoiler label',
            viewerDid: _authorDid,
            contentLabels: [
              const ContentLabelView(value: 'spoiler', sources: [_instance]),
            ],
            expected: false,
          ),
        ];

    for (final row in rows) {
      expect(
        isLabelAppealEligible(
          viewerDid: row.viewerDid,
          authorDid: _authorDid,
          contentLabels: row.contentLabels,
        ),
        row.expected,
        reason: row.name,
      );
    }
  });

  test('B1 communityLabelSourceDid is the community DID of the first '
      'community source of the nsfw label', () {
    final rows =
        <
          ({
            String name,
            List<ContentLabelView> contentLabels,
            String? expected,
          })
        >[
          (
            name: 'one community source',
            contentLabels: [
              _nsfw([_community]),
            ],
            expected: 'did:plc:community',
          ),
          (
            name: 'two community sources, first wins',
            contentLabels: [
              _nsfw([_instance, _otherCommunity, _community]),
            ],
            expected: 'did:plc:other',
          ),
          (
            name: 'instance and author only',
            contentLabels: [
              _nsfw([_instance]),
            ],
            expected: null,
          ),
          (name: 'no content labels', contentLabels: [], expected: null),
          (
            name: 'community source on a non-nsfw label',
            contentLabels: [
              const ContentLabelView(value: 'spoiler', sources: [_community]),
            ],
            expected: null,
          ),
        ];
    for (final row in rows) {
      expect(
        communityLabelSourceDid(row.contentLabels),
        row.expected,
        reason: row.name,
      );
    }
  });

  test('B1 isCommunityLabelAppealEligible only for the author of content '
      'carrying a community-scoped nsfw label', () {
    final rows =
        <
          ({
            String name,
            String? viewerDid,
            List<ContentLabelView> contentLabels,
            bool expected,
          })
        >[
          (
            name: 'author, community nsfw',
            viewerDid: _authorDid,
            contentLabels: [
              _nsfw([_community]),
            ],
            expected: true,
          ),
          (
            name: 'another viewer, community nsfw',
            viewerDid: 'did:plc:someoneelse',
            contentLabels: [
              _nsfw([_community]),
            ],
            expected: false,
          ),
          (
            name: 'signed out, community nsfw',
            viewerDid: null,
            contentLabels: [
              _nsfw([_community]),
            ],
            expected: false,
          ),
          (
            name: 'author, instance-only nsfw',
            viewerDid: _authorDid,
            contentLabels: [
              _nsfw([_instance]),
            ],
            expected: false,
          ),
        ];
    for (final row in rows) {
      expect(
        isCommunityLabelAppealEligible(
          viewerDid: row.viewerDid,
          authorDid: _authorDid,
          contentLabels: row.contentLabels,
        ),
        row.expected,
        reason: row.name,
      );
    }
  });

  test('B2 isRemoteCommunityOrigin is true only for an origin other than the '
      'local domain', () {
    final rows = <(String?, bool)>[
      ('coves.social', false),
      ('lemmy.world', true),
      (null, false),
      ('', false),
      (' Coves.Social ', false),
    ];
    for (final (origin, expected) in rows) {
      expect(
        isRemoteCommunityOrigin(origin, localDomain: 'coves.social'),
        expected,
        reason: '$origin',
      );
    }
  });
}
