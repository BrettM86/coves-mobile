import 'dart:async' show unawaited;
import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:coves_flutter/widgets/composer/facet_editing_controller.dart';
import 'package:coves_flutter/widgets/composer/formatting_toolbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'formatting_toolbar_test_helpers.dart';

/// Opens the picker and picks [entry].
Future<void> pickHeading(WidgetTester tester, String entry) async {
  await openPicker(tester);
  await pickEntry(tester, entry);
}

/// A controller over [text] whose lines in [start]..[end] are headings at
/// [level], with that range selected.
FacetEditingController headed(String text, int start, int end, int level) =>
    selected(text, start, end)..toggleBlock(BlockFormat.heading, level: level);

void main() {
  group('Heading strip acceptance', () {
    toolbarTest('on a plain line the strip lies above the bar, and Heading 2 '
        'applies, closes it and keeps focus and selection', (tester) async {
      final controller = FacetEditingController(text: 'hello');
      await pumpToolbar(tester, controller, withField: true);
      const selection = TextSelection.collapsed(offset: 2);
      await focusField(tester, selection);
      final field = tester.widget<EditableText>(find.byType(EditableText));

      await openPicker(tester);

      for (final label in pickerLabels) {
        expect(button(label), findsOneWidget, reason: label);
      }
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
        expect(rects[i].height, 44, reason: '$label height');
        expect(
          rects[i].bottom,
          lessThanOrEqualTo(headingTop),
          reason: '$label above the Heading button',
        );
      }
      final dividers = stripDividerRects(tester);
      expect(dividers, hasLength(1), reason: 'one strip divider');
      expect(
        dividers.single.left,
        greaterThanOrEqualTo(rects[2].right),
        reason: 'divider after Heading 3',
      );
      expect(
        dividers.single.right,
        lessThanOrEqualTo(rects[3].left),
        reason: 'divider before Normal text',
      );
      expect(dividers.single.height, greaterThan(0), reason: 'divider drawn');

      await pickEntry(tester, 'Heading 2');

      expect(controller.activeHeadingLevel(), 2);
      expect(controller.blockRanges, [
        const BlockRange(BlockFormat.heading, 0, 5, level: 2),
      ]);
      for (final label in pickerLabels) {
        expect(button(label), findsNothing, reason: '$label after picking');
      }
      expect(field.focusNode.hasFocus, isTrue, reason: 'focused after');
      expect(controller.selection, selection, reason: 'selection after');
    });

    toolbarTest('at width 200 the strip scrolls to Normal text, which clears '
        'an H1 line and keeps focus', (tester) async {
      final controller = FacetEditingController(text: 'hello')
        ..selection = const TextSelection.collapsed(offset: 2)
        ..toggleBlock(BlockFormat.heading);
      await pumpToolbar(tester, controller, withField: true, width: 200);
      await focusField(tester, const TextSelection.collapsed(offset: 2));
      final field = tester.widget<EditableText>(find.byType(EditableText));
      await revealButton(tester, 'Heading');

      await openPicker(tester);

      expect(button('Normal text'), findsOneWidget, reason: 'Normal text');
      final headingTop = tester.getRect(button('Heading')).top;
      expect(
        tester.getRect(button('Normal text')).bottom,
        lessThanOrEqualTo(headingTop),
        reason: 'strip above the Heading button',
      );
      expect(
        tester.getRect(button('Normal text')).right,
        greaterThan(200),
        reason: 'Normal text starts past the right edge',
      );
      await tester.drag(button('Heading 1'), const Offset(-1000, 0));
      await tester.pumpAndSettle();
      final normal = tester.getRect(button('Normal text'));
      expect(normal.left, greaterThanOrEqualTo(0), reason: 'reached left');
      expect(normal.right, lessThanOrEqualTo(200), reason: 'reached right');

      await pickEntry(tester, 'Normal text');

      expect(controller.blockRanges, isEmpty);
      expect(field.focusNode.hasFocus, isTrue, reason: 'focused after');
    });
  });

  group('Heading strip closes', () {
    final rows =
        <
          ({
            String name,
            Future<void> Function(WidgetTester, ScrollController) close,
          })
        >[
          (
            name: 'on a second tap of Heading',
            close: (tester, _) => tapButton(tester, 'Heading'),
          ),
          (
            name: 'when the button row is dragged sideways',
            close: (tester, _) async {
              await tester.drag(button('Heading'), const Offset(300, 0));
              await tester.pumpAndSettle();
            },
          ),
          (
            name: 'when the editor scroll view scrolls',
            close: (tester, editorScroll) async {
              final before = editorScroll.offset;
              editorScroll.jumpTo(before + 200);
              await tester.pumpAndSettle();
              expect(
                editorScroll.offset,
                isNot(before),
                reason: 'the editor scroll view scrolled',
              );
            },
          ),
        ];
    for (final row in rows) {
      toolbarTest(row.name, (tester) async {
        final editorScroll = ScrollController();
        addTearDown(editorScroll.dispose);
        final controller = FacetEditingController(text: 'hello');
        await pumpToolbar(
          tester,
          controller,
          withField: true,
          width: 200,
          editorScrollController: editorScroll,
        );
        await focusField(tester, const TextSelection.collapsed(offset: 2));
        final field = tester.widget<EditableText>(find.byType(EditableText));
        await revealButton(tester, 'Heading');
        await openPicker(tester);
        expect(button('Heading 1'), findsOneWidget, reason: 'strip open');

        await row.close(tester, editorScroll);

        expect(field.focusNode.hasFocus, isTrue, reason: 'field focused');
        expect(find.byType(FormattingToolbar), findsOneWidget);
        for (final label in pickerLabels) {
          expect(button(label), findsNothing, reason: '$label after closing');
        }
      });
    }
  });

  group('Heading strip and an editor scroll already running', () {
    toolbarTest('a scroll running when the strip opens leaves it open; a '
        'later editor scroll closes it', (tester) async {
      final editorScroll = ScrollController();
      addTearDown(editorScroll.dispose);
      final controller = FacetEditingController(text: 'hello');
      await pumpToolbar(
        tester,
        controller,
        withField: true,
        editorScrollController: editorScroll,
      );
      await focusField(tester, const TextSelection.collapsed(offset: 2));
      await tester.pumpAndSettle();
      final start = editorScroll.offset;

      unawaited(
        editorScroll.animateTo(
          start + 100,
          duration: const Duration(milliseconds: 300),
          curve: Curves.linear,
        ),
      );
      await tester.pump();
      expect(
        editorScroll.position.isScrollingNotifier.value,
        isTrue,
        reason: 'the editor is scrolling when Heading is tapped',
      );
      await openPicker(tester);

      expect(editorScroll.offset, start + 100, reason: 'the scroll finished');
      expect(button('Heading 1'), findsOneWidget, reason: 'strip still open');

      editorScroll.jumpTo(start);
      await tester.pumpAndSettle();

      for (final label in pickerLabels) {
        expect(button(label), findsNothing, reason: '$label after scrolling');
      }
    });
  });

  group('Heading strip over a selection that disables Heading', () {
    toolbarTest('with one facet left, widening the selection from one plain '
        'line to two closes the strip', (tester) async {
      // 'one\ntwo' then 199 bold single-letter words: 199 of 200 facets used
      final controller = FacetEditingController(
        text: 'one\ntwo\n${List.filled(199, 'w').join(' ')}',
      );
      for (var i = 0; i < 199; i++) {
        final word = 8 + 2 * i;
        controller
          ..selection = TextSelection(baseOffset: word, extentOffset: word + 1)
          ..toggleInline(InlineFormat.bold);
      }
      controller.selection = const TextSelection.collapsed(offset: 1);
      expect(controller.formattingBudget.remaining, 1, reason: 'one left');
      await pumpToolbar(tester, controller);
      await openPicker(tester);
      expect(button('Heading 1'), findsOneWidget, reason: 'strip open');

      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 7,
      );
      await tester.pump();

      expect(enabledState(tester, 'Heading'), Tristate.isFalse);
      for (final label in pickerLabels) {
        expect(button(label), findsNothing, reason: '$label after widening');
      }
    });
  });

  group('Heading button inside a code block', () {
    toolbarTest('Heading stays enabled with the caret in a code block', (
      tester,
    ) async {
      final controller = FacetEditingController(text: 'bold\ncode')
        ..selection = const TextSelection.collapsed(offset: 7)
        ..toggleBlock(BlockFormat.codeBlock);
      await pumpToolbar(tester, controller);
      expect(controller.isSelectionInCodeBlock(), isTrue);

      expect(enabledState(tester, 'Heading'), Tristate.isTrue);
    });
  });

  group('Heading picker', () {
    toolbarTest('Normal text has space before its checkmark', (tester) async {
      await pumpToolbar(tester, selected('one', 0, 3));
      await openPicker(tester);
      final label = tester.getTopRight(find.text('Normal text')).dx;
      final check = tester.getTopLeft(find.byIcon(Icons.check)).dx;
      expect(check - label, greaterThanOrEqualTo(12));
    });

    toolbarTest('Heading opens four entries, each a button with a selected '
        'state', (tester) async {
      await pumpToolbar(tester, selected('one\ntwo', 0, 7));

      await openPicker(tester);

      for (final label in pickerLabels) {
        expect(button(label), findsOneWidget, reason: label);
        final node = tester.getSemantics(button(label));
        expect(node.label, label);
        expect(node.flagsCollection.isButton, isTrue, reason: label);
        expect(
          node.flagsCollection.isSelected,
          isNot(Tristate.none),
          reason: '$label exposes a selected state',
        );
      }
    });

    final rows =
        <
          ({
            String name,
            FacetEditingController Function() controller,
            List<BlockRange> before,
            String entry,
            List<BlockRange> after,
          })
        >[
          (
            name: 'Heading 2 over two plain lines heads both at level 2',
            controller: () => selected('one\ntwo', 0, 7),
            before: [],
            entry: 'Heading 2',
            after: [
              const BlockRange(BlockFormat.heading, 0, 3, level: 2),
              const BlockRange(BlockFormat.heading, 4, 7, level: 2),
            ],
          ),
          (
            name: 'Heading 3 over two H2 lines changes both to level 3',
            controller: () => headed('one\ntwo', 0, 7, 2),
            before: [
              const BlockRange(BlockFormat.heading, 0, 3, level: 2),
              const BlockRange(BlockFormat.heading, 4, 7, level: 2),
            ],
            entry: 'Heading 3',
            after: [
              const BlockRange(BlockFormat.heading, 0, 3, level: 3),
              const BlockRange(BlockFormat.heading, 4, 7, level: 3),
            ],
          ),
        ];
    for (final row in rows) {
      toolbarTest('${row.name} and closes the picker', (tester) async {
        final controller = row.controller();
        expect(controller.blockRanges, row.before, reason: 'before');
        await pumpToolbar(tester, controller);

        await pickHeading(tester, row.entry);

        expect(controller.blockRanges, row.after);
        for (final label in pickerLabels) {
          expect(button(label), findsNothing, reason: '$label after picking');
        }
      });
    }
  });

  group('Heading active state', () {
    toolbarTest('over H2 lines Heading and the Heading 2 entry are selected', (
      tester,
    ) async {
      final controller = headed('one\ntwo', 0, 7, 2);
      expect(controller.activeHeadingLevel(), 2);
      await pumpToolbar(tester, controller);

      expect(selectedState(tester, 'Heading'), Tristate.isTrue);
      await openPicker(tester);
      final want = {
        'Heading 1': Tristate.isFalse,
        'Heading 2': Tristate.isTrue,
        'Heading 3': Tristate.isFalse,
      };
      for (final entry in want.entries) {
        expect(
          selectedState(tester, entry.key),
          entry.value,
          reason: entry.key,
        );
      }
    });

    toolbarTest('on a plain line Heading is not selected', (tester) async {
      final controller = selected('one', 0, 3);
      expect(controller.activeHeadingLevel(), isNull);
      await pumpToolbar(tester, controller);

      expect(selectedState(tester, 'Heading'), Tristate.isFalse);
    });
  });

  group('Heading picker in an empty composer', () {
    final rows = <({List<String> entries, List<BlockRange> want})>[
      (
        entries: ['Heading 2'],
        want: [const BlockRange(BlockFormat.heading, 0, 5, level: 2)],
      ),
      (entries: ['Heading 2', 'Normal text'], want: []),
      (entries: ['Heading 2', 'Heading 2'], want: []),
    ];
    for (final row in rows) {
      toolbarTest('${row.entries.join(' then ')} then typing "Title"', (
        tester,
      ) async {
        final controller = FacetEditingController();
        await pumpToolbar(tester, controller, withField: true);
        await focusField(tester, const TextSelection.collapsed(offset: 0));

        for (final entry in row.entries) {
          await pickHeading(tester, entry);
        }
        await typeAs(tester, 'Title', 5);

        expect(controller.text, 'Title');
        expect(controller.blockRanges, row.want);
      });
    }
  });

  group('Heading removal', () {
    final rows =
        <
          ({
            String name,
            FacetEditingController Function() controller,
            List<BlockRange> before,
            String entry,
          })
        >[
          (
            name: 'Normal text on an H2 line removes the heading',
            controller: () => headed('title', 2, 2, 2),
            before: [const BlockRange(BlockFormat.heading, 0, 5, level: 2)],
            entry: 'Normal text',
          ),
          (
            name: 'Heading 2 on an H2 line removes the heading',
            controller: () => headed('title', 2, 2, 2),
            before: [const BlockRange(BlockFormat.heading, 0, 5, level: 2)],
            entry: 'Heading 2',
          ),
          (
            name:
                'Normal text over H1, H2 and plain lines removes every '
                'heading and adds none',
            controller: () => headed('one\ntwo\nthree', 0, 3, 1)
              ..selection = const TextSelection.collapsed(offset: 5)
              ..toggleBlock(BlockFormat.heading, level: 2)
              ..selection = const TextSelection(
                baseOffset: 0,
                extentOffset: 13,
              ),
            before: [
              const BlockRange(BlockFormat.heading, 0, 3),
              const BlockRange(BlockFormat.heading, 4, 7, level: 2),
            ],
            entry: 'Normal text',
          ),
        ];
    for (final row in rows) {
      toolbarTest(row.name, (tester) async {
        final controller = row.controller();
        expect(controller.blockRanges, row.before, reason: 'before');
        await pumpToolbar(tester, controller);

        await pickHeading(tester, row.entry);

        expect(controller.blockRanges, isEmpty);
      });
    }
  });

  group('Heading picker keeps the field focused', () {
    toolbarTest('mouse taps on Heading and Heading 1 keep focus and '
        'selection', (tester) async {
      final controller = FacetEditingController(text: 'hello world');
      await pumpToolbar(tester, controller, withField: true);
      const selection = TextSelection(baseOffset: 2, extentOffset: 5);
      await focusField(tester, selection);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.focusNode.hasFocus, isTrue, reason: 'focused before');
      expect(controller.selection, selection, reason: 'selection before');

      await openPicker(tester, kind: PointerDeviceKind.mouse);
      expect(field.focusNode.hasFocus, isTrue, reason: 'focused, picker open');
      expect(controller.selection, selection, reason: 'selection, picker open');

      await pickEntry(tester, 'Heading 1', kind: PointerDeviceKind.mouse);
      expect(field.focusNode.hasFocus, isTrue, reason: 'focused after');
      expect(controller.selection, selection, reason: 'selection after');
      expect(controller.blockRanges, [
        const BlockRange(BlockFormat.heading, 0, 11),
      ]);
    });
  });
}
