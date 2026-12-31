import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/post.dart';
import '../providers/auth_provider.dart';
import '../providers/saves_provider.dart';
import '../providers/vote_provider.dart';
import '../theme/coves_palette.dart';
import '../utils/display_utils.dart';
import '../utils/error_messages.dart';
import '../utils/post_detail_route.dart';
import '../utils/post_web_link.dart';
import '../utils/web_link_builder.dart';
import 'animated_vote_count.dart';
import 'app_snack_bar.dart';
import 'app_touch_target.dart';
import 'card_action_layout.dart';
import 'icons/animated_heart_icon.dart';
import 'icons/downvote_icon.dart';
import 'icons/reply_icon.dart';
import 'immediate_tap_detector.dart';
import 'post_options_menu.dart';
import 'save_button.dart';
import 'share_button.dart';
import 'sign_in_dialog.dart';
import 'squish_on_press.dart';

/// Action buttons row for post cards
///
/// Displays menu, share, comment, and vote buttons with proper
/// authentication handling and optimistic updates.
class PostCardActions extends StatefulWidget {
  const PostCardActions({
    required this.post,
    required this.sessionStamp,
    required this.concealed,
    required this.revealedSpoilers,
    this.showCommentButton = true,
    this.currentGalleryIndex,
    super.key,
  });

  final FeedViewPost post;
  final bool concealed;
  final Set<String> revealedSpoilers;
  final bool showCommentButton;

  /// The gallery page the card is on, so the comment button opens the post
  /// on the same image. Null opens it on the first.
  final int Function()? currentGalleryIndex;

  /// The session key [post] was loaded under, from the surface that loaded
  /// it; null for a surface that offers no admin tools, which the gate
  /// denies.
  final Object? sessionStamp;

  @override
  State<PostCardActions> createState() => _PostCardActionsState();
}

class _PostCardActionsState extends State<PostCardActions> {
  final _dismissLayer = OverlayPortalController();

  FeedViewPost get post => widget.post;
  bool get showCommentButton => widget.showCommentButton;

  /// The post's link on the web client, shared from here. Null
  /// when the post's at-URI yields no canonical URL.
  String? get _postWebUrl => post.post.webUrl(WebLinkBuilder.current());

