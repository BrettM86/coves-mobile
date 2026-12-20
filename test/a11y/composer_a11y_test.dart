import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/screens/home/create_post_screen.dart';
import 'package:coves_flutter/widgets/composer/formatting_toolbar.dart';
import 'package:coves_flutter/widgets/separated_selection_area.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../screens/compose/reply_panes_test_helpers.dart' show replyDraftStrip;
import '../test_helpers/create_post_harness.dart' as create_post;
import '../test_helpers/reply_screen_harness.dart';
import '../test_helpers/semantics_helpers.dart';
import 'a11y_helpers.dart';

void usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  group('B14 reply composer', () {
    late ReplyScreenHarness harness;
    late List<String> submitted;

    setUp(() {
      harness = ReplyScreenHarness();
      submitted = [];
    });

    tearDown(() => harness.dispose());

    Future<void> pumpReply(WidgetTester tester) async {
      usePhoneViewport(tester);
      await harness.pumpBase(tester);
      await harness.pushReply(
        tester,
        comment: harness.threadComment(
          'at://did:plc:test/social.coves.community.comment/c1',
        ),
        onSubmit: (content, facets, embed, {required isNsfw}) async =>
            submitted.add(content),
      );
    }

    Finder addImage() => find.bySemanticsLabel('Add image');

    testWidgets('Add image is at least 48x48 and opens the source sheet', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpReply(tester);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
        reason: 'the bar shows only while the editor is focused',
      );

      expect(
        tester.getSemantics(addImage()),
        isSemantics(isButton: true, hasTapAction: true),
      );
      expectTapTargetAtLeast48(tester, addImage());

      activateBySemantics(tester, addImage());
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsOneWidget);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsNothing);

      // The bar shows only while the editor is focused
      await tester.showKeyboard(find.byType(EditableText));
      await tester.pumpAndSettle();
      // A finger near the corner of the 48x48 area, outside the 24x24
      // glyph, opens the sheet too
      await tapInsideAddedArea(
        tester,
        addImage(),
        oldBounds: Rect.fromCenter(
          center: tester.getCenter(addImage()),
          width: 24,
          height: 24,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsOneWidget);

      handle.dispose();
    });

    testWidgets('passes the labelled tap-target guideline, and the text field '
        'and Send stay exposed and usable', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpReply(tester);

      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      expect(
        tester.getSemantics(find.byType(EditableText)),
        isSemantics(isTextField: true),
      );
      await tester.enterText(find.byType(TextField), 'A reply');
      await tester.pump();
      activateBySemantics(tester, replySendControl);
      await tester.pumpAndSettle();
      expect(submitted, ['A reply']);

      handle.dispose();
    });

    testWidgets('F9 the NSFW header control does not overflow at 2x text on a '
        '360-wide screen', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await harness.pumpBase(tester);
      await harness.pushReply(
        tester,
        comment: harness.threadComment(
          'at://did:plc:test/social.coves.community.comment/c1',
        ),
        onSubmit: (content, facets, embed, {required isNsfw}) async {},
      );

      final overflows = <String>[];
      for (
        Object? error = tester.takeException();
        error != null;
        error = tester.takeException()
      ) {
        overflows.add(error.toString());
      }
      expect(overflows, isEmpty, reason: 'layout errors while rendering');
      expect(find.text('NSFW'), findsOneWidget);
    });

    /// The reply field is focused and the keyboard is up.
    void expectEditorFocused(WidgetTester tester, {required String reason}) {
      final editable = find.byType(EditableText);
      expect(
        tester.widget<EditableText>(editable).focusNode.hasFocus,
        isTrue,
        reason: reason,
      );
      expect(tester.testTextInput.isVisible, isTrue, reason: reason);
    }

    testWidgets('tapping the context pane\'s text or its blank space keeps '
        'the reply field focused', (tester) async {
      await pumpReply(tester);
      expectEditorFocused(tester, reason: 'the reply field autofocuses');

      final parentText = find.text(
        'Parent comment for '
        'at://did:plc:test/social.coves.community.comment/c1',
      );
      await tester.tap(parentText);
      await tester.pump();
      expectEditorFocused(tester, reason: 'after tapping the parent text');

      // Past the double-tap timeout, so the next tap is a fresh single tap.
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

      // The context preview's left padding, level with the parent text:
      // inside the selectable context region, on no text.
      final textRect = tester.getRect(parentText);
      final blank = Offset(textRect.left - 10, textRect.center.dy);
      final region = tester.getRect(find.byType(SeparatedSelectionArea));
      expect(region.contains(blank), isTrue, reason: 'inside the context');
      for (final paragraph
          in find
              .descendant(
                of: find.byType(SeparatedSelectionArea),
                matching: find.byType(RichText),
              )
              .evaluate()) {
        final box = paragraph.renderObject! as RenderBox;
        expect(
          (box.localToGlobal(Offset.zero) & box.size).contains(blank),
          isFalse,
          reason: 'the blank spot must not be on any text',
        );
      }
      await tester.tapAt(blank);
      await tester.pump();
      expectEditorFocused(tester, reason: 'after tapping blank context space');
    });

    Finder hideKeyboard() => find.bySemanticsLabel('Hide keyboard');

    // Reply mode dismisses into Read; edit mode only unfocuses
    for (final (mode, open, reads)
        in <(String, Future<void> Function(WidgetTester), bool)>[
          ('reply', pumpReply, true),
          (
            'edit',
            (tester) async {
              usePhoneViewport(tester);
              await harness.pumpBase(tester);
              await harness.pushEdit(
                tester,
                comment: harness
                    .threadComment(
                      'at://did:plc:testuser/social.coves.community.comment/e1',
                    )
                    .comment,
              );
            },
            false,
          ),
        ]) {
      final outcome = reads ? 'into Read' : 'back to the unfocused bar';
      testWidgets('$mode mode: Hide keyboard is at least 48x48 and dismisses '
          'the keyboard $outcome', (tester) async {
        /// Whether the editor, hidden or not, has focus.
        bool editorHasFocus() => tester
            .widget<EditableText>(
              find.byType(EditableText, skipOffstage: false),
            )
            .focusNode
            .hasFocus;

        final handle = tester.ensureSemantics();
        await open(tester);
        expectEditorFocused(tester, reason: 'the field autofocuses');
        expect(find.byType(FormattingToolbar), findsOneWidget);

        expect(hideKeyboard(), findsOneWidget);
        expectTapTargetAtLeast48(tester, hideKeyboard());

        activateBySemantics(tester, hideKeyboard());
        await tester.pumpAndSettle();

        expect(editorHasFocus(), isFalse);
        expect(hideKeyboard(), findsNothing);
        expect(find.byType(FormattingToolbar), findsNothing);
        expect(replyDraftStrip, reads ? findsOneWidget : findsNothing);

        // A finger near the corner of the 48x48 area, outside the 24x24
        // glyph, must dismiss the keyboard too. Read is left by its strip.
        if (reads) {
          await tester.tap(replyDraftStrip);
        } else {
          await tester.showKeyboard(find.byType(EditableText));
        }
        await tester.pumpAndSettle();
        expectEditorFocused(tester, reason: 'refocused before the corner tap');
        await tapInsideAddedArea(
          tester,
          hideKeyboard(),
          oldBounds: Rect.fromCenter(
            center: tester.getCenter(hideKeyboard()),
            width: 24,
            height: 24,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          editorHasFocus(),
          isFalse,
          reason: 'a tap in the padding around the glyph hides the keyboard',
        );
        expect(replyDraftStrip, reads ? findsOneWidget : findsNothing);

        handle.dispose();
      });
    }
  });

  testWidgets('B15 create post NSFW switch is announced with its visible '
      'label and toggles', (tester) async {
    final handle = tester.ensureSemantics();
    usePhoneViewport(tester);
    final auth = create_post.FakeAuthProvider();
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const CreatePostScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(Switch));
    await tester.pumpAndSettle();

    final toggle = find.byType(Switch);
    final node = tester.getSemantics(toggle);
    expect(node.label, 'NSFW');
    expect(
      node,
      isSemantics(hasToggledState: true, isToggled: false, hasTapAction: true),
    );
    expect(
      announcedLabels(tester, toggle).where((label) => label.contains('NSFW')),
      ['NSFW'],
      reason: 'the visible label must not be announced as a separate node',
    );

    activateBySemantics(tester, toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(
      tester.getSemantics(toggle),
      isSemantics(hasToggledState: true, isToggled: true),
    );

    handle.dispose();
  });

  testWidgets('B15 create post NSFW switch is at least 48x48 on screen and a '
      'tap near its edge toggles it', (tester) async {
    usePhoneViewport(tester);
    final auth = create_post.FakeAuthProvider();
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const CreatePostScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(Switch));
    await tester.pumpAndSettle();

    final toggle = find.byType(Switch);
    // The on-screen bounds, after any transform the switch sits under.
    final onScreen = tester.getRect(toggle);
    expect(
      onScreen.width >= 48 && onScreen.height >= 48,
      isTrue,
      reason:
          'the on-screen switch must be at least 48x48, found '
          '${onScreen.size}',
    );

    // Old bounds: the Material switch box (60x48) scaled by 0.8.
    await tapInsideAddedArea(
      tester,
      toggle,
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(toggle),
        width: 48,
        height: 38.4,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
  });
}
