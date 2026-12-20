import 'dart:math' as math;

import 'package:flutter/cupertino.dart'
    show
        cupertinoDesktopTextSelectionHandleControls,
        cupertinoTextSelectionHandleControls;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// Builds extra context menu items for a [SeparatedSelectionArea], appended
/// after the platform's own items.
typedef SelectionMenuItemsBuilder = List<ContextMenuButtonItem> Function(
  BuildContext context,
  SeparatedSelectionAreaState area,
);

/// A run of text that [SeparatedSelectionAreaState.quotableText] leaves
/// out, such as a spoiler, concealed or revealed. Copy still includes it.
///
/// It takes effect inside a [QuotableParagraph] that renders it.
class UnquotableTextSpan extends TextSpan {
  const UnquotableTextSpan({
    super.text,
    super.style,
    super.recognizer,
    super.semanticsLabel,
  });
}

/// Selected content that also carries the part of it that may be quoted.
class _QuotableContent extends SelectedContent {
  const _QuotableContent({required super.plainText, required this.quotable});

  final String quotable;
}

/// The part of [content] that may be quoted: all of it unless it says
/// otherwise.
String _quotableOf(SelectedContent content) =>
    content is _QuotableContent ? content.quotable : content.plainText;

/// A [StaticSelectionContainerDelegate] whose copied text puts exactly one
/// `\n` between the selected text of consecutive child selectables, so
/// sibling `Text` widgets copy as separate lines. Its content's quotable
/// text is joined the same way, skipping children with nothing quotable.
class SeparatedSelectionContainerDelegate
    extends StaticSelectionContainerDelegate {
  // Registering with the parent region queues a post-frame update without
  // requesting a frame; request one so a region mounted while idle works.
  @override
  void didChangeSelectables() {
    super.didChangeSelectables();
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  SelectedContent? getSelectedContent() {
    final contents = [
      for (final selectable in selectables)
        if (selectable.getSelectedContent() case final SelectedContent content
            when content.plainText.isNotEmpty)
          content,
    ];
    if (contents.isEmpty) {
      return null;
    }
    return _QuotableContent(
      plainText: [for (final content in contents) content.plainText].join('\n'),
      quotable: [
        for (final content in contents)
          if (_quotableOf(content) case final String text when text.isNotEmpty)
            text,
      ].join('\n'),
    );
  }
}

/// A selection container around [child], whose only selectable content is
/// [text]'s paragraph; its selected content marks the runs of every
/// [UnquotableTextSpan] in the text's span as not quotable.
class QuotableParagraph extends StatefulWidget {
  const QuotableParagraph({super.key, required this.text, required this.child});

  /// [child] (by default [text] itself) in a [QuotableParagraph] when
  /// [text]'s span holds an [UnquotableTextSpan]; [child] otherwise.
  static Widget wrap(Text text, {Widget? child}) =>
      _spanOf(text).visitChildren((span) => span is! UnquotableTextSpan)
      ? child ?? text
      : QuotableParagraph(text: text, child: child ?? text);

  /// The one paragraph [child] renders.
  final Text text;

  final Widget child;

  @override
  State<QuotableParagraph> createState() => _QuotableParagraphState();
}

class _QuotableParagraphState extends State<QuotableParagraph> {
  late final _QuotableParagraphDelegate _delegate = _QuotableParagraphDelegate(
    _spanOf(widget.text),
  );

  @override
  void didUpdateWidget(QuotableParagraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    _delegate.span = _spanOf(widget.text);
  }

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _delegate, child: widget.child);
}

/// The delegate of a [QuotableParagraph]: its selectables hold one
/// paragraph of [span] (its fragments, or a scrollable around them), whose
/// selections are offsets into the paragraph's rendered text.
class _QuotableParagraphDelegate extends SeparatedSelectionContainerDelegate {
  _QuotableParagraphDelegate(this.span);

