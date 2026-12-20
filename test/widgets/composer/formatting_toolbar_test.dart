import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:coves_flutter/theme/coves_palette.dart';
import 'package:coves_flutter/widgets/composer/facet_editing_controller.dart';
import 'package:coves_flutter/widgets/composer/formatting_toolbar.dart';
import 'package:coves_flutter/widgets/icons/lucide_icon_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'formatting_toolbar_test_helpers.dart';

/// Semantic labels of the eight toolbar buttons, in display order.
const buttonLabels = [
  'Bold',
  'Italic',
  'Strikethrough',
  'Spoiler',
  'Code',
  'Quote',
  'Heading',
  'Code block',
];

/// The color the button labelled [label] renders its glyph in.
Color iconColor(WidgetTester tester, String label) {
  expect(button(label), findsOneWidget, reason: 'toolbar button "$label"');
  final painters = find.descendant(
    of: button(label),
    matching: find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is LucideIconPainter,
    ),
  );
  if (painters.evaluate().isNotEmpty) {
    return (tester.widget<CustomPaint>(painters.first).painter!
            as LucideIconPainter)
        .color;
  }
  final icons = find.descendant(of: button(label), matching: find.byType(Icon));
  expect(icons, findsOneWidget, reason: 'glyph inside "$label"');
  final icon = tester.widget<Icon>(icons);
  return icon.color ?? IconTheme.of(tester.element(icons)).color!;
}

/// The active tile color: accent at 16% alpha.
final activeTileColor = CovesPalette.dark.accent.withValues(alpha: 0.16);

/// The fill colors of the [BoxDecoration]s drawn inside the button labelled
/// [label].
List<Color> tileColors(WidgetTester tester, String label) {
  expect(button(label), findsOneWidget, reason: 'toolbar button "$label"');
  return find
      .descendant(of: button(label), matching: find.byType(DecoratedBox))
      .evaluate()
      .map((element) => (element.widget as DecoratedBox).decoration)
      .whereType<BoxDecoration>()
      .map((decoration) => decoration.color)
      .whereType<Color>()
      .where((color) => color.a > 0)
      .toList();
}

/// The color the [LucideGlyph] inside the button labelled [label] is given.
Color? glyphColor(WidgetTester tester, String label) {
  expect(button(label), findsOneWidget, reason: 'toolbar button "$label"');
  final glyph = find.descendant(
    of: button(label),
    matching: find.byType(LucideGlyph),
  );
  expect(glyph, findsOneWidget, reason: 'glyph inside "$label"');
  return tester.widget<LucideGlyph>(glyph).color;
}

/// The scroll fade over the button row's right edge.
final scrollFade = find.byKey(const ValueKey('formattingToolbarScrollFade'));

/// The scroll fade over the button row's left edge.
final scrollFadeStart = find.byKey(
  const ValueKey('formattingToolbarScrollFadeStart'),
);

/// A host control with its own semantic label, calling [onTap] when tapped.
Widget hostControl(String label, {VoidCallback? onTap}) => GestureDetector(
  behavior: HitTestBehavior.opaque,
  onTap: onTap,
  child: Semantics(
    container: true,
    button: true,
    label: label,
    child: const SizedBox(width: 32, height: 32),
  ),
);

