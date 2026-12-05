import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../constants/app_colors.dart';
import '../../models/notification.dart';
import '../../utils/date_time_utils.dart';
import '../../utils/image_decode_size.dart';
import '../../utils/moderation_copy.dart';
import '../icons/lucide_icon_painter.dart';
import '../icons/lucide_paths.dart';
import '../sensitive_content.dart';
import 'notification_post_card.dart';

const _rowPadding = 12.0;
const _rowHorizontalPadding = 16.0;
const _sectionGap = 12.0;
const _iconSize = 14.0;
const _iconGap = 4.0;
const _timeGap = 8.0;
const _quoteRadius = 12.0;
const _quotePadding = EdgeInsets.symmetric(horizontal: 12, vertical: 10);
const _thumbnailGap = 12.0;
const _thumbnailSize = 64.0;
const _thumbnailRadius = 8.0;

const _titleStyle = TextStyle(
  color: AppColors.textPrimary,
  fontSize: 14,
  fontWeight: FontWeight.w500,
);
const _detailStyle = TextStyle(color: AppColors.textSecondary, fontSize: 12);
const _timeStyle = TextStyle(color: AppColors.textSecondary, fontSize: 12);
const _previewStyle = TextStyle(color: AppColors.textSecondary, fontSize: 14);
const _placeholderStyle = TextStyle(
  color: AppColors.textSecondary,
  fontSize: 14,
  fontStyle: FontStyle.italic,
);

/// A contentLabeled or appealResolved notification: what happened to the
/// NSFW label on the viewer's post or comment, above a preview of it.
///
/// The preview is concealed behind a [SensitiveContentBanner] while the label
/// stands (a new label or a denied appeal), even when the subject carries no
/// self-label; after a granted appeal only the subject's own self-labels
/// conceal it.
class NotificationLabelRow extends StatelessWidget {
  /// Creates a row for [notification]. A null [onTap] leaves the row
  /// inert, as for a subject that was deleted or removed.
  const NotificationLabelRow({
    super.key,
    required this.notification,
    required this.onTap,
    this.currentTime,
    this.sensitiveContentRevealed = false,
    required this.onSensitiveContentToggle,
  });

  /// The contentLabeled or appealResolved notification shown.
  final NotificationView notification;

  /// Opens the subject; null when the subject cannot be opened.
  final VoidCallback? onTap;

  /// The time relative timestamps are measured from; now when null.
  final DateTime? currentTime;

  /// Whether the viewer revealed this row's concealed preview.
  final bool sensitiveContentRevealed;

  /// Reveals or conceals this row's preview again.
  final VoidCallback onSensitiveContentToggle;

  @override
  Widget build(BuildContext context) {
    final subject = notification.subject!;
    final subjectNoun =
        moderationSubjectUriKind(subject.uri) == ModerationSubjectKind.comment
        ? 'comment'
        : 'post';
    final outcome = notification.appealOutcome;
    final (title, detail) = switch (outcome) {
      NotificationAppealOutcome.granted => (
        'Your appeal was granted',
        'The NSFW label was removed from your $subjectNoun.',
      ),
      NotificationAppealOutcome.denied => (
        'Your appeal was denied',
        'The NSFW label stays on your $subjectNoun.',
      ),
      null => ('Coves moderation marked your $subjectNoun NSFW', null),
    };

    final subjectIsLive = subject.status == null;
    final labelStands = outcome != NotificationAppealOutcome.granted;
    final subjectPreview = subject.previewCopy;
    final shownThumbnail = subjectIsLive ? subject.thumbnail : null;
    // Placeholder copy is not content, so only a live subject is concealed.
    final showsSensitiveBanner =
        subjectIsLive &&
        (labelStands || subject.isSensitive) &&
        (subjectPreview != null || shownThumbnail != null);
    final concealed = showsSensitiveBanner && !sensitiveContentRevealed;
    final preview = concealed ? null : subjectPreview;
    final thumbnail = concealed ? null : shownThumbnail;

    final parsedTime = DateTime.tryParse(notification.sortAt);
    final time = parsedTime == null
        ? null
        : DateTimeUtils.formatTimeAgo(parsedTime, currentTime: currentTime);
    // The unread dot is drawn only, so the label says it first.
    final label = [
      if (!notification.isRead) 'Unread',
      title,
      detail,
      notificationLabelText(preview),
      time,
      if (thumbnail != null) subject.thumbnailAlt,
    ].whereType<String>().join(', ');

    // A row with a banner keeps the banner as its own activatable node inside
    // the row, so revealing never opens the row and opening never reveals.
    // Every other part is excluded: the row's label speaks for it.
    return Semantics(
      container: showsSensitiveBanner,
      button: onTap != null,
      excludeSemantics: !showsSensitiveBanner,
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CustomPaint(
                                  size: const Size.square(_iconSize),
                                  painter: LucideIconPainter(
                                    paths: LucidePaths.gavel,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(width: _iconGap),
                                Flexible(
                                  child: Text(title, style: _titleStyle),
                                ),
                              ],
                            ),
                            if (detail != null)
                              Text(detail, style: _detailStyle),
                          ],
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
                if (preview != null || thumbnail != null) ...[
                  const SizedBox(height: _sectionGap),
                  ExcludeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: preview == null
                              ? const SizedBox.shrink()
                              : _Quote(
                                  text: preview,
                                  placeholder: !subjectIsLive,
                                ),
                        ),
                        if (thumbnail != null) ...[
                          const SizedBox(width: _thumbnailGap),
                          _Thumbnail(url: thumbnail),
                        ],
                      ],
                    ),
                  ),
                ],
                if (showsSensitiveBanner) ...[
                  const SizedBox(height: _sectionGap),
                  SensitiveContentBanner(
                    concealed: concealed,
                    onToggle: onSensitiveContentToggle,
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

class _Quote extends StatelessWidget {
  const _Quote({required this.text, required this.placeholder});

  final String text;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: _quotePadding,
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(_quoteRadius),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: placeholder ? _placeholderStyle : _previewStyle,
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(_thumbnailRadius),
      child: CachedNetworkImage(
        imageUrl: url,
        width: _thumbnailSize,
        height: _thumbnailSize,
        memCacheWidth: decodeWidthFor(context, _thumbnailSize),
        fit: BoxFit.cover,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholder: (context, url) =>
            const SizedBox.square(dimension: _thumbnailSize),
        errorWidget: (context, url, error) =>
            const SizedBox.square(dimension: _thumbnailSize),
      ),
    );
  }
}