  InlineSpan span;

  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    if (content == null) {
      return null;
    }
    final text = span.toPlainText(includeSemanticsLabels: false);
    final unquotable = _unquotableRanges(span);
    final quotable = <String>[];
    for (final selectable in selectables) {
      final selection = selectable.getSelection();
      if (selection == null) {
        continue;
      }
      final start = math.min(selection.startOffset, selection.endOffset);
      final end = math.max(selection.startOffset, selection.endOffset);
      final kept = StringBuffer();
      var position = start;
      var lastKeptEnd = start;
      void keepUntil(int limit) {
        if (position >= limit) {
          return;
        }
        // Don't turn the two sides of an omission into a new word or
        // handle. Adjacent excluded spans leave just one gap.
        if (kept.isNotEmpty &&
            text[lastKeptEnd - 1].trim().isNotEmpty &&
            text[position].trim().isNotEmpty) {
          kept.write(' ');
        }
        kept.write(text.substring(position, limit));
        lastKeptEnd = limit;
      }

      for (final range in unquotable) {
        if (range.end <= position || range.start >= end) {
          continue;
        }
        keepUntil(range.start);
        position = range.end;
      }
      keepUntil(end);
      if (kept.isNotEmpty) {
        quotable.add(kept.toString());
      }
    }
    return _QuotableContent(
      plainText: content.plainText,
      quotable: quotable.join('\n'),
    );
  }
}

/// The span [text] renders.
InlineSpan _spanOf(Text text) => text.textSpan ?? TextSpan(text: text.data);

/// The offsets of [span]'s plain text that [UnquotableTextSpan]s cover, in
/// order; a placeholder counts as one character.
List<TextRange> _unquotableRanges(InlineSpan span) {
  final ranges = <TextRange>[];
  var offset = 0;
  void visit(InlineSpan span, {required bool unquotable}) {
    if (span is! TextSpan) {
      offset += 1;
      return;
    }
    final inside = unquotable || span is UnquotableTextSpan;
    final length = span.text?.length ?? 0;
    if (inside && length > 0) {
      ranges.add(TextRange(start: offset, end: offset + length));
    }
    offset += length;
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, unquotable: inside);
    }
  }

  visit(span, unquotable: false);
  return ranges;
}

/// The root delegate of a [SeparatedSelectionArea]: it links a selection
/// handle only while [isVisible] holds for its selection point, the way a
/// [Scrollable] hides the handles of what it scrolls out of view, so the
/// selection stays while its handles are not painted.
///
/// While the region asks for handles it checks again after every frame, so
/// a viewport that resizes or moves without scrolling (the keyboard, a
/// rotation, a sibling appearing) hides or shows them too.
class _VisibleHandlesDelegate extends SeparatedSelectionContainerDelegate {
  _VisibleHandlesDelegate(this.isVisible) {
    addListener(updateHandles);
  }

  /// Whether the handle at this selection point may show.
  final bool Function(SelectionPoint point) isVisible;

  /// The handle layers the region asked for.
  LayerLink? _startHandle;
  LayerLink? _endHandle;

  /// The handle layers last linked, so an unchanged check links nothing
  /// (linking repaints the text).
  LayerLink? _linkedStart;
  LayerLink? _linkedEnd;

  bool _checkScheduled = false;
  bool _disposed = false;

  @override
  void pushHandleLayers(LayerLink? startHandle, LayerLink? endHandle) {
    _startHandle = startHandle;
    _endHandle = endHandle;
    updateHandles();
  }

  /// Links each handle whose selection point [isVisible].
  void updateHandles() {
    if (_disposed) {
      return;
    }
    LayerLink? linkIfShown(LayerLink? handle, SelectionPoint? point) =>
        handle != null && point != null && isVisible(point) ? handle : null;
    final start = linkIfShown(_startHandle, value.startSelectionPoint);
    final end = linkIfShown(_endHandle, value.endSelectionPoint);
    if (start != _linkedStart || end != _linkedEnd) {
      _linkedStart = start;
      _linkedEnd = end;
      super.pushHandleLayers(start, end);
    }
    if (_startHandle != null || _endHandle != null) {
      _scheduleCheck();
    }
  }

  /// Runs [updateHandles] after the next frame, which schedules none.
  void _scheduleCheck() {
    if (_checkScheduled) {
      return;
    }
    _checkScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      updateHandles();
    }, debugLabel: 'SeparatedSelectionArea.updateHandles');
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// A [SelectionContainer] whose child selectables copy joined by one
/// newline. Its delegate lives exactly as long as this widget's element.
class SeparatedSelectionContainer extends StatefulWidget {
  const SeparatedSelectionContainer({super.key, required this.child});

  final Widget child;

  @override
  State<SeparatedSelectionContainer> createState() =>
      _SeparatedSelectionContainerState();
}

class _SeparatedSelectionContainerState
    extends State<SeparatedSelectionContainer> {
  final SeparatedSelectionContainerDelegate _delegate =
      SeparatedSelectionContainerDelegate();

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _delegate, child: widget.child);
}

