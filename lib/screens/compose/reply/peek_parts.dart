import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../models/comment.dart';
import '../../../models/moderation_subject_state.dart';
import '../../../models/post.dart';
import '../../../theme/coves_palette.dart';
import '../../../utils/date_time_utils.dart';
import '../../../utils/image_layout.dart';
import '../../../widgets/app_touch_target.dart';
import '../../../widgets/image_viewer.dart';
import '../../../widgets/label_attribution.dart';
import '../../../widgets/media/media_aspect.dart';
import '../../../widgets/media/media_surface.dart';
import '../../../widgets/media/native_image_embed.dart';
import '../../../widgets/rich_text_renderer.dart';
import '../../../widgets/sensitive_content.dart';
import '../../../widgets/separated_selection_area.dart';
import '../../../widgets/user_avatar.dart';
import 'reply_layout.dart';

const _contextFontSize = 14.0;

/// The parent's body text in the reply screen's context pane.
TextStyle replyContextBodyStyle(BuildContext context) => TextStyle(
  color: context.palette.textPrimary,
  fontSize: _contextFontSize,
  height: 1.4,
);

/// Secondary text in the context pane: the time and media labels.
TextStyle replyContextSecondaryStyle(BuildContext context) =>
    replyContextBodyStyle(context).copyWith(color: context.palette.textMeta);

/// Author names in the context pane.
TextStyle replyContextNameStyle(BuildContext context) =>
    replyContextBodyStyle(context).copyWith(fontWeight: FontWeight.w600);

const _authorRowPadding = 8.0;

/// The size of the avatars in the context pane.
const replyContextAvatarSize = 24.0;

/// [author]'s label on the reply screen: the display name, else `@handle`.
String replyAuthorName(AuthorView author) {
  final displayName = author.displayName;
  return displayName != null && displayName.trim().isNotEmpty
      ? displayName
      : '@${author.handle}';
}

/// "1 image" or "N images".
String imageCountLabel(int count) => count == 1 ? '1 image' : '$count images';

/// A non-selectable way to expand Peek even when there's no body text.
class PeekMediaLabel extends StatelessWidget {
  const PeekMediaLabel({
    required this.label,
    required this.expandAction,
    required this.onExpand,
    super.key,
  });

  final String label;
  final CustomSemanticsAction expandAction;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) => ContentOnlySelectionExclusion(
    child: Semantics(
      container: true,
      button: true,
      onTap: onExpand,
      customSemanticsActions: {expandAction: onExpand},
      child: InkWell(
        excludeFromSemantics: true,
        onTap: onExpand,
        child: AppTouchTarget(
          alignment: AlignmentDirectional.centerStart,
          child: Text(label, style: replyContextSecondaryStyle(context)),
        ),
      ),
    ),
  );
}

/// "· 5h": the time since [createdAt], as of [currentTime].
class ReplyTimeAgo extends StatelessWidget {
  const ReplyTimeAgo({
    required this.createdAt,
    required this.currentTime,
    super.key,
  });

  final DateTime createdAt;
  final ValueListenable<DateTime?> currentTime;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DateTime?>(
      valueListenable: currentTime,
      builder: (context, now, _) => Text(
        '· ${DateTimeUtils.formatTimeAgo(createdAt, currentTime: now)}',
        maxLines: 1,
        style: replyContextSecondaryStyle(context),
      ),
    );
  }
}

/// The parent's avatar, name (display name, else `@handle`) and time, then
/// [trailing] at the row's end; not selectable, and a tap on it outside
/// [trailing] only runs [onTap]. With [ringed] an accent ring marks the
/// avatar as the comment being replied to.
class ReplyAuthorRow extends StatelessWidget {
  const ReplyAuthorRow({
    required this.author,
    required this.createdAt,
    required this.currentTime,
    required this.onTap,
    this.ringed = false,
    this.trailing,
    super.key,
  });

