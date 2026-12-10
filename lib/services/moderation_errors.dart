import 'api_exceptions.dart';

enum ModerationErrorCode {
  stateConflict,
  contentChanged,
  idempotencyConflict,
  decisionNotFound,
  invalidDecision,
  subjectNotFound,
  invalidSubject,
  moderationUnavailable,
  forbidden,
  unsupportedReason,
  unsupportedLabel,
  invalidRequest,
  network,
  rateLimitExceeded,
  postNotFound,
  commentNotFound,
  subjectHoldsRole,
  invitationLapsed,
  invitationNotOpen,
  invitationNotFound,
  invitationStale,
  inviteeHasRole,
  inviteeNotModerator,
  inviteeBanned,
  accountNotFound,
  cannotRemoveOwner,
  roleNotFound,
  ownerMustTransfer,
  appealNotFound,
  appealAlreadyResolved,
  subjectRemoved,
  unknown,
}

/// The Team section action a failure came from; it picks the wording.
enum CommunityTeamAction { invite, offer, remove, resign }

enum ModerationAuthorityKind { instance, community }

enum ModerationRecovery {
  ambiguousRetry,
  reloadAndConfirm,
  showNewVersion,
  reloadSubject,
  revokeAuthority,
  clientBug,
}

class ModerationError {
  const ModerationError(
    this.code, {
    this.authority = ModerationAuthorityKind.instance,
  });

  factory ModerationError.fromException(
    Object error, {
    ModerationAuthorityKind authority = ModerationAuthorityKind.instance,
  }) {
    if (error is ApiException) {
      final isCommunity = authority == ModerationAuthorityKind.community;
      final recognised = switch (error.errorCode) {
        'StateConflict' => ModerationErrorCode.stateConflict,
        'ContentChanged' => ModerationErrorCode.contentChanged,
        'IdempotencyConflict' => ModerationErrorCode.idempotencyConflict,
        'DecisionNotFound' => ModerationErrorCode.decisionNotFound,
        'InvalidDecision' => ModerationErrorCode.invalidDecision,
        'SubjectNotFound' => ModerationErrorCode.subjectNotFound,
        'InvalidSubject' => ModerationErrorCode.invalidSubject,
        'ModerationUnavailable' => ModerationErrorCode.moderationUnavailable,
        'Forbidden' => ModerationErrorCode.forbidden,
        'UnsupportedReason' => ModerationErrorCode.unsupportedReason,
        'UnsupportedLabel' => ModerationErrorCode.unsupportedLabel,
        'InvalidRequest' => ModerationErrorCode.invalidRequest,
        // The rate-limit, post-not-found, comment-not-found and
        // subject-holds-role codes come from community actions, so only
        // community actions map them; instance actions keep the generic
        // message.
        'RateLimitExceeded' when isCommunity =>
          ModerationErrorCode.rateLimitExceeded,
        'PostNotFound' when isCommunity => ModerationErrorCode.postNotFound,
        'CommentNotFound' when isCommunity =>
          ModerationErrorCode.commentNotFound,
        'SubjectHoldsRole' when isCommunity =>
          ModerationErrorCode.subjectHoldsRole,
        // Invitation answers are community roster procedures.
        'InvitationLapsed' when isCommunity =>
          ModerationErrorCode.invitationLapsed,
        'InvitationNotOpen' when isCommunity =>
          ModerationErrorCode.invitationNotOpen,
        'InvitationNotFound' when isCommunity =>
          ModerationErrorCode.invitationNotFound,
        'InvitationStale' when isCommunity =>
          ModerationErrorCode.invitationStale,
        'InviteeHasRole' when isCommunity => ModerationErrorCode.inviteeHasRole,
        'InviteeNotModerator' when isCommunity =>
          ModerationErrorCode.inviteeNotModerator,
        'InviteeBanned' when isCommunity => ModerationErrorCode.inviteeBanned,
        // Team procedures (invite, offer, remove, resign) are community
        // roster procedures too.
        'AccountNotFound' when isCommunity =>
          ModerationErrorCode.accountNotFound,
        'CannotRemoveOwner' when isCommunity =>
          ModerationErrorCode.cannotRemoveOwner,
        'RoleNotFound' when isCommunity => ModerationErrorCode.roleNotFound,
        'OwnerMustTransfer' when isCommunity =>
          ModerationErrorCode.ownerMustTransfer,
        // Appeals of a community's content label.
        'AppealNotFound' when isCommunity => ModerationErrorCode.appealNotFound,
        'AppealAlreadyResolved' when isCommunity =>
          ModerationErrorCode.appealAlreadyResolved,
        // A community label cannot be applied to removed content.
        'SubjectRemoved' when isCommunity => ModerationErrorCode.subjectRemoved,
        _ when isCommunity && error.statusCode == 429 =>
          ModerationErrorCode.rateLimitExceeded,
        _ => null,
      };
      if (recognised != null) {
        return ModerationError(recognised, authority: authority);
      }
      // An unrecognised or missing code says nothing about whether the
      // mutation landed, so classify by transport and status: a 5xx (the
      // backend's catch-all InternalServerError included) or an unreachable
      // host is ambiguous and must keep the retained submission.
      if (error is NetworkException || error is FederationException) {
        return ModerationError(
          ModerationErrorCode.network,
          authority: authority,
        );
      }
      if (error is ServerException || (error.statusCode ?? 0) >= 500) {
        return ModerationError(
          ModerationErrorCode.moderationUnavailable,
          authority: authority,
        );
      }
    }
    return ModerationError(ModerationErrorCode.unknown, authority: authority);
  }

