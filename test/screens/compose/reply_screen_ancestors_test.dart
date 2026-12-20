// Earlier comments in the reply screen's context pane: the "N earlier"
// control on the parent's author row, the ancestor rows it expands (root
// first, collapsed to one line, expandable in place), the cap of 5 with
// "Show N more", tombstoned ancestors, and the parent's avatar ring.
//
// Geometry: 400x900 at devicePixelRatio 1.0 (pumpReplyPanes' default)
// unless a test says otherwise. The test font lays 14/1.4 text at 20px per
// line.
import 'dart:convert';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/facet.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/theme/coves_palette.dart';
import 'package:coves_flutter/widgets/composer/facet_editing_controller.dart';
import 'package:coves_flutter/widgets/media/native_image_embed.dart';
import 'package:coves_flutter/widgets/rich_text_renderer.dart';
import 'package:coves_flutter/widgets/user_avatar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart' show when;

import '../../test_helpers/comment_removal_fixtures.dart';
import '../../widgets/composer/facet_fixture_helpers.dart';
import 'reply_context_text_helpers.dart';
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';
import 'reply_screen_test_harness.dart';

void main() {
  group('"N earlier" control', () {
    testWidgets(
      'switching accounts drops open earlier rows but keeps the draft',
      (tester) async {
        final harness = await pumpReplyPanes(
          tester,
          comment: _shortParent(),
          ancestors: previewAncestorChain(3),
        );
        await tester.enterText(find.byType(TextField), 'Keep this draft');
        await tester.pump();
        await tapEarlier(tester, '3 earlier');
        final row = replyAncestorRow(previewCommentUri('a3'));
        expect(row, findsOneWidget);
        when(harness.mockAuthProvider.isAuthenticated).thenReturn(true);
        when(harness.mockAuthProvider.did).thenReturn('did:plc:newaccount');
        harness.notifyAuthListeners();
        await tester.pumpAndSettle();
        expect(row, findsNothing);
        expect(replyEarlierToggle, findsNothing);
        expect(find.text('Keep this draft'), findsOneWidget);
      },
    );

    testWidgets('the parent author row ends with "3 earlier" for 3 '
        'ancestors; with none there is no control', (tester) async {
      final cases = <(String, List<ThreadViewComment>, bool)>[
        ('3 ancestors', previewAncestorChain(3), true),
        ('no ancestors', const [], false),
      ];
      for (final (label, ancestors, shown) in cases) {
        await pumpReplyPanes(
          tester,
          comment: _shortParent(),
          ancestors: ancestors,
        );

        expect(
          find.descendant(
            of: replyParentAuthorRow,
            matching: find.text('3 earlier'),
          ),
          shown ? findsOneWidget : findsNothing,
          reason: '$label: "3 earlier" in the author row',
        );
        expect(
          find.descendant(
            of: replyParentAuthorRow,
            matching: replyEarlierToggle,
          ),
          shown ? findsOneWidget : findsNothing,
          reason: '$label: the control',
        );
        expect(
          find.textContaining('earlier'),
          shown ? findsOneWidget : findsNothing,
          reason: '$label: no other "earlier" text',
        );
      }
    });

    testWidgets(
      'large text keeps the target and two-digit count on a narrow screen',
      (tester) async {
        await pumpReplyPanes(
          tester,
          comment: _shortParent(),
          ancestors: previewAncestorChain(15),
          size: const Size(320, 568),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('15 earlier'), findsOneWidget);
        expect(
          tester.getRect(replyEarlierToggle).right,
          lessThanOrEqualTo(320),
        );
      },
    );

    testWidgets('with a 200-character name, "3 earlier" and the time stay '
        'whole inside the row and the name ellipsizes', (tester) async {
      final longName = 'Long name ' * 20;
      await pumpReplyPanes(
        tester,
        comment: ThreadViewComment(
          comment: previewCommentView(
            id: 'longname',
            body: 'Short parent.',
            handle: 'longname.commenter.test',
            displayName: longName,
          ),
        ),
        ancestors: previewAncestorChain(3),
      );

      final row = rectOf(tester, replyParentAuthorRow, 'the author row');
      final earlier = _expectWholeInside(
        tester,
        find.descendant(
          of: replyParentAuthorRow,
          matching: find.text('3 earlier'),
        ),
        row,
        '"3 earlier"',
      );
      final time = _expectWholeInside(
        tester,
        find.descendant(of: replyParentAuthorRow, matching: find.text('· 5h')),
        row,
        'the time',
      );

      final nameText = find.descendant(
        of: replyParentAuthorRow,
        matching: find.text(longName),
      );
      expect(nameText, findsOneWidget, reason: 'the name');
      final name = tester.renderObject<RenderParagraph>(
        find.descendant(of: nameText, matching: find.byType(RichText)),
      );
      expect(name.overflow, TextOverflow.ellipsis, reason: 'name ellipsis');
      expect(name.didExceedMaxLines, isTrue, reason: 'the name is cut');
      expect(
        tester.getRect(nameText).right,
        lessThanOrEqualTo(time.left + 0.5),
        reason: 'the name ends before the time',
      );
      expect(
        earlier.left,
        greaterThanOrEqualTo(time.right - 0.5),
        reason: '"3 earlier" ends the row, after the time',
      );
    });

    testWidgets('with ancestors, Peek shows the handle even when the parent '
        'fits', (tester) async {
      await pumpReplyPanes(tester, comment: _shortParent());
      expect(
        replyPaneHandle,
        findsNothing,
        reason: 'precondition: the parent alone fits, no handle',
      );

      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: previewAncestorChain(3),
      );
      expect(
        replyPaneHandle,
        findsOneWidget,
        reason: 'the earlier comments are left out of Peek',
      );
      expect(paneState(tester), 'Peek');
    });
  });

  group('expanding the earlier comments', () {
    testWidgets('from Peek, "3 earlier" enters Split with the rows root '
        'first above the parent, the nearest inside the pane and the ring '
        'on the parent; a second tap collapses them and stays in Split', (
      tester,
    ) async {
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: previewAncestorChain(3),
      );
      expect(replyParentAvatarRing, findsNothing, reason: 'Peek: no ring');
      for (final id in ['a1', 'a2', 'a3']) {
        expect(
          replyAncestorRow(previewCommentUri(id)),
          findsNothing,
          reason: 'Peek: no row $id',
        );
      }

      await tapEarlier(tester, '3 earlier');

      expect(paneState(tester), 'Split', reason: '"3 earlier" enters Split');
      final tops = [
        for (final id in ['a1', 'a2', 'a3'])
          rectOf(
            tester,
            replyAncestorRow(previewCommentUri(id)),
            'row $id',
          ).top,
        rectOf(tester, replyParentAuthorRow, 'the parent author row').top,
      ];
      expect(
        [for (var i = 1; i < tops.length; i++) tops[i] > tops[i - 1]],
        [true, true, true],
        reason: 'a1, a2, a3, then the parent, top to bottom: $tops',
      );
      _expectInsidePane(tester, previewCommentUri('a3'), 'the nearest row');
      _expectParentRing(tester, 'expanded');

      await tapEarlier(tester, '3 earlier');

      expect(paneState(tester), 'Split', reason: 'collapsing stays in Split');
      for (final id in ['a1', 'a2', 'a3']) {
        expect(
          replyAncestorRow(previewCommentUri(id)),
          findsNothing,
          reason: 'collapsed: no row $id',
        );
      }
      expect(replyParentAvatarRing, findsNothing, reason: 'collapsed: no ring');
    });

    testWidgets('on a small screen with the keyboard open, the nearest of 5 '
        'ancestors is scrolled into the pane', (tester) async {
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: previewAncestorChain(5),
        size: const Size(320, 568),
        inset: 244,
      );

      await tapEarlier(tester, '5 earlier');

      expect(paneState(tester), 'Split');
      final pane = rectOf(tester, replyContextPane, 'the context pane');
      // 175 available after the header, handle, toolbar and keyboard.
      expect(pane.height, closeTo(75.0, 0.5), reason: 'the Split pane');
      final viewport = tester.getRect(
        find
            .descendant(of: replyContextPane, matching: find.byType(Scrollable))
            .first,
      );
      final position = contextScrollPosition(tester);
      final nearest = rectOf(
        tester,
        replyAncestorRow(previewCommentUri('a5')),
        'the nearest row',
      );
      expect(
        nearest.bottom - viewport.top + position.pixels,
        greaterThan(viewport.height),
        reason:
            'precondition: at scroll offset 0 the nearest row would end '
            'below the pane',
      );
      _expectInsidePane(tester, previewCommentUri('a5'), 'the nearest row');
    });
  });

  group('collapsed rows', () {
    testWidgets('show the avatar, the display name or @handle, and the '
        'start of the text on one line cut with an ellipsis, with no '
        'timestamp', (tester) async {
      final cases = <(String, String?, String)>[
        ('r1', 'Ada Lovelace', 'Ada Lovelace'),
        ('r2', null, '@r2.commenter.test'),
        ('r3', '   ', '@r3.commenter.test'),
      ];
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: [
          for (final (id, displayName, _) in cases)
            ThreadViewComment(
              comment: previewCommentView(
                id: id,
                body: '$id body: ${previewLongText.substring(0, 200)}',
                handle: '$id.commenter.test',
                displayName: displayName,
              ),
            ),
        ],
      );
      await tapEarlier(tester, '3 earlier');

      for (final (id, _, name) in cases) {
        final row = replyAncestorRow(previewCommentUri(id));
        expect(row, findsOneWidget, reason: '$id: the row');
        expect(
          find.descendant(of: row, matching: find.byType(UserAvatar)),
          findsOneWidget,
          reason: '$id: the avatar',
        );
        expect(
          find.descendant(of: row, matching: find.text(name)),
          findsOneWidget,
          reason: '$id: the name',
        );
        final text = contextParagraph(tester, '$id body: ', within: row);
        expect(_lineCount(text), 1, reason: '$id: one line');
        expect(text.didExceedMaxLines, isTrue, reason: '$id: the text is cut');
        expect(text.overflow, TextOverflow.ellipsis, reason: '$id: ellipsis');
        expect(
          find.descendant(of: row, matching: find.text('· 5h')),
          findsNothing,
          reason: '$id: no timestamp',
        );
      }
    });

    testWidgets('a long name takes at most half the row and the text '
        'follows it', (tester) async {
      final longName = 'Long name ' * 20;
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: [
          ThreadViewComment(
            comment: previewCommentView(
              id: 'longname',
              body: 'longname body: short.',
              handle: 'longname.commenter.test',
              displayName: longName,
            ),
          ),
        ],
      );
      await tapEarlier(tester, '1 earlier');

      final row = replyAncestorRow(previewCommentUri('longname'));
      final rowRect = rectOf(tester, row, 'the row');
      final name = tester.getRect(
        find.descendant(of: row, matching: find.text(longName)),
      );
      expect(
        name.width,
        lessThanOrEqualTo(rowRect.width / 2 + 0.5),
        reason: 'the name within half of ${rowRect.width}',
      );
      final text = tester.getRect(
        contextParagraphFinder('longname body: ', within: row),
      );
      expect(
        text.left,
        greaterThanOrEqualTo(name.right - 0.5),
        reason: 'the text after the name',
      );
    });
  });

  group('expanded rows', () {
    testWidgets('a tap shows the full text, the time and Show less; Show '
        'less collapses the row', (tester) async {
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: previewAncestorChain(3),
      );
      await tapEarlier(tester, '3 earlier');
      final row = replyAncestorRow(previewCommentUri('a3'));
      expect(
        find.descendant(of: row, matching: find.text('Show less')),
        findsNothing,
        reason: 'precondition: collapsed',
      );

      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: row, matching: find.byType(RichTextRenderer)),
        findsOneWidget,
        reason: 'the full text renderer',
      );
      final text = contextParagraph(tester, 'Ancestor 3 body: ', within: row);
      expect(_lineCount(text), greaterThan(1), reason: 'more than one line');
      expect(text.didExceedMaxLines, isFalse, reason: 'the text is whole');
      expect(
        find.descendant(of: row, matching: find.text('· 5h')),
        findsOneWidget,
        reason: 'the time',
      );
      final showLess = find.descendant(
        of: row,
        matching: find.text('Show less'),
      );
      expect(showLess, findsOneWidget, reason: 'Show less');

      await tester.ensureVisible(showLess);
      await tester.pumpAndSettle();
      await tester.tap(showLess);
      await tester.pumpAndSettle();

      expect(row, findsOneWidget, reason: 'the row stays');
      expect(
        find.descendant(of: row, matching: find.text('Show less')),
        findsNothing,
        reason: 'collapsed: no Show less',
      );
      expect(
        find.descendant(of: row, matching: find.text('· 5h')),
        findsNothing,
        reason: 'collapsed: no time',
      );
      expect(
        _lineCount(contextParagraph(tester, 'Ancestor 3 body: ', within: row)),
        1,
        reason: 'collapsed: one line',
      );
    });

    testWidgets('expanding a row cut by the pane top grows it upward: the '
        'parent author row stays put', (tester) async {
      await pumpReplyPanes(
        tester,
        comment: previewLongComment(),
        ancestors: previewAncestorChain(3),
      );
      await tapEarlier(tester, '3 earlier');
      expect(paneState(tester), 'Split');

      final row = replyAncestorRow(previewCommentUri('a2'));
      final viewport = tester.getRect(
        find
            .descendant(of: replyContextPane, matching: find.byType(Scrollable))
            .first,
      );
      final position = contextScrollPosition(tester);
      final unscrolled = rectOf(tester, row, 'row a2');
      position.jumpTo(
        position.pixels + unscrolled.top - viewport.top + unscrolled.height / 2,
      );
      await tester.pump();

      final before = rectOf(tester, row, 'row a2');
      final parentBefore = rectOf(
        tester,
        replyParentAuthorRow,
        'the parent author row',
      );
      expect(
        before.top < viewport.top && viewport.top < before.bottom,
        isTrue,
        reason: 'precondition: row a2 $before straddles the pane top $viewport',
      );
      expect(
        parentBefore.top >= viewport.top &&
            parentBefore.bottom <= viewport.bottom,
        isTrue,
        reason:
            'precondition: the parent author row $parentBefore is inside '
            'the pane $viewport',
      );

      await tester.tapAt(
        Offset(before.center.dx, (viewport.top + before.bottom) / 2),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: row, matching: find.text('Show less')),
        findsOneWidget,
        reason: 'the row expanded',
      );
      final after = rectOf(tester, row, 'row a2');
      expect(
        after.height,
        greaterThanOrEqualTo(before.height + 40),
        reason: 'the row grew from ${before.height}',
      );
      expect(
        rectOf(tester, replyParentAuthorRow, 'the parent author row').top,
        closeTo(parentBefore.top, 1),
        reason: 'the parent author row stays at the same screen y',
      );
    });

    testWidgets('an expanded row renders its images as CommentCard does; '
        'collapsed rows show none, and an image-only row shows "1 image"', (
      tester,
    ) async {
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: [_imageOnlyAncestor(), _placedImageAncestor()],
      );
      await tapEarlier(tester, '2 earlier');

      expect(
        find.descendant(
          of: replyAncestorRow(previewCommentUri('imageonly')),
          matching: find.text('1 image'),
        ),
        findsOneWidget,
        reason: 'the image-only row shows its media label',
      );
      expect(
        find.descendant(
          of: replyContextPane,
          matching: find.byType(NativeImageGallery),
        ),
        findsNothing,
        reason: 'collapsed: no gallery',
      );
      expect(
        _placedImageKeys(replyContextPane),
        isEmpty,
        reason: 'collapsed: no placed images',
      );

      final row = replyAncestorRow(previewCommentUri('placed'));
      expect(row, findsOneWidget, reason: 'the placed-image row');
      await tester.tap(row);
      await tester.pumpAndSettle();

      final gallery = find.descendant(
        of: row,
        matching: find.byType(NativeImageGallery),
      );
      expect(gallery, findsOneWidget, reason: 'expanded: the gallery');
      expect(
        find.descendant(
          of: gallery,
          matching: find.byKey(const Key('comment-images-embed')),
        ),
        findsOneWidget,
        reason: 'expanded: the comment gallery',
      );
      expect(
        tester
            .widget<NativeImageGallery>(gallery)
            .images
            .map((image) => image.thumb)
            .toList(),
        ['https://cdn.test/t1.jpg'],
        reason: 'the gallery holds only the unplaced image',
      );
      expect(_placedImageKeys(row), [
        'rich-text-image-1',
      ], reason: 'the placed image in the body');
    });
  });

  group('earlier comments in Read', () {
    testWidgets('"3 earlier" toggles the rows in place in Read; the strip '
        'restores Split with them, Peek hides them and Split and Read show '
        'them again', (tester) async {
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: previewAncestorChain(3),
        inset: 300,
      );
      expect(
        semanticsWithCustomAction(collapseContextAction),
        findsNothing,
        reason: 'before: not Split, the screen opens in Peek',
      );
      await hideReplyKeyboard(tester);
      _expectRead(tester, 'Hide keyboard from Peek');

      await tapEarlier(tester, '3 earlier');

      _expectRows(tester, shown: true, when: 'expanded in Read');
      _expectParentRing(tester, 'expanded in Read');
      _expectRead(tester, 'expanded in Read');

      await tapEarlier(tester, '3 earlier');

      _expectRows(tester, shown: false, when: 'collapsed in Read');
      expect(
        replyParentAvatarRing,
        findsNothing,
        reason: 'collapsed in Read: no ring',
      );
      _expectRead(tester, 'collapsed in Read');

      await tapEarlier(tester, '3 earlier');
      _expectRows(tester, shown: true, when: 'expanded again in Read');

      await tester.tap(replyDraftStrip);
      await tester.pump();
      await stepKeyboardInset(tester, 300);
      await tester.pumpAndSettle();

      expect(replyDraftStrip, findsNothing, reason: 'the strip leaves Read');
      expect(paneState(tester), 'Split', reason: 'the strip restores Split');
      _expectRows(tester, shown: true, when: 'Split from the strip');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();

      expect(paneState(tester), 'Peek', reason: 'the handle enters Peek');
      _expectRows(tester, shown: false, when: 'Peek');
      expect(replyParentAvatarRing, findsNothing, reason: 'Peek: no ring');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();

      expect(paneState(tester), 'Split', reason: 'the handle enters Split');
      _expectRows(tester, shown: true, when: 'Split again');

      await hideReplyKeyboard(tester);

      expect(replyDraftStrip, findsOneWidget, reason: 'Read again');
      _expectRows(tester, shown: true, when: 'Read again');
    });
  });

  group('selecting earlier comments', () {
    testWidgets('a word of an expanded ancestor quotes into the reply', (
      tester,
    ) async {
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: previewAncestorChain(3),
      );
      final controller = fieldController(tester);
      edit(controller, 'helloworld', 5);
      await tester.pumpAndSettle();
      await tapEarlier(tester, '3 earlier');
      await tester.tap(replyAncestorRow(previewCommentUri('a3')));
      await tester.pumpAndSettle();
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

      await longPressContextWord(tester, 'Ancestor 3 body: ', 'tide');
      expect(contextSelectedText(tester, 'Ancestor 3 body: '), 'tide');
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      await tapContextToolbar(tester, 'Quote in reply');

      expect(controller.text, 'hello\ntide\n\nworld');
      expect(controller.blockRanges, const [
        BlockRange(BlockFormat.blockquote, 6, 10),
      ]);
    });

    testWidgets('Select all + Copy takes only the expanded ancestor text and '
        'the parent text', (tester) async {
      final chain = previewAncestorChain(8);
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: [
          ...chain.take(5),
          ThreadViewComment(comment: _deletedNoAuthor()),
          ...chain.skip(6),
        ],
      );
      final copied = captureClipboard(tester);
      await tapEarlier(tester, '8 earlier');
      final expanded = replyAncestorRow(previewCommentUri('a8'));
      await tester.tap(expanded);
      await tester.pumpAndSettle();
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

      // Everything Copy must leave out is on screen, so its absence from
      // the clipboard means the selection excluded it.
      expect(
        find.text('Show 3 more'),
        findsOneWidget,
        reason: 'the cap holds: "Show 3 more"',
      );
      expect(
        find.descendant(
          of: replyEarlierToggle,
          matching: find.text('8 earlier'),
        ),
        findsOneWidget,
        reason: '"8 earlier"',
      );
      for (final (id, name) in [
        ('a4', 'Commenter 4'),
        ('a5', 'Commenter 5'),
        ('a7', 'Commenter 7'),
        ('a8', 'Commenter 8'),
      ]) {
        expect(
          find.descendant(
            of: replyAncestorRow(previewCommentUri(id)),
            matching: find.text(name),
          ),
          findsOneWidget,
          reason: 'row $id shows "$name"',
        );
      }
      for (final id in ['a4', 'a5', 'a7']) {
        expect(
          contextParagraphFinder(
            'Ancestor ${id.substring(1)} body: ',
            within: replyAncestorRow(previewCommentUri(id)),
          ),
          findsOneWidget,
          reason: 'collapsed row $id shows its text',
        );
      }
      expect(
        find.descendant(
          of: replyAncestorRow(previewCommentUri('gone')),
          matching: find.text('[Deleted by user]'),
        ),
        findsOneWidget,
        reason: 'the tombstone row',
      );
      for (final text in ['· 5h', 'Show less']) {
        expect(
          find.descendant(of: expanded, matching: find.text(text)),
          findsOneWidget,
          reason: 'the expanded row shows "$text"',
        );
      }

      await longPressContextWord(tester, 'Ancestor 8 body: ', 'tide');
      await tapContextToolbar(tester, 'Select all');
      await tapContextToolbar(tester, 'Copy');

      const expected =
          'Ancestor 8 body: It goes on about the tide pools for a while. '
          'It goes on about the tide pools for a while. '
          'It goes on about the tide pools for a while. '
          'It goes on about the tide pools for a while. '
          'It goes on about the tide pools for a while.\n'
          'Short parent.';
      expect(copied, [expected]);
    });

    testWidgets('a spoiler in an expanded ancestor: concealed, Quote in reply '
        'leaves it out; revealed, Copy keeps it', (tester) async {
      final cases =
          <
            ({
              String row,
              bool reveal,
              String action,
              void Function(String editor, List<String> copied) check,
            })
          >[
            (
              row: 'concealed',
              reveal: false,
              action: 'Quote in reply',
              check: (editor, copied) {
                expect(editor, contains('Nobody guessed\nwas the sled'));
                expect(editor, isNot(contains('Rosebud')));
                expect(editor, isNot(contains('x')));
              },
            ),
            (
              row: 'revealed',
              reveal: true,
              action: 'Copy',
              check: (editor, copied) {
                expect(copied, [
                  'Nobody guessed\nRosebud\nwas the sled\nShort parent.',
                ]);
              },
            ),
          ];
      for (final fixture in cases) {
        await pumpReplyPanes(
          tester,
          comment: _shortParent(),
          ancestors: [previewSpoilerComment()],
        );
        final copied = captureClipboard(tester);
        await tapEarlier(tester, '1 earlier');
        final row = replyAncestorRow(previewCommentUri('spoiler'));
        // The name, clear of any spoiler in the row's text.
        await tester.tap(
          find.descendant(
            of: row,
            matching: find.text('@spoiler.commenter.test'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
        expect(
          find.descendant(of: row, matching: find.text('Show less')),
          findsOneWidget,
          reason: '${fixture.row}: the row expanded',
        );
        if (fixture.reveal) {
          await tester.tapAt(
            contextWordRect(tester, 'Nobody guessed', 'xxxxxxx').center,
          );
          await tester.pumpAndSettle();
          await tester.pump(
            kDoubleTapTimeout + const Duration(milliseconds: 1),
          );
          expect(
            contextParagraph(
              tester,
              'Nobody guessed',
            ).text.toPlainText(includeSemanticsLabels: false),
            'Nobody guessed\nRosebud\nwas the sled',
            reason: '${fixture.row}: the spoiler is revealed',
          );
        }

        await longPressContextWord(tester, 'Nobody guessed', 'Nobody');
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
        await tapContextToolbar(tester, 'Select all');
        await tapContextToolbar(tester, fixture.action);

        fixture.check(fieldController(tester).text, copied);
      }
    });

    testWidgets('any change to what the earlier comments show clears an '
        'existing context selection', (tester) async {
      // Taps "3 earlier", first asserting the tap reaches the toggle and
      // not a selection toolbar drawn over it.
      Future<void> tapEarlierPastToolbar(String row) async {
        final hit = HitTestResult();
        tester.binding.hitTestInView(
          hit,
          tester.getCenter(replyEarlierToggle),
          tester.view.viewId,
        );
        final toggle = tester.renderObject(replyEarlierToggle);
        expect(
          hit.path.any((entry) => entry.target == toggle),
          isTrue,
          reason: '$row: precondition: the toolbar leaves "3 earlier" tappable',
        );
        await tapEarlier(tester, '3 earlier');
      }

      final cases =
          <
            ({
              String row,
              int ancestors,
              // The parent's text and the word of it to select.
              String parentBody,
              String word,
              Future<void> Function() setUp,
              Future<void> Function() act,
            })
          >[
            (
              row: 'expanding with "3 earlier" in Split',
              ancestors: 3,
              parentBody: 'Short parent.',
              word: 'parent',
              setUp: () async {
                await tapEarlier(tester, '3 earlier');
                await tapEarlier(tester, '3 earlier');
                expect(
                  replyAncestorRow(previewCommentUri('a3')),
                  findsNothing,
                  reason: 'precondition: collapsed',
                );
              },
              act: () =>
                  tapEarlierPastToolbar('expanding with "3 earlier" in Split'),
            ),
            (
              row: 'collapsing with "3 earlier"',
              ancestors: 3,
              // A word on the parent's sixth line: its toolbar stays clear
              // of the author row, where "3 earlier" sits.
              parentBody: 'Short parent.\nTwo\nThree\nFour\nFive\nSix below',
              word: 'below',
              setUp: () => tapEarlier(tester, '3 earlier'),
              act: () => tapEarlierPastToolbar('collapsing with "3 earlier"'),
            ),
            (
              row: 'tapping a collapsed row',
              ancestors: 3,
              parentBody: 'Short parent.',
              word: 'parent',
              setUp: () => tapEarlier(tester, '3 earlier'),
              act: () async {
                await tester.tap(replyAncestorRow(previewCommentUri('a3')));
                await tester.pumpAndSettle();
              },
            ),
            (
              row: '"Show 3 more"',
              ancestors: 8,
              parentBody: 'Short parent.',
              word: 'parent',
              setUp: () => tapEarlier(tester, '8 earlier'),
              act: () async {
                await tester.tap(replyAncestorShowMore);
                await tester.pumpAndSettle();
              },
            ),
            (
              row: '"Show less"',
              ancestors: 3,
              parentBody: 'Short parent.',
              word: 'parent',
              setUp: () async {
                await tapEarlier(tester, '3 earlier');
                await tester.tap(replyAncestorRow(previewCommentUri('a3')));
                await tester.pumpAndSettle();
                await tester.pump(
                  kDoubleTapTimeout + const Duration(milliseconds: 1),
                );
              },
              act: () async {
                await tester.tap(
                  find.descendant(
                    of: replyAncestorRow(previewCommentUri('a3')),
                    matching: find.text('Show less'),
                  ),
                );
                await tester.pumpAndSettle();
              },
            ),
          ];
      for (final fixture in cases) {
        await pumpReplyPanes(
          tester,
          comment: ThreadViewComment(
            comment: previewCommentView(
              id: 'parent',
              body: fixture.parentBody,
              handle: 'parent.commenter.test',
              displayName: 'Parent Person',
            ),
          ),
          ancestors: previewAncestorChain(fixture.ancestors),
        );
        await fixture.setUp();
        expect(
          paneState(tester),
          'Split',
          reason: '${fixture.row}: precondition: Split',
        );
        await longPressContextWord(tester, 'Short parent.', fixture.word);
        expect(
          contextSelectedText(tester, 'Short parent.'),
          fixture.word,
          reason: '${fixture.row}: precondition: "${fixture.word}" selected',
        );
        expect(
          find.text('Copy'),
          findsOneWidget,
          reason: '${fixture.row}: precondition: the toolbar',
        );
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

        await fixture.act();

        expect(
          contextSelectedText(tester, 'Short parent.'),
          '',
          reason: '${fixture.row}: the selection is cleared',
        );
        expect(
          find.text('Copy'),
          findsNothing,
          reason: '${fixture.row}: no toolbar',
        );
      }
    });
  });

  group('review r1: ancestor rows', () {
    testWidgets('collapsing an expanded row cut by the pane top with Show '
        'less keeps the parent author row put, mid-scroll and scrolled to '
        'the bottom', (tester) async {
      final cases =
          <
            (
              String,
              // The parent's lines.
              int,
              double Function(ScrollPosition, Rect row, Rect viewport),
            )
          >[
            // 30 lines: the collapse leaves the offset in range. The row's
            // top 20px above the pane top.
            (
              'mid-scroll',
              30,
              (position, row, viewport) =>
                  position.pixels + row.top - viewport.top + 20,
            ),
            // 12 lines: the collapse takes the bottom offset out of range
            // but above 0, and Show less shows at the bottom.
            (
              'at the bottom',
              12,
              (position, row, viewport) => position.maxScrollExtent,
            ),
          ];
      for (final (label, parentLines, offset) in cases) {
        await pumpReplyPanes(
          tester,
          comment: ThreadViewComment(
            comment: previewCommentView(
              id: 'parent',
              body: [for (var i = 1; i <= parentLines; i++) 'Parent line $i']
                  .join('\n'),
              handle: 'parent.commenter.test',
              displayName: 'Parent Person',
            ),
          ),
          ancestors: previewAncestorChain(8),
        );
        await tapEarlier(tester, '8 earlier');
        await tester.ensureVisible(replyAncestorShowMore);
        await tester.pumpAndSettle();
        await tester.tap(replyAncestorShowMore);
        await tester.pumpAndSettle();
        // Expanding a1 puts enough above a8 that collapsing a8 mid-scroll
        // keeps the corrected offset above 0.
        final root = replyAncestorRow(previewCommentUri('a1'));
        await tester.ensureVisible(root);
        await tester.pumpAndSettle();
        await tester.tap(root);
        await tester.pumpAndSettle();
        final row = replyAncestorRow(previewCommentUri('a8'));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
        final showLess = find.descendant(
          of: row,
          matching: find.text('Show less'),
        );
        expect(showLess, findsOneWidget, reason: '$label: row a8 expanded');

        final viewport = tester.getRect(
          find
              .descendant(
                of: replyContextPane,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final position = contextScrollPosition(tester);
        position.jumpTo(
          offset(position, rectOf(tester, row, 'row a8'), viewport),
        );
        await tester.pump();

        final before = rectOf(tester, row, 'row a8');
        final parentBefore = rectOf(
          tester,
          replyParentAuthorRow,
          'the parent author row',
        );
        final showLessRect = tester.getRect(showLess);
        expect(
          before.top < viewport.top - 0.5 &&
              showLessRect.top >= viewport.top &&
              showLessRect.bottom <= viewport.bottom &&
              parentBefore.top >= viewport.top &&
              parentBefore.bottom <= viewport.bottom,
          isTrue,
          reason:
              '$label: precondition: row a8 $before starts above the pane '
              '$viewport; Show less $showLessRect and the parent author row '
              '$parentBefore are inside it',
        );

        await tester.tap(showLess);
        await tester.pumpAndSettle();

        final after = rectOf(tester, row, 'row a8');
        expect(
          after.height,
          lessThanOrEqualTo(before.height - 100),
          reason: '$label: the row collapsed from ${before.height}',
        );
        expect(
          position.pixels,
          greaterThan(0),
          reason: '$label: precondition: the corrected offset is not clamped',
        );
        expect(
          rectOf(tester, replyParentAuthorRow, 'the parent author row').top,
          closeTo(parentBefore.top, 1),
          reason: '$label: the parent author row stays at the same screen y',
        );
      }
    });

    testWidgets('a collapsed ancestor whose text is only a placed image '
        'marker shows "1 image"', (tester) async {
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: [_markerOnlyAncestor()],
      );
      await tapEarlier(tester, '1 earlier');

      expect(
        find.descendant(
          of: replyAncestorRow(previewCommentUri('markeronly')),
          matching: find.text('1 image'),
        ),
        findsOneWidget,
        reason: 'the marker-only row shows its media label',
      );
    });

    testWidgets('revealed spoilers are kept per ancestor: a reveal survives '
        'collapsing, and another ancestor with a spoiler at the same offsets '
        'stays concealed', (tester) async {
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: [_spoilerAncestor('spoilera'), _spoilerAncestor('spoilerb')],
      );
      await tapEarlier(tester, '2 earlier');
      final rowA = replyAncestorRow(previewCommentUri('spoilera'));
      final rowB = replyAncestorRow(previewCommentUri('spoilerb'));

      // Each row's name, clear of the spoiler in its text.
      Future<void> tapName(Finder row, String handle) async {
        await tester.tap(
          find.descendant(of: row, matching: find.text('@$handle')),
        );
        await tester.pumpAndSettle();
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      }

      String textOf(Finder row) => contextParagraph(
        tester,
        'Nobody guessed',
        within: row,
      ).text.toPlainText(includeSemanticsLabels: false);

      await tapName(rowA, 'spoilera.commenter.test');
      await tapName(rowB, 'spoilerb.commenter.test');
      for (final row in [rowA, rowB]) {
        expect(
          find.descendant(of: row, matching: find.text('Show less')),
          findsOneWidget,
          reason: 'precondition: both rows expanded',
        );
      }

      await tester.tapAt(
        _wordRectIn(tester, rowA, 'Nobody guessed', 'xxxxxxx').center,
      );
      await tester.pumpAndSettle();
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      expect(
        textOf(rowA),
        'Nobody guessed\nRosebud\nwas the sled',
        reason: 'precondition: A is revealed',
      );

      await tester.tap(
        find.descendant(of: rowA, matching: find.text('Show less')),
      );
      await tester.pumpAndSettle();
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      await tapName(rowA, 'spoilera.commenter.test');

      expect(
        textOf(rowA),
        'Nobody guessed\nRosebud\nwas the sled',
        reason: 'A stays revealed after collapsing and expanding again',
      );
      expect(
        textOf(rowB),
        'Nobody guessed\nxxxxxxx\nwas the sled',
        reason: 'B, its spoiler at the same offsets, stays concealed',
      );
    });

    testWidgets('an expanded row and "Show 3 more" survive Split, Peek, '
        'Split and Read', (tester) async {
      await pumpReplyPanes(
        tester,
        comment: _shortParent(),
        ancestors: previewAncestorChain(8),
        inset: 300,
      );
      await tapEarlier(tester, '8 earlier');
      await tester.ensureVisible(replyAncestorShowMore);
      await tester.pumpAndSettle();
      await tester.tap(replyAncestorShowMore);
      await tester.pumpAndSettle();
      final row = replyAncestorRow(previewCommentUri('a8'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();

      void expectKept(String when) {
        expect(
          replyAncestorRow(previewCommentUri('a1')),
          findsOneWidget,
          reason: '$when: all 8 still show, a1 included',
        );
        expect(
          replyAncestorShowMore,
          findsNothing,
          reason: '$when: no "Show 3 more"',
        );
        expect(
          find.descendant(of: row, matching: find.text('Show less')),
          findsOneWidget,
          reason: '$when: row a8 is still expanded',
        );
      }

      expect(paneState(tester), 'Split', reason: 'precondition: Split');
      expectKept('Split');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Peek', reason: 'the handle enters Peek');
      expect(row, findsNothing, reason: 'Peek: no rows');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split', reason: 'the handle enters Split');
      expectKept('Split again');

      await hideReplyKeyboard(tester);
      expect(replyDraftStrip, findsOneWidget, reason: 'Read');
      expectKept('Read');
    });
  });

  testWidgets('with 8 ancestors the 5 nearest show below "Show 3 more", '
      'which shows all 8 root first', (tester) async {
    await pumpReplyPanes(
      tester,
      comment: _shortParent(),
      ancestors: previewAncestorChain(8),
    );
    await tapEarlier(tester, '8 earlier');

    for (final id in ['a1', 'a2', 'a3']) {
      expect(
        replyAncestorRow(previewCommentUri(id)),
        findsNothing,
        reason: 'capped: no row $id',
      );
    }
    for (final id in ['a4', 'a5', 'a6', 'a7', 'a8']) {
      expect(
        replyAncestorRow(previewCommentUri(id)),
        findsOneWidget,
        reason: 'capped: row $id',
      );
    }
    expect(
      find.descendant(
        of: replyAncestorShowMore,
        matching: find.text('Show 3 more'),
      ),
      findsOneWidget,
      reason: '"Show 3 more"',
    );
    expect(
      rectOf(tester, replyAncestorShowMore, 'Show 3 more').bottom,
      lessThanOrEqualTo(
        rectOf(
              tester,
              replyAncestorRow(previewCommentUri('a4')),
              'row a4',
            ).top +
            0.5,
      ),
      reason: '"Show 3 more" above the rows',
    );

    await tester.ensureVisible(replyAncestorShowMore);
    await tester.pumpAndSettle();
    await tester.tap(replyAncestorShowMore);
    await tester.pumpAndSettle();

    final ids = [for (var n = 1; n <= 8; n++) 'a$n'];
    final tops = [
      for (final id in ids)
        rectOf(tester, replyAncestorRow(previewCommentUri(id)), 'row $id').top,
    ];
    expect(
      [for (var i = 1; i < tops.length; i++) tops[i] > tops[i - 1]],
      List.filled(7, true),
      reason: 'a1 to a8, top to bottom: $tops',
    );
    expect(replyAncestorShowMore, findsNothing, reason: 'no "Show 3 more"');
    expect(find.text('Show 3 more'), findsNothing, reason: 'no "Show 3 more"');
  });

  group('review r1: pane alignment', () {
    for (final reading in [false, true]) {
      final mode = reading ? 'Read' : 'Split';
      testWidgets('collapsing in $mode under a parent taller than the pane '
          'puts the parent author row at the pane top', (tester) async {
        await pumpReplyPanes(
          tester,
          comment: previewLongComment(),
          ancestors: previewAncestorChain(5),
          size: const Size(320, 568),
          inset: 244,
        );
        if (reading) {
          await hideReplyKeyboard(tester);
          _expectRead(tester, 'Hide keyboard from Peek');
        }
        await tapEarlier(tester, '5 earlier');
        expect(replyAncestorRow(previewCommentUri('a5')), findsOneWidget);

        final viewport = _contextViewport(tester);
        final position = contextScrollPosition(tester);
        final parentTop = rectOf(
          tester,
          replyParentAuthorRow,
          'the parent author row',
        ).top;
        position.jumpTo(position.pixels + parentTop - viewport.top);
        await tester.pump();
        expect(
          position.pixels,
          greaterThan(150),
          reason: 'precondition: the rows above the parent are scrolled past',
        );
        _expectParentAtPaneTop(tester, 'before collapsing');

        await tapEarlier(tester, '5 earlier');

        expect(
          replyAncestorRow(previewCommentUri('a5')),
          findsNothing,
          reason: 'collapsed',
        );
        if (reading) {
          _expectRead(tester, 'collapsed in Read');
        } else {
          expect(paneState(tester), 'Split', reason: 'collapsing stays');
        }
        _expectParentAtPaneTop(tester, 'after collapsing');
      });
    }

    testWidgets('re-entering Split with the earlier comments shown puts the '
        "parent's top at the pane top", (tester) async {
      await pumpReplyPanes(
        tester,
        comment: previewLongComment(),
        ancestors: previewAncestorChain(5),
        size: const Size(320, 568),
        inset: 244,
      );
      await tapEarlier(tester, '5 earlier');
      _expectInsidePane(tester, previewCommentUri('a5'), 'the nearest row');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Peek', reason: 'the handle enters Peek');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split', reason: 'the handle enters Split');

      expect(
        replyAncestorRow(previewCommentUri('a5')),
        findsOneWidget,
        reason: 'the rows are still expanded',
      );
      _expectParentAtPaneTop(tester, 'Split again');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(tester.getCenter(replyPaneHandle));
      await drag.moveBy(const Offset(0, 60));
      await tester.pumpAndSettle();
      await drag.up();
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split');
      _expectParentAtPaneTop(tester, 'Split after dragging');
    });
  });

  testWidgets('a tombstoned ancestor is one line of removal copy with no '
      'name, and a tap does not expand it', (tester) async {
    final cases = <(String, String)>[
      (targetUri, '[Removed by server admin]'),
      (previewCommentUri('gone'), '[Deleted by user]'),
    ];
    await pumpReplyPanes(
      tester,
      comment: _shortParent(),
      ancestors: [
        ThreadViewComment(comment: serverRemovedTarget()),
        ThreadViewComment(comment: _deletedNoAuthor()),
      ],
    );
    await tapEarlier(tester, '2 earlier');

    for (final (uri, copy) in cases) {
      final row = replyAncestorRow(uri);
      expect(row, findsOneWidget, reason: '$copy: the row');
      expect(_textsIn(row), [copy], reason: '$copy: only the removal copy');
      expect(
        _lineCount(contextParagraph(tester, copy, within: row)),
        1,
        reason: '$copy: one line',
      );

      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: replyContextPane, matching: find.text('Show less')),
        findsNothing,
        reason: '$copy: a tap does not expand it',
      );
      expect(_textsIn(row), [
        copy,
      ], reason: '$copy: still only the removal copy, no time');
    }
  });
}

