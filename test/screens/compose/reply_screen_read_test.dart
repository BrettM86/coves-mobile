// The reply screen's Read state: the keyboard down, the parent in full over
// a draft strip, and the editor kept offstage at its last size so its caret
// and scroll survive until the strip is tapped.
//
// Geometry: 400x900 at devicePixelRatio 1.0 (pumpReplyPanes' default),
// header 52. Editor body text is 16 px at line height 1.4: 22.4 px a line,
// so 2 preview lines are 44.8 px.
import 'dart:async';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/widgets/composer/facet_editing_controller.dart';
import 'package:coves_flutter/widgets/composer/facet_text_field.dart';
import 'package:coves_flutter/widgets/composer/formatting_toolbar.dart';
import 'package:coves_flutter/widgets/composer/image_attachment_strip.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test_helpers/image_fixtures.dart';
import '../../test_helpers/image_picking_fakes.dart';
import '../../test_helpers/reply_screen_harness.dart' show replyAddImage;
import '../../widgets/composer/facet_fixture_helpers.dart';
import 'reply_context_text_helpers.dart';
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';
import 'reply_screen_test_harness.dart';

void main() {
  testWidgets(
    'Hide keyboard in Peek enters Read: the parent in full down to the draft '
    'strip, which shows the first 2 lines with their formatting; no handle, '
    'bar, fade or attachments',
    (tester) async {
      final images = ReplyPngImages();
      await pumpReplyPanes(
        tester,
        comment: _longImageParent(),
        inset: 300,
        imagePreparer: images.preparer,
      );
      await images.attach(tester, 1);
      _editorController(tester)
        ..value = const TextEditingValue(
          text: 'Bold start here\nSecond line\nThird line',
          selection: TextSelection(baseOffset: 0, extentOffset: 4),
        )
        ..toggleInline(InlineFormat.bold)
        ..selection = const TextSelection.collapsed(offset: 38);
      await tester.pumpAndSettle();

      expect(paneState(tester), 'Peek', reason: 'before: Peek');
      expect(_editorFocus(tester).hasFocus, isTrue, reason: 'before: focused');
      expect(
        find.descendant(of: replyContextPane, matching: find.text('1 image')),
        findsOneWidget,
        reason: 'before: Peek shows the image label',
      );
      expect(replyContextFade, findsOneWidget, reason: 'before: the fade');
      expect(
        find.byType(ImageAttachmentStrip),
        findsOneWidget,
        reason: 'before: the attachment strip',
      );

      await hideReplyKeyboard(tester);

      expect(replyDraftStrip, findsOneWidget, reason: 'the draft strip');
      expect(inDraftStrip(find.text('Your reply')), findsOneWidget);
      expect(inDraftStrip(find.text('Keep writing')), findsOneWidget);
      expect(
        replyDraftStripPreview,
        findsOneWidget,
        reason: 'the draft preview',
      );
      final preview = tester.renderObject<RenderParagraph>(
        replyDraftStripPreview,
      );
      expect(
        preview.text.toPlainText(),
        startsWith('Bold start here\nSecond line'),
        reason: 'the first 2 lines',
      );
      expect(preview.size.height, closeTo(44.8, 1), reason: '2 lines tall');
      expect(
        _styleAt(preview.text, 0)?.fontWeight,
        FontWeight.w700,
        reason: 'the bold run renders bold',
      );
      expect(
        _styleAt(preview.text, 5)?.fontWeight,
        isNot(FontWeight.w700),
        reason: 'the text after the bold run is not bold',
      );

      expect(replyPaneHandle, findsNothing, reason: 'no handle');
      expect(find.byType(FormattingToolbar), findsNothing, reason: 'no bar');
      expect(replyHideKeyboard, findsNothing, reason: 'no Hide keyboard');
      expect(replyContextFade, findsNothing, reason: 'no fade');
      expect(
        find.byType(ImageAttachmentStrip),
        findsNothing,
        reason: 'no attachment strip',
      );

      expect(
        find.descendant(
          of: replyContextPane,
          matching: find.byKey(const Key('comment-images-embed')),
        ),
        findsOneWidget,
        reason: 'the parent in full renders its images',
      );
      expect(
        find.descendant(of: replyContextPane, matching: find.text('1 image')),
        findsNothing,
        reason: 'no Peek image label',
      );
      final pane = rectOf(tester, replyContextPane, 'the context pane');
      final strip = rectOf(tester, replyDraftStrip, 'the draft strip');
      expect(pane.top, closeTo(52, 0.5), reason: 'pane under the header');
      expect(
        pane.bottom,
        closeTo(strip.top, 0.5),
        reason: 'the pane reaches the draft strip',
      );
    },
  );

  testWidgets(
    'the keyboard closing in Split, with the app resumed, enters Read',
    (tester) async {
      await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split', reason: 'before: Split');
      expect(_editorFocus(tester).hasFocus, isTrue, reason: 'before: focused');
      expect(replyDraftStrip, findsNothing, reason: 'before: not Read');

      await stepKeyboardInset(tester, 0);
      await tester.pumpAndSettle();

      expect(replyDraftStrip, findsOneWidget, reason: 'Read');
      expect(replyPaneHandle, findsNothing, reason: 'no handle in Read');
    },
  );

  testWidgets('Android IME hiding shows the draft before the inset drops '
      'and keeps it through zero', (tester) async {
    await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
    const draft = 'Reply in progress';
    await tester.enterText(_editableText, draft);
    await tester.pumpAndSettle();
    expect(replyDraftStrip, findsNothing);
    expect(find.byType(FormattingToolbar), findsOneWidget);

    void expectDraft() {
      expect(replyDraftStrip, findsOneWidget);
      final preview = tester.renderObject<RenderParagraph>(
        replyDraftStripPreview,
      );
      expect(preview.text.toPlainText(), draft);
      expect(find.byType(FormattingToolbar), findsNothing);
      expect(_editorController(tester).text, draft);
    }

    await _signalImeHiding(tester);
    expect(tester.view.viewInsets.bottom, 300);
    expectDraft();

    await stepKeyboardInset(tester, 0);
    await tester.pumpAndSettle();
    expectDraft();
  });

  testWidgets('Android IME hiding is ignored while inactive', (tester) async {
    addTearDown(() => returnToForeground(tester));
    await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
    leaveForeground(tester, AppLifecycleState.inactive);

    await _signalImeHiding(tester);

    expect(replyDraftStripAnywhere, findsNothing);
    expect(_editorFocus(tester).hasFocus, isTrue);
    expect(find.byType(FormattingToolbar), findsOneWidget);
  });

  testWidgets('the draft strip reads "Write a reply" for an empty draft, '
      'the image count with or without text, and 2 body-size lines under a '
      'heading and a code block', (tester) async {
    final cases =
        <
          (
            String,
            Future<void> Function(ReplyPngImages images),
            void Function(String label),
          )
        >[
          (
            'empty draft',
            (_) async {},
            (label) {
              expect(
                inDraftStrip(find.text('Write a reply')),
                findsOneWidget,
                reason: label,
              );
              expect(
                inDraftStrip(find.text('Your reply')),
                findsNothing,
                reason: label,
              );
              expect(replyDraftStripPreview, findsNothing, reason: label);
            },
          ),
          (
            '2 images only',
            (images) => images.attach(tester, 2),
            (label) {
              expect(
                inDraftStrip(find.text('Your reply')),
                findsOneWidget,
                reason: label,
              );
              expect(
                inDraftStrip(find.text('2 images')),
                findsOneWidget,
                reason: label,
              );
              expect(replyDraftStripPreview, findsNothing, reason: label);
            },
          ),
          (
            'text and 1 image',
            (images) async {
              await images.attach(tester, 1);
              _editorController(tester).text =
                  'First line\nSecond line\nThird line';
            },
            (label) {
              expect(replyDraftStripPreview, findsOneWidget, reason: label);
              final count = inDraftStrip(find.text('1 image'));
              expect(count, findsOneWidget, reason: label);
              expect(
                tester.getRect(count).top,
                greaterThanOrEqualTo(
                  tester.getRect(replyDraftStripPreview).bottom - 0.5,
                ),
                reason: '$label: the count follows the lines',
              );
            },
          ),
          (
            'an H1 first line and a code block',
            (_) async {
              final controller = _editorController(tester)
                ..value = const TextEditingValue(
                  text: 'Heading line\nPlain line\nCode one\nCode two',
                  selection: TextSelection.collapsed(offset: 0),
                )
                ..toggleBlock(BlockFormat.heading)
                ..selection = const TextSelection(
                  baseOffset: 24,
                  extentOffset: 41,
                )
                ..toggleBlock(BlockFormat.codeBlock);
              expect(
                controller.blockRanges.map((block) => block.format).toSet(),
                {BlockFormat.heading, BlockFormat.codeBlock},
                reason: 'setup: a heading and a code block',
              );
            },
            (label) {
              expect(replyDraftStripPreview, findsOneWidget, reason: label);
              final preview = tester.renderObject<RenderParagraph>(
                replyDraftStripPreview,
              );
              expect(
                preview.size.height,
                closeTo(44.8, 1),
                reason: '$label: exactly 2 lines',
              );
              expect(
                _fontSizes(preview.text).where((size) => size != 16),
                isEmpty,
                reason: '$label: every set font size is the body size',
              );
            },
          ),
        ];
    for (final (label, setUpDraft, check) in cases) {
      final images = ReplyPngImages();
      await pumpReplyPanes(
        tester,
        comment: _longParentWithoutDid(),
        inset: 300,
        imagePreparer: images.preparer,
      );
      await setUpDraft(images);
      await tester.pumpAndSettle();

      await hideReplyKeyboard(tester);

      expect(replyDraftStrip, findsOneWidget, reason: '$label: Read');
      check(label);
    }
  });

  testWidgets('in Read the editor stays mounted, out of the semantics tree '
      'and focus traversal, with its text, selection and scroll kept', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    final scrolledBefore = await _scrolledDraft(tester);
    final fieldState = tester.state(find.byType(FacetTextField));
    expect(
      _editorSemantics,
      findsOne,
      reason: 'before: the editor is in the semantics tree',
    );

    await hideReplyKeyboard(tester);

    expect(replyDraftStrip, findsOneWidget, reason: 'Read');
    final field = find.byType(FacetTextField, skipOffstage: false);
    expect(field, findsOneWidget, reason: 'the editor stays mounted');
    expect(
      identical(tester.state(field), fieldState),
      isTrue,
      reason: 'the same editor state',
    );
    expect(_editorSemantics, findsNothing, reason: 'out of semantics');
    for (var press = 1; press <= 6; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        _editorFocus(tester).hasFocus,
        isFalse,
        reason: 'Tab press $press does not reach the editor',
      );
    }
    final controller = _editorController(tester);
    expect(controller.text, _fortyLines, reason: 'text kept');
    expect(
      controller.selection,
      const TextSelection.collapsed(offset: 49),
      reason: 'selection kept',
    );
    expect(
      _editorScroll(tester).pixels,
      scrolledBefore,
      reason: 'scroll offset kept',
    );
    semantics.dispose();
  });

  testWidgets('a tap on the draft strip focuses the editor at its caret and '
      'restores the earlier Peek or Split, with the scroll kept', (
    tester,
  ) async {
    final cases = <(String, Future<void> Function())>[
      ('Peek', () async {}),
      (
        'Split',
        () async {
          await tester.tap(replyPaneHandle);
          await tester.pumpAndSettle();
        },
      ),
    ];
    for (final (state, enter) in cases) {
      await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
      await enter();
      expect(paneState(tester), state, reason: 'before: $state');
      final scrolledBefore = await _scrolledDraft(tester);

      await hideReplyKeyboard(tester);
      expect(replyDraftStrip, findsOneWidget, reason: '$state: Read');
      expect(
        _editorScroll(tester).pixels,
        scrolledBefore,
        reason: '$state: scroll kept in Read',
      );

      await tester.tap(replyDraftStrip);
      await tester.pump();
      expect(
        _editorFocus(tester).hasFocus,
        isTrue,
        reason: '$state: the editor takes focus',
      );
      expect(
        _editorController(tester).selection,
        const TextSelection.collapsed(offset: 49),
        reason: '$state: the caret where it was',
      );
      await stepKeyboardInset(tester, 300);
      await tester.pumpAndSettle();
      expect(replyDraftStrip, findsNothing, reason: '$state: Read left');
      expect(paneState(tester), state, reason: '$state restored');
      expect(
        _editorScroll(tester).pixels,
        scrolledBefore,
        reason: '$state: scroll kept once the keyboard is back',
      );
    }
  });

  for (final explicitHide in [true, false]) {
    testWidgets('resuming Read keeps the offset of a medium draft that fits '
        'while the keyboard is down '
        '(${explicitHide ? 'explicit Hide' : 'animated insets only'})', (
      tester,
    ) async {
      await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
      final text = _fortyLines.split('\n').take(21).join('\n');
      final selection = TextSelection.collapsed(
        offset: text.indexOf('Line 11'),
      );
      _editorController(tester).value = TextEditingValue(
        text: text,
        selection: selection,
      );
      await tester.pumpAndSettle();
      final scroll = _editorScroll(tester);
      final before = scroll.maxScrollExtent - 20;
      expect(before, greaterThan(0));
      scroll.jumpTo(before);
      await tester.pumpAndSettle();

      void expectVisibleCaret() {
        final editor = tester
            .state<EditableTextState>(_editableText)
            .renderEditable;
        final caret = editor.getLocalRectForCaret(selection.extent);
        expect(caret.top, greaterThanOrEqualTo(0));
        expect(caret.bottom, lessThanOrEqualTo(editor.size.height));
      }

      expectVisibleCaret();
      if (explicitHide) {
        await hideReplyKeyboard(tester);
        expect(scroll.pixels, before);
      } else {
        await stepKeyboardInset(tester, 0, frames: 3);
        await tester.pumpAndSettle();
      }
      await tester.tap(replyDraftStrip);
      await tester.pumpAndSettle();
      expect(scroll.maxScrollExtent, 0, reason: 'fits before the IME returns');
      await stepKeyboardInset(tester, 300);
      await tester.pumpAndSettle();
      expect(_editorController(tester).selection, selection);
      expectVisibleCaret();
      expect(scroll.pixels, before);
    });
  }

  testWidgets('a medium draft resumed from Read at its end still scrolls by '
      'drag', (tester) async {
    await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
    final text = _fortyLines.split('\n').take(21).join('\n');
    _editorController(tester).value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    await tester.pumpAndSettle();
    final scroll = _editorScroll(tester);
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(scroll.pixels, greaterThan(0));

    await hideReplyKeyboard(tester);
    await tester.tap(replyDraftStrip);
    await tester.pumpAndSettle();
    expect(scroll.maxScrollExtent, 0, reason: 'fits before the IME returns');
    await stepKeyboardInset(tester, 300);
    await tester.pumpAndSettle();
    final resumed = scroll.pixels;
    expect(resumed, greaterThan(0));

    await tester.drag(replyEditorViewport, const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(scroll.pixels, lessThan(resumed));
  });

  testWidgets('no Read before the delayed autofocus: an inset drop then '
      'leaves the strip out, and once focused a keyboard close enters Read', (
    tester,
  ) async {
    await pumpReplyPanes(tester, comment: previewLongComment(), settle: false);
    await tester.pump();
    await stepKeyboardInset(tester, 300, frames: 5);
    await stepKeyboardInset(tester, 0, frames: 5);
    expect(
      _editorFocus(tester).hasFocus,
      isFalse,
      reason: 'setup: still before the autofocus',
    );
    expect(replyDraftStripAnywhere, findsNothing, reason: 'not Read');

    await tester.pumpAndSettle();
    expect(replyDraftStripAnywhere, findsNothing, reason: 'autofocused');
    await _expectKeyboardCloseEntersRead(tester, 'after the autofocus');
  });

  for (final (remainingInset, plateau) in [
    (0.0, false),
    (120.0, false),
    (120.0, true),
  ]) {
    testWidgets('app switch restores the keyboard from inset $remainingInset '
        '${plateau ? 'after an unchanged frame ' : ''}'
        'and preserves the draft until normal dismissal', (tester) async {
      addTearDown(() => returnToForeground(tester));
      await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
      const draft = 'Reply in progress';
      await tester.enterText(_editableText, draft);
      await tester.pumpAndSettle();
      expect(_editorFocus(tester).hasFocus, isTrue);

      leaveForeground(tester, AppLifecycleState.paused);
      await stepKeyboardInset(tester, remainingInset);
      tester.testTextInput.log.clear();
      returnToForeground(tester);
      await tester.pump();
      if (plateau) {
        // The old hide animation skips one frame before continuing.
        await tester.pump(const Duration(milliseconds: 16));
      }
      if (remainingInset > 0) {
        await stepKeyboardInset(tester, 0);
      }
      await tester.pumpAndSettle();

      expect(_editorFocus(tester).hasFocus, isTrue);
      expect(_editorController(tester).text, draft);
      expect(replyDraftStrip, findsNothing);
      expect(
        tester.testTextInput.log.map((call) => call.method),
        contains('TextInput.show'),
      );
      await _expectKeyboardCloseEntersRead(tester, 'after app switch');
      expect(_editorController(tester).text, draft);
    });
  }

  testWidgets('Back still enters Read if the keyboard stayed open across '
      'an app switch', (tester) async {
    addTearDown(() => returnToForeground(tester));
    await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
    leaveForeground(tester, AppLifecycleState.paused);
    returnToForeground(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_editorFocus(tester).hasFocus, isTrue);
    await _signalImeHiding(tester);
    expect(replyDraftStrip, findsOneWidget);
    await stepKeyboardInset(tester, 0);
    await tester.pumpAndSettle();
    expect(_editorFocus(tester).hasFocus, isFalse);
  });

  testWidgets('no Read when the app leaves the foreground with the keyboard '
      'closing: the editor keeps focus, and once resumed a keyboard close '
      'enters Read', (tester) async {
    addTearDown(() => returnToForeground(tester));
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
      expect(_editorFocus(tester).hasFocus, isTrue, reason: '$state: setup');

      leaveForeground(tester, state);
      await stepKeyboardInset(tester, 0);
      await tester.pump();
      expect(
        _editorFocus(tester).hasFocus,
        isTrue,
        reason: '$state: the editor keeps focus',
      );
      expect(replyDraftStripAnywhere, findsNothing, reason: '$state: no Read');

      returnToForeground(tester);
      await tester.pumpAndSettle();
      expect(
        _editorFocus(tester).hasFocus,
        isTrue,
        reason: '$state: still focused once resumed',
      );
      expect(
        replyDraftStripAnywhere,
        findsNothing,
        reason: '$state: no Read once resumed',
      );
      await _expectKeyboardCloseEntersRead(tester, '$state, resumed');
    }
  });

  testWidgets('no Read while the screen closes by Cancel, a successful '
      'submit or the auth-change pop, with the keyboard closing mid-pop', (
    tester,
  ) async {
    final cases = <(String, Future<void> Function(ReplyScreenHarness harness))>[
      ('Cancel', (_) => tester.tap(find.text('Cancel'))),
      (
        'a successful submit',
        (_) async {
          _editorController(tester).text = 'A reply to send';
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('replyPill')));
        },
      ),
      ('the auth-change pop', (harness) async => harness.notifyAuthListeners()),
    ];
    for (final (label, close) in cases) {
      final harness = await pumpReplyPanes(
        tester,
        comment: previewLongComment(),
        inset: 300,
      );
      expect(_editorFocus(tester).hasFocus, isTrue, reason: '$label: setup');

      await close(harness);
      await tester.pump();
      await stepKeyboardInset(tester, 0, frames: 5);

      expect(
        find.byType(ReplyScreen, skipOffstage: false),
        findsOneWidget,
        reason: '$label: the screen is still animating out',
      );
      expect(replyDraftStripAnywhere, findsNothing, reason: '$label: no Read');
      await tester.pumpAndSettle();
      expect(
        find.byType(ReplyScreen, skipOffstage: false),
        findsNothing,
        reason: '$label: the screen closed',
      );
    }
  });

  testWidgets('no Read under a pushed route, the image source picker or the '
      'alt-text sheet, nor on returning; then a keyboard close enters Read', (
    tester,
  ) async {
    final cases =
        <
          (
            String,
            Future<void> Function(
              ReplyScreenHarness harness,
              ReplyPngImages images,
            ),
          )
        >[
          (
            'a pushed route',
            (harness, _) async {
              unawaited(
                harness.navigatorKey.currentState!.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(body: Text('pushed route')),
                  ),
                ),
              );
              await tester.pumpAndSettle();
              expect(find.text('pushed route'), findsOneWidget);
            },
          ),
          (
            'the image source picker',
            (_, _) async {
              await tester.tap(replyAddImage);
              await tester.pumpAndSettle();
              expect(find.text('Choose from Gallery'), findsOneWidget);
            },
          ),
          (
            'the alt-text sheet',
            (_, images) async {
              await images.attach(tester, 1);
              await tester.pumpAndSettle();
              final alt = find.byKey(const Key('image-attachment-alt-0'));
              await tester.ensureVisible(alt);
              await tester.pumpAndSettle();
              await tester.tap(alt);
              await tester.pumpAndSettle();
              expect(
                find.byKey(const Key('image-alt-editor-field')),
                findsOneWidget,
              );
            },
          ),
        ];
    for (final (label, cover) in cases) {
      final images = ReplyPngImages();
      final harness = await pumpReplyPanes(
        tester,
        comment: _longParentWithoutDid(),
        inset: 300,
        imagePreparer: images.preparer,
      );
      await cover(harness, images);

      await stepKeyboardInset(tester, 0);
      await tester.pumpAndSettle();
      expect(
        replyDraftStripAnywhere,
        findsNothing,
        reason: '$label: no Read under it',
      );

      harness.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(
        replyDraftStripAnywhere,
        findsNothing,
        reason: '$label: no Read on returning',
      );
      await _expectKeyboardCloseEntersRead(tester, '$label, returned');
    }
  });

  testWidgets('in Read, scrolling and tapping the context pane stays in Read '
      'and keeps the context scroll offset', (tester) async {
    await pumpReplyPanes(tester, comment: _longParentWithoutDid(), inset: 300);
    await hideReplyKeyboard(tester);
    expect(replyDraftStrip, findsOneWidget, reason: 'Read');

    await tester.drag(replyContextPane, const Offset(0, -300));
    await tester.pumpAndSettle();
    final scrolled = contextScrollPosition(tester).pixels;
    expect(scrolled, greaterThan(0), reason: 'the context scrolled');
    expect(replyDraftStrip, findsOneWidget, reason: 'Read after the scroll');

    await tester.tapAt(rectOf(tester, replyContextPane, 'the pane').center);
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(replyDraftStrip, findsOneWidget, reason: 'Read after the tap');
    expect(
      contextScrollPosition(tester).pixels,
      scrolled,
      reason: 'the context scroll offset is kept',
    );
  });

  testWidgets('entering Read mid-collapse does not reset a later scroll', (
    tester,
  ) async {
    await pumpReplyPanes(tester, comment: _longParentWithoutDid(), inset: 300);
    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    await tester.tap(replyPaneHandle);
    await tester.pump();
    await tester.tap(replyHideKeyboard);
    await tester.pump();
    expect(replyDraftStrip, findsOneWidget);
    contextScrollPosition(tester).jumpTo(100);
    await tester.pumpAndSettle();
    expect(contextScrollPosition(tester).pixels, 100);
  });

  testWidgets('the keyboard closing during a handle drag cancels the drag and '
      'enters Read with the editor scroll kept; the strip then returns to '
      'Peek, and the handle still toggles Split and back to a clamped Peek', (
    tester,
  ) async {
    await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
    expect(paneState(tester), 'Peek', reason: 'before: Peek');
    expect(replyContextFade, findsOneWidget, reason: 'before: Peek is clamped');
    final scrolledBefore = await _scrolledDraft(tester);

    final drag = await tester.startGesture(tester.getCenter(replyPaneHandle));
    for (var step = 0; step < 6; step++) {
      await drag.moveBy(const Offset(0, 50));
      await tester.pump();
    }
    await stepKeyboardInset(tester, 0);
    await tester.pump();
    expect(replyDraftStrip, findsOneWidget, reason: 'Read mid-drag');

    for (var step = 0; step < 4; step++) {
      await drag.moveBy(const Offset(0, 50));
      await tester.pump();
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(replyDraftStrip, findsOneWidget, reason: 'Read after the release');
    expect(
      _editorScroll(tester).pixels,
      scrolledBefore,
      reason: 'scroll kept in Read',
    );

    await tester.tap(replyDraftStrip);
    await tester.pump();
    expect(
      _editorController(tester).selection,
      const TextSelection.collapsed(offset: 49),
      reason: 'the caret where it was',
    );
    await stepKeyboardInset(tester, 300);
    await tester.pumpAndSettle();
    expect(replyDraftStrip, findsNothing, reason: 'Read left');
    expect(paneState(tester), 'Peek', reason: 'the state before the drag');
    expect(
      _editorScroll(tester).pixels,
      scrolledBefore,
      reason: 'scroll kept once the keyboard is back',
    );
    expect(replyContextFade, findsOneWidget, reason: 'Peek is clamped again');

    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Split', reason: 'a handle tap opens Split');
    expect(replyContextFade, findsNothing, reason: 'Split is unclamped');

    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Peek', reason: 'a second tap returns to Peek');
    expect(
      replyContextFade,
      findsOneWidget,
      reason: 'the drag was cancelled: Peek clamps the parent again',
    );
  });

  testWidgets(
    'the keyboard closing during submission keeps the upload visible',
    (tester) async {
      final images = ReplyPngImages();
      final harness = await pumpReplyPanes(
        tester,
        comment: _longParentWithoutDid(),
        inset: 300,
        imagePreparer: images.preparer,
      );
      final gate = Completer<void>();
      UploadScript(harness.mockApiService, {'a': tinyPng4x3}).gates['a'] = gate;
      await images.attach(tester, 1);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('replyPill')));
      await tester.pump();
      await stepKeyboardInset(tester, 0);
      expect(replyDraftStrip, findsNothing);
      expect(find.byType(ImageAttachmentStrip), findsOneWidget);
      gate.completeError(ApiException('Failed', statusCode: 500));
      await settleRealIo(
        tester,
        until: () => find.text('Reply').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).readOnly,
        isFalse,
      );
      expect(find.byKey(const Key('image-attachment-retry-0')), findsOneWidget);
    },
  );

  testWidgets('a late keyboard hide after upload failure keeps Retry visible '
      'until normal dismissal', (tester) async {
    final images = ReplyPngImages();
    final harness = await pumpReplyPanes(
      tester,
      comment: _longParentWithoutDid(),
      inset: 300,
      imagePreparer: images.preparer,
    );
    final gate = Completer<void>();
    final upload = UploadScript(harness.mockApiService, {'a': tinyPng4x3});
    upload.gates['a'] = gate;
    await images.attach(tester, 1);
    await tester.pumpAndSettle();
    expect(_editorFocus(tester).hasFocus, isTrue);
    await tester.tap(find.byKey(const ValueKey('replyPill')));
    await tester.pump();
    await settleRealIo(tester, until: () => upload.calls.isNotEmpty);
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);

    // Submission closed the input connection, but the IME has not moved yet.
    gate.completeError(ApiException('Failed', statusCode: 500));
    // Real file IO finished before the gate. Deliver the failure on the
    // next frame, without settleRealIo's extra 600 ms of animation time.
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isFalse);
    expect(tester.view.viewInsets.bottom, 300);
    await _signalImeHiding(tester);
    await stepKeyboardInset(tester, 0);
    await tester.pumpAndSettle();

    expect(replyDraftStrip, findsNothing);
    expect(paneState(tester), 'Peek');
    expect(find.byKey(const Key('image-attachment-error-0')), findsOneWidget);
    expect(find.byKey(const Key('image-attachment-retry-0')), findsOneWidget);
    await _expectKeyboardCloseEntersRead(tester, 'after upload failure');
  });

  testWidgets('a manual image retry that fails in Read shows a tappable '
      'failure in the draft strip', (tester) async {
    final images = ReplyPngImages();
    final harness = await pumpReplyPanes(
      tester,
      comment: _longParentWithoutDid(),
      inset: 300,
      imagePreparer: images.preparer,
    );
    final upload = UploadScript(harness.mockApiService, {'a': tinyPng4x3});
    upload.failOnce.add('a');
    await images.attach(tester, 1);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Keep this reply');
    await tester.tap(find.byKey(const ValueKey('replyPill')));
    await tester.pump();
    final retry = find.byKey(const Key('image-attachment-retry-0'));
    await settleRealIo(tester, until: () => retry.evaluate().isNotEmpty);
    await tester.pumpAndSettle();

    final gate = Completer<void>();
    upload.gates['a'] = gate;
    await tester.tap(retry);
    await settleRealIo(tester, until: () => upload.calls.length == 2);
    await hideReplyKeyboard(tester);
    final failure = inDraftStrip(find.text('Upload failed · Show details'));
    expect(replyDraftStrip, findsOneWidget);
    expect(failure, findsNothing, reason: 'the retry is still in flight');

    gate.completeError(ApiException('Failed', statusCode: 500));
    await tester.pumpAndSettle();
    expect(failure, findsOneWidget);
    await tester.tap(failure);
    await tester.pumpAndSettle();
    expect(replyDraftStrip, findsNothing);
    expect(retry.hitTestable(), findsOneWidget);
    expect(_editorController(tester).text, 'Keep this reply');
    expect(upload.calls, ['a', 'a'], reason: 'resuming does not retry');
  });

  testWidgets('a send from Read whose image upload fails leaves Read for the '
      'earlier state with the failed tile and Retry, and no SnackBar', (
    tester,
  ) async {
    final cases = <(String, Future<void> Function())>[
      ('Peek', () async {}),
      (
        'Split',
        () async {
          await tester.tap(replyPaneHandle);
          await tester.pumpAndSettle();
        },
      ),
    ];
    for (final (state, enter) in cases) {
      final images = ReplyPngImages();
      final harness = await pumpReplyPanes(
        tester,
        comment: _longParentWithoutDid(),
        inset: 300,
        imagePreparer: images.preparer,
      );
      UploadScript(harness.mockApiService, {'a': tinyPng4x3}).failOnce.add('a');
      await images.attach(tester, 1);
      await tester.pumpAndSettle();
      await enter();
      expect(paneState(tester), state, reason: 'before: $state');
      await hideReplyKeyboard(tester);
      expect(replyDraftStrip, findsOneWidget, reason: '$state: Read');

      await tester.tap(find.byKey(const ValueKey('replyPill')));
      await tester.pump();
      await settleRealIo(
        tester,
        until: () => find.text('Reply').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(replyDraftStrip, findsNothing, reason: '$state: Read left');
      expect(paneState(tester), state, reason: '$state restored');
      expect(
        find.byKey(const Key('image-attachment-error-0')),
        findsOneWidget,
        reason: '$state: the failed tile',
      );
      expect(
        find.byKey(const Key('image-attachment-retry-0')),
        findsOneWidget,
        reason: '$state: its Retry',
      );
      expect(
        find.byType(SnackBar),
        findsNothing,
        reason: '$state: no SnackBar',
      );
    }
  });

  testWidgets('a send from Read whose image upload fails under a pushed route '
      'leaves the editor unfocused, and the failed tile and Retry show after '
      'the route pops', (tester) async {
    final images = ReplyPngImages();
    final harness = await pumpReplyPanes(
      tester,
      comment: _longParentWithoutDid(),
      inset: 300,
      imagePreparer: images.preparer,
    );
    final gate = Completer<void>();
    UploadScript(harness.mockApiService, {'a': tinyPng4x3}).gates['a'] = gate;
    await images.attach(tester, 1);
    await tester.pumpAndSettle();
    await hideReplyKeyboard(tester);
    expect(replyDraftStrip, findsOneWidget, reason: 'Read');

    await tester.tap(find.byKey(const ValueKey('replyPill')));
    await tester.pump();
    unawaited(
      harness.navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('pushed route')),
        ),
      ),
    );
    await settleRealIo(
      tester,
      until: () => find.text('pushed route').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text('pushed route'), findsOneWidget, reason: 'covered');
    final editorFocus = _editorFocus(tester);

    gate.completeError(
      ApiException(
        'Upload rate limited',
        statusCode: 429,
        errorCode: 'UploadRateLimited',
      ),
    );
    await settleRealIo(
      tester,
      until: () =>
          find.text('Reply', skipOffstage: false).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    expect(
      editorFocus.hasFocus,
      isFalse,
      reason: 'the covered editor does not take focus',
    );

    harness.navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(replyDraftStrip, findsNothing, reason: 'Read left');
    expect(paneState(tester), 'Peek', reason: 'the earlier Peek');
    expect(
      find.byKey(const Key('image-attachment-error-0')),
      findsOneWidget,
      reason: 'the failed tile',
    );
    expect(
      find.byKey(const Key('image-attachment-retry-0')),
      findsOneWidget,
      reason: 'its Retry',
    );
    expect(find.byType(SnackBar), findsNothing, reason: 'no SnackBar');
  });

  testWidgets('a send from Read closed by system back, whose image upload '
      'then fails, leaves focus on the screen below, shows the SnackBar and '
      'keeps the draft', (tester) async {
    final images = ReplyPngImages();
    final parent = _longParentWithoutDid();
    final harness = await pumpReplyPanes(
      tester,
      comment: parent,
      inset: 300,
      imagePreparer: images.preparer,
    );
    final gate = Completer<void>();
    UploadScript(harness.mockApiService, {'a': tinyPng4x3}).gates['a'] = gate;
    await images.attach(tester, 1);
    await tester.pumpAndSettle();
    _editorController(tester).text = 'Draft sent from Read';
    await tester.pumpAndSettle();
    await hideReplyKeyboard(tester);
    expect(replyDraftStrip, findsOneWidget, reason: 'Read');

    await tester.tap(find.byKey(const ValueKey('replyPill')));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    final editorFocus = _editorFocus(tester);
    gate.completeError(
      ApiException(
        'Upload rate limited',
        statusCode: 429,
        errorCode: 'UploadRateLimited',
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(
      find.byType(ReplyScreen, skipOffstage: false),
      findsOneWidget,
      reason: 'the send ended while the screen animated out',
    );
    expect(
      editorFocus.hasFocus,
      isFalse,
      reason: 'the closing editor does not take focus',
    );
    expect(
      replyDraftStripAnywhere,
      findsOneWidget,
      reason: 'the closing screen stays in Read',
    );

    await settleRealIo(tester);
    await tester.pumpAndSettle();
    expect(
      find.byType(ReplyScreen, skipOffstage: false),
      findsNothing,
      reason: 'no ReplyScreen is left',
    );
    expect(find.text('base route'), findsOneWidget, reason: 'the screen below');
    final baseScope = FocusScope.of(tester.element(find.text('base route')));
    final primaryFocus = FocusManager.instance.primaryFocus;
    expect(
      primaryFocus == baseScope ||
          (primaryFocus?.ancestors.contains(baseScope) ?? false),
      isTrue,
      reason: 'the screen below keeps primary focus, not $primaryFocus',
    );
    expect(
      find.textContaining('Your reply was not sent.'),
      findsOneWidget,
      reason: 'the SnackBar on the screen below',
    );

    await harness.pushReply(tester, comment: parent);
    expect(
      _editorController(tester).text,
      'Draft sent from Read',
      reason: 'the draft text restored',
    );
    expect(
      find.byKey(const Key('image-attachment-tile-0'), skipOffstage: false),
      findsOneWidget,
      reason: 'the image restored',
    );
  });

  testWidgets('Quote in reply from Read inserts the quote, focuses the editor '
      'and restores the earlier Peek or Split', (tester) async {
    final cases = <(String, Future<void> Function())>[
      ('Peek', () async {}),
      (
        'Split',
        () async {
          await tester.tap(replyPaneHandle);
          await tester.pumpAndSettle();
        },
      ),
    ];
    for (final (state, enter) in cases) {
      await pumpReplyPanes(
        tester,
        comment: _longParentWithoutDid(),
        inset: 300,
      );
      edit(_editorController(tester), 'helloworld', 5);
      await tester.pumpAndSettle();
      await enter();
      expect(paneState(tester), state, reason: 'before: $state');
      await hideReplyKeyboard(tester);
      expect(replyDraftStrip, findsOneWidget, reason: '$state: Read');

      await longPressContextWord(tester, 'Long sentence 1 ', 'keeps');
      expect(
        contextSelectedText(tester, 'Long sentence 1 '),
        'keeps',
        reason: '$state: selected in Read',
      );
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      await tapContextToolbar(tester, 'Quote in reply');

      expect(
        _editorController(tester).text,
        'hello\nkeeps\n\nworld',
        reason: '$state: the quote is inserted',
      );
      expect(
        _editorFocus(tester).hasFocus,
        isTrue,
        reason: '$state: the editor takes focus',
      );
      expect(replyDraftStrip, findsNothing, reason: '$state: Read left');
      await stepKeyboardInset(tester, 300);
      await tester.pumpAndSettle();
      expect(paneState(tester), state, reason: '$state restored');
    }
  });

  testWidgets('a context selection clears when the screen enters Read from '
      'Peek or Split, and a selection made in Read clears when the strip is '
      'tapped back to Peek or Split', (tester) async {
    final cases = <(String, Future<void> Function())>[
      ('Peek', () async {}),
      (
        'Split',
        () async {
          await tester.tap(replyPaneHandle);
          await tester.pumpAndSettle();
        },
      ),
    ];
    for (final (state, enter) in cases) {
      await pumpReplyPanes(
        tester,
        comment: _longParentWithoutDid(),
        inset: 300,
      );
      await enter();
      expect(paneState(tester), state, reason: 'before: $state');
      await longPressContextWord(tester, 'Long sentence 1 ', 'keeps');
      expect(
        contextSelectedText(tester, 'Long sentence 1 '),
        'keeps',
        reason: 'setup: selected in $state',
      );
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

      await stepKeyboardInset(tester, 0);
      await tester.pumpAndSettle();
      expect(replyDraftStrip, findsOneWidget, reason: '$state: Read');
      expect(
        contextSelectedText(tester, 'Long sentence 1 '),
        '',
        reason: 'entering Read from $state clears the selection',
      );

      await longPressContextWord(tester, 'Long sentence 1 ', 'keeps');
      expect(
        contextSelectedText(tester, 'Long sentence 1 '),
        'keeps',
        reason: '$state: selected in Read',
      );
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

      await tester.tap(replyDraftStrip);
      await tester.pump();
      await stepKeyboardInset(tester, 300);
      await tester.pumpAndSettle();
      expect(replyDraftStrip, findsNothing, reason: '$state: Read left');
      expect(paneState(tester), state, reason: '$state restored');
      expect(
        contextSelectedText(tester, 'Long sentence 1 '),
        '',
        reason: 'leaving Read for $state clears the selection',
      );
    }
  });

  testWidgets('in edit mode Hide keyboard only unfocuses the editor: no draft '
      'strip and no context pane', (tester) async {
    await pumpReplyPanes(
      tester,
      editing: previewCommentView(
        id: 'mine',
        body: 'My own comment',
        handle: 'me.test',
        did: '',
      ),
      inset: 300,
    );
    expect(_editorFocus(tester).hasFocus, isTrue, reason: 'setup: focused');

    await hideReplyKeyboard(tester);

    expect(_editorFocus(tester).hasFocus, isFalse, reason: 'unfocused');
    expect(replyDraftStripAnywhere, findsNothing, reason: 'no draft strip');
    expect(
      find.byKey(
        const ValueKey<String>('replyContextPane'),
        skipOffstage: false,
      ),
      findsNothing,
      reason: 'no context pane',
    );
  });

  testWidgets('a draft saved from Read reopens in Peek with its text', (
    tester,
  ) async {
    final parent = _longParentWithoutDid();
    final harness = await pumpReplyPanes(tester, comment: parent, inset: 300);
    _editorController(tester).text = 'Draft written before Read';
    await tester.pumpAndSettle();
    await hideReplyKeyboard(tester);
    expect(replyDraftStrip, findsOneWidget, reason: 'Read');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(ReplyScreen), findsNothing, reason: 'closed');

    await harness.pushReply(tester, comment: parent);
    await stepKeyboardInset(tester, 300);
    await tester.pumpAndSettle();

    expect(paneState(tester), 'Peek', reason: 'reopened in Peek');
    expect(replyDraftStripAnywhere, findsNothing, reason: 'not Read');
    expect(
      _editorController(tester).text,
      'Draft written before Read',
      reason: 'the draft text restored',
    );
  });
}

