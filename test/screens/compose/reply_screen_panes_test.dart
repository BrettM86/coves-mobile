// The reply screen's two panes: the context pane (Peek and Split) over the
// editor pane, the handle between them, and the space they share.
//
// Geometry literals are logical px at devicePixelRatio 1.0 with zero view
// padding: header 52, handle 48, focused bar 49. At 400x900, focused,
// inset 0, the available height is 751: Split pane 450.6 (60%), Peek cap
// 300.4 (40%), bar top 851. At inset 300 the bar top is 551.
import 'dart:async';
import 'dart:io';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/screens/compose/reply/reply_layout.dart';
import 'package:coves_flutter/utils/image_preparation.dart';
import 'package:coves_flutter/widgets/composer/formatting_toolbar.dart';
import 'package:coves_flutter/widgets/composer/image_attachment_strip.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../test_helpers/fake_image_encoder.dart';
import '../../test_helpers/image_fixtures.dart';
import '../../test_helpers/image_picking_fakes.dart';
import '../../test_helpers/mock_url_launcher_platform.dart';
import '../../test_helpers/pump_helpers.dart';
import '../../test_helpers/reply_screen_harness.dart' show pickReplyImages;
import '../../widgets/composer/formatting_toolbar_test_helpers.dart'
    show button, toolbarTest;
import 'reply_context_text_helpers.dart';
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';
import 'reply_screen_test_harness.dart';

