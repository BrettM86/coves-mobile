import 'package:coves_flutter/models/notification.dart';
import 'package:coves_flutter/widgets/bot_badge.dart';
import 'package:coves_flutter/widgets/compact_post_card.dart';
import 'package:coves_flutter/widgets/notifications/notification_reply_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/reply_notification_fixture.dart';
import '../test_helpers/theme_pump.dart';

/// A reply or mention from an aggregator (an automated account) says
/// "Bot account" beside the author's name; one from a person does not.
///
/// The row speaks one combined label for everything it shows, so the finder
/// matches the label anywhere in a semantics node rather than requiring the
/// icon to be a node of its own.
final _botBadge = find.bySemanticsLabel(RegExp(r'\bBot account\b'));

/// The drawn badge anywhere in the row. The reply bubble sits under
/// ExcludeSemantics, so only a widget finder sees the badge it draws.
final _drawnBadge = find.descendant(
  of: find.byType(NotificationReplyCard),
  matching: find.byType(BotBadge),
);

/// The drawn badge inside the root post card. [_rootPost] has no author, so
/// the card never draws one; any badge in the row is the bubble's.
final _rootCardBadge = find.descendant(
  of: find.byType(CompactPostCard),
  matching: find.byType(BotBadge),
);

const _rootPost = <String, dynamic>{
  'uri': 'at://did:plc:alice/social.coves.community.postv2/3kpost',
  'cid': 'bafyroot',
  'title': 'Best budget keyboards?',
};
const _record = <String, dynamic>{
  'uri': 'at://did:plc:bot/social.coves.community.comment/3kreply',
  'cid': 'bafyrecord',
  'excerpt': 'Summary attached.',
  'createdAt': '2026-10-01T12:00:00.000Z',
};

Map<String, dynamic> _author({required bool aggregator}) => {
  'did': 'did:plc:bot',
  'handle': 'tldr-bot.coves.social',
  'displayName': 'TLDR Bot',
  if (aggregator) 'aggregator': true,
};

Future<void> _pumpCard(WidgetTester tester, Map<String, dynamic> wire) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final notification = NotificationView.tryFromJson(wire);
  expect(notification, isNotNull, reason: 'wire fixture must parse');
  await pumpUnderAppTheme(
    tester,
    NotificationReplyCard(
      notification: notification!,
      onTap: () {},
      onSensitiveContentToggle: () {},
      currentTime: DateTime.utc(2026, 10, 7, 12),
    ),
  );
}

void main() {
  for (final reason in ['postReply', 'mention']) {
    group('NotificationReplyCard $reason author', () {
      testWidgets('an aggregator author is announced as Bot account once', (
        tester,
      ) async {
        await _pumpCard(
          tester,
          replyNotificationWire(
            reason: reason,
            rootPost: _rootPost,
            record: _record,
            author: _author(aggregator: true),
          ),
        );

        expect(find.text('TLDR Bot'), findsOneWidget);
        expect(_botBadge, findsOneWidget);
        expect(find.byType(CompactPostCard), findsOneWidget);
        expect(_rootCardBadge, findsNothing);
        expect(_drawnBadge, findsOneWidget);
      });

      testWidgets('a plain author is not announced as Bot account', (
        tester,
      ) async {
        await _pumpCard(
          tester,
          replyNotificationWire(
            reason: reason,
            rootPost: _rootPost,
            record: _record,
            author: _author(aggregator: false),
          ),
        );

        expect(find.text('TLDR Bot'), findsOneWidget);
        expect(_botBadge, findsNothing);
        expect(_drawnBadge, findsNothing);
      });
    });
  }
}
