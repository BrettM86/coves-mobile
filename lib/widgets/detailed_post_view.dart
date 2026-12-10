import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants/app_colors.dart';
import '../models/moderation_subject_state.dart';
import '../models/post.dart';
import '../services/streamable_service.dart';
import '../utils/date_time_utils.dart';
import '../utils/image_decode_size.dart';
import '../utils/image_layout.dart';
import '../utils/url_display.dart';
import '../utils/url_launcher.dart';
import '../utils/url_policy.dart';
import 'bluesky_post_card.dart';
import 'bot_badge.dart';
import 'external_link_bar.dart';
import 'image_viewer.dart';
import 'label_attribution.dart';
import 'media/favicon.dart';
import 'media/media_aspect.dart';
import 'media/media_surface.dart';
import 'media/native_image_embed.dart';
import 'media/native_video_embed.dart';
import 'media/streamable_video_embed.dart';
import 'moderation/community_removal_notice.dart';
import 'rich_text_renderer.dart';
import 'sensitive_content.dart';
import 'separated_selection_area.dart';
import 'source_link_bar.dart';
import 'tappable_author.dart';
import 'user_avatar.dart';

/// Social media style post detail view inspired by Reddit's clean,
/// content-first design.
///
/// Features:
/// - Compact author row with avatar, handle, and timestamp
/// - Content-first layout with minimal decoration
/// - Full-width media that fills available space
/// - Clean sans-serif typography throughout
/// - Subtle card backgrounds for embedded content
class DetailedPostView extends StatefulWidget {
  const DetailedPostView({
    required this.post,
    this.currentTime,
    this.showSources = true,
    this.initialImageIndex = 0,
    this.onImagePageChanged,
    super.key,
  });

  final FeedViewPost post;
  final DateTime? currentTime;
  final bool showSources;

  /// The gallery page to open on.
  final int initialImageIndex;

  /// Called with the gallery page after each swipe, so an owner that
  /// outlives this view can reopen it on the same page.
  final ValueChanged<int>? onImagePageChanged;

  @override
  State<DetailedPostView> createState() => _DetailedPostViewState();
}

class _DetailedPostViewState extends State<DetailedPostView> {
  // External-embed carousel state. The native gallery owns its own
  // controller (see NativeImageGallery); this pair belongs to the legacy
  // external#view carousel only.
  int _currentImageIndex = 0;
  final PageController _imagePageController = PageController();

  /// The uri whose sensitive content the reader chose to reveal, if any.
  ///
  /// Held against the uri rather than as a bare flag because this State is
  /// reused across posts: a different post must start concealed even when
  /// its predecessor was revealed.
  String? _revealedUri;

  @override
  void didUpdateWidget(DetailedPostView oldWidget) {
    super.didUpdateWidget(oldWidget);

    // This State is reused when the same slot renders a different post, so
    // carousel position has to be rewound by hand. Resetting the index alone
    // is not enough: the controller would keep the previous post's page on
    // screen while the indicator and the tap target both said page one.
    if (oldWidget.post.post.uri != widget.post.post.uri) {
      _currentImageIndex = 0;
      if (_imagePageController.hasClients) {
        _imagePageController.jumpToPage(0);
      }
      // Cleared explicitly, so revealing A, moving to B and coming back to A
      // conceals A again.
      _revealedUri = null;
    }
  }

  @override
  void dispose() {
    _imagePageController.dispose();
    super.dispose();
  }

  /// Whether the post's content is currently hidden behind the reveal
  /// controls. Only ever true for a self-labelled post.
  bool get _concealed =>
      widget.post.post.isSensitive && _revealedUri != widget.post.post.uri;

  void _toggleReveal() {
    final uri = widget.post.post.uri;
    final concealing = _revealedUri == uri;
    setState(() {
      _revealedUri = concealing ? null : uri;
      // Concealing unmounts the external carousel, which remounts on page
      // one when shown again. Without this the indicator would keep counting
      // from the page the reader had left it on.
      if (concealing) {
        _currentImageIndex = 0;
        if (_imagePageController.hasClients) {
          _imagePageController.jumpToPage(0);
        }
      }
    });
  }