void main() {
  testWidgets(
    'a reply to a comment opens in Peek: author row, 4 clamped lines, the '
    'editor to the bar, no auto-scroll, focus after route entrance',
    (tester) async {
      await pumpReplyPanes(
        tester,
        comment: previewLongComment(),
        settle: false,
      );
      await tester.pump();
      final route = ModalRoute.of(
        tester.element(find.byType(AppBar, skipOffstage: false).last),
      )!;
      await tester.pump(route.transitionDuration ~/ 2);
      expect(route.animation!.isCompleted, isFalse);
      expect(_editorFocusNode(tester).hasFocus, isFalse);
      await tester.pumpAndSettle();
      expect(route.animation!.isCompleted, isTrue);
      expect(_editorFocusNode(tester).hasFocus, isTrue);

      expect(paneState(tester), 'Peek');
      final pane = rectOf(tester, replyContextPane, 'the context pane');
      expect(pane.top, closeTo(52, 0.5), reason: 'pane starts under header');
      expect(pane.height, lessThanOrEqualTo(300.4 + 0.5), reason: 'Peek cap');
      expect(
        find.descendant(of: replyContextPane, matching: replyParentAuthorRow),
        findsOneWidget,
        reason: 'the parent author row is in the pane',
      );
      expect(
        _lineCount(
          contextParagraph(
            tester,
            'Long sentence 1 ',
            within: replyContextPane,
          ),
        ),
        4,
        reason: 'the parent text is clamped to 4 lines',
      );
      final handle = rectOf(tester, replyPaneHandle, 'the handle');
      expect(
        handle.top,
        closeTo(pane.bottom, 0.5),
        reason: 'handle under pane',
      );
      expect(handle.height, closeTo(48, 0.5));
      final editor = rectOf(tester, replyEditorPane, 'the editor pane');
      expect(
        editor.top,
        closeTo(handle.bottom, 0.5),
        reason: 'editor directly under the handle',
      );
      expect(editor.bottom, closeTo(851, 0.5), reason: 'editor to the bar');
      _expectScrollOffsetsZero(tester, 'after focus');

      // The keyboard opens: the editor follows it, nothing scrolls
      await stepKeyboardInset(tester, 300);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Peek');
      expect(
        rectOf(tester, replyEditorPane, 'the editor pane').bottom,
        closeTo(551, 0.5),
        reason: 'editor to the bar over the keyboard',
      );
      _expectScrollOffsetsZero(tester, 'after the keyboard inset grew');
    },
  );

  testWidgets(
    'the fade and the handle show only when the parent overflows 4 lines',
    (tester) async {
      final cases = <(String, ThreadViewComment, bool)>[
        ('overflowing parent', previewLongComment(), true),
        (
          'short parent, no images, no ancestors',
          ThreadViewComment(
            comment: previewCommentView(
              id: 'short',
              body: 'Short parent.',
              handle: 'short.commenter.test',
            ),
          ),
          false,
        ),
      ];
      for (final (label, comment, overflows) in cases) {
        await pumpReplyPanes(tester, comment: comment);
        expect(
          replyContextPane,
          findsOneWidget,
          reason: '$label: context pane',
        );
        final expected = overflows ? findsOneWidget : findsNothing;
        expect(replyContextFade, expected, reason: '$label: fade');
        expect(replyPaneHandle, expected, reason: '$label: handle');
      }
    },
  );

  testWidgets('a tap on a short parent that fits in Peek stays in Peek', (
    tester,
  ) async {
    await pumpReplyPanes(
      tester,
      comment: ThreadViewComment(
        comment: previewCommentView(
          id: 'short',
          body: 'Short parent.',
          handle: 'short.commenter.test',
        ),
      ),
    );
    final peekHeight = rectOf(tester, replyContextPane, 'Peek').height;

    await tester.tap(
      find.descendant(
        of: replyContextPane,
        matching: find.textContaining('Short parent.', findRichText: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      rectOf(tester, replyContextPane, 'after the tap').height,
      closeTo(peekHeight, 0.5),
      reason: 'the pane keeps its Peek height',
    );
    expect(replyPaneHandle, findsNothing, reason: 'no handle');
    expect(
      semanticsWithCustomAction(_showFullComment),
      findsNothing,
      reason: 'no Show full comment',
    );
  });

  testWidgets(
    'Peek enters Split by a tap on the clamped text or the handle, a drag '
    'past the midpoint, or a short fast fling; the parent tops the pane',
    (tester) async {
      final cases = <(String, Future<void> Function(double peekHeight))>[
        (
          'tap the clamped text',
          (_) => tester.tapAt(
            contextWordRect(tester, 'Long sentence 1 ', 'sentence 2 ').center,
          ),
        ),
        ('tap the handle', (_) => tester.tap(replyPaneHandle)),
        (
          'drag the handle down past the midpoint',
          (peekHeight) => _slowDrag(tester, (450.6 - peekHeight) / 2 + 40),
        ),
        (
          'fling the handle down a short way',
          (_) => tester.fling(replyPaneHandle, const Offset(0, 40), 1000),
        ),
        (
          'fling the handle down a short way at 450 dp/s',
          (_) => tester.fling(replyPaneHandle, const Offset(0, 40), 450),
        ),
      ];
      for (final (label, enterSplit) in cases) {
        await pumpReplyPanes(tester, comment: previewLongComment());
        expect(paneState(tester), 'Peek', reason: '$label: opens in Peek');
        final peekHeight = rectOf(tester, replyContextPane, label).height;

        await enterSplit(peekHeight);
        await tester.pumpAndSettle();

        expect(paneState(tester), 'Split', reason: label);
        final pane = rectOf(tester, replyContextPane, label);
        expect(pane.height, closeTo(450.6, 0.5), reason: '$label: 60%');
        expect(pane.top, closeTo(52, 0.5), reason: '$label: pane top');
        expect(
          rectOf(tester, replyParentAuthorRow, label).top,
          closeTo(52, 0.5),
          reason: '$label: the parent tops the pane',
        );
      }
    },
  );

  testWidgets('entering Split from a scrolled Peek puts the parent at the '
      'top of the pane', (tester) async {
    await pumpReplyPanes(
      tester,
      comment: previewLongComment(),
      size: const Size(320, 568),
      inset: 244,
    );
    expect(paneState(tester), 'Peek');
    expect(
      rectOf(tester, replyContextPane, 'the context pane').height,
      closeTo(70, 0.5),
      reason: 'Peek capped at 40% of 175',
    );
    final position = contextScrollPosition(tester);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0), reason: 'Peek scrolled');

    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();

    expect(paneState(tester), 'Split');
    expect(
      rectOf(tester, replyParentAuthorRow, 'the parent author row').top,
      closeTo(52, 0.5),
      reason: 'the parent tops the pane',
    );
  });

  testWidgets(
    'a tap on a spoiler, link or mention in the clamped text runs its own '
    'action and stays in Peek',
    (tester) async {
      final launcher = MockUrlLauncherPlatform();
      final previousLauncher = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = launcher;
      addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);

      final cases =
          <(String, String, Future<void> Function(ReplyScreenHarness))>[
            (
              'concealed spoiler',
              'xxxxxxx',
              (_) async {
                expect(
                  find.descendant(
                    of: replyContextPane,
                    matching: find.textContaining(
                      'Rosebud',
                      findRichText: true,
                    ),
                  ),
                  findsOneWidget,
                  reason: 'the spoiler is revealed',
                );
              },
            ),
            (
              'link',
              'example.org',
              (_) async {
                expect(launcher.launchedUrls, ['https://example.org/story']);
              },
            ),
            (
              'mention',
              '@alice.test',
              (harness) async {
                expect(find.text('profile:did:plc:alice'), findsOneWidget);
                harness.navigatorKey.currentState!.pop();
                await tester.pumpAndSettle();
              },
            ),
          ];
      for (final (label, target, expectAction) in cases) {
        final harness = await pumpReplyPanes(
          tester,
          comment: previewTappableComment(),
          mentionRoutes: true,
        );
        expect(paneState(tester), 'Peek', reason: '$label: opens in Peek');
        final peekHeight = rectOf(tester, replyContextPane, label).height;

        await tester.tapAt(
          contextWordRect(tester, 'See example.org', target).center,
        );
        await tester.pumpAndSettle();

        await expectAction(harness);
        expect(paneState(tester), 'Peek', reason: '$label: stays in Peek');
        expect(
          rectOf(tester, replyContextPane, label).height,
          closeTo(peekHeight, 0.5),
          reason: '$label: Peek height unchanged',
        );
      }
    },
  );

  testWidgets(
    'the handle returns Split to Peek by tap, drag past the midpoint or a '
    'short fast fling, resetting the context scroll; a short slow drag '
    'snaps back',
    (tester) async {
      final cases =
          <(String, String, Future<void> Function(double peekHeight), String)>[
            (
              'tap the handle',
              'Split',
              (_) => tester.tap(replyPaneHandle),
              'Peek',
            ),
            (
              'drag the handle up past the midpoint',
              'Split',
              (peekHeight) =>
                  _slowDrag(tester, -((450.6 - peekHeight) / 2 + 40)),
              'Peek',
            ),
            (
              'fling the handle up a short way',
              'Split',
              (_) => tester.fling(replyPaneHandle, const Offset(0, -40), 1000),
              'Peek',
            ),
            (
              'short drag down released before the midpoint',
              'Peek',
              (_) => _slowDrag(tester, 30),
              'Peek',
            ),
            (
              'short drag up released before the midpoint',
              'Split',
              (_) => _slowDrag(tester, -30),
              'Split',
            ),
          ];
      for (final (label, start, gesture, end) in cases) {
        await pumpReplyPanes(tester, comment: previewLongComment());
        final peekHeight = rectOf(tester, replyContextPane, label).height;
        if (start == 'Split') {
          await tester.tap(replyPaneHandle);
          await tester.pumpAndSettle();
          expect(paneState(tester), 'Split', reason: '$label: setup');
          contextScrollPosition(tester).jumpTo(100);
          await tester.pumpAndSettle();
        }

        await gesture(peekHeight);
        await tester.pumpAndSettle();

        expect(paneState(tester), end, reason: label);
        expect(
          rectOf(tester, replyContextPane, label).height,
          closeTo(end == 'Peek' ? peekHeight : 450.6, 0.5),
          reason: '$label: pane height',
        );
        if (end == 'Peek') {
          expect(
            contextScrollPosition(tester).pixels,
            0,
            reason: '$label: context scroll back at the top',
          );
        }
      }
    },
  );

  testWidgets(
    'a drag that ends with the pane already at Peek height brings back the '
    'clamped Peek: the fade and Show full comment',
    (tester) async {
      final cases =
          <(String, String, Future<void> Function(double peekHeight))>[
            (
              'from Split, a slow drag up by more than the span',
              'Split',
              (peekHeight) => _slowDrag(tester, -((450.6 - peekHeight) + 60)),
            ),
            (
              'from Peek, a drag up of 30',
              'Peek',
              (_) => _slowDrag(tester, -30),
            ),
          ];
      for (final (label, start, gesture) in cases) {
        await pumpReplyPanes(tester, comment: previewLongComment());
        final peekHeight = rectOf(tester, replyContextPane, label).height;
        if (start == 'Split') {
          await tester.tap(replyPaneHandle);
          await tester.pumpAndSettle();
          expect(paneState(tester), 'Split', reason: '$label: setup');
        }

        await gesture(peekHeight);
        await tester.pumpAndSettle();

        expect(paneState(tester), 'Peek', reason: label);
        expect(
          rectOf(tester, replyContextPane, label).height,
          closeTo(peekHeight, 0.5),
          reason: '$label: pane height',
        );
        expect(replyContextFade, findsOneWidget, reason: '$label: fade');
        expect(
          semanticsWithCustomAction(_showFullComment),
          findsOne,
          reason: '$label: Show full comment',
        );
      }
    },
  );

  for (final start in ['Peek', 'Split']) {
    testWidgets('equal pane heights: slow drag from $start switches state', (
      tester,
    ) async {
      await pumpReplyPanes(
        tester,
        comment: previewLongComment(),
        size: const Size(320, 568),
        inset: 260,
      );
      final height = tester.getSize(replyContextPane).height;
      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(tester.getSize(replyContextPane).height, closeTo(height, 0.5));
      if (start == 'Peek') {
        await tester.tap(replyPaneHandle);
        await tester.pumpAndSettle();
      }
      expect(paneState(tester), start);

      await _slowDrag(tester, start == 'Peek' ? 60 : -60);
      await tester.pumpAndSettle();

      expect(paneState(tester), start == 'Peek' ? 'Split' : 'Peek');
      expect(replyContextFade, start == 'Peek' ? findsNothing : findsOneWidget);
    });
  }

  testWidgets('releasing at Peek height resets the ancestor alignment scroll', (
    tester,
  ) async {
    await pumpReplyPanes(
      tester,
      comment: previewLongComment(),
      ancestors: previewAncestorChain(5),
      size: const Size(320, 568),
      inset: 244,
    );
    await tapEarlier(tester, '5 earlier');
    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Peek');
    expect(contextScrollPosition(tester).maxScrollExtent, greaterThan(0));

    final drag = await tester.startGesture(tester.getCenter(replyPaneHandle));
    await drag.moveBy(const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(contextScrollPosition(tester).pixels, greaterThan(0));
    await drag.moveBy(const Offset(0, -60));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();

    expect(paneState(tester), 'Peek');
    expect(contextScrollPosition(tester).pixels, 0);
    expect(
      tester.getTopLeft(replyParentAuthorRow).dy,
      closeTo(tester.getTopLeft(replyContextPane).dy, 0.5),
    );
  });

  testWidgets('in Peek, a drag down that comes back to Peek height keeps the '
      'pane following the finger', (tester) async {
    await pumpReplyPanes(tester, comment: previewLongComment());
    final peekHeight = rectOf(tester, replyContextPane, 'Peek').height;

    final gesture = await tester.startGesture(
      tester.getCenter(replyPaneHandle),
    );
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -200));
    await tester.pump();
    expect(
      rectOf(tester, replyContextPane, 'back at Peek').height,
      closeTo(peekHeight, 0.5),
      reason: 'the pane is back at Peek height',
    );
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();

    expect(
      rectOf(tester, replyContextPane, 'down again').height,
      closeTo(peekHeight + 30, 0.5),
      reason: 'the pane follows the finger down again',
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Peek');
  });

  testWidgets('entering Split keeps the caret of a long draft inside the '
      'editor viewport', (tester) async {
    final cases = <(String, Future<void> Function(double peekHeight))>[
      (
        'drag the handle down past the midpoint',
        (peekHeight) => _slowDrag(tester, (450.6 - peekHeight) / 2 + 40),
      ),
      ('tap the handle', (_) => tester.tap(replyPaneHandle)),
    ];
    final draft = [for (var i = 1; i <= 40; i++) 'Draft line $i'].join('\n');
    for (final (label, enterSplit) in cases) {
      await pumpReplyPanes(tester, comment: previewLongComment());
      await tester.enterText(find.byType(EditableText), draft);
      await tester.pumpAndSettle();
      final peekHeight = rectOf(tester, replyContextPane, label).height;

      await enterSplit(peekHeight);
      await tester.pumpAndSettle();

      expect(paneState(tester), 'Split', reason: label);
      final viewport = rectOf(tester, replyEditorViewport, '$label: viewport');
      final caret = _caretRect(tester, draft.length);
      expect(
        caret.top,
        greaterThanOrEqualTo(viewport.top - 0.5),
        reason: '$label: caret $caret below the viewport top $viewport',
      );
      expect(
        caret.bottom,
        lessThanOrEqualTo(viewport.bottom + 0.5),
        reason: '$label: caret $caret above the viewport bottom $viewport',
      );
    }
  });

  testWidgets(
    'a reply to a post shows the full PostCard in the pane in Split, and in '
    'Read for a post too short for a handle',
    (tester) async {
      // A long post: Peek has the handle, Split the full card
      await pumpReplyPanes(tester, post: previewPost(text: previewLongText));
      expect(paneState(tester), 'Peek');
      expect(replyPaneHandle, findsOneWidget);

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split');
      expect(
        find.descendant(of: replyContextPane, matching: find.byType(PostCard)),
        findsOneWidget,
        reason: 'Split: the PostCard is in the pane',
      );
      expect(
        rectOf(tester, replyContextPane, 'Split pane').height,
        closeTo(450.6, 0.5),
      );
      expect(
        contextScrollPosition(tester).maxScrollExtent,
        greaterThan(0),
        reason: 'the card taller than Split scrolls',
      );

      // A short post: no handle; Read shows the full card
      await pumpReplyPanes(tester, post: previewPost());
      expect(replyPaneHandle, findsNothing, reason: 'short post: no handle');
      await hideReplyKeyboard(tester);
      expect(replyDraftStrip, findsOneWidget, reason: 'short post: Read');
      expect(
        find.descendant(of: replyContextPane, matching: find.byType(PostCard)),
        findsOneWidget,
        reason: 'short post, Read: the PostCard is in the pane',
      );
    },
  );

  testWidgets('edit mode shows the editor alone, from the header to the bar '
      'while focused and to the bottom of the view when not', (tester) async {
    await pumpReplyPanes(
      tester,
      editing: previewCommentView(
        id: 'mine',
        body: 'My comment to edit.',
        handle: 'me.test',
      ),
    );
    expect(_editorFocusNode(tester).hasFocus, isTrue, reason: 'autofocus');

    expect(replyContextPane, findsNothing, reason: 'no context pane');
    expect(replyPaneHandle, findsNothing, reason: 'no handle');
    final focused = rectOf(tester, replyEditorPane, 'focused editor pane');
    expect(focused.top, closeTo(52, 0.5), reason: 'under the header');
    expect(focused.bottom, closeTo(851, 0.5), reason: 'to the bar top');

    _editorFocusNode(tester).unfocus();
    await tester.pumpAndSettle();

    final unfocused = rectOf(tester, replyEditorPane, 'unfocused editor pane');
    expect(unfocused.top, closeTo(52, 0.5), reason: 'under the header');
    expect(unfocused.bottom, closeTo(900, 0.5), reason: 'to the view bottom');
  });
  for (final mode in ['edit', 'reply with heading strip']) {
    testWidgets('short landscape keeps a hit-testable editor in $mode', (
      tester,
    ) async {
      final editing = mode == 'edit';
      await pumpReplyPanes(
        tester,
        editing: editing
            ? previewCommentView(id: 'mine', body: 'Edit me', handle: 'me.test')
            : null,
        comment: editing ? null : previewLongComment(),
        size: const Size(568, 320),
        textScale: 2,
        inset: 180,
      );
      if (!editing) {
        await tester.tap(button('Heading'));
        await tester.pumpAndSettle();
        expect(button('Heading 1'), findsOneWidget);
      }

      final header = tester.getRect(find.byType(AppBar));
      final bar = tester.getRect(find.byType(FormattingToolbar));
      expect(bar.bottom, closeTo(320 - 180, 0.5));
      final visible = tester
          .getRect(replyEditorViewport)
          .intersect(Rect.fromLTRB(0, header.bottom, 568, bar.top));
      expect(visible.isEmpty, isFalse, reason: 'visible editor: $visible');
      expect(
        tester.hitTestOnBinding(visible.center).path.map((hit) => hit.target),
        contains(tester.renderObject(replyEditorPane)),
      );
    });
  }

  testWidgets('landscape keeps both panes and actions clear of cutouts', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(left: 46, right: 24);
    tester.view.viewPadding = tester.view.padding;
    await pumpReplyPanes(
      tester,
      comment: previewLongComment(),
      size: const Size(840, 400),
    );
    for (final item in [
      replyContextPane,
      replyEditorPane,
      find.byType(FormattingToolbar),
    ]) {
      final rect = tester.getRect(item);
      expect(rect.left, greaterThanOrEqualTo(46));
      expect(rect.right, lessThanOrEqualTo(816));
    }
  });

  testWidgets(
    'keyboard inset frames rebuild neither pane in Peek or Split while the '
    'panes follow the inset, and each pane is a RepaintBoundary',
    (tester) async {
      for (final state in ['Peek', 'Split']) {
        tester.view.viewPadding = const FakeViewPadding(bottom: 24);
        tester.view.padding = const FakeViewPadding(bottom: 24);
        final contextAtStart = ReplyPaneBuildCounts.context;
        final editorAtStart = ReplyPaneBuildCounts.editor;
        await pumpReplyPanes(tester, comment: previewLongComment());
        expect(
          ReplyPaneBuildCounts.context,
          greaterThan(contextAtStart),
          reason: '$state: the context pane counts its build on mount',
        );
        expect(
          ReplyPaneBuildCounts.editor,
          greaterThan(editorAtStart),
          reason: '$state: the editor pane counts its build on mount',
        );
        if (state == 'Split') {
          await tester.tap(replyPaneHandle);
          await tester.pumpAndSettle();
        }
        expect(paneState(tester), state);
        final contextBuilds = ReplyPaneBuildCounts.context;
        final editorBuilds = ReplyPaneBuildCounts.editor;

        // 0 -> 300 across 10 frames, one pump each
        tester.view.padding = FakeViewPadding.zero;
        await stepKeyboardInset(tester, 300);

        expect(
          ReplyPaneBuildCounts.context,
          contextBuilds,
          reason: '$state: context pane builds across the inset frames',
        );
        expect(
          ReplyPaneBuildCounts.editor,
          editorBuilds,
          reason: '$state: editor pane builds across the inset frames',
        );
        await tester.pumpAndSettle();
        expect(
          (ReplyPaneBuildCounts.context, ReplyPaneBuildCounts.editor),
          (contextBuilds, editorBuilds),
          reason: '$state: pane builds once the inset settled',
        );
        expect(paneState(tester), state);
        expect(
          rectOf(tester, replyEditorPane, '$state: editor pane').bottom,
          closeTo(551, 0.5),
          reason: '$state: the editor pane follows the inset to the bar',
        );
        if (state == 'Split') {
          expect(
            rectOf(tester, replyContextPane, 'Split pane').height,
            closeTo(270.6, 0.5),
            reason: 'Split: 60% of 451',
          );
        }
        expect(
          tester.widget(replyContextPane),
          isA<RepaintBoundary>(),
          reason: '$state: the context pane key is on a RepaintBoundary',
        );
        expect(
          tester.widget(replyEditorPane),
          isA<RepaintBoundary>(),
          reason: '$state: the editor pane key is on a RepaintBoundary',
        );
      }
    },
  );

  testWidgets(
    'space rules: Peek is capped at 40% and scrolls, Split clamps to the '
    "editor's 3 lines, and text scale 2.0 keeps 3 lines",
    (tester) async {
      final cases =
          <
            (
              String,
              Size,
              double inset,
              double textScale,
              String state,
              double minViewport,
              void Function(String label)? more,
            )
          >[
            (
              '320x568 inset 244',
              const Size(320, 568),
              244,
              1,
              'Peek',
              67.2,
              (label) {
                expect(
                  rectOf(tester, replyContextPane, label).height,
                  closeTo(70, 0.5),
                  reason: '$label: Peek capped at 40% of 175',
                );
                expect(
                  contextScrollPosition(tester).maxScrollExtent,
                  greaterThan(0),
                  reason: '$label: the capped pane scrolls',
                );
              },
            ),
            (
              '320x568 inset 244 Split',
              const Size(320, 568),
              244,
              1,
              'Split',
              67.2,
              (label) {
                final pane = rectOf(tester, replyContextPane, label);
                final editor = rectOf(tester, replyEditorPane, label);
                expect(
                  pane.height,
                  lessThan(105), // 60% of 175
                  reason: '$label: the pane gives way to the 3-line editor',
                );
                expect(
                  pane.height + editor.height,
                  closeTo(175, 0.5),
                  reason: '$label: pane and editor share the 175 available',
                );
                final author = rectOf(tester, replyParentAuthorRow, label);
                expect(
                  author.top,
                  greaterThanOrEqualTo(pane.top - 0.5),
                  reason: '$label: author row $author inside the pane $pane',
                );
                expect(
                  author.bottom,
                  lessThanOrEqualTo(pane.bottom + 0.5),
                  reason: '$label: author row $author inside the pane $pane',
                );
              },
            ),
            (
              '400x800 text scale 2.0',
              const Size(400, 800),
              0,
              2,
              'Peek',
              134.4,
              null,
            ),
          ];
      for (final (label, size, inset, textScale, state, minViewport, more)
          in cases) {
        await pumpReplyPanes(
          tester,
          comment: previewLongComment(),
          size: size,
          inset: inset,
          textScale: textScale,
        );
        if (state == 'Split') {
          await tester.tap(replyPaneHandle);
          await tester.pumpAndSettle();
        }

        expect(tester.takeException(), isNull, reason: '$label: no errors');
        expect(paneState(tester), state, reason: label);
        expect(
          rectOf(tester, replyEditorViewport, label).height,
          greaterThanOrEqualTo(minViewport),
          reason: '$label: the editor shows at least 3 lines',
        );
        more?.call(label);
      }
    },
  );

  testWidgets('320x568 with a 24dp status bar keeps the parent author and '
      'three editor lines as the keyboard resizes', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 24);
    await pumpReplyPanes(
      tester,
      comment: previewLongComment(),
      size: const Size(320, 568),
    );

    // At inset 260 the body has 183dp: enough for the author and editor,
    // but not the 48dp handle. Restoring the handle must not cause a loop.
    for (final inset in [260.0, 200.0, 260.0]) {
      await stepKeyboardInset(tester, inset);
      await tester.pumpAndSettle(
        const Duration(milliseconds: 16),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 2),
      );
      expect(tester.takeException(), isNull);
      final label = 'inset $inset';
      final pane = rectOf(tester, replyContextPane, label);
      final author = rectOf(tester, replyParentAuthorRow, label);
      expect(pane.top, closeTo(76, 0.5), reason: label);
      expect(author.top, greaterThanOrEqualTo(pane.top - 0.5), reason: label);
      expect(
        author.bottom,
        lessThanOrEqualTo(pane.bottom + 0.5),
        reason: label,
      );
      final editor = rectOf(tester, replyEditorViewport, label);
      expect(editor.height, greaterThanOrEqualTo(67.2), reason: label);
      expect(editor.top, greaterThanOrEqualTo(pane.bottom), reason: label);
      expect(editor.bottom, lessThanOrEqualTo(568 - inset - 49), reason: label);
      if (inset == 200) {
        expect(replyPaneHandle, findsOneWidget, reason: 'the handle returns');
      }
    }
  });

  testWidgets('Split shrinks to the author row when the handle no longer '
      'fits and returns when the keyboard shrinks', (tester) async {
    await pumpReplyPanes(
      tester,
      comment: previewLongComment(),
      size: const Size(400, 600),
      inset: 200,
    );
    expect(paneState(tester), 'Peek');
    final authorHeight = tester.getSize(replyParentAuthorRow).height;
    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Split');
    final splitHeight = tester.getSize(replyContextPane).height;

    await stepKeyboardInset(tester, 334);
    await tester.pumpAndSettle();
    expect(replyPaneHandle, findsNothing);
    expect(tester.getSize(replyContextPane).height, closeTo(authorHeight, 0.5));

    await stepKeyboardInset(tester, 200);
    await tester.pumpAndSettle();
    expect(replyPaneHandle, findsOneWidget);
    expect(paneState(tester), 'Split');
    expect(tester.getSize(replyContextPane).height, closeTo(splitHeight, 0.5));
  });

  testWidgets('losing the handle during a drag restores Peek height', (
    tester,
  ) async {
    await pumpReplyPanes(
      tester,
      comment: previewLongComment(),
      size: const Size(400, 600),
      inset: 100,
    );
    final height = tester.getSize(replyContextPane).height;
    final gesture = await tester.startGesture(
      tester.getCenter(replyPaneHandle),
    );
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    expect(tester.getSize(replyContextPane).height, greaterThan(height));
    await stepKeyboardInset(tester, 399);
    await tester.pumpAndSettle();
    expect(replyPaneHandle, findsNothing);
    await gesture.up();
    await stepKeyboardInset(tester, 100);
    await tester.pumpAndSettle();
    expect(tester.getSize(replyContextPane).height, closeTo(height, 0.5));
  });

  testWidgets('when the keyboard leaves no room for the author row, the pane '
      'and the handle hide, the context selection clears and the editor '
      'keeps 3 lines; shrinking it brings them back in Peek, and closing it '
      'enters Read', (tester) async {
    await pumpReplyPanes(
      tester,
      comment: previewLongComment(),
      size: const Size(400, 600),
    );
    expect(replyContextPane, findsOneWidget, reason: 'pane before the inset');
    expect(replyPaneHandle, findsOneWidget, reason: 'handle before the inset');
    await tester.longPressAt(
      contextWordRect(tester, 'Long sentence 1 ', 'sentence').center,
    );
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget, reason: 'a context selection');

    // Exactly the editor's 100 remain.
    await stepKeyboardInset(tester, 399);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(replyContextPane, findsNothing, reason: 'the pane hides');
    expect(replyPaneHandle, findsNothing, reason: 'the handle hides');
    expect(_selectionHandles, findsNothing, reason: 'selection handles');
    expect(find.text('Copy'), findsNothing, reason: 'selection menu');
    expect(find.text('Select all'), findsNothing, reason: 'selection menu');
    expect(
      rectOf(tester, replyEditorViewport, 'editor viewport').height,
      greaterThanOrEqualTo(67.2),
      reason: 'the editor shows at least 3 lines in the 100 left',
    );

    // The keyboard shrinks but stays up, leaving room for the author row
    await stepKeyboardInset(tester, 200);
    await tester.pumpAndSettle();

    expect(replyContextPane, findsOneWidget, reason: 'the pane returns');
    expect(replyPaneHandle, findsOneWidget, reason: 'the handle returns');
    expect(paneState(tester), 'Peek', reason: 'the pane returns in Peek');

    await stepKeyboardInset(tester, 0);
    await tester.pumpAndSettle();

    expect(replyDraftStrip, findsOneWidget, reason: 'keyboard closed: Read');
    expect(replyContextPane, findsOneWidget, reason: 'the pane in Read');
    expect(replyPaneHandle, findsNothing, reason: 'no handle in Read');
  });

  toolbarTest(
    'rule 5: when even the 3-line editor cannot fit, the content above the '
    'bar scrolls as one column that reaches the whole editor',
    (tester) async {
      final cases =
          <
            (
              String,
              Future<void> Function(),
              double,
              double,
              Future<void> Function(String label)?,
            )
          >[
            (
              '844x390 text scale 2.0 inset 180',
              () => pumpReplyPanes(
                tester,
                comment: _longCommentWithoutDid(),
                size: const Size(844, 390),
                textScale: 2,
                inset: 180,
              ),
              134.4,
              210,
              (label) async {
                // Closing the keyboard leaves room for the editor, the handle
                // and the author row: the column gives way to the panes
                await stepKeyboardInset(tester, 0);
                await tester.pumpAndSettle();
                expect(
                  tester.takeException(),
                  isNull,
                  reason: '$label: closed',
                );
                expect(
                  find.ancestor(
                    of: replyEditorPane,
                    matching: find.byType(SingleChildScrollView),
                  ),
                  findsNothing,
                  reason: '$label, keyboard closed: no single column',
                );
                expect(
                  replyContextPane,
                  findsOneWidget,
                  reason: '$label, keyboard closed: the context pane is back',
                );
              },
            ),
            (
              '320x568 inset 260, heading strip, an image and a preparing tile',
              () async {
                final images = _ReplyImages();
                await pumpReplyPanes(
                  tester,
                  comment: _longCommentWithoutDid(),
                  size: const Size(320, 568),
                  imagePreparer: images.preparer,
                );
                await images.attachReady(tester);
                await images.startPreparing(tester);
                await tester.showKeyboard(find.byType(EditableText));
                await pumpFrames(tester);
                await stepKeyboardInset(tester, 260);
                await pumpFrames(tester);
                // Heading may sit past the bar's scrolled edge at 320 wide,
                // and the preparing spinner never settles
                await tester.ensureVisible(button('Heading'));
                await pumpFrames(tester);
                await tester.tap(button('Heading'));
                await pumpFrames(tester);
                expect(
                  button('Heading 1'),
                  findsOneWidget,
                  reason: 'setup: the heading strip is open',
                );
                expect(
                  find.byKey(_preparingTile),
                  findsOneWidget,
                  reason: 'setup: the preparing tile shows',
                );
              },
              67.2,
              308,
              (label) async {
                expect(
                  button('Heading 1'),
                  findsNothing,
                  reason: '$label: column scroll closes the heading strip',
                );
              },
            ),
            (
              '400x600 inset 400, one pixel short of the editor minimum',
              () => pumpReplyPanes(
                tester,
                comment: _longCommentWithoutDid(),
                size: const Size(400, 600),
                inset: 400,
              ),
              67.2,
              200,
              (label) async {
                expect(
                  find.ancestor(
                    of: replyNsfwToggle,
                    matching: _outerVerticalScrollable(
                      tester,
                      replyEditorViewport,
                    ),
                  ),
                  findsNothing,
                  reason: '$label: NSFW stays outside the scrolling column',
                );
              },
            ),
          ];
      for (final (label, setUp, minViewport, keyboardTop, afterwards)
          in cases) {
        await setUp();

        expect(tester.takeException(), isNull, reason: '$label: no overflow');
        final viewport = rectOf(tester, replyEditorViewport, label);
        expect(
          viewport.height,
          greaterThanOrEqualTo(minViewport),
          reason: '$label: the editor keeps 3 lines',
        );
        final header = rectOf(tester, find.byType(AppBar), '$label: header');
        expect(header.top, closeTo(0, 0.5), reason: '$label: header shows');
        final bar = rectOf(
          tester,
          find.byType(FormattingToolbar),
          '$label: the bar',
        );
        expect(
          bar.bottom,
          closeTo(keyboardTop, 0.5),
          reason: '$label: the bar sits on the keyboard',
        );

        final column = _outerVerticalScrollable(tester, replyEditorViewport);
        final columnRect = tester.getRect(column);
        expect(
          columnRect.top,
          greaterThanOrEqualTo(header.bottom - 0.5),
          reason: '$label: the column $columnRect is under the header',
        );
        expect(
          columnRect.bottom,
          lessThanOrEqualTo(bar.top + 0.5),
          reason: '$label: the column $columnRect is above the bar $bar',
        );
        final position = tester.state<ScrollableState>(column).position;
        expect(
          position.maxScrollExtent,
          greaterThan(0),
          reason: '$label: the column scrolls',
        );
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        expect(
          rectOf(tester, replyEditorViewport, label).bottom,
          lessThanOrEqualTo(
            rectOf(tester, find.byType(FormattingToolbar), label).top + 0.5,
          ),
          reason: '$label: scrolled to the end, the editor is above the bar',
        );
        await afterwards?.call(label);
      }
    },
  );

  testWidgets('an attached image and the preparing tile sit between the '
      'editor pane and the bar, and the strip stays below the editor pane '
      'unfocused', (tester) async {
    final images = _ReplyImages();
    await pumpReplyPanes(
      tester,
      comment: _longCommentWithoutDid(),
      imagePreparer: images.preparer,
    );
    await images.attachReady(tester);
    await tester.showKeyboard(find.byType(EditableText));
    await pumpFrames(tester);

    void expectBetweenEditorAndBar(Finder finder, String what) {
      final rect = rectOf(tester, finder, what);
      final editor = rectOf(tester, replyEditorPane, 'the editor pane');
      final bar = rectOf(tester, find.byType(FormattingToolbar), 'the bar');
      expect(
        rect.top,
        greaterThanOrEqualTo(editor.bottom - 0.5),
        reason: '$what $rect below the editor pane $editor',
      );
      expect(
        rect.bottom,
        lessThanOrEqualTo(bar.top + 0.5),
        reason: '$what $rect above the bar $bar',
      );
    }

    final strip = find.byType(ImageAttachmentStrip);
    expectBetweenEditorAndBar(strip, 'the attachment strip');

    await images.startPreparing(tester);
    await tester.showKeyboard(find.byType(EditableText));
    await pumpFrames(tester);
    expectBetweenEditorAndBar(find.byKey(_preparingTile), 'the preparing tile');

    tester.widget<EditableText>(find.byType(EditableText)).focusNode.unfocus();
    await pumpFrames(tester);
    expect(find.byType(FormattingToolbar), findsNothing, reason: 'unfocused');
    final stripRect = rectOf(tester, strip, 'the unfocused strip');
    expect(
      stripRect.top,
      greaterThanOrEqualTo(
        rectOf(tester, replyEditorPane, 'the editor pane').bottom - 0.5,
      ),
      reason: 'unfocused: the strip $stripRect is below the editor pane',
    );
    expect(
      stripRect.bottom,
      lessThanOrEqualTo(900.5),
      reason: 'unfocused: the strip $stripRect is on screen',
    );
  });
}

