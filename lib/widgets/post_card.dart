import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants/app_spacing.dart';
import '../models/moderation_subject_state.dart';
import '../models/post.dart';
import '../services/streamable_service.dart';
import '../theme/coves_palette.dart';
import '../utils/community_handle_utils.dart';
import '../utils/date_time_utils.dart';
import '../utils/image_decode_size.dart';
import '../utils/image_layout.dart';
import '../utils/post_detail_route.dart';
import 'bluesky_post_card.dart';
import 'bot_badge.dart';
import 'card_action_layout.dart';
import 'community_avatar.dart';
import 'community_software_logo.dart';
import 'external_link_bar.dart';
import 'image_viewer.dart';
import 'label_attribution.dart';
import 'media/media_aspect.dart';
import 'media/media_surface.dart';
import 'media/native_image_embed.dart';
import 'media/native_video_embed.dart';
import 'media/streamable_video_embed.dart';
import 'moderation/community_removal_notice.dart';
import 'post_card_actions.dart';
import 'rich_text_renderer.dart';
import 'sensitive_content.dart';
import 'separated_selection_area.dart';
import 'source_link_bar.dart';
import 'tappable_author.dart';
import 'tappable_community.dart';
import 'user_avatar.dart';

const _embedRadius = BorderRadius.all(Radius.circular(10));

/// The feed's bordered frame around an external embed's thumbnail.
BoxDecoration _embedFrame(CovesPalette palette) => BoxDecoration(
  borderRadius: _embedRadius,
  border: Border.fromBorderSide(BorderSide(color: palette.border, width: 0.75)),
);

/// Post card widget for displaying feed posts
///
/// Displays a post with:
/// - Community and author information
/// - Post title and text content
/// - Native image and video embeds
/// - External embed (link preview with image)
/// - Action buttons (share, comment, like)
///
/// The [currentTime] parameter allows passing the current time for
/// time-ago calculations, enabling:
/// - Periodic updates of time strings
/// - Deterministic testing without DateTime.now()
class PostCard extends StatefulWidget {
  const PostCard({
    required this.post,
    required this.sessionStamp,
    this.currentTime,
    this.showCommentButton = true,
    this.disableNavigation = false,
    this.showActions = true,
    this.showHeader = true,
    this.showBorder = true,
    this.showFullText = false,
    this.showAuthorFooter = false,
    this.showSources = false,
    this.textFontSize = 13.5,
    this.textLineHeight = 1.45,
    this.embedHeight = 180,
    this.titleFontSize = 16,
    this.titleFontWeight = FontWeight.w600,
    super.key,
  });

  /// The session key [post] was loaded under; see
  /// [PostCardActions.sessionStamp].
  final Object? sessionStamp;

  final FeedViewPost post;
  final DateTime? currentTime;
  final bool showCommentButton;
  final bool disableNavigation;
  final bool showActions;
  final bool showHeader;
  final bool showBorder;
  final bool showFullText;
  final bool showAuthorFooter;
  final bool showSources;
  final double textFontSize;
  final double textLineHeight;
  final double embedHeight;
  final double titleFontSize;
  final FontWeight titleFontWeight;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  /// The uri whose sensitive content the reader chose to reveal, if any.
  ///
  /// Held against the uri rather than as a bare flag because a feed recycles
  /// this element across posts: a different post arriving in the same slot
  /// must start concealed even when its predecessor was revealed.
  String? _revealedUri;

  /// The gallery page the reader swiped to, carried into the post detail.
  /// Not state: nothing here redraws when it changes.
  int _galleryIndex = 0;

  @override
  void didUpdateWidget(PostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Cleared explicitly on any uri change, so revealing A, scrolling to B
    // and coming back to A conceals A again.
    if (oldWidget.post.post.uri != widget.post.post.uri) {
      _revealedUri = null;
      _galleryIndex = 0;
    }
  }

