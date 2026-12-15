import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/constants/app_typography.dart';
import 'package:coves_flutter/providers/sign_in_progress_tracker.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../test_helpers/font_identity.dart';

void main() {
  test('the Coves wordmark uses Fraunces Bold', () {
    expect(AppTypography.display.fontFamily, 'Fraunces');
    expect(AppTypography.display.fontWeight, FontWeight.w700);
  });

  testWidgets('Welcome back uses Fraunces SemiBold', (tester) async {
    // LoginScreen over LandingScreen: its display-family text renders
    // unconditionally, while the landing screen's only reaches the Text
    // fallback when the logo SVG fails to load - an error path that also
    // calls Sentry. A GoRouter is needed because the app bar asks whether it
    // can pop. LoginScreen reads the sign-in tracker from the tree.
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (context, state) => const LoginScreen()),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<SignInProgressTracker>(
        create: (_) => SignInProgressTracker(),
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    final heading = find.text('Welcome back');
    expect(heading, findsOneWidget);

    final spans = renderedSpans(tester, heading);
    expect(spans, hasLength(1));
    final style = spans.single.style;
    expect(style?.fontFamily, 'Fraunces');
    expect(style?.fontWeight, FontWeight.w600);
    expect(rendersInFamily(style, AppTypography.fontFamily), isFalse);
  });
}