/// The context pane's scroll viewport.
Rect _contextViewport(WidgetTester tester) => tester.getRect(
  find
      .descendant(of: replyContextPane, matching: find.byType(Scrollable))
      .first,
);

/// Asserts the parent author row's top is at the context pane's top.
void _expectParentAtPaneTop(WidgetTester tester, String when) {
  final viewport = _contextViewport(tester);
  final parent = rectOf(tester, replyParentAuthorRow, 'the parent author row');
  expect(
    parent.top,
    closeTo(viewport.top, 1),
    reason: '$when: the parent author row $parent at the pane top $viewport',
  );
}

/// Asserts the screen is in Read: the strip, no handle, the editor
/// unfocused.
void _expectRead(WidgetTester tester, String when) {
  expect(replyDraftStrip, findsOneWidget, reason: '$when: the strip');
  expect(replyPaneHandle, findsNothing, reason: '$when: no handle');
  expect(
    tester
        .widget<EditableText>(find.byType(EditableText, skipOffstage: false))
        .focusNode
        .hasFocus,
    isFalse,
    reason: '$when: the editor is not focused',
  );
}

/// Asserts the rows of [previewAncestorChain] (3) are all shown or all
/// absent.
void _expectRows(
  WidgetTester tester, {
  required bool shown,
  required String when,
}) {
  for (final id in ['a1', 'a2', 'a3']) {
    expect(
      replyAncestorRow(previewCommentUri(id)),
      shown ? findsOneWidget : findsNothing,
      reason: '$when: row $id',
    );
  }
}

