import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/semantics_helpers.dart';

/// Asserts the semantics node [finder] locates is at least 48x48, the
/// Android minimum (which also covers the iOS 44pt minimum).
void expectTapTargetAtLeast48(WidgetTester tester, Finder finder) {
  final size = tester.getSemantics(finder).rect.size;
  expect(
    size.width >= 48 && size.height >= 48,
    isTrue,
    reason: 'tap target must be at least 48x48, found $size',
  );
}

/// Taps the control [finder] locates near the bottom-right corner of its
/// on-screen bounds, after checking that point lies outside [oldBounds]
/// (where the control used to end), so the tap proves the added area acts.
Future<void> tapInsideAddedArea(
  WidgetTester tester,
  Finder finder, {
  required Rect oldBounds,
}) async {
  final point = tester.getRect(finder).bottomRight - const Offset(2, 2);
  expect(
    oldBounds.contains(point),
    isFalse,
    reason: 'the tap point must sit outside the old visual bounds',
  );
  await tester.tapAt(point);
}

/// Labels of every node a screen reader announces on its own: visible,
/// not hidden and not merged into a parent node.
List<String> announcedLabels(WidgetTester tester, Finder anyNode) => [
  for (final node in allSemanticsNodes(tester, anyNode))
    if (!node.isInvisible &&
        !node.isMergedIntoParent &&
        !node.getSemanticsData().flagsCollection.isHidden &&
        node.getSemanticsData().label.isNotEmpty)
      node.getSemanticsData().label,
];

/// Activatable nodes that carry neither a label nor a tooltip, which a
/// screen reader can only announce as "button" or not at all.
List<SemanticsNode> unlabeledActivatableNodes(
  WidgetTester tester,
  Finder anyNode,
) => [
  for (final node in activatableNodes(tester, anyNode))
    if (!node.isInvisible &&
        node.getSemanticsData().label.isEmpty &&
        node.getSemanticsData().tooltip.isEmpty)
      node,
];