  Future<void> _handleVote(
    BuildContext context,
    VoteProvider voteProvider, {
    required String direction,
  }) async {
    if (!context.read<AuthProvider>().isAuthenticated) {
      await promptSignIn(
        context,
        message: 'You need to sign in to vote on posts.',
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);

    // Do not delay VoteProvider's per-subject lock on non-essential haptics.
    HapticFeedback.lightImpact().ignore();

    try {
      await voteProvider.toggleVote(
        postUri: post.post.uri,
        postCid: post.post.cid,
        direction: direction,
      );
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to toggle vote: $e');
      }
      if (context.mounted) {
        messenger.showSnackBar(
          appSnackBar(ErrorMessage.vote(e), kind: SnackBarKind.error),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final compactActions = MediaQuery.sizeOf(context).width <= 340;
    final hasSaves = context.read<SavesProvider?>() != null;
    final neutralIconColor = Theme.of(context).brightness == Brightness.dark
        ? palette.textMeta
        : palette.textSecondary;

    final actions = Wrap(
      alignment: WrapAlignment.spaceBetween,
      children: [
        // Left side: menu, share and save
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PostOptionsMenu(
              post: post,
              concealed: widget.concealed,
              revealedSpoilers: widget.revealedSpoilers,
              sessionStamp: widget.sessionStamp,
              onClose: _dismissLayer.hide,
              anchorBuilder: (context, controller) => OverlayPortal(
                controller: _dismissLayer,
                // Keep the layer in the menu's group until pointer up so a
                // slow tap can't reach the card. The feed can still win drags.
                overlayChildBuilder: (_) => Positioned.fill(
                  child: TapRegion(
                    groupId: controller,
                    behavior: HitTestBehavior.translucent,
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerUp: (_) => controller.close(),
                      onPointerCancel: (_) => controller.close(),
                      child: ImmediateTapDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () {},
                      ),
                    ),
                  ),
                ),
                child: Tooltip(
                  message: 'Post options',
                  child: Semantics(
                    button: true,
                    label: 'Post options',
                    child: SquishOnPress.subtle(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () {
                          if (controller.isOpen) {
                            controller.close();
                          } else {
                            _dismissLayer.show();
                            controller.open();
                          }
                        },
                        child: AppTouchTarget(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: hasSaves
                                ? CardActionLayout.trioMenuPadding
                                : CardActionLayout.menuPadding,
                            child: Icon(
                              Icons.more_horiz,
                              size: CardActionLayout.menuIconSize,
                              color: neutralIconColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Share button
            ShareButton(
              url: _postWebUrl,
              tooltip: 'Share post',
              padding: hasSaves
                  ? CardActionLayout.trioSharePadding
                  : EdgeInsets.zero,
            ),
            SaveButton.post(post.post, afterShare: true),
          ],
        ),

        // Right side: Comment and voting
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Comment button (hidden in detail view)
            if (showCommentButton) ...[
              Builder(
                builder: (context) {
                  final count = post.post.stats.commentCount;
                  final commentText = count == 1 ? 'comment' : 'comments';
                  return Semantics(
                    button: true,
                    label: 'View $count $commentText',
                    child: SquishOnPress.subtle(
                      child: InkWell(
                        onTap: () {
                          // Navigate to post detail screen (ALL post types)
                          pushPostDetail(
                            context,
                            post: post,
                            sessionStamp: widget.sessionStamp,
                            initialImageIndex:
                                widget.currentGalleryIndex?.call() ?? 0,
                          );
                        },
                        child: SizedBox(
                          width: compactActions
                              ? kMinInteractiveDimension
                              : null,
                          height: kMinInteractiveDimension,
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: compactActions ? 0 : 12,
                            ),
                            child: Row(
                              mainAxisSize: compactActions
                                  ? MainAxisSize.max
                                  : MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                ReplyIcon(color: neutralIconColor),
                                if (!compactActions) ...[
                                  const SizedBox(width: 5),
                                  // The button label already says the count.
                                  ExcludeSemantics(
                                    child: Text(
                                      DisplayUtils.formatCount(count),
                                      style: TextStyle(
                                        color: neutralIconColor,
                                        fontSize: 13,
                                        height: 1,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(width: 4),
            ],

            // Vote group
            // Selects this post's vote state only: VoteProvider notifies on
            // every vote anywhere, and a plain Consumer rebuilt the vote row
            // of every card on screen (and in the kept-alive tabs) for it.
            Selector<VoteProvider, (bool, bool, bool, int)>(
              selector: (_, voteProvider) {
                final uri = post.post.uri;
                final voteState = voteProvider.getVoteState(uri);
                return (
                  voteProvider.isLiked(uri),
                  voteState != null &&
                      voteState.direction == 'down' &&
                      !voteState.deleted,
                  voteProvider.isPending(uri),
                  voteProvider.getAdjustedScore(uri, post.post.stats.score),
                );
              },
              builder: (context, vote, child) {
                final (isLiked, isDownvoted, isPending, adjustedScore) = vote;
                final voteProvider = context.read<VoteProvider>();
                final neutralColor = neutralIconColor;
                final downvoteLabel = isDownvoted
                    ? 'Remove downvote'
                    : 'Downvote post';

                final votes = Stack(
                  alignment: Alignment.center,
                  children: [
                    // Recessed capsule painted behind the full 48x48 vote tap
                    // targets so upvote and downvote read as one paired control
                    // without shrinking their touch areas.
                    Positioned.fill(
                      child: Center(
                        child: Container(
                          height: 32,
                          decoration: BoxDecoration(
                            color: palette.recessed,
                            borderRadius: BorderRadius.circular(16),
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
                          enabled: !isPending,
                          label: isLiked ? 'Remove upvote' : 'Upvote post',
                          value: 'Score $adjustedScore',
                          child: InkWell(
                            borderRadius: const BorderRadius.horizontal(
                              left: Radius.circular(16),
                            ),
                            onTap: isPending
                                ? null
                                : () => _handleVote(
                                    context,
                                    voteProvider,
                                    direction: 'up',
                                  ),
                            child: ConstrainedBox(
                              constraints: AppTouchTarget.constraints,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    AnimatedHeartIcon(
                                      isLiked: isLiked,
                                      color: neutralColor,
                                      likedColor: palette.voteLiked,
                                    ),
                                    const SizedBox(width: 5),
                                    ExcludeSemantics(
                                      child: AnimatedVoteCount(
                                        count: adjustedScore,
                                        key: ValueKey(
                                          'vote-count:${post.post.uri}',
                                        ),
                                        style: TextStyle(
                                          color: isLiked
                                              ? palette.voteLikedText
                                              : neutralColor,
                                          fontSize: 13,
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
                        Container(
                          width: 1,
                          height: 14,
                          color: palette.hairline,
                        ),
                        Tooltip(
                          message: downvoteLabel,
                          excludeFromSemantics: true,
                          child: Semantics(
                            button: true,
                            enabled: !isPending,
                            label: downvoteLabel,
                            value: 'Score $adjustedScore',
                            child: InkWell(
                              borderRadius: const BorderRadius.horizontal(
                                right: Radius.circular(16),
                              ),
                              onTap: isPending
                                  ? null
                                  : () => _handleVote(
                                      context,
                                      voteProvider,
                                      direction: 'down',
                                    ),
                              child: SizedBox.square(
                                dimension: kMinInteractiveDimension,
                                child: Center(
                                  child: DownvoteIcon(
                                    key: ValueKey('downvote:${post.post.uri}'),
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
                );
                // Catch the divider and disabled buttons, not active votes.
                return GestureDetector(
                  excludeFromSemantics: true,
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: votes,
                );
              },
            ),
          ],
        ),
      ],
    );
    return SizedBox(width: double.infinity, child: actions);
  }
}
