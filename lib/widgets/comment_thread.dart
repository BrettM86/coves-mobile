import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../constants/app_motion.dart';
import '../models/comment.dart';
import '../models/post.dart';
import '../theme/coves_palette.dart';
import 'comment_card.dart';
import 'separated_selection_area.dart';

/// Comment thread widget for displaying comments and their nested replies
///
/// Recursively displays a ThreadViewComment and its replies:
/// - Renders the comment using CommentCard with optimistic voting
///   via VoteProvider
/// - Indents nested replies visually
/// - Limits nesting depth to prevent excessive indentation
/// - Shows "Load more replies" button when hasMore is true
/// - Supports tap-to-reply via [onCommentTap] callback
/// - Supports long-press to collapse threads via [onCollapseToggle] callback
///
/// The [maxDepth] parameter controls how deeply nested comments can be
/// before they're rendered at the same level to prevent UI overflow.
///
/// When a comment is collapsed (via [collapsedComments]), its replies are
/// hidden with a smooth animation and a badge shows the hidden count.
class CommentThread extends StatelessWidget {
  const CommentThread({
    required this.thread,
    required this.sessionStamp,
    this.depth = 0,
    this.maxDepth = 5,
    this.currentTime,
    this.onLoadMoreReplies,
    this.loadingMoreReplies = const {},
    this.onCommentTap,
    this.collapsedComments = const {},
    this.onCollapseToggle,
    this.onContinueThread,
    this.ancestors = const [],
    this.onDelete,
    this.onEdit,
    this.focusedCommentUri,
    this.focusedCommentKey,
    this.parentPost,
    this.reloadAfterModeration,
    this.votingEnabled = true,
    super.key,
  }) : assert(
         sessionStamp == null || reloadAfterModeration != null,
         'A surface that offers admin tools must reload after moderation.',
       );

  final ThreadViewComment thread;

  /// The session key these comments were loaded under; null for a surface
  /// that offers no admin tools. See [CommentCard.sessionStamp].
  final Object? sessionStamp;

  /// See [CommentCard.reloadAfterModeration].
  final Future<bool> Function()? reloadAfterModeration;

  /// The post these comments belong to, when the surface showing them has it
  /// loaded. Supplies what a comment permalink needs.
  final PostView? parentPost;
  final int depth;
  final int maxDepth;
  final DateTime? currentTime;

  /// Callback when "Load more replies" is tapped for a comment with
  /// unloaded replies (per-parent sibling cap or depth cutoff)
  final void Function(ThreadViewComment thread)? onLoadMoreReplies;

  /// Set of comment URIs with an in-flight "load more replies" fetch
  final Set<String> loadingMoreReplies;

  /// Callback when a comment is tapped (for reply functionality), with the
  /// comment's ancestors, root first, excluding the comment itself
  final void Function(
    ThreadViewComment comment,
    List<ThreadViewComment> ancestors,
  )?
  onCommentTap;

  /// Set of collapsed comment URIs
  final Set<String> collapsedComments;

  /// Callback when a comment collapse state is toggled
  final void Function(String uri)? onCollapseToggle;

  /// Callback when "Read more replies" is tapped at max depth
  /// Passes the thread to continue and its ancestors for context
  final void Function(
    ThreadViewComment thread,
    List<ThreadViewComment> ancestors,
  )?
  onContinueThread;

  /// Ancestor comments leading to this thread (for continue thread context)
  final List<ThreadViewComment> ancestors;

  /// Callback when a comment is deleted
  final Future<void> Function(String commentUri)? onDelete;

  /// Callback when the signed-in author picks "Edit comment"
  final void Function(CommentView comment)? onEdit;

  /// URI of the comment to render highlighted (deep-link target), if any.
  final String? focusedCommentUri;

  /// Key attached to the focused comment's card so the parent can
  /// `Scrollable.ensureVisible` it once it is built.
  final Key? focusedCommentKey;

  /// Whether the vote controls of this comment and its replies respond to
  /// taps. See [CommentCard.votingEnabled].
  final bool votingEnabled;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    // Check if this comment is collapsed
    final isCollapsed = collapsedComments.contains(thread.comment.uri);
    // Use API's replyCount for accurate count (includes unloaded replies)
    final collapsedCount = isCollapsed ? thread.comment.stats.replyCount : 0;

