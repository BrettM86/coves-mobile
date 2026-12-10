import '../../services/community_moderation_flow.dart';
import '../../services/moderation_errors.dart';
import 'community_removal_sheet.dart';
import 'moderation_action_sheet.dart';

/// The sheet decision for a community flow answer that did not succeed.
///
/// Callers handle [CommunityFlowSucceeded] themselves; passing it, or an
/// invitation result, is a programming error.
///
/// - A stale-session answer closes the sheet with nothing shown.
/// - An error whose recovery is to reload the subject (a lost community
///   role among them) runs [reloadPost], shows the error's message and
///   closes the sheet. Instance authority is never revoked here.
/// - An ambiguous failure keeps the sheet open, locked for an identical
///   retry.
/// - A subject holding a community role keeps the sheet open, terminal:
///   nothing in the sheet resolves the role.
/// - A failed preflight and every other failure keep the sheet open with a
///   message.
///
/// [errorMessage] words an error (the error's own message by default) and
/// [tooLongMessage] a message over its limits, for flows whose copy
/// differs, such as a ban.
Future<ModerationSheetDecision> communityFailureDecision(
  CommunityFlowResult outcome, {
  required void Function(String message) showMessage,
  required Future<void> Function() reloadPost,
  String Function(ModerationError error)? errorMessage,
  String tooLongMessage = communityMessageTooLong,
}) async {
  final describe = errorMessage ?? (error) => error.message;
  final error = switch (outcome) {
    CommunityFlowStaleSession() => null,
    CommunityFlowMessageTooLong() => null,
    CommunityFlowPreflightFailed(:final error) => error,
    CommunityFlowMutationFailed(:final error) => error,
    // Invitation answers never come from a moderation sheet.
    CommunityFlowSucceeded() ||
    CommunityFlowInvitationAnswered() ||
    CommunityFlowInvitationClosed() ||
    CommunityFlowTeamInvitationSent() ||
    CommunityFlowRosterChanged() ||
    CommunityFlowLabelRetracted() ||
    CommunityFlowLabelApplied() ||
    CommunityFlowAppealDenied() ||
    CommunityFlowAppealAlreadyDecided() ||
    CommunityFlowReportsDismissed() => throw ArgumentError.value(
      outcome,
      'outcome',
      'must be a moderation failure',
    ),
  };
  if (outcome is CommunityFlowMessageTooLong) {
    return ModerationSheetDecision(
      close: false,
      failureMessage: tooLongMessage,
    );
  }
  if (error == null) {
    return const ModerationSheetDecision();
  }
  if (error.recovery == ModerationRecovery.reloadSubject) {
    await reloadPost();
    showMessage(describe(error));
    return const ModerationSheetDecision();
  }
  if (outcome is CommunityFlowPreflightFailed) {
    return const ModerationSheetDecision(
      close: false,
      failureMessage: "Couldn't load the current moderation state. Try again.",
    );
  }
  return ModerationSheetDecision(
    close: false,
    failureMessage: describe(error),
    retryLocked: error.recovery == ModerationRecovery.ambiguousRetry,
    terminal: error.code == ModerationErrorCode.subjectHoldsRole,
  );
}