/// "Line 1" to "Line 40", one per line; offset 49 starts "Line 8".
final _fortyLines = [for (var i = 1; i <= 40; i++) 'Line $i'].join('\n');

/// Puts [_fortyLines] in the editor with the caret at the start of
/// "Line 8", scrolls the editor so that line sits inside it, and returns the
/// settled scroll offset.
Future<double> _scrolledDraft(WidgetTester tester) async {
  _editorController(tester).value = TextEditingValue(
    text: _fortyLines,
    selection: const TextSelection.collapsed(offset: 49),
  );
  await tester.pumpAndSettle();
  _editorScroll(tester).jumpTo(112);
  await tester.pumpAndSettle();
  final offset = _editorScroll(tester).pixels;
  expect(offset, greaterThan(0), reason: 'setup: the editor is scrolled');
  return offset;
}

Future<void> _signalImeHiding(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'social.coves/ime',
    const StandardMethodCodec().encodeMethodCall(const MethodCall('hiding')),
    (_) {},
  );
  await tester.pump();
}

/// Opens the keyboard on the focused editor, then closes it with the app
/// resumed, and expects the screen to enter Read.
Future<void> _expectKeyboardCloseEntersRead(
  WidgetTester tester,
  String label,
) async {
  await stepKeyboardInset(tester, 300);
  await tester.pumpAndSettle();
  expect(
    _editorFocus(tester).hasFocus,
    isTrue,
    reason: '$label: the editor is focused',
  );
  await stepKeyboardInset(tester, 0);
  await tester.pumpAndSettle();
  expect(
    replyDraftStrip,
    findsOneWidget,
    reason: '$label: a keyboard close enters Read',
  );
}

