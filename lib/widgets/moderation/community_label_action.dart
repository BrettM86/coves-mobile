import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/acting_authority.dart';
import '../../services/community_moderation_flow.dart';
import '../../services/coves_api_service.dart';
import '../../services/moderation_errors.dart';
import '../app_snack_bar.dart';
import 'acting_authority_sheet.dart';
import 'community_failure_decision.dart';
import 'community_restore_sheet.dart';
import 'edited_version_hold.dart';
import 'moderation_action_sheet.dart';

/// A community NSFW label change of one post or comment: its submission,
/// how its answer settles, and its sheet. Every sheet it builds shares one
/// flow, so a retry survives a rebuild and follows a one-tap failure.
///
/// Its `rereadsSettled` completes once every re-read an answer of this
/// action started has settled.
typedef CommunityLabelAction = ({
  String subject,
  Future<CommunityFlowResult> Function() submit,
  Future<void> Function() rereadsSettled,
  Future<ModerationSheetDecision> Function(CommunityFlowResult outcome)
  onResult,
  Widget Function({
    ActingAuthorityControl? actingAuthority,
    bool awaitingAuthority,
    ModerationSheetDecision? initialDecision,
  })
  sheet,
});

/// Marks the [contentKind] at [subject] (shown at [cid]) NSFW with the
/// community's label, or with [retract] retracts that label.
///
/// A settled change runs [reread], which publishes the server's current
/// item and completes with whether that read landed; the message says when
/// it did not. A failure whose recovery is to reload the subject runs
/// [reloadSubject].
///
/// A mark refused because the item was edited re-reads it and shows the
/// current version. When that re-read fails, [editedVersionHold] holds the
/// shown version, and a mark of it re-reads the item instead of sending.
CommunityLabelAction prepareCommunityLabel(
  BuildContext context, {
  required String subject,
  required String cid,
  required CommunityContentKind contentKind,
  required bool retract,
  required Future<bool> Function() reread,
  required Future<void> Function() reloadSubject,
  EditedVersionHold? editedVersionHold,
}) {
  final apiService = context.read<CovesApiService>();
  final authority = context.read<ViewerAuthorityProvider>();
  final sessionKey = authority.sessionKey;
  final messenger = ScaffoldMessenger.of(context);
  final flow = CommunityModerationFlow(apiService, authority: authority);
  final noun = contentKind.noun;
  final capitalNoun = '${noun[0].toUpperCase()}${noun.substring(1)}';
  // Anything that lands after the session changed belongs to the
  // previous account and is not shown.
  void showMessage(String message, {SnackBarKind kind = SnackBarKind.error}) {
    if (messenger.mounted && authority.sessionKey == sessionKey) {
      messenger.showSnackBar(appSnackBar(message, kind: kind));
    }
  }

  // The re-reads that settled answers started. Not awaited here: the sheet
  // closes on the mutation's answer while the re-read is still out.
  final rereads = <Future<void>>[];

  void track(Future<void> reread) {
    rereads.add(reread);
    unawaited(reread);
  }

  Future<void> report({
    required String applied,
    required String alreadyApplied,
    required String refreshFailed,
    required bool wasAlreadyApplied,
  }) async {
    final refreshed = await reread();
    showMessage(
      !refreshed
          ? refreshFailed
          : wasAlreadyApplied
          ? alreadyApplied
          : applied,
      kind: !refreshed
          ? SnackBarKind.error
          : wasAlreadyApplied
          ? SnackBarKind.info
          : SnackBarKind.success,
    );
  }

  Future<CommunityFlowResult> submit() async {
    if (!retract && (editedVersionHold?.holds(cid) ?? false)) {
      // The server already refused this version as edited; answer as it
      // did, which re-reads the item instead of labelling it.
      return CommunityFlowMutationFailed(
        const ModerationError(
          ModerationErrorCode.contentChanged,
          authority: ModerationAuthorityKind.community,
        ),
      );
    }
    if (flow.retainedSubmission != null) {
      return (await flow.retry())!;
    }
    return retract
        ? flow.submitLabelRetraction(subject: subject)
        : flow.submitLabel(subject: subject, cid: cid);
  }

  Future<ModerationSheetDecision> onResult(CommunityFlowResult outcome) async {
    switch (outcome) {
      case CommunityFlowLabelApplied(:final result):
        track(
          report(
            applied: '$capitalNoun marked NSFW by the community.',
            alreadyApplied:
                'This $noun was already marked NSFW by the community.',
            refreshFailed:
                '$capitalNoun marked NSFW, but the view could not refresh.',
            wasAlreadyApplied: result.alreadyApplied,
          ),
        );
        return const ModerationSheetDecision();
      case CommunityFlowLabelRetracted(:final result):
        track(
          report(
            applied: "The $noun's NSFW label was removed.",
            alreadyApplied: "This $noun's NSFW label was already removed.",
            refreshFailed:
                'NSFW label removed, but the view could not refresh.',
            wasAlreadyApplied: result.alreadyApplied,
          ),
        );
        return const ModerationSheetDecision();
      case CommunityFlowMutationFailed(:final error)
          when error.code == ModerationErrorCode.contentChanged:
        // Held until the re-read lands, so nothing marks the refused
        // version while the re-read is out.
        editedVersionHold?.heldCid = cid;
        if (await reread()) {
          editedVersionHold?.heldCid = null;
          showMessage(error.labelMessage);
        } else {
          showMessage(editedVersionUnloadedMessage);
        }
        return const ModerationSheetDecision();
      default:
        return communityFailureDecision(
          outcome,
          showMessage: showMessage,
          reloadPost: reloadSubject,
          errorMessage: (error) => error.labelMessage,
        );
    }
  }

  return (
    subject: subject,
    submit: submit,
    rereadsSettled: () => Future.wait(rereads),
    onResult: onResult,
    sheet: ({actingAuthority, awaitingAuthority = false, initialDecision}) =>
        retract
        ? CommunityRestoreSheet.labelRetraction(
            authority: authority,
            contentKind: contentKind,
            actingAuthority: actingAuthority,
            awaitingAuthority: awaitingAuthority,
            onSubmit: submit,
            onResult: onResult,
          )
        : CommunityRestoreSheet.label(
            authority: authority,
            contentKind: contentKind,
            actingAuthority: actingAuthority,
            awaitingAuthority: awaitingAuthority,
            initialDecision: initialDecision,
            onSubmit: submit,
            onResult: onResult,
          ),
  );
}