  void _toggleReveal() {
    final uri = widget.post.post.uri;
    setState(() {
      _revealedUri = _revealedUri == uri ? null : uri;
    });
  }

  @override
  Widget build(BuildContext context) {
    return _PostCardContent(
      post: widget.post,
      currentTime: widget.currentTime,
      showCommentButton: widget.showCommentButton,
      disableNavigation: widget.disableNavigation,
      showActions: widget.showActions,
      showHeader: widget.showHeader,
      showBorder: widget.showBorder,
      showFullText: widget.showFullText,
      showAuthorFooter: widget.showAuthorFooter,
      showSources: widget.showSources,
      textFontSize: widget.textFontSize,
      textLineHeight: widget.textLineHeight,
      embedHeight: widget.embedHeight,
      titleFontSize: widget.titleFontSize,
      titleFontWeight: widget.titleFontWeight,
      concealed:
          widget.post.post.isSensitive && _revealedUri != widget.post.post.uri,
      onToggleReveal: _toggleReveal,
      sessionStamp: widget.sessionStamp,
      currentGalleryIndex: () => _galleryIndex,
      onGalleryPageChanged: (index) => _galleryIndex = index,
    );
  }
}

/// The card's rendering, split out so [PostCard] holds nothing but the
/// reveal state of the post it is currently showing.
class _PostCardContent extends StatelessWidget {
  const _PostCardContent({
    required this.post,
    required this.currentTime,
    required this.showCommentButton,
    required this.disableNavigation,
    required this.showActions,
    required this.showHeader,
    required this.showBorder,
    required this.showFullText,
    required this.showAuthorFooter,
    required this.showSources,
    required this.textFontSize,
    required this.textLineHeight,
    required this.embedHeight,
    required this.titleFontSize,
    required this.titleFontWeight,
    required this.concealed,
    required this.onToggleReveal,
    required this.sessionStamp,
    required this.currentGalleryIndex,
    required this.onGalleryPageChanged,
  });

  final FeedViewPost post;
  final DateTime? currentTime;
  final bool showCommentButton;
  final bool disableNavigation;
  final bool showActions;
  final bool showHeader;
  final bool showBorder;
  final bool showFullText;
  final bool showAuthorFooter;
  final bool showSources;
  final double textFontSize;
  final double textLineHeight;
  final double embedHeight;
  final double titleFontSize;
  final FontWeight titleFontWeight;

  /// Whether the post's content is currently hidden behind the reveal
  /// controls. Only ever true for a self-labelled post.
  final bool concealed;

  /// Flips the card's reveal state.
  final VoidCallback onToggleReveal;

  final Object? sessionStamp;

  /// The gallery page the reader is on. A function because a swipe doesn't
  /// rebuild the card, so a value captured at build time would be stale.
  final int Function() currentGalleryIndex;

  /// Records the gallery page after a swipe.
  final ValueChanged<int> onGalleryPageChanged;

