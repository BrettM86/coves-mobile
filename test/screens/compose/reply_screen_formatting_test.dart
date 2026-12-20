import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/theme/coves_palette.dart';
import 'package:coves_flutter/widgets/composer/facet_block_painter.dart';
import 'package:coves_flutter/widgets/composer/facet_editing_controller.dart';
import 'package:coves_flutter/widgets/composer/facet_text_field.dart';
import 'package:coves_flutter/widgets/composer/formatting_toolbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../../test_helpers/fake_image_cache_manager.dart';
import '../../widgets/composer/formatting_toolbar_test_helpers.dart';
import '../../widgets/composer/span_style_helpers.dart';
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';
import 'reply_screen_test_harness.dart';

/// The namespace every Coves facet feature type is under
const _facet = 'social.coves.richtext.facet';

void main() {
  late ReplyScreenHarness harness;

  setUp(() => harness = ReplyScreenHarness());
  tearDown(() => harness.dispose());

  /// Pushes a reply to a comment, recording every submission
  Future<List<(String, List<String>)>> openReply(WidgetTester tester) =>
      harness.openRecordingReply(tester);

  /// The text the field renders, as laid out
  TextSpan fieldSpan(WidgetTester tester) =>
      tester
              .state<EditableTextState>(find.byType(EditableText))
              .renderEditable
              .text!
          as TextSpan;

  /// The editor's focus node, found also while Read hides the editor
  FocusNode editorFocus(WidgetTester tester) => tester
      .widget<EditableText>(find.byType(EditableText, skipOffstage: false))
      .focusNode;

  /// The reply bar's divider between Add image and the formatting row
  final imageDivider = find.byKey(const ValueKey('replyBarImageDivider'));

  /// [finder]'s matches inside the header
  Finder inHeader(Finder finder) =>
      find.descendant(of: find.byType(AppBar), matching: finder);

  /// The laid-out boxes inside the reply screen whose global rect is [rect]
  List<RenderBox> boxesWithRect(WidgetTester tester, Rect rect) => [
    for (final element
        in find
            .descendant(
              of: find.byType(ReplyScreen),
              matching: find.byWidgetPredicate((_) => true),
            )
            .evaluate())
      if (element.renderObject case final RenderBox box
          when box.hasSize &&
              box.attached &&
              (box.localToGlobal(Offset.zero) & box.size) == rect)
        box,
  ];

  /// The colors painted by the boxes inside the reply screen whose global
  /// rect is [rect]
  List<Color> colorsInRect(WidgetTester tester, Rect rect) => [
    for (final box in boxesWithRect(tester, rect))
      if (box case final RenderDecoratedBox decorated
          when decorated.decoration is BoxDecoration)
        (decorated.decoration as BoxDecoration).color ?? Colors.transparent,
  ];

  /// Opens a reply on a 390x844 logical phone at dpr 3 with a 34 logical
  /// home-indicator inset, the editor autofocused
  Future<void> openReplyOnPhone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    tester.view.viewPadding = const FakeViewPadding(bottom: 102);
    addTearDown(tester.view.reset);
    await openReply(tester);
    expect(editorFocus(tester).hasFocus, isTrue, reason: 'autofocused');
  }

  /// Sets the keyboard inset to [physicalBottom] physical pixels.
  Future<void> setKeyboardInset(
    WidgetTester tester,
    double physicalBottom,
  ) async {
    tester.view.viewInsets = FakeViewPadding(bottom: physicalBottom);
    await tester.pump();
  }

  group('ReplyScreen bottom bar', () {
    toolbarTest('focused: the bar holds, from left, Add image, a divider, '
        'the formatting row and Hide keyboard, with no Mention or send '
        'control, over a FacetTextField with autocorrect off and suggestions '
        'on', (tester) async {
      await openReply(tester);
      // pushReply settles past the screen's delayed autofocus
      expect(
        editorFocus(tester).hasFocus,
        isTrue,
        reason: 'the body field is focused on open',
      );

      expect(button('Mention user'), findsNothing);
      expect(find.byType(FormattingToolbar), findsOneWidget);
      for (final label in ['Add image', 'Bold', 'Hide keyboard']) {
        expect(button(label), findsOneWidget, reason: label);
      }
      expect(imageDivider, findsOneWidget);
      expect(tester.getSize(button('Add image')), const Size(48, 48));
      expect(tester.getSize(button('Hide keyboard')), const Size(48, 48));

      final order = [
        ('Add image', tester.getCenter(button('Add image')).dx),
        ('the divider', tester.getCenter(imageDivider).dx),
        ('Bold', tester.getCenter(button('Bold')).dx),
        ('Hide keyboard', tester.getCenter(button('Hide keyboard')).dx),
      ];
      for (var i = 1; i < order.length; i++) {
        expect(
          order[i].$2,
          greaterThan(order[i - 1].$2),
          reason: '${order[i].$1} right of ${order[i - 1].$1}',
        );
      }

      // The send control and its text live only in the header
      expect(button('Send comment'), findsOneWidget);
      expect(inHeader(button('Send comment')), findsOneWidget);
      expect(find.text('Reply'), findsOneWidget);
      expect(inHeader(find.text('Reply')), findsOneWidget);

      expect(find.byType(FacetTextField), findsOneWidget);
      final field = tester.widget<TextField>(
        find.descendant(
          of: find.byType(FacetTextField),
          matching: find.byType(TextField),
        ),
      );
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isTrue);
    });

    toolbarTest('focused: Add image opens the image source picker', (
      tester,
    ) async {
      await openReply(tester);
      expect(button('Mention user'), findsNothing);
      expect(imageDivider, findsOneWidget);

      await tester.tap(button('Add image'));
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsNothing);
    });

    toolbarTest('at a narrow width the formatting row scrolls while Add '
        'image, its divider and Hide keyboard stay put', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await openReply(tester);

      expect(imageDivider, findsOneWidget);
      final pinned = {
        'Add image': button('Add image'),
        'the divider': imageDivider,
        'Hide keyboard': button('Hide keyboard'),
      };
      final before = {
        for (final MapEntry(:key, :value) in pinned.entries)
          key: tester.getRect(value),
      };
      final codeBlockBefore = tester.getRect(button('Code block'));

      await tester.drag(button('Bold'), const Offset(-1000, 0));
      await tester.pumpAndSettle();

      expect(
        tester.getRect(button('Code block')).left,
        lessThan(codeBlockBefore.left),
        reason: 'the formatting row scrolled',
      );
      for (final MapEntry(:key, :value) in pinned.entries) {
        expect(tester.getRect(value), before[key], reason: key);
      }
    });

    toolbarTest('edit mode, focused: Hide keyboard but no Add image, divider '
        'or Save in the bar', (tester) async {
      await harness.pumpBase(tester);
      await harness.pushEdit(
        tester,
        comment: createComment(
          'at://did:plc:testuser/social.coves.community.comment/e1',
        ).comment,
        onSubmit: (content, facets) async {},
      );
      expect(editorFocus(tester).hasFocus, isTrue, reason: 'autofocused');

      expect(find.byType(FormattingToolbar), findsOneWidget);
      expect(button('Hide keyboard'), findsOneWidget);
      expect(button('Save comment'), findsOneWidget);
      expect(inHeader(button('Save comment')), findsOneWidget);
      expect(button('Mention user'), findsNothing);
      expect(button('Add image'), findsNothing);
      expect(imageDivider, findsNothing);
    });

    toolbarTest('Read: after Hide keyboard the draft strip shows, no bar '
        'renders, and the header Reply pill still submits', (tester) async {
      final submissions = await openReply(tester);
      await tester.enterText(find.byType(EditableText), 'Sent unfocused');
      await tester.pump();
      expect(button('Bold'), findsOneWidget, reason: 'toolbar while focused');

      await tapButton(tester, 'Hide keyboard');
      await tester.pumpAndSettle();

      expect(replyDraftStrip, findsOneWidget, reason: 'the screen is in Read');
      expect(find.byType(FormattingToolbar), findsNothing);
      expect(button('Bold'), findsNothing);
      expect(button('Add image'), findsNothing);
      expect(imageDivider, findsNothing);
      expect(button('Hide keyboard'), findsNothing);
      expect(button('Mention user'), findsNothing);

      await tester.tap(inHeader(find.text('Reply')));
      await tester.pumpAndSettle();
      expect(submissions, hasLength(1));
      expect(submissions.single.$1, 'Sent unfocused');
      expect(submissions.single.$2, isEmpty);
    });

    toolbarTest('each bar control does its job with no coming-soon banner, '
        'and the closed screen leaves no timer behind', (tester) async {
      await openReply(tester);
      expect(button('Mention user'), findsNothing);

      final editable = find.byType(EditableText);
      final controller =
          tester.widget<EditableText>(editable).controller
              as FacetEditingController;
      await tester.enterText(editable, 'hello');
      await focusField(
        tester,
        const TextSelection(baseOffset: 0, extentOffset: 5),
      );

      /// No banner right after a tap, nor once the old banner's two
      /// seconds have passed.
      Future<void> expectNoComingSoon(String after) async {
        expect(find.textContaining('coming soon'), findsNothing, reason: after);
        await tester.pump(const Duration(seconds: 3));
        expect(
          find.textContaining('coming soon'),
          findsNothing,
          reason: '3s after $after',
        );
      }

      Future<void> tapBar(String label) async {
        await tester.ensureVisible(button(label));
        await tester.pumpAndSettle();
        await tapButton(tester, label);
      }

      // Add image: the source picker opens
      await tapBar('Add image');
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsOneWidget);
      await expectNoComingSoon('Add image');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsNothing);
      await focusField(
        tester,
        const TextSelection(baseOffset: 0, extentOffset: 5),
      );

      // Each inline format applies over 'hello', then comes off again
      const inline = [
        ('Bold', InlineFormat.bold),
        ('Italic', InlineFormat.italic),
        ('Strikethrough', InlineFormat.strikethrough),
        ('Spoiler', InlineFormat.spoiler),
        ('Code', InlineFormat.code),
      ];
      for (final (label, format) in inline) {
        await tapBar(label);
        expect(
          controller.activeInlineFormats(),
          contains(format),
          reason: label,
        );
        await expectNoComingSoon(label);
        await tapBar(label);
        expect(
          controller.activeInlineFormats(),
          isNot(contains(format)),
          reason: '$label off',
        );
      }

      // Each block format applies to the line, then comes off again
      const blocks = [
        ('Quote', BlockFormat.blockquote),
        ('Code block', BlockFormat.codeBlock),
      ];
      for (final (label, format) in blocks) {
        await tapBar(label);
        expect(controller.blockRanges, [
          BlockRange(format, 0, 5),
        ], reason: label);
        await expectNoComingSoon(label);
        await tapBar(label);
        expect(controller.blockRanges, isEmpty, reason: '$label off');
      }

      // Heading opens its strip, and a second tap closes it
      await tapBar('Heading');
      await tester.pumpAndSettle();
      expect(button('Heading 1'), findsOneWidget, reason: 'strip open');
      await expectNoComingSoon('Heading');
      await tapBar('Heading');
      await tester.pumpAndSettle();
      expect(button('Heading 1'), findsNothing, reason: 'strip closed');

      // Hide keyboard: the editor unfocuses and the reply enters Read
      await tapBar('Hide keyboard');
      await tester.pumpAndSettle();
      expect(editorFocus(tester).hasFocus, isFalse, reason: 'Hide keyboard');
      expect(replyDraftStrip, findsOneWidget, reason: 'Read');
      await expectNoComingSoon('Hide keyboard');

      // Closing the screen must leave no timer pending: the test framework
      // fails the test on one
      await tester.pumpWidget(const SizedBox());
    });

    toolbarTest('the bar sits on the keyboard as its inset changes, and the '
        'safe area returns once the keyboard closes into Read', (tester) async {
      await openReplyOnPhone(tester);
      // Before any inset change the 34 logical safe area already fills the
      // bottom of the screen under the focused bar, in the bar's color
      const safeArea = Rect.fromLTWH(0, 810, 390, 34);
      expect(
        boxesWithRect(tester, safeArea),
        isNotEmpty,
        reason: 'the safe area is read when the screen opens',
      );
      final surface = tester.element(find.byType(ReplyScreen)).palette.surface;
      expect(colorsInRect(tester, safeArea), [surface]);
      Future<void> setInset(double physical) =>
          setKeyboardInset(tester, physical);

      // 300 logical keyboard: the safe area (max(0, 34 - 300)) is 0
      await setInset(900);
      expect(tester.getRect(button('Hide keyboard')).bottom, 544);

      // 150 logical keyboard
      await setInset(450);
      expect(tester.getRect(button('Hide keyboard')).bottom, 694);

      // The keyboard closes: the editor unfocuses and the reply enters Read
      await setInset(0);
      expect(editorFocus(tester).hasFocus, isFalse, reason: 'keyboard closed');
      expect(replyDraftStrip, findsOneWidget, reason: 'Read');
      expect(button('Hide keyboard'), findsNothing);
      expect(find.byType(FormattingToolbar), findsNothing);
      // The 34 logical safe area fills the bottom of the screen again
      expect(
        boxesWithRect(tester, const Rect.fromLTWH(0, 810, 390, 34)),
        isNotEmpty,
        reason: 'a box fills the bottom 34 logical pixels',
      );
      // With the bar gone the band is not painted in the bar's color
      expect(
        colorsInRect(tester, const Rect.fromLTWH(0, 810, 390, 34)),
        isNot(contains(surface)),
        reason: 'no orphaned bar-colored band under an unfocused editor',
      );
    });

    toolbarTest('the Read content still ends at the keyboard when Hide '
        'keyboard unfocuses the editor before the keyboard has gone', (
      tester,
    ) async {
      await openReplyOnPhone(tester);
      // 300 logical keyboard
      await setKeyboardInset(tester, 900);
      expect(tester.getRect(button('Hide keyboard')).bottom, 544);

      // The editor unfocuses while the keyboard is still up
      await tester.tap(button('Hide keyboard'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(editorFocus(tester).hasFocus, isFalse, reason: 'Hide keyboard');
      expect(find.byType(FormattingToolbar), findsNothing);

      expect(
        rectOf(tester, replyDraftStrip, 'the draft strip').bottom,
        closeTo(544, 0.5),
        reason: 'the draft strip ends at the keyboard top, not under it',
      );
    });
  });

  group('ReplyScreen heading strip', () {
    toolbarTest('the strip lies above Heading, Heading 2 applies with the '
        'editor focused, and the strip closes when the editor pane scrolls '
        'but not when the context pane does', (tester) async {
      // A parent long enough that the Split pane scrolls
      await harness.pumpBase(tester, cacheManager: FakeImageCacheManager());
      await harness.pushReply(
        tester,
        comment: ThreadViewComment(
          comment: previewCommentView(
            id: 'long',
            body: '$previewLongText $previewLongText',
            handle: 'long.commenter.test',
          ),
        ),
      );
      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split', reason: 'setup: Split');
      final editable = find.byType(EditableText);
      final lines = [for (var i = 0; i < 40; i++) 'line $i'].join('\n');
      await tester.enterText(editable, lines);
      await focusField(tester, const TextSelection.collapsed(offset: 2));
      final editor = tester.widget<EditableText>(editable);
      final controller = editor.controller as FacetEditingController;

      await openPicker(tester);

      final headingTop = tester.getRect(button('Heading')).top;
      final rects = [for (final l in pickerLabels) tester.getRect(button(l))];
      for (var i = 0; i < rects.length; i++) {
        final label = pickerLabels[i];
        expect(
          rects[i].center.dy,
          closeTo(rects[0].center.dy, 0.5),
          reason: '$label on the strip line',
        );
        if (i > 0) {
          expect(
            rects[i].center.dx,
            greaterThan(rects[i - 1].center.dx),
            reason: '$label right of ${pickerLabels[i - 1]}',
          );
        }
        expect(
          rects[i].bottom,
          lessThanOrEqualTo(headingTop),
          reason: '$label above the Heading button',
        );
      }

      await pickEntry(tester, 'Heading 2');

      expect(controller.activeHeadingLevel(), 2);
      expect(controller.blockRanges, [
        const BlockRange(BlockFormat.heading, 0, 6, level: 2),
      ]);
      expect(editor.focusNode.hasFocus, isTrue, reason: 'editor focused');

      await openPicker(tester);
      expect(button('Heading 1'), findsOneWidget, reason: 'strip reopened');

      // The context pane scrolls: the strip stays open
      final context = contextScrollPosition(tester);
      await tester.dragFrom(
        rectOf(tester, replyContextPane, 'the context pane').center,
        const Offset(0, -150),
      );
      await tester.pumpAndSettle();
      expect(context.pixels, greaterThan(0), reason: 'context pane scrolled');
      for (final label in pickerLabels) {
        expect(
          button(label),
          findsOneWidget,
          reason: '$label after the context pane scrolled',
        );
      }

      // The editor pane scrolls: the strip closes
      final editorScroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: replyEditorPane,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final before = editorScroll.pixels;
      // Drag on the part of the editor the editor pane shows
      final visibleEditor = tester
          .getRect(editable)
          .intersect(rectOf(tester, replyEditorPane, 'the editor pane'));
      await tester.dragFrom(visibleEditor.center, const Offset(0, -150));
      await tester.pumpAndSettle();

      expect(editorScroll.pixels, isNot(before), reason: 'editor scrolled');
      expect(editor.focusNode.hasFocus, isTrue, reason: 'editor focused');
      for (final label in pickerLabels) {
        expect(button(label), findsNothing, reason: '$label after scrolling');
      }
    });

    toolbarTest('the strip closes when the editor loses focus', (tester) async {
      await openReply(tester);
      final editable = find.byType(EditableText);
      await tester.enterText(editable, 'hello');
      await focusField(tester, const TextSelection.collapsed(offset: 2));
      final editor = tester.widget<EditableText>(editable);
      await openPicker(tester);
      expect(button('Heading 1'), findsOneWidget, reason: 'strip open');

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      expect(editor.focusNode.hasFocus, isFalse, reason: 'editor unfocused');
      for (final label in pickerLabels) {
        expect(button(label), findsNothing, reason: '$label after unfocus');
      }
    });
  });

  group('ReplyScreen formats from the toolbar', () {
    // Each format applied over all of 'hello': the facet it sends
    const rows = [
      (label: 'Bold', facet: '[0,5) [{"\$type":"$_facet#bold"}]'),
      (label: 'Italic', facet: '[0,5) [{"\$type":"$_facet#italic"}]'),
      (
        label: 'Strikethrough',
        facet: '[0,5) [{"\$type":"$_facet#strikethrough"}]',
      ),
      (label: 'Spoiler', facet: '[0,5) [{"\$type":"$_facet#spoiler"}]'),
      (label: 'Code', facet: '[0,5) [{"\$type":"$_facet#code"}]'),
      (label: 'Quote', facet: '[0,5) [{"\$type":"$_facet#blockquote"}]'),
      (
        label: 'Heading 1',
        facet: '[0,5) [{"\$type":"$_facet#heading","level":1}]',
      ),
      (label: 'Code block', facet: '[0,5) [{"\$type":"$_facet#codeBlock"}]'),
    ];

    for (final row in rows) {
      toolbarTest('${row.label} shows in the field and is sent as its facet', (
        tester,
      ) async {
        final submissions = await openReply(tester);
        await tester.enterText(find.byType(EditableText), 'hello');
        await focusField(
          tester,
          const TextSelection(baseOffset: 0, extentOffset: 5),
        );
        final plainStyles = characterStylesOf(fieldSpan(tester), 'hello');

        if (row.label == 'Heading 1') {
          await openPicker(tester);
          await pickEntry(tester, 'Heading 1');
        } else {
          await tapButton(tester, row.label);
        }

        if (row.label == 'Quote') {
          // A quote is drawn by the field's block painter, not as a style
          final painters = tester
              .widgetList<CustomPaint>(
                find.descendant(
                  of: find.byType(FacetTextField),
                  matching: find.byType(CustomPaint),
                ),
              )
              .map((paint) => paint.foregroundPainter)
              .whereType<FacetBlockPainter>()
              .toList();
          expect(painters, hasLength(1));
          expect(painters.single.layer, FacetBlockLayer.quoteBars);
          expect(painters.single.controller.blockRanges, const [
            BlockRange(BlockFormat.blockquote, 0, 5),
          ]);
        } else {
          final styles = characterStylesOf(fieldSpan(tester), 'hello');
          for (var i = 0; i < 5; i++) {
            expect(
              styles[i],
              isNot(plainStyles[i]),
              reason: 'character $i of hello shows ${row.label}',
            );
          }
        }

        await tester.tap(button('Send comment'));
        await tester.pumpAndSettle();

        expect(submissions, hasLength(1));
        expect(submissions.single.$1, 'hello');
        expect(submissions.single.$2, [row.facet]);
      });
    }
  });

  group('ReplyScreen submit with formatting and mentions', () {
    toolbarTest('sends trimmed content with the formatting facets and the '
        'resolved mention; an unknown handle and anything inside inline code '
        'stay plain text', (tester) async {
      when(harness.mockApiService.resolveHandle(handle: 'alice.test'))
          .thenAnswer((_) async => 'did:plc:alice');
      // The AppView answers an unknown handle with a not-found status
      when(
        harness.mockApiService.resolveHandle(handle: 'ghost.test'),
      ).thenAnswer(
        (_) =>
            Future<String>.error(NotFoundException('Unable to resolve handle')),
      );
      when(harness.mockApiService.resolveHandle(handle: 'bob.test'))
          .thenAnswer((_) async => 'did:plc:bob');
      final submissions = await openReply(tester);

      // UTF-16 offsets: 'Hi' [2,4), '@bob.test https://x.com' [33,56)
      await tester.enterText(
        find.byType(EditableText),
        '  Hi @alice.test and @ghost.test @bob.test https://x.com  ',
      );
      await focusField(
        tester,
        const TextSelection(baseOffset: 2, extentOffset: 4),
      );
      await tapButton(tester, 'Bold');
      await focusField(
        tester,
        const TextSelection(baseOffset: 33, extentOffset: 56),
      );
      await tapButton(tester, 'Code');

      await tester.tap(button('Send comment'));
      await tester.pumpAndSettle();

      expect(submissions, hasLength(1));
      final (content, facets) = submissions.single;
      expect(content, 'Hi @alice.test and @ghost.test @bob.test https://x.com');
      expect(
        facets,
        unorderedEquals([
          '[0,2) [{"\$type":"$_facet#bold"}]',
          '[3,14) [{"\$type":"$_facet#mention","did":"did:plc:alice"}]',
          '[31,54) [{"\$type":"$_facet#code"}]',
        ]),
      );
      verifyNever(harness.mockApiService.resolveHandle(handle: 'bob.test'));
    });
  });
}
