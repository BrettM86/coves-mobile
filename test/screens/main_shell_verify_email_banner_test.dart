// The verify-email banner on the signed-in shell, for a Coves-hosted viewer
// whose email is not verified.
//
// Wiring under test: MainShellScreen shows VerifyEmailBanner while
// FirstSignInProvider.showVerifyEmailBanner is true. Its verify button
// opens VerifyEmailScreen, whose email code step calls
// FirstSignInProvider.markEmailVerified() once verified; its close button
// pops it. Not now calls dismissVerifyEmailBanner().

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/first_sign_in_test_helpers.dart';
import '../test_helpers/notifications_shell_harness.dart';
import '../test_helpers/pump_helpers.dart';

void main() {
  late NotificationsShellHarness harness;

  setUp(() {
    harness = NotificationsShellHarness(count: 0);
    // Coves-hosted, email not verified; the first-sign-in flow is done.
    when(harness.api.getVerifiedMethods()).thenAnswer((_) async => <String>[]);
    when(harness.api.requestEmailVerification()).thenAnswer((_) async {});
    when(harness.api.confirmEmailVerification(any)).thenAnswer((_) async {});
  });

  Future<void> mountShell(WidgetTester tester) async {
    useShellViewport(tester, const Size(540, 960));
    await harness.mount(tester);
    await pumpFrames(tester);
  }

  Future<void> tapKey(WidgetTester tester, String name) async {
    await tester.ensureVisible(byKeyName(name));
    await tester.tap(byKeyName(name));
    await pumpFrames(tester);
  }

  testWidgets('Not now hides the banner', (tester) async {
    try {
      await mountShell(tester);
      expect(verifyEmailBanner, findsOneWidget);

      await tapKey(tester, 'verify-email-banner-dismiss');

      expect(verifyEmailBanner, findsNothing);
    } finally {
      await harness.dispose(tester);
    }
  });

  testWidgets('Verify email opens the verify screen; a sent and confirmed '
      'code shows done, and closing returns to the shell without the '
      'banner', (tester) async {
    try {
      await mountShell(tester);
      expect(verifyEmailBanner, findsOneWidget);

      await tapKey(tester, 'verify-email-banner-verify');
      expect(verifyEmailScreen, findsOneWidget);

      await tapKey(tester, 'email-verification-send');
      await tester.enterText(emailCodeField, '123456');
      await tester.pump();
      await tapKey(tester, 'email-verification-confirm');
      expect(byKeyName('email-verification-done'), findsOneWidget);

      await tapKey(tester, 'verify-email-close');

      expect(verifyEmailScreen, findsNothing);
      expect(verifyEmailBanner, findsNothing);
    } finally {
      await harness.dispose(tester);
    }
  });
}
