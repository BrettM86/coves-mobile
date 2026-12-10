import 'dart:convert';

import 'package:characters/characters.dart';

import '../models/community_moderation.dart';
import '../providers/viewer_authority_provider.dart';
import 'admin_moderation_flow.dart' show newModerationIdempotencyKey;
import 'api_exceptions.dart';
import 'coves_api_service.dart';
import 'moderation_errors.dart';

/// The kind of content a community mutation acts on; it picks the endpoint.
enum CommunityContentKind {
  post,
  comment;

  /// The noun user-facing copy names this kind with.
  String get noun => switch (this) {
    CommunityContentKind.post => 'post',
    CommunityContentKind.comment => 'comment',
  };
}

/// One confirmed community mutation, kept whole so a retry re-sends the exact
/// body and idempotency key to the same endpoint.
sealed class CommunitySubmission {
  const CommunitySubmission({required this.idempotencyKey});

  /// The moderation or roster version the mutation is made at; null for a
  /// mutation that carries none.
  int? get expectedVersion;
  final String idempotencyKey;
}

/// A community mutation made at a moderation or roster version.
sealed class CommunityVersionedSubmission extends CommunitySubmission {
  const CommunityVersionedSubmission({
    required this.expectedVersion,
    required super.idempotencyKey,
  });

  @override
  final int expectedVersion;
}

