import 'dart:convert';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/facet.dart';
import 'package:coves_flutter/widgets/rich_text_renderer.dart';
import 'package:coves_flutter/widgets/separated_selection_area.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

int _byteLen(String s) => utf8.encode(s).length;

RichTextFacet _facetOver({
  required String fullText,
  required String span,
  required List<FacetFeature> features,
}) {
  final charStart = fullText.indexOf(span);
  final byteStart = _byteLen(fullText.substring(0, charStart));
  final byteEnd = byteStart + _byteLen(span);
  return RichTextFacet(
    index: ByteSlice(byteStart: byteStart, byteEnd: byteEnd),
    features: features,
  );
}

/// Global rect covering [word] inside the paragraph starting with [prefix].
Rect _wordRect(WidgetTester tester, String prefix, String word) {
  final finder = find.byWidgetPredicate(
    (widget) =>
        widget is RichText &&
        widget.text
            .toPlainText(includeSemanticsLabels: false)
            .startsWith(prefix),
  );
  expect(finder, findsOneWidget, reason: 'paragraph starting "$prefix"');
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  final plain = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final start = plain.indexOf(word);
  expect(start, isNonNegative, reason: '"$word" not in "$plain"');
  final local = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + word.length),
      )
      .map((box) => box.toRect())
      .reduce((a, b) => a.expandToInclude(b));
  return local.shift(paragraph.localToGlobal(Offset.zero));
}

