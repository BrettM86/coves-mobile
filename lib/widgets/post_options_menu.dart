import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../constants/app_colors.dart';
import '../models/community_moderation.dart';
import '../models/moderation.dart';
import '../models/post.dart';
import '../providers/auth_provider.dart';
import '../providers/block_provider.dart';
import '../providers/community_subscription_provider.dart';
import '../providers/viewer_authority_provider.dart';
import '../services/admin_tools_gate.dart';
import '../services/coves_api_service.dart';
import '../services/post_change_broadcast.dart';
import '../utils/error_messages.dart';
import 'block_action_helpers.dart';
import 'moderation/edited_version_hold.dart';
import 'moderation/post_admin_tools.dart';
import 'moderation/post_community_tools.dart';
import 'moderation/post_restore.dart';
import 'report_dialog.dart';
import 'sign_in_dialog.dart';

/// The options menu for a post, shared by the feed card's ⋯ and the post
/// detail app bar's ⋮.
///
/// Entries are grouped, with a divider between groups: the community
/// subscription; blocks; reporting or deleting; then any admin or
/// community moderator tools. A post an admin may remove offers only the
/// admin removal.
///
/// Account, subscription, block and authority state is looked up only by
/// the open menu's entries, so a tree without those providers builds while
/// the menu is closed.
class PostOptionsMenu extends StatefulWidget {
  const PostOptionsMenu({
    required this.post,
    required this.sessionStamp,
    required this.anchorBuilder,
    this.onDeleted,
    super.key,
  });

  final FeedViewPost post;

  /// The session key [post] was loaded under; null denies admin tools.
  final Object? sessionStamp;

  /// Builds the button that toggles the menu through its controller.
  final Widget Function(BuildContext context, MenuController controller)
  anchorBuilder;

  /// Called once the server has accepted a delete, before the removal is
  /// broadcast to every surface showing the post.
  final VoidCallback? onDeleted;

  @override
  State<PostOptionsMenu> createState() => _PostOptionsMenuState();
}

class _PostOptionsMenuState extends State<PostOptionsMenu> {
  bool _isDeleting = false;

  /// The post version a community NSFW mark must re-read before sending.
  final _editedVersionHold = EditedVersionHold();

  PostView get _post => widget.post.post;

  /// The admin tools the menu offers on the post, read with [watch] while
  /// the menu is open so a change in authority redraws it.
  List<PostAdminTool> _adminTools(BuildContext context, {bool watch = false}) {
    final capabilities =
        _post.viewer?.moderation ?? const <ModerationCapability>{};
    // Authority is looked up only for a post that carries a moderation
    // token: most trees showing posts have no admin tools to gate.
    if (capabilities.isEmpty) {
      return const [];
    }
    return allowedPostAdminTools(
      capabilities: capabilities,
      sessionStamp: widget.sessionStamp,
      authority: watch
          ? context.watch<ViewerAuthorityProvider>()
          : context.read<ViewerAuthorityProvider>(),
    );
  }

  /// Whether the menu offers the community moderator removal on its own
  /// row, read with [watch] while the menu is open so a change in authority
  /// redraws it. A viewer who may also remove as an admin gets the admin
  /// row, whose sheet lets them act as either.
  bool _offersCommunityRemoval(BuildContext context, {bool watch = false}) =>
      _communityRemovalAllowed(context, watch: watch) &&
      !_adminTools(context, watch: watch).contains(PostAdminTool.remove);

  bool _communityRemovalAllowed(BuildContext context, {bool watch = false}) =>
      _communityToolAllowed(
        context,
        CommunityModerationCapability.remove,
        watch: watch,
      );

  /// Whether the menu offers restoring the post as a community moderator.
  /// An admin restore alone is not offered on a live post.
  bool _communityRestoreAllowed(BuildContext context, {bool watch = false}) =>
      _communityToolAllowed(
        context,
        CommunityModerationCapability.restore,
        watch: watch,
      );

  /// Whether the menu offers banning the post's author from its community.
  bool _communityBanAllowed(BuildContext context, {bool watch = false}) =>
      _communityToolAllowed(
        context,
        CommunityModerationCapability.banAuthor,
        watch: watch,
      );