  final ModerationErrorCode code;

  final ModerationAuthorityKind authority;

  ModerationRecovery get recovery => switch (code) {
    ModerationErrorCode.network || ModerationErrorCode.moderationUnavailable =>
      ModerationRecovery.ambiguousRetry,
    ModerationErrorCode.idempotencyConflict ||
    ModerationErrorCode.stateConflict => ModerationRecovery.reloadAndConfirm,
    ModerationErrorCode.contentChanged => ModerationRecovery.showNewVersion,
    ModerationErrorCode.decisionNotFound ||
    ModerationErrorCode.invalidDecision ||
    ModerationErrorCode.subjectNotFound ||
    ModerationErrorCode.invalidSubject => ModerationRecovery.reloadSubject,
    // The subject is gone (deleted, or removed before a label): nothing a
    // sheet can retry, so the subject is re-read and the sheet closes.
    ModerationErrorCode.postNotFound ||
    ModerationErrorCode.commentNotFound ||
    ModerationErrorCode.subjectRemoved => ModerationRecovery.reloadSubject,
    // Losing a community role says nothing about instance authority, so
    // the subject is re-read (its capabilities drop) instead of revoking.
    ModerationErrorCode.forbidden => switch (authority) {
      ModerationAuthorityKind.instance => ModerationRecovery.revokeAuthority,
      ModerationAuthorityKind.community => ModerationRecovery.reloadSubject,
    },
    _ => ModerationRecovery.clientBug,
  };

  /// The message for a failed ban of [account] (its display label, such as
  /// `@alice.test`); codes without a ban-specific wording use [message].
  String banMessage(String account) => switch (code) {
    ModerationErrorCode.subjectHoldsRole =>
      '$account holds a role in this community. '
          'Remove their role before banning them.',
    ModerationErrorCode.rateLimitExceeded =>
      'You have reached the ban limit for now. Try again later.',
    _ => message,
  };

  /// The message for a failed unban of [account] (its display label, such
  /// as `@alice.test`); codes without an unban-specific wording use
  /// [message].
  String unbanMessage(String account) => switch (code) {
    ModerationErrorCode.rateLimitExceeded =>
      'You have reached the unban limit for now. Try again later.',
    ModerationErrorCode.subjectNotFound ||
    ModerationErrorCode.invalidSubject => 'No account found for $account.',
    _ => message,
  };