/// A parent short enough to fit in Peek.
ThreadViewComment _shortParent() => ThreadViewComment(
  comment: previewCommentView(
    id: 'parent',
    body: 'Short parent.',
    handle: 'parent.commenter.test',
    displayName: 'Parent Person',
  ),
);

/// A comment deleted by its author, as older servers send it: no author.
CommentView _deletedNoAuthor() => CommentView(
  uri: previewCommentUri('gone'),
  cid: 'cid-gone',
  isDeleted: true,
  deletionReason: 'author',
  createdAt: previewCreatedAt,
  indexedAt: previewCreatedAt,
  post: CommentRef(uri: testPostUri, cid: testPostCid),
  stats: const CommentStats(),
);

/// [images] unplaced images, thumbs https://cdn.test/t1.jpg onward.
ImagesPostEmbed _imagesEmbed(int images) => ImagesPostEmbed(
  type: 'social.coves.embed.images#view',
  images: [
    for (var i = 1; i <= images; i++)
      EmbedImage(
        thumb: 'https://cdn.test/t$i.jpg',
        fullsize: 'https://cdn.test/f$i.jpg',
      ),
  ],
  data: const {},
);

/// An ancestor with one image and no text.
ThreadViewComment _imageOnlyAncestor() => ThreadViewComment(
  comment: previewCommentView(
    id: 'imageonly',
    body: '',
    handle: 'imageonly.commenter.test',
    embed: _imagesEmbed(1),
  ),
);

