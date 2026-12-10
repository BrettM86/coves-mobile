import '../models/community_moderation.dart';
import '../models/moderation.dart';
import '../models/post_get_result.dart';

/// The label of each community removal code; an unknown code reads as
/// "Other reason" (the removal picker never offers it).
String communityRemovalCodeLabel(CommunityRemovalCode code) => switch (code) {
  CommunityRemovalCode.ruleViolation => 'Breaks a community rule',
  CommunityRemovalCode.spam => 'Spam',
  CommunityRemovalCode.offTopic => 'Off topic',
  CommunityRemovalCode.illegalContent => 'Illegal content',
  CommunityRemovalCode.harassment => 'Harassment',
  CommunityRemovalCode.doxing => 'Doxing',
  CommunityRemovalCode.moderatorDiscretion => 'Moderator discretion',
  CommunityRemovalCode.authorBanned => 'Author banned',
  CommunityRemovalCode.unknown => 'Other reason',
};

/// Placeholder copy naming who deleted or removed a post or comment.
///
/// Shared by the post tombstone and the comment placeholder so both name
/// the same remover for the same moderation state.
abstract final class RemovalCopy {
  static const deletedByUser = '[Deleted by user]';
  static const removedByServerAdmin = '[Removed by server admin]';
  static const removedByCommunityModerator = '[Removed by community moderator]';
  static const removedByModerator = '[Removed by moderator]';

  /// Text naming a community removal [code] from the wire.
  static String forCommunityRemovalCode(String code) =>
      communityRemovalCodeLabel(parseCommunityRemovalCode(code));

  /// Copy for a removal established by [moderation]: an instance-scoped
  /// source wins over a community-scoped one; with neither (no moderation,
  /// or only unknown scopes) the remover is a generic moderator.
  static String forModeration(ModerationView? moderation) {
    final kinds = moderation?.sources.map((source) => source.scope.kind) ?? [];
    if (kinds.contains(ModerationScopeKind.instance)) {
      return removedByServerAdmin;
    }
    if (kinds.contains(ModerationScopeKind.community)) {
      return removedByCommunityModerator;
    }
    return removedByModerator;
  }

  /// Copy for a removed post's [tombstone].
  static String forTombstone(PostTombstone tombstone) {
    return switch (tombstone) {
      PostGetModerated(:final moderation) => forModeration(moderation),
      PostGetCommunityRemoved() => removedByCommunityModerator,
    };
  }

  /// Copy for a comment placeholder. An author deletion wins even when a
  /// moderator removal is also attached. A missing or unrecognized
  /// [deletionReason] names a moderator only when [moderation] says the
  /// comment is removed; otherwise (legacy rows) the author deleted it.
  static String forComment({
    required String? deletionReason,
    required ModerationView? moderation,
  }) {
    return switch (deletionReason) {
      'author' => deletedByUser,
      'moderator' => forModeration(moderation),
      _ when moderation?.state == ModerationState.removed => forModeration(
        moderation,
      ),
      _ => deletedByUser,
    };
  }
}