  void _navigateToDetail(BuildContext context) {
    pushPostDetail(
      context,
      post: post,
      sessionStamp: sessionStamp,
      initialImageIndex: currentGalleryIndex(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sensitive = post.post.isSensitive;
    final images = imageLayout(
      post.post.embed,
      post.post.text,
      post.post.facets,
    );
    // While concealed the only media shown is the blurred stand-in for a
    // native image embed; every other embed is dropped entirely.
    final media = concealed
        ? _buildSensitivePlaceholder(images)
        : _buildMediaEmbed(context, images);
    final showsExternalLinkBar =
        !concealed && post.post.embed?.external != null;
    // The link preview block is the media of a plain link post. Alongside
    // native images the images are the media, and the link bar alone
    // carries the link.
    final showsExternalEmbed =
        showsExternalLinkBar &&
        post.post.embed is! ImagesWithAttachmentPostEmbed;
    final externalEmbed = post.post.embed?.external;
    // Plain external link posts with a thumbnail unify the thumbnail and link
    // footer into a single card instead of stacking two bordered boxes.
    final unifiesExternalLinkCard =
        showsExternalEmbed &&
        externalEmbed != null &&
        externalEmbed.thumb != null &&
        !StreamableVideoEmbed.isStreamableVideo(externalEmbed);
    final showsBlueskyEmbed =
        !concealed && post.post.embed?.blueskyPost != null;
    // A body of only placed images reads as a text card with no preview
    final showsText =
        !concealed &&
        post.post.text.isNotEmpty &&
        (showFullText ||
            images.placed.isEmpty ||
            previewHasText(post.post.text, images));
    // The Bluesky card shows the quoted text, so a title that only repeats
    // it is hidden while the card is visible.
    final showsTitle =
        post.post.title != null &&
        !(showsBlueskyEmbed && post.post.titleDuplicatesBlueskyEmbed);
    // Everything that can sit under the title and therefore needs the gap
    // after it: the reveal banner, native media, either embed card, or the
    // post text.
    final hasContentBelowTitle =
        sensitive ||
        media != null ||
        showsExternalEmbed ||
        showsBlueskyEmbed ||
        showsText;

    final palette = context.palette;

    return Container(
      decoration: BoxDecoration(
        color: palette.canvas,
        border: showBorder
            ? Border(bottom: BorderSide(color: palette.hairline, width: 0.5))
            : null,
      ),
      child: CardActionLayout(
        actions: showActions
            ? PostCardActions(
                post: post,
                showCommentButton: showCommentButton,
                sessionStamp: sessionStamp,
                currentGalleryIndex: currentGalleryIndex,
              )
            : null,
        padding: EdgeInsets.fromLTRB(
          AppSpacing.contentInset,
          AppSpacing.cardVertical,
          AppSpacing.contentInset,
          showActions ? AppSpacing.xxs : AppSpacing.cardVertical,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Community and author info
            if (showHeader) ...[
              ContentOnlySelectionExclusion(
                child: Row(
                  children: [
                    // Community avatar (tappable for community navigation).
                    // Hidden from screen readers: the community name link
                    // beside it does the same thing.
                    ExcludeSemantics(
                      child: TappableCommunity(
                        communityDid: post.post.community.did,
                        child: CommunityAvatar(
                          name: post.post.community.name,
                          avatarUrl: post.post.community.avatar,
                          size: 24,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Community handle with styled parts (tappable)
                          TappableCommunity(
                            communityDid: post.post.community.did,
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: _buildCommunityHandle(
                                    palette,
                                    post.post.community,
                                  ),
                                ),
                                CommunitySoftwareLogo(
                                  software: post.post.community.originSoftware,
                                  size: 15,
                                ),
                              ],
                            ),
                          ),
                          // Author handle (tappable for profile navigation)
                          TappableAuthor(
                            authorDid: post.post.author.did,
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    '@${post.post.author.handle}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: palette.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                if (post.post.author.aggregator)
                                  const BotBadge(size: 12),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Time ago
                    Text(
                      DateTimeUtils.formatTimeAgo(
                        post.post.createdAt,
                        currentTime: currentTime,
                      ),
                      style: TextStyle(color: palette.textMeta, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],

            // Post content - title and text are clickable, embed handles
            // its own taps
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Author info (shown in detail view, above title)
                if (showAuthorFooter)
                  ContentOnlySelectionExclusion(
                    child: _buildAuthorFooter(context, palette),
                  ),

                // The author's notice that community moderators removed it.
                if (post.post.communityRemoval case final removal?) ...[
                  ContentOnlySelectionExclusion(
                    child: CommunityRemovalNotice(removal: removal),
                  ),
                  const SizedBox(height: 8),
                ],

                // Title and text wrapped in InkWell for navigation
                if (!disableNavigation && (showsTitle || showsText))
                  InkWell(
                    onTap: () => _navigateToDetail(context),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Post title
                        if (showsTitle) ...[
                          Text(
                            post.post.title!,
                            style: TextStyle(
                              color: palette.textPrimary,
                              fontSize: titleFontSize,
                              fontWeight: titleFontWeight,
                              height: 1.28,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ],

                        // Spacing after title
                        if (showsTitle && hasContentBelowTitle)
                          const SizedBox(height: 8),
                      ],
                    ),
                  )
                else
                // Title when navigation is disabled
                if (showsTitle) ...[
                  Text(
                    post.post.title!,
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: titleFontSize,
                      fontWeight: titleFontWeight,
                      height: 1.28,
                      letterSpacing: -0.2,
                    ),
                  ),
                  if (hasContentBelowTitle) const SizedBox(height: 8),
                ],

                // Reveal control for a self-labelled post, directly under
                // the title so the reader sees why the content is missing.
                if (sensitive) ...[
                  ContentOnlySelectionExclusion(
                    child: SensitiveContentBanner(
                      concealed: concealed,
                      onToggle: onToggleReveal,
                    ),
                  ),
                  ContentOnlySelectionExclusion(
                    child: LabelAttributionLines(
                      subject: StrongRef(
                        uri: post.post.uri,
                        cid: post.post.cid,
                      ),
                      authorDid: post.post.author.did,
                      selfLabels: post.post.record?.labels ?? const [],
                      contentLabels:
                          post.post.moderation?.contentLabels ?? const [],
                      community: post.post.community,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],

                // Native image/video embed
                if (media != null) ...[
                  ContentOnlySelectionExclusion(child: media),
                  const SizedBox(height: 8),
                ],

                // Embed thumbnail (or unified link card when thumbnail present)
                if (showsExternalEmbed) ...[
                  ContentOnlySelectionExclusion(
                    child: _buildExternalEmbed(
                      context,
                      post.post.embed!.external!,
                      includeFooter: unifiesExternalLinkCard,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],

                // Bluesky post embed
                if (showsBlueskyEmbed) ...[
                  ContentOnlySelectionExclusion(
                    child: BlueskyPostCard(
                      embed: post.post.embed!.blueskyPost!,
                      currentTime: currentTime,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],

                // Post text (clickable for navigation)
                if (showsText) ...[
                  if (!disableNavigation)
                    InkWell(
                      onTap: () => _navigateToDetail(context),
                      child: _buildTextContent(palette, images),
                    )
                  else
                    _buildTextContent(palette, images),
                ],
              ],
            ),

            // Standalone external link bar (when not already unified inside
            // the link preview card above)
            if (showsExternalLinkBar && !unifiesExternalLinkCard) ...[
              const SizedBox(height: 8),
              ContentOnlySelectionExclusion(
                child: ExternalLinkBar(embed: post.post.embed!.external!),
              ),
            ],

            // Sources section (for megathreads, shown in detail view)
            if (showSources &&
                !concealed &&
                post.post.embed?.external?.sources != null &&
                post.post.embed!.external!.sources!.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Sources',
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              ...post.post.embed!.external!.sources!.map(
                (source) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: SourceLinkBar(source: source),
                ),
              ),
            ],

            // Reduced spacing before action buttons
            if (showActions) const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }

  /// Builds the text content with appropriate styling
  Widget _buildTextContent(CovesPalette palette, ImageLayout images) {
    if (showFullText) {
      // Detail view: no container, better readability
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: RichTextRenderer(
          text: post.post.text,
          facets: post.post.facets,
          images: images,
          style: TextStyle(
            color: palette.textPrimary,
            fontSize: textFontSize,
            height: textLineHeight,
          ),
        ),
      );
    } else {
      // Feed view: clean borderless preview directly on the canvas
      return RichTextRenderer(
        text: post.post.text,
        facets: post.post.facets,
        images: images,
        style: TextStyle(
          color: palette.textPrimary,
          fontSize: textFontSize,
          height: textLineHeight,
        ),
        maxLines: 5,
        overflow: TextOverflow.ellipsis,
      );
    }
  }

  /// Builds the blurred stand-in for a concealed native image embed.
  ///
  /// Only native images get one: a video, link or quote block shows nothing
  /// of the post on its own, so concealing it leaves nothing to stand in for.
  Widget? _buildSensitivePlaceholder(ImageLayout layout) {
    final images = switch (post.post.embed) {
      ImagesPostEmbed(:final images) => images,
      ImagesWithAttachmentPostEmbed(:final images) => images,
      _ => null,
    };
    if (images == null) {
      return null;
    }

    // Stands in for the revealed block, which shows only the unplaced images,
    // so its box matches that block's and the card does not jump on reveal.
    // With every image placed there is no block; the first image stands in.
    return SensitiveImagePlaceholder(
      image: layout.gallery.isNotEmpty ? layout.gallery.first : images.first,
      bounds: layout.gallery.length == 1
          ? kFeedSingleRatioBounds
          : kFeedRatioBounds,
      onReveal: onToggleReveal,
    );
  }

  /// Builds the native media block for image and video embeds.
  ///
  /// Returns null when there is nothing renderable — no embed, an unknown
  /// `$type`, an unhydrated record shape whose blobs never resolved, or
  /// images that are all placed in the body — so the card falls back to text
  /// rather than showing an empty frame.
  Widget? _buildMediaEmbed(BuildContext context, ImageLayout images) {
    return switch (post.post.embed) {
      ImagesPostEmbed() || ImagesWithAttachmentPostEmbed()
          when images.gallery.isNotEmpty =>
        _buildImagesEmbed(context, images.gallery),
      final VideoPostEmbed video => _buildVideoEmbed(context, video),
      _ => null,
    };
  }

  /// Builds the images block at full card width: one image on its own, or a
  /// swipeable gallery with page dots. Tapping opens the fullscreen viewer
  /// at the image on screen — the rest of the card still navigates to the
  /// post.
  ///
  /// With navigation off there is nothing to activate, and the block drops
  /// its button semantics along with the handler; a gallery still swipes.
  Widget _buildImagesEmbed(BuildContext context, List<EmbedImage> images) {
    if (images.length == 1) {
      return NativeImageThumb(
        images: images,
        keyPrefix: 'post',
        bounds: kFeedSingleRatioBounds,
        onTap: disableNavigation
            ? null
            : () => ImageViewer.open(context, images),
      );
    }

    return NativeImageGallery(
      // Keyed by post so a recycled card's gallery starts over exactly when
      // the card's recorded page resets.
      key: ValueKey(post.post.uri),
      images: images,
      keyPrefix: 'post',
      bounds: kFeedRatioBounds,
      fill: kFeedMediaFill,
      source: MediaImageSource.thumb,
      initialIndex: currentGalleryIndex(),
      onPageChanged: onGalleryPageChanged,
      onOpen: disableNavigation
          ? null
          : (index) => ImageViewer.open(context, images, initialIndex: index),
    );
  }

  /// Builds the video block: thumbnail or dark placeholder, a play overlay,
  /// and the duration when the record carried one.
  ///
  /// Media plays in place even when [disableNavigation] is set — it is
  /// playback, not navigation.
  Widget _buildVideoEmbed(BuildContext context, VideoPostEmbed embed) {
    return NativeVideoEmbed(embed: embed, keyPrefix: 'post');
  }

  /// Builds the external embed block: a Streamable poster the user can play
  /// in place, or a plain link thumbnail (optionally unified with its link bar
  /// footer) that opens the post.
  Widget _buildExternalEmbed(
    BuildContext context,
    ExternalEmbed embed, {
    bool includeFooter = false,
  }) {
    if (StreamableVideoEmbed.isStreamableVideo(embed)) {
      return StreamableVideoEmbed(
        embed: embed,
        streamableService: context.read<StreamableService>(),
        height: embedHeight,
        frameDecoration: _embedFrame(context.palette),
      );
    }

    return _LinkThumbnail(
      embed: embed,
      includeFooter: includeFooter,
      onTap: disableNavigation ? null : () => _navigateToDetail(context),
    );
  }

  /// Builds the community handle with styled parts (name + instance)
  Widget _buildCommunityHandle(CovesPalette palette, CommunityRef community) {
    final displayHandle = CommunityHandleUtils.resolveDisplayHandle(
      name: community.name,
      origin: community.origin,
      handle: community.handle,
    );

    // Fallback to raw handle or name if no display form can be resolved
    if (displayHandle == null) {
      return Text(
        community.handle ?? community.name,
        style: TextStyle(
          color: palette.community,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      );
    }

    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: displayHandle.namePart,
            style: TextStyle(
              color: palette.community,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          TextSpan(
            text: displayHandle.instancePart,
            style: TextStyle(color: palette.textMeta, fontSize: 13),
          ),
        ],
      ),
    );
  }

  /// Builds author footer with avatar, handle, and timestamp
  Widget _buildAuthorFooter(BuildContext context, CovesPalette palette) {
    final author = post.post.author;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(
        children: [
          // Author avatar and handle (tappable for profile navigation)
          Flexible(
            child: TappableAuthor(
              authorDid: author.did,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Author avatar (circular, small)
                  UserAvatar(
                    name: author.displayName ?? author.handle,
                    did: author.did,
                    avatarUrl: author.avatar,
                    size: 20,
                  ),
                  const SizedBox(width: 8),

                  // Author handle
                  Flexible(
                    child: Text(
                      '@${author.handle}',
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontSize: 13,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (author.aggregator) const BotBadge(size: 13),
                ],
              ),
            ),
          ),

          const SizedBox(width: 8),

          // Timestamp
          Text(
            DateTimeUtils.formatTimeAgo(
              post.post.createdAt,
              currentTime: currentTime,
            ),
            style: TextStyle(color: palette.textMeta, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

/// A plain external-link preview: the embed's thumbnail in the feed's
/// bordered frame, opening the post when tapped.
///
/// Streamable videos take a different path — see [StreamableVideoEmbed],
/// which plays in place instead of navigating.
class _LinkThumbnail extends StatelessWidget {
  const _LinkThumbnail({
    required this.embed,
    this.includeFooter = false,
    this.onTap,
  });

  final ExternalEmbed embed;
  final bool includeFooter;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // Hide the embed area when there is no thumbnail to show.
    final thumb = embed.thumb;
    if (thumb == null) {
      return const SizedBox.shrink();
    }

    final palette = context.palette;

    Widget image = AspectRatio(
      aspectRatio: 16 / 9,
      child: CachedNetworkImage(
        imageUrl: thumb,
        // Link thumbnails can be full-size originals from the linked site.
        memCacheWidth: fullWidthDecodeWidth(context),
        fit: BoxFit.cover,
        // Disable fade animation to prevent scroll jitter from height changes
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholder: (context, url) =>
            const MediaFill(icon: Icons.image_outlined),
        errorWidget: (context, url, error) {
          if (kDebugMode) {
            debugPrint('❌ Image load error: $error');
            debugPrint('URL: $url');
          }
          return ColoredBox(
            color: palette.canvas,
            child: Icon(Icons.broken_image, color: palette.border, size: 48),
          );
        },
      ),
    );

    if (onTap != null) {
      image = GestureDetector(onTap: onTap, child: image);
    }

    return DecoratedBox(
      decoration: _embedFrame(palette),
      position: DecorationPosition.foreground,
      child: ClipRRect(
        borderRadius: _embedRadius,
        child: includeFooter
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  image,
                  ExternalLinkBar(embed: embed, embedded: true),
                ],
              )
            : image,
      ),
    );
  }
}
