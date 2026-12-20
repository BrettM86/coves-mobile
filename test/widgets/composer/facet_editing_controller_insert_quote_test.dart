import 'package:coves_flutter/models/facet.dart';
import 'package:coves_flutter/utils/rich_text_composer.dart';
import 'package:coves_flutter/widgets/composer/facet_editing_controller.dart';
import 'package:coves_flutter/widgets/composer/facet_serialization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'facet_fixture_helpers.dart';
import 'span_style_helpers.dart';

const _q = BlockFormat.blockquote;
const _h = BlockFormat.heading;
const _c = BlockFormat.codeBlock;

/// Counts [controller]'s notifications from now on.
int Function() _countNotifications(FacetEditingController controller) {
  var count = 0;
  controller.addListener(() => count++);
  return () => count;
}

/// One caret-table row: the editor's text, blocks and caret before
/// `insertQuote('a\nb')`, and the literal text, blocks and caret after it.
typedef _CaretRow = ({
  String text,
  List<BlockRange> blocks,
  int caret,
  String expectedText,
  List<BlockRange> expectedBlocks,
  int expectedCaret,
});

/// Runs each row as its own test: builds the editor state with
/// [FacetEditingController.withRanges], places the caret, inserts the quote
/// 'a\nb', and checks the result and that listeners fired exactly once.
void _caretTable(Map<String, _CaretRow> rows) {
  for (final MapEntry(key: name, value: row) in rows.entries) {
    test(name, () {
      final controller = FacetEditingController.withRanges(
        row.text,
        blockRanges: row.blocks,
      );
      addTearDown(controller.dispose);
      caretAt(controller, row.caret);
      // The starting state is exactly the row's, so a failure below is the
      // insertion's.
      expect(controller.text, row.text, reason: 'starting text');
      expect(
        controller.blockRanges,
        unorderedEquals(row.blocks),
        reason: 'starting blocks',
      );
      expect(
        controller.selection,
        TextSelection.collapsed(offset: row.caret),
        reason: 'starting caret',
      );
      final notifications = _countNotifications(controller);

      controller.insertQuote('a\nb');

      expect(controller.text, row.expectedText);
      expect(controller.blockRanges, unorderedEquals(row.expectedBlocks));
      expect(
        controller.selection,
        TextSelection.collapsed(offset: row.expectedCaret),
      );
      expect(notifications(), 1, reason: 'one change, one notification');
    });
  }
}

