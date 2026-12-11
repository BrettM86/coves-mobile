import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../config/environment_config.dart';
import '../../models/label_attribution.dart';
import '../../models/moderation_subject_state.dart';
import '../../models/notification.dart';
import '../../theme/coves_palette.dart';
import '../../utils/date_time_utils.dart';
import '../../utils/image_decode_size.dart';
import '../../utils/moderation_copy.dart';
import '../../utils/moderation_notification_copy.dart';
import '../community/mod_tools_section.dart';
import '../icons/lucide_icon_painter.dart';
import '../icons/lucide_paths.dart';
import '../label_attribution.dart';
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
const _reasonLineGap = 4.0;

/// A moderation outcome on the viewer's account or content: an NSFW label
/// or appeal, a community ban or unban, or a removal or restore of the
/// viewer's post or comment.
///
/// Every row has a gavel headline. A ban or removal row adds its reason line;
/// a restore whose subject is still unavailable adds a status note. The only
/// boxed preview is a label row's subject or a removed or restored comment's
/// own text; a post's title stays in the headline.
///
/// A label row conceals its preview behind a [SensitiveContentBanner] while
/// the label stands (a new label or a denied appeal), even when the subject
/// carries no self-label; after a granted appeal only the subject's own
/// self-labels conceal it. A removal or restore row conceals its title,
/// preview, thumbnail and quoted reason when its subject self-labels NSFW.
class NotificationModerationRow extends StatelessWidget {
  /// Creates a row for [notification]. A null [onTap] leaves the row
  /// inert, as for a subject that was deleted or removed.
  const NotificationModerationRow({
    super.key,
    required this.notification,
    required this.onTap,
    this.currentTime,
    this.sensitiveContentRevealed = false,
    required this.onSensitiveContentToggle,
  });

  /// The moderation notification shown.
  final NotificationView notification;

  /// Opens the community or subject; null when there is nothing to open.
  final VoidCallback? onTap;

  /// The time relative timestamps are measured from; now when null.
  final DateTime? currentTime;

  /// Whether the viewer revealed this row's concealed content.
  final bool sensitiveContentRevealed;

  /// Reveals or conceals this row's content again.
  final VoidCallback onSensitiveContentToggle;