/// An ancestor with two images: the second (index 1) placed in the body by
/// an image facet over the "image" marker, the first unplaced.
ThreadViewComment _placedImageAncestor() {
  const body = 'Look at this\n\n[image]\n\nNice';
  return ThreadViewComment(
    comment: previewCommentView(
      id: 'placed',
      body: body,
      handle: 'placed.commenter.test',
      embed: _imagesEmbed(2),
      facets: [
        RichTextFacet(
          index: ByteSlice(
            byteStart: utf8.encode('Look at this\n\n').length,
            byteEnd: utf8.encode('Look at this\n\n[image]').length,
          ),
          features: const [ImageFacetFeature(index: 1)],
        ),
      ],
    ),
  );
}

/// The keys of the images placed in a body under [within].
List<String> _placedImageKeys(Finder within) => [
  for (final element
      in find
          .descendant(
            of: within,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget.key is ValueKey<String> &&
                  (widget.key! as ValueKey<String>).value.startsWith(
                    'rich-text-image-',
                  ),
            ),
          )
          .evaluate())
    (element.widget.key! as ValueKey<String>).value,
];

/// The visible texts under [within], leaving out icon glyphs (private-use
/// code points) and empty texts.
List<String> _textsIn(Finder within) => [
  for (final element
      in find
          .descendant(of: within, matching: find.byType(RichText))
          .evaluate())
    (element.widget as RichText).text.toPlainText(
      includeSemanticsLabels: false,
    ),
].where((text) => text.isNotEmpty && !_isGlyph(text)).toList();

