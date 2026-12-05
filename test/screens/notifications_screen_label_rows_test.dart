import 'package:cached_network_image/cached_network_image.dart';
import 'package:coves_flutter/models/notification.dart';
import 'package:coves_flutter/widgets/sensitive_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/notifications_screen_harness.dart';
import '../test_helpers/upvote_notification_fixture.dart';

const _preview = 'Labeled subject preview';
const _thumbnail = 'https://cdn.test/labeled-thumb.jpg';

/// A live subject with a preview and a thumbnail and, on purpose, no
/// self-labels: the NSFW label is an instance label the row must honour.
Map<String, dynamic> _unlabeledSubject(Map<String, dynamic> subject) => {
  ...subject,
  'preview': _preview,
  'thumbnail': _thumbnail,
};

NotificationPage _page(List<Map<String, dynamic>> rows) =>
    NotificationPage.fromJson({'notifications': rows, 'cursor': null});

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var frame = 0; frame < 3; frame++) {
    await tester.pump();
  }
}

Finder get _banner => find.byKey(const Key('sensitive-content-banner'));

/// Images of the subject thumbnail drawn outside a sensitive placeholder.
int _unblurredThumbnails() {
  bool isThumbnail(Widget widget) =>
      (widget is CachedNetworkImage && widget.imageUrl == _thumbnail) ||
      (widget is Image &&
          ((widget.image is NetworkImage &&
                  (widget.image as NetworkImage).url == _thumbnail) ||
              (widget.image is CachedNetworkImageProvider &&
                  (widget.image as CachedNetworkImageProvider).url ==
                      _thumbnail)));
  final all = find.byWidgetPredicate(isThumbnail).evaluate().length;
  final inPlaceholder = find
      .descendant(
        of: find.byType(SensitiveImagePlaceholder),
        matching: find.byWidgetPredicate(isThumbnail),
      )
      .evaluate()
      .length;
  return all - inPlaceholder;
}

Future<void> _withRows(
  WidgetTester tester,
  List<Map<String, dynamic>> rows,
  Future<void> Function(NotificationsScreenHarness harness) body,
) async {
  final harness = NotificationsScreenHarness();
  try {
    await harness.mount(tester);
    harness.responses.first.complete(_page(rows));
    await _pumpFrames(tester);
    await body(harness);
  } finally {
    await harness.dispose(tester);
  }
}

void main() {
  testWidgets('B12 each label row kind shows its copy', (tester) async {
    final rows = [
      (
        name: 'contentLabeled post',
        wire: labelNotificationWire(),
        lines: ['Coves moderation marked your post NSFW'],
      ),
      (
        name: 'contentLabeled comment',
        wire: labelNotificationWire(
          subject: commentSubject,
          rootPost: commentSubjectRootPost,
        ),
        lines: ['Coves moderation marked your comment NSFW'],
      ),
      (
        name: 'appealResolved granted post',
        wire: labelNotificationWire(
          reason: 'appealResolved',
          appealOutcome: 'granted',
        ),
        lines: [
          'Your appeal was granted',
          'The NSFW label was removed from your post.',
        ],
      ),
      (
        name: 'appealResolved denied comment',
        wire: labelNotificationWire(
          reason: 'appealResolved',
          appealOutcome: 'denied',
          subject: commentSubject,
          rootPost: commentSubjectRootPost,
        ),
        lines: [
          'Your appeal was denied',
          'The NSFW label stays on your comment.',
        ],
      ),
    ];
    for (final row in rows) {
      await _withRows(tester, [row.wire], (_) async {
        for (final line in row.lines) {
          expect(find.text(line), findsOneWidget, reason: row.name);
        }
      });
    }
  });

  testWidgets('B12 a label row conceals an unlabelled subject unless the '
      'appeal was granted', (tester) async {
    final rows = [
      (
        name: 'contentLabeled',
        wire: labelNotificationWire(subject: _unlabeledSubject(postSubject)),
        concealed: true,
      ),
      (
        name: 'appealResolved denied',
        wire: labelNotificationWire(
          reason: 'appealResolved',
          appealOutcome: 'denied',
          subject: _unlabeledSubject(postSubject),
        ),
        concealed: true,
      ),
      (
        name: 'appealResolved granted',
        wire: labelNotificationWire(
          reason: 'appealResolved',
          appealOutcome: 'granted',
          subject: _unlabeledSubject(postSubject),
        ),
        concealed: false,
      ),
      (
        name: 'T1 appealResolved granted on a subject self-labelled nsfw',
        wire: labelNotificationWire(
          reason: 'appealResolved',
          appealOutcome: 'granted',
          subject: {
            ..._unlabeledSubject(postSubject),
            'labels': {
              r'$type': 'com.atproto.label.defs#selfLabels',
              'values': [
                {'val': 'nsfw'},
              ],
            },
          },
        ),
        concealed: true,
      ),
    ];
    for (final row in rows) {
      await _withRows(tester, [row.wire], (harness) async {
        if (!row.concealed) {
          expect(find.text(_preview), findsOneWidget, reason: row.name);
          expect(_banner, findsNothing, reason: row.name);
          return;
        }
        expect(find.text(_preview), findsNothing, reason: row.name);
        expect(_unblurredThumbnails(), 0, reason: row.name);
        expect(_banner, findsOneWidget, reason: row.name);

        await tester.tap(_banner);
        await _pumpFrames(tester);

        expect(find.text(_preview), findsOneWidget, reason: row.name);
        expect(
          harness.router.state.uri.toString(),
          '/',
          reason: '${row.name}: revealing must not open the row',
        );
      });
    }
  });

  testWidgets('B13 tapping a label row opens its comment in the thread', (
    tester,
  ) async {
    await _withRows(
      tester,
      [
        labelNotificationWire(
          subject: commentSubject,
          rootPost: commentSubjectRootPost,
        ),
      ],
      (harness) async {
        await tester.tap(
          find.text('Coves moderation marked your comment NSFW'),
        );
        await tester.pumpAndSettle();

        expect(
          harness.router.state.uri.toString(),
          '/post/at%3A%2F%2Fdid%3Aplc%3Ame%2Fsocial.coves.community.postv2%2F3kpost'
          '?comment=at%3A%2F%2Fdid%3Aplc%3Ame'
          '%2Fsocial.coves.community.comment%2F3kcomment',
        );
      },
    );
  });

  testWidgets('B13 a label row whose subject was removed renders but does '
      'not open', (tester) async {
    await _withRows(
      tester,
      [
        labelNotificationWire(
          reason: 'appealResolved',
          appealOutcome: 'denied',
          subject: {...postSubject, 'status': 'removedByServerAdmin'},
        ),
      ],
      (harness) async {
        expect(find.text('Your appeal was denied'), findsOneWidget);

        await tester.tap(find.text('Your appeal was denied'));
        await tester.pumpAndSettle();

        expect(harness.router.state.uri.toString(), '/');
        expect(harness.router.canPop(), isFalse);
      },
    );
  });
}
