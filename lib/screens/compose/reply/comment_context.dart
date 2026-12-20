import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../models/comment.dart';
import '../../../models/post.dart';
import '../../../utils/image_layout.dart';
import 'ancestor_rows.dart';
import 'peek_parts.dart';
import 'reply_layout.dart';

const _showFullComment = CustomSemanticsAction(label: 'Show full comment');

/// The parent comment in the reply screen's context pane: its author row,
/// then in Peek the text clamped to 4 lines and a media label, in Split the
/// whole text and its images as `CommentCard` renders them. Its replies are
/// not shown.
///
/// With earlier comments the author row ends with "N earlier", which
/// expands them above the parent while the pane shows full content.
class CommentContext extends StatefulWidget {
  const CommentContext({
    required this.comment,
    required this.controller,
    required this.earlier,
    required this.revealedSpoilers,
    required this.currentTime,
    required this.onAuthorTap,
    this.community,
    super.key,
  });

  final CommentView comment;
  final CommunityRef? community;
  final ReplyPaneController controller;

  /// The earlier comments and their expansion, kept by the screen.
  final EarlierComments earlier;

  /// The screen's revealed spoilers, so a reveal survives Peek and Split.
  final Set<String> revealedSpoilers;
  final ValueListenable<DateTime?> currentTime;
  final VoidCallback onAuthorTap;

  /// The author row's height at [textScaler].
  static double authorRowHeight(TextScaler textScaler) =>
      ReplyAuthorRow.height(textScaler);

  @override
  State<CommentContext> createState() => _CommentContextState();
}

class _CommentContextState extends State<CommentContext> {
  final GlobalKey _parentKey = GlobalKey();
  final GlobalKey _nearestKey = GlobalKey();

  /// Whether the pane showed full content at its last change.
  late bool _showedFullContent = widget.controller.showsFullContent;

  /// The row the next frame scrolls to the pane's top, if any.
  GlobalKey? _alignTarget;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onPanesChanged);
  }

  @override
  void didUpdateWidget(CommentContext oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onPanesChanged);
      widget.controller.addListener(_onPanesChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onPanesChanged);
    super.dispose();
  }

  /// Entering full content with the earlier comments shown puts the
  /// parent's top at the pane's top.
  void _onPanesChanged() {
    final showsFullContent = widget.controller.showsFullContent;
    if (showsFullContent && !_showedFullContent && widget.earlier.shown) {
      _alignToTop(_parentKey);
    }
    _showedFullContent = showsFullContent;
  }

  /// From Peek: Split with the earlier comments. In Split: toggles them. In
  /// Read: toggles them in place, with Split the state to restore.
  /// Expanding outside Read brings the nearest ancestor to the pane's top;
  /// collapsing brings the parent's top there.
  void _toggleEarlier() {
    final panes = widget.controller;
    final earlier = widget.earlier;
    if (!panes.reading && panes.state == ContextPaneState.peek) {
      earlier.shown = true;
      panes.expand();
    } else {
      earlier.shown = !earlier.shown;
      if (!earlier.shown) {
        _alignToTop(_parentKey);
        return;
      }
      if (panes.reading) {
        panes.expand();
        return;
      }
    }
    _alignToTop(_nearestKey);
  }

  /// After the next layout, scrolls [target]'s top to the pane's top, as far
  /// as the scroll extent allows; a later request in the same frame wins.
  void _alignToTop(GlobalKey target) {
    final scheduled = _alignTarget != null;
    _alignTarget = target;
    if (scheduled) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final targetContext = _alignTarget?.currentContext;
      _alignTarget = null;
      if (mounted && targetContext != null) {
        Scrollable.ensureVisible(targetContext);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final comment = widget.comment;
    final controller = widget.controller;
    final earlier = widget.earlier;
    final images = commentImageLayout(comment);
    return ListenableBuilder(
      listenable: Listenable.merge([controller, earlier]),
      builder: (context, _) {
        final concealed = earlier.isConcealed(comment);
        final rowsShown =
            controller.showsFullContent &&
            earlier.shown &&
            earlier.ancestors.isNotEmpty;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (rowsShown)
              AncestorRows(
                earlier: earlier,
                community: widget.community,
                currentTime: widget.currentTime,
                nearestKey: _nearestKey,
              ),
            KeyedSubtree(
              key: _parentKey,
              child: ReplyAuthorRow(
                author: comment.author,
                createdAt: comment.createdAt,
                currentTime: widget.currentTime,
                onTap: widget.onAuthorTap,
                ringed: rowsShown,
                trailing: earlier.ancestors.isEmpty
                    ? null
                    : EarlierToggle(
                        count: earlier.ancestors.length,
                        expanded: rowsShown,
                        onTap: _toggleEarlier,
                      ),
              ),
            ),
            if (comment.isSensitive)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ReplyCommentBanner(
                  comment: comment,
                  community: widget.community,
                  concealed: concealed,
                  onToggle: () => earlier.toggleReveal(comment.uri),
                ),
              ),
            // Leave room for the Material selection handle on the last line.
            if (!controller.showsFullContent || !concealed)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: controller.showsFullContent
                    ? ReplyCommentBody(
                        comment: comment,
                        images: images,
                        revealedSpoilers: widget.revealedSpoilers,
                      )
                    : _PeekBody(
                        key: ValueKey(concealed),
                        comment: comment,
                        images: images,
                        controller: controller,
                        revealedSpoilers: widget.revealedSpoilers,
                        hasEarlier: earlier.ancestors.isNotEmpty,
                        concealed: concealed,
                      ),
              ),
          ],
        );
      },
    );
  }
}