final _editableText = find.byType(EditableText, skipOffstage: false);

FacetEditingController _editorController(WidgetTester tester) =>
    tester.widget<EditableText>(_editableText).controller
        as FacetEditingController;

FocusNode _editorFocus(WidgetTester tester) =>
    tester.widget<EditableText>(_editableText).focusNode;

/// The editor's own scroll position.
ScrollPosition _editorScroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: _editableText,
        matching: find.byType(Scrollable, skipOffstage: false),
      ),
    )
    .position;

/// The semantics nodes of a text field: only the editor is one.
final _editorSemantics = find.semantics.byPredicate(
  (node) => node.getSemanticsData().flagsCollection.isTextField,
);

/// The effective style of the character at [offset] in [root].
TextStyle? _styleAt(InlineSpan root, int offset) {
  var position = 0;
  TextStyle? found;
  void visit(InlineSpan span, TextStyle inherited) {
    if (found != null || span is! TextSpan) {
      return;
    }
    final style = inherited.merge(span.style);
    final text = span.text ?? '';
    if (offset >= position && offset < position + text.length) {
      found = style;
      return;
    }
    position += text.length;
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, style);
    }
  }

  visit(root, const TextStyle());
  return found;
}

/// Every font size a span in [root] sets.
List<double> _fontSizes(InlineSpan root) {
  final sizes = <double>[];
  root.visitChildren((span) {
    final size = span.style?.fontSize;
    if (size != null) {
      sizes.add(size);
    }
    return true;
  });
  return sizes;
}

/// [previewLongText] with one image, by an author with no DID (a plain
/// avatar circle, no default-avatar fetch during real file IO).
ThreadViewComment _longImageParent() => ThreadViewComment(
  comment: previewCommentView(
    id: 'pools',
    body: previewLongText,
    handle: 'pools.commenter.test',
    did: '',
    embed: ImagesPostEmbed(
      type: 'social.coves.embed.images#view',
      images: const [
        EmbedImage(
          thumb: 'https://cdn.test/t1.jpg',
          fullsize: 'https://cdn.test/f1.jpg',
        ),
      ],
      data: const {},
    ),
  ),
);

/// [previewLongComment] by an author with no DID.
ThreadViewComment _longParentWithoutDid() => ThreadViewComment(
  comment: previewCommentView(
    id: 'long',
    body: previewLongText,
    handle: 'long.commenter.test',
    did: '',
  ),
);
