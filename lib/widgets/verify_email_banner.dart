import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/first_sign_in_provider.dart';
import '../screens/first_sign_in/verify_email_screen.dart';
import '../theme/coves_palette.dart';
import 'email_verification_step.dart';

/// Asks a Coves-hosted viewer with an unverified email to verify it. Shows
/// nothing otherwise. Applies the bottom safe area itself, which is already
/// zero where a bottom navigation bar consumes it.
class VerifyEmailBanner extends StatelessWidget {
  const VerifyEmailBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final firstSignIn = context.watch<FirstSignInProvider>();
    if (!firstSignIn.showVerifyEmailBanner) {
      return const SizedBox.shrink();
    }
    final palette = context.palette;
    final banner = Container(
      key: const Key('verify-email-banner'),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.border)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              emailVerificationDescription,
              style: TextStyle(color: palette.textPrimary, fontSize: 14),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: const Key('verify-email-banner-dismiss'),
                onPressed: firstSignIn.dismissVerifyEmailBanner,
                child: Text(
                  'Not now',
                  style: TextStyle(color: palette.textSecondary),
                ),
              ),
              TextButton(
                key: const Key('verify-email-banner-verify'),
                onPressed: () => unawaited(
                  Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute<void>(
                      fullscreenDialog: true,
                      builder: (_) => const VerifyEmailScreen(),
                    ),
                  ),
                ),
                child: const Text('Verify email'),
              ),
            ],
          ),
        ],
      ),
    );
    return SafeArea(top: false, child: banner);
  }
}
