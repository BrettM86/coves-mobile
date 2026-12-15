import 'package:flutter/material.dart';

import '../theme/coves_palette.dart';

/// Simple confirmations. Forms and asynchronous prompts keep their own state.
abstract final class AppConfirmDialog {
  static Future<bool?> show({
    required BuildContext context,
    required String title,
    required String message,
    required String confirmLabel,
    required bool destructive,
  }) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      contentPadding: contentPadding,
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          style: TextButton.styleFrom(
            foregroundColor: context.palette.textSecondary,
          ),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: destructive
              ? TextButton.styleFrom(foregroundColor: context.palette.error)
              : null,
          child: Text(confirmLabel),
        ),
      ],
    ),
  );

  static const contentPadding = EdgeInsets.fromLTRB(24, 8, 24, 24);
}
