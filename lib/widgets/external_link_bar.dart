import 'package:flutter/material.dart';

import '../models/post.dart';
import '../theme/coves_palette.dart';
import '../utils/url_display.dart';
import '../utils/url_launcher.dart';
import '../utils/url_policy.dart';
import 'media/favicon.dart';

/// External link bar widget for displaying clickable links
///
/// When a tap can open the uri ([isAllowedWebUrl]), shows the site's favicon,
/// the uri's host and an external link icon, and a tap opens the uri in an
/// external browser.
///
/// Any other uri gives an inert bar: the generic link glyph and the uri's
/// own trimmed text ("Invalid link" when it is blank), with no external link
/// icon and nothing to tap. A screen reader reads that text as plain text.
class ExternalLinkBar extends StatelessWidget {
  const ExternalLinkBar({
    required this.embed,
    this.embedded = false,
    super.key,
  });

  final ExternalEmbed embed;

  /// When true, renders as a borderless footer attached inside a unified
  /// link preview card instead of a standalone bordered pill.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = linkLabelOf(embed.uri);
    final isOpenable = isAllowedWebUrl(embed.uri);
    final bar = Container(
      padding: embedded
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
          : const EdgeInsets.all(10),
      decoration: embedded
          ? BoxDecoration(
              color: palette.surface,
              border: Border(
                top: BorderSide(color: palette.hairline, width: 0.5),
              ),
            )
          : BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.border, width: 0.75),
            ),
      child: Row(
        children: [
          // Favicon
          Favicon(embed.uri),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: palette.textSecondary, fontSize: 13),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isOpenable) ...[
            const SizedBox(width: 8),
            Icon(Icons.open_in_new, size: 14, color: palette.textMeta),
          ],
        ],
      ),
    );

    if (!isOpenable) {
      return bar;
    }

    return Semantics(
      button: true,
      label: 'Open link to $label in external browser',
      child: InkWell(
        borderRadius: embedded ? null : BorderRadius.circular(10),
        onTap: () async {
          await UrlLauncher.launchExternalUrl(embed.uri, context: context);
        },
        child: bar,
      ),
    );
  }
}
