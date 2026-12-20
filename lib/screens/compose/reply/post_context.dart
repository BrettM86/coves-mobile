import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../constants/app_spacing.dart';
import '../../../models/moderation_subject_state.dart';
import '../../../models/post.dart';
import '../../../theme/coves_palette.dart';
import '../../../utils/image_layout.dart';
import '../../../widgets/detailed_post_view.dart';
import '../../../widgets/label_attribution.dart';
import '../../../widgets/post_card.dart';
import '../../../widgets/sensitive_content.dart';
import '../../../widgets/separated_selection_area.dart';
import 'peek_parts.dart';
import 'reply_layout.dart';

const _showFullPost = CustomSemanticsAction(label: 'Show full post');

/// The post being replied to in the reply screen's context pane: in Peek
/// its author row, title and text clamped to 4 lines, or a media label; in
/// Split and Read the full [PostCard]. The screen owns the reveal and the
/// revealed spoilers, so both hold across the states.
class PostContext extends StatelessWidget {
  const PostContext({
    required this.post,
    required this.controller,
    required this.revealed,
    required this.revealedSpoilers,
    required this.currentTime,
    required this.onAuthorTap,
    super.key,
  });

  final FeedViewPost post;
  final ReplyPaneController controller;

  /// Whether the reader revealed the post's sensitive content.
  final ValueNotifier<bool> revealed;
  final Set<String> revealedSpoilers;
  final ValueListenable<DateTime?> currentTime;
  final VoidCallback onAuthorTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([controller, revealed]),
      builder: (context, _) {
        if (controller.showsFullContent) {
          // Match Peek's clearance for the last line's selection handles.
          return Padding(
            padding: const EdgeInsets.only(
              bottom: 24 - AppSpacing.cardVertical,
            ),
            child: ValueListenableBuilder<DateTime?>(
              valueListenable: currentTime,
              builder: (context, now, _) => PostCard(
                post: post,
                // The parent post is shown for context only: no admin tools.
                sessionStamp: null,
                currentTime: now,
                showCommentButton: false,
                disableNavigation: true,
                showActions: false,
                showBorder: false,
                showFullText: true,
                embedHeight: 280,
                showAuthorDisplayName: true,
                revealed: revealed.value,
                onRevealChanged: (value) => revealed.value = value,
                revealedSpoilers: revealedSpoilers,
              ),
            ),
          );
        }
        return _PostPeek(
          post: post.post,
          controller: controller,
          concealed: post.post.isSensitive && !revealed.value,
          onToggleReveal: () => revealed.value = !revealed.value,
          revealedSpoilers: revealedSpoilers,
          currentTime: currentTime,
          onAuthorTap: onAuthorTap,
        );
      },
    );
  }
}

/// The post in Peek: the author row, the title unless it repeats the shown
/// Bluesky post, the reveal banner of a sensitive post, then the text
/// clamped to 4 lines or, with no title or text, a one-line media label.
/// No media is drawn.
class _PostPeek extends StatefulWidget {
  const _PostPeek({
    required this.post,
    required this.controller,
    required this.concealed,
    required this.onToggleReveal,
    required this.revealedSpoilers,
    required this.currentTime,
    required this.onAuthorTap,
  });

  final PostView post;
  final ReplyPaneController controller;
  final bool concealed;
  final VoidCallback onToggleReveal;
  final Set<String> revealedSpoilers;
  final ValueListenable<DateTime?> currentTime;
  final VoidCallback onAuthorTap;

  @override
  State<_PostPeek> createState() => _PostPeekState();
}

class _PostPeekState extends State<_PostPeek>
    with PeekLeavesOutState<_PostPeek> {
  @override
  ReplyPaneController get paneController => widget.controller;

  @override
  bool get leavesOutBesidesText {
    final embed = widget.post.embed;
    return widget.concealed || (embed != null && embed is! UnknownPostEmbed);
  }

  late ImageLayout _images = _layoutImages();

  ImageLayout _layoutImages() =>
      imageLayout(widget.post.embed, widget.post.text, widget.post.facets);

  /// PostCard's rule: a body of only placed images has no preview text.
  bool get _hasPreviewText =>
      widget.post.text.isNotEmpty &&
      (_images.placed.isEmpty || previewHasText(widget.post.text, _images));

  bool get _showsText => !widget.concealed && _hasPreviewText;

  @override
  void initState() {
    super.initState();
    _publishWithoutText();
  }

  @override
  void didUpdateWidget(_PostPeek oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post != widget.post) {
      _images = _layoutImages();
    }
    if (oldWidget.concealed != widget.concealed) {
      _publishWithoutText();
    }
  }

  /// Publishes after the frame when no text will report its layout.
  void _publishWithoutText() {
    if (!_showsText) {
      clamped = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => publishLeavesOut());
    }
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final concealed = widget.concealed;
    final title = post.title;
    // PostCard's rule: the Bluesky card shows the quoted text, so a title
    // that only repeats it is hidden while the card would show
    final showsTitle =
        title != null &&
        !(!concealed &&
            post.embed?.blueskyPost != null &&
            post.titleDuplicatesBlueskyEmbed);
    final mediaLabel = !concealed && !showsTitle && !_hasPreviewText
        ? _mediaLabel(post.embed)
        : null;
    final parts = [
      if (showsTitle)
        Text(title, style: DetailedPostView.titleStyle(context.palette)),
      if (post.isSensitive) ...[
        ContentOnlySelectionExclusion(
          child: SensitiveContentBanner(
            concealed: concealed,
            onToggle: widget.onToggleReveal,
          ),
        ),
        ContentOnlySelectionExclusion(
          child: LabelAttributionLines(
            subject: StrongRef(uri: post.uri, cid: post.cid),
            authorDid: post.author.did,
            selfLabels: post.record?.labels ?? const [],
            contentLabels: post.moderation?.contentLabels ?? const [],
            community: post.community,
          ),
        ),
      ],
      if (_showsText)
        PeekText(
          text: post.text,
          style: DetailedPostView.bodyStyle(context.palette),
          facets: post.facets,
          images: _images,
          revealedSpoilers: widget.revealedSpoilers,
          clamped: clamped,
          onClampChanged: onTextLaidOut,
          expandAction: _showFullPost,
          onExpand: leavesOut ? widget.controller.expand : null,
        ),
      if (mediaLabel != null)
        PeekMediaLabel(
          label: mediaLabel,
          expandAction: _showFullPost,
          onExpand: widget.controller.expand,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReplyAuthorRow(
          author: post.author,
          createdAt: post.createdAt,
          currentTime: widget.currentTime,
          onTap: widget.onAuthorTap,
        ),
        // Room under the last line for a Material selection handle, which
        // hides when it would overhang the pane
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < parts.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                parts[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// The one-line stand-in for a post's media in Peek.
String? _mediaLabel(PostEmbed? embed) => switch (embed) {
  ImagesPostEmbed(:final images) || ImagesWithAttachmentPostEmbed(:final images)
      when images.isNotEmpty =>
    images.length == 1 ? 'Image' : '${images.length} images',
  VideoPostEmbed() => 'Video',
  _ when embed?.external != null => 'Link',
  _ when embed?.blueskyPost != null => 'Bluesky post',
  _ => null,
};