void main() {
  group('insertQuote caret table', () {
    group('B1 empty line: the quote replaces it', () {
      _caretTable({
        'B1 empty editor': (
          text: '',
          blocks: const [],
          caret: 0,
          expectedText: 'a\nb\n',
          expectedBlocks: const [BlockRange(_q, 0, 3)],
          expectedCaret: 4,
        ),
        'B1 interior empty line': (
          text: 'x\n\ny',
          blocks: const [],
          caret: 2,
          expectedText: 'x\na\nb\n\ny',
          expectedBlocks: const [BlockRange(_q, 2, 5)],
          expectedCaret: 6,
        ),
      });
    });

    group('B2 end of a plain line: the quote goes on the lines below', () {
      _caretTable({
        'B2 end of plain line': (
          text: 'abc',
          blocks: const [],
          caret: 3,
          expectedText: 'abc\na\nb\n',
          expectedBlocks: const [BlockRange(_q, 4, 7)],
          expectedCaret: 8,
        ),
      });
    });

    group('B3 inside or at the start of a non-empty line: the line splits', () {
      _caretTable({
        'B3 mid-line': (
          text: 'helloworld',
          blocks: const [],
          caret: 5,
          expectedText: 'hello\na\nb\n\nworld',
          expectedBlocks: const [BlockRange(_q, 6, 9)],
          expectedCaret: 10,
        ),
        'B3 start of non-empty line': (
          text: 'x\nabc',
          blocks: const [],
          caret: 2,
          expectedText: 'x\na\nb\n\nabc',
          expectedBlocks: const [BlockRange(_q, 2, 5)],
          expectedCaret: 6,
        ),
      });
    });

    group('B4 heading line: the split keeps the heading above only', () {
      _caretTable({
        'B4 heading mid-line': (
          text: 'TitleRest',
          blocks: const [BlockRange(_h, 0, 9, level: 2)],
          caret: 5,
          expectedText: 'Title\na\nb\n\nRest',
          expectedBlocks: const [
            BlockRange(_h, 0, 5, level: 2),
            BlockRange(_q, 6, 9),
          ],
          expectedCaret: 10,
        ),
      });
    });

    group('B5 quotes: the insertion joins the adjacent quote', () {
      _caretTable({
        'B5 in a quote': (
          text: 'one\ntwo',
          blocks: const [BlockRange(_q, 0, 7)],
          caret: 1,
          expectedText: 'one\ntwo\na\nb\n',
          expectedBlocks: const [BlockRange(_q, 0, 11)],
          expectedCaret: 12,
        ),
        'B5 in a level-2 quote': (
          text: 'one\ntwo',
          blocks: const [BlockRange(_q, 0, 7, level: 2)],
          caret: 1,
          expectedText: 'one\ntwo\na\nb\n',
          expectedBlocks: const [BlockRange(_q, 0, 11, level: 2)],
          expectedCaret: 12,
        ),
        'B5 in a toggled-on empty quote: the text fills its empty line': (
          text: '',
          blocks: const [BlockRange(_q, 0, 0)],
          caret: 0,
          expectedText: 'a\nb\n',
          expectedBlocks: const [BlockRange(_q, 0, 3)],
          expectedCaret: 4,
        ),
        'B5 on the empty line Enter made in a quote: the text fills it': (
          text: 'one\n',
          blocks: const [BlockRange(_q, 0, 4)],
          caret: 4,
          expectedText: 'one\na\nb\n',
          expectedBlocks: const [BlockRange(_q, 0, 7)],
          expectedCaret: 8,
        ),
        'B5 quote then text': (
          text: 'one\ntwo\nz',
          blocks: const [BlockRange(_q, 0, 7)],
          caret: 1,
          expectedText: 'one\ntwo\na\nb\n\nz',
          expectedBlocks: const [BlockRange(_q, 0, 11)],
          expectedCaret: 12,
        ),
        'B5 quote and heading on the caret line': (
          text: 'one',
          blocks: const [BlockRange(_q, 0, 3), BlockRange(_h, 0, 3)],
          caret: 1,
          expectedText: 'one\na\nb\n',
          expectedBlocks: const [BlockRange(_q, 0, 7), BlockRange(_h, 0, 3)],
          expectedCaret: 8,
        ),
        'B5 merge: empty line below a quote': (
          text: 'one\n',
          blocks: const [BlockRange(_q, 0, 3)],
          caret: 4,
          expectedText: 'one\na\nb\n',
          expectedBlocks: const [BlockRange(_q, 0, 7)],
          expectedCaret: 8,
        ),
        'B5 merge: end of a plain line above a quote': (
          text: 'abc\nzed',
          blocks: const [BlockRange(_q, 4, 7)],
          caret: 3,
          expectedText: 'abc\na\nb\nzed\n',
          expectedBlocks: const [BlockRange(_q, 4, 11)],
          expectedCaret: 12,
        ),
        'B5 merge from above preserves a trailing empty quoted line': (
          text: 'intro\nold\n',
          blocks: const [BlockRange(_q, 6, 10)],
          caret: 5,
          expectedText: 'intro\na\nb\nold\n\n',
          expectedBlocks: const [BlockRange(_q, 6, 14)],
          expectedCaret: 15,
        ),
        'B5 merge from above preserves a toggled-on empty quote': (
          text: 'intro\n',
          blocks: const [BlockRange(_q, 6, 6)],
          caret: 5,
          expectedText: 'intro\na\nb\n\n',
          expectedBlocks: const [BlockRange(_q, 6, 10)],
          expectedCaret: 11,
        ),
        'B5 merge: empty line directly above a quote': (
          text: 'intro\n\nold quote',
          blocks: const [BlockRange(_q, 7, 16)],
          caret: 6,
          expectedText: 'intro\na\nb\nold quote\n',
          expectedBlocks: const [BlockRange(_q, 6, 19)],
          expectedCaret: 20,
        ),
        'B5 merge: start of a non-empty plain line below a quote': (
          text: 'one\nabc',
          blocks: const [BlockRange(_q, 0, 3)],
          caret: 4,
          expectedText: 'one\na\nb\n\nabc',
          expectedBlocks: const [BlockRange(_q, 0, 7)],
          expectedCaret: 8,
        ),
        'B5 no merge: end of a plain line above a level-2 quote': (
          text: 'abc\nzed',
          blocks: const [BlockRange(_q, 4, 7, level: 2)],
          caret: 3,
          expectedText: 'abc\na\nb\n\nzed',
          expectedBlocks: const [
            BlockRange(_q, 4, 7),
            BlockRange(_q, 9, 12, level: 2),
          ],
          expectedCaret: 8,
        ),
        'B5 no merge: empty line below a level-2 quote': (
          text: 'one\n',
          blocks: const [BlockRange(_q, 0, 3, level: 2)],
          caret: 4,
          expectedText: 'one\na\nb\n',
          expectedBlocks: const [
            BlockRange(_q, 0, 3, level: 2),
            BlockRange(_q, 4, 7),
          ],
          expectedCaret: 8,
        ),
        'B5 no merge: mid-line above a quote': (
          text: 'abc\nzed',
          blocks: const [BlockRange(_q, 4, 7)],
          caret: 2,
          expectedText: 'ab\na\nb\n\nc\nzed',
          expectedBlocks: const [BlockRange(_q, 3, 6), BlockRange(_q, 10, 13)],
          expectedCaret: 7,
        ),
      });
    });

    group('B6 code blocks: the text goes in literally, no quote', () {
      test('the caret follows a grapheme joined across the insertion', () {
        final controller = FacetEditingController.withRanges(
          '\u{1F3FD}x',
          blockRanges: const [BlockRange(_c, 0, 3)],
        );
        addTearDown(controller.dispose);
        caretAt(controller, 0);

        expect(controller.insertQuote('👍'), isTrue);

        expect(controller.text, '👍🏽x');
        expect(controller.selection, const TextSelection.collapsed(offset: 4));
        expect(controller.blockRanges, const [BlockRange(_c, 0, 5)]);
      });

      _caretTable({
        'B6 code mid-line': (
          text: 'code',
          blocks: const [BlockRange(_c, 0, 4)],
          caret: 2,
          expectedText: 'coa\nbde',
          expectedBlocks: const [BlockRange(_c, 0, 7)],
          expectedCaret: 5,
        ),
        'B6 empty code line': (
          text: 'x\n\ny',
          blocks: const [BlockRange(_c, 0, 4)],
          caret: 2,
          expectedText: 'x\na\nb\ny',
          expectedBlocks: const [BlockRange(_c, 0, 7)],
          expectedCaret: 5,
        ),
        'B6 code inside a quote': (
          text: 'code',
          blocks: const [BlockRange(_q, 0, 4), BlockRange(_c, 0, 4)],
          caret: 2,
          expectedText: 'coa\nbde',
          expectedBlocks: const [BlockRange(_q, 0, 7), BlockRange(_c, 0, 7)],
          expectedCaret: 5,
        ),
      });
    });
  });

  group('after the insertion', () {
    test('a format armed before the quote does not apply to the next '
        'character typed', () {
      final controller = FacetEditingController();
      addTearDown(controller.dispose);
      caretAt(controller, 0);
      controller
        // Arms bold for the next character typed at the caret.
        ..toggleInline(InlineFormat.bold)
        ..insertQuote('a\nb');
      expect(controller.text, 'a\nb\n');
      edit(controller, 'a\nb\nz', 5);

      expect(controller.inlineRanges, isEmpty);
      expect(controller.blockRanges, const [BlockRange(_q, 0, 3)]);
    });
  });

  group('while the keyboard is composing', () {
    // 'hello' is being composed at the start of 'world', which is bold:
    // the held ranges are still over 'world' before the composition, the
    // shown ones over 'world' after it.
    FacetEditingController composingHello() {
      final controller = FacetEditingController.withRanges(
        'world',
        inlineRanges: const [InlineRange(InlineFormat.bold, 0, 5)],
      );
      addTearDown(controller.dispose);
      caretAt(controller, 0);
      compose(controller, 'helloworld', 5, const TextRange(start: 0, end: 5));
      expect(controller.heldInlineRanges, const [
        InlineRange(InlineFormat.bold, 0, 5),
      ], reason: 'held ranges');
      expect(controller.inlineRanges, const [
        InlineRange(InlineFormat.bold, 5, 10),
      ], reason: 'shown ranges');
      return controller;
    }

    test('the quote splits the shown text and ranges, with one '
        'notification', () {
      final controller = composingHello();
      final notifications = _countNotifications(controller);

      expect(controller.insertQuote('a\nb'), isTrue);

      expect(controller.text, 'hello\na\nb\n\nworld');
      expect(controller.blockRanges, const [BlockRange(_q, 6, 9)]);
      expect(controller.inlineRanges, const [
        InlineRange(InlineFormat.bold, 11, 16),
      ]);
      expect(controller.selection, const TextSelection.collapsed(offset: 10));
      expect(notifications(), 1, reason: 'one change, one notification');
    });

    test('the composition ends: the next keystroke is remapped alone', () {
      final controller = composingHello()..insertQuote('a\nb');

      edit(controller, 'hello\na\nb\nz\nworld', 11);

      expect(controller.text, 'hello\na\nb\nz\nworld');
      expect(controller.blockRanges, const [BlockRange(_q, 6, 9)]);
      expect(controller.inlineRanges, const [
        InlineRange(InlineFormat.bold, 12, 17),
      ]);
      expect(controller.heldInlineRanges, controller.inlineRanges);
    });

    test('insertQuoteCost is the change in formattingBudget.used', () {
      final controller = composingHello();
      final usedBefore = controller.formattingBudget.used;
      expect(usedBefore, 1, reason: 'the bold');

      final cost = controller.insertQuoteCost('a\nb');
      controller.insertQuote('a\nb');

      expect(cost, 1);
      expect(controller.formattingBudget.used - usedBefore, cost);
    });
  });

  // Batch 2 (B7–B10: selection, normalizing, budget, auto-detected
  // formatting) appends its groups below.

  group('B7 where the quote lands', () {
    test(
      'a non-collapsed selection is deleted first, then the table applies',
      () {
        final controller = FacetEditingController.withRanges(
          'Title\nbody',
          blockRanges: const [BlockRange(_h, 0, 5)],
        );
        addTearDown(controller.dispose);
        select(controller, 2, 8);
        expect(controller.blockRanges, const [BlockRange(_h, 0, 5)]);
        final notifications = _countNotifications(controller);

        controller.insertQuote('a\nb');

        expect(controller.text, 'Ti\na\nb\n\ndy');
        expect(
          controller.blockRanges,
          unorderedEquals(const [BlockRange(_h, 0, 2), BlockRange(_q, 3, 6)]),
        );
        expect(controller.selection, const TextSelection.collapsed(offset: 7));
        expect(notifications(), 1, reason: 'one change, one notification');
      },
    );

    test('an editor that never had a caret gets the quote at the end', () {
      final controller = FacetEditingController.withRanges('abc');
      addTearDown(controller.dispose);
      expect(controller.selection.isValid, isFalse, reason: 'never a caret');
      final notifications = _countNotifications(controller);

      controller.insertQuote('a\nb');

      expect(controller.text, 'abc\na\nb\n');
      expect(controller.blockRanges, const [BlockRange(_q, 4, 7)]);
      expect(controller.selection, const TextSelection.collapsed(offset: 8));
      expect(notifications(), 1, reason: 'one change, one notification');
    });
  });

  group('B8 normalizing the quoted text', () {
    test('separators are normalized, ends trimmed and blank lines dropped '
        'into one quote', () {
      final controller = FacetEditingController();
      addTearDown(controller.dispose);
      caretAt(controller, 0);
      final notifications = _countNotifications(controller);

      controller.insertQuote(
        '  first\r\n\r\nsecond\rthird\u2028fourth\u2029\n   \nfifth  \n\n',
      );

      expect(controller.text, 'first\nsecond\nthird\nfourth\nfifth\n');
      expect(controller.blockRanges, const [BlockRange(_q, 0, 31)]);
      expect(controller.selection, const TextSelection.collapsed(offset: 32));
      expect(notifications(), 1, reason: 'one change, one notification');
    });

    test('text that is empty after normalizing changes nothing; the same '
        'editor then takes a real quote', () {
      final controller = FacetEditingController.withRanges(
        'bold text',
        inlineRanges: const [InlineRange(InlineFormat.bold, 0, 4)],
      );
      addTearDown(controller.dispose);
      select(controller, 0, 4);
      final before = _snapshot(controller);
      final notifications = _countNotifications(controller);

      expect(
        controller.canInsertQuote('  \r\n\u2028 \n'),
        isFalse,
        reason: 'nothing to quote, so the action is unavailable',
      );
      expect(controller.canInsertQuote(''), isFalse);
      expect(controller.insertQuote('  \r\n\u2028 \n'), isFalse);

      expect(_snapshot(controller), before, reason: 'nothing changes');
      expect(notifications(), 0, reason: 'no notification');

      // The refusal above is the empty input's, not the fixture's: a
      // non-empty quote over the same selection applies.
      expect(controller.insertQuote('a\nb'), isTrue);

      expect(controller.text, 'a\nb\n\n text');
      expect(controller.blockRanges, const [BlockRange(_q, 0, 3)]);
      expect(notifications(), 1);
    });

    test('Unicode: graphemes and surrogate pairs at both ends stay whole', () {
      final controller = FacetEditingController();
      addTearDown(controller.dispose);
      caretAt(controller, 0);
      final notifications = _countNotifications(controller);

      // 👍🏽 (two surrogate pairs), e + combining acute, 😀 (one pair)
      controller.insertQuote('\u{1F44D}\u{1F3FD} \u00E9\u0301x\nyz \u{1F600}');

      expect(
        controller.text,
        '\u{1F44D}\u{1F3FD} \u00E9\u0301x\nyz \u{1F600}\n',
      );
      expect(controller.blockRanges, const [BlockRange(_q, 0, 14)]);
      expect(controller.selection, const TextSelection.collapsed(offset: 15));
      expect(notifications(), 1, reason: 'one change, one notification');
    });
  });

  group('B9 formatting budget', () {
    // Each row: an empty plain line above a filler line holding
    // 200 - remaining separate bold ranges, so `remaining` is the literal.
    for (final (remaining, canInsert) in const [
      (0, false),
      (1, true),
      (2, true),
    ]) {
      test('positive cost: remaining $remaining -> canInsertQuote '
          '$canInsert', () {
        final controller = _filledController(
          '\n',
          ranges: maxFacetsPerRecord - remaining,
        );
        caretAt(controller, 0);
        expect(
          controller.formattingBudget.remaining,
          remaining,
          reason: 'starting remaining',
        );
        final usedBefore = controller.formattingBudget.used;
        final before = _snapshot(controller);
        final notifications = _countNotifications(controller);

        expect(controller.insertQuoteCost('a\nb'), 1);
        expect(controller.canInsertQuote('a\nb'), canInsert);
        expect(_snapshot(controller), before, reason: 'dry run is pure');
        expect(notifications(), 0, reason: 'dry run does not notify');

        expect(controller.insertQuote('a\nb'), canInsert);

        if (canInsert) {
          expect(controller.blockRanges, const [BlockRange(_q, 0, 3)]);
          expect(controller.formattingBudget.used, usedBefore + 1);
          expect(notifications(), 1);
        } else {
          expect(_snapshot(controller), before, reason: 'refused: no change');
          expect(notifications(), 0, reason: 'refused: no notification');
        }
      });
    }

    test('positive cost on an empty editor: used rises by exactly 1', () {
      final controller = FacetEditingController();
      addTearDown(controller.dispose);
      caretAt(controller, 0);
      expect(controller.formattingBudget.used, 0);

      expect(controller.insertQuoteCost('a\nb'), 1);
      controller.insertQuote('a\nb');

      expect(controller.formattingBudget.used, 1);
    });

    test('zero cost: the caret in an existing quote at remaining 0', () {
      final controller = _filledController(
        'one\ntwo\n',
        ranges: maxFacetsPerRecord - 1,
        blockRanges: const [BlockRange(_q, 0, 7)],
      );
      caretAt(controller, 1);
      expect(controller.formattingBudget.remaining, 0);
      final filler = controller.text.substring(8);
      final before = _snapshot(controller);
      final notifications = _countNotifications(controller);

      expect(controller.insertQuoteCost('a\nb'), 0);
      expect(controller.canInsertQuote('a\nb'), isTrue);
      expect(_snapshot(controller), before, reason: 'dry run is pure');
      expect(notifications(), 0, reason: 'dry run does not notify');

      controller.insertQuote('a\nb');

      expect(controller.text, 'one\ntwo\na\nb\n\n$filler');
      expect(controller.blockRanges, const [BlockRange(_q, 0, 11)]);
      expect(controller.formattingBudget.used, maxFacetsPerRecord);
      expect(notifications(), 1);
    });

    test('negative cost: replacing formatted text frees its facets', () {
      final controller = FacetEditingController.withRanges(
        'ab',
        inlineRanges: const [
          InlineRange(InlineFormat.bold, 0, 1),
          InlineRange(InlineFormat.italic, 1, 2),
        ],
      );
      addTearDown(controller.dispose);
      select(controller, 0, 2);
      expect(controller.formattingBudget.used, 2);
      final before = _snapshot(controller);
      final notifications = _countNotifications(controller);

      expect(controller.insertQuoteCost('a\nb'), -1);
      expect(controller.canInsertQuote('a\nb'), isTrue);
      expect(_snapshot(controller), before, reason: 'dry run is pure');
      expect(notifications(), 0, reason: 'dry run does not notify');

      controller.insertQuote('a\nb');

      expect(controller.text, 'a\nb\n');
      expect(controller.blockRanges, const [BlockRange(_q, 0, 3)]);
      expect(controller.formattingBudget.used, 1);
    });
  });

  group('B10 links and mentions in the quote are auto-detected', () {
    const quoted = 'see https://example.com @alice.test';

    testWidgets('on a plain line: colored live and detected at submit', (
      tester,
    ) async {
      final context = await buildContextFor(tester);
      final controller = FacetEditingController();
      addTearDown(controller.dispose);
      caretAt(controller, 0);

      controller.insertQuote(quoted);

      const expectedText = 'see https://example.com @alice.test\n';
      expect(controller.text, expectedText);
      expect(controller.inlineRanges, isEmpty);
      expect(controller.featureRanges, isEmpty);
      final span = controller.buildTextSpan(
        context: context,
        style: _baseStyle,
        withComposing: false,
      );
      expect(coloredRuns(characterStylesOf(span, expectedText)), [
        ('link', 4, 23),
        ('mention', 24, 35),
      ]);

      final composed = _submitted(controller);
      expect(_linkFacets(composed), ['[4,23) https://example.com']);
      expect(_mentions(composed), ['[24,35) user alice.test']);
    });

    testWidgets('on an empty code line: neither colored nor detected', (
      tester,
    ) async {
      final context = await buildContextFor(tester);
      final controller = FacetEditingController.withRanges(
        'x\n\ny',
        blockRanges: const [BlockRange(_c, 0, 4)],
      );
      addTearDown(controller.dispose);
      caretAt(controller, 2);

      controller.insertQuote(quoted);

      const expectedText = 'x\nsee https://example.com @alice.test\ny';
      expect(controller.text, expectedText);
      expect(controller.blockRanges, const [BlockRange(_c, 0, 39)]);
      final span = controller.buildTextSpan(
        context: context,
        style: _baseStyle,
        withComposing: false,
      );
      expect(coloredRuns(characterStylesOf(span, expectedText)), isEmpty);

      final composed = _submitted(controller);
      expect(_linkFacets(composed), isEmpty);
      expect(_mentions(composed), isEmpty);
      expect(
        [
          for (final facet in composed.facets ?? const <RichTextFacet>[])
            if (facet.features.any((f) => f is CodeBlockFacetFeature))
              '[${facet.index.byteStart},${facet.index.byteEnd})',
        ],
        ['[0,39)'],
        reason: 'the code facet remains',
      );
    });
  });
}

