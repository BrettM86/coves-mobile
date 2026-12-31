import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/theme/coves_palette.dart';
import 'package:coves_flutter/widgets/status_bar_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pumps [child] under the real application theme.
///
/// Most widget tests in this suite pump a bare `MaterialApp`, which silently
/// applies Material's *default light* theme - so nothing they render can
/// observe the app's actual colors or typography. Use this helper whenever a
/// test needs to assert against themed values.
///
/// Must be awaited from inside `testWidgets`: the theme pulls fonts through
/// `google_fonts`, whose loader only stays inert inside the fake-async zone
/// that `testWidgets` installs.
Future<void> pumpUnderAppTheme(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(body: child),
    ),
  );
}

/// Both collapsing headers protect the full top inset as the banner recedes.
Future<void> expectStatusBarFade(
  WidgetTester tester, {
  required double collapseOffset,
}) async {
  final scroll = find.bySubtype<CustomScrollView>().first;
  final controller = tester.widget<CustomScrollView>(scroll).controller!;
  final context = tester.element(scroll);
  final inset = MediaQuery.paddingOf(context).top;
  expect(inset, greaterThan(0));
  final canvas = context.palette.canvas;
  final strip = find.descendant(
    of: find.byType(StatusBarOverlay),
    matching: find.byType(ColoredBox),
  );
  Future<Color> colorAt(double offset) async {
    controller.jumpTo(offset);
    await tester.pump();
    expect(strip, findsOneWidget);
    expect(
      tester.getRect(strip),
      Rect.fromLTWH(0, 0, tester.getSize(scroll).width, inset),
    );
    return tester.widget<ColoredBox>(strip).color;
  }

  expect((await colorAt(0)).a, 0);
  final halfway = await colorAt(collapseOffset / 2);
  expect(halfway.a, allOf(greaterThan(0), lessThan(1)));
  expect(await colorAt(collapseOffset), canvas);
  expect(await colorAt(collapseOffset + kToolbarHeight / 2), canvas);
  expect(await colorAt(collapseOffset + kToolbarHeight + inset), canvas);
  expect(await colorAt(collapseOffset / 2), halfway);
  expect((await colorAt(0)).a, 0);
}
