import 'dart:collection';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:go_router/go_router.dart';

import '../models/facet.dart';
import '../models/post.dart';
import '../theme/coves_palette.dart';
import '../utils/block_lines.dart';
import '../utils/image_layout.dart';
import '../utils/rich_text_composer.dart';
import '../utils/url_launcher.dart';
import '../utils/url_policy.dart';
import '../utils/utf8_offsets.dart';
import '../utils/web_link_parser.dart';
import 'image_viewer.dart';
import 'media/gif_player.dart';
import 'media/image_error.dart';
import 'media/media_aspect.dart';
import 'media/media_surface.dart';
import 'media/play_chip.dart';
import 'separated_selection_area.dart';

/// A reusable widget for rendering text with rich text facets.
///
/// Facets are advisory annotations over canonical plaintext: the text must
/// remain readable if every facet is ignored, and unknown feature types
/// degrade to plain text (the union is open).
///
/// Inline features (styled via merged text spans, overlaps compose):
/// - Links: primary color, underlined, tappable; only when the uri passes
///   [isAllowedWebUrl], otherwise plain text
/// - Mentions: primary color, tappable (profile or community by DID)
/// - Bold / italic / strikethrough
/// - Inline code: monospace with subtle background
/// - Spoilers: redacted until tapped
///
/// Block features (rendered as block layout when [maxLines] is null):
/// - Blockquotes: left bar per nesting level
/// - Headings: scaled/bold single line
/// - Code blocks: monospace card, whitespace preserved, horizontal scroll
/// - Placed images (accepted placements in [images]): image blocks; inside
///   an unrevealed spoiler they stay hidden
///
/// When [maxLines] is set (feed previews), everything renders in a single
/// Text.rich so ellipsis works; block features are approximated as character
/// styles instead of layout, and placed images' covered text is left out.
class RichTextRenderer extends StatefulWidget {
  const RichTextRenderer({
    required this.text,
    this.facets,
    this.style,
    this.maxLines,
    this.overflow,
    this.linkStyle,
    this.images,
    this.imagePost,
    this.galleryFirstInLightbox = false,
    this.revealedSpoilers,
    super.key,
  });

  /// Bios and descriptions arrive as plain text without server facets.
  factory RichTextRenderer.withLinks(String text, {required TextStyle style}) {
    final composed = composeFormattedRichText(text);
    return RichTextRenderer(
      text: composed.content,
      facets: composed.facets,
      style: style,
    );
  }

  /// Copy the full post, excluding image stand-ins and masking hidden spoilers.
  static String postTextForCopy(PostView post, Set<String> revealedSpoilers) {
    final body = _RichTextRendererState._copyBody(post, revealedSpoilers);
    return [
      post.title ?? '',
      body,
    ].where((part) => part.isNotEmpty).join('\n\n');
  }

  /// The text content to render
  final String text;

  /// Optional list of facets (annotations) for the text
  final List<RichTextFacet>? facets;

  /// Base text style (applied to all text)
  final TextStyle? style;

  /// Maximum number of lines to display
  ///
  /// When set, block facets are approximated inline so the line limit and
  /// [overflow] behave like a normal Text widget.
  final int? maxLines;

  /// How to handle text overflow
  final TextOverflow? overflow;

  /// Optional custom style for links
  ///
  /// When null, links get the default treatment: theme primary color plus
  /// underline. When provided, this style REPLACES that whole default
  /// treatment (no underline is added automatically). Links whose uri fails
  /// [isAllowedWebUrl] get neither and render as plain text.
  final TextStyle? linkStyle;

  /// Image layout of the same text and facets
  ///
  /// Its accepted placements render as image blocks (left out of the compact
  /// preview); rejected ones render their covered text as plain text.
  final ImageLayout? images;

  /// The post to offer alongside a placed image in the share menu.
  final PostView? imagePost;

  /// Whether the surface draws [images]' gallery above the body, so a placed
  /// image's lightbox pages the gallery before the placements
  final bool galleryFirstInLightbox;

  /// The revealed spoilers, owned by the caller so a reveal survives a switch
  /// to another renderer of the same text and facets; the renderer keeps its
  /// own when null. Its entries are the renderer's own range keys.
  final Set<String>? revealedSpoilers;

  @override
  State<RichTextRenderer> createState() => _RichTextRendererState();
}

/// A facet with its byte range resolved to Dart string (UTF-16) indices
class _ResolvedFacet {
  _ResolvedFacet({
    required this.facet,
    required this.charStart,
    required this.charEnd,
  });

