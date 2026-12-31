import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../constants/moderation_constants.dart';
import '../models/comment.dart';
import '../models/community_moderation.dart';
import '../models/moderation.dart';
import '../models/moderation_action.dart';
import '../models/moderation_subject_state.dart';
import '../models/post.dart';
import '../providers/auth_provider.dart';
import '../providers/block_provider.dart';
import '../providers/comments_provider.dart';
import '../providers/saves_provider.dart';
import '../providers/viewer_authority_provider.dart';
import '../providers/vote_provider.dart';
import '../services/acting_authority.dart';
import '../services/admin_moderation_flow.dart';
import '../services/admin_tools_gate.dart';
import '../services/api_exceptions.dart';
import '../services/community_moderation_flow.dart';
import '../services/community_record_catch_up.dart';
import '../services/coves_api_service.dart';
import '../services/moderation_errors.dart';
import '../theme/coves_palette.dart';
import '../utils/clipboard.dart';
import '../utils/date_time_utils.dart';
import '../utils/error_messages.dart';
import '../utils/image_layout.dart';
import '../utils/post_web_link.dart';
import '../utils/removal_copy.dart';
import '../utils/share_link.dart';
import '../utils/web_link_builder.dart';
import 'animated_vote_count.dart';
import 'app_confirm_dialog.dart';
import 'app_menu_item.dart';
import 'app_snack_bar.dart';
import 'app_touch_target.dart';
import 'block_action_helpers.dart';
import 'bot_badge.dart';
import 'card_action_layout.dart';
import 'comment_text_sheet.dart';
import 'icons/animated_heart_icon.dart';
import 'icons/downvote_icon.dart';
import 'icons/lucide_icon_painter.dart';
import 'icons/lucide_paths.dart';
import 'icons/share_icon.dart';
import 'image_viewer.dart';
import 'label_attribution.dart';
import 'media/media_aspect.dart';
import 'media/media_surface.dart';
import 'media/native_image_embed.dart';
import 'moderation/acting_authority_sheet.dart';
import 'moderation/community_ban_sheet.dart';
import 'moderation/community_failure_decision.dart';
import 'moderation/community_label_action.dart';
import 'moderation/community_removal_sheet.dart';
import 'moderation/community_restore_sheet.dart';
import 'moderation/edited_version_hold.dart';
import 'moderation/moderation_action_sheet.dart';
import 'moderation/moderation_failure_decision.dart';
import 'op_badge.dart';
import 'report_dialog.dart';
import 'rich_text_renderer.dart';
import 'save_button.dart';
import 'sensitive_content.dart';
import 'separated_selection_area.dart';
import 'share_button.dart';
import 'sign_in_dialog.dart';
import 'squish_on_press.dart';
import 'tappable_author.dart';
import 'user_avatar.dart';

/// Comment card widget for displaying individual comments
///
/// Displays a comment with:
/// - Author information (avatar, handle, timestamp)
/// - Comment content (supports facets for links/mentions)
/// - Upvote and downvote controls with optimistic updates via VoteProvider
/// - Visual threading indicator based on nesting depth
/// - Tap-to-reply functionality via [onTap] callback
/// - Long-press to collapse thread via [onLongPress] callback
/// - Three-dots menu with delete option (for comment author only)
///
/// ## Deleted Comments
///
/// When [CommentView.isTombstoned] is true, the card displays the
/// placeholder copy from [RemovalCopy.forComment], which names who deleted
/// or removed the comment. The vote controls, actions and [onTap] are
/// dropped, and author information is hidden to preserve privacy.
///
/// The [currentTime] parameter allows passing the current time for
/// time-ago calculations, enabling periodic updates and testing.
///
/// When [isCollapsed] is true, displays a badge showing [collapsedCount]
/// hidden replies on the threading indicator bar.
class CommentCard extends StatefulWidget {
  const CommentCard({
    required this.comment,
    required this.sessionStamp,
    this.depth = 0,
    this.currentTime,
    this.onTap,
    this.onLongPress,
    this.isCollapsed = false,
    this.collapsedCount = 0,
    this.onDelete,
    this.onEdit,
    this.isHighlighted = false,
    this.parentPost,
    this.reloadAfterModeration,
    this.votingEnabled = true,
    this.showThreadLine = true,
    super.key,
  }) : assert(
         sessionStamp == null || reloadAfterModeration != null,
         'A surface that offers admin tools must reload after moderation.',
       );

  final CommentView comment;

  /// The session key [comment] was loaded under, from the surface that
  /// loaded it; null for a surface that offers no admin tools, which the
  /// gate denies.
  final Object? sessionStamp;

  /// Reloads what the surface shows when a moderation action finds the
  /// comment changed or gone on the server, completing with whether the
  /// reload landed. Supplied by every surface that passes a [sessionStamp];
  /// the removal itself is recorded on the [CommentsProvider] above the
  /// card.
  final Future<bool> Function()? reloadAfterModeration;

  /// The post this comment belongs to, when the surface showing the comment
  /// has it loaded. Supplies the community and post author a comment
  /// permalink needs.
  final PostView? parentPost;
  final int depth;
  final DateTime? currentTime;

  /// Callback when the comment is tapped (for reply functionality)
  final VoidCallback? onTap;

  /// Callback when the comment is long-pressed (for collapse functionality)
  final VoidCallback? onLongPress;

  /// Whether this comment's thread is currently collapsed
  final bool isCollapsed;

  /// Number of replies hidden when collapsed
  final int collapsedCount;

  /// Callback when the comment is deleted
  final Future<void> Function(String commentUri)? onDelete;

  /// Callback when the signed-in author picks "Edit comment"
  final void Function(CommentView comment)? onEdit;

  /// Tints the card so a comment the user navigated to directly (e.g. from
  /// their profile) stands out from its siblings.
  final bool isHighlighted;

  /// Whether the vote buttons act. False shows them disabled, for a comment
  /// whose vote state [VoteProvider] may not hold for the signed-in account.
  final bool votingEnabled;

  /// Whether the card paints its thread (depth) line. False for a flat
  /// list outside a thread (the profile Comments and Likes tabs), where
  /// the card instead lines up with a post card's 16px inset.
  final bool showThreadLine;

  @override
  State<CommentCard> createState() => _CommentCardState();
}

class _CommentCardState extends State<CommentCard> {
  bool _isDeleting = false;

  // Preserve galleries and selection when reduced motion removes AnimatedSize.
  final GlobalKey _contentKey = GlobalKey();

  /// The options button, which the share popover anchors on.
  final GlobalKey _menuTriggerKey = GlobalKey();

  /// The comment version a community NSFW mark must re-read before sending.
  final _editedVersionHold = EditedVersionHold();

  /// The uri whose sensitive content the reader chose to reveal, if any.
  ///
  /// Held against the uri rather than as a bare flag because this State can
  /// be reused for another comment, which must start concealed.
  String? _revealedUri;

  /// [CommentCard.comment] with the moderation an admin label change from
  /// this card applied, until the surface passes a new comment. Keeps the
  /// card right where the comment is a snapshot outside the
  /// [CommentsProvider] tree and the reload after the change failed.
  CommentView? _labelledComment;

  CommentView get comment => _labelledComment ?? widget.comment;
  int get depth => widget.depth;
  DateTime? get currentTime => widget.currentTime;
  VoidCallback? get onTap => widget.onTap;
  bool get _hasReply =>
      widget.showThreadLine && !comment.isTombstoned && onTap != null;
  bool get _pairedMenu => _hasReply || !widget.showThreadLine;
  bool get _hasActionTrio =>
      !widget.showThreadLine &&
      widget.parentPost != null &&
      context.read<SavesProvider?>() != null;
  VoidCallback? get onLongPress => widget.onLongPress;
  bool get isCollapsed => widget.isCollapsed;
  int get collapsedCount => widget.collapsedCount;
  Future<void> Function(String commentUri)? get onDelete => widget.onDelete;