/// Taps a toolbar button, asserting it is on screen first, then waits past
/// the double-tap timeout so a following tap is not read as a double tap.
/// Opens the toolbar's "More" overflow first when the item sits in it.
Future<void> _tapToolbar(WidgetTester tester, String label) async {
  final overflow = find.byTooltip('More');
  if (find.text(label).evaluate().isEmpty && overflow.evaluate().isNotEmpty) {
    await tester.tap(overflow);
    await tester.pumpAndSettle();
  }
  expect(find.text(label), findsOneWidget, reason: 'toolbar "$label"');
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
  await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  final cases =
      <
        ({
          String name,
          String text,
          List<RichTextFacet> facets,
          bool revealFirst,
          String expected,
        })
      >[
        (
          name: 'inline spoiler',
          text: 'The ending is Rosebud',
          facets: [
            _facetOver(
              fullText: 'The ending is Rosebud',
              span: 'Rosebud',
              features: const [SpoilerFacetFeature()],
            ),
          ],
          revealFirst: false,
          expected: 'The ending is xxxxxxx',
        ),
        (
          name: 'spoiler inside a code block',
          text: 'The ending is\nsled = Rosebud\nend',
          facets: [
            _facetOver(
              fullText: 'The ending is\nsled = Rosebud\nend',
              span: 'sled = Rosebud',
              features: const [CodeBlockFacetFeature()],
            ),
            _facetOver(
              fullText: 'The ending is\nsled = Rosebud\nend',
              span: 'Rosebud',
              features: const [SpoilerFacetFeature()],
            ),
          ],
          revealFirst: false,
          expected: 'The ending is\nsled = xxxxxxx\nend',
        ),
        (
          name: 'inline spoiler revealed by a tap',
          text: 'The ending is Rosebud',
          facets: [
            _facetOver(
              fullText: 'The ending is Rosebud',
              span: 'Rosebud',
              features: const [SpoilerFacetFeature()],
            ),
          ],
          revealFirst: true,
          expected: 'The ending is Rosebud',
        ),
      ];

  for (final c in cases) {
    testWidgets('Select all + Copy puts exactly the shown text on the '
        'clipboard (${c.name})', (tester) async {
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
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: SelectionArea(
              child: RichTextRenderer(text: c.text, facets: c.facets),
            ),
          ),
        ),
      );
      await tester.pump();

      if (c.revealFirst) {
        await tester.tapAt(
          _wordRect(tester, 'The ending is', 'xxxxxxx').center,
        );
        await tester.pumpAndSettle();
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      }

      await tester.longPressAt(
        _wordRect(tester, 'The ending is', 'ending').center,
      );
      await tester.pumpAndSettle();
      await _tapToolbar(tester, 'Select all');
      await _tapToolbar(tester, 'Copy');

      expect(copied, [c.expected]);
    }, variant: android);
  }

  // B13: the quotable text of a selection leaves every spoiler run out,
  // concealed or revealed. Copy is owned by the tests above.
  group('quotableText', () {
    const inlineText = 'The ending is Rosebud';
    const codeText = 'The ending is\nsled = Rosebud\nend';
    final inlineFacets = [
      _facetOver(
        fullText: inlineText,
        span: 'Rosebud',
        features: const [SpoilerFacetFeature()],
      ),
    ];
    final codeFacets = [
      _facetOver(
        fullText: codeText,
        span: 'sled = Rosebud',
        features: const [CodeBlockFacetFeature()],
      ),
      _facetOver(
        fullText: codeText,
        span: 'Rosebud',
        features: const [SpoilerFacetFeature()],
      ),
    ];
    // Block mode with the spoiler in a plain paragraph, a blockquote and a
    // heading: a code block or the quote/heading itself gives the text
    // block structure, so each spoiler line renders as its own paragraph.
    const paragraphText = 'Intro\nsled = code\nThe ending is Rosebud';
    final paragraphFacets = [
      _facetOver(
        fullText: paragraphText,
        span: 'sled = code',
        features: const [CodeBlockFacetFeature()],
      ),
      _facetOver(
        fullText: paragraphText,
        span: 'Rosebud',
        features: const [SpoilerFacetFeature()],
      ),
    ];
    const quoteText = 'Intro\nThe ending is Rosebud';
    final quoteFacets = [
      _facetOver(
        fullText: quoteText,
        span: 'The ending is Rosebud',
        features: const [BlockquoteFacetFeature()],
      ),
      _facetOver(
        fullText: quoteText,
        span: 'Rosebud',
        features: const [SpoilerFacetFeature()],
      ),
    ];
    const headingText = 'The ending is Rosebud\nbody';
    final headingFacets = [
      _facetOver(
        fullText: headingText,
        span: 'The ending is Rosebud',
        features: const [HeadingFacetFeature(level: 2)],
      ),
      _facetOver(
        fullText: headingText,
        span: 'Rosebud',
        features: const [SpoilerFacetFeature()],
      ),
    ];

    /// Mounts [renderer] in a [SeparatedSelectionArea] whose extra menu
    /// item "Probe" records the area's quotable text; returns the records.
    Future<List<String>> pumpProbe(
      WidgetTester tester,
      RichTextRenderer renderer,
    ) async {
      final captured = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (methodCall) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: SeparatedSelectionArea(
              extraMenuItemsBuilder: (context, area) => [
                ContextMenuButtonItem(
                  label: 'Probe',
                  onPressed: () => captured.add(area.quotableText),
                ),
              ],
              child: renderer,
            ),
          ),
        ),
      );
      // A nested SelectionContainer registers with its SelectionArea in a
      // post-frame flush; pump one more frame before the first gesture.
      await tester.pump();
      return captured;
    }

    final rows =
        <
          ({
            String name,
            RichTextRenderer renderer,
            String spoilerParagraph,
            bool revealFirst,
            String expected,
          })
        >[
          for (final reveal in [false, true])
            for (final (label, left, right, gap) in [
              ('inside a handle', '', '', ' '),
              ('space before', ' ', '', ' '),
              ('space after', '', ' ', ' '),
              ('whitespace on both sides', '  ', '\t', '  \t'),
            ])
              (
                name: '$label, ${reveal ? 'revealed' : 'concealed'}',
                renderer: RichTextRenderer(
                  text: 'The ending is @a${left}Rosebud$right.test',
                  facets: [
                    _facetOver(
                      fullText: 'The ending is @a${left}Rosebud$right.test',
                      span: 'Rosebud',
                      features: const [SpoilerFacetFeature()],
                    ),
                  ],
                ),
                spoilerParagraph: 'The ending is',
                revealFirst: reveal,
                expected: 'The ending is @a$gap.test',
              ),
          (
            name: 'compact mode, inline spoiler concealed',
            renderer: RichTextRenderer(
              text: inlineText,
              facets: inlineFacets,
              maxLines: 3,
            ),
            spoilerParagraph: 'The ending is',
            revealFirst: false,
            expected: 'The ending is ',
          ),
          (
            name: 'compact mode, inline spoiler revealed',
            renderer: RichTextRenderer(
              text: inlineText,
              facets: inlineFacets,
              maxLines: 3,
            ),
            spoilerParagraph: 'The ending is',
            revealFirst: true,
            expected: 'The ending is ',
          ),
          (
            name: 'block mode, code-block spoiler concealed',
            renderer: RichTextRenderer(text: codeText, facets: codeFacets),
            spoilerParagraph: 'sled = ',
            revealFirst: false,
            expected: 'The ending is\nsled = \nend',
          ),
          (
            name: 'block mode, code-block spoiler revealed',
            renderer: RichTextRenderer(text: codeText, facets: codeFacets),
            spoilerParagraph: 'sled = ',
            revealFirst: true,
            expected: 'The ending is\nsled = \nend',
          ),
          (
            name: 'block mode, plain-paragraph spoiler concealed',
            renderer: RichTextRenderer(
              text: paragraphText,
              facets: paragraphFacets,
            ),
            spoilerParagraph: 'The ending is',
            revealFirst: false,
            expected: 'Intro\nsled = code\nThe ending is ',
          ),
          (
            name: 'block mode, plain-paragraph spoiler revealed',
            renderer: RichTextRenderer(
              text: paragraphText,
              facets: paragraphFacets,
            ),
            spoilerParagraph: 'The ending is',
            revealFirst: true,
            expected: 'Intro\nsled = code\nThe ending is ',
          ),
          (
            name: 'block mode, blockquote spoiler concealed',
            renderer: RichTextRenderer(text: quoteText, facets: quoteFacets),
            spoilerParagraph: 'The ending is',
            revealFirst: false,
            expected: 'Intro\nThe ending is ',
          ),
          (
            name: 'block mode, blockquote spoiler revealed',
            renderer: RichTextRenderer(text: quoteText, facets: quoteFacets),
            spoilerParagraph: 'The ending is',
            revealFirst: true,
            expected: 'Intro\nThe ending is ',
          ),
          (
            name: 'block mode, heading spoiler concealed',
            renderer: RichTextRenderer(
              text: headingText,
              facets: headingFacets,
            ),
            spoilerParagraph: 'The ending is',
            revealFirst: false,
            expected: 'The ending is \nbody',
          ),
          (
            name: 'block mode, heading spoiler revealed',
            renderer: RichTextRenderer(
              text: headingText,
              facets: headingFacets,
            ),
            spoilerParagraph: 'The ending is',
            revealFirst: true,
            expected: 'The ending is \nbody',
          ),
        ];

    for (final row in rows) {
      testWidgets('Select all + Probe gives the text without the spoiler '
          '(${row.name})', (tester) async {
        final captured = await pumpProbe(tester, row.renderer);
        if (row.revealFirst) {
          await tester.tapAt(
            _wordRect(tester, row.spoilerParagraph, 'xxxxxxx').center,
          );
          await tester.pumpAndSettle();
          await tester.pump(
            kDoubleTapTimeout + const Duration(milliseconds: 1),
          );
          expect(
            find.textContaining('Rosebud', findRichText: true),
            findsOneWidget,
            reason: 'the spoiler is revealed',
          );
        }

        await tester.longPressAt(
          _wordRect(tester, 'The ending is', 'ending').center,
        );
        await tester.pumpAndSettle();
        await _tapToolbar(tester, 'Select all');
        await _tapToolbar(tester, 'Probe');

        expect(captured, [row.expected]);
        expect(captured.single, isNot(contains('Rosebud')));
        expect(captured.single, isNot(contains('x')));
      }, variant: android);
    }

    testWidgets('a partial selection starting inside the spoiler gives the '
        'selected text after it, with the unspoiled Rosebud', (tester) async {
      const text = '😀 Rosebud / Rosebud end';
      final captured = await pumpProbe(
        tester,
        RichTextRenderer(
          text: text,
          facets: [
            // The first Rosebud only.
            _facetOver(
              fullText: text,
              span: 'Rosebud',
              features: const [SpoilerFacetFeature()],
            ),
          ],
        ),
      );
      final finder = find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText(includeSemanticsLabels: false) ==
                '😀 xxxxxxx / Rosebud end',
      );
      expect(finder, findsOneWidget, reason: 'the concealed paragraph');
      final paragraph = tester.renderObject<RenderParagraph>(finder);
      final origin = paragraph.localToGlobal(Offset.zero);
      // Between the third and fourth 'x' of the placeholder (UTF-16 offset
      // 3 + 3: the emoji is two code units, then a space).
      final insideSpoiler =
          origin +
          paragraph.getOffsetForCaret(
            const TextPosition(offset: 6),
            Rect.zero,
          ) +
          Offset(0, paragraph.preferredLineHeight / 2);
      final end = _wordRect(tester, '😀', 'end');

      final mouse = await tester.startGesture(
        insideSpoiler,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(Offset(end.right + 1, end.center.dy));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

      // Right-click inside the selection keeps it and opens the menu.
      await tester.tapAt(
        _wordRect(tester, '😀', '/').center,
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      await _tapToolbar(tester, 'Probe');

      expect(captured, [' / Rosebud end']);
      expect(captured.single, isNot(contains('x')));
    }, variant: android);
  });
}