    // Check if there are replies to render
    final hasReplies = thread.replies != null && thread.replies!.isNotEmpty;

    // Keep the path to a linked reply open without indenting past the
    // normal cutoff. Other branches still offer “Read more replies”.
    final focus = focusedCommentUri;
    final atMaxDepth =
        depth >= maxDepth &&
        (focus == null ||
            thread.comment.uri == focus ||
            thread.findByUri(focus) == null);

    // Use API's replyCount for accurate count at max depth (includes
    // unloaded replies)
    final replyCount = (hasReplies && atMaxDepth && !isCollapsed)
        ? thread.comment.stats.replyCount
        : 0;

    // Build updated ancestors list including current thread
    final childAncestors = [...ancestors, thread];

    final isFocused =
        focusedCommentUri != null && thread.comment.uri == focusedCommentUri;

    // Only build replies widget when NOT collapsed and NOT at max depth
    // When at max depth, we show "Read more replies" link instead
    final repliesWidget = hasReplies && !isCollapsed && !atMaxDepth
        ? Column(
            key: const ValueKey('replies'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: thread.replies!.map((reply) {
              return CommentThread(
                // Keyed by URI: CommentCard is stateful, so merges
                // that reorder siblings must not re-associate state
                // by index.
                key: ValueKey(reply.comment.uri),
                thread: reply,
                depth: depth < maxDepth ? depth + 1 : maxDepth,
                maxDepth: maxDepth,
                currentTime: currentTime,
                onLoadMoreReplies: onLoadMoreReplies,
                loadingMoreReplies: loadingMoreReplies,
                onCommentTap: onCommentTap,
                collapsedComments: collapsedComments,
                onCollapseToggle: onCollapseToggle,
                onContinueThread: onContinueThread,
                ancestors: childAncestors,
                onDelete: onDelete,
                onEdit: onEdit,
                focusedCommentUri: focusedCommentUri,
                focusedCommentKey: focusedCommentKey,
                parentPost: parentPost,
                sessionStamp: sessionStamp,
                reloadAfterModeration: reloadAfterModeration,
                votingEnabled: votingEnabled,
              );
            }).toList(),
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Render the comment with tap and long-press handlers
        KeyedSubtree(
          key: isFocused ? focusedCommentKey : null,
          child: CommentCard(
            comment: thread.comment,
            depth: depth,
            currentTime: currentTime,
            onTap: onCommentTap != null
                ? () => onCommentTap!(thread, ancestors)
                : null,
            onLongPress: onCollapseToggle != null
                ? () => onCollapseToggle!(thread.comment.uri)
                : null,
            isCollapsed: isCollapsed,
            collapsedCount: collapsedCount,
            onDelete: onDelete,
            onEdit: onEdit,
            isHighlighted: isFocused,
            parentPost: parentPost,
            sessionStamp: sessionStamp,
            reloadAfterModeration: reloadAfterModeration,
            votingEnabled: votingEnabled,
          ),
        ),

        // Render replies with animation (only when NOT at max depth)
        if (hasReplies && !atMaxDepth)
          AnimatedSwitcher(
            duration: reducedMotion ? Duration.zero : AppMotion.expand,
            // AnimatedSwitcher remembers the exit timing from when the child
            // entered. A later collapse can have motion enabled again.
            reverseDuration: AppMotion.expand,
            transitionBuilder: (child, progress) {
              // Keep the same parents so changing motion preferences does
              // not discard state in replies already on screen.
              final animation = reducedMotion
                  ? kAlwaysCompleteAnimation
                  : progress;
              final resize = animation.drive(
                CurveTween(curve: Curves.easeInOutCubic),
              );
              return SizeTransition(
                sizeFactor: resize,
                alignment: Alignment.topCenter,
                child: FadeTransition(
                  opacity: animation.drive(
                    CurveTween(
                      curve: const Interval(0, 0.6, curve: Curves.easeOut),
                    ),
                  ),
                  child: AnimatedBuilder(
                    animation: resize,
                    builder: (context, child) => Transform.translate(
                      offset: Offset(0, -4 * (1 - resize.value)),
                      child: child,
                    ),
                    child: child,
                  ),
                ),
              );
            },
            layoutBuilder: (currentChild, previousChildren) {
              // Stack children during transition - ClipRect prevents
              // overflow artifacts on deeply nested threads
              return ClipRect(
                child: Stack(
                  children: [
                    if (!reducedMotion) ...previousChildren,
                    ?currentChild,
                  ],
                ),
              );
            },
            child: isCollapsed
                ? const SizedBox.shrink(key: ValueKey('collapsed'))
                : repliesWidget,
          ),

        // Show "Read more replies" link at max depth when there are replies
        if (hasReplies && atMaxDepth && !isCollapsed)
          ContentOnlySelectionExclusion(
            child: _buildContinueThreadLink(context, replyCount),
          ),

        // Show "Load more replies" button if there are more (and not collapsed)
        if (thread.hasMore && !isCollapsed)
          ContentOnlySelectionExclusion(
            child: LoadMoreRepliesButton(
              depth: depth,
              isLoading: loadingMoreReplies.contains(thread.comment.uri),
              onTap: () {
                if (onLoadMoreReplies != null) {
                  onLoadMoreReplies!(thread);
                } else {
                  if (kDebugMode) {
                    debugPrint(
                      'Load more replies tapped (no handler provided)',
                    );
                  }
                }
              },
            ),
          ),
      ],
    );
  }

  /// Builds the "Read X more replies" link for continuing deep threads
  Widget _buildContinueThreadLink(BuildContext context, int replyCount) {
    final replyText = replyCount == 1 ? 'reply' : 'replies';

    // Thread one level deeper than parent to feel like a child element
    final threadingLineCount = depth + 2;
    final leftPadding = (threadingLineCount * 6.0) + 14.0;

    return InkWell(
      onTap: () {
        if (onContinueThread != null) {
          // Pass thread and ancestors for context display
          // Don't include thread - it's the anchor, not an ancestor
          onContinueThread!(thread, ancestors);
        } else {
          if (kDebugMode) {
            debugPrint('Continue thread tapped (no handler provided)');
          }
        }
      },
      child: Stack(
        children: [
          // Threading lines (one deeper than parent comment)
          Positioned.fill(
            child: CustomPaint(
              painter: _ContinueThreadPainter(
                depth: threadingLineCount,
                colors: context.palette.threadingColors,
              ),
            ),
          ),
          // Content
          Padding(
            padding: EdgeInsets.fromLTRB(leftPadding, 10, 16, 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Read $replyCount more $replyText',
                  style: TextStyle(
                    color: context.palette.accent.withValues(alpha: 0.9),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.arrow_forward_ios,
                  size: 11,
                  color: context.palette.accent.withValues(alpha: 0.75),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Load more replies" button shared by [CommentThread] (nested levels)
/// and the focused thread screen (the anchor's own reply pagination).
///
/// Shows a spinner and disables taps while [isLoading] is true.
class LoadMoreRepliesButton extends StatelessWidget {
  const LoadMoreRepliesButton({
    required this.depth,
    this.isLoading = false,
    this.onTap,
    super.key,
  });

  /// Nesting depth of the parent comment (controls left alignment)
  final int depth;

  /// Whether a "load more replies" fetch is in flight for this comment
  final bool isLoading;

  /// Callback when the button is tapped (ignored while loading)
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Calculate left padding based on depth (align with replies)
    final leftPadding = 16.0 + ((depth + 1) * 12.0);

    return Container(
      padding: EdgeInsets.fromLTRB(leftPadding, 8, 16, 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.hairline)),
      ),
      child: InkWell(
        onTap: isLoading ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              if (isLoading)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.accent.withValues(alpha: 0.85),
                  ),
                )
              else
                Icon(
                  Icons.add_circle_outline,
                  size: 16,
                  color: palette.accent.withValues(alpha: 0.85),
                ),
              const SizedBox(width: 6),
              Text(
                isLoading ? 'Loading replies…' : 'Load more replies',
                style: TextStyle(
                  color: palette.accent.withValues(alpha: 0.85),
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Custom painter for drawing threading lines on continue thread link
class _ContinueThreadPainter extends CustomPainter {
  _ContinueThreadPainter({required this.depth, required this.colors});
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
  bool shouldRepaint(_ContinueThreadPainter oldDelegate) {
    return oldDelegate.depth != depth || oldDelegate.colors != colors;
  }
}