  @override
  Widget build(BuildContext context) {
    final content = notification.isLabelNotification
        ? _labelContent()
        : _outcomeContent();
    final preview = content.preview;
    final thumbnail = content.thumbnail;

    final parsedTime = DateTime.tryParse(notification.sortAt);
    final time = parsedTime == null
        ? null
        : DateTimeUtils.formatTimeAgo(parsedTime, currentTime: currentTime);
    // The unread dot is drawn only, so the label says it first.
    final label = [
      if (!notification.isRead) 'Unread',
      content.title,
      content.reasonLine,
      content.detail,
      notificationLabelText(preview),
      time,
      if (thumbnail != null) notification.subject?.thumbnailAlt,
    ].whereType<String>().join(', ');

    final palette = context.palette;
    final titleStyle = TextStyle(
      color: palette.textPrimary,
      fontSize: 14,
      fontWeight: FontWeight.w500,
    );
    final detailStyle = TextStyle(color: palette.textSecondary, fontSize: 12);
    final timeStyle = TextStyle(color: palette.textSecondary, fontSize: 12);
    final previewStyle = TextStyle(color: palette.textSecondary, fontSize: 14);

    final appealSubject = _appealSubject();

    // A row with a banner keeps the banner as its own activatable node inside
    // the row, so revealing never opens the row and opening never reveals.
    // Every other part is excluded: the row's label speaks for it. The Appeal
    // button sits below the tappable part, as its own node.
    final rowContent = Semantics(
      container: content.showsBanner,
      button: onTap != null,
      excludeSemantics: !content.showsBanner,
      label: label,
      onTap: onTap,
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
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: CustomPaint(
                                  size: const Size.square(_iconSize),
                                  painter: LucideIconPainter(
                                    paths: LucidePaths.gavel,
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: _iconGap),
                              Flexible(
                                child: Text(
                                  content.shownTitle,
                                  style: titleStyle,
                                ),
                              ),
                            ],
                          ),
                          if (content.reasonLine case final reasonLine?)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: _reasonLineGap,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: LucideGlyph(
                                      LucidePaths.messageSquare,
                                      size: _iconSize,
                                      color: palette.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(width: _iconGap),
                                  Flexible(
                                    child: Text(
                                      reasonLine,
                                      style: previewStyle,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (content.detail case final detail?)
                            Text(detail, style: detailStyle),
                        ],
                      ),
                    ),
                    if (time != null || !notification.isRead) ...[
                      const SizedBox(width: _timeGap),
                      NotificationTimeLabel(
                        time: time,
                        unread: !notification.isRead,
                        style: timeStyle,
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
                                placeholder: content.previewIsPlaceholder,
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
              if (content.showsBanner) ...[
                const SizedBox(height: _sectionGap),
                SensitiveContentBanner(
                  concealed: content.concealed,
                  onToggle: onSensitiveContentToggle,
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return Material(
      color: palette.canvas,
      shape: notificationRowShape(palette),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          rowContent,
          if (appealSubject != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                _rowHorizontalPadding,
                0,
                _rowHorizontalPadding,
                _rowPadding,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () =>
                      notification.labelScope ==
                          NotificationLabelScope.community
                      ? showCommunityLabelAppealSheet(
                          context,
                          subject: appealSubject,
                        )
                      : showLabelAppealSheet(context, subject: appealSubject),
                  style: modToolsActionButtonStyle(
                    foreground: palette.textPrimary,
                    background: palette.recessed,
                    borderColor: palette.border,
                  ),
                  child: const Text('Appeal'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The subject a new label on the viewer's live content is appealed for;
  /// null for any other row, a removed or deleted subject, or a label by a
  /// community hosted on another instance.
  StrongRef? _appealSubject() {
    final subject = notification.subject;
    if (notification.reason != NotificationReason.contentLabeled ||
        subject == null ||
        subject.status != null) {
      return null;
    }
    if (notification.labelScope == NotificationLabelScope.community &&
        isRemoteCommunityOrigin(
          notification.community?.origin,
          localDomain: EnvironmentConfig.current.communityHandleDomain,
        )) {
      return null;
    }
    return StrongRef(uri: subject.uri, cid: subject.cid);
  }

  /// A contentLabeled or appealResolved row: what happened to the NSFW label
  /// on the subject, above a preview of it.
  _RowContent _labelContent() {
    final subject = notification.subject!;
    final subjectNoun =
        moderationSubjectUriKind(subject.uri) == ModerationSubjectKind.comment
        ? 'comment'
        : 'post';
    final outcome = notification.appealOutcome;
    final detail = switch (outcome) {
      NotificationAppealOutcome.granted =>
        'The NSFW label was removed from your $subjectNoun.',
      NotificationAppealOutcome.denied =>
        'The NSFW label stays on your $subjectNoun.',
      null => null,
    };
    // A community's moderators are named by the community's mention; the
    // display title keeps its "!" joined to the name.
    String labelTitle({required bool forDisplay}) {
      if (notification.labelScope != NotificationLabelScope.community) {
        return switch (outcome) {
          NotificationAppealOutcome.granted => 'Your appeal was granted',
          NotificationAppealOutcome.denied => 'Your appeal was denied',
          null => 'Coves moderation marked your $subjectNoun NSFW',
        };
      }
      final mention = notificationCommunityMention(
        notification,
        forDisplay: forDisplay,
      );
      final moderators = 'Moderators of $mention';
      return switch (outcome) {
        NotificationAppealOutcome.granted => '$moderators granted your appeal',
        NotificationAppealOutcome.denied => '$moderators denied your appeal',
        null => '$moderators marked your $subjectNoun NSFW',
      };
    }

    final subjectIsLive = subject.status == null;
    final labelStands = outcome != NotificationAppealOutcome.granted;
    final subjectPreview = subject.previewCopy;
    final shownThumbnail = subjectIsLive ? subject.thumbnail : null;
    // Placeholder copy is not content, so only a live subject is concealed.
    final showsBanner =
        subjectIsLive &&
        (labelStands || subject.isSensitive) &&
        (subjectPreview != null || shownThumbnail != null);
    final concealed = showsBanner && !sensitiveContentRevealed;
    return _RowContent(
      title: labelTitle(forDisplay: false),
      shownTitle: labelTitle(forDisplay: true),
      detail: detail,
      preview: concealed ? null : subjectPreview,
      previewIsPlaceholder: !subjectIsLive,
      thumbnail: concealed ? null : shownThumbnail,
      showsBanner: showsBanner,
      concealed: concealed,
    );
  }

  /// A ban, unban, removal or restore row: its sentence, reason line, the
  /// status note of a restore whose subject is still unavailable, and a
  /// removed or restored comment's own preview.
  _RowContent _outcomeContent() {
    final subject = notification.subject;
    final isComment =
        subject != null &&
        moderationSubjectUriKind(subject.uri) == ModerationSubjectKind.comment;
    final hasText = subject?.preview?.trim().isNotEmpty ?? false;
    final commentPreview = isComment && hasText ? subject.preview : null;
    // The reason line loses only its quote when concealed, so the two
    // differ exactly when the row has a quote to conceal.
    final hasQuote =
        moderationNotificationReasonLine(notification) !=
        moderationNotificationReasonLine(notification, concealed: true);
    final showsBanner =
        subject != null &&
        subject.isSensitive &&
        (hasText || subject.thumbnail != null || hasQuote);
    final concealed = showsBanner && !sensitiveContentRevealed;
    return _RowContent(
      title: moderationNotificationSentence(notification, concealed: concealed),
      shownTitle: moderationNotificationSentence(
        notification,
        concealed: concealed,
        forDisplay: true,
      ),
      reasonLine: moderationNotificationReasonLine(
        notification,
        concealed: concealed,
      ),
      detail: notification.reason == NotificationReason.contentRestored
          ? subject?.placeholderCopy
          : null,
      preview: concealed ? null : commentPreview,
      previewIsPlaceholder: false,
      thumbnail: concealed ? null : subject?.thumbnail,
      showsBanner: showsBanner,
      concealed: concealed,
    );
  }
}

/// What a [NotificationModerationRow] shows, after concealment.
class _RowContent {
  const _RowContent({
    required this.title,
    required this.shownTitle,
    this.reasonLine,
    this.detail,
    required this.preview,
    required this.previewIsPlaceholder,
    required this.thumbnail,
    required this.showsBanner,
    required this.concealed,
  });

  /// The headline as the row's semantics label speaks it.
  final String title;

  /// The headline drawn beside the gavel: [title], except that a community
  /// mention keeps a word joiner after its "!" so it never wraps apart.
  final String shownTitle;

  /// A ban or removal's reason, after a message-square icon.
  final String? reasonLine;

  /// A secondary line: an appeal's outcome or a restore's status note.
  final String? detail;

  /// The boxed preview; null when there is none or it is concealed.
  final String? preview;

  /// Whether [preview] is placeholder copy rather than the subject's text.
  final bool previewIsPlaceholder;

  /// The thumbnail URL; null when there is none or it is concealed.
  final String? thumbnail;

  /// Whether the row draws a [SensitiveContentBanner].
  final bool showsBanner;

  /// Whether the banner currently conceals the row's content.
  final bool concealed;
}

class _Quote extends StatelessWidget {
  const _Quote({required this.text, required this.placeholder});

  final String text;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      key: const Key('moderation-preview-box'),
      width: double.infinity,
      padding: _quotePadding,
      decoration: BoxDecoration(
        color: palette.canvas,
        borderRadius: BorderRadius.circular(_quoteRadius),
        border: Border.all(color: palette.border),
      ),
      child: Text(
        text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: palette.textSecondary,
          fontSize: 14,
          fontStyle: placeholder ? FontStyle.italic : null,
        ),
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