  /// Whether the menu offers marking the post NSFW with the community's
  /// label on its own row. A viewer who may also mark it as an admin gets
  /// the admin row, whose sheet lets them act as either.
  bool _offersCommunityLabel(BuildContext context, {bool watch = false}) =>
      _communityToolAllowed(
        context,
        CommunityModerationCapability.label,
        watch: watch,
      ) &&
      !_adminTools(context, watch: watch).contains(PostAdminTool.markNsfw);

  /// Whether the menu offers retracting the community's NSFW label on its
  /// own row; as for [_offersCommunityLabel], an admin row takes its place.
  bool _offersCommunityLabelRetraction(
    BuildContext context, {
    bool watch = false,
  }) =>
      _communityToolAllowed(
        context,
        CommunityModerationCapability.retractLabel,
        watch: watch,
      ) &&
      !_adminTools(
        context,
        watch: watch,
      ).contains(PostAdminTool.removeNsfwLabel);

  /// Whether the community tool for [capability] is allowed on the post
  /// under the session it was loaded in.
  bool _communityToolAllowed(
    BuildContext context,
    CommunityModerationCapability capability, {
    required bool watch,
  }) {
    final capabilities =
        _post.viewer?.communityModeration ??
        const <CommunityModerationCapability>{};
    // As for admin tools: authority is looked up only for a post that
    // carries a community moderation token.
    if (capabilities.isEmpty) {
      return false;
    }
    return communityToolAllowed(
      capability: capability,
      capabilities: capabilities,
      loadedUnderSessionKey: widget.sessionStamp,
      authority: watch
          ? context.watch<ViewerAuthorityProvider>()
          : context.read<ViewerAuthorityProvider>(),
    );
  }

  Future<void> _toggleSubscription() async {
    if (!context.read<AuthProvider>().isAuthenticated) {
      await promptSignIn(
        context,
        message: 'You need to sign in to subscribe to communities.',
        declinedMessage: 'Sign in required to subscribe',
      );
      return;
    }

    try {
      await HapticFeedback.lightImpact();
    } on PlatformException {
      // Haptics not supported
    }

    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final subscriptionProvider = context.read<CommunitySubscriptionProvider>();
    final communityName = _post.community.name;

    try {
      final nowSubscribed = await subscriptionProvider.toggleSubscription(
        communityDid: _post.community.did,
      );

      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              nowSubscribed
                  ? 'Subscribed to !$communityName'
                  : 'Unsubscribed from !$communityName',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to toggle subscription: $e');
      }
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(ErrorMessage.subscription(e)),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _report() async {
    if (!context.read<AuthProvider>().isAuthenticated) {
      await promptSignIn(
        context,
        message: 'You need to sign in to report content.',
        declinedMessage: 'Sign in required to report content',
      );
      return;
    }

    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);

    final reported = await ReportDialog.show(
      context,
      targetUri: _post.uri,
      contentType: 'post',
    );

    if ((reported ?? false) && mounted) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Report submitted. Thank you for helping keep our '
            'community safe.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _delete() async {
    // Prevent multiple taps - set flag immediately before dialog
    if (_isDeleting) {
      return;
    }
    _isDeleting = true;

    if (!context.read<AuthProvider>().isAuthenticated) {
      _isDeleting = false;
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Post'),
        content: const Text(
          'Are you sure you want to delete this post? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) {
      _isDeleting = false;
      return;
    }

    try {
      await HapticFeedback.lightImpact();
    } on PlatformException catch (e) {
      if (kDebugMode) {
        debugPrint('Haptics not supported: $e');
      }
    }

    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);

    // Shared app-wide API client (owned by main.dart) — do not dispose
    final apiService = context.read<CovesApiService>();
    // Capture both before the request: the menu may leave the tree while
    // deletion is in flight, but every loaded owner still needs the event.
    final broadcast = context.read<PostChangeBroadcast>();
    final onDeleted = widget.onDeleted;
    final uri = _post.uri;

    var deleted = false;
    try {
      await apiService.deletePost(uri: uri);
      deleted = true;
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to delete post: $e');
      }
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(ErrorMessage.deletePost(e)),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _isDeleting = false;
    }

