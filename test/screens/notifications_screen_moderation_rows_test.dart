import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/notification.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/widgets/label_attribution.dart';
import 'package:coves_flutter/widgets/notifications/notification_moderation_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/notifications_screen_harness.dart';
import '../test_helpers/semantics_helpers.dart';
import '../test_helpers/theme_pump.dart';
import '../test_helpers/unblurred_thumbnail_count.dart';
import '../test_helpers/upvote_notification_fixture.dart';

const _commentPreview = 'Try companion planting';
const _thumbnail = 'https://cdn.test/removed-thumb.jpg';

/// The author's own NSFW self-label on a subject.
const _nsfw = <String, dynamic>{
  'values': [
    {'val': 'nsfw'},
  ],
};

/// The route a post opens at, for [postUri].
const _postRoute =
    '/post/at%3A%2F%2Fdid%3Aplc%3Ame%2Fsocial.coves.community.postv2%2F3kpost';

/// The route a comment on [postUri] opens at, for [commentUri].
const _commentRoute =
    '$_postRoute?comment=at%3A%2F%2Fdid%3Aplc%3Ame'
    '%2Fsocial.coves.community.comment%2F3kcomment';

/// The one decorated box a removal or restore row draws, around the removed
/// comment's own preview.
Finder get _previewBox => find.byKey(const Key('moderation-preview-box'));

Finder get _banner => find.byKey(const Key('sensitive-content-banner'));

/// U+2060 WORD JOINER, which a row's visible sentence puts between "!" and
/// the community name so a line never breaks inside the mention.
const _wordJoiner = '⁠';

/// Text shown anywhere on screen, whether drawn as plain or rich text,
/// ignoring word joiners in the drawn text.
Finder _shown(String text) => find.byWidgetPredicate((widget) {
  final shownText = switch (widget) {
    Text(:final data?) => data,
    Text(:final textSpan?) => textSpan.toPlainText(),
    RichText(:final text) => text.toPlainText(),
    _ => null,
  };
  return shownText?.replaceAll(_wordJoiner, '') == text;
}, description: 'text "$text"');

/// Text shown as part of any line on screen.
Finder _shownWithin(String text) =>
    find.textContaining(text, findRichText: true);

NotificationPage _page(List<Map<String, dynamic>> rows) =>
    NotificationPage.fromJson({'notifications': rows, 'cursor': null});

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var frame = 0; frame < 3; frame++) {
    await tester.pump();
  }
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

/// A live comment removed by its community for spam, with a reason.
Map<String, dynamic> _commentRemovalWire() => removalNotificationWire(
  subject: {...commentSubject, 'preview': _commentPreview},
  rootPost: commentSubjectRootPost,
  removalCode: 'spam',
  removalReason: 'Off-topic links',
);

/// A contentLabeled row whose label a community applied, the community
/// carrying [origin] when given.
Map<String, dynamic> _communityLabelWire({
  Map<String, dynamic> subject = postSubject,
  String? origin,
}) => {
  ...labelNotificationWire(subject: subject),
  'labelScope': 'community',
  'community': {...gardeningCommunity, 'origin': ?origin},
};

/// The row's own Appeal button text, outside any sheet.
Finder get _rowAppeal => find.descendant(
  of: find.byType(NotificationModerationRow),
  matching: find.text('Appeal'),
);