  /// The native gallery images, from an images embed or an images embed
  /// with an attachment; null for every other embed.
  List<EmbedImage>? get _nativeImages => switch (widget.post.post.embed) {
    ImagesPostEmbed(:final images) => images,
    ImagesWithAttachmentPostEmbed(:final images) => images,
    _ => null,
  };

  /// Whether the post carries a native (images/video) embed to render.
  bool get _hasNativeMedia =>
      _nativeImages != null || widget.post.post.embed is VideoPostEmbed;

  /// Determines the content type for layout decisions
  _ContentType get _contentType {
    // Native embeds are self-describing, so they short-circuit the
    // heuristics below, which exist only to classify external link cards.
    final nativeImages = _nativeImages;
    if (nativeImages != null) {
      return nativeImages.length > 1
          ? _ContentType.nativeGallery
          : _ContentType.nativeSingleImage;
    }
    if (widget.post.post.embed is VideoPostEmbed) {
      return _ContentType.nativeVideo;
    }

    final embed = widget.post.post.embed?.external;
    if (embed == null) {
      return _ContentType.textOnly;
    }

    final embedType = embed.embedType?.toLowerCase();
    if (embedType == 'video' || embedType == 'video-stream') {
      return _ContentType.video;
    }

    if (embed.images != null && embed.images!.length > 1) {
      return _ContentType.multiImage;
    }

    if (embed.thumb != null) {
      return _ContentType.singleImage;
    }

    return _ContentType.link;
  }

