import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/moderation_constants.dart';
import '../../models/moderation.dart';
import '../../models/moderation_subject_state.dart';
import '../../models/post.dart';
import '../../models/post_get_result.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../providers/vote_provider.dart';
import '../../services/admin_moderation_flow.dart';
import '../../services/admin_tools_gate.dart';
import '../../services/api_exceptions.dart';
import '../../services/coves_api_service.dart';
import '../../services/moderation_errors.dart';
import '../../services/post_change_broadcast.dart';
import '../app_snack_bar.dart';
import 'acting_authority_sheet.dart';
import 'moderation_action_sheet.dart';
import 'moderation_failure_decision.dart';

/// The admin moderation tools a post menu can offer, in menu order.
enum PostAdminTool {
  markNsfw(
    ModerationCapability.label,
    'Mark NSFW',
    Icons.visibility_off_outlined,
  ),
  removeNsfwLabel(
    ModerationCapability.retractLabel,
    'Remove NSFW label',
    Icons.visibility_outlined,
  ),
  remove(ModerationCapability.remove, 'Remove post', Icons.delete_outline);

  const PostAdminTool(this.capability, this.label, this.icon);

  /// The server token in `viewer.moderation` that grants this tool.
  final ModerationCapability capability;

  /// The menu item's label.
  final String label;

  /// The menu item's leading icon.
  final IconData icon;

  /// Whether the menu item is drawn in red.
  bool get destructive => this == PostAdminTool.remove;
}

/// The tools a post menu offers, in menu order, for a post whose
/// [capabilities] were loaded under [sessionStamp].
List<PostAdminTool> allowedPostAdminTools({
  required Set<ModerationCapability> capabilities,
  required Object? sessionStamp,
  required ViewerAuthorityProvider authority,
}) => [
  for (final tool in PostAdminTool.values)
    if (adminToolAllowed(
      capability: tool.capability,
      capabilities: capabilities,
      loadedUnderSessionKey: sessionStamp,
      authority: authority,
    ))
      tool,
];

/// Message for a removal whose re-read failed.
const removalRefreshFailedMessage =
    'Post removed, but the view could not refresh.';

/// After a removal of [postUri] succeeded, re-reads the post so every
/// surface shows its tombstone in place, or the live post when the server
/// still returns it (to its author). A read that is neither, or that lands
/// after the session changed, takes the post off every surface instead; no
/// read is made once the session changed. Completes with false
/// only when the read failed, which also takes the post off.
Future<bool> withholdRemovedPost({
  required CovesApiService apiService,
  required PostChangeBroadcast broadcast,
  required String postUri,
  required bool Function() sessionChanged,
}) async {
  if (sessionChanged()) {
    broadcast.removePost(postUri);
    return true;
  }
  final PostGetResult latest;
  try {
    latest = await apiService.getPost(postUri);
  } on ApiException {
    broadcast.removePost(postUri);
    return false;
  }
  if (sessionChanged()) {
    broadcast.removePost(postUri);
    return true;
  }
  switch (latest) {
    case PostTombstone():
      broadcast.withholdPost(latest);
    // The author still gets the live post, with its removal notice.
    case PostGetSuccess(:final post):
      broadcast.replacePost(post);
    case PostGetNotFound() || PostGetBlocked():
      broadcast.removePost(postUri);
  }
  return true;
}

/// Opens [tool]'s sheet for [shownPost] and applies the answer on every
/// surface showing the post through [PostChangeBroadcast].
///
/// A removal leaves the post's tombstone in place on those surfaces (see
/// [withholdRemovedPost]). An NSFW change first
/// publishes the shown post with the mutation's moderation state and no
/// admin tools, then the server's own read of the post: capabilities come
/// only from the server. If that read fails, the first post stays.
Future<void> runPostAdminTool(
  BuildContext context, {
  required PostView shownPost,
  required PostAdminTool tool,
}) async {
  final sheet = preparePostAdminTool(context, shownPost: shownPost, tool: tool);
  await showModerationSheet<ModerationFlowResult>(context, (_) => sheet());
}

