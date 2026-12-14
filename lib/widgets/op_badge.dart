import 'package:flutter/material.dart';

import '../theme/coves_palette.dart';

/// What screen readers and the tooltip call the [OpBadge].
const opBadgeLabel = 'Original poster';

/// A compact "OP" pill shown right after a comment author's handle when they
/// are also the author of the parent post.
///
/// Place it after a [Flexible] handle so long handles ellipsize and the badge
/// always stays visible.
class OpBadge extends StatelessWidget {
  const OpBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? palette.community : palette.primary;

    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 5),
      child: Tooltip(
        message: opBadgeLabel,
        excludeFromSemantics: true,
        child: Semantics(
          label: opBadgeLabel,
          excludeSemantics: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
            decoration: BoxDecoration(
              color: palette.community.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              'OP',
              style: TextStyle(
                color: foreground,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                height: 1.1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
