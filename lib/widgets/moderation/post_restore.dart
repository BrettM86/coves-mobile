import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/moderation_constants.dart';
import '../../models/post_get_result.dart';
import '../../providers/auth_provider.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../providers/vote_provider.dart';
import '../../services/acting_authority.dart';
import '../../services/admin_moderation_flow.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_moderation_flow.dart';
import '../../services/community_record_catch_up.dart';
import '../../services/coves_api_service.dart';
import '../../services/moderation_errors.dart';
import '../../services/post_change_broadcast.dart';
import '../app_snack_bar.dart';
import 'acting_authority_sheet.dart';
import 'community_failure_decision.dart';
import 'community_restore_sheet.dart';
import 'moderation_action_sheet.dart';
import 'moderation_failure_decision.dart';

/// Reads the post again after a restore step. With
/// [catchUpCommunityRecord] the read waits out a lagging community removal
/// record. Completes with null when the read failed or was not made.
typedef PostRestoreReread = Future<PostGetResult?> Function({
  bool catchUpCommunityRecord,
});

/// Opens the restore sheet for the removed post at [postUri]: the admin
/// restore with [asAdmin], the community restore with [asCommunity], and
/// with both one sheet whose Act-as control picks the authority, Community
/// by default when the viewer holds a role in [communityDid].
///
/// Every answer the server gives re-reads the post with [reread] (by
/// default post.get) and publishes the read to every surface: a live post
/// with [PostChangeBroadcast.replacePost], a tombstone with
/// [PostChangeBroadcast.withholdPost]. Messages describe the read only while
/// [stillShowing] holds; otherwise a restore that committed says so plainly.
Future<void> runPostRestore(
  BuildContext context, {
  required String postUri,
  required bool asAdmin,
  required bool asCommunity,
  String? communityDid,
  PostRestoreReread? reread,
  bool Function()? stillShowing,
}) async {
  final apiService = context.read<CovesApiService>();
  final authority = context.read<ViewerAuthorityProvider>();
  final viewerDid = context.read<AuthProvider>().did;
  final broadcast = context.read<PostChangeBroadcast>();
  final voteProvider = reread == null ? context.read<VoteProvider>() : null;
  final sessionKey = authority.sessionKey;
  final messenger = ScaffoldMessenger.of(context);
  // Anything that lands after the session changed belongs to the
  // previous account and is neither shown nor applied.
  bool sessionChanged() => authority.sessionKey != sessionKey;
  bool showsReread() => (stillShowing?.call() ?? true) && !sessionChanged();
  void showMessage(String message, {SnackBarKind kind = SnackBarKind.error}) {
    if (messenger.mounted && !sessionChanged()) {
      messenger.showSnackBar(appSnackBar(message, kind: kind));
    }
  }

  Future<PostGetResult?> readPost({bool catchUpCommunityRecord = false}) async {
    if (sessionChanged()) {
      return null;
    }
    try {
      final result = catchUpCommunityRecord
          ? await rereadWhileCommunityRecordLags(
              read: () => apiService.getPost(postUri),
              stillRemovedByCommunity: (result) =>
                  result is PostGetCommunityRemoved,
              shouldContinue: () => !sessionChanged(),
            )
          : await apiService.getPost(postUri);
      if (result is PostGetSuccess && !sessionChanged()) {
        voteProvider?.applyServerVoteState(
          postUri: result.post.uri,
          voteDirection: result.post.viewer?.vote,
          voteUri: result.post.viewer?.voteUri,
        );
      }
      return result;
    } on ApiException {
      return null;
    }
  }

  /// Re-reads the post and publishes the read to every surface, whether or
  /// not the surface that started the restore is still showing.
  Future<PostGetResult?> reload({bool catchUpCommunityRecord = false}) async {
    final result = await (reread ?? readPost)(
      catchUpCommunityRecord: catchUpCommunityRecord,
    );
    if (result != null && result.uri == postUri && !sessionChanged()) {
      switch (result) {
        case PostGetSuccess(:final post):
          broadcast.replacePost(post);
        case PostTombstone():
          broadcast.withholdPost(result);
        case PostGetNotFound() || PostGetBlocked():
          broadcast.removePost(postUri);
      }
    }
    return result;
  }

  /// After an instance restore the community's removal record can lag:
  /// the reload waits it out before saying the post is restored.
  Future<void> reportInstanceRestore() async {
    final result = await reload(catchUpCommunityRecord: true);
    if (!showsReread()) {
      // The restore committed; the plain message stands in for the
      // re-read's warnings, which need the surface that started it.
      showMessage('Post restored', kind: SnackBarKind.success);
      return;
    }
    showMessage(
      result == null
          ? 'Post restored, but the view could not refresh.'
          : result is PostGetCommunityRemoved
          ? 'Restored, but it is still removed by the community.'
          : 'Post restored',
      kind: result == null
          ? SnackBarKind.error
          : result is PostGetCommunityRemoved
          ? SnackBarKind.info
          : SnackBarKind.success,
    );
  }

  Future<void> reportCommunityRestore({required bool alreadyApplied}) async {
    final result = await reload();
    final appliedKind = alreadyApplied
        ? SnackBarKind.info
        : SnackBarKind.success;
    final appliedMessage = alreadyApplied
        ? 'This post was already restored to the community.'
        : 'Post restored to the community.';
    if (!showsReread()) {
      // The restore committed; the plain message stands in for the
      // re-read's warnings, which need the surface that started it.
      showMessage(appliedMessage, kind: appliedKind);
      return;
    }
    showMessage(
      result == null
          ? 'Post restored, but the view could not refresh.'
          : result is PostGetModerated
          ? 'Restored to the community, but it is still removed by a '
                'Coves admin.'
          : result is! PostGetSuccess
          ? 'Post restored, but it is still unavailable.'
          : appliedMessage,
      kind: result == null
          ? SnackBarKind.error
          : result is PostGetSuccess
          ? appliedKind
          : SnackBarKind.info,
    );
  }

  ModerationSheetBuilder adminRestore() {
    final flow = AdminModerationFlow(apiService, authority: authority);
    return ({actingAuthority, awaitingAuthority = false}) =>
        ModerationActionSheet<ModerationFlowResult>(
          title: 'Restore post',
          confirmLabel: 'Restore',
          reasons: restoreReasons,
          failureMessage: "Couldn't restore this post. Try again.",
          authority: authority,
          actingAuthority: actingAuthority,
          awaitingAuthority: awaitingAuthority,
          onSubmit: (reason, privateNote) async {
            if (flow.retainedSubmission != null) {
              return (await flow.retry())!;
            }
            return flow.submitRestore(
              subjectUri: postUri,
              reason: reason,
              privateNote: privateNote,
            );
          },
          onResult: (outcome) async {
            final restoreOutcome = restoreOutcomeOf(outcome);
            if (restoreOutcome == RestoreOutcome.restored) {
              // Not awaited: the sheet closes on the mutation's answer
              // while the reload waits out the community record.
              unawaited(reportInstanceRestore());
              return const ModerationSheetDecision();
            }
            if (restoreOutcome != null) {
              unawaited(reload());
              showMessage(switch (restoreOutcome) {
                RestoreOutcome.restored => 'Post restored',
                RestoreOutcome.restoredButDeleted =>
                  'Restored, but the author deleted it, so it stays hidden.',
                RestoreOutcome.restoredButUnavailable =>
                  "Restored, but it can't be shown right now.",
                RestoreOutcome.notRemoved => 'This is no longer removed.',
              }, kind: SnackBarKind.info);
              return const ModerationSheetDecision();
            }
            return moderationFailureDecision(
              outcome,
              authority: authority,
              showMessage: showMessage,
              // A conflicting decision changed the removal: show the post
              // as it is now rather than asking to confirm a restore of a
              // stale view.
              resolveStateConflict: (_) {
                unawaited(reload());
                showMessage(
                  'This item changed. Showing the latest version.',
                  kind: SnackBarKind.info,
                );
                return true;
              },
              reloadSubject: (error) async {
                unawaited(reload());
                showMessage(
                  error.code == ModerationErrorCode.contentChanged
                      ? 'The author edited this post. Try restoring again.'
                      : error.message,
                );
              },
            );
          },
        );
  }

  ModerationSheetBuilder communityRestore() {
    final flow = CommunityModerationFlow(apiService, authority: authority);
    return ({actingAuthority, awaitingAuthority = false}) =>
        CommunityRestoreSheet(
          authority: authority,
          actingAuthority: actingAuthority,
          awaitingAuthority: awaitingAuthority,
          onSubmit: () async {
            if (flow.retainedSubmission != null) {
              return (await flow.retry())!;
            }
            return flow.submitPostRestore(postUri: postUri);
          },
          onResult: (outcome) async {
            if (outcome is CommunityFlowSucceeded) {
              // Not awaited: the sheet closes on the mutation's answer
              // while the reload is still out.
              unawaited(
                reportCommunityRestore(
                  alreadyApplied: outcome.result.alreadyApplied,
                ),
              );
              return const ModerationSheetDecision();
            }
            return communityFailureDecision(
              outcome,
              showMessage: showMessage,
              reloadPost: () async {
                await reload();
              },
            );
          },
        );
  }

  if (asAdmin && asCommunity) {
    final admin = adminRestore();
    final community = communityRestore();
    final defaultAuthority = defaultActingAuthority(
      apiService,
      viewerDid: viewerDid,
      communityDid: communityDid,
    );
    await showModerationSheet<void>(
      context,
      (_) => ActingAuthoritySheet(
        defaultAuthority: defaultAuthority,
        builder: (selected, control) => selected == ActingAuthority.admin
            ? admin(actingAuthority: control)
            : community(
                actingAuthority: control,
                awaitingAuthority: selected == null,
              ),
      ),
    );
    return;
  }
  final sheet = asAdmin ? adminRestore() : communityRestore();
  await showModerationSheet<void>(context, (_) => sheet());
}