/// The number of laid-out lines of [paragraph]'s visible text.
int _lineCount(RenderParagraph paragraph) {
  final plain = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: plain.length),
  );
  return {for (final box in boxes) box.top.round()}.length;
}

bool _isGlyph(String text) =>
    text.runes.every((rune) => rune >= 0xE000 && rune <= 0xF8FF);

/// Asserts [finder]'s one paragraph is laid out whole (not cut, its full
/// width) inside [row], and returns its rect.
Rect _expectWholeInside(
  WidgetTester tester,
  Finder finder,
  Rect row,
  String what,
) {
  expect(finder, findsOneWidget, reason: what);
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: finder, matching: find.byType(RichText)),
  );
  expect(paragraph.didExceedMaxLines, isFalse, reason: '$what is not cut');
  expect(
    paragraph.size.width,
    greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5),
    reason: '$what has its full width',
  );
  final rect = tester.getRect(finder);
  expect(rect.left, greaterThanOrEqualTo(row.left - 0.5), reason: what);
  expect(rect.right, lessThanOrEqualTo(row.right + 0.5), reason: what);
  expect(rect.top, greaterThanOrEqualTo(row.top - 0.5), reason: what);
  expect(rect.bottom, lessThanOrEqualTo(row.bottom + 0.5), reason: what);
  return rect;
}

