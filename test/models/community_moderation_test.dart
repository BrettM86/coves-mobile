import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CommunityModerationState.fromJson', () {
    test('B1 parses a post state with its version and status', () {
      final state = CommunityModerationState.fromJson({
        'community': 'did:plc:community',
        'subject': 'at://did:plc:author/social.coves.community.post/p1',
        'kind': 'post',
        'version': 3,
        'post': {'status': 'accepted'},
      });

      expect(state.community, 'did:plc:community');
      expect(
        state.subject,
        'at://did:plc:author/social.coves.community.post/p1',
      );
      expect(state.kind, CommunityModerationKind.post);
      expect(state.version, 3);
      expect(state.postStatus, CommunityPostStatus.accepted);
    });

    test('B1 maps an unknown kind and an unknown status to unknown', () {
      final state = CommunityModerationState.fromJson({
        'community': 'did:plc:community',
        'subject': 'at://did:plc:author/social.coves.community.post/p1',
        'kind': 'galaxy',
        'version': 7,
        'post': {'status': 'quarantined'},
      });

      expect(state.kind, CommunityModerationKind.unknown);
      expect(state.postStatus, CommunityPostStatus.unknown);
      expect(state.version, 7);
    });
  });

  group('CommunityMutationResult.fromJson', () {
    for (final row in [
      (
        name: 'with actionId',
        json: <String, dynamic>{
          'uri': 'at://did:plc:community/social.coves.community.removal/r1',
          'version': 4,
          'actionId': 'action-1',
          'alreadyApplied': false,
        },
        uri: 'at://did:plc:community/social.coves.community.removal/r1',
        version: 4,
        actionId: 'action-1',
        alreadyApplied: false,
      ),
      (
        name: 'without actionId, already applied',
        json: <String, dynamic>{
          'uri': 'at://did:plc:community/social.coves.community.removal/r2',
          'version': 5,
          'alreadyApplied': true,
        },
        uri: 'at://did:plc:community/social.coves.community.removal/r2',
        version: 5,
        actionId: null,
        alreadyApplied: true,
      ),
    ]) {
      test('B1 carries every field: ${row.name}', () {
        final result = CommunityMutationResult.fromJson(row.json);
        expect(result.uri, row.uri);
        expect(result.version, row.version);
        expect(result.actionId, row.actionId);
        expect(result.alreadyApplied, row.alreadyApplied);
      });
    }
  });

  group('invitations', () {
    const invitation = <String, dynamic>{
      'id': 'inv-1',
      'community': 'did:plc:community1',
      'subject': 'did:plc:invitee',
      'role': 'moderator',
      'inviter': 'did:plc:owner',
      'createdAt': '2026-12-05T12:00:00Z',
      'expiresAt': '2026-12-12T12:00:00Z',
    };

    test('B2 InvitationView parses all seven fields', () {
      final view = InvitationView.tryFromJson(invitation);

      expect(view, isNotNull);
      expect(view!.id, 'inv-1');
      expect(view.community, 'did:plc:community1');
      expect(view.subject, 'did:plc:invitee');
      expect(view.role, CommunityRole.moderator);
      expect(view.inviter, 'did:plc:owner');
      expect(view.createdAt, DateTime.utc(2026, 12, 5, 12));
      expect(view.expiresAt, DateTime.utc(2026, 12, 12, 12));
    });

    test('B2 listViewerInvitations items without an id or a community are '
        'dropped', () {
      final response = ViewerInvitationsResponse.fromJson({
        'invitations': [
          {'invitation': invitation, 'rosterVersion': 7},
          {
            'invitation': {...invitation}..remove('id'),
            'rosterVersion': 8,
          },
          {
            'invitation': {...invitation}..remove('community'),
            'rosterVersion': 9,
          },
        ],
      });

      expect(response.invitations, hasLength(1));
      expect(response.invitations.single.invitation.id, 'inv-1');
      expect(response.invitations.single.rosterVersion, 7);
    });

    test('listViewerInvitations without an invitations list throws '
        'FormatException', () {
      for (final json in <Map<String, dynamic>>[
        {},
        {'invitations': 'nope'},
      ]) {
        expect(
          () => ViewerInvitationsResponse.fromJson(json),
          throwsFormatException,
          reason: '$json',
        );
      }
    });

    test('a well-formed invitation without an integer rosterVersion throws '
        'FormatException rather than reading as closed', () {
      for (final rosterVersion in <Object?>[null, '7']) {
        expect(
          () => ViewerInvitationsResponse.fromJson({
            'invitations': [
              {'invitation': invitation, 'rosterVersion': rosterVersion},
            ],
          }),
          throwsFormatException,
          reason: '$rosterVersion',
        );
      }
    });

    test('B2 RosterMutationResult carries community, subject and version', () {
      final result = RosterMutationResult.fromJson({
        'community': 'did:plc:community1',
        'subject': 'did:plc:invitee',
        'version': 8,
      });

      expect(result.community, 'did:plc:community1');
      expect(result.subject, 'did:plc:invitee');
      expect(result.version, 8);
    });
  });

  group('CommunityBansPage.fromJson', () {
    late List<String> logLines;
    late DebugPrintCallback originalDebugPrint;

    setUp(() {
      logLines = <String>[];
      originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        logLines.add(message ?? '');
      };
    });

    tearDown(() => debugPrint = originalDebugPrint);

    test('a page without a bans list throws FormatException', () {
      for (final json in <Map<String, dynamic>>[
        {'cursor': 'c2'},
        {'bans': 'nope'},
      ]) {
        expect(
          () => CommunityBansPage.fromJson(json),
          throwsFormatException,
          reason: '$json',
        );
      }
    });

    test('logs the count of dropped bans without their fields', () {
      final page = CommunityBansPage.fromJson({
        'bans': [
          {
            'subject': 'did:plc:BANNED-MARKER',
            'uri': 'at://did:plc:community1/social.coves.community.ban/b1',
            'active': true,
          },
          {'subject': 'did:plc:MALFORMED-MARKER', 'active': true},
        ],
      });

      expect(page.bans, hasLength(1));
      final output = logLines.join('\n');
      expect(output, contains('listBans dropped 1 of 2 malformed entries'));
      expect(output, isNot(contains('MARKER')));
    });
  });

  group('CommunityRemovalCode', () {
    test('B1 offers seven codes in web order with their wire tokens', () {
      const expected = [
        (CommunityRemovalCode.ruleViolation, 'rule-violation'),
        (CommunityRemovalCode.spam, 'spam'),
        (CommunityRemovalCode.offTopic, 'off-topic'),
        (CommunityRemovalCode.illegalContent, 'illegal-content'),
        (CommunityRemovalCode.harassment, 'harassment'),
        (CommunityRemovalCode.doxing, 'doxing'),
        (CommunityRemovalCode.moderatorDiscretion, 'moderator-discretion'),
      ];

      expect(offeredCommunityRemovalCodes, [
        for (final (code, _) in expected) code,
      ]);
      for (final (code, token) in expected) {
        expect(code.wireToken, token, reason: '$code');
        expect(parseCommunityRemovalCode(token), code, reason: token);
      }
    });

    test('B1 parses author-banned without offering it; '
        'unknown has no token', () {
      expect(
        parseCommunityRemovalCode('author-banned'),
        CommunityRemovalCode.authorBanned,
      );
      expect(CommunityRemovalCode.authorBanned.wireToken, 'author-banned');
      expect(
        offeredCommunityRemovalCodes,
        isNot(contains(CommunityRemovalCode.authorBanned)),
      );
      expect(parseCommunityRemovalCode('zzz'), CommunityRemovalCode.unknown);
      expect(CommunityRemovalCode.unknown.wireToken, isNull);
    });
  });

  group('CommunityBanDuration', () {
    // Fractional seconds on the clock prove they are dropped.
    final now = DateTime.utc(2026, 12, 5, 10, 0, 5, 678);
    for (final row in [
      (
        duration: CommunityBanDuration.days3,
        label: '3 days',
        expiresAt: '2026-12-08T10:00:05Z' as String?,
      ),
      (
        duration: CommunityBanDuration.days7,
        label: '7 days',
        expiresAt: '2026-12-12T10:00:05Z' as String?,
      ),
      (
        duration: CommunityBanDuration.days30,
        label: '30 days',
        expiresAt: '2027-01-04T10:00:05Z' as String?,
      ),
      (
        duration: CommunityBanDuration.days90,
        label: '90 days',
        expiresAt: '2027-03-05T10:00:05Z' as String?,
      ),
      (
        duration: CommunityBanDuration.days365,
        label: '365 days',
        expiresAt: '2027-12-05T10:00:05Z' as String?,
      ),
      (
        duration: CommunityBanDuration.permanent,
        label: 'Permanent',
        expiresAt: null as String?,
      ),
    ]) {
      test('B1 ${row.duration.name} is labelled "${row.label}" and expires '
          'at ${row.expiresAt}', () {
        expect(row.duration.expiresAtFrom(now), row.expiresAt);
        expect(row.duration.label, row.label);
      });
    }

    test('B1 the default duration is 7 days', () {
      expect(CommunityBanDuration.defaultDuration, CommunityBanDuration.days7);
    });
  });

  group('ban author capability and ban state', () {
    test('B1 the ban-author token parses to banAuthor', () {
      expect(
        parseCommunityModerationCapabilities(['remove', 'ban-author', 'zzz']),
        {
          CommunityModerationCapability.remove,
          CommunityModerationCapability.banAuthor,
        },
      );
    });

    Map<String, dynamic> accountState({Object? ban}) => {
      'community': 'did:plc:community',
      'subject': 'did:plc:author',
      'kind': 'account',
      'version': 6,
      'ban': ?ban,
    };

    test('B1 an account state carries its ban', () {
      final state = CommunityModerationState.fromJson(
        accountState(
          ban: {
            'reason': 'Repeated spam.',
            'expiresAt': '2026-12-12T10:00:05Z',
            'recordUri': 'at://did:plc:community/social.coves.community.ban/b1',
          },
        ),
      );

      expect(state.kind, CommunityModerationKind.account);
      expect(state.ban?.reason, 'Repeated spam.');
      expect(state.ban?.expiresAt, '2026-12-12T10:00:05Z');
      expect(
        state.ban?.recordUri,
        'at://did:plc:community/social.coves.community.ban/b1',
      );
    });

    test('B1 a ban with only recordUri parses with no reason or expiry', () {
      final state = CommunityModerationState.fromJson(
        accountState(
          ban: {
            'recordUri': 'at://did:plc:community/social.coves.community.ban/b2',
          },
        ),
      );

      expect(
        state.ban?.recordUri,
        'at://did:plc:community/social.coves.community.ban/b2',
      );
      expect(state.ban?.reason, isNull);
      expect(state.ban?.expiresAt, isNull);
    });

    test('B1 an account state without a ban has none', () {
      expect(CommunityModerationState.fromJson(accountState()).ban, isNull);
    });

    test('B1 a ban without a string recordUri is a FormatException', () {
      expect(
        () => CommunityModerationState.fromJson(
          accountState(ban: {'reason': 'Repeated spam.'}),
        ),
        throwsFormatException,
      );
    });
  });

  group('CommunityBansPage.fromJson', () {
    test('B2 parses each well-formed ban and the cursor, dropping an item '
        'without a boolean active', () {
      final page = CommunityBansPage.fromJson({
        'bans': [
          {
            'subject': 'did:plc:alice',
            'uri': 'at://did:plc:community1/social.coves.community.ban/b1',
            'reason': 'spam',
            'active': true,
          },
          {
            'subject': 'did:plc:bob',
            'uri': 'at://did:plc:community1/social.coves.community.ban/b2',
            'expiresAt': '2026-01-15T12:00:00Z',
            'active': false,
          },
          {
            'subject': 'did:plc:carol',
            'uri': 'at://did:plc:community1/social.coves.community.ban/b3',
          },
        ],
        'cursor': 'c2',
      });

      expect(
        [
          for (final ban in page.bans)
            (ban.subject, ban.uri, ban.active, ban.reason, ban.expiresAt),
        ],
        [
          (
            'did:plc:alice',
            'at://did:plc:community1/social.coves.community.ban/b1',
            true,
            'spam',
            null,
          ),
          (
            'did:plc:bob',
            'at://did:plc:community1/social.coves.community.ban/b2',
            false,
            null,
            DateTime.utc(2026, 1, 15, 12),
          ),
        ],
      );
      expect(page.bans[1].expiresAt!.isUtc, isTrue);
      expect(page.cursor, 'c2');
    });

    for (final row in [
      (
        name: 'subject',
        item: <String, Object>{
          'uri': 'at://did:plc:community1/social.coves.community.ban/b1',
          'active': true,
        },
      ),
      (
        name: 'uri',
        item: <String, Object>{'subject': 'did:plc:alice', 'active': true},
      ),
    ]) {
      test('B2 an item missing ${row.name} is dropped', () {
        final page = CommunityBansPage.fromJson({
          'bans': [
            row.item,
            {
              'subject': 'did:plc:dave',
              'uri': 'at://did:plc:community1/social.coves.community.ban/b4',
              'active': true,
            },
          ],
        });

        expect([for (final ban in page.bans) ban.subject], ['did:plc:dave']);
      });
    }

    test('B2 a page without a cursor has a null cursor', () {
      final page = CommunityBansPage.fromJson({
        'bans': [
          {
            'subject': 'did:plc:alice',
            'uri': 'at://did:plc:community1/social.coves.community.ban/b1',
            'active': true,
          },
        ],
      });

      expect(page.bans.single.subject, 'did:plc:alice');
      expect(page.cursor, isNull);
    });
  });

  group('roster state', () {
    Map<String, dynamic> rosterState(Map<String, dynamic> roster) => {
      'community': 'did:plc:community1',
      'subject': 'did:plc:community1',
      'kind': 'roster',
      'version': 7,
      'roster': roster,
    };

    test('B1 a roster state carries its version, owner and moderators', () {
      final state = CommunityModerationState.fromJson(
        rosterState({
          'owner': {'did': 'did:plc:owner1'},
          'moderators': [
            {'did': 'did:plc:bob'},
            {'did': 'did:plc:dan'},
          ],
        }),
      );

      expect(state.kind, CommunityModerationKind.roster);
      expect(state.version, 7);
      expect(state.roster?.owner, 'did:plc:owner1');
      expect(state.roster?.moderators, ['did:plc:bob', 'did:plc:dan']);
      expect(state.roster?.ownerless, isFalse);
    });

    test('B1 a roster without an owner is ownerless', () {
      final state = CommunityModerationState.fromJson(
        rosterState({
          'moderators': [
            {'did': 'did:plc:bob'},
          ],
        }),
      );

      expect(state.roster?.owner, isNull);
      expect(state.roster?.moderators, ['did:plc:bob']);
      expect(state.roster?.ownerless, isTrue);
    });

    for (final row in [
      (
        name: 'missing',
        roster: <String, dynamic>{
          'owner': {'did': 'did:plc:owner1'},
        },
      ),
      (
        name: 'not a list',
        roster: <String, dynamic>{
          'owner': {'did': 'did:plc:owner1'},
          'moderators': 'did:plc:bob',
        },
      ),
    ]) {
      test('B1 a roster with moderators ${row.name} is a FormatException', () {
        expect(
          () => CommunityModerationState.fromJson(rosterState(row.roster)),
          throwsFormatException,
        );
      });
    }

    test('B1 a post state has no roster', () {
      final state = CommunityModerationState.fromJson({
        'community': 'did:plc:community1',
        'subject': 'at://did:plc:author/social.coves.community.post/p1',
        'kind': 'post',
        'version': 3,
        'post': {'status': 'accepted'},
      });

      expect(state.roster, isNull);
    });
  });
}