/// Every scrollable in the context pane and in the editor pane is at 0.
void _expectScrollOffsetsZero(WidgetTester tester, String when) {
  for (final (name, pane) in [
    ('context pane', replyContextPane),
    ('editor pane', replyEditorPane),
  ]) {
    expect(pane, findsOneWidget, reason: name);
    final scrollables = find.descendant(
      of: pane,
      matching: find.byType(Scrollable),
    );
    for (final element in scrollables.evaluate()) {
      final state = (element as StatefulElement).state as ScrollableState;
      expect(state.position.pixels, 0, reason: '$name scroll offset $when');
    }
  }
}

/// Drags the handle by [dy] over 2 seconds: well under 300 dp/s.
Future<void> _slowDrag(WidgetTester tester, double dy) => tester.timedDrag(
  replyPaneHandle,
  Offset(0, dy),
  const Duration(seconds: 2),
);

/// The reply editor's focus node.
FocusNode _editorFocusNode(WidgetTester tester) =>
    tester.widget<EditableText>(find.byType(EditableText)).focusNode;

/// The global rect of the editor's caret at [offset].
Rect _caretRect(WidgetTester tester, int offset) {
  final editable = tester
      .state<EditableTextState>(find.byType(EditableText))
      .renderEditable;
  final local = editable.getLocalRectForCaret(TextPosition(offset: offset));
  return local.shift(editable.localToGlobal(Offset.zero));
}