  final AuthorView? author;
  final DateTime createdAt;
  final ValueListenable<DateTime?> currentTime;
  final VoidCallback onTap;
  final bool ringed;

  /// Pads itself to the row's end.
  final Widget? trailing;

  /// The row's height at [textScaler].
  static double height(TextScaler textScaler) =>
      2 * _authorRowPadding +
      math.max(
        replyContextAvatarSize,
        textScaler.scale(_contextFontSize) * 1.4,
      );

  @override
  Widget build(BuildContext context) {
    final author = this.author;
    final trailing = this.trailing;
    return ContentOnlySelectionExclusion(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: Padding(
          key: const ValueKey('replyParentAuthorRow'),
          padding: const EdgeInsets.only(left: 16),
          child: LayoutBuilder(
            builder: (context, space) => Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      0,
                      _authorRowPadding,
                      trailing == null ? 16 : 0,
                      _authorRowPadding,
                    ),
                    child: Row(
                      children: [
                        if (author != null) ...[
                          _avatar(context, author),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              replyAuthorName(author),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: replyContextNameStyle(context),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        // Keep a name visible even with large metadata.
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: space.maxWidth * .22,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: ReplyTimeAgo(
                              createdAt: createdAt,
                              currentTime: currentTime,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (trailing != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: space.maxWidth * .46),
                    child: trailing,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _avatar(BuildContext context, AuthorView author) {
    final avatar = UserAvatar(
      name: replyAuthorName(author),
      did: author.did,
      avatarUrl: author.avatar,
      size: replyContextAvatarSize,
    );
    if (!ringed) {
      return avatar;
    }
    // Drawn over the avatar's edge, so the row keeps its height
    return DecoratedBox(
      key: const ValueKey('replyParentAvatarRing'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: context.palette.accent, width: 2),
      ),
      child: avatar,
    );
  }
}

/// The same reveal control and label sources as `CommentCard`, outside
/// the selectable body in every pane mode.
class ReplyCommentBanner extends StatelessWidget {
  const ReplyCommentBanner({
    required this.comment,
    required this.concealed,
    required this.onToggle,
    this.community,
    super.key,
  });

  final CommentView comment;
  final CommunityRef? community;
  final bool concealed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => ContentOnlySelectionExclusion(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SensitiveContentBanner(concealed: concealed, onToggle: onToggle),
        LabelAttributionLines(
          subject: StrongRef(uri: comment.uri, cid: comment.cid),
          authorDid: comment.author?.did,
          selfLabels: parseSelfLabels(comment.record?.labels),
          contentLabels: comment.moderation?.contentLabels ?? const [],
          community: community,
        ),
        if (!concealed) const SizedBox(height: 8),
      ],
    ),
  );
}

/// A comment's whole text and its images as `CommentCard` renders them:
/// placed images in the text, the others in a gallery after it.
class ReplyCommentBody extends StatelessWidget {
  const ReplyCommentBody({
    required this.comment,
    required this.images,
    required this.revealedSpoilers,
    super.key,
  });

  final CommentView comment;
  final ImageLayout images;
  final Set<String> revealedSpoilers;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (comment.content.isNotEmpty)
          RichTextRenderer(
            text: comment.content,
            facets: comment.contentFacets,
            images: images,
            style: replyContextBodyStyle(context),
            revealedSpoilers: revealedSpoilers,
          ),
        // Unplaced images after the body, as CommentCard draws them
        if (images.gallery.isNotEmpty) ...[
          const SizedBox(height: 8),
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
                initialIndex: images.openPlaced.length + index,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// [comment]'s images, as `CommentCard` lays them out.
ImageLayout commentImageLayout(CommentView comment) => imageLayout(
  // Comments only ever carry a plain images embed
  comment.parsedEmbed is ImagesPostEmbed ? comment.parsedEmbed : null,
  comment.content,
  comment.contentFacets,
);

/// The parent's text in Peek: clamped to 4 lines and faded when cut. While
/// [onExpand] is set, a tap on the text or the [expandAction] runs it;
/// links, mentions and spoilers keep their own taps. Reports after each
/// layout whether the text was cut through [onClampChanged].
class PeekText extends StatelessWidget {
  const PeekText({
    required this.text,
    this.style,
    required this.facets,
    required this.images,
    required this.revealedSpoilers,
    required this.clamped,
    required this.onClampChanged,
    required this.expandAction,
    required this.onExpand,
    super.key,
  });

  final String text;
  final TextStyle? style;
  final List<RichTextFacet>? facets;
  final ImageLayout images;
  final Set<String> revealedSpoilers;

  /// Whether the last layout cut the text; draws the fade.
  final bool clamped;
  final ValueChanged<bool> onClampChanged;
  final CustomSemanticsAction expandAction;
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context) {
    final onExpand = this.onExpand;
    return Semantics(
      container: true,
      customSemanticsActions: onExpand != null
          ? {expandAction: onExpand}
          : null,
      child: GestureDetector(
        excludeFromSemantics: true,
        onTap: onExpand,
        child: Stack(
          children: [
            _ClampReporter(
              onLayout: onClampChanged,
              child: RichTextRenderer(
                text: text,
                facets: facets,
                images: images,
                style: style ?? replyContextBodyStyle(context),
                maxLines: 4,
                overflow: TextOverflow.clip,
                revealedSpoilers: revealedSpoilers,
              ),
            ),
            if (clamped)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 24,
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: const ValueKey('replyContextFade'),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          context.palette.canvas.withValues(alpha: 0),
                          context.palette.canvas,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A Peek body's bookkeeping: whether its [PeekText] was cut, and
/// publishing to [paneController]'s `peekLeavesOut` whether Peek leaves
/// anything out.
mixin PeekLeavesOutState<T extends StatefulWidget> on State<T> {
  /// Whether the last layout cut the text.
  bool clamped = false;

  ReplyPaneController get paneController;

  /// Whether Peek leaves anything out other than cut text.
  bool get leavesOutBesidesText;

  bool get leavesOut => clamped || leavesOutBesidesText;

  /// Tells the pane whether Peek leaves anything out.
  void publishLeavesOut() {
    if (mounted) {
      paneController.peekLeavesOut.value = leavesOut;
    }
  }

  /// For [PeekText.onClampChanged]: records the cut and publishes after
  /// the frame, as layout can't rebuild.
  ValueChanged<bool> get onTextLaidOut => _onTextLaidOut;

  void _onTextLaidOut(bool cut) {
    if (cut == clamped &&
        paneController.peekLeavesOut.value == (cut || leavesOutBesidesText)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (cut != clamped) {
        setState(() => clamped = cut);
      }
      publishLeavesOut();
    });
  }
}

/// Reports after each layout whether the text under it was cut by its line
/// limit.
class _ClampReporter extends SingleChildRenderObjectWidget {
  const _ClampReporter({required this.onLayout, required super.child});

  final ValueChanged<bool> onLayout;

  @override
  _RenderClampReporter createRenderObject(BuildContext context) =>
      _RenderClampReporter(onLayout);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderClampReporter renderObject,
  ) {
    renderObject.onLayout = onLayout;
  }
}

class _RenderClampReporter extends RenderProxyBox {
  _RenderClampReporter(this.onLayout);

  ValueChanged<bool> onLayout;

  @override
  void performLayout() {
    super.performLayout();
    onLayout(_exceedsMaxLines(this));
  }

  static bool _exceedsMaxLines(RenderObject node) {
    if (node is RenderParagraph) {
      return node.didExceedMaxLines;
    }
    var exceeds = false;
    node.visitChildren((child) {
      exceeds = exceeds || _exceedsMaxLines(child);
    });
    return exceeds;
  }
}
