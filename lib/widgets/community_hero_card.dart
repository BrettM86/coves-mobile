import 'package:flutter/material.dart';

import '../models/community.dart';
import '../theme/coves_palette.dart';
import '../utils/display_utils.dart';
import 'community_avatar.dart';
import 'community_join_button.dart';

/// Hero display for featured/popular communities.
///
/// Used in the horizontal scrolling "Popular" section.
/// Shows avatar, name, subscriber count, and a compact Join button
/// in a raised coastal surface card.
class CommunityHeroCard extends StatelessWidget {
  const CommunityHeroCard({
    required this.community,
    required this.onTap,
    this.showJoinButton = false,
    super.key,
  });

  final CommunityView community;
  final VoidCallback onTap;
  final bool showJoinButton;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = community.displayName ?? community.name;
    final subscriberLabel = community.subscriberCount != null
        ? '${DisplayUtils.formatCount(community.subscriberCount!)}'
              ' subscribers'
        : null;

    return Semantics(
      label: '$name${subscriberLabel != null ? ", $subscriberLabel" : ""}',
      button: true,
      child: Material(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.hairline, width: 0.75),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 244,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      CommunityAvatar(
                        name: community.name,
                        avatarUrl: community.avatar,
                        size: 40,
                        fallbackColorAlpha: 0.8,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              name,
                              style: TextStyle(
                                color: palette.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                                letterSpacing: -0.3,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (subscriberLabel != null &&
                                community.subscriberCount! > 0) ...[
                              const SizedBox(height: 3),
                              Text(
                                subscriberLabel,
                                style: TextStyle(
                                  color: palette.textMeta,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (showJoinButton) ...[
                        const SizedBox(width: 8),
                        CommunityJoinButton(
                          communityDid: community.did,
                          style: CommunityJoinButtonStyle.compact,
                        ),
                      ],
                    ],
                  ),
                  if (community.description != null &&
                      community.description!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      community.description!,
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
