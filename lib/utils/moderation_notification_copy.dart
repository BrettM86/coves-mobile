import '../models/moderation_action.dart';
import '../models/notification.dart';
import 'community_handle_utils.dart';
import 'moderation_copy.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// The one-sentence headline of a ban, unban, removal or restore row, e.g.
/// "Your post “Title” was removed from !gardening@coves.social.". While
/// [concealed], a post title is left out. No moderator or admin is named.
///
/// With [forDisplay], the community mention carries a U+2060 WORD JOINER
/// after its "!", so a wrapped line never leaves the "!" alone at a line end.
/// Leave it off for text a screen reader speaks or that is copied.
///
/// Throws an [ArgumentError] for any other reason: label rows have their own
/// headline.
String moderationNotificationSentence(
  NotificationView notification, {
  bool concealed = false,
  bool forDisplay = false,
}) {
  String communityName() =>
      notificationCommunityMention(notification, forDisplay: forDisplay);
  switch (notification.reason) {
    case NotificationReason.communityBanned:
      // The model accepts RFC 3339's lowercase 't' and 'z', which
      // DateTime.tryParse rejects.
      final expiry = DateTime.tryParse(
        notification.banExpiresAt?.toUpperCase() ?? '',
      );
      final until = expiry == null ? '' : ' until ${_formatDate(expiry)}';
      return 'You have been banned from ${communityName()}'
          '$until.';
    case NotificationReason.communityUnbanned:
      return 'You have been unbanned from ${communityName()}.';
    case NotificationReason.contentRemoved ||
        NotificationReason.contentRestored:
      final subject = notification.subject!;
      final isComment =
          moderationSubjectUriKind(subject.uri) ==
          ModerationSubjectKind.comment;
      final title = isComment || concealed ? null : _nonBlank(subject.preview);
      final content = isComment
          ? 'comment'
          : title == null
          ? 'post'
          : 'post “$title”';
      final byInstance =
          notification.removalScope == NotificationRemovalScope.instance;
      if (notification.reason == NotificationReason.contentRemoved) {
        return byInstance
            ? 'Your $content was removed by Coves admins.'
            : 'Your $content was removed from '
                  '${communityName()}.';
      }
      return byInstance
          ? 'Coves admins lifted their removal of your $content.'
          : '${communityName()} lifted its removal of your '
                '$content.';
    case NotificationReason.postReply ||
        NotificationReason.commentReply ||
        NotificationReason.mention ||
        NotificationReason.upvote ||
        NotificationReason.contentLabeled ||
        NotificationReason.appealResolved ||
        NotificationReason.communityInvitation ||
        NotificationReason.communityReport:
      throw ArgumentError.value(
        notification.reason,
        'notification.reason',
        'not a ban or removal notification',
      );
  }
}

/// The reason line under a ban or removal row, or null when the row has
/// none. While [concealed], the quoted free text is left out.
///
/// A removal's code reads "Reason: <label>."; a community's free-text
/// removal reason, or a ban's reason, follows in quotes. An instance's
/// removal reason is a lexicon token, shown only as its label. Unban and
/// restore rows have no line.
String? moderationNotificationReasonLine(
  NotificationView notification, {
  bool concealed = false,
}) {
  final (String? label, String? quote) = switch (notification.reason) {
    NotificationReason.contentRemoved => switch (notification.removalScope) {
      NotificationRemovalScope.instance => (
        _instanceReasonLabel(
          _nonBlank(notification.removalCode) ??
              _nonBlank(notification.removalReason),
        ),
        null,
      ),
      _ => (
        _communityReasonLabel(_nonBlank(notification.removalCode)),
        _nonBlank(notification.removalReason),
      ),
    },
    NotificationReason.communityBanned => (
      null,
      _nonBlank(notification.banReason),
    ),
    _ => (null, null),
  };
  final shownQuote = concealed ? null : quote;
  final parts = [
    if (label != null) 'Reason: $label.',
    if (shownQuote != null) '“$shownQuote”',
  ];
  return parts.isEmpty ? null : parts.join(' ');
}

/// The [notification]'s community as `!name@instance`, else `!name`; with
/// [forDisplay], a word joiner follows the "!".
String notificationCommunityMention(
  NotificationView notification, {
  required bool forDisplay,
}) {
  final community = notification.community!;
  final mention =
      CommunityHandleUtils.resolveDisplayHandle(
        name: community.name,
        origin: community.origin,
        handle: community.handle,
      )?.toString() ??
      '!${community.name}';
  return forDisplay ? mention.replaceFirst('!', '!$_wordJoiner') : mention;
}

/// U+2060 WORD JOINER: forbids a line break at its position.
const _wordJoiner = '\u2060';

/// [date] in local time as "Jan 5, 2027".
String _formatDate(DateTime date) {
  final local = date.toLocal();
  return '${_months[local.month - 1]} ${local.day}, ${local.year}';
}

/// [text] trimmed, or null when it is null or only whitespace.
String? _nonBlank(String? text) {
  final trimmed = text?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

String? _communityReasonLabel(String? code) => switch (code) {
  null => null,
  'rule-violation' => 'Breaks a community rule',
  'spam' => 'Spam',
  'off-topic' => 'Off topic',
  'illegal-content' => 'Illegal content',
  'harassment' => 'Harassment',
  'doxing' => 'Doxing',
  'moderator-discretion' => 'Moderator discretion',
  'author-banned' => 'Author banned',
  _ => 'Other reason',
};

String? _instanceReasonLabel(String? token) => token == null
    ? null
    : moderationReasonLabel(
        ModerationReason.values.firstWhere(
          (reason) => reason.wireToken == token,
          orElse: () => ModerationReason.unknown,
        ),
      );