    // Outside the try so an error thrown by a listener is not reported
    // as a failed delete.
    if (deleted) {
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Post deleted'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }

      // Before the broadcast, so a surface leaving on delete does so before
      // the removal reaches it.
      onDeleted?.call();
      broadcast.removePost(uri);
    }
  }

  /// Whether the signed-in viewer wrote the post, watched by the open menu.
  bool _watchIsPostAuthor(BuildContext context) =>
      context.watch<AuthProvider>().did == _post.author.did;

  /// Runs [tool] if authority still allows it: an open menu may have been
  /// built before authority changed. A removal the viewer may also make as
  /// a community moderator asks which authority to act as.
  Future<void> _runAdminTool(PostAdminTool tool) async {
    if (!mounted || !_adminTools(context).contains(tool)) {
      return;
    }
    if (tool == PostAdminTool.remove && _communityRemovalAllowed(context)) {
      await runPostRemovalChoosingAuthority(context, shownPost: _post);
      return;
    }
    final communityLabelTool = switch (tool) {
      PostAdminTool.markNsfw => CommunityModerationCapability.label,
      PostAdminTool.removeNsfwLabel =>
        CommunityModerationCapability.retractLabel,
      PostAdminTool.remove => null,
    };
    if (communityLabelTool != null &&
        _communityToolAllowed(context, communityLabelTool, watch: false)) {
      await runPostLabelChoosingAuthority(
        context,
        shownPost: _post,
        retract: tool == PostAdminTool.removeNsfwLabel,
        editedVersionHold: _editedVersionHold,
      );
      return;
    }
    await runPostAdminTool(context, shownPost: _post, tool: tool);
  }

  /// Opens the community removal if it is still offered.
  Future<void> _runCommunityRemoval() async {
    if (mounted && _offersCommunityRemoval(context)) {
      await runCommunityPostRemoval(context, shownPost: _post);
    }
  }

  /// Marks the post NSFW with the community's label in one tap if that is
  /// still offered.
  Future<void> _runCommunityLabel() async {
    if (mounted && _offersCommunityLabel(context)) {
      await runCommunityPostLabel(
        context,
        shownPost: _post,
        editedVersionHold: _editedVersionHold,
      );
    }
  }

  /// Opens the community's retract sheet if it is still offered.
  Future<void> _runCommunityLabelRetraction() async {
    if (mounted && _offersCommunityLabelRetraction(context)) {
      await runCommunityPostLabelRetraction(context, shownPost: _post);
    }
  }

  /// Opens the ban sheet for the post's author if it is still offered.
  Future<void> _runCommunityBan() async {
    if (mounted && _communityBanAllowed(context)) {
      await runCommunityPostBan(context, shownPost: _post);
    }
  }

  /// Opens the restore if it is still offered; a viewer who may also
  /// restore as an admin chooses which authority to act as.
  Future<void> _runRestore() async {
    if (!mounted || !_communityRestoreAllowed(context)) {
      return;
    }
    final asAdmin = adminToolAllowed(
      capability: ModerationCapability.restore,
      capabilities: _post.viewer?.moderation ?? const <ModerationCapability>{},
      loadedUnderSessionKey: widget.sessionStamp,
      authority: context.read<ViewerAuthorityProvider>(),
    );
    await runPostRestore(
      context,
      postUri: _post.uri,
      asAdmin: asAdmin,
      asCommunity: true,
      communityDid: _post.community.did,
    );
  }

  @override
  Widget build(BuildContext context) {
    final communityDid = _post.community.did;
    final communityName = _post.community.name;
    final authorDid = _post.author.did;
    final authorHandle = _post.author.handle;

    return MenuAnchor(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(
          AppColors.backgroundSecondary,
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      menuChildren: [
        Consumer<CommunitySubscriptionProvider>(
          builder: (context, subscriptionProvider, _) {
            final isSubscribed = subscriptionProvider.isSubscribed(
              communityDid,
            );
            final isPending = subscriptionProvider.isPending(communityDid);
            return MenuItemButton(
              onPressed: isPending ? null : _toggleSubscription,
              leadingIcon: isPending
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      isSubscribed
                          ? Icons.remove_circle_outline
                          : Icons.add_circle_outline,
                      size: 20,
                    ),
              trailingIcon: isSubscribed && !isPending
                  ? const Icon(Icons.check, color: AppColors.primary, size: 20)
                  : null,
              child: Text(
                isPending
                    ? (isSubscribed ? 'Unsubscribing...' : 'Subscribing...')
                    : (isSubscribed
                          ? 'Unsubscribe from !$communityName'
                          : 'Subscribe to !$communityName'),
              ),
            );
          },
        ),
        const Divider(),
        // Block user option (except own posts)
        Consumer<BlockProvider>(
          builder: (context, blockProvider, _) {
            if (_watchIsPostAuthor(context)) {
              return const SizedBox.shrink();
            }
            final isBlocked = blockProvider.isUserBlocked(authorDid);
            return buildBlockMenuItem(
              isBlocked: isBlocked,
              isPending: blockProvider.isUserBlockPending(authorDid),
              label: isBlocked
                  ? 'Unblock @$authorHandle'
                  : 'Block @$authorHandle',
              onPressed: () => handleBlockUser(
                context: this.context,
                authorDid: authorDid,
                authorHandle: authorHandle,
              ),
            );
          },
        ),
        Consumer<BlockProvider>(
          builder: (context, blockProvider, _) {
            final isBlocked = blockProvider.isCommunityBlocked(communityDid);
            return buildBlockMenuItem(
              isBlocked: isBlocked,
              isPending: blockProvider.isCommunityBlockPending(communityDid),
              label: isBlocked
                  ? 'Unblock !$communityName'
                  : 'Block !$communityName',
              onPressed: () => handleBlockCommunity(
                context: this.context,
                communityDid: communityDid,
                communityName: communityName,
              ),
            );
          },
        ),
        const Divider(),
        // Delete for the post's author, Report for everyone else
        Builder(
          builder: (context) => _watchIsPostAuthor(context)
              ? MenuItemButton(
                  onPressed: _delete,
                  leadingIcon: const Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: Colors.red,
                  ),
                  child: const Text(
                    'Delete post',
                    style: TextStyle(color: Colors.red),
                  ),
                )
              : MenuItemButton(
                  onPressed: _report,
                  leadingIcon: const Icon(Icons.flag_outlined, size: 20),
                  child: const Text('Report post'),
                ),
        ),
        Builder(
          builder: (context) {
            final adminTools = _adminTools(context, watch: true);
            final communityRemoval = _offersCommunityRemoval(
              context,
              watch: true,
            );
            final communityLabel = _offersCommunityLabel(context, watch: true);
            final communityLabelRetraction = _offersCommunityLabelRetraction(
              context,
              watch: true,
            );
            final restore = _communityRestoreAllowed(context, watch: true);
            // Nobody is offered a ban of their own account.
            final ban =
                _communityBanAllowed(context, watch: true) &&
                !_watchIsPostAuthor(context);
            if (adminTools.isEmpty &&
                !communityLabel &&
                !communityLabelRetraction &&
                !communityRemoval &&
                !restore &&
                !ban) {
              return const SizedBox.shrink();
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Divider(),
                for (final tool in adminTools)
                  MenuItemButton(
                    onPressed: () => _runAdminTool(tool),
                    leadingIcon: Icon(
                      tool.icon,
                      size: 20,
                      color: tool.destructive ? Colors.red : null,
                    ),
                    child: Text(
                      tool.label,
                      style: tool.destructive
                          ? const TextStyle(color: Colors.red)
                          : null,
                    ),
                  ),
                if (communityLabel)
                  MenuItemButton(
                    onPressed: _runCommunityLabel,
                    leadingIcon: Icon(PostAdminTool.markNsfw.icon, size: 20),
                    child: Text(PostAdminTool.markNsfw.label),
                  ),
                if (communityLabelRetraction)
                  MenuItemButton(
                    onPressed: _runCommunityLabelRetraction,
                    leadingIcon: Icon(
                      PostAdminTool.removeNsfwLabel.icon,
                      size: 20,
                    ),
                    child: Text(PostAdminTool.removeNsfwLabel.label),
                  ),
                if (communityRemoval)
                  MenuItemButton(
                    onPressed: _runCommunityRemoval,
                    leadingIcon: const Icon(
                      Icons.delete_outline,
                      size: 20,
                      color: Colors.red,
                    ),
                    child: const Text(
                      'Remove',
                      style: TextStyle(color: Colors.red),
                    ),
                  ),
                if (restore)
                  MenuItemButton(
                    onPressed: _runRestore,
                    leadingIcon: const Icon(Icons.restore, size: 20),
                    child: const Text('Restore post'),
                  ),
                if (ban)
                  MenuItemButton(
                    onPressed: _runCommunityBan,
                    leadingIcon: const Icon(
                      Icons.block,
                      size: 20,
                      color: Colors.red,
                    ),
                    child: const Text(
                      'Ban from community',
                      style: TextStyle(color: Colors.red),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
      builder: (context, controller, _) =>
          widget.anchorBuilder(context, controller),
    );
  }
}
