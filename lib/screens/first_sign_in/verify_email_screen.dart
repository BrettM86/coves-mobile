import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../providers/email_verification_controller.dart';
import '../../providers/first_sign_in_provider.dart';
import '../../services/coves_api_service.dart';
import '../../theme/coves_palette.dart';
import '../../widgets/email_verification_step.dart';

/// Verifies the signed-in account's email, opened from the verify-email
/// banner.
class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  late final EmailVerificationController _controller;

  @override
  void initState() {
    super.initState();
    final apiService = context.read<CovesApiService>();
    final firstSignIn = context.read<FirstSignInProvider>();
    final did = context.read<AuthProvider>().did;
    _controller = EmailVerificationController(
      request: apiService.requestEmailVerification,
      confirm: apiService.confirmEmailVerification,
      onVerified: () {
        if (did != null) {
          firstSignIn.markEmailVerified(did);
        }
      },
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      key: const Key('verify-email-screen'),
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        foregroundColor: palette.textPrimary,
        title: const Text('Verify your email'),
        leading: IconButton(
          key: const Key('verify-email-close'),
          icon: const Icon(Icons.close),
          tooltip: 'Close',
          onPressed: _close,
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: EmailVerificationCodeStep(
            controller: _controller,
            doneAction: OutlinedButton(
              onPressed: _close,
              child: const Text('Close'),
            ),
          ),
        ),
      ),
    );
  }
}
