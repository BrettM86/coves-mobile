import 'package:flutter/material.dart';

import '../../models/post.dart';
import '../../theme/coves_palette.dart';
import '../../utils/removal_copy.dart';

/// Tells a post's author that the community's moderators removed it: the
/// removal code as text and, when they wrote one, the moderators' message.
class CommunityRemovalNotice extends StatelessWidget {
  const CommunityRemovalNotice({required this.removal, super.key});

  static const title = "Removed by the community's moderators";

  final CommunityRemoval removal;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final reason = removal.reason;
    return MergeSemantics(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.accent.withValues(alpha: 0.08),
          border: Border.all(color: palette.accent.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Icon(Icons.gavel, size: 18, color: palette.accent),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    RemovalCopy.forCommunityRemovalCode(removal.code),
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  if (reason != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      reason,
                      key: const Key('community-removal-message'),
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