const _baseStyle = TextStyle(fontSize: 14, color: Color(0xFF000000));

/// Everything insertQuote may change, as a map so `expect` compares the
/// range lists element by element.
Map<String, Object> _snapshot(FacetEditingController controller) => {
  'text': controller.text,
  'selection': controller.selection,
  'inline': List.of(controller.inlineRanges),
  'blocks': List.of(controller.blockRanges),
  'features': List.of(controller.featureRanges),
};

/// [prefix] followed by a filler line holding [ranges] separate one-letter
/// bold ranges ('x' bold, 'x' plain, repeated), plus [blockRanges].
FacetEditingController _filledController(
  String prefix, {
  required int ranges,
  List<BlockRange> blockRanges = const [],
}) {
  final start = prefix.length;
  final controller = FacetEditingController.withRanges(
    prefix + 'x' * (2 * ranges),
    inlineRanges: [
      for (var i = 0; i < ranges; i++)
        InlineRange(InlineFormat.bold, start + 2 * i, start + 2 * i + 1),
    ],
    blockRanges: blockRanges,
  );
  addTearDown(controller.dispose);
  return controller;
}

/// [controller]'s draft through the reply screen's submit pipeline, without
/// resolving mentions.
ComposedRichText _submitted(FacetEditingController controller) {
  final serialized = serializeFormatting(
    controller.text,
    inlineRanges: controller.inlineRanges,
    blockRanges: controller.blockRanges,
    featureRanges: controller.featureRanges,
  );
  return composeFormattedRichText(
    serialized.content,
    formattingFacets: serialized.facets,
    excludedRanges: serialized.codeRanges,
  );
}

/// Each link feature as its UTF-8 byte range and uri.
List<String> _linkFacets(ComposedRichText composed) => [
  for (final facet in composed.facets ?? const <RichTextFacet>[])
    for (final feature in facet.features)
      if (feature is LinkFacetFeature)
        '[${facet.index.byteStart},${facet.index.byteEnd}) ${feature.uri}',
];

/// Each pending mention as its UTF-8 byte range, kind and identifier.
List<String> _mentions(ComposedRichText composed) => [
  for (final PendingMention(:kind, :identifier, :index) in composed.mentions)
    '[${index.byteStart},${index.byteEnd}) ${kind.name} $identifier',
];
