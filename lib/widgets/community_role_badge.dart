import 'package:flutter/material.dart';

import '../models/community.dart';
import '../theme/coves_palette.dart';

/// A small pill naming a community role ("Owner" or "Moderator"). Shows
/// nothing for a null or unknown role.
class CommunityRoleBadge extends StatelessWidget {
  const CommunityRoleBadge({required this.role, super.key});

  final CommunityRole? role;

  /// The label for [role], or null when it has none.
  static String? labelFor(CommunityRole? role) => switch (role) {
    CommunityRole.owner => 'Owner',
    CommunityRole.moderator => 'Moderator',
    CommunityRole.unknown || null => null,
  };

  @override
  Widget build(BuildContext context) {
    final label = labelFor(role);
    if (label == null) {
      return const SizedBox.shrink();
    }
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: palette.link.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.link.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: palette.link,
        ),
      ),
    );
  }
}