/// The subjects whose one-tap mark is still in flight. It outlives the
/// action, which is rebuilt on every tap.
final Set<String> _oneTapLabelsInFlight = {};

/// Runs [action] as a one-tap mark, with no sheet. A failure the tap cannot
/// settle opens the label sheet showing it, whose Retry re-sends the same
/// request when the flow retained it.
///
/// A tap on a subject whose mark is still in flight does nothing. The mark
/// stays in flight until its answer, the re-read after it and any failure
/// sheet it opened have all settled.
Future<void> runCommunityLabelOneTap(
  BuildContext context,
  CommunityLabelAction action,
) async {
  if (!_oneTapLabelsInFlight.add(action.subject)) {
    return;
  }
  try {
    final decision = await action.onResult(await action.submit());
    if (decision.close || !context.mounted) {
      return;
    }
    await showModerationSheet<void>(
      context,
      (_) => action.sheet(initialDecision: decision),
    );
  } finally {
    try {
      await action.rereadsSettled();
    } finally {
      _oneTapLabelsInFlight.remove(action.subject);
    }
  }
}

/// Opens one label (or retract) sheet for a viewer who may change an item's
/// NSFW label as a Coves admin ([admin]) and as a community moderator
/// ([community]). The Act-as control picks the authority, Community by
/// default when the viewer holds a role in [communityDid].
Future<void> runLabelChoosingAuthority(
  BuildContext context, {
  required CommunityLabelAction community,
  required ModerationSheetBuilder admin,
  required String? communityDid,
}) async {
  final defaultAuthority = defaultActingAuthority(
    context.read<CovesApiService>(),
    viewerDid: context.read<AuthProvider>().did,
    communityDid: communityDid,
  );
  await showModerationSheet<void>(
    context,
    (_) => ActingAuthoritySheet(
      defaultAuthority: defaultAuthority,
      builder: (selected, control) => selected == ActingAuthority.admin
          ? admin(actingAuthority: control)
          : community.sheet(
              actingAuthority: control,
              awaitingAuthority: selected == null,
            ),
    ),
  );
}
