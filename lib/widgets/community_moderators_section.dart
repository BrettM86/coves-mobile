import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/community.dart';
import '../services/community_roster.dart';
import '../theme/coves_palette.dart';
import 'community_role_badge.dart';

/// A hosted community's owner and moderators, each opening its profile. A
/// bridged community is moderated on its origin instance, so it says
/// "Moderated on `host`" instead. Shows nothing when there are no rows.
class CommunityModeratorsSection extends StatelessWidget {
  const CommunityModeratorsSection({
    required this.community,
    this.moderators,
    super.key,
  });

  final CommunityView community;

  /// The roster rows; null while loading or when the roster is unavailable.
  final List<CommunityModeratorRow>? moderators;

  /// A bridged community's home host: its origin, else its URL's host.
  static String? _bridgedHost(CommunityView community) {
    final originUrl = community.originUrl;
    if (originUrl == null) {
      return null;
    }
    final origin = community.origin;
    if (origin != null && origin.isNotEmpty) {
      return origin;
    }
    final host = Uri.tryParse(originUrl)?.host;
    return host == null || host.isEmpty ? null : host;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    if (community.originUrl != null) {
      final host = _bridgedHost(community);
      if (host == null) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Text(
          'Moderated on $host',
          style: TextStyle(fontSize: 14, color: palette.textSecondary),
        ),
      );
    }
    final rows = moderators;
    if (rows == null || rows.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Moderators',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: palette.textSecondary,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 52,
                      color: palette.border.withValues(alpha: 0.7),
                    ),
                  _ModeratorRow(row: rows[i]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeratorRow extends StatelessWidget {
  const _ModeratorRow({required this.row});

  final CommunityModeratorRow row;

  static String _initialOf(String label) {
    final cleaned = label.startsWith('@') ? label.substring(1) : label;
    if (cleaned.isEmpty) {
      return '?';
    }
    return cleaned.substring(0, 1).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = row.role == CommunityRole.owner
        ? palette.accent
        : palette.link;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => context.push('/profile/${row.profileActor}'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                    border: Border.all(color: accent.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    _initialOf(row.label),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  row.label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              CommunityRoleBadge(role: row.role),
              const SizedBox(width: 4),
              ExcludeSemantics(
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: palette.textMeta,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
