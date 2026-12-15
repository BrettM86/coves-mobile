import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/theme/coves_palette.dart';
import 'package:coves_flutter/widgets/app_snack_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final kind in SnackBarKind.values) {
      testWidgets('$brightness $kind uses Coastal feedback', (tester) async {
        final theme = brightness == Brightness.light
            ? AppTheme.light
            : AppTheme.dark;
        final palette = theme.extension<CovesPalette>()!;
        await tester.pumpWidget(
          MaterialApp(theme: theme, home: const Scaffold()),
        );
        final messenger = tester.state<ScaffoldMessengerState>(
          find.byType(ScaffoldMessenger),
        );
        var retried = false;
        final bar = appSnackBar(
          'Message',
          kind: kind,
          action: kind == SnackBarKind.error
              ? SnackBarAction(label: 'Retry', onPressed: () => retried = true)
              : null,
        );
        messenger.showSnackBar(bar);
        await tester.pumpAndSettle();

        expect(find.text('Message'), findsOneWidget);
        final style = theme.snackBarTheme;
        expect(bar.behavior ?? style.behavior, SnackBarBehavior.floating);
        expect(bar.margin ?? style.insetPadding, const EdgeInsets.all(16));
        expect(bar.backgroundColor ?? style.backgroundColor, palette.surface);
        final shape = (bar.shape ?? style.shape)! as RoundedRectangleBorder;
        expect(shape.borderRadius, BorderRadius.circular(14));
        final icon = find.descendant(
          of: find.byType(SnackBar),
          matching: find.byType(Icon),
        );
        final color =
            tester.widget<Icon>(icon).color ??
            IconTheme.of(tester.element(icon)).color;
        expect(color, switch (kind) {
          SnackBarKind.success => palette.success,
          SnackBarKind.error => palette.error,
          SnackBarKind.info => palette.textSecondary,
        });
        if (kind == SnackBarKind.error) {
          await tester.pump(const Duration(seconds: 5));
          await tester.tap(find.text('Retry'));
          await tester.pumpAndSettle();
          expect(retried, isTrue);
          expect(find.text('Message'), findsNothing);
        }
      });
    }
  }

  for (final accessible in [false, true]) {
    testWidgets(
      accessible
          ? 'Retry stays usable past eight seconds with accessible navigation'
          : 'Retry expires after eight seconds',
      (tester) async {
        final dispatcher = tester.binding.platformDispatcher;
        addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
        dispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
          accessibleNavigation: accessible,
        );
        await tester.pumpWidget(
          MaterialApp(theme: AppTheme.light, home: const Scaffold()),
        );
        final messenger = tester.state<ScaffoldMessengerState>(
          find.byType(ScaffoldMessenger),
        );
        var retried = false;
        messenger.showSnackBar(
          appSnackBar(
            'Message',
            kind: SnackBarKind.error,
            action: SnackBarAction(
              label: 'Retry',
              onPressed: () => retried = true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 7));
        expect(find.text('Retry'), findsOneWidget);
        await tester.pump(Duration(seconds: accessible ? 2 : 1));
        await tester.pumpAndSettle();
        if (accessible) {
          expect(find.text('Retry'), findsOneWidget);
          await tester.tap(find.text('Retry'));
          await tester.pumpAndSettle();
        }
        expect(retried, accessible);
        expect(find.byType(SnackBar), findsNothing);
      },
    );
  }

  test('success is brief and actionable errors allow time to retry', () {
    SnackBar feedback(SnackBarKind kind) => appSnackBar('Message', kind: kind);
    expect(feedback(SnackBarKind.success).duration, const Duration(seconds: 2));
    expect(feedback(SnackBarKind.info).duration, const Duration(seconds: 4));
    expect(feedback(SnackBarKind.error).duration, const Duration(seconds: 4));
    final actionable = appSnackBar(
      'Message',
      kind: SnackBarKind.error,
      action: SnackBarAction(label: 'Retry', onPressed: () {}),
    );
    expect(actionable.duration, const Duration(seconds: 8));
    expect(actionable.persist, isFalse);
  });
}
