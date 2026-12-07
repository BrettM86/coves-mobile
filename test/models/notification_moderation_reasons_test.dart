import 'package:coves_flutter/models/notification.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/upvote_notification_fixture.dart';

void main() {
  group('B1 ban notification parsing', () {
    test('communityBanned parses its community, reason and expiry '
        'with no subject, root post, record or author', () {
      final row = NotificationView.tryFromJson(
        banNotificationWire(
          banReason: 'Repeated spam',
          banExpiresAt: '2027-01-05T23:30:00.000Z',
          moderator: {'did': 'did:plc:mod', 'handle': 'mod.test'},
        ),
      );

      expect(row, isNotNull);
      expect(row!.reason, NotificationReason.communityBanned);
      expect(row.community?.did, 'did:plc:gardening');
      expect(row.community?.name, 'gardening');
      expect(row.community?.handle, 'c-gardening.coves.social');
      expect(row.banReason, 'Repeated spam');
      expect(row.banExpiresAt, '2027-01-05T23:30:00.000Z');
      expect(row.subject, isNull);
      expect(row.rootPost, isNull);
      expect(row.record, isNull);
      expect(row.author, isNull);
      expect(row.removalScope, isNull);
    });

    test('communityUnbanned parses with its community and no ban details', () {
      final row = NotificationView.tryFromJson(
        banNotificationWire(reason: 'communityUnbanned'),
      );

      expect(row, isNotNull);
      expect(row!.reason, NotificationReason.communityUnbanned);
      expect(row.community?.did, 'did:plc:gardening');
      expect(row.banReason, isNull);
      expect(row.banExpiresAt, isNull);
      expect(row.subject, isNull);
      expect(row.rootPost, isNull);
    });
  });

  group('B1 removal notification parsing', () {
    test('contentRemoved on a post parses its removal fields and uses the '
        'post as its own root post', () {
      final row = NotificationView.tryFromJson(
        removalNotificationWire(
          subject: {...postSubject, 'preview': 'My tomato harvest'},
          removalCode: 'off-topic',
          removalReason: 'Belongs in !cooking',
        ),
      );

      expect(row, isNotNull);
      expect(row!.reason, NotificationReason.contentRemoved);
      expect(row.subject?.uri, postUri);
      expect(row.subject?.preview, 'My tomato harvest');
      expect(row.rootPost?.uri, postUri);
      expect(row.community?.did, 'did:plc:gardening');
      expect(row.community?.name, 'gardening');
      expect(row.removalScope, NotificationRemovalScope.community);
      expect(row.removalCode, 'off-topic');
      expect(row.removalReason, 'Belongs in !cooking');
      expect(row.author, isNull);
      expect(row.record, isNull);
      expect(row.banReason, isNull);
    });

    test('contentRestored on a comment keeps the wire root post and an '
        'instance scope', () {
      final row = NotificationView.tryFromJson(
        removalNotificationWire(
          reason: 'contentRestored',
          subject: commentSubject,
          rootPost: commentSubjectRootPost,
          removalScope: 'instance',
          removalCode: 'social.coves.moderation.defs#reasonSpam',
        ),
      );

      expect(row, isNotNull);
      expect(row!.reason, NotificationReason.contentRestored);
      expect(row.subject?.uri, commentUri);
      expect(row.rootPost?.uri, postUri);
      expect(row.rootPost?.cid, 'bafyroot');
      expect(row.removalScope, NotificationRemovalScope.instance);
      expect(row.removalCode, 'social.coves.moderation.defs#reasonSpam');
      expect(row.removalReason, isNull);
    });
  });

  group('B1 malformed moderation rows are dropped', () {
    for (final (name, wire, kept)
        in <(String, Map<String, dynamic>, Map<String, dynamic>)>[
          (
            'a ban whose community has no name',
            banNotificationWire(community: {'did': 'did:plc:gardening'}),
            banNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a ban whose community has an empty name',
            banNotificationWire(
              community: {'did': 'did:plc:gardening', 'name': ''},
            ),
            banNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a ban whose community did is not a DID',
            banNotificationWire(
              community: {'did': 'not-a-did', 'name': 'gardening'},
            ),
            banNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'an unban whose community did carries a path',
            banNotificationWire(
              reason: 'communityUnbanned',
              community: {
                'did': 'did:plc:abc/../settings',
                'name': 'gardening',
              },
            ),
            banNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a removal whose community did is not a DID',
            removalNotificationWire(
              community: {'did': 'not-a-did', 'name': 'gardening'},
            ),
            removalNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a removal whose community did carries a path',
            removalNotificationWire(
              community: {
                'did': 'did:plc:abc/../settings',
                'name': 'gardening',
              },
            ),
            removalNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a removal whose community has an empty name',
            removalNotificationWire(
              community: {'did': 'did:plc:gardening', 'name': ''},
            ),
            removalNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a ban whose banExpiresAt is not a timestamp',
            banNotificationWire(banExpiresAt: 'next tuesday'),
            banNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a removal without a community',
            removalNotificationWire(community: null),
            removalNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a removal with an unknown removalScope',
            removalNotificationWire(removalScope: 'galaxy'),
            removalNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a removal without a removalScope',
            removalNotificationWire(removalScope: null),
            removalNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a removal whose subject has no cid',
            removalNotificationWire(subject: {'uri': postUri}),
            removalNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
          (
            'a comment removal without its root post',
            removalNotificationWire(subject: commentSubject),
            removalNotificationWire(sortAt: '2026-12-02T12:00:00.000Z'),
          ),
        ]) {
      test('$name is dropped and a well-formed row beside it is kept', () {
        final page = NotificationPage.fromJson({
          'notifications': [wire, kept],
        });

        expect(page.notifications, hasLength(1));
        expect(page.notifications.single.sortAt, '2026-12-02T12:00:00.000Z');
      });
    }
  });

  group('B1 non-string moderation text is dropped while the row is kept', () {
    test('an unban with a malformed banExpiresAt is kept with no ban '
        'details', () {
      final row = NotificationView.tryFromJson(
        banNotificationWire(
          reason: 'communityUnbanned',
          banReason: 'Repeated spam',
          banExpiresAt: 'soon',
        ),
      );

      expect(row, isNotNull);
      expect(row!.reason, NotificationReason.communityUnbanned);
      expect(row.community?.did, 'did:plc:gardening');
      expect(row.banReason, isNull);
      expect(row.banExpiresAt, isNull);
    });

    test('a non-string banReason reads as null', () {
      final row = NotificationView.tryFromJson(
        banNotificationWire(banReason: 42),
      );

      expect(row, isNotNull);
      expect(row!.reason, NotificationReason.communityBanned);
      expect(row.banReason, isNull);
    });

    test('a non-string removalCode and removalReason read as null', () {
      final row = NotificationView.tryFromJson(
        removalNotificationWire(removalCode: 7, removalReason: ['spam']),
      );

      expect(row, isNotNull);
      expect(row!.reason, NotificationReason.contentRemoved);
      expect(row.removalCode, isNull);
      expect(row.removalReason, isNull);
    });
  });

  group('B1 moderation identities', () {
    for (final (wire, identity) in <(Map<String, dynamic>, String)>[
      (
        banNotificationWire(),
        'communityBanned|did:plc:gardening|2026-12-01T12:00:00.000Z',
      ),
      (
        banNotificationWire(reason: 'communityUnbanned'),
        'communityUnbanned|did:plc:gardening|2026-12-01T12:00:00.000Z',
      ),
      (
        removalNotificationWire(),
        'contentRemoved|$postUri|2026-12-01T12:00:00.000Z',
      ),
      (
        removalNotificationWire(
          reason: 'contentRestored',
          subject: commentSubject,
          rootPost: commentSubjectRootPost,
        ),
        'contentRestored|$commentUri|2026-12-01T12:00:00.000Z',
      ),
    ]) {
      test('${wire['reason']} identity is $identity', () {
        expect(NotificationView.tryFromJson(wire)?.identity, identity);
      });
    }
  });

  group('B1 isModerationNotification', () {
    for (final (reason, expected) in <(NotificationReason, bool)>[
      (NotificationReason.contentLabeled, true),
      (NotificationReason.appealResolved, true),
      (NotificationReason.communityBanned, true),
      (NotificationReason.communityUnbanned, true),
      (NotificationReason.contentRemoved, true),
      (NotificationReason.contentRestored, true),
      (NotificationReason.upvote, false),
    ]) {
      test('${reason.name} is ${expected ? '' : 'not '}a moderation row', () {
        final row = NotificationView(
          reason: reason,
          sortAt: '2026-12-01T12:00:00.000Z',
          isRead: false,
        );

        expect(row.isModerationNotification, expected);
      });
    }
  });

  test('B1 withReadState keeps the ban and removal fields', () {
    final ban = NotificationView(
      reason: NotificationReason.communityBanned,
      sortAt: '2026-12-01T12:00:00.000Z',
      isRead: false,
      community: CommunityRef(did: 'did:plc:gardening', name: 'gardening'),
      banReason: 'Repeated spam',
      banExpiresAt: '2027-01-05T23:30:00.000Z',
    );
    const removal = NotificationView(
      reason: NotificationReason.contentRemoved,
      sortAt: '2026-12-01T12:00:00.000Z',
      isRead: false,
      subject: NotificationReference(uri: postUri, cid: 'bafysubject'),
      rootPost: NotificationReference(uri: postUri, cid: 'bafysubject'),
      removalScope: NotificationRemovalScope.instance,
      removalCode: 'social.coves.moderation.defs#reasonSpam',
      removalReason: 'social.coves.moderation.defs#reasonSpam',
    );

    final readBan = ban.withReadState(isRead: true);
    final readRemoval = removal.withReadState(isRead: true);

    expect(readBan.isRead, isTrue);
    expect(readBan.community?.did, 'did:plc:gardening');
    expect(readBan.banReason, 'Repeated spam');
    expect(readBan.banExpiresAt, '2027-01-05T23:30:00.000Z');
    expect(readRemoval.isRead, isTrue);
    expect(readRemoval.removalScope, NotificationRemovalScope.instance);
    expect(readRemoval.removalCode, 'social.coves.moderation.defs#reasonSpam');
    expect(
      readRemoval.removalReason,
      'social.coves.moderation.defs#reasonSpam',
    );
  });
}
