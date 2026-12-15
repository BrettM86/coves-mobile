import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/sign_in_progress_tracker.dart';
import 'package:coves_flutter/widgets/sign_in_again_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';

/// Signed-in AuthProvider whose [reauthenticate] returns [result].
class _ReauthenticationResultAuthProvider extends FakeAuthProvider {
  _ReauthenticationResultAuthProvider(this.result)
    : super(signedInDid: 'did:plc:alice', signedInHandle: 'alice.test');

  final ReauthenticationResult result;

  @override
  Future<ReauthenticationResult> reauthenticate() async => result;
}

void main() {
  // B11
  group('SignInAgainDialog shows the message for each sign-in exchange '
      'failure and stays open', () {
    final rows = <(ReauthenticationResult, String)>[
      (
        ReauthenticationResult.stateMismatch,
        'Sign-in was interrupted. Please try again.',
      ),
      (
        ReauthenticationResult.codeRejected,
        'Sign-in expired. Please sign in again.',
      ),
      (
        ReauthenticationResult.redemptionFailed,
        "Couldn't finish signing in. Try again.",
      ),
    ];
    for (final (result, message) in rows) {
      testWidgets(result.name, (tester) async {
        if (result == ReauthenticationResult.redemptionFailed) {
          tester.view.physicalSize = const Size(390, 600);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final auth = _ReauthenticationResultAuthProvider(result);
        final tracker = SignInProgressTracker();
        addTearDown(() {
          tracker.dispose();
          auth.dispose();
        });
        await tester.pumpWidget(
          ChangeNotifierProvider<SignInProgressTracker>.value(
            value: tracker,
            child: MaterialApp(
              theme: AppTheme.dark,
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () =>
                        showSignInAgainDialog(context, authProvider: auth),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final dialog = find.byKey(const Key('sign-in-again-dialog'));

        await tester.tap(
          find.descendant(of: dialog, matching: find.text('Sign in')),
        );
        await tester.pumpAndSettle();

        expect(dialog, findsOneWidget);
        expect(
          find.descendant(of: dialog, matching: find.text(message)),
          findsOneWidget,
        );
        await tester.ensureVisible(find.text(message));
        await tester.pumpAndSettle();
        expect(find.text(message).hitTestable(), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
      });
    }
  });
}
