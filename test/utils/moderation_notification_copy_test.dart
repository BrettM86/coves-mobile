import 'package:coves_flutter/models/notification.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/utils/moderation_notification_copy.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/upvote_notification_fixture.dart';

/// The community as the backend sends it: a handle and no origin.
CommunityRef gardening() => CommunityRef(
  did: 'did:plc:gardening',
  name: 'gardening',
  handle: 'c-gardening.coves.social',
);

/// A community with neither an origin nor a handle.
CommunityRef bareGardening() =>
    CommunityRef(did: 'did:plc:gardening', name: 'gardening');

/// A post subject whose title arrives as its preview.
const titledPost = NotificationReference(
  uri: postUri,
  cid: 'bafysubject',
  preview: 'My tomato harvest',
);
const untitledPost = NotificationReference(uri: postUri, cid: 'bafysubject');
const comment = NotificationReference(
  uri: commentUri,
  cid: 'bafysubject',
  preview: 'Try companion planting',
);
const commentRoot = NotificationReference(uri: postUri, cid: 'bafyroot');

NotificationView ban({
  NotificationReason reason = NotificationReason.communityBanned,
  CommunityRef? community,
  String? banReason,
  String? banExpiresAt,
}) => NotificationView(
  reason: reason,
  sortAt: '2026-12-01T12:00:00.000Z',
  isRead: false,
  community: community ?? gardening(),
  banReason: banReason,
  banExpiresAt: banExpiresAt,
);

NotificationView removal({
  NotificationReason reason = NotificationReason.contentRemoved,
  NotificationRemovalScope scope = NotificationRemovalScope.community,
  NotificationReference subject = titledPost,
  CommunityRef? community,
  String? removalCode,
  String? removalReason,
}) => NotificationView(
  reason: reason,
  sortAt: '2026-12-01T12:00:00.000Z',
  isRead: false,
  subject: subject,
  rootPost: subject.uri == commentUri ? commentRoot : subject,
  community: community ?? gardening(),
  removalScope: scope,
  removalCode: removalCode,
  removalReason: removalReason,
);