  @override
  void didUpdateWidget(CommentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.comment, widget.comment)) {
      _labelledComment = null;
    }
    if (oldWidget.comment.uri != widget.comment.uri) {
      _revealedUri = null;
    }
    _forgetRevealUnlessSensitive();
  }

  /// Drops the reveal once the shown comment is no longer sensitive, so it
  /// renders concealed again if it becomes sensitive later.
  void _forgetRevealUnlessSensitive() {
    if (!comment.isSensitive) {
      _revealedUri = null;
    }
  }

  /// Whether [author] is also the author of [CommentCard.parentPost].
  bool _isOriginalPoster(AuthorView author) {
    final postAuthorDid = widget.parentPost?.author.did;
    return postAuthorDid != null &&
        postAuthorDid.isNotEmpty &&
        author.did == postAuthorDid;
  }

  /// Whether the comment's body and images are hidden behind the reveal
  /// controls.
  bool get _concealed => comment.isSensitive && _revealedUri != comment.uri;

  void _toggleReveal() {
    final uri = comment.uri;
    setState(() => _revealedUri = _revealedUri == uri ? null : uri);
  }

  @override
  Widget build(BuildContext context) {
    // Placeholders carry no real author (null, or `handle.invalid`).
    // Capture locally so Dart can promote it to non-null below.
    final author = comment.author;
    // A placeholder has nothing to reply to, so its taps are ignored; this
    // guard covers every screen that passes onTap.
    final onTap = comment.isTombstoned ? null : this.onTap;
    // Comments only ever carry a plain images embed
    final images = imageLayout(
      comment.parsedEmbed is ImagesPostEmbed ? comment.parsedEmbed : null,
      comment.content,
      comment.contentFacets,
    );
    final concealed = _concealed;

    // All comments get at least 1 threading line (depth + 1)
    final threadingLineCount = depth + 1;
    // Calculate left padding: (6px per line) + 14px base padding. Without
    // threading lines the card lines up with a post card's 16px inset.
    final leftPadding = widget.showThreadLine
        ? (threadingLineCount * 6.0) + 14.0
        : AppSpacing.contentInset;
    // Border should start after the threading lines (add 2px to clear
    // the stroke width)
    final borderLeftOffset = widget.showThreadLine
        ? (threadingLineCount * 6.0) + 2.0
        : 0.0;

    return Semantics(
      // A placeholder ignores taps, so it is not announced as a button.
      button: !comment.isTombstoned,
      hint: onLongPress != null
          ? (isCollapsed
                ? 'Double tap and hold to expand thread'
                : 'Double tap and hold to collapse thread')
          : null,
      child: GestureDetector(
        onLongPress: onLongPress != null
            ? () async {
                try {
                  await HapticFeedback.mediumImpact();
                } on PlatformException catch (e) {
                  if (kDebugMode) {
                    debugPrint('Haptics not supported: $e');
                  }
                }
                onLongPress!();
              }
            : null,
        child: InkWell(
          onTap: onTap != null
              ? () {
                  // Not awaited: the reply (or sign-in prompt) must not wait
                  // on a platform round trip for non-essential haptics.
                  HapticFeedback.mediumImpact().ignore();
                  onTap();
                }
              : null,
          child: Container(
            decoration: BoxDecoration(
              // Opaque, so ink painted on the Material behind the card stays
              // hidden; a see-through tint showed tap ink as a box.
              color: widget.isHighlighted
                  ? context.palette.highlightSurface
                  : context.palette.canvas,
            ),
            child: Stack(
              children: [
                // Threading indicators - vertical lines showing
                // nesting ancestry
                if (widget.showThreadLine)
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _CommentDepthPainter(
                        depth: threadingLineCount,
                        colors: context.palette.threadingColors,
                      ),
                    ),
                  ),
                // Bottom border
                // (starts after threading lines, not overlapping them)
                Positioned(
                  left: borderLeftOffset,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    height: 0.5,
                    color: context.palette.hairline,
                  ),
                ),
                // Comment content with depth-based left padding
                // Animate height changes when collapsing/expanding
                _resizeContent(
                  CardActionLayout(
                    key: _contentKey,
                    pairedMenu: _pairedMenu,
                    actions: isCollapsed || comment.isTombstoned
                        ? null
                        : ContentOnlySelectionExclusion(
                            child: _buildActionButtons(context),
                          ),
                    padding: EdgeInsets.fromLTRB(
                      leftPadding,
                      AppSpacing.cardVertical,
                      AppSpacing.contentInset,
                      isCollapsed || comment.isTombstoned
                          ? AppSpacing.cardVertical
                          : 6,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Author info row
                        ContentOnlySelectionExclusion(
                          child: Row(
                            children: [
                              // Author avatar and handle (or placeholder for
                              // deleted). The author == null arm is already
                              // covered by isTombstoned; spelling it out lets
                              // Dart promote author to non-null below.
                              // The author cluster takes the slack the Spacer
                              // used to hold, so the timestamp still sits hard
                              // right while the handle now has a bounded width
                              // to ellipsize into. atProto encourages domain
                              // handles, and an unbounded one overflowed this
                              // row on an ordinary phone.
                              if (author == null || comment.isTombstoned)
                                // Show deletion reason as placeholder
                                Expanded(
                                  child: Text(
                                    RemovalCopy.forComment(
                                      deletionReason: comment.deletionReason,
                                      moderation: comment.moderation,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: context.palette.textMeta,
                                      fontSize: 13,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                )
                              else
                                // Show tappable author for active comments
                                Expanded(
                                  child: TappableAuthor(
                                    authorDid: author.did,
                                    // A flat card's avatar sits on the
                                    // content edge, like a post card's.
                                    padding: widget.showThreadLine
                                        ? const EdgeInsets.symmetric(
                                            horizontal: 4,
                                            vertical: 2,
                                          )
                                        : const EdgeInsets.symmetric(
                                            vertical: 2,
                                          ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        // Author avatar
                                        _buildAuthorAvatar(author),
                                        const SizedBox(width: 8),
                                        // The handle yields, never the avatar
                                        // or the timestamp - see the note
                                        // above.
                                        Flexible(
                                          child: Text(
                                            '@${author.handle}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: isCollapsed
                                                  ? context
                                                        .palette
                                                        .textSecondary
                                                  : context.palette.textPrimary,
                                              fontSize: 13,
                                              fontWeight: isCollapsed
                                                  ? FontWeight.w500
                                                  : FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (author.aggregator)
                                          const BotBadge(size: 13),
                                        if (_isOriginalPoster(author))
                                          const OpBadge(),
                                      ],
                                    ),
                                  ),
                                ),
                              // Keeps an ellipsized handle from butting
                              // up against the timestamp. Invisible at
                              // widths where the row was already clean.
                              const SizedBox(width: 8),
                              if (widget.showThreadLine &&
                                  !comment.isTombstoned)
                                CommentSaveIndicator(comment),
                              // Show collapsed count OR time ago
                              if (isCollapsed && collapsedCount > 0)
                                _buildCollapsedBadge()
                              else
                                Text(
                                  DateTimeUtils.formatTimeAgo(
                                    comment.createdAt,
                                    currentTime: currentTime,
                                  ),
                                  style: TextStyle(
                                    color: context.palette.textMeta,
                                    fontSize: 12,
                                  ),
                                ),
                              if (comment.isTombstoned) _buildPlaceholderMenu(),
                            ],
                          ),
                        ),

                        // Only show content and actions when expanded (skip
                        // for deleted)
                        if (!isCollapsed && !comment.isTombstoned) ...[
                          const SizedBox(height: 8),

                          // Reveal control for a sensitive comment, above
                          // the body and images it hides. Concealed images
                          // get no blurred stand-in: the banner is the one
                          // reveal control a screen reader meets.
                          if (comment.isSensitive) ...[
                            ContentOnlySelectionExclusion(
                              child: SensitiveContentBanner(
                                concealed: concealed,
                                onToggle: _toggleReveal,
                              ),
                            ),
                            ContentOnlySelectionExclusion(
                              child: LabelAttributionLines(
                                subject: StrongRef(
                                  uri: comment.uri,
                                  cid: comment.cid,
                                ),
                                authorDid: comment.author?.did,
                                selfLabels: parseSelfLabels(
                                  comment.record?.labels,
                                ),
                                contentLabels:
                                    comment.moderation?.contentLabels ??
                                    const [],
                                community: widget.parentPost?.community,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],

                          // Comment content
                          if (!concealed && comment.content.isNotEmpty) ...[
                            _buildCommentContent(comment, images),
                            SizedBox(
                              height: !concealed && images.gallery.isNotEmpty
                                  ? 8
                                  : 2,
                            ),
                          ],

                          // Unplaced images, always after the body; the
                          // lightbox pages unspoilered placed images first
                          if (!concealed && images.gallery.isNotEmpty) ...[
                            ContentOnlySelectionExclusion(
                              child: NativeImageGallery(
                                images: images.gallery,
                                keyPrefix: 'comment',
                                bounds: images.gallery.length == 1
                                    ? kFeedSingleRatioBounds
                                    : kFeedRatioBounds,
                                fill: kFeedMediaFill,
                                source: MediaImageSource.thumb,
                                onOpen: (index) => ImageViewer.open(
                                  context,
                                  images.lightboxImages(images.openPlaced),
                                  post: widget.parentPost,
                                  initialIndex:
                                      images.openPlaced.length + index,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Builds the author avatar widget
  Widget _buildAuthorAvatar(AuthorView author) {
    return UserAvatar(
      name: author.displayName ?? author.handle,
      did: author.did,
      avatarUrl: author.avatar,
      size: 24,
    );
  }

  Widget _resizeContent(Widget child) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return AnimatedSize(
      duration: AppMotion.expand,
      curve: Curves.easeInOutCubic,
      alignment: Alignment.topCenter,
      child: child,
    );
  }

  /// Builds the compact collapsed badge showing "+X"
  Widget _buildCollapsedBadge() {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: palette.recessed,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '+$collapsedCount',
        style: TextStyle(
          color: palette.textSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  /// Builds the comment content with support for facets
  Widget _buildCommentContent(CommentView comment, ImageLayout images) {
    return RichTextRenderer(
      text: comment.content,
      facets: comment.contentFacets,
      images: images,
      imagePost: widget.parentPost,
      style: TextStyle(
        color: context.palette.textPrimary,
        fontSize: 14,
        height: 1.4,
      ),
    );
  }

  /// Handles menu action selection (block, report or delete).
  ///
  /// Signed-out viewers are offered block and report, which ask them to sign
  /// in instead.
  Future<void> _handleMenuAction(BuildContext context, String action) async {
    if (action == 'blockUser') {
      // Deleted comments have no author to block.
      final author = comment.author;
      if (author == null) {
        return;
      }
      await handleBlockUser(
        context: context,
        authorDid: author.did,
        authorHandle: author.handle,
      );
    } else if (action == 'report') {
      if (!context.read<AuthProvider>().isAuthenticated) {
        await promptSignIn(
          context,
          message: 'You need to sign in to report content.',
          declinedMessage: 'Sign in required to report content',
        );
        return;
      }
      if (!context.mounted) {
        return;
      }
      final messenger = ScaffoldMessenger.of(context);

      // Show report dialog
      final reported = await ReportDialog.show(
        context,
        targetUri: comment.uri,
        contentType: 'comment',
      );

      if ((reported ?? false) && context.mounted) {
        messenger.showSnackBar(
          appSnackBar(
            'Report submitted. Thank you for helping keep our '
            'community safe.',
            kind: SnackBarKind.success,
          ),
        );
      }
    } else if (action == 'delete') {
      // Prevent multiple taps - set flag immediately before dialog
      if (_isDeleting) {
        return;
      }
      setState(() => _isDeleting = true);

      // Only proceed if onDelete callback is available
      if (onDelete == null) {
        if (kDebugMode) {
          debugPrint('Delete action triggered but onDelete callback is null');
        }
        setState(() => _isDeleting = false);
        return;
      }

      // Show confirmation dialog
      final confirmed = await AppConfirmDialog.show(
        context: context,
        title: 'Delete Comment',
        message:
            'Are you sure you want to delete this comment? This '
            'cannot be undone.',
        confirmLabel: 'Delete',
        destructive: true,
      );

      if (confirmed != true || !context.mounted) {
        if (mounted) {
          setState(() => _isDeleting = false);
        }
        return;
      }

      try {
        await HapticFeedback.lightImpact();
      } on PlatformException catch (e) {
        if (kDebugMode) {
          debugPrint('Haptics not supported: $e');
        }
      }

      if (!context.mounted) {
        return;
      }
      final messenger = ScaffoldMessenger.of(context);

      try {
        await onDelete!(comment.uri);

        if (context.mounted) {
          messenger.showSnackBar(
            appSnackBar('Comment deleted', kind: SnackBarKind.success),
          );
        }
      } on Exception catch (e) {
        if (kDebugMode) {
          debugPrint('Failed to delete comment: $e');
        }
        if (context.mounted) {
          messenger.showSnackBar(
            appSnackBar(
              ErrorMessage.deleteComment(e),
              kind: SnackBarKind.error,
            ),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _isDeleting = false);
        }
      }
    }
  }

  /// The moderation entries of the comment menu: block and report for another
  /// user's comment, edit (when [CommentCard.onEdit] is set) and delete for
  /// the viewer's own, the admin NSFW label tools [allowedAdminTools] holds
  /// on either, one remove on either when [allowedAdminTools] holds remove or
  /// [communityRemove] says the community tool is allowed, and a community
  /// ban of another user's comment's author when [communityBan] says so.
  ///
  /// A signed-out viewer gets block and report, which ask them to sign in.
  ///
  /// Empty for a tombstoned comment. A deleted or removed comment's
  /// placeholder carries only `{did, handle: "handle.invalid"}` as its
  /// author, and the action row is already hidden for it by the same
  /// [CommentView.isTombstoned] gate, so there is nothing to block, report,
  /// or delete.
  List<Widget> _buildModerationMenuItems(
    BuildContext context,
    AuthProvider authProvider,
    BlockProvider blockProvider, {
    required bool hasPrecedingActions,
    required Set<ModerationCapability> allowedAdminTools,
    required bool communityRemove,
    required bool communityBan,
    required bool communityLabel,
    required bool communityRetractLabel,
  }) {
    final author = comment.author;
    if (comment.isTombstoned || author == null) {
      return const [];
    }

    // A viewer who may remove with both authorities gets the admin row,
    // whose sheet lets them act as either.
    final adminRemove = allowedAdminTools.contains(ModerationCapability.remove);
    final showRemove = adminRemove || communityRemove;
    final removeItem = AppMenuItem(
      onPressed: () => _runModeration(
        context,
        admin: adminRemove ? _prepareAdminRemoval(context) : null,
        community: communityRemove ? _prepareCommunityRemoval(context) : null,
      ),
      leadingIcon: const Icon(Icons.delete_outline),
      label: adminRemove ? 'Remove comment' : 'Remove',
      destructive: true,
    );
    // As with remove, a viewer who may change the label with both
    // authorities gets one row, whose sheet lets them act as either.
    final adminLabel = allowedAdminTools.contains(ModerationCapability.label);
    final adminRetractLabel = allowedAdminTools.contains(
      ModerationCapability.retractLabel,
    );
    final labelItems = [
      if (adminLabel || communityLabel)
        MenuItemButton(
          onPressed: () => _runNsfwLabelChange(
            context,
            markNsfw: true,
            admin: adminLabel,
            community: communityLabel,
          ),
          leadingIcon: const Icon(Icons.visibility_off_outlined, size: 20),
          child: const Text('Mark NSFW'),
        ),
      if (adminRetractLabel || communityRetractLabel)
        MenuItemButton(
          onPressed: () => _runNsfwLabelChange(
            context,
            markNsfw: false,
            admin: adminRetractLabel,
            community: communityRetractLabel,
          ),
          leadingIcon: const Icon(Icons.visibility_outlined, size: 20),
          child: const Text('Remove NSFW label'),
        ),
    ];
    final authorDid = author.did;
    final authorHandle = author.handle;
    final isSignedIn = authProvider.isAuthenticated;
    if (isSignedIn && authProvider.did == authorDid) {
      final onEdit = widget.onEdit;
      return [
        ...labelItems,
        if (onEdit != null)
          MenuItemButton(
            onPressed: () => onEdit(comment),
            leadingIcon: const LucideGlyph(LucidePaths.pencil, size: 20),
            child: const Text('Edit comment'),
          ),
        if ((showRemove || onDelete != null) &&
            (hasPrecedingActions || labelItems.isNotEmpty || onEdit != null))
          const Divider(),
        if (showRemove) removeItem,
        if (onDelete != null)
          AppMenuItem(
            label: 'Delete comment',
            destructive: true,
            onPressed: () => _handleMenuAction(context, 'delete'),
            leadingIcon: const Icon(Icons.delete_outline),
          ),
      ];
    }

    final isUserBlocked = blockProvider.isUserBlocked(authorDid);
    return [
      buildBlockMenuItem(
        isBlocked: isUserBlocked,
        isPending: blockProvider.isUserBlockPending(authorDid),
        label: isUserBlocked
            ? 'Unblock @$authorHandle'
            : 'Block @$authorHandle',
        onPressed: () => _handleMenuAction(context, 'blockUser'),
      ),
      MenuItemButton(
        onPressed: () => _handleMenuAction(context, 'report'),
        leadingIcon: const Icon(Icons.flag_outlined, size: 20),
        child: const Text('Report comment'),
      ),
      if (isSignedIn) ...labelItems,
      if (isSignedIn && (showRemove || communityBan)) const Divider(),
      if (isSignedIn && showRemove) removeItem,
      if (isSignedIn && communityBan)
        AppMenuItem(
          onPressed: () => runCommunityBan(
            context,
            // The menu offers community tools only with a known community.
            communityDid: _communityDid!,
            accountDid: authorDid,
            accountLabel: '@$authorHandle',
            reloadSubject: () async {
              await widget.reloadAfterModeration?.call();
            },
          ),
          leadingIcon: const Icon(Icons.block),
          label: 'Ban from community',
          destructive: true,
        ),
    ];
  }

  /// The DID of the community [comment] belongs to, from the parent post;
  /// null where the surface has no parent post, which offers no community
  /// tools.
  String? get _communityDid => widget.parentPost?.community.did;

  /// Whether the community tool for [capability] is allowed on [comment],
  /// watching the viewer's authority. Authority is looked up only for a
  /// comment carrying a community moderation token.
  bool _watchCommunityToolAllowed(
    BuildContext context,
    CommunityModerationCapability capability,
  ) {
    final capabilities =
        comment.viewer?.communityModeration ??
        const <CommunityModerationCapability>{};
    if (_communityDid == null || !capabilities.contains(capability)) {
      return false;
    }
    return communityToolAllowed(
      capability: capability,
      capabilities: capabilities,
      loadedUnderSessionKey: widget.sessionStamp,
      authority: context.watch<ViewerAuthorityProvider>(),
    );
  }

  /// Opens the moderation sheet for [comment]: [admin] or [community] alone,
  /// or with both one sheet whose Act-as control picks the authority,
  /// Community by default when the viewer holds a role in the comment's
  /// community.
  Future<void> _runModeration(
    BuildContext context, {
    ModerationSheetBuilder? admin,
    ModerationSheetBuilder? community,
  }) async {
    if (admin != null && community != null) {
      final defaultAuthority = defaultActingAuthority(
        context.read<CovesApiService>(),
        viewerDid: context.read<AuthProvider>().did,
        communityDid: _communityDid,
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
    final sheet = admin ?? community;
    if (sheet != null) {
      await showModerationSheet<void>(context, (_) => sheet());
    }
  }

  /// Shows a floating message while the session open now is still current:
  /// anything that lands after the session changed belongs to the previous
  /// account and is not shown.
  static void Function(String message, {SnackBarKind kind}) _sessionMessenger(
    BuildContext context,
    ViewerAuthorityProvider authority,
  ) {
    final sessionKey = authority.sessionKey;
    final messenger = ScaffoldMessenger.of(context);
    return (message, {SnackBarKind kind = SnackBarKind.error}) {
      if (messenger.mounted && authority.sessionKey == sessionKey) {
        messenger.showSnackBar(appSnackBar(message, kind: kind));
      }
    };
  }

  /// The admin removal sheet for [comment]: a confirmed removal becomes the
  /// placeholder through the [CommentsProvider] above the card, a changed or
  /// gone comment reloads through [CommentCard.reloadAfterModeration].
  ModerationSheetBuilder _prepareAdminRemoval(BuildContext context) {
    final apiService = context.read<CovesApiService>();
    final commentsProvider = context.read<CommentsProvider>();
    final authority = context.read<ViewerAuthorityProvider>();
    final reload = widget.reloadAfterModeration;
    final showMessage = _sessionMessenger(context, authority);
    final subject = StrongRef(uri: comment.uri, cid: comment.cid);
    final flow = AdminModerationFlow(apiService, authority: authority);

    return ({actingAuthority, awaitingAuthority = false}) =>
        ModerationActionSheet<ModerationFlowResult>(
          title: 'Remove comment',
          confirmLabel: 'Remove',
          reasons: removalReasons,
          failureMessage: "Couldn't remove this comment. Try again.",
          authority: authority,
          actingAuthority: actingAuthority,
          awaitingAuthority: awaitingAuthority,
          onSubmit: (reason, privateNote) async {
            if (flow.retainedSubmission != null) {
              return (await flow.retry())!;
            }
            return flow.submitRemoval(
              subject: subject,
              reason: reason,
              privateNote: privateNote,
            );
          },
          onResult: (outcome) async {
            if (outcome is ModerationFlowSucceeded) {
              commentsProvider.markCommentRemoved(
                commentUri: subject.uri,
                state: outcome.result.state,
                action: outcome.result.action,
              );
              unawaited(commentsProvider.readBackRemovedComment(subject.uri));
              showMessage(
                outcome.result.outcome == ModerationMutationOutcome.applied
                    ? 'Comment removed'
                    : 'Comment was already removed',
                kind:
                    outcome.result.outcome == ModerationMutationOutcome.applied
                    ? SnackBarKind.success
                    : SnackBarKind.info,
              );
              return const ModerationSheetDecision();
            }

            return moderationFailureDecision(
              outcome,
              authority: authority,
              showMessage: showMessage,
              resolveStateConflict: (failure) {
                final currentState = failure.currentState;
                if (currentState?.moderation.state != ModerationState.removed) {
                  return false;
                }
                commentsProvider.markCommentRemoved(
                  commentUri: subject.uri,
                  state: currentState!,
                );
                unawaited(commentsProvider.readBackRemovedComment(subject.uri));
                showMessage(
                  'Someone else already removed this comment.',
                  kind: SnackBarKind.info,
                );
                return true;
              },
              reloadSubject: _reloadThenReport(
                reload,
                showMessage,
                contentChangedMessage:
                    'The author edited this comment. Review the new version '
                    'before acting.',
              ),
            );
          },
        );
  }

  /// The community removal sheet for [comment]: a confirmed removal becomes
  /// the community placeholder through the [CommentsProvider] above the
  /// card; a lost role or a gone comment reloads through
  /// [CommentCard.reloadAfterModeration].
  ModerationSheetBuilder _prepareCommunityRemoval(BuildContext context) {
    final apiService = context.read<CovesApiService>();
    final commentsProvider = context.read<CommentsProvider>();
    final authority = context.read<ViewerAuthorityProvider>();
    final reload = widget.reloadAfterModeration;
    final showMessage = _sessionMessenger(context, authority);
    final commentUri = comment.uri;
    // The menu offers the community tools only with a known community.
    final communityDid = _communityDid!;
    final flow = CommunityModerationFlow(apiService, authority: authority);

    return ({actingAuthority, awaitingAuthority = false}) =>
        CommunityRemovalSheet(
          authority: authority,
          actingAuthority: actingAuthority,
          awaitingAuthority: awaitingAuthority,
          contentKind: CommunityContentKind.comment,
          onSubmit: (code, message) async {
            if (flow.retainedSubmission != null) {
              return (await flow.retry())!;
            }
            return flow.submitCommentRemoval(
              commentUri: commentUri,
              code: code,
              message: message,
            );
          },
          onResult: (outcome) async {
            if (outcome is CommunityFlowSucceeded) {
              commentsProvider.markCommentRemovedByCommunity(
                commentUri: commentUri,
                communityDid: communityDid,
              );
              unawaited(commentsProvider.readBackRemovedComment(commentUri));
              showMessage(
                outcome.result.alreadyApplied
                    ? 'This comment was already removed from the community.'
                    : 'Comment removed from the community.',
                kind: outcome.result.alreadyApplied
                    ? SnackBarKind.info
                    : SnackBarKind.success,
              );
              return const ModerationSheetDecision();
            }
            return communityFailureDecision(
              outcome,
              showMessage: showMessage,
              reloadPost: () async {
                await reload?.call();
              },
            );
          },
        );
  }

  /// Changes [comment]'s NSFW label: marks it ([markNsfw]) or retracts the
  /// label, as a Coves admin ([admin]), as a community moderator
  /// ([community]), or with both through one sheet whose Act-as control
  /// picks the authority. A community mark alone takes one tap, with no
  /// sheet.
  Future<void> _runNsfwLabelChange(
    BuildContext context, {
    required bool markNsfw,
    required bool admin,
    required bool community,
  }) async {
    final communityAction = community
        ? _prepareCommunityLabel(context, retract: !markNsfw)
        : null;
    final adminSheet = admin
        ? _prepareAdminLabel(context, markNsfw: markNsfw)
        : null;
    if (communityAction != null && adminSheet != null) {
      await runLabelChoosingAuthority(
        context,
        community: communityAction,
        admin: adminSheet,
        communityDid: _communityDid,
      );
    } else if (adminSheet != null) {
      await showModerationSheet<void>(context, (_) => adminSheet());
    } else if (communityAction != null) {
      if (markNsfw) {
        await runCommunityLabelOneTap(context, communityAction);
      } else {
        await showModerationSheet<void>(
          context,
          (_) => communityAction.sheet(),
        );
      }
    }
  }

  /// The community NSFW label change of [comment] (see
  /// [prepareCommunityLabel]).
  ///
  /// A settled change re-reads the comment alone and shows the server's copy
  /// on this card and in the [CommentsProvider] tree above it. A failed read
  /// leaves the shown comment and the thread as they are. A comment the
  /// server no longer serves, and a failure whose recovery is to reload the
  /// subject, reload through [CommentCard.reloadAfterModeration].
  CommunityLabelAction _prepareCommunityLabel(
    BuildContext context, {
    required bool retract,
  }) {
    final commentsProvider = context.read<CommentsProvider>();
    final authority = context.read<ViewerAuthorityProvider>();
    final sessionKey = authority.sessionKey;
    final reload = widget.reloadAfterModeration;
    final commentUri = comment.uri;

    Future<bool> reloadSurface() async {
      if (reload == null) {
        return false;
      }
      try {
        return await reload();
      } on Object {
        return false;
      }
    }

    Future<bool> reread() async {
      final ThreadViewComment? served;
      try {
        served = await commentsProvider.fetchCommentSnapshot(commentUri);
      } on Exception {
        return false;
      }
      // What lands after the session changed belongs to the previous
      // account and is not applied.
      if (authority.sessionKey != sessionKey) {
        return true;
      }
      if (served == null) {
        return reloadSurface();
      }
      if (mounted && comment.uri == commentUri) {
        setState(() {
          _labelledComment = served!.comment;
          _forgetRevealUnlessSensitive();
        });
      }
      commentsProvider.replaceServedComment(served.comment);
      return true;
    }

    return prepareCommunityLabel(
      context,
      subject: commentUri,
      cid: comment.cid,
      contentKind: CommunityContentKind.comment,
      retract: retract,
      reread: reread,
      reloadSubject: () async {
        await reloadSurface();
      },
      editedVersionHold: _editedVersionHold,
    );
  }

  /// The admin Mark NSFW sheet ([markNsfw]) or Remove NSFW label sheet for
  /// [comment], which applies its outcome.
  ///
  /// An applied or already-applied change shows the comment with the
  /// mutation's moderation and no admin tools, on this card and in the
  /// [CommentsProvider] tree above it, then reloads through
  /// [CommentCard.reloadAfterModeration]; if that reload fails the applied
  /// state stays and the failure is reported. A change that finds the
  /// comment removed shows it removed. A change made from the removed
  /// placeholder keeps the removal, shows the mutation's labels and re-reads
  /// the placeholder for the server's current capabilities.
  ModerationSheetBuilder _prepareAdminLabel(
    BuildContext context, {
    required bool markNsfw,
  }) {
    final apiService = context.read<CovesApiService>();
    final commentsProvider = context.read<CommentsProvider>();
    final authority = context.read<ViewerAuthorityProvider>();
    final reload = widget.reloadAfterModeration;
    final sessionKey = authority.sessionKey;
    final messenger = ScaffoldMessenger.of(context);
    final shownComment = comment;
    // A label change from the removed placeholder's menu keeps the removal.
    final openedOnPlaceholder = shownComment.isTombstoned;
    final subject = StrongRef(uri: shownComment.uri, cid: shownComment.cid);
    final flow = AdminModerationFlow(apiService, authority: authority);
    // Anything that lands after the session changed belongs to the previous
    // account and is neither shown nor applied.
    bool sessionChanged() => authority.sessionKey != sessionKey;
    void showMessage(String message, {SnackBarKind kind = SnackBarKind.error}) {
      if (messenger.mounted && !sessionChanged()) {
        messenger.showSnackBar(appSnackBar(message, kind: kind));
      }
    }

    void showRemoved(
      ModerationSubjectState state, {
      AdminModerationActionView? action,
    }) {
      commentsProvider.markCommentRemoved(
        commentUri: subject.uri,
        state: state,
        action: action,
      );
      unawaited(commentsProvider.readBackRemovedComment(subject.uri));
      showMessage(
        'Someone else already removed this comment.',
        kind: SnackBarKind.info,
      );
    }

    void applyModeration(ModerationView moderation) {
      if (sessionChanged()) {
        return;
      }
      if (mounted) {
        setState(() {
          _labelledComment = shownComment.withAppliedModeration(moderation);
          _forgetRevealUnlessSensitive();
        });
      }
      commentsProvider.replaceCommentModeration(
        commentUri: subject.uri,
        moderation: moderation,
      );
      if (reload != null) {
        unawaited(() async {
          bool reloaded;
          try {
            reloaded = await reload();
          } on Object {
            reloaded = false;
          }
          if (!reloaded) {
            showMessage("Couldn't refresh this comment.");
          }
        }());
      }
    }

    /// Shows [labels] on the removed placeholder, keeping its removal and
    /// dropping its tools, then re-reads it so it carries the server's
    /// current moderation and capabilities.
    void applyLabelsToPlaceholder(List<ContentLabelView> labels) {
      if (sessionChanged()) {
        return;
      }
      final removal = shownComment.moderation;
      final moderation = ModerationView(
        state: removal?.state ?? ModerationState.removed,
        sources: removal?.sources ?? const [],
        sourcesTruncated: removal?.sourcesTruncated ?? false,
        contentLabels: labels,
      );
      if (mounted) {
        setState(() {
          _labelledComment = shownComment.withAppliedModeration(moderation);
        });
      }
      commentsProvider.replaceCommentModeration(
        commentUri: subject.uri,
        moderation: moderation,
      );
      unawaited(() async {
        final ThreadViewComment? served;
        try {
          served = await commentsProvider.fetchCommentSnapshot(subject.uri);
        } on Exception {
          showMessage("Couldn't refresh this comment.");
          return;
        }
        if (sessionChanged()) {
          return;
        }
        if (served == null) {
          if (reload == null || !await reload()) {
            showMessage("Couldn't refresh this comment.");
          }
          return;
        }
        if (mounted && comment.uri == subject.uri) {
          setState(() => _labelledComment = served!.comment);
        }
        commentsProvider.replaceServedComment(served.comment);
      }());
    }

    Future<ModerationFlowResult> submit(
      ModerationReason? reason,
      String? privateNote,
    ) {
      if (flow.retainedSubmission != null) {
        return flow.retry().then((result) => result!);
      }
      return markNsfw
          ? flow.submitLabel(
              subject: subject,
              reason: reason,
              privateNote: privateNote,
            )
          : flow.submitLabelRetraction(
              subject: subject,
              reason: reason,
              privateNote: privateNote,
            );
    }

    Future<ModerationSheetDecision> onResult(
      ModerationFlowResult outcome,
    ) async {
      if (outcome is ModerationFlowSucceeded) {
        final state = outcome.result.state;
        if (openedOnPlaceholder) {
          applyLabelsToPlaceholder(state.moderation.contentLabels);
        } else if (state.moderation.state == ModerationState.removed) {
          // A label change can succeed on a removed comment; it still shows
          // removed.
          showRemoved(state, action: outcome.result.action);
          return const ModerationSheetDecision();
        } else {
          applyModeration(state.moderation);
        }
        final applied =
            outcome.result.outcome == ModerationMutationOutcome.applied;
        showMessage(switch ((markNsfw, applied)) {
          (true, true) => 'Comment marked NSFW.',
          (true, false) => 'This comment was already marked NSFW.',
          (false, true) => 'Comment NSFW label retracted.',
          (false, false) => "This comment's NSFW label was already retracted.",
        }, kind: applied ? SnackBarKind.success : SnackBarKind.info);
        return const ModerationSheetDecision();
      }

      return moderationFailureDecision(
        outcome,
        authority: authority,
        showMessage: showMessage,
        resolveStateConflict: (failure) {
          final currentState = failure.currentState;
          // A sheet opened on the removed placeholder already knows the
          // comment is removed: keep it open to confirm again.
          if (openedOnPlaceholder ||
              currentState?.moderation.state != ModerationState.removed) {
            return false;
          }
          showRemoved(currentState!);
          return true;
        },
        reloadSubject: _reloadThenReport(
          reload,
          showMessage,
          contentChangedMessage:
              'The author edited this comment. Review the new version '
              'before acting.',
          decisionNotFoundMessage: markNsfw
              ? null
              : 'This comment no longer has a server NSFW label.',
        ),
      );
    }

    return ({actingAuthority, awaitingAuthority = false}) =>
        ModerationActionSheet<ModerationFlowResult>.optionalReason(
          title: markNsfw ? 'Mark comment NSFW' : 'Remove comment NSFW label',
          confirmLabel: markNsfw ? 'Mark NSFW' : 'Remove NSFW label',
          reasons: labelReasons,
          failureMessage: markNsfw
              ? "Couldn't mark this comment NSFW. Try again."
              : "Couldn't remove the NSFW label. Try again.",
          authority: authority,
          actingAuthority: actingAuthority,
          awaitingAuthority: awaitingAuthority,
          onSubmit: submit,
          onResult: onResult,
        );
  }

  /// The admin restore sheet for the removed [comment]'s placeholder. A
  /// restore that leaves the comment visible, or finds it already restored,
  /// drops the local removal on the [CommentsProvider] above the card. Every
  /// accepted restore then reloads through
  /// [CommentCard.reloadAfterModeration], which shows whatever the server
  /// returns; a restored comment is re-read while the community's removal
  /// record lags, and still removed by the community after that, says so.
  ModerationSheetBuilder _prepareAdminRestore(BuildContext context) {
    final apiService = context.read<CovesApiService>();
    final commentsProvider = context.read<CommentsProvider>();
    final authority = context.read<ViewerAuthorityProvider>();
    final reload = widget.reloadAfterModeration;
    final showMessage = _sessionMessenger(context, authority);
    final subjectUri = comment.uri;
    final flow = AdminModerationFlow(apiService, authority: authority);
    final sessionKey = authority.sessionKey;

    Future<void> reportRestored() async {
      try {
        final current = await rereadWhileCommunityRecordLags<CommentView>(
          read: () => _reloadThenReadBack(reload, commentsProvider, subjectUri),
          stillRemovedByCommunity: (current) =>
              _removedByScope(current, ModerationScopeKind.community),
          shouldContinue: () => authority.sessionKey == sessionKey,
        );
        final stillRemoved = _removedByScope(
          current,
          ModerationScopeKind.community,
        );
        showMessage(
          stillRemoved
              ? 'Restored, but it is still removed by the community.'
              : 'Comment restored',
          kind: stillRemoved ? SnackBarKind.info : SnackBarKind.success,
        );
      } on _ReloadFailed {
        showMessage(
          "Comment restored, but couldn't load the latest version. "
          'Try again.',
        );
      }
    }

    return ({actingAuthority, awaitingAuthority = false}) =>
        ModerationActionSheet<ModerationFlowResult>(
          title: 'Restore comment',
          confirmLabel: 'Restore',
          reasons: restoreReasons,
          failureMessage: "Couldn't restore this comment. Try again.",
          authority: authority,
          actingAuthority: actingAuthority,
          awaitingAuthority: awaitingAuthority,
          onSubmit: (reason, privateNote) async {
            if (flow.retainedSubmission != null) {
              return (await flow.retry())!;
            }
            return flow.submitRestore(
              subjectUri: subjectUri,
              reason: reason,
              privateNote: privateNote,
            );
          },
          onResult: (outcome) async {
            final restoreOutcome = restoreOutcomeOf(outcome);
            if (restoreOutcome != null) {
              // Only a comment the server shows again drops the local
              // removal: while it stays hidden, the removal still masks
              // snapshots taken before it that no reload replaces.
              if (restoreOutcome == RestoreOutcome.restored ||
                  restoreOutcome == RestoreOutcome.notRemoved) {
                commentsProvider.clearCommentRemoval(subjectUri);
              }
              if (restoreOutcome == RestoreOutcome.restored) {
                // Not awaited: the sheet closes on the mutation's answer
                // while the reload waits out the community record.
                unawaited(reportRestored());
                return const ModerationSheetDecision();
              }
              await reload?.call();
              showMessage(switch (restoreOutcome) {
                RestoreOutcome.restored => 'Comment restored',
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
              // A conflicting decision changed the removal: show the comment
              // as it is now rather than asking to confirm a restore of a
              // stale view. The sheet closes at once; the message waits for
              // the reload.
              resolveStateConflict: (_) {
                unawaited(() async {
                  final reloaded = reload != null && await reload();
                  showMessage(
                    reloaded
                        ? 'This item changed. Showing the latest version.'
                        : "Couldn't load the latest version. Try again.",
                  );
                }());
                return true;
              },
              reloadSubject: _reloadThenReport(
                reload,
                showMessage,
                contentChangedMessage:
                    'The author edited this comment. Try restoring again.',
              ),
            );
          },
        );
  }

  /// The community restore sheet for the removed [comment]'s placeholder.
  /// An accepted restore reloads through [CommentCard.reloadAfterModeration]
  /// and drops the local removal once the comment read back is no longer
  /// removed by a Coves admin; a comment still removed by one keeps its
  /// placeholder, and the message says so.
  ModerationSheetBuilder _prepareCommunityRestore(BuildContext context) {
    final apiService = context.read<CovesApiService>();
    final commentsProvider = context.read<CommentsProvider>();
    final authority = context.read<ViewerAuthorityProvider>();
    final reload = widget.reloadAfterModeration;
    final showMessage = _sessionMessenger(context, authority);
    final commentUri = comment.uri;
    final flow = CommunityModerationFlow(apiService, authority: authority);

    Future<void> reportRestored({required bool alreadyApplied}) async {
      final CommentView current;
      try {
        current = await _reloadThenReadBack(
          reload,
          commentsProvider,
          commentUri,
        );
      } on _ReloadFailed {
        showMessage(
          "Comment restored to the community, but couldn't load the latest "
          'version. Try again.',
        );
        return;
      }
      final stillRemovedByAdmin = _removedByScope(
        current,
        ModerationScopeKind.instance,
      );
      // Like the admin restore: only a comment no longer removed by a Coves
      // admin drops the local removal, which otherwise still masks
      // snapshots taken before it that no reload replaces.
      if (!stillRemovedByAdmin) {
        commentsProvider.clearCommentRemoval(commentUri);
      }
      showMessage(
        stillRemovedByAdmin
            ? 'Restored to the community, but it is still removed by a '
                  'Coves admin.'
            : alreadyApplied
            ? 'This comment was already restored to the community.'
            : 'Comment restored to the community.',
        kind: stillRemovedByAdmin || alreadyApplied
            ? SnackBarKind.info
            : SnackBarKind.success,
      );
    }

    return ({actingAuthority, awaitingAuthority = false}) =>
        CommunityRestoreSheet(
          authority: authority,
          actingAuthority: actingAuthority,
          awaitingAuthority: awaitingAuthority,
          contentKind: CommunityContentKind.comment,
          onSubmit: () async {
            if (flow.retainedSubmission != null) {
              return (await flow.retry())!;
            }
            return flow.submitCommentRestore(commentUri: commentUri);
          },
          onResult: (outcome) async {
            if (outcome is CommunityFlowSucceeded) {
              // Not awaited: the sheet closes on the mutation's answer
              // while the reload is still out.
              unawaited(
                reportRestored(alreadyApplied: outcome.result.alreadyApplied),
              );
              return const ModerationSheetDecision();
            }
            return communityFailureDecision(
              outcome,
              showMessage: showMessage,
              reloadPost: () async {
                await reload?.call();
              },
            );
          },
        );
  }

  /// Reloads through [reload], then reads the comment at [commentUri] back:
  /// the reloaded tree's copy, else (a comment the reload's first page does
  /// not hold) the server's copy of that comment itself. Throws
  /// [_ReloadFailed] when the reload fails or neither read finds it.
  static Future<CommentView> _reloadThenReadBack(
    Future<bool> Function()? reload,
    CommentsProvider commentsProvider,
    String commentUri,
  ) async {
    if (reload == null || !await reload()) {
      throw const _ReloadFailed();
    }
    final loaded = commentsProvider.loadedComment(commentUri);
    if (loaded != null) {
      return loaded;
    }
    final ThreadViewComment? served;
    try {
      served = await commentsProvider.fetchCommentSnapshot(commentUri);
    } on ApiException {
      throw const _ReloadFailed();
    } on MalformedCommentUriException {
      throw const _ReloadFailed();
    }
    if (served == null) {
      throw const _ReloadFailed();
    }
    return served.comment;
  }

  /// Whether [current] is a removed placeholder whose removal sources hold
  /// one of [scope]: the removal itself, not the viewer's grant to undo it.
  static bool _removedByScope(CommentView? current, ModerationScopeKind scope) {
    final moderation = current?.moderation;
    return current != null &&
        current.isDeleted &&
        moderation?.state == ModerationState.removed &&
        moderation!.sources.any((source) => source.scope.kind == scope);
  }

  /// A `reloadSubject` for [moderationFailureDecision]: reloads through
  /// [reload], then shows [contentChangedMessage] for an edited comment or
  /// the error's own message otherwise ([decisionNotFoundMessage], when
  /// given, for a decision the server no longer has).
  ///
  /// Without a reload the stale comment stays shown, so that is reported as
  /// a failed reload rather than as the latest version.
  static Future<void> Function(ModerationError error) _reloadThenReport(
    Future<bool> Function()? reload,
    void Function(String message) showMessage, {
    required String contentChangedMessage,
    String? decisionNotFoundMessage,
  }) {
    return (error) async {
      final reloaded = reload != null && await reload();
      if (!reloaded) {
        showMessage("Couldn't load the latest version. Try again.");
      } else if (error.code == ModerationErrorCode.contentChanged) {
        showMessage(contentChangedMessage);
      } else if (decisionNotFoundMessage != null &&
          error.code == ModerationErrorCode.decisionNotFound) {
        showMessage(decisionNotFoundMessage);
      } else {
        showMessage(error.message);
      }
    };
  }

  /// Builds the three-dots menu for comment actions.
  ///
  /// Share and copy link need no account — a link is public — but need the
  /// parent post the permalink is built under, so they appear only where the
  /// surface showing the comment has it. Signed-out viewers also get block
  /// and report, which ask them to sign in. Select text appears for any
  /// comment with a body, except in the reply preview, where the body is
  /// already selectable, and while the comment is concealed as sensitive. The
  /// menu disappears entirely when it would hold no item.
  Widget _buildCommentMenu(BuildContext context, String? permalink) {
    final parentPost = widget.parentPost;

    return Consumer2<AuthProvider, BlockProvider>(
      builder: (context, authProvider, blockProvider, child) {
        final capabilities =
            comment.viewer?.moderation ?? const <ModerationCapability>{};
        const menuAdminTools = [
          ModerationCapability.label,
          ModerationCapability.retractLabel,
          ModerationCapability.remove,
        ];
        // Only a card carrying a token looks the authority up, so trees
        // with no admin tools need not provide it.
        final authority = menuAdminTools.any(capabilities.contains)
            ? context.watch<ViewerAuthorityProvider>()
            : null;
        // The reply preview already makes the body selectable in place.
        final showSelectText =
            comment.content.isNotEmpty &&
            !_concealed &&
            !ContentOnlySelectionScope.isActive(context);
        final moderationItems = _buildModerationMenuItems(
          context,
          authProvider,
          blockProvider,
          hasPrecedingActions: parentPost != null || showSelectText,
          allowedAdminTools: {
            if (authority != null)
              for (final tool in menuAdminTools)
                if (adminToolAllowed(
                  capability: tool,
                  capabilities: capabilities,
                  loadedUnderSessionKey: widget.sessionStamp,
                  authority: authority,
                ))
                  tool,
          },
          communityRemove: _watchCommunityToolAllowed(
            context,
            CommunityModerationCapability.remove,
          ),
          communityBan: _watchCommunityToolAllowed(
            context,
            CommunityModerationCapability.banAuthor,
          ),
          communityLabel: _watchCommunityToolAllowed(
            context,
            CommunityModerationCapability.label,
          ),
          communityRetractLabel: _watchCommunityToolAllowed(
            context,
            CommunityModerationCapability.retractLabel,
          ),
        );
        final canSave =
            widget.showThreadLine && context.watch<SavesProvider?>() != null;
        if (!canSave &&
            parentPost == null &&
            !showSelectText &&
            moderationItems.isEmpty) {
          // Without a menu, the next action starts at the content edge.
          return SizedBox(
            width: _pairedMenu ? CardActionLayout.menuPadding.left : 0,
          );
        }

        return _buildMenuAnchor(
          inActionRow: true,
          menuChildren: [
            if (canSave) commentSaveMenuItem(context, comment, parentPost),
            if (parentPost != null) ...[
              if (widget.showThreadLine)
                MenuItemButton(
                  // The tapped item is gone by the time the sheet opens, so the
                  // popover anchors on the trigger, which stays put.
                  onPressed: () => shareLinkFrom(
                    context,
                    permalink,
                    globalRectOf(_menuTriggerKey.currentContext),
                  ),
                  leadingIcon: const ShareIcon(size: 20),
                  child: const Text('Share'),
                ),
              MenuItemButton(
                onPressed: () => copyLinkToClipboard(context, permalink),
                leadingIcon: const Icon(Icons.link, size: 20),
                child: const Text('Copy link'),
              ),
            ],
            if (showSelectText)
              MenuItemButton(
                onPressed: () => showCommentTextSheet(context, comment),
                leadingIcon: const Icon(Icons.text_fields, size: 20),
                child: const Text('Select text'),
              ),
            ...moderationItems,
          ],
        );
      },
    );
  }

  /// The "Comment options" trigger and the menu it opens with
  /// [menuChildren].
  ///
  /// In the action row ([inActionRow]) the trigger is a 48x48 target. The
  /// removed placeholder's trigger sits in the author/timestamp row, so it
  /// keeps the icon's own size and leaves that row's height alone.
  Widget _buildMenuAnchor({
    required List<Widget> menuChildren,
    required bool inActionRow,
  }) {
    final palette = context.palette;
    return MenuAnchor(
      crossAxisUnconstrained: false,
      menuChildren: menuChildren,
      builder: (context, controller, child) {
        return SquishOnPress.subtle(
          child: IconButton(
            key: _menuTriggerKey,
            icon: Icon(
              Icons.more_horiz,
              size: CardActionLayout.menuIconSize,
              color: Theme.of(context).brightness == Brightness.dark
                  ? palette.textMeta
                  : palette.textSecondary,
            ),
            tooltip: 'Comment options',
            padding: !inActionRow || !_pairedMenu
                ? EdgeInsets.zero
                : _hasActionTrio
                ? CardActionLayout.trioMenuPadding
                : CardActionLayout.menuPadding,
            constraints: inActionRow
                ? AppTouchTarget.constraints
                : const BoxConstraints(),
            alignment: inActionRow ? Alignment.centerLeft : Alignment.center,
            style: const ButtonStyle(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () {
              if (controller.isOpen) {
                controller.close();
              } else {
                controller.open();
              }
            },
          ),
        );
      },
    );
  }

  /// The removed placeholder's menu, holding "Restore comment", and "Remove
  /// NSFW label" when the admin or community retract-label tool is allowed,
  /// when the admin or community restore tool is allowed for [comment];
  /// nothing otherwise. With both authorities for a row, its sheet lets the
  /// viewer act as either.
  ///
  /// Reads no [CommentsProvider] while building: a placeholder can be shown
  /// where none is above the card.
  Widget _buildPlaceholderMenu() {
    final capabilities =
        comment.viewer?.moderation ?? const <ModerationCapability>{};
    final communityCapabilities =
        comment.viewer?.communityModeration ??
        const <CommunityModerationCapability>{};
    // Only a card carrying a token looks the authority up, so trees with
    // no moderation tools need not provide it.
    if (!capabilities.contains(ModerationCapability.restore) &&
        !communityCapabilities.contains(
          CommunityModerationCapability.restore,
        )) {
      return const SizedBox.shrink();
    }
    return Builder(
      builder: (context) {
        final adminRestore =
            capabilities.contains(ModerationCapability.restore) &&
            adminToolAllowed(
              capability: ModerationCapability.restore,
              capabilities: capabilities,
              loadedUnderSessionKey: widget.sessionStamp,
              authority: context.watch<ViewerAuthorityProvider>(),
            );
        final communityRestore = _watchCommunityToolAllowed(
          context,
          CommunityModerationCapability.restore,
        );
        if (!adminRestore && !communityRestore) {
          return const SizedBox.shrink();
        }
        final adminRetractLabel =
            capabilities.contains(ModerationCapability.retractLabel) &&
            adminToolAllowed(
              capability: ModerationCapability.retractLabel,
              capabilities: capabilities,
              loadedUnderSessionKey: widget.sessionStamp,
              authority: context.watch<ViewerAuthorityProvider>(),
            );
        final communityRetractLabel = _watchCommunityToolAllowed(
          context,
          CommunityModerationCapability.retractLabel,
        );
        return Padding(
          padding: const EdgeInsets.only(left: 8),
          child: _buildMenuAnchor(
            inActionRow: false,
            menuChildren: [
              MenuItemButton(
                onPressed: () => _runModeration(
                  context,
                  admin: adminRestore ? _prepareAdminRestore(context) : null,
                  community: communityRestore
                      ? _prepareCommunityRestore(context)
                      : null,
                ),
                leadingIcon: const Icon(Icons.restore, size: 20),
                child: const Text('Restore comment'),
              ),
              if (adminRetractLabel || communityRetractLabel)
                MenuItemButton(
                  onPressed: () => _runNsfwLabelChange(
                    context,
                    markNsfw: false,
                    admin: adminRetractLabel,
                    community: communityRetractLabel,
                  ),
                  leadingIcon: const Icon(Icons.visibility_outlined, size: 20),
                  child: const Text('Remove NSFW label'),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _handleVote(
    BuildContext context,
    VoteProvider voteProvider, {
    required String direction,
  }) async {
    if (!context.read<AuthProvider>().isAuthenticated) {
      await promptSignIn(
        context,
        message: 'You need to sign in to vote on comments.',
      );
      return;
    }

    // Do not delay VoteProvider's per-subject lock on non-essential haptics.
    HapticFeedback.lightImpact().ignore();

    try {
      await voteProvider.toggleVote(
        postUri: comment.uri,
        postCid: comment.cid,
        direction: direction,
      );
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to vote on comment: $e');
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          appSnackBar(ErrorMessage.vote(e), kind: SnackBarKind.error),
        );
      }
    }
  }

  Widget _layoutActions({required List<Widget> children}) {
    if (widget.showThreadLine) {
      return Row(children: children);
    }
    return SizedBox(
      width: double.infinity,
      child: Wrap(alignment: WrapAlignment.spaceBetween, children: children),
    );
  }

  /// Builds the action buttons row (menu and vote controls)
  Widget _buildActionButtons(BuildContext context) {
    // Selects this comment's vote state only, so a vote elsewhere in the
    // thread doesn't rebuild every comment's action row.
    return Selector<VoteProvider, (bool, bool, bool, int)>(
      selector: (_, voteProvider) {
        final uri = comment.uri;
        final voteState = voteProvider.getVoteState(uri);
        return (
          voteProvider.isLiked(uri),
          voteState != null &&
              voteState.direction == 'down' &&
              !voteState.deleted,
          voteProvider.isPending(uri),
          voteProvider.getAdjustedScore(uri, comment.stats.score),
        );
      },
      builder: (context, vote, child) {
        final palette = context.palette;
        final (isLiked, isDownvoted, isPending, adjustedScore) = vote;
        final canVote = widget.votingEnabled && !isPending;
        final voteProvider = context.read<VoteProvider>();
        final neutralColor = Theme.of(context).brightness == Brightness.dark
            ? palette.textMeta
            : palette.textSecondary;
        final downvoteLabel = isDownvoted
            ? 'Remove downvote'
            : 'Downvote comment';
        final replyTap = _hasReply ? onTap : null;
        final parentPost = widget.parentPost;
        final permalink = parentPost == null
            ? null
            : comment.webUrl(WebLinkBuilder.current(), parentPost: parentPost);
        return _layoutActions(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildCommentMenu(context, permalink),
                if (!widget.showThreadLine) ...[
                  if (parentPost != null)
                    ShareButton(
                      url: permalink,
                      tooltip: 'Share comment',
                      padding: _hasActionTrio
                          ? CardActionLayout.trioSharePadding
                          : EdgeInsets.zero,
                    ),
                  SaveButton.comment(comment, post: parentPost),
                ],
                if (replyTap != null)
                  Semantics(
                    button: true,
                    label: 'Reply to comment',
                    excludeSemantics: true,
                    child: SquishOnPress.subtle(
                      child: InkWell(
                        splashFactory: NoSplash.splashFactory,
                        overlayColor: _voteButtonOverlay,
                        onTap: () {
                          HapticFeedback.mediumImpact().ignore();
                          replyTap();
                        },
                        child: ConstrainedBox(
                          constraints: AppTouchTarget.constraints,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CustomPaint(
                                  size: const Size.square(15),
                                  painter: LucideIconPainter(
                                    paths: LucidePaths.cornerUpLeft,
                                    color: neutralColor,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'Reply',
                                  style: TextStyle(
                                    color: neutralColor,
                                    fontSize: 12,
                                    height: 1,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (widget.showThreadLine) const Spacer(),
            Stack(
              alignment: Alignment.center,
              children: [
                // Recessed capsule painted behind the full 48x48 vote tap
                // targets so comment voting matches the feed's paired vote
                // pill without shrinking touch areas.
                Positioned.fill(
                  child: Center(
                    child: Container(
                      height: 30,
                      decoration: BoxDecoration(
                        color: palette.recessed,
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: palette.hairline,
                          width: 0.75,
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      button: true,
                      enabled: canVote,
                      label: isLiked ? 'Remove upvote' : 'Upvote comment',
                      value: 'Score $adjustedScore',
                      child: InkWell(
                        splashFactory: NoSplash.splashFactory,
                        overlayColor: _voteButtonOverlay,
                        onTap: canVote
                            ? () => _handleVote(
                                context,
                                voteProvider,
                                direction: 'up',
                              )
                            : null,
                        child: ConstrainedBox(
                          constraints: AppTouchTarget.constraints,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AnimatedHeartIcon(
                                    isLiked: isLiked,
                                    size: 16,
                                    color: neutralColor,
                                    likedColor: palette.voteLiked,
                                  ),
                                  const SizedBox(width: 5),
                                  ExcludeSemantics(
                                    child: AnimatedVoteCount(
                                      count: adjustedScore,
                                      key: ValueKey(
                                        'vote-count:${comment.uri}',
                                      ),
                                      style: TextStyle(
                                        color: isLiked
                                            ? palette.voteLikedText
                                            : neutralColor,
                                        fontSize: 12,
                                        height: 1,
                                        fontWeight: isLiked
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Container(width: 1, height: 13, color: palette.hairline),
                    Tooltip(
                      message: downvoteLabel,
                      excludeFromSemantics: true,
                      child: Semantics(
                        button: true,
                        enabled: canVote,
                        label: downvoteLabel,
                        value: 'Score $adjustedScore',
                        child: InkWell(
                          splashFactory: NoSplash.splashFactory,
                          overlayColor: _voteButtonOverlay,
                          onTap: canVote
                              ? () => _handleVote(
                                  context,
                                  voteProvider,
                                  direction: 'down',
                                )
                              : null,
                          child: ConstrainedBox(
                            constraints: AppTouchTarget.constraints,
                            child: Center(
                              child: DownvoteIcon(
                                key: ValueKey('downvote:${comment.uri}'),
                                size: 16,
                                color: isDownvoted
                                    ? palette.downvote
                                    : neutralColor,
                                isDownvoted: isDownvoted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// A reload or read-back after a restore that did not land.
class _ReloadFailed implements Exception {
  const _ReloadFailed();
}

/// Vote buttons draw no ink: it paints on the Material behind the card and
/// shows as a box wherever the card is see-through (a faded ancestor
/// comment). Behind an opaque card it was never visible anyway.
const WidgetStateProperty<Color?> _voteButtonOverlay = WidgetStatePropertyAll(
  Colors.transparent,
);

/// Custom painter for drawing comment depth indicator lines
class _CommentDepthPainter extends CustomPainter {
  _CommentDepthPainter({required this.depth, required this.colors});
  final int depth;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    // Draw vertical line for each depth level with different colors
    for (var i = 0; i < depth; i++) {
      // Cycle through colors based on depth level
      paint.color = colors[i % colors.length].withValues(alpha: 0.75);

      final xPosition = (i + 1) * 6.0;
      canvas.drawLine(
        Offset(xPosition, 0),
        Offset(xPosition, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_CommentDepthPainter oldDelegate) {
    return oldDelegate.depth != depth || oldDelegate.colors != colors;
  }
}
