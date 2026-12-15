import 'package:flutter/material.dart';

import '../theme/coves_palette.dart';

enum SnackBarKind { success, error, info }

/// Resolve colors at display time so queued messages follow theme changes.
SnackBar appSnackBar(
  String message, {
  required SnackBarKind kind,
  SnackBarAction? action,
}) => SnackBar(
  action: action,
  // Keep actions available to screen reader users beyond the normal timeout.
  persist:
      action != null &&
      WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .accessibleNavigation,
  duration: Duration(
    seconds: action != null
        ? 8
        : kind == SnackBarKind.success
        ? 2
        : 4,
  ),
  content: Builder(
    builder: (context) {
      final palette = context.palette;
      final (icon, color) = switch (kind) {
        SnackBarKind.success => (Icons.check_circle_outline, palette.success),
        SnackBarKind.error => (Icons.error_outline, palette.error),
        SnackBarKind.info => (Icons.info_outline, palette.textSecondary),
      };
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      );
    },
  ),
);
