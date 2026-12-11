import 'package:flutter/material.dart';

import '../../constants/app_colors.dart';
import '../../theme/coves_palette.dart';

/// Icon treatment for a [MediaFill]. The feed card and the detail view use
/// different weights because they render media at different sizes.
class MediaFillStyle {
  const MediaFillStyle({
    required this.iconSize,
    this.iconColor,
    this.resolveIconColor,
  }) : assert(
         iconColor != null || resolveIconColor != null,
         'Provide either iconColor or resolveIconColor',
       );

  /// Literal icon color, used when a surface renders its own chrome (e.g.
  /// Bluesky embeds).
  final Color? iconColor;

  /// Palette-derived icon color, resolved at build time against the active
  /// [CovesPalette].
  final Color Function(CovesPalette palette)? resolveIconColor;
  final double iconSize;

  Color colorFor(CovesPalette palette) =>
      resolveIconColor?.call(palette) ?? iconColor!;
}

Color _feedMediaIconColor(CovesPalette palette) => palette.textSecondary;
Color _detailMediaIconColor(CovesPalette palette) => palette.textMuted;

/// The feed card's fill treatment.
const MediaFillStyle kFeedMediaFill = MediaFillStyle(
  resolveIconColor: _feedMediaIconColor,
  iconSize: 32,
);

/// The detail view's fill treatment.
const MediaFillStyle kDetailMediaFill = MediaFillStyle(
  resolveIconColor: _detailMediaIconColor,
  iconSize: 40,
);

/// Neutral fill behind media: shown while a thumbnail loads, when it fails,
/// and for videos the AppView gave us no poster for.
class MediaFill extends StatelessWidget {
  const MediaFill({
    this.icon,
    this.style,
    this.iconColor,
    this.iconSize,
    super.key,
  });

  /// Optional glyph centred in the fill. A bare fill (no icon) is what a
  /// still-loading thumbnail shows, so it reads as space rather than error.
  final IconData? icon;
  final MediaFillStyle? style;
  final Color? iconColor;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final resolvedColor =
        iconColor ?? style?.colorFor(palette) ?? palette.textSecondary;
    final resolvedSize = iconSize ?? style?.iconSize ?? 32;
    return ColoredBox(
      color: palette.surface,
      child: icon == null
          ? null
          : Center(
              child: Icon(icon, color: resolvedColor, size: resolvedSize),
            ),
    );
  }
}

/// Small translucent pill overlaying media — the image count, the gallery
/// page indicator and the video duration all use it.
class MediaBadge extends StatelessWidget {
  const MediaBadge({required this.label, super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.background.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: AppColors.textPrimary,
          ),
        ),
      ),
    );
  }
}
