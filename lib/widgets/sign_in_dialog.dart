import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/coves_palette.dart';

/// Asks a signed-out viewer to sign in. Confirming opens /login; declining
/// shows [declinedMessage] when one is given. The triggering action is not
/// replayed after sign-in, so callers return once this completes.
Future<void> promptSignIn(
  BuildContext context, {
  required String message,
  String? declinedMessage,
}) async {
  final shouldSignIn = await SignInDialog.show(context, message: message);
  if (!context.mounted) {
    return;
  }
  if (shouldSignIn ?? false) {
    // Not awaited: sign-in refreshes the router, and an awaited push would
    // never resume.
    context.push('/login').ignore();
  } else if (declinedMessage != null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(declinedMessage),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

/// Sign In Dialog
///
/// Shows a dialog prompting users to sign in before performing actions
/// that require authentication (like voting, commenting, etc.)
class SignInDialog extends StatelessWidget {
  const SignInDialog({
    this.title = 'Sign in required',
    this.message = 'You need to sign in to interact with posts.',
    super.key,
  });

  final String title;
  final String message;

  /// Show the dialog
  static Future<bool?> show(
    BuildContext context, {
    String? title,
    String? message,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => SignInDialog(
        title: title ?? 'Sign in required',
        message: message ?? 'You need to sign in to interact with posts.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      backgroundColor: palette.surface,
      title: Text(
        title,
        style: TextStyle(
          color: palette.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
      content: Text(
        message,
        style: TextStyle(color: palette.textSecondary, fontSize: 14),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text('Cancel', style: TextStyle(color: palette.textSecondary)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: ElevatedButton.styleFrom(
            backgroundColor: palette.primary,
            foregroundColor: palette.onPrimary,
          ),
          child: const Text('Sign In'),
        ),
      ],
    );
  }
}