void main() {
  group('B2 moderation notification sentence', () {
    const restored = NotificationReason.contentRestored;
    const instance = NotificationRemovalScope.instance;

    for (final (name, notification, sentence)
        in <(String, NotificationView, String)>[
          (
            'ban with an expiry',
            ban(
              banExpiresAt: DateTime(
                2027,
                1,
                5,
                23,
                30,
              ).toUtc().toIso8601String(),
            ),
            'You have been banned from !gardening@coves.social '
                'until Jan 5, 2027.',
          ),
          (
            'ban with an expiry just after local midnight',
            ban(
              banExpiresAt: DateTime(
                2027,
                1,
                5,
                0,
                30,
              ).toUtc().toIso8601String(),
            ),
            'You have been banned from !gardening@coves.social '
                'until Jan 5, 2027.',
          ),
          (
            'ban without an expiry',
            ban(),
            'You have been banned from !gardening@coves.social.',
          ),
          (
            'unban',
            ban(reason: NotificationReason.communityUnbanned),
            'You have been unbanned from !gardening@coves.social.',
          ),
          (
            'community removal of a titled post',
            removal(),
            'Your post “My tomato harvest” was removed from '
                '!gardening@coves.social.',
          ),
          (
            'community removal of an untitled post',
            removal(subject: untitledPost),
            'Your post was removed from !gardening@coves.social.',
          ),
          (
            'community removal of a comment',
            removal(subject: comment),
            'Your comment was removed from !gardening@coves.social.',
          ),
          (
            'instance removal of a titled post',
            removal(scope: instance),
            'Your post “My tomato harvest” was removed by Coves admins.',
          ),
          (
            'instance removal of an untitled post',
            removal(scope: instance, subject: untitledPost),
            'Your post was removed by Coves admins.',
          ),
          (
            'instance removal of a comment',
            removal(scope: instance, subject: comment),
            'Your comment was removed by Coves admins.',
          ),
          (
            'community restore of a titled post',
            removal(reason: restored),
            '!gardening@coves.social lifted its removal of your post '
                '“My tomato harvest”.',
          ),
          (
            'community restore of an untitled post',
            removal(reason: restored, subject: untitledPost),
            '!gardening@coves.social lifted its removal of your post.',
          ),
          (
            'community restore of a comment',
            removal(reason: restored, subject: comment),
            '!gardening@coves.social lifted its removal of your comment.',
          ),
          (
            'instance restore of a titled post',
            removal(reason: restored, scope: instance),
            'Coves admins lifted their removal of your post '
                '“My tomato harvest”.',
          ),
          (
            'instance restore of an untitled post',
            removal(reason: restored, scope: instance, subject: untitledPost),
            'Coves admins lifted their removal of your post.',
          ),
          (
            'instance restore of a comment',
            removal(reason: restored, scope: instance, subject: comment),
            'Coves admins lifted their removal of your comment.',
          ),
          (
            'ban from a community with no handle or origin',
            ban(community: bareGardening()),
            'You have been banned from !gardening.',
          ),
          (
            'community removal from a community with no handle or origin',
            removal(community: bareGardening(), subject: untitledPost),
            'Your post was removed from !gardening.',
          ),
        ]) {
      test(name, () {
        expect(moderationNotificationSentence(notification), sentence);
      });
    }

    for (final (name, notification, sentence)
        in <(String, NotificationView, String)>[
          (
            'community removal of a titled post',
            removal(),
            'Your post was removed from !gardening@coves.social.',
          ),
          (
            'instance restore of a titled post',
            removal(reason: restored, scope: instance),
            'Coves admins lifted their removal of your post.',
          ),
        ]) {
      test('concealed $name leaves the title out', () {
        expect(
          moderationNotificationSentence(notification, concealed: true),
          sentence,
        );
      });
    }
  });

  test('B2 ban with a lowercase separator and zone still shows its expiry', () {
    final notification = NotificationView.tryFromJson(
      banNotificationWire(banExpiresAt: '2027-01-05t12:00:00z'),
    );
    expect(notification, isNotNull, reason: 'wire fixture must parse');

    expect(
      moderationNotificationSentence(notification!),
      'You have been banned from !gardening@coves.social until Jan 5, 2027.',
    );
  });

  group('B3 moderation notification reason line', () {
    const instance = NotificationRemovalScope.instance;

    for (final (code, label) in <(String, String)>[
      ('rule-violation', 'Breaks a community rule'),
      ('spam', 'Spam'),
      ('off-topic', 'Off topic'),
      ('illegal-content', 'Illegal content'),
      ('harassment', 'Harassment'),
      ('doxing', 'Doxing'),
      ('moderator-discretion', 'Moderator discretion'),
      ('author-banned', 'Author banned'),
      ('brand-new-code', 'Other reason'),
    ]) {
      test('community removal code $code reads "Reason: $label."', () {
        expect(
          moderationNotificationReasonLine(removal(removalCode: code)),
          'Reason: $label.',
        );
      });
    }

    for (final (name, notification, line)
        in <(String, NotificationView, String?)>[
          (
            'community removal with a code and a reason quotes the trimmed '
                'reason',
            removal(
              removalCode: 'off-topic',
              removalReason: '  Belongs in !cooking  ',
            ),
            'Reason: Off topic. “Belongs in !cooking”',
          ),
          (
            'community removal with only a reason is just the quote',
            removal(removalReason: 'Belongs in !cooking'),
            '“Belongs in !cooking”',
          ),
          (
            'community removal with a whitespace-only reason keeps the label',
            removal(removalCode: 'spam', removalReason: '   '),
            'Reason: Spam.',
          ),
          (
            'community removal with a whitespace-only reason and no code',
            removal(removalReason: '   '),
            null,
          ),
          ('community removal with neither code nor reason', removal(), null),
          (
            'instance removal labels its removalCode token',
            removal(
              scope: instance,
              removalCode: 'social.coves.moderation.defs#reasonSpam',
            ),
            'Reason: Spam.',
          ),
          (
            'instance removal prefers removalCode over removalReason',
            removal(
              scope: instance,
              removalCode: 'social.coves.moderation.defs#reasonSpam',
              removalReason: 'social.coves.moderation.defs#reasonDoxing',
            ),
            'Reason: Spam.',
          ),
          (
            'instance removal without a code labels its removalReason token',
            removal(
              scope: instance,
              removalReason: 'social.coves.moderation.defs#reasonHarassment',
            ),
            'Reason: Harassment.',
          ),
          (
            'instance removal with an unknown token reads Other reason',
            removal(
              scope: instance,
              removalCode: 'social.coves.moderation.defs#reasonMystery',
            ),
            'Reason: Other reason.',
          ),
          (
            'instance removal never quotes its removalReason',
            removal(
              scope: instance,
              removalCode: 'social.coves.moderation.defs#reasonSpam',
              removalReason: 'Posted crypto links',
            ),
            'Reason: Spam.',
          ),
          (
            'ban with a reason quotes the trimmed reason',
            ban(banReason: '  Repeated spam  '),
            '“Repeated spam”',
          ),
          ('ban without a reason has no line', ban(), null),
          (
            'ban with a whitespace-only reason has no line',
            ban(banReason: '  '),
            null,
          ),
          (
            'unban has no line',
            ban(reason: NotificationReason.communityUnbanned),
            null,
          ),
          (
            'restore has no line',
            removal(
              reason: NotificationReason.contentRestored,
              removalCode: 'spam',
              removalReason: 'Belongs in !cooking',
            ),
            null,
          ),
        ]) {
      test(name, () {
        expect(moderationNotificationReasonLine(notification), line);
      });
    }

    test('concealed removal drops the quote and keeps the label', () {
      expect(
        moderationNotificationReasonLine(
          removal(
            removalCode: 'off-topic',
            removalReason: 'Belongs in !cooking',
          ),
          concealed: true,
        ),
        'Reason: Off topic.',
      );
    });

    test('concealed removal with only a reason has no line', () {
      expect(
        moderationNotificationReasonLine(
          removal(removalReason: 'Belongs in !cooking'),
          concealed: true,
        ),
        isNull,
      );
    });
  });
}
