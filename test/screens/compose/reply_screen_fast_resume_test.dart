import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';

void main() {
  for (final (tapEditor, reverses) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      reverses
          ? 'after an editor tap reverses the keyboard, dismissal enters Read'
          : 'resuming${tapEditor ? ' and tapping the editor' : ''} while the '
                'keyboard closes ignores only that dismissal',
      (tester) async {
        await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
        await tester.tap(replyHideKeyboard);
        await tester.pump();
        tester.view.viewInsets = const FakeViewPadding(bottom: 100);
        await tester.pump(const Duration(milliseconds: 80));

        await tester.tap(replyDraftStrip);
        await tester.pump();
        await tester.pump();
        if (tapEditor) {
          await tester.tap(find.byType(EditableText));
          await tester.pump();
        }
        await stepKeyboardInset(tester, reverses ? 300 : 0);
        await tester.pumpAndSettle();

        expect(replyDraftStrip, findsNothing);
        expect(paneState(tester), 'Peek');
        final editor = tester.widget<EditableText>(find.byType(EditableText));
        expect(editor.focusNode.hasFocus, isTrue);

        if (!reverses) {
          await stepKeyboardInset(tester, 300);
          await tester.pumpAndSettle();
        }
        await stepKeyboardInset(tester, 0);
        await tester.pumpAndSettle();
        expect(replyDraftStrip, findsOneWidget);
        expect(editor.focusNode.hasFocus, isFalse);
      },
    );
  }

  testWidgets('Read keeps a tappable draft strip in a very short window', (
    tester,
  ) async {
    await pumpReplyPanes(tester, comment: previewLongComment(), inset: 300);
    await tester.enterText(
      find.byType(EditableText),
      'First line\nSecond line',
    );
    await hideReplyKeyboard(tester);
    expect(replyDraftStrip, findsOneWidget);

    tester.view.physicalSize = const Size(600, 116);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(replyDraftStrip).height, greaterThanOrEqualTo(48));
    expect(replyDraftStrip.hitTestable(), findsOneWidget);
    await tester.tap(replyDraftStrip);
    await tester.pumpAndSettle();
    expect(replyDraftStrip, findsNothing);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
  });
}
