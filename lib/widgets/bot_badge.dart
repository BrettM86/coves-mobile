import 'package:flutter/material.dart';

import '../theme/coves_palette.dart';
import 'icons/lucide_icon_painter.dart';
import 'icons/lucide_paths.dart';

/// What screen readers and the tooltip call the [BotBadge].
const botBadgeLabel = 'Bot account';

/// The Lucide `bot` glyph shown right after an aggregator's name, marking an
/// automated account.
///
/// Announced as [botBadgeLabel] and explained by a tooltip on long press.
/// Place it after a [Flexible] name so the name truncates and the badge
/// always stays visible.
class BotBadge extends StatelessWidget {
  const BotBadge({this.size = 14, this.color, super.key});

  /// The glyph's width and height; match the name's font size.
  final double size;

  /// Defaults to the muted metadata color.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsetsDirectional.only(start: size / 3),
      child: Tooltip(
        message: botBadgeLabel,
        excludeFromSemantics: true,
        child: Semantics(
          label: botBadgeLabel,
          child: LucideGlyph(
            LucidePaths.bot,
            size: size,
            color: color ?? context.palette.textSecondary,
          ),
        ),
      ),
    );
  }
}
