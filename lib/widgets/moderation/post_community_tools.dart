import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/post.dart';
import '../../models/post_get_result.dart';
import '../../providers/auth_provider.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../providers/vote_provider.dart';
import '../../services/acting_authority.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_moderation_flow.dart';
import '../../services/coves_api_service.dart';
import '../../services/post_change_broadcast.dart';
import '../app_snack_bar.dart';
import 'acting_authority_sheet.dart';
import 'community_ban_sheet.dart';
import 'community_failure_decision.dart';
import 'community_label_action.dart';
import 'community_removal_sheet.dart';
import 'edited_version_hold.dart';
import 'moderation_action_sheet.dart';
import 'post_admin_tools.dart';

/// Opens the community removal sheet for [shownPost] and applies the answer
/// on every surface showing the post through [PostChangeBroadcast].
///
/// A removal re-reads the post and leaves its tombstone in place on those
/// surfaces (see [withholdRemovedPost]); the message says when that re-read
/// failed.
Future<void> runCommunityPostRemoval(
  BuildContext context, {
  required PostView shownPost,
}) async {
  final sheet = prepareCommunityPostRemoval(context, shownPost: shownPost);
  await showModerationSheet<void>(context, (_) => sheet());
}

/// Opens one removal sheet for [shownPost] for a viewer who may remove it
/// as a Coves admin and as a community moderator. The Act-as control picks
/// the authority, Community by default when the viewer holds a role in the
/// post's community.
Future<void> runPostRemovalChoosingAuthority(
  BuildContext context, {
  required PostView shownPost,
}) async {
  final community = prepareCommunityPostRemoval(context, shownPost: shownPost);
  final admin = preparePostAdminTool(
    context,
    shownPost: shownPost,
    tool: PostAdminTool.remove,
  );
  final defaultAuthority = defaultActingAuthority(
    context.read<CovesApiService>(),
    viewerDid: context.read<AuthProvider>().did,
    communityDid: shownPost.community.did,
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
}

/// Opens the ban sheet for [shownPost]'s author in the post's community. A
/// lost community role re-reads the post on every surface showing it.
Future<void> runCommunityPostBan(
  BuildContext context, {
  required PostView shownPost,
}) {
  final authority = context.read<ViewerAuthorityProvider>();
  final sessionKey = authority.sessionKey;
  return runCommunityBan(
    context,
    communityDid: shownPost.community.did,
    accountDid: shownPost.author.did,
    accountLabel: '@${shownPost.author.handle}',
    reloadSubject: _postReloader(
      apiService: context.read<CovesApiService>(),
      broadcast: context.read<PostChangeBroadcast>(),
      voteProvider: context.read<VoteProvider>(),
      shownPost: shownPost,
      sessionChanged: () => authority.sessionKey != sessionKey,
    ),
  );
}

/// Publishes the server's current [shownPost]; a post the server no longer
/// returns leaves every surface. When the re-read fails, the shown post
/// stays without its community tools, which the server just refused.
Future<void> Function() _postReloader({
  required CovesApiService apiService,
  required PostChangeBroadcast broadcast,
  required VoteProvider voteProvider,
  required PostView shownPost,
  required bool Function() sessionChanged,
}) => () async {
  final postUri = shownPost.uri;
  try {
    final latest = await apiService.getPost(postUri);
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
    } else {
      broadcast.removePost(postUri);
    }
  } on ApiException {
    if (sessionChanged()) {
      return;
    }
    final viewer = shownPost.viewer;
    broadcast.replacePost(
      shownPost.copyWith(
        viewer: ViewerState(
          vote: viewer?.vote,
          voteUri: viewer?.voteUri,
          saved: viewer?.saved,
          saveVersion: viewer?.saveVersion,
          saveSession: viewer?.saveSession,
          savedUri: viewer?.savedUri,
          tags: viewer?.tags,
          moderation: viewer?.moderation ?? const {},
        ),
      ),
    );
  }
};

