import 'package:coves_flutter/models/notification.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/reply_notification_fixture.dart';

/// The appview marks a registered Coves aggregator (an automated account)
/// with `aggregator: true` on authorView, profileView and
/// profileViewDetailed, and omits the key for everyone else.
void main() {
  group('AuthorView.fromJson aggregator', () {
    test('reads aggregator: true', () {
      final author = AuthorView.fromJson(const {
        'did': 'did:plc:kagi',
        'handle': 'kagi-news.coves.social',
        'aggregator': true,
      });

      expect(author.aggregator, isTrue);
    });

    test('is false when the key is absent', () {
      final author = AuthorView.fromJson(const {
        'did': 'did:plc:alice',
        'handle': 'alice.coves.social',
      });

      expect(author.aggregator, isFalse);
    });
  });

  group('NotificationActor aggregator', () {
    NotificationView parse({
      required Map<String, dynamic> author,
      required Map<String, dynamic> rootAuthor,
    }) {
      final notification = NotificationView.tryFromJson(
        replyNotificationWire(
          rootPost: {
            'uri': 'at://did:plc:kagi/social.coves.community.postv2/3kpost',
            'cid': 'bafyroot',
            'title': 'Morning briefing',
            'author': rootAuthor,
          },
          record: const {
            'uri': 'at://did:plc:bot/social.coves.community.comment/3kreply',
            'cid': 'bafyrecord',
            'excerpt': 'Summary attached.',
            'createdAt': '2026-10-06T12:00:00.000Z',
          },
          author: author,
        ),
      );
      expect(notification, isNotNull, reason: 'wire fixture must parse');
      return notification!;
    }

    test('reads aggregator: true on the author and the root post author', () {
      final notification = parse(
        author: const {
          'did': 'did:plc:bot',
          'handle': 'bot.coves.social',
          'aggregator': true,
        },
        rootAuthor: const {
          'did': 'did:plc:kagi',
          'handle': 'kagi-news.coves.social',
          'aggregator': true,
        },
      );

      expect(notification.author!.aggregator, isTrue);
      expect(notification.rootPost!.author!.aggregator, isTrue);
    });

    test('is false when the key is absent', () {
      final notification = parse(
        author: const {'did': 'did:plc:bob', 'handle': 'bob.coves.social'},
        rootAuthor: const {
          'did': 'did:plc:alice',
          'handle': 'alice.coves.social',
        },
      );

      expect(notification.author!.aggregator, isFalse);
      expect(notification.rootPost!.author!.aggregator, isFalse);
    });
  });

  group('UserProfile.fromJson aggregator', () {
    test('reads aggregator: true', () {
      final profile = UserProfile.fromJson(const {
        'did': 'did:plc:kagi',
        'handle': 'kagi-news.coves.social',
        'aggregator': true,
      });

      expect(profile.aggregator, isTrue);
    });

    test('is false when the key is absent', () {
      final profile = UserProfile.fromJson(const {
        'did': 'did:plc:alice',
        'handle': 'alice.coves.social',
      });

      expect(profile.aggregator, isFalse);
    });
  });
}