/// [tool]'s sheet for [shownPost], applying the answer as
/// [runPostAdminTool] describes; every sheet it builds shares one flow, so a
/// retry survives a rebuild.
ModerationSheetBuilder preparePostAdminTool(
  BuildContext context, {
  required PostView shownPost,
  required PostAdminTool tool,
}) {
  final apiService = context.read<CovesApiService>();
  final broadcast = context.read<PostChangeBroadcast>();
  final voteProvider = context.read<VoteProvider>();
  final authority = context.read<ViewerAuthorityProvider>();
  final sessionKey = authority.sessionKey;
  final messenger = ScaffoldMessenger.of(context);
  final subject = StrongRef(uri: shownPost.uri, cid: shownPost.cid);
  final flow = AdminModerationFlow(apiService, authority: authority);
  // Anything that lands after the session changed belongs to the
  // previous account and is neither shown nor applied.
  bool sessionChanged() => authority.sessionKey != sessionKey;
  void showMessage(String message, {SnackBarKind kind = SnackBarKind.error}) {
    if (messenger.mounted && !sessionChanged()) {
      messenger.showSnackBar(appSnackBar(message, kind: kind));
    }
  }

  /// Publishes the server's current post. A post the server no longer
  /// returns leaves every surface when [removeWhenUnavailable].
  Future<void> refreshPost({required bool removeWhenUnavailable}) async {
    final latest = await apiService.getPost(subject.uri);
    if (sessionChanged()) {
      return;
    }
    if (latest is PostGetSuccess) {
      voteProvider.applyServerVoteState(
        postUri: latest.post.uri,
        voteDirection: latest.post.viewer?.vote,
        voteUri: latest.post.viewer?.voteUri,
      );
      broadcast.replacePost(latest.post);
    } else if (removeWhenUnavailable) {
      broadcast.removePost(subject.uri);
    }
  }

  Future<void> publishModeration(ModerationView moderation) async {
    final viewer = shownPost.viewer;
    broadcast.replacePost(
      shownPost.copyWith(
        moderation: moderation,
        viewer: ViewerState(
          vote: viewer?.vote,
          voteUri: viewer?.voteUri,
          saved: viewer?.saved,
          saveVersion: viewer?.saveVersion,
          saveSession: viewer?.saveSession,
          savedUri: viewer?.savedUri,
          tags: viewer?.tags,
        ),
      ),
    );
    try {
      await refreshPost(removeWhenUnavailable: false);
    } on ApiException {
      // The published post keeps the right blur and offers no admin
      // tools until the next server read.
    }
  }

  /// Re-reads the removed post, then shows [message], or says the view
  /// could not refresh. Runs on after the sheet or card is gone.
  Future<void> reportRemoval(
    String message, {
    required SnackBarKind kind,
  }) async {
    final refreshed = await withholdRemovedPost(
      apiService: apiService,
      broadcast: broadcast,
      postUri: subject.uri,
      sessionChanged: sessionChanged,
    );
    showMessage(
      refreshed ? message : removalRefreshFailedMessage,
      kind: refreshed ? kind : SnackBarKind.error,
    );
  }

  Future<ModerationFlowResult> retryOr(
    Future<ModerationFlowResult> Function() submitFresh,
  ) async {
    if (flow.retainedSubmission != null) {
      return (await flow.retry())!;
    }
    return submitFresh();
  }

  Future<ModerationSheetDecision> onResult(ModerationFlowResult outcome) async {
    if (outcome is ModerationFlowSucceeded) {
      final applied =
          outcome.result.outcome == ModerationMutationOutcome.applied;
      switch (tool) {
        case PostAdminTool.remove:
          // Not awaited: the sheet closes on the mutation's answer while
          // the re-read is still out.
          unawaited(
            reportRemoval(
              applied ? 'Post removed' : 'Post was already removed',
              kind: applied ? SnackBarKind.success : SnackBarKind.info,
            ),
          );
        case PostAdminTool.markNsfw || PostAdminTool.removeNsfwLabel
            when outcome.result.state.moderation.state ==
                ModerationState.removed:
          // A label change can succeed on a removed post; the post shows
          // as its tombstone.
          unawaited(
            reportRemoval(
              'Someone else already removed this post.',
              kind: SnackBarKind.info,
            ),
          );
        case PostAdminTool.markNsfw || PostAdminTool.removeNsfwLabel:
          // Not awaited: the sheet closes on the mutation's answer while
          // the server's read of the post is still out.
          unawaited(publishModeration(outcome.result.state.moderation));
          showMessage(switch ((tool, applied)) {
            (PostAdminTool.markNsfw, true) => 'Post marked NSFW.',
            (PostAdminTool.markNsfw, false) =>
              'This post was already marked NSFW.',
            (_, true) => 'Post NSFW label retracted.',
            (_, false) => "This post's NSFW label was already retracted.",
          }, kind: applied ? SnackBarKind.success : SnackBarKind.info);
      }
      return const ModerationSheetDecision();
    }

    return moderationFailureDecision(
      outcome,
      authority: authority,
      showMessage: showMessage,
      resolveStateConflict: (failure) {
        if (failure.currentState?.moderation.state != ModerationState.removed) {
          return false;
        }
        unawaited(
          reportRemoval(
            'Someone else already removed this post.',
            kind: SnackBarKind.info,
          ),
        );
        return true;
      },
      reloadSubject: (error) async {
        try {
          await refreshPost(removeWhenUnavailable: true);
          showMessage(
            tool == PostAdminTool.removeNsfwLabel &&
                    error.code == ModerationErrorCode.decisionNotFound
                ? 'This post no longer has a server NSFW label.'
                : error.message,
          );
        } on ApiException {
          showMessage("Couldn't complete this action.");
        }
      },
    );
  }

  return ({actingAuthority, awaitingAuthority = false}) => switch (tool) {
    PostAdminTool.remove => ModerationActionSheet<ModerationFlowResult>(
      title: 'Remove post',
      confirmLabel: 'Remove',
      reasons: removalReasons,
      failureMessage: "Couldn't remove this post. Try again.",
      authority: authority,
      actingAuthority: actingAuthority,
      awaitingAuthority: awaitingAuthority,
      onSubmit: (reason, privateNote) => retryOr(
        () => flow.submitRemoval(
          subject: subject,
          reason: reason,
          privateNote: privateNote,
        ),
      ),
      onResult: onResult,
    ),
    PostAdminTool.markNsfw =>
      ModerationActionSheet<ModerationFlowResult>.optionalReason(
        title: 'Mark post NSFW',
        confirmLabel: 'Mark NSFW',
        reasons: labelReasons,
        failureMessage: "Couldn't mark this post NSFW. Try again.",
        authority: authority,
        actingAuthority: actingAuthority,
        awaitingAuthority: awaitingAuthority,
        onSubmit: (reason, privateNote) => retryOr(
          () => flow.submitLabel(
            subject: subject,
            reason: reason,
            privateNote: privateNote,
          ),
        ),
        onResult: onResult,
      ),
    PostAdminTool.removeNsfwLabel =>
      ModerationActionSheet<ModerationFlowResult>.optionalReason(
        title: 'Remove post NSFW label',
        confirmLabel: 'Remove NSFW label',
        reasons: labelReasons,
        failureMessage: "Couldn't remove the NSFW label. Try again.",
        authority: authority,
        actingAuthority: actingAuthority,
        awaitingAuthority: awaitingAuthority,
        onSubmit: (reason, privateNote) => retryOr(
          () => flow.submitLabelRetraction(
            subject: subject,
            reason: reason,
            privateNote: privateNote,
          ),
        ),
        onResult: onResult,
      ),
  };
}
