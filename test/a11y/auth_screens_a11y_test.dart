import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:coves_flutter/screens/landing_screen.dart';
import 'package:coves_flutter/widgets/primary_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/semantics_helpers.dart';
import 'a11y_helpers.dart';

/// A fixed surface wide enough for the landing and login rows, which
/// overflow a phone width in the test font.
void useAuthViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Pumps `/` under the app theme, with `/login` and a `/feed` placeholder.
/// `/` is the landing screen with [landing], otherwise a placeholder. With
/// [pushLogin] LoginScreen is pushed over `/`, so it can pop and shows its
/// back button.
Future<GoRouter> pumpAuthRoutes(
  WidgetTester tester, {
  bool landing = false,
  bool pushLogin = false,
}) async {
  useAuthViewport(tester);
  final auth = FakeAuthProvider();
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => landing
            ? const LandingScreen()
            : const Scaffold(body: Text('BASE PLACEHOLDER')),
      ),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(
        path: '/feed',
        builder: (_, _) => const Scaffold(body: Text('FEED PLACEHOLDER')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  if (pushLogin) {
    unawaited(router.push('/login'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
  }
  return router;
}

void main() {
  group('B12 PrimaryButton', () {
    Future<void> pumpButton(
      WidgetTester tester, {
      required String title,
      required VoidCallback onPressed,
      bool disabled = false,
    }) async {
      useAuthViewport(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Center(
              child: PrimaryButton(
                title: title,
                onPressed: onPressed,
                disabled: disabled,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('enabled: one labelled button node whose activation calls '
        'onPressed', (tester) async {
      final handle = tester.ensureSemantics();
      var presses = 0;
      await pumpButton(tester, title: 'Sign in', onPressed: () => presses++);

      final button = find.bySemanticsLabel('Sign in');
      expect(
        tester.getSemantics(button),
        isSemantics(isButton: true, hasTapAction: true),
      );
      expect(activatableLabels(tester, button), ['Sign in']);
      expect(announcedLabels(tester, button), ['Sign in']);

      activateBySemantics(tester, button);
      expect(presses, 1);

      handle.dispose();
    });

    testWidgets('disabled (loading): one labelled disabled button node with '
        'no tap action and no tappable wrapper', (tester) async {
      final handle = tester.ensureSemantics();
      var presses = 0;
      await pumpButton(
        tester,
        title: 'Signing in...',
        onPressed: () => presses++,
        disabled: true,
      );

      final button = find.bySemanticsLabel('Signing in...');
      expect(
        tester.getSemantics(button),
        isSemantics(
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
          hasTapAction: false,
        ),
      );
      expect(announcedLabels(tester, button), ['Signing in...']);
      expect(
        activatableNodes(tester, button),
        isEmpty,
        reason: 'a disabled button exposes no tappable node at all',
      );

      await tester.tap(find.text('Signing in...'));
      expect(presses, 0);

      handle.dispose();
    });
  });

  testWidgets('B12 landing: Sign in and Create account are labelled buttons '
      'that act; Explore communities is at least 48 tall and acts', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final router = await pumpAuthRoutes(tester, landing: true);

    for (final label in ['Sign in', 'Create account']) {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(node.label, label);
      expect(
        node,
        isSemantics(isButton: true, hasTapAction: true),
        reason: '$label must be one button node carrying its label',
      );
    }
    expect(
      unlabeledActivatableNodes(tester, find.bySemanticsLabel('Sign in')),
      isEmpty,
    );

    final explore = find.bySemanticsLabel('Explore communities');
    expect(
      tester.getSemantics(explore),
      isSemantics(isButton: true, hasTapAction: true),
      reason: 'Explore communities must be announced as a button',
    );
    expect(tester.getSemantics(explore).rect.height, greaterThanOrEqualTo(48));

    activateBySemantics(tester, find.bySemanticsLabel('Sign in'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();

    activateBySemantics(tester, explore);
    await tester.pumpAndSettle();
    expect(find.text('FEED PLACEHOLDER'), findsOneWidget);

    handle.dispose();
  });

  testWidgets('B12 landing: a pointer tap in the band around the Explore '
      'communities pill opens the feed', (tester) async {
    await pumpAuthRoutes(tester, landing: true);

    final explore = find.ancestor(
      of: find.text('Explore communities'),
      matching: find.byType(GestureDetector),
    );
    // The visible pill is 40 tall; the 4px band above and below it is the
    // area the 48px target adds.
    final pill = tester.getRect(
      find
          .ancestor(
            of: find.text('Explore communities'),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(pill.height, 40);
    await tapInsideAddedArea(tester, explore.first, oldBounds: pill);
    await tester.pumpAndSettle();
    expect(find.text('FEED PLACEHOLDER'), findsOneWidget);
  });

  testWidgets('B12 login: Sign in is one labelled button that acts, and '
      'What is a handle? is at least 48 tall and acts', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpAuthRoutes(tester, pushLogin: true);

    final signIn = find.bySemanticsLabel('Sign in');
    expect(tester.getSemantics(signIn).label, 'Sign in');
    expect(
      tester.getSemantics(signIn),
      isSemantics(isButton: true, hasTapAction: true),
    );
    activateBySemantics(tester, signIn);
    await tester.pumpAndSettle();
    expect(
      find.text('Please enter your handle'),
      findsOneWidget,
      reason: 'activating Sign in runs the form validation',
    );

    final help = find.bySemanticsLabel('What is a handle?');
    expect(
      tester.getSemantics(help),
      isSemantics(isButton: true, hasTapAction: true),
      reason: 'What is a handle? must be announced as a button',
    );
    expect(tester.getSemantics(help).rect.height, greaterThanOrEqualTo(48));
    activateBySemantics(tester, help);
    await tester.pumpAndSettle();
    expect(find.text('Got it'), findsOneWidget);

    handle.dispose();
  });

  testWidgets('B12 login: a pointer tap in the padding around What is a '
      'handle? opens the help dialog', (tester) async {
    await pumpAuthRoutes(tester, pushLogin: true);

    final row = find.ancestor(
      of: find.text('What is a handle?'),
      matching: find.byType(Row),
    );
    final link = find.ancestor(
      of: row.first,
      matching: find.byType(GestureDetector),
    );
    await tapInsideAddedArea(
      tester,
      link.first,
      oldBounds: tester.getRect(row.first),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Got it'),
      findsOneWidget,
      reason: 'a tap in the padding inside the 48px box must open the dialog',
    );
  });

  testWidgets('B12/A8 login back button is labelled Back and pops', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpAuthRoutes(tester, pushLogin: true);

    final node = tester.getSemantics(find.byIcon(Icons.arrow_back_rounded));
    final data = node.getSemanticsData();
    expect(
      [
        if (data.label.isNotEmpty) data.label,
        if (data.tooltip.isNotEmpty) data.tooltip,
      ].join(' | '),
      'Back',
    );
    expect(node, isSemantics(isButton: true, hasTapAction: true));

    activateSemanticsNode(node);
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.text('BASE PLACEHOLDER'), findsOneWidget);

    handle.dispose();
  });

  testWidgets('B13 login screen text meets the contrast guideline', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpAuthRoutes(tester, pushLogin: true);

    await expectLater(tester, meetsGuideline(textContrastGuideline));

    handle.dispose();
  });

  testWidgets('B14 login screen passes the labelled tap-target guideline and '
      'the handle field stays usable', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpAuthRoutes(tester, pushLogin: true);

    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

    final field = find.byType(EditableText);
    expect(tester.getSemantics(field), isSemantics(isTextField: true));
    await tester.enterText(find.byType(TextFormField), 'alice');
    activateBySemantics(tester, find.bySemanticsLabel('Sign in'));
    await tester.pumpAndSettle();
    expect(
      find.text('Handle must contain a domain (e.g., user.bsky.social)'),
      findsOneWidget,
    );

    handle.dispose();
  });

  testWidgets('guard: tapping outside the handle field still dismisses the '
      'keyboard on the login screen', (tester) async {
    await pumpAuthRoutes(tester, pushLogin: true);

    await tester.tap(find.byType(TextFormField));
    await tester.pump();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );

    await tester.tapAt(tester.getCenter(find.text('Welcome back')));
    await tester.pump();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isFalse,
    );
  });

  testWidgets('landing Create account opens login and starts the web sign-up', (
    tester,
  ) async {
    await pumpAuthRoutes(tester, landing: true);

    await tester.tap(find.bySemanticsLabel('Create account'));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Account creation coming soon!'), findsNothing);
  });
}