/// Asserts the ancestor row for [uri] lies fully inside the context pane.
void _expectInsidePane(WidgetTester tester, String uri, String what) {
  final pane = rectOf(tester, replyContextPane, 'the context pane');
  final row = rectOf(tester, replyAncestorRow(uri), what);
  expect(
    row.top >= pane.top - 0.5 && row.bottom <= pane.bottom + 0.5,
    isTrue,
    reason: '$what $row inside the pane $pane',
  );
}

/// Asserts the accent ring around the parent's avatar.
void _expectParentRing(WidgetTester tester, String when) {
  expect(replyParentAvatarRing, findsOneWidget, reason: '$when: the ring');
  expect(
    find.descendant(of: replyParentAuthorRow, matching: replyParentAvatarRing),
    findsOneWidget,
    reason: '$when: the ring is on the parent author row',
  );
  expect(
    find.descendant(
      of: replyParentAvatarRing,
      matching: find.byType(UserAvatar),
    ),
    findsOneWidget,
    reason: '$when: the ring is around the parent avatar',
  );
  final decoration = switch (tester.widget(replyParentAvatarRing)) {
    Container(:final decoration) => decoration,
    DecoratedBox(:final decoration) => decoration,
    final widget => fail('$when: the ring is a ${widget.runtimeType}'),
  };
  expect(decoration, isA<BoxDecoration>(), reason: '$when: a box');
  final border = (decoration! as BoxDecoration).border;
  expect(border, isA<Border>(), reason: '$when: a border');
  expect(
    (border! as Border).top.color,
    tester.element(replyParentAvatarRing).palette.accent,
    reason: '$when: accent ring',
  );
}

