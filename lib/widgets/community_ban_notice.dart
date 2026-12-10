import 'package:flutter/material.dart';

import '../constants/app_colors.dart';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// [time] as a local calendar date, e.g. "March 15, 2027": how a community
/// ban's end is written.
String formatCommunityBanDate(DateTime time) {
  final local = time.toLocal();
  return '${_months[local.month - 1]} ${local.day}, ${local.year}';
}

/// Tells a banned viewer they are banned from the community, with the reason
/// and when the ban ends (or that it is permanent).
class CommunityBanNotice extends StatelessWidget {
  const CommunityBanNotice({this.reason, this.expiresAt, super.key});

  final String? reason;

  /// When the ban ends; null for a permanent ban.
  final DateTime? expiresAt;

  @override
  Widget build(BuildContext context) {
    final reason = this.reason;
    final expiresAt = this.expiresAt;
    const detailStyle = TextStyle(
      fontSize: 13.5,
      height: 1.35,
      color: AppColors.textSecondary,
    );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.3),
                ),
              ),
              child: const Icon(
                Icons.block_rounded,
                size: 17,
                color: AppColors.error,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'You are banned from this community.',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                if (reason != null && reason.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text('Reason: $reason', style: detailStyle),
                ],
                const SizedBox(height: 5),
                Text(
                  expiresAt == null
                      ? 'This ban is permanent.'
                      : 'Your ban ends on '
                            '${formatCommunityBanDate(expiresAt)}.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textMeta,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
