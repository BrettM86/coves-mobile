import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/app_snack_bar.dart';

/// Copies a web link to the clipboard and reports the outcome in a snackbar.
///
/// [url] is null when no canonical link could be built for the subject; the
/// clipboard is then left untouched. Every "Copy link" action shares this one
/// implementation so the surfaces cannot drift apart.
Future<void> copyLinkToClipboard(BuildContext context, String? url) async {
  if (url == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      appSnackBar("Couldn't create link", kind: SnackBarKind.error),
    );
    return;
  }
  await copyToClipboard(context, url, label: 'Link');
}

Future<void> copyToClipboard(
  BuildContext context,
  String text, {
  required String label,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } on PlatformException {
    if (context.mounted) {
      final subject = label == 'DID' ? label : label.toLowerCase();
      messenger.showSnackBar(
        appSnackBar(
          'Failed to copy $subject to clipboard',
          kind: SnackBarKind.error,
        ),
      );
    }
    return;
  }

  if (context.mounted) {
    messenger.showSnackBar(
      appSnackBar('$label copied to clipboard', kind: SnackBarKind.success),
    );
  }
}
