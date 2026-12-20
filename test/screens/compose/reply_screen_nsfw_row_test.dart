// NSFW is a single header switch, never a row in the composer body.
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/screens/compose/reply/reply_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../widgets/composer/formatting_toolbar_test_helpers.dart'
    show toolbarTest;
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';

final _nsfw = find.semantics.byLabel('NSFW');

void _expectHeaderSwitch(WidgetTester tester, bool toggled) {
  final appBar = find.byType(AppBar);
  expect(
    find.descendant(of: appBar, matching: replyNsfwToggle),
    findsOneWidget,
  );
  expect(find.byKey(const ValueKey('replyNsfwRow')), findsNothing);
  expect(find.byType(Switch), findsOneWidget);
  expect(
    find.descendant(of: appBar, matching: find.byType(Switch)),
    findsOneWidget,
  );
  final target = tester.getSize(replyNsfwToggle);
  expect(target.width, greaterThanOrEqualTo(48));
  expect(target.height, greaterThanOrEqualTo(48));
  expect(_nsfw, findsOne);
  expect(
    _nsfw.evaluate().single,
    isSemantics(
      label: 'NSFW',
      hasToggledState: true,
      isToggled: toggled,
      hasTapAction: true,
    ),
  );
}

void main() {
  toolbarTest('Peek and Read share the header switch; the context meets '
      'the editor or draft strip directly', (tester) async {
    await pumpReplyPanes(
      tester,
      comment: ThreadViewComment(
        comment: previewCommentView(
          id: 'short',
          body: 'Short parent.',
          handle: 'short.commenter.test',
        ),
      ),
      inset: 300,
    );
    _expectHeaderSwitch(tester, false);
    expect(replyPaneHandle, findsNothing);
    expect(
      tester.getRect(replyContextPane).bottom,
      closeTo(tester.getRect(replyEditorPane).top, 0.5),
    );
    tester.semantics.tap(_nsfw);
    await tester.pumpAndSettle();
    _expectHeaderSwitch(tester, true);

    await hideReplyKeyboard(tester);
    _expectHeaderSwitch(tester, true);
    final pane = tester.getRect(replyContextPane);
    final strip = tester.getRect(replyDraftStrip);
    final body = tester.getRect(find.byType(ReplyPaneLayout));
    expect(pane.top, closeTo(body.top, 0.5));
    expect(pane.bottom, closeTo(strip.top, 0.5));
    expect(strip.bottom, closeTo(body.bottom, 0.5));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    _expectHeaderSwitch(tester, false);
    expect(replyDraftStrip, findsOneWidget, reason: 'still in Read');
  });

  toolbarTest('Split keeps the header switch and gives all remaining space '
      'to the panes, even on a small phone', (tester) async {
    for (final (size, inset, splitHeight) in [
      (const Size(400, 900), 300.0, 270.6),
      (const Size(400, 900), 0.0, 450.6),
      // 568 - 260 keyboard - 52 header - 49 bar - 48 handle - 100 editor.
      (const Size(320, 568), 260.0, 59.0),
    ]) {
      await pumpReplyPanes(
        tester,
        comment: previewLongComment(),
        size: size,
        inset: inset,
      );
      expect(tester.takeException(), isNull);
      for (final state in ['Peek', 'Split']) {
        if (state == 'Split') {
          await tester.tap(replyPaneHandle);
          await tester.pumpAndSettle();
        }
        expect(paneState(tester), state);
        final pane = tester.getRect(replyContextPane);
        final author = tester.getRect(replyParentAuthorRow);
        expect(author.top, greaterThanOrEqualTo(pane.top - 0.5));
        expect(author.bottom, lessThanOrEqualTo(pane.bottom + 0.5));
        expect(
          tester.getRect(replyEditorViewport).height,
          greaterThanOrEqualTo(67.2),
        );
        expect(
          tester.getRect(replyEditorPane).top,
          closeTo(tester.getRect(replyPaneHandle).bottom, 0.5),
        );
      }
      expect(
        tester.getRect(replyContextPane).height,
        closeTo(splitHeight, 0.5),
      );
      // Maestro taps the center of the merged label and switch.
      await tester.tap(replyNsfwToggle);
      await tester.pumpAndSettle();
      _expectHeaderSwitch(tester, true);
      expect(paneState(tester), 'Split');
    }
  });

  toolbarTest('edit mode: editor directly below the header and the switch '
      'stays usable unfocused', (tester) async {
    await pumpReplyPanes(
      tester,
      editing: previewCommentView(
        id: 'mine',
        body: 'My comment to edit.',
        handle: 'me.test',
      ),
    );
    expect(tester.getRect(replyEditorPane).top, closeTo(52, 0.5));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    _expectHeaderSwitch(tester, false);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    _expectHeaderSwitch(tester, true);
  });

  toolbarTest('rule 5: the switch stays fixed as the editor scrolls', (
    tester,
  ) async {
    await pumpReplyPanes(
      tester,
      comment: previewLongComment(),
      size: const Size(844, 390),
      textScale: 2,
      inset: 180,
    );
    expect(tester.takeException(), isNull);
    final target = tester.getRect(replyNsfwToggle);
    final viewport = tester.getRect(replyEditorViewport);
    expect(viewport.height, greaterThanOrEqualTo(134.4));
    final column = find
        .ancestor(
          of: replyEditorViewport,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        )
        .last;
    final position = tester.state<ScrollableState>(column).position;
    expect(position.maxScrollExtent, greaterThan(0));
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    expect(tester.getRect(replyEditorViewport).top, lessThan(viewport.top));
    expect(tester.getRect(replyNsfwToggle), target);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    _expectHeaderSwitch(tester, true);
  });
}