/// A self-contained [SelectionArea] for one block of text.
///
/// Selection never crosses into another region, sibling `Text` widgets copy
/// joined by one newline, and tapping outside this region (and its
/// handles and toolbar) clears the selection.
///
/// Inside a vertical [Scrollable], a handle shows only while its selection
/// point is in the scroll's viewport and the handle as painted stays within
/// the viewport's top and bottom, and the toolbar stays below the viewport's
/// top.
///
/// A region built with [focusable] false never takes focus, so selecting in
/// it leaves focus (and the keyboard) where it was. Its selection clears on a
/// tap outside it, a pointer down in another region, when its route stops
/// being current, or when the host calls
/// [SeparatedSelectionAreaState.clearSelection] through a key.
class SeparatedSelectionArea extends StatefulWidget {
  const SeparatedSelectionArea({
    super.key,
    required this.child,
    this.focusable = true,
    this.extraMenuItemsBuilder,
    this.menuListenable,
  });

  final Widget child;

  /// Whether the region's selection takes keyboard focus. Fixed for the
  /// lifetime of the region's state.
  final bool focusable;

  /// Items appended after the platform's own context menu items; null keeps
  /// the default menu unchanged.
  final SelectionMenuItemsBuilder? extraMenuItemsBuilder;

  /// Refreshes open menu actions when their eligibility changes elsewhere.
  final Listenable? menuListenable;

  @override
  State<SeparatedSelectionArea> createState() => SeparatedSelectionAreaState();
}

class SeparatedSelectionAreaState extends State<SeparatedSelectionArea> {
  static final Set<SeparatedSelectionAreaState> _mounted = {};

