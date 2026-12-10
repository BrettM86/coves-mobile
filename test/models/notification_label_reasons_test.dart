import 'package:coves_flutter/models/notification.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/upvote_notification_fixture.dart';

/// The community whose moderators labelled the viewer's content.
const _community = <String, dynamic>{
  'did': 'did:plc:c',
  'handle': 'c-c.coves.social',
  'name': 'c',
};

/// The moderator who applied a community label, as the backend may send it.
const _moderator = <String, dynamic>{
  'did': 'did:plc:mallory',
  'handle': 'mallory.coves.social',
  'displayName': 'Mod Mallory',
};

/// A label row with [extra] fields added to the wire.
Map<String, dynamic> _scoped(
  Map<String, dynamic> extra, {
  String reason = 'contentLabeled',
}) => {
  ...labelNotificationWire(
    reason: reason,
    appealOutcome: reason == 'appealResolved' ? 'granted' : null,
  ),
  ...extra,
};

void main() {
  group('B11 label notification parsing', () {
    for (final (name, wire, reason, subjectUri, rootPostUri, outcome)
        in <
          (
            String,
            Map<String, dynamic>,
            NotificationReason,
            String,
            String?,
            NotificationAppealOutcome?,
          )
        >[
          (
            'contentLabeled on a post',
            labelNotificationWire(
              subject: {
                ...postSubject,
                'preview': 'Labeled post preview',
                'thumbnail': 'https://cdn.test/labeled.jpg',
                'thumbnailAlt': 'labeled photo',
              },
            ),
            NotificationReason.contentLabeled,
            postUri,
            null,
            null,
          ),
          (
            'contentLabeled on a comment',
            labelNotificationWire(
              subject: commentSubject,
              rootPost: commentSubjectRootPost,
            ),
            NotificationReason.contentLabeled,
            commentUri,
            postUri,
            null,
          ),
          (
            'appealResolved granted',
            labelNotificationWire(
              reason: 'appealResolved',
              appealOutcome: 'granted',
            ),
            NotificationReason.appealResolved,
            postUri,
            null,
            NotificationAppealOutcome.granted,
          ),
          (
            'appealResolved denied on a comment',
            labelNotificationWire(
              reason: 'appealResolved',
              subject: commentSubject,
              rootPost: commentSubjectRootPost,
              appealOutcome: 'denied',
            ),
            NotificationReason.appealResolved,
            commentUri,
            postUri,
            NotificationAppealOutcome.denied,
          ),
        ]) {
      test('$name parses without author or record', () {
        final row = NotificationView.tryFromJson(wire);

        expect(row, isNotNull);
        expect(row!.reason, reason);
        expect(row.subject?.uri, subjectUri);
        expect(row.subject?.cid, 'bafysubject');
        expect(row.author, isNull);
        expect(row.record, isNull);
        expect(row.appealOutcome, outcome);
        if (rootPostUri != null) {
          expect(row.rootPost!.uri, rootPostUri);
        }
      });
    }

    test('a contentLabeled subject keeps its preview and thumbnail', () {
      final row = NotificationView.tryFromJson(
        labelNotificationWire(
          subject: {
            ...postSubject,
            'preview': 'Labeled post preview',
            'thumbnail': 'https://cdn.test/labeled.jpg',
            'thumbnailAlt': 'labeled photo',
          },
        ),
      );

      expect(row?.subject?.preview, 'Labeled post preview');
      expect(row?.subject?.thumbnail, 'https://cdn.test/labeled.jpg');
      expect(row?.subject?.thumbnailAlt, 'labeled photo');
      expect(row?.subject?.labels, isNull);
    });

    for (final (name, wire) in <(String, Map<String, dynamic>)>[
      (
        'appealResolved without appealOutcome',
        labelNotificationWire(reason: 'appealResolved'),
      ),
      (
        'appealResolved with an unknown appealOutcome',
        labelNotificationWire(reason: 'appealResolved', appealOutcome: 'maybe'),
      ),
      (
        'contentLabeled without a subject',
        {...labelNotificationWire()}..remove('subject'),
      ),
      (
        'T4 contentLabeled on a comment without rootPost',
        labelNotificationWire(subject: commentSubject),
      ),
    ]) {
      test('$name is dropped like other malformed rows', () {
        final page = NotificationPage.fromJson({
          'notifications': [
            wire,
            labelNotificationWire(sortAt: '2026-10-08T12:00:00.000Z'),
          ],
        });

        expect(page.notifications, hasLength(1));
        expect(
          page.notifications.single.reason,
          NotificationReason.contentLabeled,
        );
        expect(page.notifications.single.sortAt, '2026-10-08T12:00:00.000Z');
      });
    }
  });

  test('B11 rows for the same subject at different times are all kept '
      'with distinct identities', () {
    final page = NotificationPage.fromJson({
      'notifications': [
        labelNotificationWire(),
        labelNotificationWire(
          reason: 'appealResolved',
          appealOutcome: 'granted',
          sortAt: '2026-10-08T12:00:00.000Z',
        ),
        labelNotificationWire(
          reason: 'appealResolved',
          appealOutcome: 'denied',
          sortAt: '2026-10-07T12:00:00.000Z',
        ),
        labelNotificationWire(sortAt: '2026-10-06T12:00:00.000Z'),
        labelNotificationWire(
          reason: 'appealResolved',
          appealOutcome: 'granted',
          sortAt: '2026-10-06T12:00:00.000Z',
        ),
        upvoteWire(upvoters: [], count: 1),
      ],
    });

    expect(page.notifications, hasLength(6));
    final identities = page.notifications.map((row) => row.identity).toSet();
    expect(identities, hasLength(6));
  });

  test('B11 withReadState keeps appealOutcome', () {
    const row = NotificationView(
      reason: NotificationReason.appealResolved,
      sortAt: '2026-10-09T12:00:00.000Z',
      isRead: false,
      rootPost: NotificationReference(uri: postUri, cid: 'bafyroot'),
      subject: NotificationReference(uri: postUri, cid: 'bafysubject'),
      appealOutcome: NotificationAppealOutcome.denied,
    );

    final read = row.withReadState(isRead: true);

    expect(read.isRead, isTrue);
    expect(read.appealOutcome, NotificationAppealOutcome.denied);
  });

  group('label scope parsing', () {
    for (final reason in ['contentLabeled', 'appealResolved']) {
      for (final (name, extra, scope, communityDid)
          in <(String, Map<String, dynamic>, NotificationLabelScope, String?)>[
            (
              'community scope with a community',
              {'labelScope': 'community', 'community': _community},
              NotificationLabelScope.community,
              'did:plc:c',
            ),
            (
              'community scope with a moderator',
              {
                'labelScope': 'community',
                'community': _community,
                'moderator': _moderator,
              },
              NotificationLabelScope.community,
              'did:plc:c',
            ),
            ('no labelScope', {}, NotificationLabelScope.instance, null),
            (
              'instance scope',
              {'labelScope': 'instance'},
              NotificationLabelScope.instance,
              null,
            ),
          ]) {
        test('B1 $reason with $name parses as $scope', () {
          final row = NotificationView.tryFromJson(
            _scoped(extra, reason: reason),
          );

          expect(row, isNotNull);
          expect(row!.labelScope, scope);
          expect(row.community?.did, communityDid);
          if (communityDid != null) {
            expect(row.community!.name, 'c');
            expect(row.community!.handle, 'c-c.coves.social');
          }
        });
      }
    }

    for (final (name, extra) in <(String, Map<String, dynamic>)>[
      ('community scope without a community', {'labelScope': 'community'}),
      (
        'community scope with a community without a valid did',
        {
          'labelScope': 'community',
          'community': {..._community, 'did': 'not-a-did'},
        },
      ),
      (
        'community scope with a community with a blank name',
        {
          'labelScope': 'community',
          'community': {..._community, 'name': '  '},
        },
      ),
      ('an unknown labelScope', {'labelScope': 'other'}),
    ]) {
      test('B2 a label row with $name is dropped', () {
        for (final reason in ['contentLabeled', 'appealResolved']) {
          expect(
            NotificationView.tryFromJson(_scoped(extra, reason: reason)),
            isNull,
            reason: reason,
          );
        }
      });
    }

    test('B1 withReadState keeps labelScope and community', () {
      final row = NotificationView(
        reason: NotificationReason.contentLabeled,
        sortAt: '2026-10-09T12:00:00.000Z',
        isRead: false,
        rootPost: const NotificationReference(uri: postUri, cid: 'bafyroot'),
        subject: const NotificationReference(uri: postUri, cid: 'bafysubject'),
        labelScope: NotificationLabelScope.community,
        community: CommunityRef(
          did: 'did:plc:c',
          name: 'c',
          handle: 'c-c.coves.social',
        ),
      );

      final read = row.withReadState(isRead: true);

      expect(read.isRead, isTrue);
      expect(read.labelScope, NotificationLabelScope.community);
      expect(read.community?.did, 'did:plc:c');
    });
  });
}
