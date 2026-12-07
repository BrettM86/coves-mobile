import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/sign_in_progress_tracker.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';

/// Signed-out AuthProvider whose [signIn] throws [failure].
class _ThrowingSignInAuthProvider extends FakeAuthProvider {
  _ThrowingSignInAuthProvider(this.failure);

  final Exception failure;

  @override
  Future<void> signIn(String handle) async => throw failure;
}

void main() {
  // B11
  group('LoginScreen shows the message for each sign-in exchange '
      'failure', () {
    final rows = <(String, Exception, String)>[
      (
        'state mismatch',
        const SignInStateMismatchException(),
        'Sign-in was interrupted. Please try again.',
      ),
      (
        'code rejected',
        const SignInCodeRejectedException(),
        'Sign-in expired. Please sign in again.',
      ),
      (
        'redemption failed',
        const SignInRedemptionFailedException(),
        "Couldn't finish signing in. Try again.",
      ),
    ];
    for (final (name, error, message) in rows) {
      testWidgets(name, (tester) async {
        // Just under the tablet breakpoint, so the copy fits in the test font.
        tester.view.physicalSize = const Size(590, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final auth = _ThrowingSignInAuthProvider(error);
        final tracker = SignInProgressTracker();
        final router = GoRouter(
          initialLocation: '/login',
          routes: [
            GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
          ],
        );
        addTearDown(() {
          router.dispose();
          tracker.dispose();
          auth.dispose();
        });
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider<SignInProgressTracker>.value(
                value: tracker,
              ),
            ],
            child: MaterialApp.router(
              theme: AppTheme.dark,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField), 'alice.test');
        await tester.tap(find.text('Sign in'));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(message),
          ),
          findsOneWidget,
        );
      });
    }
  });
}
