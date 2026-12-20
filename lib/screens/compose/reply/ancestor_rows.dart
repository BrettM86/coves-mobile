import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../models/comment.dart';
import '../../../models/post.dart';
import '../../../theme/coves_palette.dart';
import '../../../utils/image_layout.dart';
import '../../../utils/removal_copy.dart';
import '../../../widgets/icons/lucide_icon_painter.dart';
import '../../../widgets/icons/lucide_paths.dart';
import '../../../widgets/rich_text_renderer.dart';
import '../../../widgets/separated_selection_area.dart';
import '../../../widgets/user_avatar.dart';
import 'peek_parts.dart';

/// How many of the nearest ancestors show before "Show N more".
const _ancestorCap = 5;

/// The left edge of row content after the avatar and its gap.
const _contentInset = 16.0 + replyContextAvatarSize + 8;

/// The reply's earlier comments and what of them is expanded, kept by the
/// screen so it survives Peek, Split and Read.
class EarlierComments extends ChangeNotifier {
  EarlierComments(this.ancestors);

  /// The comments above the parent, root first.
  final List<ThreadViewComment> ancestors;

  bool _shown = false;
  bool _showsAll = false;
  final Set<String> _expandedRows = {};
  final Set<String> _revealedComments = {};
  final Map<String, Set<String>> _revealedSpoilers = {};

  /// The parent and ancestors share the screen's selection area. Notifying
  /// its listener clears any selection before a hidden body is removed.
  bool isConcealed(CommentView comment) =>
      comment.isSensitive && !_revealedComments.contains(comment.uri);

  void toggleReveal(String uri) {
    if (!_revealedComments.remove(uri)) {
      _revealedComments.add(uri);
    }
    notifyListeners();
  }

  /// Whether the rows are expanded; they render only while the pane shows
  /// full content.
  bool get shown => _shown;

  /// Whether the ancestors past the cap show too.
  bool get showsAll => _showsAll;

  set shown(bool value) {
    if (value != _shown) {
      _shown = value;
      notifyListeners();
    }
  }

  void showAll() {
    _showsAll = true;
    notifyListeners();
  }

  bool isRowExpanded(String uri) => _expandedRows.contains(uri);

  void toggleRow(String uri) {
    if (!_expandedRows.remove(uri)) {
      _expandedRows.add(uri);
    }
    notifyListeners();
  }

  /// The revealed spoilers of the ancestor [uri], kept across collapsing.
  Set<String> revealedSpoilersOf(String uri) =>
      _revealedSpoilers.putIfAbsent(uri, () => {});
}

/// "N earlier" with a chevron-up, ending the parent's author row.
class EarlierToggle extends StatelessWidget {
  const EarlierToggle({
    required this.count,
    required this.expanded,
    required this.onTap,
    super.key,
  });

