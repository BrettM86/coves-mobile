// Finding the reply context's rendered paragraphs and the words in them,
// shared by the reply screen's context tests.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The paragraph whose plain text starts with [prefix], inside [within]
/// when given.
Finder contextParagraphFinder(String prefix, {Finder? within}) {
  final paragraphs = find.byWidgetPredicate(
    (widget) =>
        widget is RichText &&
        widget.text
            .toPlainText(includeSemanticsLabels: false)
            .startsWith(prefix),
  );
  return within == null
      ? paragraphs
      : find.descendant(of: within, matching: paragraphs);
}

/// The rendered paragraph whose plain text starts with [prefix], inside
/// [within] when given.
RenderParagraph contextParagraph(
  WidgetTester tester,
  String prefix, {
  Finder? within,
}) {
  final finder = contextParagraphFinder(prefix, within: within);
  expect(finder, findsOneWidget, reason: 'paragraph starting "$prefix"');
  return tester.renderObject<RenderParagraph>(finder);
}

/// Global rect covering [word] inside the paragraph starting with [prefix].
Rect contextWordRect(WidgetTester tester, String prefix, String word) {
  final paragraph = contextParagraph(tester, prefix);
  final plain = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final start = plain.indexOf(word);
  expect(start, isNonNegative, reason: '"$word" not in "$plain"');
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: start, extentOffset: start + word.length),
  );
  final local = boxes
      .map((box) => box.toRect())
      .reduce((a, b) => a.expandToInclude(b));
  return local.shift(paragraph.localToGlobal(Offset.zero));
}

/// Bounded stand-in for pumpAndSettle: preview images may stay loading
/// forever.
Future<void> settleContext(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> longPressContextWord(
  WidgetTester tester,
  String prefix,
  String word,
) async {
  // Brings the paragraph's top into its scroll view (a post card can sit
  // below a capped Peek). A test that must keep a scroll offset presses the
  // word directly instead.
  await tester.ensureVisible(contextParagraphFinder(prefix));
  await settleContext(tester);
  await tester.longPressAt(contextWordRect(tester, prefix, word).center);
  await settleContext(tester);
}

/// Taps a toolbar button, asserting it is on screen first, then waits past
/// the double-tap timeout so a following tap is not read as a double tap.
/// A button the toolbar moved into its overflow menu is reached through the
/// overflow button first.
Future<void> tapContextToolbar(WidgetTester tester, String label) async {
  final overflow = find.byTooltip('More');
  if (find.text(label).evaluate().isEmpty && overflow.evaluate().isNotEmpty) {
    await tester.tap(overflow);
    await settleContext(tester);
  }
  expect(find.text(label), findsOneWidget, reason: 'toolbar "$label"');
  await tester.tap(find.text(label));
  await settleContext(tester);
  await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
}

/// The text selected in the paragraph starting with [prefix]; '' when none.
String contextSelectedText(WidgetTester tester, String prefix) {
  final paragraph = contextParagraph(tester, prefix);
  final plain = paragraph.text.toPlainText(includeSemanticsLabels: false);
  return [
    for (final selection in paragraph.selections)
      if (!selection.isCollapsed) selection.textInside(plain),
  ].join();
}

/// Captures every `Clipboard.setData` text; answers every other platform
/// call (haptics) with null. Install after `ReplyScreenHarness.pumpBase`,
/// which installs its own handler.
List<String> captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (methodCall) async {
      if (methodCall.method == 'Clipboard.setData') {
        final args = methodCall.arguments as Map<Object?, Object?>;
        copied.add(args['text']! as String);
      }
      return null;
    },
  );
  return copied;
}