  final RichTextFacet facet;
  final int charStart;
  final int charEnd;
}

/// A block-level facet with its range extended to whole-line boundaries
class _ResolvedBlock {
  _ResolvedBlock({
    required this.feature,
    required this.start,
    required this.end,
    this.placement,
  });

  final FacetFeature feature;
  final int start;
  final int end;

  /// The accepted placement an image block draws
  final PlacedImage? placement;
}

class _RichTextRendererState extends State<RichTextRenderer> {
  /// Track all gesture recognizers for proper disposal
  final List<GestureRecognizer> _recognizers = [];

  /// Spoiler ranges ("charStart:charEnd") the user has revealed, when the
  /// caller does not own them
  final Set<String> _ownRevealedSpoilers = {};

  Set<String> get _revealedSpoilers =>
      widget.revealedSpoilers ?? _ownRevealedSpoilers;

  /// Resolved facets/blocks cached across rebuilds (provider-driven feed
  /// rebuilds must not redo the byte-to-char resolution work)
  List<_ResolvedFacet>? _resolvedFacetsCache;
  List<_ResolvedBlock>? _resolvedBlocksCache;

  /// Placements drawn in the body this build, in body order: the lightbox
  /// pages through these and the gallery, never a still-hidden one
  List<PlacedImage> _shownPlacements = const [];