  final int count;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: true,
        expanded: expanded,
        child: GestureDetector(
          key: const ValueKey('replyEarlierToggle'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$count earlier',
                      maxLines: 1,
                      style: replyContextSecondaryStyle(context),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                LucideGlyph(
                  LucidePaths.chevronUp,
                  size: 16,
                  color: context.palette.textMeta,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The earlier comments above the parent, root first, on a thread rail:
/// the [_ancestorCap] nearest under "Show N more" until all are shown.
/// Each is a one-line row that a tap expands in place; a tombstone is one
/// line of removal copy. Only expanded text is selectable.
class AncestorRows extends StatelessWidget {
  const AncestorRows({
    required this.earlier,
    required this.currentTime,
    required this.nearestKey,
    this.community,
    super.key,
  });

  final EarlierComments earlier;
  final CommunityRef? community;
  final ValueListenable<DateTime?> currentTime;

  /// Keys the nearest ancestor's row, so the pane can scroll to it.
  final GlobalKey nearestKey;

  @override
  Widget build(BuildContext context) {
    final ancestors = earlier.ancestors;
    final hidden = earlier.showsAll
        ? 0
        : math.max(0, ancestors.length - _ancestorCap);
    final visible = ancestors.sublist(hidden);
    return Stack(
      children: [
        // The rail runs from the first avatar down to the parent
        Positioned(
          left: 16 + replyContextAvatarSize / 2 - 1,
          top: 20,
          bottom: 0,
          width: 2,
          child: ColoredBox(color: context.palette.border),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hidden > 0)
              _RowControl(
                key: const ValueKey('replyAncestorShowMore'),
                label: 'Show $hidden more',
                onTap: earlier.showAll,
              ),
            for (final (index, thread) in visible.indexed)
              KeyedSubtree(
                key: index == visible.length - 1 ? nearestKey : null,
                child: _AncestorRow(
                  key: ValueKey('replyAncestorRow-${thread.comment.uri}'),
                  comment: thread.comment,
                  community: community,
                  earlier: earlier,
                  currentTime: currentTime,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// One ancestor: a tombstone, or its collapsed or expanded row.
class _AncestorRow extends StatelessWidget {
  const _AncestorRow({
    required this.comment,
    required this.community,
    required this.earlier,
    required this.currentTime,
    super.key,
  });

  final CommentView comment;
  final CommunityRef? community;
  final EarlierComments earlier;
  final ValueListenable<DateTime?> currentTime;

  @override
  Widget build(BuildContext context) {
    final author = comment.author;
    // Keyed on isTombstoned: current servers send a placeholder author
    if (comment.isTombstoned || author == null) {
      return ContentOnlySelectionExclusion(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(_contentInset, 8, 16, 8),
          child: Text(
            RemovalCopy.forComment(
              deletionReason: comment.deletionReason,
              moderation: comment.moderation,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: replyContextSecondaryStyle(context),
          ),
        ),
      );
    }
    final concealed = earlier.isConcealed(comment);
    final images = commentImageLayout(comment);
    final revealedSpoilers = earlier.revealedSpoilersOf(comment.uri);
    final name = replyAuthorName(author);
    final avatar = UserAvatar(
      name: name,
      did: author.did,
      avatarUrl: author.avatar,
      size: replyContextAvatarSize,
    );
    if (earlier.isRowExpanded(comment.uri)) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ContentOnlySelectionExclusion(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    avatar,
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: replyContextNameStyle(context),
                      ),
                    ),
                    const SizedBox(width: 4),
                    ReplyTimeAgo(
                      createdAt: comment.createdAt,
                      currentTime: currentTime,
                    ),
                  ],
                ),
              ),
            ),
            if (comment.isSensitive)
              Padding(
                padding: const EdgeInsets.fromLTRB(_contentInset, 4, 16, 0),
                child: ReplyCommentBanner(
                  comment: comment,
                  community: community,
                  concealed: concealed,
                  onToggle: () => earlier.toggleReveal(comment.uri),
                ),
              ),
            if (!concealed)
              Padding(
                padding: const EdgeInsets.fromLTRB(_contentInset, 4, 16, 0),
                child: ReplyCommentBody(
                  comment: comment,
                  images: images,
                  revealedSpoilers: revealedSpoilers,
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: _RowControl(
                label: 'Show less',
                onTap: () => _toggle(context),
              ),
            ),
          ],
        ),
      );
    }
    final imageCount = images.gallery.length + images.placed.length;
    final Widget preview;
    if (concealed) {
      preview = Text(
        'Sensitive content',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: replyContextSecondaryStyle(context),
      );
    } else if (comment.content.isNotEmpty &&
        (images.placed.isEmpty || previewHasText(comment.content, images))) {
      // A tap anywhere expands the row; links and spoilers wait for that
      preview = IgnorePointer(
        child: RichTextRenderer(
          text: comment.content,
          facets: comment.contentFacets,
          images: images,
          style: replyContextBodyStyle(context),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          revealedSpoilers: revealedSpoilers,
        ),
      );
    } else if (imageCount > 0) {
      preview = Text(
        imageCountLabel(imageCount),
        maxLines: 1,
        style: replyContextSecondaryStyle(context),
      );
    } else {
      preview = const SizedBox.shrink();
    }
    return ContentOnlySelectionExclusion(
      child: MergeSemantics(
        child: Semantics(
          button: true,
          expanded: false,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _toggle(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  avatar,
                  const SizedBox(width: 8),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) => Row(
                        children: [
                          // The name takes at most half the row
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: constraints.maxWidth / 2,
                            ),
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: replyContextNameStyle(context),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(child: preview),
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
    );
  }

  /// Expands or collapses this row. A row whose top is above the pane's
  /// top grows or shrinks upward, so the content in view stays put.
  void _toggle(BuildContext rowContext) {
    final box = rowContext.findRenderObject();
    final scrollable = Scrollable.maybeOf(rowContext);
    final viewport = scrollable?.context.findRenderObject();
    if (box is RenderBox && viewport is RenderBox && scrollable != null) {
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top < -0.5) {
        final before = box.size.height;
        // Layout may already clamp the offset when the row shrinks, so
        // correct from the offset before the toggle.
        final pixelsBefore = scrollable.position.pixels;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final after = rowContext.mounted
              ? rowContext.findRenderObject()
              : null;
          if (after is! RenderBox) {
            return;
          }
          final position = scrollable.position;
          position.jumpTo(
            clampDouble(
              pixelsBefore + after.size.height - before,
              position.minScrollExtent,
              position.maxScrollExtent,
            ),
          );
        });
      }
    }
    earlier.toggleRow(comment.uri);
  }
}

/// "Show N more" or "Show less": a tappable label on the rail, not
/// selectable.
class _RowControl extends StatelessWidget {
  const _RowControl({required this.label, required this.onTap, super.key});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ContentOnlySelectionExclusion(
      child: MergeSemantics(
        child: Semantics(
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(_contentInset, 8, 16, 8),
              child: Text(
                label,
                maxLines: 1,
                style: replyContextSecondaryStyle(context)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