  @override
  Widget build(BuildContext context) {
    // The Bluesky card shows the quoted text, so a title that only repeats
    // it is hidden while the card is visible.
    final hidesTitle =
        !_concealed && widget.post.post.titleDuplicatesBlueskyEmbed;
    final layout = imageLayout(
      widget.post.post.embed,
      widget.post.post.text,
      widget.post.post.facets,
    );
    // Every image placed in the body leaves no gallery to lead the post
    final allImagesPlaced =
        !_concealed && _nativeImages != null && layout.gallery.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Author row - compact Reddit-style
        _buildAuthorRow(),

        // The author's notice that community moderators removed it.
        if (widget.post.post.communityRemoval case final removal?) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: CommunityRemovalNotice(removal: removal),
          ),
        ],

        // Title through body is one selectable region; the banner and
        // media inside it are excluded from selection.
        SeparatedSelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Title - prominent but clean
              if (widget.post.post.title != null && !hidesTitle) ...[
                const SizedBox(height: 12),
                _buildTitle(),
              ],

              // Reveal control for a self-labelled post, under the title so the
              // reader sees why the content is missing.
              if (widget.post.post.isSensitive) ...[
                const SizedBox(height: 12),
                // Claims long-press so the region does not select nearby
                // text; no semantics, since the press does nothing.
                GestureDetector(
                  onLongPress: () {},
                  behavior: HitTestBehavior.translucent,
                  excludeFromSemantics: true,
                  child: SelectionContainer.disabled(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SensitiveContentBanner(
                            concealed: _concealed,
                            onToggle: _toggleReveal,
                          ),
                          LabelAttributionLines(
                            subject: StrongRef(
                              uri: widget.post.post.uri,
                              cid: widget.post.post.cid,
                            ),
                            authorDid: widget.post.post.author.did,
                            selfLabels:
                                widget.post.post.record?.labels ?? const [],
                            contentLabels:
                                widget.post.post.moderation?.contentLabels ??
                                const [],
                            community: widget.post.post.community,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],

              // Media section - full width, content-first. While concealed
              // only a native image embed has a stand-in to show, so anything
              // else would contribute this spacer and an empty section.
              if ((!_concealed || _nativeImages != null) &&
                  !allImagesPlaced &&
                  (widget.post.post.embed?.external != null ||
                      widget.post.post.embed?.blueskyPost != null ||
                      _hasNativeMedia)) ...[
                const SizedBox(height: 12),
                // Claims long-press so the region does not select nearby
                // text; no semantics, since the press does nothing.
                GestureDetector(
                  onLongPress: () {},
                  behavior: HitTestBehavior.translucent,
                  excludeFromSemantics: true,
                  child: SelectionContainer.disabled(
                    child: _buildMediaSection(layout),
                  ),
                ),
              ],

              // Post text - clean and readable
              if (!_concealed && widget.post.post.text.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildBodyText(layout),
              ],
            ],
          ),
        ),

        // External link bar
        if (!_concealed && widget.post.post.embed?.external != null) ...[
          const SizedBox(height: 12),
          _buildExternalLink(),
        ],

        // Bluesky post embed
        if (!_concealed && widget.post.post.embed?.blueskyPost != null) ...[
          const SizedBox(height: 12),
          BlueskyPostCard(
            embed: widget.post.post.embed!.blueskyPost!,
            currentTime: widget.currentTime,
          ),
        ],

        // Sources section
        if (widget.showSources && !_concealed) _buildSourcesSection(),
      ],
    );
  }

  /// Reddit-style author row: avatar • @handle • time
  Widget _buildAuthorRow() {
    final author = widget.post.post.author;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: TappableAuthor(
        authorDid: author.did,
        child: Row(
          children: [
            // Small circular avatar
            _buildAvatar(author),
            const SizedBox(width: 8),

            // Handle with @ prefix - always shown in muted grey; a long
            // handle is cut short rather than pushing the time off the row
            Flexible(
              child: Text(
                '@${author.handle}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            if (author.aggregator) const BotBadge(size: 13),

            // Dot separator, decorative so not announced
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: ExcludeSemantics(
                child: Text(
                  '•',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ),

            // Time ago
            Text(
              DateTimeUtils.formatTimeAgo(
                widget.post.post.createdAt,
                currentTime: widget.currentTime,
              ),
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Small circular avatar
  Widget _buildAvatar(AuthorView author) {
    return UserAvatar(
      name: author.displayName ?? author.handle,
      did: author.did,
      avatarUrl: author.avatar,
      size: 22,
    );
  }

  /// Title - slightly larger than body, not oversized
  Widget _buildTitle() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Text(
        widget.post.post.title!,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
          height: 1.35,
        ),
      ),
    );
  }

  /// Main media section based on content type
  Widget _buildMediaSection(ImageLayout layout) {
    if (_concealed) {
      return _buildSensitivePlaceholder();
    }

    switch (_contentType) {
      case _ContentType.nativeSingleImage:
      case _ContentType.nativeGallery:
        return _buildNativeImages(layout);
      case _ContentType.nativeVideo:
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: NativeVideoEmbed(
            embed: widget.post.post.embed! as VideoPostEmbed,
            keyPrefix: 'detail',
            playChipStyle: PlayChipStyle.detail,
            fill: kDetailMediaFill,
          ),
        );
      case _ContentType.video:
        return _buildVideoPlayer();
      case _ContentType.multiImage:
        return _buildImageCarousel();
      case _ContentType.singleImage:
        return _buildSingleImage();
      case _ContentType.link:
      case _ContentType.textOnly:
        return const SizedBox.shrink();
    }
  }

  /// The blurred stand-in for a concealed native image embed, single or
  /// gallery.
  ///
  /// Only native images get one: a video, carousel, link card or quote shows
  /// nothing of the post on its own, so concealing it leaves nothing to stand
  /// in for.
  Widget _buildSensitivePlaceholder() {
    final images = _nativeImages;
    if (images == null) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SensitiveImagePlaceholder(
        image: images.first,
        bounds: kDetailRatioBounds,
        onReveal: _toggleReveal,
      ),
    );
  }

  /// The unplaced native images: one as a single image, more as a gallery.
  /// Empty when every image is placed in the body.
  Widget _buildNativeImages(ImageLayout layout) {
    final gallery = layout.gallery;
    if (gallery.isEmpty) {
      return const SizedBox.shrink();
    }

    // The lightbox pages in screen order: the gallery above the body, then
    // the placed images. Spoilered placements are left out; only the body
    // knows if they show.
    void open(int galleryIndex) => ImageViewer.open(
      context,
      layout.lightboxImages(layout.openPlaced, galleryFirst: true),
      initialIndex: galleryIndex,
    );

    return gallery.length > 1
        ? _buildNativeGallery(gallery, open)
        : _buildNativeSingleImage(gallery, open);
  }

  /// Native single image: full card width at its own aspect ratio, tapping
  /// opens the zoomable viewer.
  Widget _buildNativeSingleImage(
    List<EmbedImage> images,
    void Function(int index) onOpen,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: NativeImageThumb(
        images: images,
        keyPrefix: 'detail',
        bounds: kDetailRatioBounds,
        source: MediaImageSource.fullsize,
        fill: kDetailMediaFill,
        playChipStyle: PlayChipStyle.detail,
        onTap: () => onOpen(0),
      ),
    );
  }

  /// Native gallery: a swipeable carousel of fullsize images with page
  /// dots. A link attachment gets its link bar from the build method,
  /// below the images.
  Widget _buildNativeGallery(
    List<EmbedImage> images,
    void Function(int index) onOpen,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: NativeImageGallery(
        // Keyed by post so another post shown here starts on its own page.
        key: ValueKey(widget.post.post.uri),
        images: images,
        keyPrefix: 'detail',
        onOpen: onOpen,
        playChipStyle: PlayChipStyle.detail,
        // A replacement post (an edit, say) can carry fewer images than
        // the page the reader was on.
        initialIndex: widget.initialImageIndex < images.length
            ? widget.initialImageIndex
            : 0,
        onPageChanged: widget.onImagePageChanged,
      ),
    );
  }

  /// Video player with play button overlay
  Widget _buildVideoPlayer() {
    final embed = widget.post.post.embed!.external!;

    return StreamableVideoEmbed(
      embed: embed,
      streamableService: context.read<StreamableService>(),
      height: 240,
      darken: true,
      playChipStyle: PlayChipStyle.detail,
    );
  }

  /// Image carousel for multi-image posts with attached link bar
  Widget _buildImageCarousel() {
    final embed = widget.post.post.embed!.external!;
    final images = embed.images ?? [];

    if (images.isEmpty) {
      return const SizedBox.shrink();
    }

    final isLinkOpenable = isAllowedWebUrl(embed.uri);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border.withValues(alpha: 0.5)),
        ),
        child: Column(
          children: [
            // Images carousel (top of card)
            ClipRRect(
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(7),
                topRight: Radius.circular(7),
              ),
              // Like the link bar below, the images open only a uri a tap
              // can open.
              child: GestureDetector(
                onTap: isLinkOpenable
                    ? () => UrlLauncher.launchExternalUrl(
                        embed.uri,
                        context: context,
                      )
                    : null,
                child: SizedBox(
                  height: 300,
                  child: PageView.builder(
                    controller: _imagePageController,
                    onPageChanged: (index) {
                      setState(() => _currentImageIndex = index);
                    },
                    itemCount: images.length,
                    itemBuilder: (context, index) {
                      final image = images[index];
                      final imageUrl =
                          image['thumb'] as String? ??
                          image['fullsize'] as String? ??
                          '';

                      if (imageUrl.isEmpty) {
                        return _buildImagePlaceholder();
                      }

                      return CachedNetworkImage(
                        imageUrl: imageUrl,
                        fit: BoxFit.cover,
                        fadeInDuration: Duration.zero,
                        fadeOutDuration: Duration.zero,
                        placeholder: (context, url) => _buildImagePlaceholder(),
                        errorWidget: (context, url, error) =>
                            _buildImagePlaceholder(),
                      );
                    },
                  ),
                ),
              ),
            ),

            // Link bar with page indicator (bottom of card). A uri a tap
            // cannot open leaves the bar inert: no tap and no arrow.
            GestureDetector(
              onTap: isLinkOpenable
                  ? () => UrlLauncher.launchExternalUrl(
                      embed.uri,
                      context: context,
                    )
                  : null,
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: const BoxDecoration(
                  color: AppColors.backgroundSecondary,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(7),
                    bottomRight: Radius.circular(7),
                  ),
                ),
                child: Row(
                  children: [
                    Favicon(embed.uri),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        hostAndPath(embed.uri),
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textPrimary.withValues(alpha: 0.7),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),

                    // Page counter (if multiple images)
                    if (images.length > 1) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.background.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${_currentImageIndex + 1}/${images.length}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],

                    if (isLinkOpenable) ...[
                      const SizedBox(width: 8),
                      Icon(
                        Icons.open_in_new,
                        size: 14,
                        color: AppColors.textPrimary.withValues(alpha: 0.7),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Single full-width image with attached link bar. The whole card opens the
  /// link, so a uri a tap cannot open leaves the whole card inert: no tap and
  /// no arrow.
  Widget _buildSingleImage() {
    final embed = widget.post.post.embed!.external!;

    if (embed.thumb == null) {
      return const SizedBox.shrink();
    }

    final isLinkOpenable = isAllowedWebUrl(embed.uri);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GestureDetector(
        onTap: isLinkOpenable
            ? () => UrlLauncher.launchExternalUrl(embed.uri, context: context)
            : null,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Image (top of card)
              ClipRRect(
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(7),
                  topRight: Radius.circular(7),
                ),
                child: CachedNetworkImage(
                  imageUrl: embed.thumb!,
                  width: double.infinity,
                  height: 220,
                  memCacheWidth: fullWidthDecodeWidth(context),
                  fit: BoxFit.cover,
                  fadeInDuration: Duration.zero,
                  fadeOutDuration: Duration.zero,
                  placeholder: (context, url) => Container(
                    height: 220,
                    color: AppColors.backgroundSecondary,
                  ),
                  errorWidget: (context, url, error) => Container(
                    height: 220,
                    color: AppColors.backgroundSecondary,
                    child: const Center(
                      child: Icon(
                        Icons.image_outlined,
                        color: AppColors.textMuted,
                        size: 40,
                      ),
                    ),
                  ),
                ),
              ),

              // Link bar (bottom of card)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: const BoxDecoration(
                  color: AppColors.backgroundSecondary,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(7),
                    bottomRight: Radius.circular(7),
                  ),
                ),
                child: Row(
                  children: [
                    Favicon(embed.uri),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        hostAndPath(embed.uri),
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textPrimary.withValues(alpha: 0.7),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isLinkOpenable) ...[
                      const SizedBox(width: 8),
                      Icon(
                        Icons.open_in_new,
                        size: 14,
                        color: AppColors.textPrimary.withValues(alpha: 0.7),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Clean body text
  Widget _buildBodyText(ImageLayout layout) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: RichTextRenderer(
        text: widget.post.post.text,
        facets: widget.post.post.facets,
        images: layout,
        galleryFirstInLightbox: true,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w400,
          color: AppColors.textPrimary.withValues(alpha: 0.95),
          height: 1.5,
        ),
      ),
    );
  }

  /// External link bar in a subtle card
  Widget _buildExternalLink() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.backgroundSecondary.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border.withValues(alpha: 0.5)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ExternalLinkBar(embed: widget.post.post.embed!.external!),
        ),
      ),
    );
  }

  /// Sources section for megathreads
  Widget _buildSourcesSection() {
    final sources = widget.post.post.embed?.external?.sources;
    if (sources == null || sources.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          const Text(
            'Sources',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),

          // Source links
          ...sources.map(
            (source) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: SourceLinkBar(source: source),
            ),
          ),
        ],
      ),
    );
  }

  /// Image placeholder
  Widget _buildImagePlaceholder() {
    return Container(
      height: 280,
      color: AppColors.backgroundSecondary,
      child: const Center(
        child: Icon(Icons.image_outlined, color: AppColors.textMuted, size: 40),
      ),
    );
  }
}

/// Content type enum for layout decisions
enum _ContentType {
  nativeSingleImage,
  nativeGallery,
  nativeVideo,
  video,
  singleImage,
  multiImage,
  link,
  textOnly,
}