  @override
  void didUpdateWidget(RichTextRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        !listEquals(oldWidget.facets, widget.facets)) {
      _resolvedFacetsCache = null;
      _resolvedBlocksCache = null;
      // Char-range keys are only valid relative to this text/facets pair
      _revealedSpoilers.clear();
    }
  }

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Clear previous recognizers before rebuilding spans (must run before
    // the plain-text early return, or recognizers from a prior faceted
    // build would leak when the widget updates to a facet-less state)
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();

    // If no facets, render plain text
    if (widget.facets == null ||
        widget.facets!.isEmpty ||
        widget.text.isEmpty) {
      return Text(
        widget.text,
        style: widget.style,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      );
    }

    final resolved = _resolvedFacetsCache ??= _resolveFacets(
      widget.text,
      widget.facets!,
    );

    // Compact mode: a single Text.rich so maxLines/ellipsis work
    if (widget.maxLines != null) {
      return QuotableParagraph.wrap(
        Text.rich(
          TextSpan(
            children: [
              for (final (start, end) in previewTextRanges(
                widget.text,
                widget.images,
              ))
                ..._inlineSpans(
                  context,
                  start,
                  end,
                  resolved,
                  approximateBlocks: true,
                ),
            ],
            style: widget.style,
          ),
          maxLines: widget.maxLines,
          overflow: widget.overflow,
        ),
      );
    }

    final facetBlocks = _resolvedBlocksCache ??= _resolveBlocks(resolved);
    final imageBlocks = _visibleImageBlocks(resolved);
    _shownPlacements = [for (final block in imageBlocks) block.placement!];
    final blocks = imageBlocks.isEmpty
        ? facetBlocks
        : _sortBlocks([...facetBlocks, ...imageBlocks]);

    // No block structure: keep the single-Text.rich shape
    if (blocks.isEmpty) {
      return QuotableParagraph.wrap(
        Text.rich(
          TextSpan(
            children: _inlineSpans(context, 0, widget.text.length, resolved),
            style: widget.style,
          ),
          maxLines: widget.maxLines,
          overflow: widget.overflow,
        ),
      );
    }

    final children = _blockWidgets(
      context,
      0,
      widget.text.length,
      blocks,
      resolved,
      widget.style,
    );

    if (children.length == 1) {
      return children.first;
    }

    // Puts one newline between the top-level blocks when they are copied.
    return SeparatedSelectionContainer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            children[i],
          ],
        ],
      ),
    );
  }

  /// Converts facet byte ranges to char ranges, dropping invalid facets
  static List<_ResolvedFacet> _resolveFacets(
    String text,
    List<RichTextFacet> facets,
  ) {
    final offsets = Utf8Offsets(text);

    final resolved = <_ResolvedFacet>[];
    for (final facet in facets) {
      final byteStart = facet.index.byteStart;
      final byteEnd = facet.index.byteEnd;

      if (byteStart < 0 || byteEnd <= byteStart) {
        if (kDebugMode) {
          debugPrint(
            'RichTextRenderer: Skipping facet with invalid byte '
            'range [$byteStart, $byteEnd)',
          );
        }
        continue;
      }

      // Strict: a facet extending past the text's UTF-8 length is malformed
      // and is dropped, not clamped to the text end.
      if (byteEnd > offsets.byteLength) {
        if (kDebugMode) {
          debugPrint(
            'RichTextRenderer: Skipping facet with byte range '
            '[$byteStart, $byteEnd) past text byte length '
            '${offsets.byteLength}',
          );
        }
        continue;
      }

      // Both offsets are within 0..byteLength here, so a null index means the
      // offset splits a multi-byte UTF-8 sequence. Byte-to-char mapping is
      // increasing, so the resolved indices satisfy
      // 0 <= charStart < charEnd <= text.length.
      final charStart = offsets.charIndexOf(byteStart);
      final charEnd = offsets.charIndexOf(byteEnd);
      if (charStart == null || charEnd == null) {
        if (kDebugMode) {
          debugPrint(
            'RichTextRenderer: Skipping facet with byte range '
            '[$byteStart, $byteEnd) that splits a multi-byte character',
          );
        }
        continue;
      }

      resolved.add(
        _ResolvedFacet(facet: facet, charStart: charStart, charEnd: charEnd),
      );
    }

    resolved.sort((a, b) => a.charStart.compareTo(b.charStart));
    return resolved;
  }

  /// Extracts block-level facets with ranges extended to line boundaries
  /// ([lineExtendedRange])
  List<_ResolvedBlock> _resolveBlocks(List<_ResolvedFacet> resolved) {
    final text = widget.text;
    final blocks = <_ResolvedBlock>[];

    for (final rf in resolved) {
      final features = rf.facet.blockFeatures;
      if (features.isEmpty) {
        continue;
      }
      final lines = lineExtendedRange(text, rf.charStart, rf.charEnd);
      if (lines != null) {
        // A quote sharing a facet with a heading or code block becomes its
        // own block over the same lines, so it can contain the other
        for (final feature in features) {
          blocks.add(
            _ResolvedBlock(feature: feature, start: lines.$1, end: lines.$2),
          );
        }
      }
    }

    return _sortBlocks(blocks);
  }

  static List<_ResolvedBlock> _sortBlocks(List<_ResolvedBlock> blocks) {
    return blocks..sort((a, b) {
      final cmp = a.start.compareTo(b.start);
      if (cmp != 0) {
        return cmp;
      }
      // Longer (containing) block first so containment recursion sees it;
      // over the same lines the quote is outer, then heading, then code
      // block, and an image draws inside a quote
      final endCmp = b.end.compareTo(a.end);
      if (endCmp != 0) {
        return endCmp;
      }
      return _blockRank(a.feature).compareTo(_blockRank(b.feature));
    });
  }

  /// Image blocks for the accepted placements in [RichTextRenderer.images]
  /// that no unrevealed spoiler conceals, in body order
  ///
  /// A hidden placement's covered text renders inside the redacted spoiler
  /// run instead, so the reader reveals the image by tapping the spoiler.
  List<_ResolvedBlock> _visibleImageBlocks(List<_ResolvedFacet> resolved) {
    final placed = widget.images?.placed;
    if (placed == null || placed.isEmpty) {
      return const [];
    }
    final offsets = Utf8Offsets(widget.text);
    final blocks = <_ResolvedBlock>[];
    for (final placement in placed) {
      final start = offsets.charIndexOf(placement.range.byteStart);
      final end = offsets.charIndexOf(placement.range.byteEnd);
      if (start == null || end == null || end <= start) {
        continue;
      }
      final concealed = resolved.any(
        (rf) =>
            rf.charStart < end &&
            rf.charEnd > start &&
            rf.facet.features.any((f) => f is SpoilerFacetFeature) &&
            !_revealedSpoilers.contains('${rf.charStart}:${rf.charEnd}'),
      );
      if (!concealed) {
        blocks.add(
          _ResolvedBlock(
            feature: ImageFacetFeature(index: placement.index),
            start: start,
            end: end,
            placement: placement,
          ),
        );
      }
    }
    return blocks;
  }

  static int _blockRank(FacetFeature feature) => switch (feature) {
    BlockquoteFacetFeature() => 0,
    HeadingFacetFeature() => 1,
    ImageFacetFeature() => 3,
    _ => 2,
  };

  /// Lays out a range as a list of block widgets (paragraphs and blocks)
  List<Widget> _blockWidgets(
    BuildContext context,
    int rangeStart,
    int rangeEnd,
    List<_ResolvedBlock> blocks,
    List<_ResolvedFacet> inlineFacets,
    TextStyle? baseStyle,
  ) {
    final text = widget.text;
    final widgets = <Widget>[];
    var pos = rangeStart;
    var i = 0;

    while (i < blocks.length) {
      final block = blocks[i];
      if (block.start < pos || block.end > rangeEnd) {
        // Overlaps already-rendered content (or leaks out of this range)
        assert(
          block.placement == null,
          'imageLayout accepted a placement the renderer cannot draw at '
          'char index ${block.start}',
        );
        if (kDebugMode) {
          debugPrint(
            'RichTextRenderer: Skipping overlapping block facet at '
            'char index ${block.start}',
          );
        }
        i++;
        continue;
      }

      if (block.start > pos) {
        _addParagraph(
          context,
          widgets,
          pos,
          block.start,
          inlineFacets,
          baseStyle,
        );
      }

      final feature = block.feature;
      if (feature is BlockquoteFacetFeature) {
        // Consume blocks contained in this quote (cross-type nesting);
        // quote-in-quote containment is disallowed by the lexicon and will
        // simply render inside the outer quote's bars.
        final inner = <_ResolvedBlock>[];
        var j = i + 1;
        while (j < blocks.length && blocks[j].start < block.end) {
          assert(
            blocks[j].end <= block.end || blocks[j].placement == null,
            'imageLayout accepted a placement straddling a quote at char '
            'index ${blocks[j].start}',
          );
          if (blocks[j].end <= block.end) {
            inner.add(blocks[j]);
          } else if (kDebugMode) {
            // Straddles the quote boundary: dropped, same as other overlaps
            debugPrint(
              'RichTextRenderer: Skipping overlapping block facet '
              'at char index ${blocks[j].start}',
            );
          }
          j++;
        }
        widgets.add(
          _blockquoteWidget(context, block, inner, inlineFacets, baseStyle),
        );
        i = j;
      } else if (feature is HeadingFacetFeature) {
        widgets.add(
          _headingWidget(context, block, feature, inlineFacets, baseStyle),
        );
        i++;
      } else if (block.placement case final placement?) {
        widgets.add(_imageBlockWidget(context, placement));
        i++;
      } else {
        widgets.add(
          _codeBlockWidget(
            context,
            block,
            feature as CodeBlockFacetFeature,
            inlineFacets,
            baseStyle,
          ),
        );
        i++;
      }

      pos = block.end;
      // Skip the newline separating this block from what follows
      if (pos < rangeEnd && text[pos] == '\n') {
        pos++;
      }
    }

    if (pos < rangeEnd) {
      _addParagraph(context, widgets, pos, rangeEnd, inlineFacets, baseStyle);
    }

    return widgets;
  }

  /// Adds a paragraph widget for a gap between blocks (if non-empty)
  void _addParagraph(
    BuildContext context,
    List<Widget> widgets,
    int start,
    int end,
    List<_ResolvedFacet> inlineFacets,
    TextStyle? baseStyle,
  ) {
    final text = widget.text;
    var s = start;
    var e = end;
    while (s < e && text[s] == '\n') {
      s++;
    }
    while (e > s && text[e - 1] == '\n') {
      e--;
    }
    if (s >= e) {
      return;
    }

    widgets.add(
      QuotableParagraph.wrap(
        Text.rich(
          TextSpan(
            children: _inlineSpans(context, s, e, inlineFacets),
            style: baseStyle,
          ),
        ),
      ),
    );
  }

  Widget _blockquoteWidget(
    BuildContext context,
    _ResolvedBlock block,
    List<_ResolvedBlock> inner,
    List<_ResolvedFacet> inlineFacets,
    TextStyle? baseStyle,
  ) {
    final palette = context.palette;
    final level = (block.feature as BlockquoteFacetFeature).level;
    final quoteStyle = (baseStyle ?? const TextStyle()).merge(
      TextStyle(color: palette.textSecondary),
    );

    final children = _blockWidgets(
      context,
      block.start,
      block.end,
      inner,
      inlineFacets,
      quoteStyle,
    );

    var child = children.length == 1
        ? children.first
        : SeparatedSelectionContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  children[i],
                ],
              ],
            ),
          );

    // One bar per nesting level, innermost closest to the text
    for (var i = 0; i < level; i++) {
      child = Container(
        padding: const EdgeInsets.only(left: 10, top: 2, bottom: 2),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: palette.link.withValues(alpha: 0.6),
              width: 3,
            ),
          ),
        ),
        child: child,
      );
    }

    return child;
  }

  /// A placed image at body width, opening the lightbox in screen order:
  /// the placements drawn in the body and the gallery, in the order the
  /// surface draws them
  Widget _imageBlockWidget(BuildContext context, PlacedImage placement) {
    final layout = widget.images!;
    final shown = _shownPlacements;
    final galleryFirst = widget.galleryFirstInLightbox;
    final image = placement.image;
    final alt = image.alt;
    final cacheManager = ImageCacheScope.of(context);

    return KeyedSubtree(
      key: Key('rich-text-image-${placement.index}'),
      child: Semantics(
        container: true,
        // A GIF's play control is its own button node inside the block.
        explicitChildNodes: image.isGif,
        button: true,
        image: true,
        label: alt != null && alt.isNotEmpty ? alt : 'Image',
        // Claims long-press so an enclosing selection region does not
        // select nearby text; no semantics, since the press does nothing.
        child: GestureDetector(
          onLongPress: () {},
          excludeFromSemantics: true,
          child: GestureDetector(
            onTap: () => ImageViewer.open(
              context,
              layout.lightboxImages(shown, galleryFirst: galleryFirst),
              post: widget.imagePost,
              initialIndex:
                  (galleryFirst ? layout.gallery.length : 0) +
                  shown.indexOf(placement),
            ),
            // Every image state (loading, loaded, error text) stays out of
            // selection and copied text
            child: SelectionContainer.disabled(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: AspectRatio(
                  aspectRatio: clampMediaRatio(
                    image.aspectRatio,
                    min: kDetailRatioBounds.min,
                    max: kDetailRatioBounds.max,
                    fallback: 4 / 3,
                  ),
                  child: image.isGif
                      ? GifPlayer(
                          image: image,
                          playChipStyle: PlayChipStyle.detail,
                          labelsImage: false,
                          still: _placedImage(cacheManager, image.thumb),
                        )
                      : _placedImage(cacheManager, image.fullsize),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _placedImage(BaseCacheManager cacheManager, String url) {
    return CachedNetworkImage(
      cacheManager: cacheManager,
      imageUrl: url,
      width: double.infinity,
      fit: BoxFit.cover,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (context, url) => const MediaFill(style: kDetailMediaFill),
      errorWidget: (context, url, error) => ImageLoadError(
        url: url,
        error: error,
        cacheManager: cacheManager,
        fallback: const MediaFill(
          icon: Icons.broken_image,
          style: kDetailMediaFill,
        ),
      ),
    );
  }

  static const _headingScales = [1.55, 1.4, 1.25, 1.15, 1.05, 1.0];

  Widget _headingWidget(
    BuildContext context,
    _ResolvedBlock block,
    HeadingFacetFeature feature,
    List<_ResolvedFacet> inlineFacets,
    TextStyle? baseStyle,
  ) {
    final base = baseStyle ?? const TextStyle();
    final baseSize = base.fontSize ?? 14.0;
    final headingStyle = base.copyWith(
      fontSize: baseSize * _headingScales[feature.level - 1],
      fontWeight: feature.level <= 2 ? FontWeight.w700 : FontWeight.w600,
      height: 1.3,
    );

    return QuotableParagraph.wrap(
      Text.rich(
        TextSpan(
          children: _inlineSpans(context, block.start, block.end, inlineFacets),
          style: headingStyle,
        ),
      ),
    );
  }

  Widget _codeBlockWidget(
    BuildContext context,
    _ResolvedBlock block,
    CodeBlockFacetFeature feature,
    List<_ResolvedFacet> inlineFacets,
    TextStyle? baseStyle,
  ) {
    final palette = context.palette;
    final codeStyle = _monospace(
      (baseStyle ?? const TextStyle()).copyWith(color: palette.textPrimary),
    );
    final language = feature.language;
    final code = Text.rich(
      // Code is literal (no inline facet styling), except spoilers:
      // concealment beats literalness, so spoiler ranges are
      // redacted here too instead of leaking in plain sight
      TextSpan(children: _codeBlockSpans(context, block, inlineFacets)),
      style: codeStyle,
      softWrap: false,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.recessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (language != null)
            // The label is not part of the code, so it is not copied
            SelectionContainer.disabled(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  language,
                  style: _monospace(
                    TextStyle(color: palette.textMeta, fontSize: 11),
                  ),
                ),
              ),
            ),
          // Outside the scroll view, whose own selection container would
          // drop the quotable text.
          QuotableParagraph.wrap(
            code,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: code,
            ),
          ),
        ],
      ),
    );
  }

  /// Replaces every non-whitespace character of [text] with 'x'
  ///
  /// Unrevealed spoilers render this placeholder instead of the real text so
  /// selecting and copying the redacted run can't leak it. Whitespace is kept
  /// so line wrapping and the redaction box stay close to the real text's.
  /// Iterates by rune so a surrogate pair becomes one placeholder character.
  static String _concealed(String text) => String.fromCharCodes(
    text.runes.map(
      (rune) =>
          _whitespace.hasMatch(String.fromCharCode(rune)) ? rune : 0x78, // 'x'
    ),
  );

  static final _whitespace = RegExp(r'\s');

  static String _copyBody(PostView post, Set<String> revealed) {
    final text = post.text;
    final facets = post.facets;
    if (facets == null || facets.isEmpty) {
      return text;
    }
    final images = imageLayout(post.embed, text, facets);
    final spoilers = _resolveFacets(text, facets).where(
      (range) => range.facet.features.any((f) => f is SpoilerFacetFeature),
    );
    final result = StringBuffer();
    // Use original offsets until both omissions and redactions are complete:
    // one placeholder can replace two UTF-16 code units.
    for (final (start, end) in previewTextRanges(
      text,
      images,
      preserveIndentation: true,
    )) {
      var cursor = start;
      for (final range in spoilers) {
        if (range.charStart >= end) {
          break;
        }
        if (range.charEnd <= cursor) {
          continue;
        }
        final from = range.charStart.clamp(cursor, end);
        result.write(text.substring(cursor, from));
        cursor = range.charEnd.clamp(from, end);
        // As in the renderer, the first covering spoiler owns the run.
        final run = text.substring(from, cursor);
        final key = '${range.charStart}:${range.charEnd}';
        result.write(revealed.contains(key) ? run : _concealed(run));
      }
      result.write(text.substring(cursor, end));
    }
    return result.toString();
  }

  /// Splits a code block's raw text into spans, redacting spoiler ranges
  ///
  /// Spoilers get the same treatment as inline runs (placeholder glyphs
  /// drawn invisible, solid background, screen-reader label, tap to
  /// reveal/hide), keyed by the spoiler's full char range so reveal state
  /// is shared with any inline rendering of the same facet.
  List<InlineSpan> _codeBlockSpans(
    BuildContext context,
    _ResolvedBlock block,
    List<_ResolvedFacet> inlineFacets,
  ) {
    final palette = context.palette;
    final text = widget.text;
    final spoilers = inlineFacets
        .where(
          (rf) =>
              rf.charStart < block.end &&
              rf.charEnd > block.start &&
              rf.facet.features.any((f) => f is SpoilerFacetFeature),
        )
        .toList();

    if (spoilers.isEmpty) {
      return [TextSpan(text: text.substring(block.start, block.end))];
    }

    final spans = <InlineSpan>[];
    var pos = block.start;

    for (final rf in spoilers) {
      final segStart = rf.charStart.clamp(pos, block.end);
      final segEnd = rf.charEnd.clamp(pos, block.end);
      if (segEnd <= segStart) {
        continue; // fully consumed by an earlier overlapping spoiler
      }

      if (segStart > pos) {
        spans.add(TextSpan(text: text.substring(pos, segStart)));
      }

      final key = '${rf.charStart}:${rf.charEnd}';
      final revealed = _revealedSpoilers.contains(key);
      final tapRecognizer = TapGestureRecognizer()
        ..onTap = () => setState(() {
          if (!_revealedSpoilers.remove(key)) {
            _revealedSpoilers.add(key);
          }
        });
      _recognizers.add(tapRecognizer);

      if (revealed) {
        spans.add(
          UnquotableTextSpan(
            text: text.substring(segStart, segEnd),
            style: TextStyle(
              backgroundColor: palette.recessed.withValues(alpha: 0.5),
            ),
            recognizer: tapRecognizer,
          ),
        );
      } else {
        final reason = rf.facet.features
            .whereType<SpoilerFacetFeature>()
            .first
            .reason;
        spans.add(
          UnquotableTextSpan(
            text: _concealed(text.substring(segStart, segEnd)),
            style: TextStyle(
              color: Colors.transparent,
              backgroundColor: palette.recessed,
            ),
            recognizer: tapRecognizer,
            semanticsLabel: reason != null
                ? 'Spoiler: $reason. Tap to reveal.'
                : 'Spoiler. Tap to reveal.',
          ),
        );
      }

      pos = segEnd;
    }

    if (pos < block.end) {
      spans.add(TextSpan(text: text.substring(pos, block.end)));
    }
    return spans;
  }

  static TextStyle _monospace(TextStyle base) {
    return base.copyWith(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['Menlo', 'Courier New', 'Courier'],
    );
  }

  /// Builds inline spans for [start, end), merging styles of overlapping
  /// facets by splitting the range into runs at facet boundaries.
  ///
  /// When [approximateBlocks] is true (compact previews), block features are
  /// rendered as character styles instead of layout.
  List<InlineSpan> _inlineSpans(
    BuildContext context,
    int start,
    int end,
    List<_ResolvedFacet> facets, {
    bool approximateBlocks = false,
  }) {
    final text = widget.text;

    // Facets that intersect this range and carry renderable features
    final active = facets.where((rf) {
      if (rf.charEnd <= start || rf.charStart >= end) {
        return false;
      }
      if (approximateBlocks) {
        return rf.facet.features.isNotEmpty;
      }
      return rf.facet.features.any(_isInlineFeature);
    }).toList();

    if (active.isEmpty) {
      return [TextSpan(text: text.substring(start, end))];
    }

    final boundaries = SplayTreeSet<int>()
      ..add(start)
      ..add(end);
    for (final rf in active) {
      boundaries
        ..add(rf.charStart.clamp(start, end))
        ..add(rf.charEnd.clamp(start, end));
    }

    final points = boundaries.toList();
    final spans = <InlineSpan>[];

    for (var i = 0; i < points.length - 1; i++) {
      final runStart = points[i];
      final runEnd = points[i + 1];
      final covering = active
          .where((rf) => rf.charStart <= runStart && rf.charEnd >= runEnd)
          .toList();
      spans.add(
        _runSpan(context, runStart, runEnd, covering, approximateBlocks),
      );
    }

    return spans;
  }

  static bool _isInlineFeature(FacetFeature feature) {
    return feature is LinkFacetFeature ||
        feature is MentionFacetFeature ||
        feature is BoldFacetFeature ||
        feature is ItalicFacetFeature ||
        feature is StrikethroughFacetFeature ||
        feature is CodeFacetFeature ||
        feature is SpoilerFacetFeature;
  }

  /// Builds the span for one run, merging all covering facets' features
  InlineSpan _runSpan(
    BuildContext context,
    int runStart,
    int runEnd,
    List<_ResolvedFacet> covering,
    bool approximateBlocks,
  ) {
    var runText = widget.text.substring(runStart, runEnd);
    if (covering.isEmpty) {
      return TextSpan(text: runText);
    }

    var style = const TextStyle();
    final decorations = <TextDecoration>[];
    VoidCallback? onTap;
    _ResolvedFacet? spoiler;
    SpoilerFacetFeature? spoilerFeature;

    for (final rf in covering) {
      for (final feature in rf.facet.features) {
        switch (feature) {
          case BoldFacetFeature():
            style = style.copyWith(fontWeight: FontWeight.w700);
          case ItalicFacetFeature():
            style = style.copyWith(fontStyle: FontStyle.italic);
          case StrikethroughFacetFeature():
            decorations.add(TextDecoration.lineThrough);
          case CodeFacetFeature():
            style = _monospace(style)
                .copyWith(backgroundColor: context.palette.recessed);
          case LinkFacetFeature(uri: final uri):
            // A link the app won't open is never drawn as a link: a non
            // http(s) or hostless uri renders as plain body text with no
            // tap target (Bluesky social-app parity)
            if (isAllowedWebUrl(uri)) {
              if (widget.linkStyle != null) {
                style = style.merge(widget.linkStyle);
              } else {
                style = style.copyWith(color: context.palette.link);
                decorations.add(TextDecoration.underline);
              }
              onTap ??= () {
                final link = WebLinkParser.current().parse(Uri.parse(uri));
                if (link is WebLinkDestination) {
                  context.push(link.location);
                } else {
                  UrlLauncher.launchExternalUrl(uri, context: context);
                }
              };
            }
          case MentionFacetFeature(did: final did):
            style = style.copyWith(
              color: context.palette.accent,
              // Only set a weight when none is set yet, so an already-merged
              // bold (w700) isn't clobbered down to w600
              fontWeight: style.fontWeight ?? FontWeight.w600,
            );
            // Federation-supplied DID goes into a router path: only wire
            // navigation for structurally valid DIDs (a value like
            // "../login" would otherwise normalize into another route).
            // Invalid DIDs render styled but not tappable.
            if (_didPattern.hasMatch(did)) {
              final mentionText = widget.text.substring(
                rf.charStart,
                rf.charEnd,
              );
              onTap ??= () => _openMention(context, did, mentionText);
            }
          case SpoilerFacetFeature():
            if (spoiler == null) {
              spoiler = rf;
              spoilerFeature = feature;
            }
          case BlockquoteFacetFeature():
            if (approximateBlocks) {
              style = style.copyWith(
                fontStyle: FontStyle.italic,
                // Muted color only when no earlier feature (link/mention)
                // already set one
                color: style.color ?? context.palette.textSecondary,
              );
            }
          case HeadingFacetFeature():
            if (approximateBlocks) {
              style = style.copyWith(fontWeight: FontWeight.w700);
            }
          case CodeBlockFacetFeature():
            if (approximateBlocks) {
              style = _monospace(style)
                  .copyWith(backgroundColor: context.palette.recessed);
            }
          case ImageFacetFeature():
            break; // Accepted placements render as blocks, rejected as text
          case UnknownFacetFeature():
            break; // Open union: unknown features render as plain text
        }
      }
    }

    if (decorations.isNotEmpty) {
      style = style.copyWith(decoration: TextDecoration.combine(decorations));
    }

    String? semanticsLabel;
    if (spoiler != null) {
      final palette = context.palette;
      final key = '${spoiler.charStart}:${spoiler.charEnd}';
      if (_revealedSpoilers.contains(key)) {
        style = style.copyWith(
          backgroundColor: palette.recessed.withValues(alpha: 0.5),
        );
        // Revealed: onTap YIELDS to link/mention, so a revealed spoilered
        // link launches (and consequently cannot be re-hidden) — deliberate
        onTap ??= () => setState(() => _revealedSpoilers.remove(key));
      } else {
        // Redacted: placeholder text (the real text must not be selectable
        // or copyable), glyphs invisible, background solid; tap to reveal
        runText = _concealed(runText);
        style = style.copyWith(
          color: Colors.transparent,
          backgroundColor: palette.recessed,
          decoration: TextDecoration.none,
        );
        // Screen readers must not speak the concealed text
        final reason = spoilerFeature?.reason;
        semanticsLabel = reason != null
            ? 'Spoiler: $reason. Tap to reveal.'
            : 'Spoiler. Tap to reveal.';
        // Hidden: onTap HARD-overrides link/mention so a concealed URL
        // can't launch before the reader chooses to reveal it — deliberate
        onTap = () => setState(() => _revealedSpoilers.add(key));
      }
    }

    GestureRecognizer? recognizer;
    if (onTap != null) {
      final tapRecognizer = TapGestureRecognizer()..onTap = onTap;
      _recognizers.add(tapRecognizer);
      recognizer = tapRecognizer;
    }

    // Quoting a selection leaves a spoiler out, concealed or revealed.
    return spoiler != null
        ? UnquotableTextSpan(
            text: runText,
            style: style,
            recognizer: recognizer,
            semanticsLabel: semanticsLabel,
          )
        : TextSpan(
            text: runText,
            style: style,
            recognizer: recognizer,
            semanticsLabel: semanticsLabel,
          );
  }

  /// Structural DID shape (method + method-specific id); mentions with DIDs
  /// that don't match are rendered styled but never made tappable, since the
  /// DID is interpolated into a router path.
  static final _didPattern = RegExp(r'^did:[a-z0-9]+:[A-Za-z0-9._:%-]+$');

  /// Navigates to the mentioned user or community
  ///
  /// The facet only carries a DID; the text prefix distinguishes users ('@')
  /// from communities ('!'). Known limitation: a malformed facet range that
  /// excludes the prefix character makes the heuristic misroute (community
  /// mentions would open as profiles) — the facet itself carries no
  /// user-vs-community discriminator to check against.
  void _openMention(BuildContext context, String did, String mentionText) {
    final route = mentionText.startsWith('!')
        ? '/community/$did'
        : '/profile/$did';
    context.push(route);
  }
}
