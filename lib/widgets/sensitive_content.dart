import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../models/post.dart';
import '../theme/coves_palette.dart';
import 'icons/lucide_icon_painter.dart';
import 'icons/lucide_paths.dart';
import 'media/image_error.dart';
import 'media/media_aspect.dart';
import 'media/media_surface.dart';

/// Keys the post widgets locate these controls by. They stay constant even
/// when a caller passes its own [Key], so both finders work.
const Key _bannerKey = Key('sensitive-content-banner');
const Key _placeholderKey = Key('sensitive-image-placeholder');

/// The reveal control shown on a post the author self-labelled as sensitive.
class SensitiveContentBanner extends StatelessWidget {
  const SensitiveContentBanner({
    required this.concealed,
    required this.onToggle,
    super.key,
  });

  /// Whether the post's content is currently hidden.
  final bool concealed;

  /// Flips the reveal state of the post this banner belongs to.
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // explicitChildNodes keeps the banner copy from merging into the wrapper:
    // a merged node would announce "NSFW Content Show" instead of the action.
    // Because the copy stays its own node, the tap has to sit on the labelled
    // node itself — a screen reader activates what it announced — and the
    // InkWell is excluded so the copy is not a second, unlabelled target.
    //
    // An InkWell rather than a GestureDetector: a pressed child InkWell stops
    // a tappable card around the banner from rippling too.
    return Semantics(
      key: _bannerKey,
      container: true,
      explicitChildNodes: true,
      button: true,
      label: concealed ? 'Show sensitive content' : 'Hide sensitive content',
      onTap: onToggle,
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onToggle,
          excludeFromSemantics: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  LucideGlyph(
                    LucidePaths.info,
                    size: 20,
                    color: palette.textSecondary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'NSFW Content',
                    style: TextStyle(
                      fontSize: 14,
                      color: palette.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    concealed ? 'Show' : 'Hide',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: palette.textPrimary,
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
}

/// The blurred stand-in shown in place of a concealed image embed.
///
/// When the thumb 404s there is nothing left to conceal or reveal, so it
/// shows the unblurred "Image removed" placeholder instead.
class SensitiveImagePlaceholder extends StatefulWidget {
  const SensitiveImagePlaceholder({
    required this.image,
    required this.bounds,
    required this.onReveal,
    super.key,
  });

  /// The image being concealed; only its thumb is ever fetched, or its
  /// local file read for an optimistic post.
  final EmbedImage image;

  /// The display bounds of the surface this placeholder stands in for, so
  /// revealing the image causes no layout jump.
  final MediaRatioBounds bounds;

  /// Reveals the post this placeholder belongs to.
  final VoidCallback onReveal;

  @override
  State<SensitiveImagePlaceholder> createState() =>
      _SensitiveImagePlaceholderState();
}

class _SensitiveImagePlaceholderState extends State<SensitiveImagePlaceholder> {
  /// The thumb URL found removed; any other thumb is concealed again.
  String? _removedUrl;

  /// The thumb URL already evicted, so rebuilds before the switch do not
  /// evict it again.
  String? _evictedUrl;

  Widget _backdropError(
    BaseCacheManager cacheManager,
    String url,
    Object error,
  ) {
    if (isImageRemoved(error) && _evictedUrl != url) {
      _evictedUrl = url;
      evictRemovedImage(cacheManager, url);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.image.thumb == url) {
          setState(() => _removedUrl = url);
        }
      });
    }
    return const MediaFill();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    final onReveal = widget.onReveal;
    // The same clamp the revealed embed applies, so reveal keeps the layout.
    final ratio = clampMediaRatio(
      image.aspectRatio,
      min: widget.bounds.min,
      max: widget.bounds.max,
    );

    if (_removedUrl == image.thumb) {
      return ClipRRect(
        key: _placeholderKey,
        borderRadius: BorderRadius.circular(8),
        child: AspectRatio(
          aspectRatio: ratio,
          child: const ImageRemovedPlaceholder(),
        ),
      );
    }
    final cacheManager = ImageCacheScope.of(context);
    final localFile = image.localFile;

    // The alt text describes what is being concealed, so it is deliberately
    // not attached anywhere here; ExcludeSemantics stops CachedNetworkImage
    // from contributing a node of its own.
    //
    // As on the banner, explicitChildNodes keeps the overlay copy out of the
    // label, so the tap has to sit on the labelled node and the
    // GestureDetector is excluded from semantics.
    return Semantics(
      key: _placeholderKey,
      container: true,
      explicitChildNodes: true,
      button: true,
      label: 'Show sensitive content',
      onTap: onReveal,
      child: GestureDetector(
        onTap: onReveal,
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: AspectRatio(
            aspectRatio: ratio,
            child: Stack(
              children: [
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
                      // Scaled past the frame so the blur's transparent
                      // fringe falls outside the clip instead of showing as
                      // a soft border. Only the thumb is ever requested:
                      // fetching the fullsize rendering would put the
                      // concealed image in the cache and on the wire.
                      child: Transform.scale(
                        scale: 1.2,
                        child: localFile != null
                            ? Image.file(
                                localFile,
                                cacheWidth: 64,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) =>
                                    const MediaFill(),
                              )
                            : CachedNetworkImage(
                                cacheManager: cacheManager,
                                imageUrl: image.thumb,
                                // It is blurred beyond recognition anyway; a
                                // tiny decode keeps the hidden image cheap.
                                memCacheWidth: 64,
                                fit: BoxFit.cover,
                                fadeInDuration: Duration.zero,
                                fadeOutDuration: Duration.zero,
                                placeholder: (context, url) =>
                                    const MediaFill(),
                                errorWidget: (context, url, error) =>
                                    _backdropError(cacheManager, url, error),
                              ),
                      ),
                    ),
                  ),
                ),
                Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.palette.canvas.withValues(alpha: 0.75),
                      border: Border.all(
                        color: context.palette.textPrimary.withValues(
                          alpha: 0.2,
                        ),
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          LucideGlyph(
                            LucidePaths.info,
                            size: 20,
                            color: context.palette.textPrimary,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            'NSFW Content',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: context.palette.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            'Show',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: context.palette.textPrimary,
                            ),
                          ),
                        ],
                      ),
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
}