  late final _VisibleHandlesDelegate _delegate;
  late final FocusNode _focusNode;
  final GlobalKey<SelectionAreaState> _selectionAreaKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _delegate = _VisibleHandlesDelegate(_isInViewport);
    _focusNode = FocusNode(
      debugLabel: 'SeparatedSelectionArea',
      canRequestFocus: widget.focusable,
    );
    _mounted.add(this);
  }

  @override
  void didUpdateWidget(SeparatedSelectionArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    assert(
      widget.focusable == oldWidget.focusable,
      'SeparatedSelectionArea.focusable cannot change; give the region a new '
      'key instead.',
    );
  }

  /// Clears this region's selection, along with its handles and toolbar.
  void clearSelection() {
    _selectionAreaKey.currentState?.selectableRegion.clearSelection();
  }

  /// The current selection's plain text, as Copy joins it, with the runs of
  /// every [UnquotableTextSpan] (spoilers, concealed or revealed) left out;
  /// '' when nothing quotable is selected.
  String get quotableText => switch (_delegate.getSelectedContent()) {
    final SelectedContent content => _quotableOf(content),
    null => '',
  };

  /// Whether this region's route is the current one; true outside a route.
  bool _isRouteCurrent = true;

  /// The vertical scroll this region sits in, if any.
  ScrollableState? _scrollable;

  /// The position of [_scrollable] that handle visibility listens to. A
  /// Scrollable replaces its position when its physics, controller or
  /// configuration change, so this is tracked apart from [_scrollable].
  ScrollPosition? _scrollPosition;

  /// The global rect of [_scrollable]'s viewport; null outside a scroll.
  Rect? _viewportRect() {
    final viewport = _scrollable?.context.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) {
      return null;
    }
    return MatrixUtils.transformRect(
      viewport.getTransformTo(null),
      Offset.zero & viewport.size,
    );
  }

  final GlobalKey _containerKey = GlobalKey();

  /// Whether the handle at [point] paints inside the viewport: the point is
  /// in it and the handle as painted (a Cupertino knob above the line, a
  /// Material handle below it) stays within its top and bottom. True outside
  /// a scroll. The handle may overhang the viewport's sides, as a Material
  /// handle at the start of a line does.
  bool _isInViewport(SelectionPoint point) {
    final viewport = _viewportRect();
    final container = _containerKey.currentContext?.findRenderObject();
    if (viewport == null || container is! RenderBox || !container.attached) {
      return true;
    }
    final toGlobal = container.getTransformTo(null);
    if (!viewport.contains(
      MatrixUtils.transformPoint(toGlobal, point.localPosition),
    )) {
      return false;
    }
    final handle = _handleRect(point);
    if (handle == null) {
      return true;
    }
    final painted = MatrixUtils.transformRect(toGlobal, handle);
    return painted.top >= viewport.top && painted.bottom <= viewport.bottom;
  }

  /// The rect the handle at [point] paints, local to the selection
  /// container, placed the way SelectableRegion places it (the handle
  /// anchor on the selection point); null before the first build.
  Rect? _handleRect(SelectionPoint point) {
    final controls = _selectionControls;
    if (controls == null) {
      return null;
    }
    return (point.localPosition -
            controls.getHandleAnchor(point.handleType, point.lineHeight)) &
        controls.getHandleSize(point.lineHeight);
  }

  void _onScroll() {
    _selectionAreaKey.currentState?.selectableRegion.hideToolbar(false);
    _delegate.updateHandles();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    final position = _scrollable?.position;
    if (position != _scrollPosition) {
      _scrollPosition?.removeListener(_onScroll);
      _scrollPosition = position?..addListener(_onScroll);
    }
    final isRouteCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final wasRouteCurrent = _isRouteCurrent;
    _isRouteCurrent = isRouteCurrent;
    // A focusable region's selection clears when a pushed route takes its
    // focus; a non-focusable one has no focus to lose, so clear it here.
    // Clearing hides the handle overlay, which cannot change during build.
    if (!widget.focusable && wasRouteCurrent && !isRouteCurrent) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          clearSelection();
        }
      });
    }
  }

  /// Whether this region may be showing a selection: a focusable region
  /// clears its selection when it loses focus, a non-focusable one never
  /// has focus and clears its selection when its route stops being current.
  bool get _mayShowSelection =>
      _focusNode.hasFocus || (!widget.focusable && _isRouteCurrent);

  @override
  void dispose() {
    _mounted.remove(this);
    _scrollPosition?.removeListener(_onScroll);
    _delegate.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// Unfocuses every other focusable region and clears every other
  /// non-focusable region's selection.
  void _unfocusOtherRegions() {
    for (final region in _mounted) {
      if (region == this) {
        continue;
      }
      if (!region.widget.focusable) {
        region.clearSelection();
      } else if (region._focusNode.hasFocus) {
        region._focusNode.unfocus();
      }
    }
  }

  /// Whether [globalPosition] is inside the touch target of a selection
  /// handle that another region shows.
  bool _isOnOtherRegionHandle(Offset globalPosition) {
    for (final region in _mounted) {
      if (region != this &&
          region._mayShowSelection &&
          region._handleTargetContains(globalPosition)) {
        return true;
      }
    }
    return false;
  }

  /// Mirrors how SelectableRegion places its handles (the handle anchor on
  /// the selection point) and how the handle overlay grows its hit area to
  /// at least [kMinInteractiveDimension], using only public APIs.
  bool _handleTargetContains(Offset globalPosition) {
    final controls = _selectionControls;
    final geometry = _delegate.value;
    if (controls == null || geometry.status == SelectionStatus.none) {
      return false;
    }
    final toGlobal = _delegate.getTransformTo(null);
    for (final point in [
      if (_delegate._linkedStart != null) geometry.startSelectionPoint,
      if (_delegate._linkedEnd != null) geometry.endSelectionPoint,
    ]) {
      if (point == null) {
        continue;
      }
      final handle = _handleRect(point)!;
      final target = handle.expandToInclude(
        Rect.fromCircle(
          center: handle.center,
          radius: kMinInteractiveDimension / 2,
        ),
      );
      if (MatrixUtils.transformRect(
        toGlobal,
        target,
      ).contains(globalPosition)) {
        return true;
      }
    }
    return false;
  }

  TextSelectionControls? _selectionControls;

  /// The platform's menu, with [SeparatedSelectionArea.extraMenuItemsBuilder]'s
  /// items after its own.
  Widget _buildContextMenu(
    BuildContext context,
    SelectableRegionState selectableRegionState,
  ) {
    final extraMenuItemsBuilder = widget.extraMenuItemsBuilder;
    Widget buildToolbar(BuildContext context) => extraMenuItemsBuilder == null
        ? AdaptiveTextSelectionToolbar.selectableRegion(
            selectableRegionState: selectableRegionState,
          )
        : AdaptiveTextSelectionToolbar.buttonItems(
            anchors: selectableRegionState.contextMenuAnchors,
            buttonItems: [
              ...selectableRegionState.contextMenuButtonItems,
              ...extraMenuItemsBuilder(context, this),
            ],
          );
    final listenable = widget.menuListenable;
    final toolbar = listenable == null
        ? buildToolbar(context)
        : ListenableBuilder(
            listenable: listenable,
            builder: (context, _) => buildToolbar(context),
          );
    final viewport = _viewportRect();
    if (viewport == null) {
      return toolbar;
    }
    // The toolbar keeps below the top padding, so it goes under the
    // selection rather than above the viewport
    final mediaQuery = MediaQuery.of(context);
    return MediaQuery(
      data: mediaQuery.copyWith(
        padding: mediaQuery.padding.copyWith(
          top: math.max(mediaQuery.padding.top, viewport.top),
        ),
      ),
      child: toolbar,
    );
  }

  @override
  Widget build(BuildContext context) {
    // The same platform controls SelectionArea picks by default, passed
    // explicitly so handle targets can be computed from them.
    final controls = _selectionControls = switch (Theme.of(context).platform) {
      TargetPlatform.android ||
      TargetPlatform.fuchsia => materialTextSelectionHandleControls,
      TargetPlatform.linux ||
      TargetPlatform.windows => desktopTextSelectionHandleControls,
      TargetPlatform.iOS => cupertinoTextSelectionHandleControls,
      TargetPlatform.macOS => cupertinoDesktopTextSelectionHandleControls,
    };
    // SelectableRegion only clears on outside taps on web; losing focus
    // clears it everywhere. Handles, toolbar and other regions share the
    // SelectableRegion tap group, so tapping them is not "outside".
    // A pointer down in this region unfocuses every other region (or clears
    // a non-focusable one's selection) directly:
    // a quick tap won by a child recognizer (a link, a GestureDetector) never
    // reaches this region's own recognizer, so focus would not move.
    // A handle's touch target is larger than its painted handle, and a
    // pointer in that margin still hit-tests the page below. Where another
    // region's handle target overlaps this region, this region's listener
    // and recognizers stay out of the hit test, so the pointer neither
    // unfocuses that region nor starts a competing drag here. The tap region
    // is translucent so that pointer still counts as inside the group.
    return TapRegion(
      groupId: SelectableRegion,
      behavior: HitTestBehavior.translucent,
      onTapOutside: (_) =>
          widget.focusable ? _focusNode.unfocus() : clearSelection(),
      child: _HitTestExclusion(
        excludes: _isOnOtherRegionHandle,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _unfocusOtherRegions(),
          child: SelectionArea(
            key: _selectionAreaKey,
            focusNode: _focusNode,
            selectionControls: controls,
            contextMenuBuilder: _buildContextMenu,
            child: SelectionContainer(
              key: _containerKey,
              delegate: _delegate,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Leaves its subtree out of hit testing at global positions [excludes]
/// returns true for.
class _HitTestExclusion extends SingleChildRenderObjectWidget {
  const _HitTestExclusion({required this.excludes, super.child});

  final bool Function(Offset globalPosition) excludes;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHitTestExclusion(excludes);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHitTestExclusion renderObject,
  ) {
    renderObject.excludes = excludes;
  }
}

class _RenderHitTestExclusion extends RenderProxyBox {
  _RenderHitTestExclusion(this.excludes);

  bool Function(Offset globalPosition) excludes;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (excludes(localToGlobal(position))) {
      return false;
    }
    return super.hitTest(result, position: position);
  }
}

/// Marks a subtree whose cards copy only their content: inside it, every
/// [ContentOnlySelectionExclusion] leaves selection. Outside it the cards
/// render exactly as they would without it.
class ContentOnlySelectionScope extends InheritedWidget {
  const ContentOnlySelectionScope({super.key, required super.child});

  static bool isActive(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ContentOnlySelectionScope>() !=
      null;

  @override
  bool updateShouldNotify(ContentOnlySelectionScope oldWidget) => false;
}

/// A non-content part of a card (author, timestamps, embeds, controls).
///
/// Inside a [ContentOnlySelectionScope] it is neither selected nor copied,
/// and a long-press on it starts no selection. Elsewhere it is [child]
/// unchanged, so a long-press still reaches the card's own handler.
class ContentOnlySelectionExclusion extends StatelessWidget {
  const ContentOnlySelectionExclusion({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!ContentOnlySelectionScope.isActive(context)) {
      return child;
    }
    // Claims the long-press so the enclosing area does not select the
    // nearest word, also on empty space between the children (translucent);
    // excludeFromSemantics keeps the child's semantics as is.
    return SelectionContainer.disabled(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: () {},
        excludeFromSemantics: true,
        child: child,
      ),
    );
  }
}