  /// The message for a failed Team section [action] on [account] (the
  /// display label of the moderator acted on, such as `bob.test`); codes
  /// without a team wording use [message].
  String teamMessage(CommunityTeamAction action, {String? account}) {
    final label = account ?? 'This account';
    return switch (code) {
      ModerationErrorCode.accountNotFound =>
        'No account has this handle or DID.',
      ModerationErrorCode.inviteeHasRole => switch (action) {
        CommunityTeamAction.offer =>
          "This account is already the community's owner.",
        _ => 'This account already holds a role in this community.',
      },
      ModerationErrorCode.inviteeNotModerator =>
        'Ownership can only be offered to a current moderator.',
      ModerationErrorCode.inviteeBanned =>
        'This account is banned from this community.',
      ModerationErrorCode.cannotRemoveOwner =>
        "$label is the community's owner and cannot be removed.",
      ModerationErrorCode.roleNotFound => switch (action) {
        CommunityTeamAction.resign =>
          'You no longer hold a moderator role in this community.',
        _ => '$label is no longer a moderator of this community.',
      },
      ModerationErrorCode.ownerMustTransfer =>
        'You are the owner. Transfer ownership before you resign.',
      ModerationErrorCode.rateLimitExceeded =>
        'Too many requests. Try again later.',
      _ => message,
    };
  }

  /// The message for a failed content-label action (a mark or a
  /// retraction); codes without a label wording use [message].
  String get labelMessage => switch (code) {
    ModerationErrorCode.contentChanged
        when authority == ModerationAuthorityKind.community =>
      'This item was edited after you opened it. '
          'Review the current version, then confirm again.',
    ModerationErrorCode.subjectRemoved =>
      'This item has been removed, so it cannot be marked NSFW.',
    ModerationErrorCode.rateLimitExceeded =>
      'You have reached the NSFW label limit for now. Try again later.',
    _ => message,
  };

  String get message => switch (code) {
    ModerationErrorCode.network || ModerationErrorCode.moderationUnavailable =>
      'Moderation is temporarily unavailable. Try again.',
    ModerationErrorCode.idempotencyConflict =>
      'Something went wrong. Confirm again.',
    ModerationErrorCode.stateConflict =>
      'Someone else acted on this first. Confirm again.',
    ModerationErrorCode.contentChanged =>
      'The author edited this post. Review the new version before acting.',
    ModerationErrorCode.decisionNotFound ||
    ModerationErrorCode.invalidDecision ||
    ModerationErrorCode.subjectNotFound ||
    ModerationErrorCode.invalidSubject =>
      'This item changed. Showing the latest version.',
    ModerationErrorCode.forbidden => switch (authority) {
      ModerationAuthorityKind.instance => 'You no longer have admin access.',
      ModerationAuthorityKind.community =>
        'You are no longer a moderator of this community.',
    },
    ModerationErrorCode.rateLimitExceeded =>
      'You have reached the removal limit for now. Try again later.',
    ModerationErrorCode.postNotFound => 'This post no longer exists.',
    ModerationErrorCode.commentNotFound => 'This comment no longer exists.',
    ModerationErrorCode.invitationNotFound =>
      'This invitation could not be found.',
    ModerationErrorCode.invitationLapsed => 'This invitation has expired.',
    ModerationErrorCode.invitationNotOpen =>
      'This invitation was already answered or replaced.',
    ModerationErrorCode.invitationStale =>
      'This ownership offer was made by someone who is no longer the owner.',
    ModerationErrorCode.inviteeHasRole =>
      'You already hold a role in this community.',
    ModerationErrorCode.inviteeNotModerator =>
      'Ownership can only go to a current moderator, '
          'and you are no longer one.',
    ModerationErrorCode.inviteeBanned => 'You are banned from this community.',
    ModerationErrorCode.appealNotFound ||
    ModerationErrorCode.appealAlreadyResolved =>
      'This appeal was already decided.',
    _ => "Couldn't complete this action.",
  };
}
