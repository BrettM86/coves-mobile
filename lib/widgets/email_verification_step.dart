import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../models/email_verification.dart';
import '../providers/email_verification_controller.dart';

/// Why verify, shown on the email step and the verify-email banner.
const String emailVerificationDescription =
    'Verify your email so you can recover your account if you lose your '
    'password.';

/// The copy shown for each [EmailVerificationError].
String emailVerificationErrorMessage(EmailVerificationError error) {
  return switch (error) {
    EmailVerificationError.budgetExhausted =>
      "We can't send more emails right now. Try again tomorrow.",
    EmailVerificationError.rateLimited =>
      'Too many attempts. Wait a few minutes and try again.',
    EmailVerificationError.invalidCode =>
      "That code isn't right. Check the email and try again.",
    EmailVerificationError.expiredCode =>
      'That code has expired or had too many wrong tries — send a new code.',
    EmailVerificationError.notHosted =>
      "Your account isn't hosted on Coves, so its email can't be verified "
          'here.',
    EmailVerificationError.signInAgain =>
      'Your session has ended. Sign in again.',
    EmailVerificationError.generic => 'Something went wrong. Try again.',
  };
}

/// The email code step: Send code, then the code field with Confirm and
/// Send a new code, then a done message. [footer] shows under the first two
/// steps, [doneAction] under the done message.
class EmailVerificationCodeStep extends StatelessWidget {
  const EmailVerificationCodeStep({
    required this.controller,
    this.footer,
    this.doneAction,
    super.key,
  });

  final EmailVerificationController controller;
  final Widget? footer;
  final Widget? doneAction;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final footer = this.footer;
        final doneAction = this.doneAction;
        if (controller.step == EmailVerificationStep.done) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Your email is verified.',
                key: Key('email-verification-done'),
                style: TextStyle(color: AppColors.textPrimary, fontSize: 16),
              ),
              if (doneAction != null) ...[
                const SizedBox(height: 24),
                doneAction,
              ],
            ],
          );
        }
        final error = controller.error;
        final busy = controller.busy;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              emailVerificationDescription,
              style: TextStyle(color: AppColors.textSecondary, fontSize: 15),
            ),
            const SizedBox(height: 24),
            if (controller.step == EmailVerificationStep.start)
              FilledButton(
                key: const Key('email-verification-send'),
                onPressed: busy ? null : controller.requestCode,
                style: _buttonStyle,
                child: const Text('Send code'),
              )
            else ...[
              TextField(
                key: const Key('email-verification-code-field'),
                onChanged: controller.updateCode,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                style: const TextStyle(color: AppColors.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Code from the email',
                  filled: true,
                  fillColor: AppColors.backgroundSecondary,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('email-verification-confirm'),
                onPressed: controller.canConfirm && !busy
                    ? controller.confirmCode
                    : null,
                style: _buttonStyle,
                child: const Text('Confirm'),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('email-verification-resend'),
                onPressed: busy ? null : controller.resend,
                child: const Text('Send a new code'),
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: 12),
              Text(
                emailVerificationErrorMessage(error),
                key: const Key('email-verification-error'),
                style: const TextStyle(color: AppColors.error),
              ),
            ],
            if (footer != null) ...[const SizedBox(height: 8), footer],
          ],
        );
      },
    );
  }
}

final ButtonStyle _buttonStyle = FilledButton.styleFrom(
  minimumSize: const Size.fromHeight(44),
  shape: const StadiumBorder(),
);
