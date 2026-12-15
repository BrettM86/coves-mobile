import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants/app_spacing.dart';
import '../models/community_moderation.dart';
import '../models/moderation.dart';
import '../models/post_get_result.dart';
import '../providers/viewer_authority_provider.dart';
import '../services/admin_tools_gate.dart';
import '../theme/coves_palette.dart';
import '../utils/removal_copy.dart';
import 'moderation/post_restore.dart';

/// A feed row for a post removed while shown: who removed it, in the
/// post's own place. Content-free, like the detail tombstone, and not
/// tappable. Offers "Restore post" when the tombstone's viewer state grants
/// a restore to the session the feed was loaded under.
class PostTombstoneCard extends StatelessWidget {
  const PostTombstoneCard({
    required this.tombstone,
    required this.sessionStamp,
    required this.communityDid,
    super.key,
  });

  final PostTombstone tombstone;

  /// The session key the surface's feed was loaded under.
  final Object? sessionStamp;

  /// The removed post's community, from the row's last live view.
  final String communityDid;

  @override
  Widget build(BuildContext context) {
    final (
      Set<ModerationCapability> moderation,
      Set<CommunityModerationCapability> communityModeration,
    ) = switch (tombstone) {
      PostGetModerated(
        :final viewerModeration,
        :final viewerCommunityModeration,
      ) =>
        (viewerModeration, viewerCommunityModeration),
      PostGetCommunityRemoved(:final viewerCommunityModeration) => (
        const <ModerationCapability>{},
        viewerCommunityModeration,
      ),
    };
    // Authority is looked up only for a tombstone that grants something:
    // most feeds showing one have nothing to gate.
    var asAdmin = false;
    var asCommunity = false;
    if (moderation.isNotEmpty || communityModeration.isNotEmpty) {
      final authority = context.watch<ViewerAuthorityProvider>();
      asAdmin = adminToolAllowed(
        capability: ModerationCapability.restore,
        capabilities: moderation,
        loadedUnderSessionKey: sessionStamp,
        authority: authority,
      );
      asCommunity = communityToolAllowed(
        capability: CommunityModerationCapability.restore,
        capabilities: communityModeration,
        loadedUnderSessionKey: sessionStamp,
        authority: authority,
      );
    }
    final palette = context.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: palette.canvas,
        border: Border(bottom: BorderSide(color: palette.hairline, width: 0.5)),
      ),
      padding: AppSpacing.listItemPadding,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: palette.recessed,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ExcludeSemantics(
                  child: Icon(
                    Icons.remove_circle_outline_rounded,
                    size: 18,
                    color: palette.textMeta,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    RemovalCopy.forTombstone(tombstone),
                    style: TextStyle(
                      fontSize: 14,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            if (asAdmin || asCommunity) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: palette.link,
                    backgroundColor: palette.link.withValues(alpha: 0.12),
                    side: BorderSide(
                      color: palette.link.withValues(alpha: 0.28),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () => runPostRestore(
                    context,
                    postUri: tombstone.uri,
                    asAdmin: asAdmin,
                    asCommunity: asCommunity,
                    communityDid: switch (tombstone) {
                      PostGetModerated(:final community?) => community.did,
                      _ => communityDid,
                    },
                  ),
                  child: const Text('Restore post'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
