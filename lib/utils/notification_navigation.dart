import '../models/notification.dart';
import 'moderation_copy.dart';

/// The route a notification opens: its root post, scrolled to the comment
/// the notification is about when that is a comment.
String notificationRoute(NotificationView notification) {
  final route = '/post/${Uri.encodeComponent(notification.rootPost.uri)}';
  final reference =
      notification.reason == NotificationReason.upvote ||
          notification.isLabelNotification
      ? notification.subject
      : notification.record;
  if (reference == null ||
      moderationSubjectUriKind(reference.uri) !=
          ModerationSubjectKind.comment) {
    return route;
  }
  return '$route?comment=${Uri.encodeComponent(reference.uri)}';
}
