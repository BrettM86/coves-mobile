import 'package:flutter/material.dart';

import '../../constants/app_colors.dart';
import '../../models/notification.dart';
import '../../utils/community_handle_utils.dart';
import '../../utils/date_time_utils.dart';
import '../community_avatar.dart';
import 'notification_post_card.dart';

const _rowPadding = 12.0;
const _rowHorizontalPadding = 16.0;
const _avatarSize = 32.0;
const _avatarGap = 10.0;
const _timeGap = 8.0;

const _sentenceStyle = TextStyle(color: AppColors.textPrimary, fontSize: 14);
const _emphasisStyle = TextStyle(
  color: AppColors.textPrimary,
  fontSize: 14,
  fontWeight: FontWeight.w600,
);
const _timeStyle = TextStyle(color: AppColors.textSecondary, fontSize: 12);

/// A communityReport notification naming the count of items to review
/// (open reports and appeals) and the community. Tapping it opens the
/// community's Mod tools at Reports.
class NotificationCommunityReportRow extends StatelessWidget {
  const NotificationCommunityReportRow({
    super.key,
    required this.notification,
    required this.onTap,
    this.currentTime,
  });

  final NotificationView notification;
  final VoidCallback onTap;
  final DateTime? currentTime;

  @override
  Widget build(BuildContext context) {
    // The parser keeps a communityReport row only with both fields.
    final community = notification.community!;
    final reportCount = notification.reportCount!;
    final communityName =
        CommunityHandleUtils.resolveDisplayHandle(
          name: community.name,
          origin: community.origin,
          handle: community.handle,
        )?.toString() ??
        community.name;
    final countText = reportCount == 1
        ? '1 item to review in '
        : '$reportCount items to review in ';
    final sentence = '$countText$communityName';
    final parsedTime = DateTime.tryParse(notification.sortAt);
    final time = parsedTime == null
        ? null
        : DateTimeUtils.formatTimeAgo(parsedTime, currentTime: currentTime);
    // The unread dot is drawn only, so the label says it first.
    final label = [
      if (!notification.isRead) 'Unread',
      sentence,
      time,
    ].whereType<String>().join(', ');

    return Semantics(
      button: true,
      excludeSemantics: true,
      label: label,
      onTap: onTap,
      child: Material(
        color: AppColors.background,
        shape: notificationRowShape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          excludeFromSemantics: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: _rowHorizontalPadding,
              vertical: _rowPadding,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CommunityAvatar(
                  name: community.name,
                  avatarUrl: community.avatar,
                  size: _avatarSize,
                ),
                const SizedBox(width: _avatarGap),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: _sentenceStyle,
                      children: [
                        TextSpan(text: countText),
                        TextSpan(text: communityName, style: _emphasisStyle),
                      ],
                    ),
                  ),
                ),
                if (time != null || !notification.isRead) ...[
                  const SizedBox(width: _timeGap),
                  NotificationTimeLabel(
                    time: time,
                    unread: !notification.isRead,
                    style: _timeStyle,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