void main() {
  group('B4 ban rows', () {
    testWidgets('a ban with a reason shows its sentence and the quote, '
        'without a box', (tester) async {
      await _withRows(
        tester,
        [banNotificationWire(banReason: '  Repeated spam  ')],
        (_) async {
          expect(
            _shown('You have been banned from !gardening@coves.social.'),
            findsWidgets,
          );
          expect(_shown('“Repeated spam”'), findsWidgets);
          expect(_previewBox, findsNothing);
        },
      );
    });

    for (final (name, wire, sentence) in [
      (
        'ban',
        banNotificationWire(),
        'You have been banned from !gardening@coves.social.',
      ),
      (
        'unban',
        banNotificationWire(reason: 'communityUnbanned'),
        'You have been unbanned from !gardening@coves.social.',
      ),
    ]) {
      testWidgets('tapping a $name row opens the community', (tester) async {
        await _withRows(tester, [wire], (_) async {
          expect(_shown(sentence), findsWidgets);
          await tester.tap(_shown(sentence).first);
          await tester.pumpAndSettle();

          expect(
            find.text('Community destination did:plc:gardening'),
            findsOneWidget,
          );
        });
      });
    }
  });

  testWidgets('B4 a ban row clamps a very long reason to three lines', (
    tester,
  ) async {
    await _withRows(tester, [banNotificationWire(banReason: 'word ' * 400)], (
      _,
    ) async {
      final quote = find.textContaining('“word word word');
      expect(quote, findsWidgets);
      for (final text in tester.widgetList<Text>(quote)) {
        expect(text.maxLines, 3);
        expect(text.overflow, TextOverflow.ellipsis);
      }
    });
  });

  group('B5 removal rows', () {
    testWidgets('a community comment removal boxes the comment preview and '
        'shows the reason line', (tester) async {
      await _withRows(tester, [_commentRemovalWire()], (_) async {
        expect(
          _shown('Your comment was removed from !gardening@coves.social.'),
          findsWidgets,
        );
        expect(_shown('Reason: Spam. “Off-topic links”'), findsWidgets);
        expect(_previewBox, findsOneWidget);
        expect(
          find.descendant(of: _previewBox, matching: _shown(_commentPreview)),
          findsWidgets,
        );
      });
    });

    testWidgets('a post removal puts the title in the sentence, not a box', (
      tester,
    ) async {
      await _withRows(
        tester,
        [
          removalNotificationWire(
            subject: {...postSubject, 'preview': 'Title'},
          ),
        ],
        (_) async {
          expect(
            _shown(
              'Your post “Title” was removed from !gardening@coves.social.',
            ),
            findsWidgets,
          );
          expect(_shown('Title'), findsNothing);
          expect(_previewBox, findsNothing);
        },
      );
    });

    testWidgets('tapping a live comment removal opens the comment in its '
        'thread', (tester) async {
      await _withRows(tester, [_commentRemovalWire()], (harness) async {
        final sentence = _shown(
          'Your comment was removed from !gardening@coves.social.',
        );
        expect(sentence, findsWidgets);
        await tester.tap(sentence.first);
        await tester.pumpAndSettle();

        expect(harness.router.state.uri.toString(), _commentRoute);
      });
    });

    testWidgets('a removal whose subject has a status does not open', (
      tester,
    ) async {
      await _withRows(
        tester,
        [
          removalNotificationWire(
            subject: {...postSubject, 'status': 'removedByModerator'},
          ),
        ],
        (harness) async {
          final sentence = _shown(
            'Your post was removed from !gardening@coves.social.',
          );
          expect(sentence, findsWidgets);

          await tester.tap(sentence.first);
          await tester.pumpAndSettle();

          expect(_shown('[Removed by community moderator]'), findsNothing);

          await tester.tap(sentence.first);
          await tester.pumpAndSettle();

          expect(harness.router.state.uri.toString(), '/');
          expect(harness.router.canPop(), isFalse);
        },
      );
    });
  });

  group('B6 restore rows', () {
    testWidgets('a restore whose subject is still removed shows a status '
        'note, no box, and does not open', (tester) async {
      await _withRows(
        tester,
        [
          removalNotificationWire(
            reason: 'contentRestored',
            subject: {...commentSubject, 'status': 'removedByModerator'},
            rootPost: commentSubjectRootPost,
          ),
        ],
        (harness) async {
          final sentence = _shown(
            '!gardening@coves.social lifted its removal of your comment.',
          );
          expect(sentence, findsWidgets);
          expect(_shown('[Removed by community moderator]'), findsWidgets);
          expect(_previewBox, findsNothing);

          await tester.tap(sentence.first);
          await tester.pumpAndSettle();

          expect(harness.router.state.uri.toString(), '/');
          expect(harness.router.canPop(), isFalse);
        },
      );
    });

    testWidgets('tapping a restore of a live post opens the post', (
      tester,
    ) async {
      await _withRows(
        tester,
        [removalNotificationWire(reason: 'contentRestored')],
        (harness) async {
          final sentence = _shown(
            '!gardening@coves.social lifted its removal of your post.',
          );
          expect(sentence, findsWidgets);
          await tester.tap(sentence.first);
          await tester.pumpAndSettle();

          expect(harness.router.state.uri.toString(), _postRoute);
        },
      );
    });
  });

  group('B7 sensitive removal and restore rows', () {
    testWidgets('a sensitive post removal hides the title and the quote until '
        'revealed', (tester) async {
      await _withRows(
        tester,
        [
          removalNotificationWire(
            subject: {
              ...postSubject,
              'preview': 'Spicy title',
              'labels': _nsfw,
            },
            removalCode: 'spam',
            removalReason: 'Explicit images',
          ),
        ],
        (harness) async {
          expect(_banner, findsOneWidget);
          expect(
            _shown('Your post was removed from !gardening@coves.social.'),
            findsWidgets,
          );
          expect(_shownWithin('Spicy title'), findsNothing);
          expect(_shownWithin('Explicit images'), findsNothing);

          await tester.tap(_banner);
          await _pumpFrames(tester);

          expect(_shownWithin('Spicy title'), findsWidgets);
          expect(_shownWithin('Explicit images'), findsWidgets);
          expect(
            harness.router.state.uri.toString(),
            '/',
            reason: 'revealing must not open the row',
          );
        },
      );
    });

    testWidgets('a sensitive comment removal without a reason hides its '
        'preview until revealed', (tester) async {
      await _withRows(
        tester,
        [
          removalNotificationWire(
            subject: {
              ...commentSubject,
              'preview': _commentPreview,
              'labels': _nsfw,
            },
            rootPost: commentSubjectRootPost,
          ),
        ],
        (_) async {
          expect(_banner, findsOneWidget);
          expect(_previewBox, findsNothing);
          expect(_shownWithin(_commentPreview), findsNothing);

          await tester.tap(_banner);
          await _pumpFrames(tester);

          expect(_previewBox, findsOneWidget);
          expect(
            find.descendant(
              of: _previewBox,
              matching: _shownWithin(_commentPreview),
            ),
            findsWidgets,
          );
        },
      );
    });

    testWidgets('a sensitive restore with only a thumbnail conceals the '
        'thumbnail', (tester) async {
      await _withRows(
        tester,
        [
          removalNotificationWire(
            reason: 'contentRestored',
            subject: {...postSubject, 'thumbnail': _thumbnail, 'labels': _nsfw},
          ),
        ],
        (_) async {
          expect(_banner, findsOneWidget);
          expect(unblurredThumbnailCount(_thumbnail), 0);
        },
      );
    });

    testWidgets('a sensitive removal whose subject has a status hides its '
        'community reason quote', (tester) async {
      await _withRows(
        tester,
        [
          removalNotificationWire(
            subject: {
              ...postSubject,
              'status': 'removedByModerator',
              'labels': _nsfw,
            },
            removalReason: 'Explicit images',
          ),
        ],
        (_) async {
          expect(_banner, findsOneWidget);
          expect(
            _shown('Your post was removed from !gardening@coves.social.'),
            findsWidgets,
          );
          expect(_shownWithin('Explicit images'), findsNothing);
        },
      );
    });

    testWidgets('a sensitive removal with nothing to conceal shows no banner', (
      tester,
    ) async {
      await _withRows(
        tester,
        [
          removalNotificationWire(
            subject: {
              ...commentSubject,
              'status': 'removedByModerator',
              'labels': _nsfw,
            },
            rootPost: commentSubjectRootPost,
          ),
        ],
        (_) async {
          expect(
            _shown('Your comment was removed from !gardening@coves.social.'),
            findsWidgets,
          );
          expect(_banner, findsNothing);
        },
      );
    });
  });

  group('B8 moderation row semantics', () {
    final community = CommunityRef(
      did: 'did:plc:gardening',
      name: 'gardening',
      handle: 'c-gardening.coves.social',
    );

    Future<List<String>> pumpLabels(
      WidgetTester tester,
      NotificationView notification,
    ) async {
      await pumpUnderAppTheme(
        tester,
        NotificationModerationRow(
          notification: notification,
          onTap: () {},
          onSensitiveContentToggle: () {},
          currentTime: DateTime.utc(2026, 12, 1, 14),
        ),
      );
      return [
        for (final node in allSemanticsNodes(tester, find.byType(Scaffold)))
          node.label,
      ];
    }

    testWidgets('an unread comment removal reads as one label in order', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      const comment = NotificationReference(
        uri: commentUri,
        cid: 'bafysubject',
        preview: _commentPreview,
      );
      final labels = await pumpLabels(
        tester,
        NotificationView(
          reason: NotificationReason.contentRemoved,
          sortAt: '2026-12-01T12:00:00.000Z',
          isRead: false,
          subject: comment,
          rootPost: const NotificationReference(uri: postUri, cid: 'bafyroot'),
          community: community,
          removalScope: NotificationRemovalScope.community,
          removalCode: 'spam',
          removalReason: 'Off-topic links',
        ),
      );

      const sentence = 'Your comment was removed from !gardening@coves.social.';
      final rowLabels = labels.where((label) => label.contains(sentence));
      expect(rowLabels, hasLength(1), reason: 'the row is one label');
      final label = rowLabels.single;
      final parts = [
        'Unread',
        sentence,
        'Reason: Spam. “Off-topic links”',
        _commentPreview,
        '2h',
      ];
      var from = 0;
      for (final part in parts) {
        final at = label.indexOf(part, from);
        expect(at, isNot(-1), reason: '"$part" in order in "$label"');
        from = at + part.length;
      }
      semantics.dispose();
    });

    testWidgets('a concealed row leaves the title and the quote out of its '
        'label', (tester) async {
      final semantics = tester.ensureSemantics();
      final labels = await pumpLabels(
        tester,
        NotificationView(
          reason: NotificationReason.contentRemoved,
          sortAt: '2026-12-01T12:00:00.000Z',
          isRead: true,
          subject: const NotificationReference(
            uri: postUri,
            cid: 'bafysubject',
            preview: 'Spicy title',
            labels: _nsfw,
          ),
          rootPost: const NotificationReference(
            uri: postUri,
            cid: 'bafysubject',
          ),
          community: community,
          removalScope: NotificationRemovalScope.community,
          removalCode: 'spam',
          removalReason: 'Explicit images',
        ),
      );

      expect(
        labels,
        contains(
          allOf(
            contains('Your post was removed from !gardening@coves.social.'),
            contains('Reason: Spam.'),
          ),
        ),
      );
      for (final label in labels) {
        expect(
          label,
          allOf(
            isNot(contains('Spicy title')),
            isNot(contains('Explicit images')),
          ),
        );
      }
      semantics.dispose();
    });

    testWidgets('a ban row keeps "!" joined to the community name on screen '
        'and reads the plain mention', (tester) async {
      final semantics = tester.ensureSemantics();
      final ban = _page([banNotificationWire()]).notifications.single;
      final labels = await pumpLabels(tester, ban);

      expect(
        find.textContaining(
          '!${_wordJoiner}gardening@coves.social',
          findRichText: true,
        ),
        findsWidgets,
      );
      final rowLabels = labels.where(
        (label) => label.contains('!gardening@coves.social'),
      );
      expect(rowLabels, hasLength(1), reason: 'the row is one label');
      expect(rowLabels.single, isNot(contains(_wordJoiner)));
      semantics.dispose();
    });
  });

  group('B9 Appeal on label rows', () {
    const typedReason = 'It is a seed catalogue photo, not explicit content.';

    setUp(clearCommunityLabelSourceCache);

    testWidgets('an instance label on a comment appeals the comment, not its '
        'root post, without opening the row', (tester) async {
      await _withRows(
        tester,
        [
          labelNotificationWire(
            subject: commentSubject,
            rootPost: commentSubjectRootPost,
          ),
        ],
        (harness) async {
          when(
            harness.api.createLabelAppeal(
              subject: anyNamed('subject'),
              reason: anyNamed('reason'),
            ),
          ).thenAnswer((_) async {});

          await tester.tap(_rowAppeal);
          await tester.pumpAndSettle();

          expect(harness.router.state.uri.toString(), '/');
          expect(find.text('Appeal NSFW label'), findsOneWidget);
          await tester.enterText(
            find.byKey(const Key('appeal-reason-field')),
            typedReason,
          );
          await tester.tap(find.text('Send appeal'));
          await tester.pumpAndSettle();

          final captured = verify(
            harness.api.createLabelAppeal(
              subject: captureAnyNamed('subject'),
              reason: captureAnyNamed('reason'),
            ),
          ).captured;
          final subject = captured[0] as StrongRef;
          expect(
            (uri: subject.uri, cid: subject.cid, reason: captured[1]),
            (uri: commentUri, cid: 'bafysubject', reason: typedReason),
          );
          expect(harness.router.state.uri.toString(), '/');
        },
      );
    });

    for (final (name, origin) in [
      ('at this instance', 'coves.social'),
      ('without an origin', null),
    ]) {
      testWidgets('a label by a community $name appeals to its moderators', (
        tester,
      ) async {
        await _withRows(tester, [_communityLabelWire(origin: origin)], (
          harness,
        ) async {
          when(
            harness.api.appealCommunityContentLabel(
              subject: anyNamed('subject'),
              reason: anyNamed('reason'),
            ),
          ).thenAnswer(
            (_) async => CommunityLabelAppealResult(
              appealId: 'appeal-1',
              createdAt: DateTime.utc(2026, 12),
            ),
          );

          await tester.tap(_rowAppeal);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('appeal-reason-field')),
            typedReason,
          );
          await tester.tap(find.text('Send appeal'));
          await tester.pumpAndSettle();

          final captured = verify(
            harness.api.appealCommunityContentLabel(
              subject: captureAnyNamed('subject'),
              reason: captureAnyNamed('reason'),
            ),
          ).captured;
          final subject = captured[0] as StrongRef;
          expect(
            (uri: subject.uri, cid: subject.cid, reason: captured[1]),
            (uri: postUri, cid: 'bafysubject', reason: typedReason),
          );
        });
      });
    }

    testWidgets('Appeal shows only on a label row whose subject is live and '
        'whose label is not from a community hosted elsewhere', (tester) async {
      final cases = [
        (
          'instance label on a live post',
          labelNotificationWire(),
          'Coves moderation marked your post NSFW',
          true,
        ),
        (
          'label by a community hosted elsewhere',
          _communityLabelWire(origin: 'other.example'),
          'marked your post NSFW',
          false,
        ),
        (
          'label on a removed post',
          labelNotificationWire(
            subject: {...postSubject, 'status': 'removedByModerator'},
          ),
          'Coves moderation marked your post NSFW',
          false,
        ),
        (
          'label on a deleted post',
          labelNotificationWire(subject: {...postSubject, 'status': 'deleted'}),
          'Coves moderation marked your post NSFW',
          false,
        ),
        (
          'resolved appeal',
          labelNotificationWire(
            reason: 'appealResolved',
            appealOutcome: 'denied',
          ),
          'Your appeal was denied',
          false,
        ),
      ];
      final shown = <String, bool>{};
      for (final (name, wire, headline, _) in cases) {
        await _withRows(tester, [wire], (_) async {
          expect(_shownWithin(headline), findsWidgets, reason: name);
          shown[name] = _rowAppeal.evaluate().isNotEmpty;
        });
      }
      expect(shown, {for (final (name, _, _, appeal) in cases) name: appeal});
    });

    testWidgets('a live post row with nothing to conceal reads Appeal as its '
        'own button', (tester) async {
      final semantics = tester.ensureSemantics();
      await _withRows(tester, [labelNotificationWire()], (_) async {
        expect(
          activatableLabels(tester, find.byType(NotificationModerationRow)),
          contains('Appeal'),
        );
      });
      semantics.dispose();
    });
  });
}