/// A community mutation of a post or comment.
sealed class CommunityContentSubmission extends CommunityVersionedSubmission {
  const CommunityContentSubmission({
    required this.contentKind,
    required this.subjectUri,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final CommunityContentKind contentKind;
  final String subjectUri;
}

final class CommunityRemovalSubmission extends CommunityContentSubmission {
  const CommunityRemovalSubmission({
    required super.contentKind,
    required super.subjectUri,
    required this.code,
    this.reason,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final CommunityRemovalCode code;
  final String? reason;
}

final class CommunityRestoreSubmission extends CommunityContentSubmission {
  const CommunityRestoreSubmission({
    required super.contentKind,
    required super.subjectUri,
    required super.expectedVersion,
    required super.idempotencyKey,
  });
}

/// A ban of the account DID [subject] from [community]. [expiresAt] is fixed
/// when the ban is confirmed, so a retry re-sends the same expiry.
final class CommunityBanSubmission extends CommunityVersionedSubmission {
  const CommunityBanSubmission({
    required this.community,
    required this.subject,
    this.reason,
    this.expiresAt,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final String community;
  final String subject;
  final String? reason;
  final String? expiresAt;
}

/// Lifting the ban of the account DID [subject] from [community].
final class CommunityUnbanSubmission extends CommunityVersionedSubmission {
  const CommunityUnbanSubmission({
    required this.community,
    required this.subject,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final String community;
  final String subject;
}

/// The viewer's answer to a community invitation.
enum CommunityInvitationAnswer { accept, decline }

/// An answer to the invitation [invitationId] at the roster version
/// listViewerInvitations gave for it.
final class CommunityInvitationSubmission extends CommunityVersionedSubmission {
  const CommunityInvitationSubmission({
    required this.invitationId,
    required this.answer,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final String invitationId;
  final CommunityInvitationAnswer answer;
}

/// An invitation of the account [subject] (a handle or DID) to moderate
/// [community], or, when [ownership] is true, an offer of its ownership.
final class CommunityTeamInvitationSubmission
    extends CommunityVersionedSubmission {
  const CommunityTeamInvitationSubmission({
    required this.community,
    required this.subject,
    required this.ownership,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final String community;
  final String subject;
  final bool ownership;
}

/// Removing the moderator DID [subject] from [community].
final class CommunityModeratorRemovalSubmission
    extends CommunityVersionedSubmission {
  const CommunityModeratorRemovalSubmission({
    required this.community,
    required this.subject,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final String community;
  final String subject;
}

/// The viewer giving up their role in [community].
final class CommunityResignationSubmission
    extends CommunityVersionedSubmission {
  const CommunityResignationSubmission({
    required this.community,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final String community;
}

/// Dismissing the open reports on [subject] in [community]; it carries no
/// version.
final class CommunityReportDismissalSubmission extends CommunitySubmission {
  const CommunityReportDismissalSubmission({
    required this.community,
    required this.subject,
    required super.idempotencyKey,
  });

  final String community;
  final String subject;

  @override
  int? get expectedVersion => null;
}

/// Retracting the community's NSFW label from the post or comment
/// [subject].
final class CommunityLabelRetractionSubmission
    extends CommunityVersionedSubmission {
  const CommunityLabelRetractionSubmission({
    required this.subject,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final String subject;
}

/// Marking the post or comment [subject] at [cid] NSFW with the
/// community's label.
final class CommunityLabelSubmission extends CommunityVersionedSubmission {
  const CommunityLabelSubmission({
    required this.subject,
    required this.cid,
    required super.expectedVersion,
    required super.idempotencyKey,
  });

  final String subject;
  final String cid;
}

/// Denying the community appeal [appealId]; it carries no version.
final class CommunityAppealDenialSubmission extends CommunitySubmission {
  const CommunityAppealDenialSubmission({
    required this.appealId,
    required super.idempotencyKey,
  });

  final String appealId;

  @override
  int? get expectedVersion => null;
}

sealed class CommunityFlowResult {}

/// The invitation was answered; [roster] is the accept output, null for a
/// decline.
final class CommunityFlowInvitationAnswered extends CommunityFlowResult {
  CommunityFlowInvitationAnswered({this.roster});
  final RosterMutationResult? roster;
}

/// The invitation is no longer among the viewer's open invitations.
final class CommunityFlowInvitationClosed extends CommunityFlowResult {}

/// A moderator invitation or ownership offer was sent.
final class CommunityFlowTeamInvitationSent extends CommunityFlowResult {
  CommunityFlowTeamInvitationSent(this.result);
  final CommunityInvitationResult result;
}

/// A moderator was removed or the viewer resigned.
final class CommunityFlowRosterChanged extends CommunityFlowResult {
  CommunityFlowRosterChanged(this.result);
  final RosterMutationResult result;
}

/// The open reports on a subject were dismissed.
final class CommunityFlowReportsDismissed extends CommunityFlowResult {
  CommunityFlowReportsDismissed(this.dismissedCount);
  final int dismissedCount;
}

/// The community's content label was retracted; [result] says whether it
/// was already gone.
final class CommunityFlowLabelRetracted extends CommunityFlowResult {
  CommunityFlowLabelRetracted(this.result);
  final CommunityMutationResult result;
}

/// The community's NSFW label was applied; [result] says whether it was
/// already there.
final class CommunityFlowLabelApplied extends CommunityFlowResult {
  CommunityFlowLabelApplied(this.result);
  final CommunityMutationResult result;
}

/// The appeal was denied.
final class CommunityFlowAppealDenied extends CommunityFlowResult {
  CommunityFlowAppealDenied(this.result);
  final CommunityAppealDenial result;
}

/// The appeal was already granted or denied.
final class CommunityFlowAppealAlreadyDecided extends CommunityFlowResult {}

final class CommunityFlowSucceeded extends CommunityFlowResult {
  CommunityFlowSucceeded(this.result);
  final CommunityMutationResult result;
}

final class CommunityFlowMessageTooLong extends CommunityFlowResult {}

final class CommunityFlowPreflightFailed extends CommunityFlowResult {
  CommunityFlowPreflightFailed(this.error);
  final ModerationError error;
}

final class CommunityFlowStaleSession extends CommunityFlowResult {}

final class CommunityFlowMutationFailed extends CommunityFlowResult {
  CommunityFlowMutationFailed(this.error, {this.currentState});
  final ModerationError error;
  final CommunityModerationState? currentState;
}

/// Removes and restores posts and comments, and bans accounts, with the
/// viewer's community authority: reads the subject's community version, then
/// mutates it at that version. Team changes (invite, ownership offer,
/// moderator removal, resignation) are sent at the community's roster
/// version the same way. Answers the viewer's invitations at the roster
/// version listViewerInvitations gives.
///
/// A submission belongs to the session that started it: an answer landing
/// after the session changed returns [CommunityFlowStaleSession] and keeps
/// nothing to retry. Every error carries [ModerationAuthorityKind.community].
class CommunityModerationFlow {
  CommunityModerationFlow(
    this._apiService, {
    required this._authority,
    String Function()? idempotencyKeyGenerator,
    DateTime Function()? clock,
  }) : _idempotencyKeyGenerator =
           idempotencyKeyGenerator ?? newModerationIdempotencyKey,
       _clock = clock ?? DateTime.now;

  /// Limits on the message to the author, from the removePost and
  /// removeComment lexicons.
  static const int _maxMessageGraphemes = 1000;
  static const int _maxMessageBytes = 10000;

  /// Limits on the ban reason, from the banAccount lexicon.
  static const int _maxBanReasonGraphemes = 2000;
  static const int _maxBanReasonBytes = 20000;

  final CovesApiService _apiService;
  final ViewerAuthorityProvider _authority;
  final String Function() _idempotencyKeyGenerator;
  final DateTime Function() _clock;
  CommunitySubmission? _retainedSubmission;
  Object? _retainedSessionKey;

  CommunitySubmission? get retainedSubmission =>
      _isCurrentSession(_retainedSessionKey) ? _retainedSubmission : null;

  bool _isCurrentSession(Object? sessionKey) =>
      _authority.sessionKey == sessionKey;

  /// Whether [message], once trimmed, is over the lexicon's limits.
  static bool messageTooLong(String? message) => _tooLong(
    message,
    maxGraphemes: _maxMessageGraphemes,
    maxBytes: _maxMessageBytes,
  );

  /// Whether the ban [reason], once trimmed, is over the lexicon's limits.
  static bool banReasonTooLong(String? reason) => _tooLong(
    reason,
    maxGraphemes: _maxBanReasonGraphemes,
    maxBytes: _maxBanReasonBytes,
  );

  static bool _tooLong(
    String? text, {
    required int maxGraphemes,
    required int maxBytes,
  }) {
    final trimmed = text?.trim() ?? '';
    return trimmed.characters.length > maxGraphemes ||
        utf8.encode(trimmed).length > maxBytes;
  }

  /// Bans the account [accountDid] from [communityDid] for [duration].
  /// [reason] is trimmed; a blank reason sends none. A reason over the limits
  /// sends nothing and returns [CommunityFlowMessageTooLong]. The expiry is
  /// computed from the clock once, here, and kept for a retry.
  Future<CommunityFlowResult> submitBan({
    required String communityDid,
    required String accountDid,
    String? reason,
    required CommunityBanDuration duration,
  }) async {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    if (banReasonTooLong(reason)) {
      return CommunityFlowMessageTooLong();
    }
    final trimmed = reason?.trim() ?? '';
    final expiresAt = duration.expiresAtFrom(_clock());
    return _readStateThenSend(
      accountDid,
      community: communityDid,
      (version) => CommunityBanSubmission(
        community: communityDid,
        subject: accountDid,
        reason: trimmed.isEmpty ? null : trimmed,
        expiresAt: expiresAt,
        expectedVersion: version,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Lifts the ban of the account [accountDid] from [communityDid].
  Future<CommunityFlowResult> submitUnban({
    required String communityDid,
    required String accountDid,
  }) {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    return _readStateThenSend(
      accountDid,
      community: communityDid,
      (version) => CommunityUnbanSubmission(
        community: communityDid,
        subject: accountDid,
        expectedVersion: version,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Invites [subject] (a handle or DID, sent as given) to moderate
  /// [communityDid] at the community's roster version.
  Future<CommunityFlowResult> submitModeratorInvite({
    required String communityDid,
    required String subject,
  }) => _submitTeamInvitation(communityDid, subject: subject, ownership: false);

  /// Offers ownership of [communityDid] to [subject] (a handle or DID, sent
  /// as given) at the community's roster version.
  Future<CommunityFlowResult> submitOwnershipOffer({
    required String communityDid,
    required String subject,
  }) => _submitTeamInvitation(communityDid, subject: subject, ownership: true);

  /// Removes the moderator [moderatorDid] from [communityDid] at the
  /// community's roster version.
  Future<CommunityFlowResult> submitModeratorRemoval({
    required String communityDid,
    required String moderatorDid,
  }) {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    return _readStateThenSend(
      communityDid,
      community: communityDid,
      (version) => CommunityModeratorRemovalSubmission(
        community: communityDid,
        subject: moderatorDid,
        expectedVersion: version,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Gives up the viewer's role in [communityDid] at the community's roster
  /// version.
  Future<CommunityFlowResult> submitResignation({
    required String communityDid,
  }) {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    return _readStateThenSend(
      communityDid,
      community: communityDid,
      (version) => CommunityResignationSubmission(
        community: communityDid,
        expectedVersion: version,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  Future<CommunityFlowResult> _submitTeamInvitation(
    String communityDid, {
    required String subject,
    required bool ownership,
  }) {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    // The roster version is the community's own state.
    return _readStateThenSend(
      communityDid,
      community: communityDid,
      (version) => CommunityTeamInvitationSubmission(
        community: communityDid,
        subject: subject,
        ownership: ownership,
        expectedVersion: version,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Accepts or declines the invitation [invitationId] at the roster version
  /// listViewerInvitations gives for it. An invitation missing from that
  /// list sends nothing and returns [CommunityFlowInvitationClosed].
  Future<CommunityFlowResult> submitInvitationAnswer({
    required String invitationId,
    required CommunityInvitationAnswer answer,
  }) async {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    final sessionKey = _authority.sessionKey;
    List<ViewerInvitation> invitations;
    try {
      invitations = await _apiService.listViewerInvitations();
    } on ApiException catch (exception) {
      if (!_isCurrentSession(sessionKey)) {
        return CommunityFlowStaleSession();
      }
      return CommunityFlowPreflightFailed(_errorFrom(exception));
    }
    if (!_isCurrentSession(sessionKey)) {
      return CommunityFlowStaleSession();
    }
    final listed = invitations
        .where((item) => item.invitation.id == invitationId)
        .firstOrNull;
    if (listed == null) {
      return CommunityFlowInvitationClosed();
    }
    return _send(
      sessionKey,
      CommunityInvitationSubmission(
        invitationId: invitationId,
        answer: answer,
        expectedVersion: listed.rosterVersion,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Dismisses the open reports on [subject] in [communityDid].
  Future<CommunityFlowResult> submitReportDismissal({
    required String communityDid,
    required String subject,
  }) {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    return _send(
      _authority.sessionKey,
      CommunityReportDismissalSubmission(
        community: communityDid,
        subject: subject,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Retracts the community's NSFW label from [subject] at its community
  /// version.
  Future<CommunityFlowResult> submitLabelRetraction({required String subject}) {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    return _readStateThenSend(
      subject,
      (version) => CommunityLabelRetractionSubmission(
        subject: subject,
        expectedVersion: version,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Marks [subject] at [cid] NSFW with the community's label at its
  /// community version.
  Future<CommunityFlowResult> submitLabel({
    required String subject,
    required String cid,
  }) {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    return _readStateThenSend(
      subject,
      (version) => CommunityLabelSubmission(
        subject: subject,
        cid: cid,
        expectedVersion: version,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Denies the appeal [appealId]; it carries no version. An appeal already
  /// decided, or no longer found, returns
  /// [CommunityFlowAppealAlreadyDecided].
  Future<CommunityFlowResult> submitAppealDenial({required String appealId}) {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    return _send(
      _authority.sessionKey,
      CommunityAppealDenialSubmission(
        appealId: appealId,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Removes the post at [postUri] for [code]. [message] is trimmed; a blank
  /// message sends no reason. A message over the limits sends nothing and
  /// returns [CommunityFlowMessageTooLong].
  Future<CommunityFlowResult> submitPostRemoval({
    required String postUri,
    required CommunityRemovalCode code,
    String? message,
  }) => _submitRemoval(
    CommunityContentKind.post,
    subjectUri: postUri,
    code: code,
    message: message,
  );

  /// Removes the comment at [commentUri] for [code]. [message] is trimmed; a
  /// blank message sends no reason. A message over the limits sends nothing
  /// and returns [CommunityFlowMessageTooLong].
  Future<CommunityFlowResult> submitCommentRemoval({
    required String commentUri,
    required CommunityRemovalCode code,
    String? message,
  }) => _submitRemoval(
    CommunityContentKind.comment,
    subjectUri: commentUri,
    code: code,
    message: message,
  );

  /// Restores the post at [postUri], which its community removed.
  Future<CommunityFlowResult> submitPostRestore({required String postUri}) =>
      _submitRestore(CommunityContentKind.post, subjectUri: postUri);

  /// Restores the comment at [commentUri], which its community removed.
  Future<CommunityFlowResult> submitCommentRestore({
    required String commentUri,
  }) => _submitRestore(CommunityContentKind.comment, subjectUri: commentUri);

  Future<CommunityFlowResult> _submitRemoval(
    CommunityContentKind contentKind, {
    required String subjectUri,
    required CommunityRemovalCode code,
    String? message,
  }) async {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    if (messageTooLong(message)) {
      return CommunityFlowMessageTooLong();
    }
    final trimmed = message?.trim() ?? '';
    return _readStateThenSend(
      subjectUri,
      (version) => CommunityRemovalSubmission(
        contentKind: contentKind,
        subjectUri: subjectUri,
        code: code,
        reason: trimmed.isEmpty ? null : trimmed,
        expectedVersion: version,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  Future<CommunityFlowResult> _submitRestore(
    CommunityContentKind contentKind, {
    required String subjectUri,
  }) {
    // A fresh confirmation abandons the previous uncertain request.
    _retainedSubmission = null;
    return _readStateThenSend(
      subjectUri,
      (version) => CommunityRestoreSubmission(
        contentKind: contentKind,
        subjectUri: subjectUri,
        expectedVersion: version,
        idempotencyKey: _idempotencyKeyGenerator(),
      ),
    );
  }

  /// Reads the community state of [subject] ([community] is required for an
  /// account DID) and sends the submission built at its version.
  Future<CommunityFlowResult> _readStateThenSend(
    String subject,
    CommunitySubmission Function(int version) submissionAt, {
    String? community,
  }) async {
    final sessionKey = _authority.sessionKey;
    CommunityModerationState state;
    try {
      state = await _apiService.getCommunityState(
        subject,
        community: community,
      );
    } on ApiException catch (exception) {
      if (!_isCurrentSession(sessionKey)) {
        return CommunityFlowStaleSession();
      }
      return CommunityFlowPreflightFailed(_errorFrom(exception));
    }
    if (!_isCurrentSession(sessionKey)) {
      return CommunityFlowStaleSession();
    }
    return _send(sessionKey, submissionAt(state.version));
  }

  /// Re-sends the retained submission with its body and idempotency key;
  /// null when nothing is retained for the current session.
  Future<CommunityFlowResult?> retry() async {
    final submission = retainedSubmission;
    if (submission == null) {
      _retainedSubmission = null;
      return null;
    }
    return _send(_retainedSessionKey, submission);
  }

  Future<CommunityFlowResult> _send(
    Object? sessionKey,
    CommunitySubmission submission,
  ) async {
    try {
      final succeeded = switch (submission) {
        CommunityRemovalSubmission(contentKind: CommunityContentKind.post) =>
          CommunityFlowSucceeded(
            await _apiService.removePost(
              subjectUri: submission.subjectUri,
              code: submission.code,
              reason: submission.reason,
              expectedVersion: submission.expectedVersion,
              idempotencyKey: submission.idempotencyKey,
            ),
          ),
        CommunityRemovalSubmission(contentKind: CommunityContentKind.comment) =>
          CommunityFlowSucceeded(
            await _apiService.removeComment(
              subjectUri: submission.subjectUri,
              code: submission.code,
              reason: submission.reason,
              expectedVersion: submission.expectedVersion,
              idempotencyKey: submission.idempotencyKey,
            ),
          ),
        CommunityRestoreSubmission(contentKind: CommunityContentKind.post) =>
          CommunityFlowSucceeded(
            await _apiService.restorePost(
              subjectUri: submission.subjectUri,
              expectedVersion: submission.expectedVersion,
              idempotencyKey: submission.idempotencyKey,
            ),
          ),
        CommunityRestoreSubmission(contentKind: CommunityContentKind.comment) =>
          CommunityFlowSucceeded(
            await _apiService.restoreComment(
              subjectUri: submission.subjectUri,
              expectedVersion: submission.expectedVersion,
              idempotencyKey: submission.idempotencyKey,
            ),
          ),
        CommunityBanSubmission() => CommunityFlowSucceeded(
          await _apiService.banAccount(
            community: submission.community,
            subject: submission.subject,
            reason: submission.reason,
            expiresAt: submission.expiresAt,
            expectedVersion: submission.expectedVersion,
            idempotencyKey: submission.idempotencyKey,
          ),
        ),
        CommunityUnbanSubmission() => CommunityFlowSucceeded(
          await _apiService.unbanAccount(
            community: submission.community,
            subject: submission.subject,
            expectedVersion: submission.expectedVersion,
            idempotencyKey: submission.idempotencyKey,
          ),
        ),
        CommunityInvitationSubmission(
          answer: CommunityInvitationAnswer.accept,
        ) =>
          CommunityFlowInvitationAnswered(
            roster: await _apiService.acceptInvitation(
              invitation: submission.invitationId,
              expectedVersion: submission.expectedVersion,
              idempotencyKey: submission.idempotencyKey,
            ),
          ),
        CommunityInvitationSubmission(
          answer: CommunityInvitationAnswer.decline,
        ) =>
          await _apiService
              .declineInvitation(
                invitation: submission.invitationId,
                expectedVersion: submission.expectedVersion,
                idempotencyKey: submission.idempotencyKey,
              )
              .then((_) => CommunityFlowInvitationAnswered()),
        CommunityTeamInvitationSubmission(ownership: false) =>
          CommunityFlowTeamInvitationSent(
            await _apiService.inviteModerator(
              community: submission.community,
              subject: submission.subject,
              expectedVersion: submission.expectedVersion,
              idempotencyKey: submission.idempotencyKey,
            ),
          ),
        CommunityTeamInvitationSubmission(ownership: true) =>
          CommunityFlowTeamInvitationSent(
            await _apiService.offerOwnership(
              community: submission.community,
              subject: submission.subject,
              expectedVersion: submission.expectedVersion,
              idempotencyKey: submission.idempotencyKey,
            ),
          ),
        CommunityModeratorRemovalSubmission() => CommunityFlowRosterChanged(
          await _apiService.removeModerator(
            community: submission.community,
            subject: submission.subject,
            expectedVersion: submission.expectedVersion,
            idempotencyKey: submission.idempotencyKey,
          ),
        ),
        CommunityResignationSubmission() => CommunityFlowRosterChanged(
          await _apiService.resignModerator(
            community: submission.community,
            expectedVersion: submission.expectedVersion,
            idempotencyKey: submission.idempotencyKey,
          ),
        ),
        CommunityReportDismissalSubmission() => CommunityFlowReportsDismissed(
          await _apiService.dismissReports(
            community: submission.community,
            subject: submission.subject,
            idempotencyKey: submission.idempotencyKey,
          ),
        ),
        CommunityLabelRetractionSubmission() => CommunityFlowLabelRetracted(
          await _apiService.retractCommunityContentLabel(
            subject: submission.subject,
            expectedVersion: submission.expectedVersion,
            idempotencyKey: submission.idempotencyKey,
          ),
        ),
        CommunityLabelSubmission() => CommunityFlowLabelApplied(
          await _apiService.labelCommunityContent(
            subject: submission.subject,
            cid: submission.cid,
            expectedVersion: submission.expectedVersion,
            idempotencyKey: submission.idempotencyKey,
          ),
        ),
        CommunityAppealDenialSubmission() => CommunityFlowAppealDenied(
          await _apiService.denyCommunityAppeal(
            appealId: submission.appealId,
            idempotencyKey: submission.idempotencyKey,
          ),
        ),
      };
      // One flow outlives account switches, so a late completion clears only
      // its own retained request, never a newer session's Retry.
      _releaseRetained(submission);
      if (!_isCurrentSession(sessionKey)) {
        return CommunityFlowStaleSession();
      }
      return succeeded;
    } on ApiException catch (exception) {
      if (!_isCurrentSession(sessionKey)) {
        _releaseRetained(submission);
        return CommunityFlowStaleSession();
      }
      final error = _errorFrom(exception);
      // A rate-limited retry of a denial keeps its key, so a later Retry
      // cannot deny under a fresh one if an earlier attempt landed.
      final keepRateLimitedDenial =
          submission is CommunityAppealDenialSubmission &&
          error.code == ModerationErrorCode.rateLimitExceeded &&
          identical(_retainedSubmission, submission);
      // A rate-limited label keeps its key and the cid the moderator viewed,
      // so Retry re-sends the same confirmation once the budget allows.
      final keepRateLimitedLabel =
          submission is CommunityLabelSubmission &&
          error.code == ModerationErrorCode.rateLimitExceeded;
      _retainedSubmission =
          error.recovery == ModerationRecovery.ambiguousRetry ||
              keepRateLimitedDenial ||
              keepRateLimitedLabel
          ? submission
          : null;
      _retainedSessionKey = sessionKey;
      if (submission is CommunityAppealDenialSubmission &&
          (error.code == ModerationErrorCode.appealAlreadyResolved ||
              error.code == ModerationErrorCode.appealNotFound)) {
        return CommunityFlowAppealAlreadyDecided();
      }
      CommunityModerationState? currentState;
      if (error.code == ModerationErrorCode.stateConflict) {
        try {
          currentState = await switch (submission) {
            CommunityContentSubmission() => _apiService.getCommunityState(
              submission.subjectUri,
            ),
            // An account DID is only meaningful within its community.
            CommunityBanSubmission() => _apiService.getCommunityState(
              submission.subject,
              community: submission.community,
            ),
            CommunityUnbanSubmission() => _apiService.getCommunityState(
              submission.subject,
              community: submission.community,
            ),
            CommunityLabelRetractionSubmission() =>
              _apiService.getCommunityState(submission.subject),
            CommunityLabelSubmission() => _apiService.getCommunityState(
              submission.subject,
            ),
            // A roster conflict has no moderation state to show; the Team
            // section re-reads the roster itself.
            CommunityInvitationSubmission() ||
            CommunityTeamInvitationSubmission() ||
            CommunityModeratorRemovalSubmission() ||
            CommunityResignationSubmission() ||
            // A report dismissal and an appeal denial have no version to
            // conflict with.
            CommunityReportDismissalSubmission() ||
            CommunityAppealDenialSubmission() => null,
          };
        } on ApiException {
          // Keep the original conflict if its follow-up state cannot be loaded.
        }
        if (!_isCurrentSession(sessionKey)) {
          return CommunityFlowStaleSession();
        }
      }
      return CommunityFlowMutationFailed(error, currentState: currentState);
    }
  }

  void _releaseRetained(CommunitySubmission submission) {
    if (identical(_retainedSubmission, submission)) {
      _retainedSubmission = null;
    }
  }

  static ModerationError _errorFrom(ApiException exception) =>
      ModerationError.fromException(
        exception,
        authority: ModerationAuthorityKind.community,
      );
}