/// An ancestor whose text is only the `[image]` marker of its one image,
/// placed there by an image facet.
ThreadViewComment _markerOnlyAncestor() => ThreadViewComment(
  comment: previewCommentView(
    id: 'markeronly',
    body: '[image]',
    handle: 'markeronly.commenter.test',
    embed: _imagesEmbed(1),
    facets: const [
      RichTextFacet(
        index: ByteSlice(byteStart: 0, byteEnd: 7),
        features: [ImageFacetFeature(index: 0)],
      ),
    ],
  ),
);

/// An ancestor with id [id] and [previewSpoilerCommentBody], its "Rosebud"
/// (UTF-8 bytes 15 to 22) a spoiler shown concealed as "xxxxxxx".
ThreadViewComment _spoilerAncestor(String id) => ThreadViewComment(
  comment: previewCommentView(
    id: id,
    body: previewSpoilerCommentBody,
    handle: '$id.commenter.test',
    facets: const [
      RichTextFacet(
        index: ByteSlice(byteStart: 15, byteEnd: 22),
        features: [SpoilerFacetFeature()],
      ),
    ],
  ),
);

/// Global rect covering [word] in the paragraph starting with [prefix]
/// under [within].
Rect _wordRectIn(
  WidgetTester tester,
  Finder within,
  String prefix,
  String word,
) {
  final paragraph = contextParagraph(tester, prefix, within: within);
  final plain = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final start = plain.indexOf(word);
  expect(start, isNonNegative, reason: '"$word" not in "$plain"');
  return paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + word.length),
      )
      .map((box) => box.toRect())
      .reduce((a, b) => a.expandToInclude(b))
      .shift(paragraph.localToGlobal(Offset.zero));
}
