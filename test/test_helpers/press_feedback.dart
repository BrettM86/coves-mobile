import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Inspect the ink that actually handles the press, including any local
/// overrides and Material button styles resolved inside the widget.
Future<void> expectPressFeedback(
  WidgetTester tester,
  Finder target, {
  required bool tinted,
}) async {
  final gesture = await tester.startGesture(tester.getCenter(target));
  await tester.pump(const Duration(milliseconds: 150));
  final finder = find.descendant(
    of: target,
    matching: find.bySubtype<InkResponse>(),
    matchRoot: true,
  );
  final ink = tester.widget<InkResponse>(finder);
  final theme = Theme.of(tester.element(finder));
  final highlight =
      ink.overlayColor?.resolve({WidgetState.pressed}) ??
      ink.highlightColor ??
      theme.highlightColor;
  await gesture.cancel();
  await tester.pumpAndSettle();
  expect(highlight.a, tinted ? greaterThan(0) : isZero, reason: '$target');
  expect(
    ink.splashFactory ?? theme.splashFactory,
    NoSplash.splashFactory,
    reason: '$target',
  );
}