/// The parent in Peek: its text clamped to 4 lines, faded when cut, and a
/// media label. A tap on the text, or the "Show full comment" action,
/// enters Split while Peek leaves something out; earlier comments are
/// always left out.
class _PeekBody extends StatefulWidget {
  const _PeekBody({
    required this.comment,
    required this.images,
    required this.controller,
    required this.revealedSpoilers,
    required this.hasEarlier,
    required this.concealed,
    super.key,
  });

  final CommentView comment;
  final ImageLayout images;
  final ReplyPaneController controller;
  final Set<String> revealedSpoilers;
  final bool hasEarlier;
  final bool concealed;

  @override
  State<_PeekBody> createState() => _PeekBodyState();
}

class _PeekBodyState extends State<_PeekBody>
    with PeekLeavesOutState<_PeekBody> {
  int get _imageCount =>
      widget.images.gallery.length + widget.images.placed.length;

  @override
  ReplyPaneController get paneController => widget.controller;

  @override
  bool get leavesOutBesidesText =>
      widget.concealed || _imageCount > 0 || widget.hasEarlier;

  bool get _showsText =>
      !widget.concealed &&
      widget.comment.content.isNotEmpty &&
      (widget.images.placed.isEmpty ||
          previewHasText(widget.comment.content, widget.images));

  @override
  void initState() {
    super.initState();
    // Text reports after its layout
    if (!_showsText) {
      WidgetsBinding.instance.addPostFrameCallback((_) => publishLeavesOut());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.concealed) {
      return const SizedBox.shrink();
    }
    final comment = widget.comment;
    final imageCount = _imageCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_showsText)
          PeekText(
            text: comment.content,
            facets: comment.contentFacets,
            images: widget.images,
            revealedSpoilers: widget.revealedSpoilers,
            clamped: clamped,
            onClampChanged: onTextLaidOut,
            expandAction: _showFullComment,
            onExpand: leavesOut ? widget.controller.expand : null,
          ),
        if (imageCount > 0)
          PeekMediaLabel(
            label: imageCountLabel(imageCount),
            expandAction: _showFullComment,
            onExpand: widget.controller.expand,
          ),
      ],
    );
  }
}
