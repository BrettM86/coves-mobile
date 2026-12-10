import '../models/notification.dart';
import 'moderation_copy.dart';

/// The route a notification opens: a ban or unban row's community, a
/// community report's Mod tools queue, an invitation's community, else its
/// root post, scrolled to the comment the notification is about when that is
/// a comment.
String notificationRoute(NotificationView notification) {
  if (notification.isBanNotification) {
    return '/community/${Uri.encodeComponent(notification.community!.did)}';
  }
  if (notification.reason == NotificationReason.communityReport) {
    final community = Uri.encodeComponent(notification.community!.did);
    return '/community/$community/mod-tools?section=reports';
  }
  final rootPost = notification.rootPost;
  if (rootPost == null) {
    // Only a communityInvitation lacks a root post here; it opens the
    // community with the invitation marker.
    final community = Uri.encodeComponent(notification.community!.did);
    return '/community/$community?invitation=1';
  }
  final route = '/post/${Uri.encodeComponent(rootPost.uri)}';
  final reference =
      notification.reason == NotificationReason.upvote ||
          notification.isModerationNotification
      ? notification.subject
      : notification.record;
  if (reference == null ||
      moderationSubjectUriKind(reference.uri) !=
          ModerationSubjectKind.comment) {
    return route;
  }
  return '$route?comment=${Uri.encodeComponent(reference.uri)}';
}