/// The number of lines [paragraph] lays out (at most its maxLines).
int _lineCount(RenderParagraph paragraph) {
  final plain = paragraph.text.toPlainText(includeSemanticsLabels: false);
  return paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: plain.length),
      )
      .map((box) => box.top.round())
      .toSet()
      .length;
}

const _preparingTile = Key('image-attachment-preparing');

/// [previewLongComment] by an author with no DID, whose avatar is then a
/// plain circle: a default-avatar fetch would reach the platform cache
/// plugins during the image tests' real file IO.
ThreadViewComment _longCommentWithoutDid() => ThreadViewComment(
  comment: previewCommentView(
    id: 'long',
    body: previewLongText,
    handle: 'long.commenter.test',
    did: '',
  ),
);

/// The Material selection handles' painters, linked or not, except those
/// faded to zero opacity: the focused editor keeps a hidden caret handle.
final _selectionHandles = find.byElementPredicate((element) {
  final widget = element.widget;
  if (widget is! CustomPaint ||
      widget.painter.runtimeType.toString() != '_TextSelectionHandlePainter') {
    return false;
  }
  var faded = false;
  element.visitAncestorElements((ancestor) {
    final ancestorWidget = ancestor.widget;
    if (ancestorWidget is FadeTransition && ancestorWidget.opacity.value == 0) {
      faded = true;
      return false;
    }
    return true;
  });
  return !faded;
});