/// The community removal sheet for [shownPost]; every sheet it builds
/// shares one flow, so a retry survives a rebuild. [onRemoved] runs when the
/// removal succeeds, including one already applied. [onFailureReload] runs
/// after the post is re-read when a failure's recovery is to reload the
/// subject (a lost community role among them).
ModerationSheetBuilder prepareCommunityPostRemoval(
  BuildContext context, {
  required PostView shownPost,
  VoidCallback? onRemoved,
  Future<void> Function()? onFailureReload,
}) {
  final apiService = context.read<CovesApiService>();
  final broadcast = context.read<PostChangeBroadcast>();
  final voteProvider = context.read<VoteProvider>();
  final authority = context.read<ViewerAuthorityProvider>();
  final sessionKey = authority.sessionKey;
  final messenger = ScaffoldMessenger.of(context);
  final postUri = shownPost.uri;
  final flow = CommunityModerationFlow(apiService, authority: authority);
  // Anything that lands after the session changed belongs to the
  // previous account and is neither shown nor applied.
  bool sessionChanged() => authority.sessionKey != sessionKey;
  void showMessage(String message, {SnackBarKind kind = SnackBarKind.error}) {
    if (messenger.mounted && !sessionChanged()) {
      messenger.showSnackBar(appSnackBar(message, kind: kind));
    }
  }

  final reloadPost = _postReloader(
    apiService: apiService,
    broadcast: broadcast,
    voteProvider: voteProvider,
    shownPost: shownPost,
    sessionChanged: sessionChanged,
  );

  Future<void> reportRemoval({required bool alreadyApplied}) async {
    final refreshed = await withholdRemovedPost(
      apiService: apiService,
      broadcast: broadcast,
      postUri: postUri,
      sessionChanged: sessionChanged,
    );
    showMessage(
      !refreshed
          ? removalRefreshFailedMessage
          : alreadyApplied
          ? 'This post was already removed from the community.'
          : 'Post removed from the community.',
      kind: !refreshed
          ? SnackBarKind.error
          : alreadyApplied
          ? SnackBarKind.info
          : SnackBarKind.success,
    );
  }

  return ({actingAuthority, awaitingAuthority = false}) =>
      CommunityRemovalSheet(
        authority: authority,
        actingAuthority: actingAuthority,
        awaitingAuthority: awaitingAuthority,
        onSubmit: (code, message) async {
          if (flow.retainedSubmission != null) {
            return (await flow.retry())!;
          }
          return flow.submitPostRemoval(
            postUri: postUri,
            code: code,
            message: message,
          );
        },
        onResult: (outcome) async {
          if (outcome is CommunityFlowSucceeded) {
            onRemoved?.call();
            // Not awaited: the sheet closes on the mutation's answer while
            // the re-read of the post is still out.
            unawaited(
              reportRemoval(alreadyApplied: outcome.result.alreadyApplied),
            );
            return const ModerationSheetDecision();
          }
          return communityFailureDecision(
            outcome,
            showMessage: showMessage,
            reloadPost: () async {
              await reloadPost();
              await onFailureReload?.call();
            },
          );
        },
      );
}

/// Marks [shownPost] NSFW with the community's label in one tap, with no
/// sheet. A failure the tap cannot settle opens the label sheet showing it,
/// whose Retry re-sends the same request when the flow retained it.
/// [editedVersionHold] is the post's hold (see [EditedVersionHold]).
Future<void> runCommunityPostLabel(
  BuildContext context, {
  required PostView shownPost,
  required EditedVersionHold editedVersionHold,
}) => runCommunityLabelOneTap(
  context,
  _prepareCommunityPostLabel(
    context,
    shownPost: shownPost,
    retract: false,
    editedVersionHold: editedVersionHold,
  ),
);

/// Opens the community's retract sheet for [shownPost]'s NSFW label.
Future<void> runCommunityPostLabelRetraction(
  BuildContext context, {
  required PostView shownPost,
}) async {
  final action = _prepareCommunityPostLabel(
    context,
    shownPost: shownPost,
    retract: true,
  );
  await showModerationSheet<void>(context, (_) => action.sheet());
}

/// Opens one label sheet (or, with [retract], one retract sheet) for
/// [shownPost] for a viewer who may change its NSFW label as a Coves admin
/// and as a community moderator. The Act-as control picks the authority,
/// Community by default when the viewer holds a role in the post's
/// community. [editedVersionHold] is the post's hold (see
/// [EditedVersionHold]), which only a mark consults.
Future<void> runPostLabelChoosingAuthority(
  BuildContext context, {
  required PostView shownPost,
  required bool retract,
  required EditedVersionHold editedVersionHold,
}) => runLabelChoosingAuthority(
  context,
  community: _prepareCommunityPostLabel(
    context,
    shownPost: shownPost,
    retract: retract,
    editedVersionHold: editedVersionHold,
  ),
  admin: preparePostAdminTool(
    context,
    shownPost: shownPost,
    tool: retract ? PostAdminTool.removeNsfwLabel : PostAdminTool.markNsfw,
  ),
  communityDid: shownPost.community.did,
);

/// The community NSFW label change of [shownPost] (see
/// [prepareCommunityLabel]). A settled change re-reads the post and
/// publishes it on every surface showing it.
CommunityLabelAction _prepareCommunityPostLabel(
  BuildContext context, {
  required PostView shownPost,
  required bool retract,
  EditedVersionHold? editedVersionHold,
}) {
  final apiService = context.read<CovesApiService>();
  final broadcast = context.read<PostChangeBroadcast>();
  final voteProvider = context.read<VoteProvider>();
  final authority = context.read<ViewerAuthorityProvider>();
  final sessionKey = authority.sessionKey;
  final postUri = shownPost.uri;
  // Anything that lands after the session changed belongs to the
  // previous account and is not applied.
  bool sessionChanged() => authority.sessionKey != sessionKey;

  /// Publishes the server's current post; false when the read failed,
  /// which leaves the shown post in place.
  Future<bool> rereadPost() async {
    final PostGetResult latest;
    try {
      latest = await apiService.getPost(postUri);
    } on ApiException {
      return false;
    }
    if (sessionChanged()) {
      return true;
    }
    if (latest is PostGetSuccess) {
      voteProvider.applyServerVoteState(
        postUri: latest.post.uri,
        voteDirection: latest.post.viewer?.vote,
        voteUri: latest.post.viewer?.voteUri,
      );
      broadcast.replacePost(latest.post);
    } else {
      broadcast.removePost(postUri);
    }
    return true;
  }

  return prepareCommunityLabel(
    context,
    subject: postUri,
    cid: shownPost.cid,
    contentKind: CommunityContentKind.post,
    retract: retract,
    reread: rereadPost,
    reloadSubject: _postReloader(
      apiService: apiService,
      broadcast: broadcast,
      voteProvider: voteProvider,
      shownPost: shownPost,
      sessionChanged: sessionChanged,
    ),
    editedVersionHold: editedVersionHold,
  );
}