void main() {
  group('FormattingToolbar acceptance (empty composer)', () {
    toolbarTest('Quote then typing quotes the typed line', (tester) async {
      final controller = FacetEditingController();
      await pumpToolbar(tester, controller, withField: true);
      await focusField(tester, const TextSelection.collapsed(offset: 0));

      await tapButton(tester, 'Quote');
      await typeAs(tester, 'hi', 2);

      expect(controller.blockRanges, [
        const BlockRange(BlockFormat.blockquote, 0, 2),
      ]);
      expect(selectedState(tester, 'Quote'), Tristate.isTrue);
    });

    toolbarTest('Code block toggles on and off and typing stays plain', (
      tester,
    ) async {
      final controller = FacetEditingController();
      await pumpToolbar(tester, controller, withField: true);
      await focusField(tester, const TextSelection.collapsed(offset: 0));

      await tapButton(tester, 'Code block');
      expect(controller.blockRanges, [
        const BlockRange(BlockFormat.codeBlock, 0, 0),
      ]);
      expect(selectedState(tester, 'Code block'), Tristate.isTrue);

      await tapButton(tester, 'Code block');
      expect(controller.blockRanges, isEmpty);
      expect(selectedState(tester, 'Code block'), Tristate.isFalse);

      await typeAs(tester, 'x', 1);
      expect(controller.blockRanges, isEmpty);
    });
  });

  group('FormattingToolbar contents', () {
    toolbarTest('eight buttons in PRD order between the host controls', (
      tester,
    ) async {
      await pumpToolbar(
        tester,
        FacetEditingController(),
        leading: [hostControl('Host leading')],
        trailing: [hostControl('Host trailing')],
      );

      final order = ['Host leading', ...buttonLabels, 'Host trailing'];
      for (final label in order) {
        expect(button(label), findsOneWidget, reason: label);
      }
      for (var i = 1; i < order.length; i++) {
        expect(
          tester.getCenter(button(order[i])).dx,
          greaterThan(tester.getCenter(button(order[i - 1])).dx),
          reason: '${order[i]} sits right of ${order[i - 1]}',
        );
      }
    });

    toolbarTest('one divider between Code and Quote, centered in the gap', (
      tester,
    ) async {
      await pumpToolbar(tester, FacetEditingController());

      for (var i = 1; i < buttonLabels.length; i++) {
        expect(
          tester.getCenter(button(buttonLabels[i])).dx,
          greaterThan(tester.getCenter(button(buttonLabels[i - 1])).dx),
          reason: '${buttonLabels[i]} sits right of ${buttonLabels[i - 1]}',
        );
      }
      final divider = find.descendant(
        of: find.byType(FormattingToolbar),
        matching: find.byType(VerticalDivider),
      );
      expect(divider, findsOneWidget, reason: 'one group divider');
      final rect = tester.getRect(divider);
      final codeRight = tester.getRect(button('Code')).right;
      final quoteLeft = tester.getRect(button('Quote')).left;
      expect(rect.left, greaterThanOrEqualTo(codeRight), reason: 'after Code');
      expect(rect.right, lessThanOrEqualTo(quoteLeft), reason: 'before Quote');
      expect(rect.center.dx, closeTo((codeRight + quoteLeft) / 2, 0.5));
      expect(rect.height, greaterThan(0), reason: 'the divider is drawn');
    });

    toolbarTest('with no host controls only the eight buttons', (tester) async {
      await pumpToolbar(tester, FacetEditingController());

      final labels = find.semantics
          .byPredicate((node) => node.flagsCollection.isButton)
          .evaluate()
          .map((node) => node.label)
          .toList();
      expect(labels, unorderedEquals(buttonLabels));
    });
  });

  group('FormattingToolbar applies formats to the selection', () {
    final rows =
        <({String label, List<InlineRange> inline, List<BlockRange> block})>[
          (
            label: 'Bold',
            inline: [const InlineRange(InlineFormat.bold, 0, 5)],
            block: [],
          ),
          (
            label: 'Italic',
            inline: [const InlineRange(InlineFormat.italic, 0, 5)],
            block: [],
          ),
          (
            label: 'Strikethrough',
            inline: [const InlineRange(InlineFormat.strikethrough, 0, 5)],
            block: [],
          ),
          (
            label: 'Spoiler',
            inline: [const InlineRange(InlineFormat.spoiler, 0, 5)],
            block: [],
          ),
          (
            label: 'Code',
            inline: [const InlineRange(InlineFormat.code, 0, 5)],
            block: [],
          ),
          (
            label: 'Quote',
            inline: [],
            block: [const BlockRange(BlockFormat.blockquote, 0, 11)],
          ),
          (
            label: 'Code block',
            inline: [],
            block: [const BlockRange(BlockFormat.codeBlock, 0, 11)],
          ),
        ];
    for (final row in rows) {
      toolbarTest('${row.label} over "hello" in "hello world"', (tester) async {
        final controller = selected('hello world', 0, 5);
        await pumpToolbar(tester, controller);

        await tapButton(tester, row.label);

        expect(controller.inlineRanges, row.inline);
        expect(controller.blockRanges, row.block);
      });
    }
  });

  group('FormattingToolbar at a collapsed caret', () {
    toolbarTest('Bold arms the caret so typed text is bold', (tester) async {
      final controller = FacetEditingController(text: 'ab');
      await pumpToolbar(tester, controller, withField: true);
      await focusField(tester, const TextSelection.collapsed(offset: 1));

      await tapButton(tester, 'Bold');
      await typeAs(tester, 'aXYb', 3);

      expect(controller.inlineRanges, [
        const InlineRange(InlineFormat.bold, 1, 3),
      ]);
    });
  });

  group('FormattingToolbar active state', () {
    toolbarTest('Bold follows the selection on one mounted toolbar', (
      tester,
    ) async {
      final controller = selected('hello world', 0, 5)
        ..toggleInline(InlineFormat.bold);
      await pumpToolbar(tester, controller);

      final steps = <({String name, TextSelection selection, Tristate want})>[
        (
          name: 'fully bold',
          selection: const TextSelection(baseOffset: 0, extentOffset: 5),
          want: Tristate.isTrue,
        ),
        (
          name: 'partly bold',
          selection: const TextSelection(baseOffset: 3, extentOffset: 8),
          want: Tristate.isFalse,
        ),
        (
          name: 'plain',
          selection: const TextSelection(baseOffset: 6, extentOffset: 11),
          want: Tristate.isFalse,
        ),
      ];
      for (final step in steps) {
        controller.selection = step.selection;
        await tester.pump();
        expect(selectedState(tester, 'Bold'), step.want, reason: step.name);
      }

      controller.selection = const TextSelection.collapsed(offset: 8);
      await tester.pump();
      await tapButton(tester, 'Bold');
      expect(
        selectedState(tester, 'Bold'),
        Tristate.isTrue,
        reason: 'armed at the caret',
      );
    });

    toolbarTest('the active button renders in a different color', (
      tester,
    ) async {
      final controller = selected('hello world', 0, 5)
        ..toggleInline(InlineFormat.bold);
      await pumpToolbar(tester, controller);

      final active = iconColor(tester, 'Bold');
      controller.selection = const TextSelection(
        baseOffset: 6,
        extentOffset: 11,
      );
      await tester.pump();
      final inactive = iconColor(tester, 'Bold');

      expect(active, isNot(inactive));
    });
  });

  group('FormattingToolbar toggles formats off', () {
    toolbarTest('active Bold over a bold selection removes the bold', (
      tester,
    ) async {
      final controller = selected('hello world', 0, 5)
        ..toggleInline(InlineFormat.bold);
      await pumpToolbar(tester, controller);

      await tapButton(tester, 'Bold');

      expect(controller.inlineRanges, isEmpty);
    });

    toolbarTest('Bold tapped twice at the caret leaves typed text plain', (
      tester,
    ) async {
      final controller = FacetEditingController(text: 'ab');
      await pumpToolbar(tester, controller, withField: true);
      await focusField(tester, const TextSelection.collapsed(offset: 1));

      await tapButton(tester, 'Bold');
      await tapButton(tester, 'Bold');
      await typeAs(tester, 'aXYb', 3);

      expect(controller.text, 'aXYb');
      expect(controller.inlineRanges, isEmpty);
    });

    toolbarTest('active Quote removes the quote', (tester) async {
      final controller = selected('hello world', 0, 5)
        ..toggleBlock(BlockFormat.blockquote);
      await pumpToolbar(tester, controller);

      await tapButton(tester, 'Quote');

      expect(controller.blockRanges, isEmpty);
    });
  });

  group('FormattingToolbar button styling', () {
    toolbarTest('caret in bold text: Bold has the accent tile, Italic none', (
      tester,
    ) async {
      final controller = selected('hello world', 0, 5)
        ..toggleInline(InlineFormat.bold)
        ..selection = const TextSelection.collapsed(offset: 2);
      await pumpToolbar(tester, controller);

      expect(selectedState(tester, 'Bold'), Tristate.isTrue);
      expect(glyphColor(tester, 'Bold'), CovesPalette.dark.accent);
      expect(tileColors(tester, 'Bold'), [activeTileColor]);
      expect(tileColors(tester, 'Italic'), isEmpty, reason: 'Italic tile');
    });

    toolbarTest('caret in a code block: inline buttons muted, no tile, '
        'disabled', (tester) async {
      final controller = FacetEditingController(text: 'code')
        ..selection = const TextSelection.collapsed(offset: 2)
        ..toggleBlock(BlockFormat.codeBlock);
      await pumpToolbar(tester, controller);

      for (final label in const [
        'Bold',
        'Italic',
        'Strikethrough',
        'Spoiler',
        'Code',
      ]) {
        expect(
          glyphColor(tester, label),
          CovesPalette.dark.textMuted,
          reason: label,
        );
        expect(tileColors(tester, label), isEmpty, reason: '$label tile');
        expect(enabledState(tester, label), Tristate.isFalse, reason: label);
      }
    });
  });

  group('FormattingToolbar scroll fade', () {
    toolbarTest('a narrow row shows the fade until scrolled to its end', (
      tester,
    ) async {
      await pumpToolbar(tester, selected('hello world', 0, 5), width: 200);

      expect(scrollFade, findsOneWidget, reason: 'row can scroll right');
      await tester.drag(button('Bold'), const Offset(-1000, 0));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(button('Code block')).right,
        lessThanOrEqualTo(200),
        reason: 'scrolled to the end',
      );
      expect(scrollFade, findsNothing, reason: 'row at its end');
    });

    toolbarTest('a narrow row fades its left edge once scrolled from its '
        'start and its right edge until its end', (tester) async {
      // 32 of the 200 go to the host control: the row is 168 of its 368
      await pumpToolbar(
        tester,
        selected('hello world', 0, 5),
        width: 200,
        leading: [hostControl('Host leading')],
      );
      final row = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(FormattingToolbar),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;

      expect(scrollFade, findsOneWidget, reason: 'start: right fade');
      expect(scrollFadeStart, findsNothing, reason: 'start: no left fade');

      row.jumpTo(80);
      await tester.pump();
      expect(scrollFade, findsOneWidget, reason: 'middle: right fade');
      expect(scrollFadeStart, findsOneWidget, reason: 'middle: left fade');

      row.jumpTo(200);
      await tester.pump();
      expect(scrollFade, findsNothing, reason: 'end: no right fade');
      expect(scrollFadeStart, findsOneWidget, reason: 'end: left fade');

      final fade = tester.getRect(scrollFadeStart);
      expect(fade.left, 32, reason: 'at the row\'s left edge');
      expect(fade.width, 24);
      final gradient =
          (tester
                          .widget<DecoratedBox>(
                            find.descendant(
                              of: scrollFadeStart,
                              matching: find.byType(DecoratedBox),
                            ),
                          )
                          .decoration
                      as BoxDecoration)
                  .gradient!
              as LinearGradient;
      expect(gradient.colors, [
        CovesPalette.dark.surface,
        CovesPalette.dark.surface.withValues(alpha: 0),
      ]);
      expect(gradient.begin, Alignment.centerLeft);
      expect(gradient.end, Alignment.centerRight);
    });

    toolbarTest('a row that fits shows no fade', (tester) async {
      await pumpToolbar(tester, selected('hello world', 0, 5), width: 800);

      expect(
        tester.getRect(button('Code block')).right,
        lessThanOrEqualTo(800),
      );
      expect(scrollFade, findsNothing);
    });
  });

  group('FormattingToolbar at a narrow width', () {
    toolbarTest('the button row scrolls and the host controls stay usable', (
      tester,
    ) async {
      final taps = <String>[];
      final controller = selected('hello world', 0, 5);
      await pumpToolbar(
        tester,
        controller,
        width: 200,
        leading: [
          hostControl('Host leading', onTap: () => taps.add('leading')),
        ],
        trailing: [
          hostControl('Host trailing', onTap: () => taps.add('trailing')),
        ],
      );
      expect(tester.takeException(), isNull);

      for (final label in buttonLabels) {
        expect(button(label), findsOneWidget, reason: label);
        expect(
          tester.getSize(button(label)),
          const Size(44, 44),
          reason: label,
        );
      }

      for (final label in ['Host leading', 'Host trailing']) {
        expect(button(label), findsOneWidget, reason: label);
        final rect = tester.getRect(button(label));
        expect(rect.left, greaterThanOrEqualTo(0), reason: label);
        expect(rect.right, lessThanOrEqualTo(200), reason: label);
      }
      await tester.tap(button('Host leading'));
      await tester.tap(button('Host trailing'));
      await tester.pump();
      expect(taps, ['leading', 'trailing']);

      expect(button('Code block'), findsOneWidget, reason: 'Code block');
      final before = tester.getCenter(button('Code block')).dx;
      await tester.drag(button('Bold'), const Offset(-1000, 0));
      await tester.pumpAndSettle();
      final after = tester.getCenter(button('Code block')).dx;
      expect(after, lessThan(before));
      expect(after, lessThan(200));

      for (final label in ['Host leading', 'Host trailing']) {
        final rect = tester.getRect(button(label));
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$label after');
        expect(rect.right, lessThanOrEqualTo(200), reason: '$label after');
      }
      await tester.tap(button('Host leading'));
      await tester.tap(button('Host trailing'));
      await tester.pump();
      expect(taps, ['leading', 'trailing', 'leading', 'trailing']);

      await tapButton(tester, 'Code block');
      expect(controller.blockRanges, [
        const BlockRange(BlockFormat.codeBlock, 0, 11),
      ]);
      expect(tester.takeException(), isNull);
    });
  });

  group('FormattingToolbar inside a code block', () {
    const inlineLabels = ['Bold', 'Italic', 'Strikethrough', 'Spoiler', 'Code'];

    toolbarTest('inline buttons disable inside and re-enable outside', (
      tester,
    ) async {
      final controller = selected('bold\ncode', 0, 4)
        ..toggleInline(InlineFormat.bold)
        ..selection = const TextSelection.collapsed(offset: 7)
        ..toggleBlock(BlockFormat.codeBlock);
      await pumpToolbar(tester, controller);

      void expectInlineEnabled(Tristate want, String where) {
        for (final label in inlineLabels) {
          expect(button(label), findsOneWidget, reason: label);
          expect(
            tester.getSemantics(button(label)).flagsCollection.isEnabled,
            want,
            reason: '$label $where',
          );
        }
      }

      expectInlineEnabled(Tristate.isFalse, 'inside the code block');
      await tapButton(tester, 'Italic');
      expect(controller.inlineRanges, [
        const InlineRange(InlineFormat.bold, 0, 4),
      ]);

      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 4,
      );
      await tester.pump();
      expectInlineEnabled(Tristate.isTrue, 'outside the code block');

      controller.selection = const TextSelection.collapsed(offset: 7);
      await tester.pump();
      expectInlineEnabled(Tristate.isFalse, 'back inside');
    });

    toolbarTest('Quote and Code block still work inside the code block', (
      tester,
    ) async {
      final controller = FacetEditingController(text: 'bold\ncode')
        ..selection = const TextSelection.collapsed(offset: 7)
        ..toggleBlock(BlockFormat.codeBlock);
      await pumpToolbar(tester, controller);

      await tapButton(tester, 'Quote');
      expect(
        controller.blockRanges,
        unorderedEquals([
          const BlockRange(BlockFormat.codeBlock, 5, 9),
          const BlockRange(BlockFormat.blockquote, 5, 9),
        ]),
      );

      await tapButton(tester, 'Code block');
      expect(controller.blockRanges, [
        const BlockRange(BlockFormat.blockquote, 5, 9),
      ]);
    });
  });

  group('FormattingToolbar semantics', () {
    toolbarTest('each button is a labelled button with a selected state', (
      tester,
    ) async {
      await pumpToolbar(tester, FacetEditingController());

      for (final label in buttonLabels) {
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

    toolbarTest('with no selection every button is disabled and unselected', (
      tester,
    ) async {
      final controller = FacetEditingController(text: 'hello world');
      await pumpToolbar(tester, controller);
      expect(controller.selection.isValid, isFalse, reason: 'never focused');

      for (final label in buttonLabels) {
        expect(button(label), findsOneWidget, reason: label);
        final flags = tester.getSemantics(button(label)).flagsCollection;
        expect(flags.isEnabled, Tristate.isFalse, reason: '$label enabled');
        expect(flags.isSelected, Tristate.isFalse, reason: '$label selected');
      }
    });
  });

  group('FormattingToolbar keeps the field focused', () {
    toolbarTest('a mouse tap on Bold keeps focus and selection', (
      tester,
    ) async {
      final controller = FacetEditingController(text: 'hello world');
      await pumpToolbar(tester, controller, withField: true);
      await focusField(
        tester,
        const TextSelection(baseOffset: 2, extentOffset: 5),
      );
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.focusNode.hasFocus, isTrue, reason: 'focused before');
      expect(
        controller.selection,
        const TextSelection(baseOffset: 2, extentOffset: 5),
        reason: 'selection before',
      );

      expect(button('Bold'), findsOneWidget, reason: 'toolbar button "Bold"');
      await tester.tap(button('Bold'), kind: PointerDeviceKind.mouse);
      await tester.pump();

      expect(field.focusNode.hasFocus, isTrue, reason: 'focused after');
      expect(
        controller.selection,
        const TextSelection(baseOffset: 2, extentOffset: 5),
        reason: 'selection after',
      );
      expect(controller.inlineRanges, [
        const InlineRange(InlineFormat.bold, 2, 5),
      ]);
    });
  });
}