/// The outermost vertical Scrollable around [finder].
Finder _outerVerticalScrollable(WidgetTester tester, Finder finder) {
  final vertical = find.ancestor(
    of: finder,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );
  expect(vertical, findsAtLeast(1), reason: 'a vertical Scrollable');
  return vertical.last;
}

/// A fake library picker over temp files, and a preparer whose conversions
/// wait until the test ends: a PNG attaches at once, a HEIC stays preparing.
class _ReplyImages {
  _ReplyImages() {
    final original = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = picker;
    addTearDown(() => ImagePickerPlatform.instance = original);
    addTearDown(() {
      files.deleteSync(recursive: true);
      conversions.deleteSync(recursive: true);
    });
  }

  final picker = FakePostImagePicker();
  final files = Directory.systemTemp.createTempSync('reply_panes_images');
  final conversions = Directory.systemTemp.createTempSync(
    'reply_panes_conversions',
  );
  final encoder = RecordingImageEncoder([tinyJpeg4x3])
    ..gate = Completer<void>();
  late final preparer = ImagePreparer(
    encoder: encoder,
    temporaryDirectory: () async => conversions,
  );

  String _write(String name, List<int> bytes) {
    final path = '${files.path}/$name';
    File(path).writeAsBytesSync(bytes);
    return path;
  }

  /// Attaches a PNG, which needs no conversion.
  Future<void> attachReady(WidgetTester tester) => pickReplyImages(
    tester,
    picker,
    [_write('a.png', tinyPng4x3)],
    until: () =>
        find.byKey(const Key('image-attachment-tile-0')).evaluate().isNotEmpty,
  );

  /// Picks a HEIC, whose conversion waits on the encoder's gate.
  Future<void> startPreparing(WidgetTester tester) => pickReplyImages(
    tester,
    picker,
    [_write('b.heic', headerBytes(ftyp('heic'), padTo: 64))],
    until: () => encoder.requests.isNotEmpty,
  );
}

const _showFullComment = CustomSemanticsAction(label: 'Show full comment');
