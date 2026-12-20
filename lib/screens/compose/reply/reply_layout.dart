import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'pane_handle.dart';

/// Build counts of the reply screen's panes, read by tests.
@visibleForTesting
abstract final class ReplyPaneBuildCounts {
  static int context = 0;
  static int editor = 0;
}

/// The context pane's two sizes: Peek (the default) and Split. Read, the
/// keyboard-down state, is on top of either and returns to it.
enum ContextPaneState { peek, split }

/// The height of the handle row between the context pane and the editor.
const replyPaneHandleHeight = 48.0;

/// Above this speed, in logical pixels per second, a released handle goes
/// in the fling direction instead of to the nearer state.
const _flingVelocity = 300.0;

/// The context pane's state and the handle's resize, shared by the handle,
/// the pane's content and the layout.
class ReplyPaneController extends ChangeNotifier {
  ReplyPaneController({required TickerProvider vsync})
    : expansion = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 250),
      ) {
    expansion.addStatusListener(_onExpansionStatus);
  }

  /// Where the pane is between its Peek height (0) and its Split height (1).
  final AnimationController expansion;

  /// The context pane's scroll.
  final ScrollController contextScroll = ScrollController();

  /// The editor and attachments scroll together when height is constrained.
  final ScrollController columnScroll = ScrollController();

  /// Whether Peek leaves anything of the parent out (clamped text, media);
  /// set by the parent's Peek rendering.
  final ValueNotifier<bool> peekLeavesOut = ValueNotifier(false);

  ContextPaneState _state = ContextPaneState.peek;
  bool _showsFullContent = false;
  bool _reading = false;

  /// The state the pane is in or heading to; in Read, the one to restore.
  ContextPaneState get state => _state;

  /// Whether the screen is in Read: the parent in full over the draft
  /// strip, the editor kept mounted but hidden.
  bool get reading => _reading;

  /// Whether the pane renders the whole parent: in Split and Read, and
  /// whenever the pane is taller than Peek (a drag, or the way back to
  /// Peek).
  bool get showsFullContent => _showsFullContent || _reading;

  /// The Peek and Split heights at the last layout, for the drag.
  double _peekHeight = 0;
  double _splitHeight = 0;

  /// The natural height of the Peek content at its last Peek layout.
  double _peekContentHeight = 0;

  /// The editor's size at its last layout outside Read, kept in Read so its
  /// scroll offset does not clamp.
  Size _editorSize = Size.zero;

  /// Goes to Split; in Read, makes Split the state to restore instead.
  void expand() {
    if (_reading) {
      expansion.value = 1;
      _update(ContextPaneState.split, fullContent: true);
      return;
    }
    // A drag already aligned the full content to the parent at dragStart.
    if (!_showsFullContent) {
      _resetContextScroll();
    }
    _update(ContextPaneState.split, fullContent: true);
    expansion.animateTo(1, curve: Curves.easeOutCubic);
  }

  void collapse() {
    if (_state != ContextPaneState.peek ||
        (expansion.isDismissed && _showsFullContent)) {
      _resetContextScroll();
    }
    if (expansion.isDismissed) {
      // Already at Peek height: no animation will report dismissed
      _update(ContextPaneState.peek, fullContent: false);
      return;
    }
    _update(ContextPaneState.peek, fullContent: _showsFullContent);
    expansion.animateBack(0, curve: Curves.easeOutCubic);
  }

  void toggle() => _state == ContextPaneState.split ? collapse() : expand();

  /// Whether a handle drag is in progress.
  bool _dragging = false;

  void dragStart() {
    _dragging = true;
    expansion.stop();
    if (!_showsFullContent) {
      _resetContextScroll();
      _update(_state, fullContent: true);
    }
  }

  /// Moves the pane's bottom edge by [delta] logical pixels.
  void dragUpdate(double delta) {
    if (!_dragging) {
      return;
    }
    final span = _splitHeight - _peekHeight;
    // Equal heights still have two content states. Drag one handle height
    // to traverse them even though the divider itself cannot move.
    expansion.value += delta / (span > 0 ? span : replyPaneHandleHeight);
  }

  /// Snaps to the fling direction above [_flingVelocity], else to the
  /// nearer state.
  void dragEnd(double velocity) {
    if (!_dragging) {
      return;
    }
    _dragging = false;
    final toSplit = velocity.abs() > _flingVelocity
        ? velocity > 0
        : expansion.value >= 0.5;
    toSplit ? expand() : collapse();
  }

  void _cancelDrag() {
    if (_dragging) {
      _dragging = false;
      final split = _state == ContextPaneState.split;
      if (!split) {
        _resetContextScroll();
      }
      _update(_state, fullContent: split);
      expansion.value = split ? 1 : 0;
    }
  }

  /// Enters Read, cancelling a handle drag back to the state it started
  /// from.
  void enterRead() {
    if (_reading) {
      return;
    }
    _cancelDrag();
    // Settle before Read owns the scroll. A late collapse completion
    // would otherwise reset a scroll the user started in Read.
    if (expansion.isAnimating) {
      expansion.value = _state == ContextPaneState.split ? 1 : 0;
    }
    // Peek's content gives way to the full parent
    if (!_showsFullContent) {
      _resetContextScroll();
    }
    _reading = true;
    notifyListeners();
  }

  /// Leaves Read for the state it was entered from.
  void leaveRead() {
    if (!_reading) {
      return;
    }
    if (!_showsFullContent) {
      _resetContextScroll();
    }
    _reading = false;
    notifyListeners();
  }

  void _resetContextScroll() {
    if (contextScroll.hasClients) {
      contextScroll.jumpTo(0);
    }
  }

  void _update(ContextPaneState state, {required bool fullContent}) {
    if (state == _state && fullContent == _showsFullContent) {
      return;
    }
    _state = state;
    _showsFullContent = fullContent;
    notifyListeners();
  }

  void _onExpansionStatus(AnimationStatus status) {
    // A drag back to Peek height keeps the full content under the finger
    if (!_dragging &&
        status == AnimationStatus.dismissed &&
        _state == ContextPaneState.peek) {
      // Peek's content starts at its top, whatever the full content showed
      if (_showsFullContent) {
        _resetContextScroll();
      }
      _update(ContextPaneState.peek, fullContent: false);
    }
  }

  @override
  void dispose() {
    expansion.dispose();
    contextScroll.dispose();
    columnScroll.dispose();
    peekLeavesOut.dispose();
    super.dispose();
  }
}

/// One of the reply screen's panes: a [RepaintBoundary] under the pane's
/// key that counts its builds.
class ReplyPane extends StatelessWidget {
  const ReplyPane.context({required this.child, super.key}) : _isContext = true;

  const ReplyPane.editor({required this.child, super.key}) : _isContext = false;

  final bool _isContext;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (_isContext) {
      ReplyPaneBuildCounts.context++;
    } else {
      ReplyPaneBuildCounts.editor++;
    }
    return RepaintBoundary(
      key: ValueKey(_isContext ? 'replyContextPane' : 'replyEditorPane'),
      child: child,
    );
  }
}

/// Which parts the layout builds; a change rebuilds the layout, never the
/// panes.
@immutable
class _PaneShape {
  const _PaneShape({
    required this.contextShown,
    required this.handleShown,
    required this.fallback,
  });

  final bool contextShown;
  final bool handleShown;

  /// Rule 5: the editor and attachments scroll as one column.
  final bool fallback;

  @override
  bool operator ==(Object other) =>
      other is _PaneShape &&
      other.contextShown == contextShown &&
      other.handleShown == handleShown &&
      other.fallback == fallback;

  @override
  int get hashCode => Object.hash(contextShown, handleShown, fallback);
}

enum _Slot { context, handle, editor, attachments, column, draftStrip }

/// The context pane, the handle, the editor pane and the
/// attachment row, sharing the height between the header and the bar.
///
/// Pane sizes are worked out in layout, so a keyboard inset frame
/// rebuilds no pane; only crossing a hide threshold rebuilds the layout:
/// 1. the editor keeps [editorMinimumHeight];
/// 2. Split takes 60% of the available height, clamped by rule 1;
/// 3. Peek takes at most 40%, its content scrolling;
/// 4. drop the handle before hiding the parent's author row;
/// 5. when the editor still does not fit, the editor and the
///    attachments scroll as one column.
///
/// In Read the context pane takes the height down to
/// [draftStrip], and the editor stays mounted but hidden; the screen
/// rebuilds the layout when Read starts or ends.
class ReplyPaneLayout extends StatefulWidget {
  const ReplyPaneLayout({
    required this.controller,
    required this.editorPane,
    required this.editorMinimumHeight,
    required this.contextMinimumHeight,
    this.contextPane,
    this.attachments,
    this.draftStrip,
    super.key,
  });

  final ReplyPaneController controller;

  /// The context pane; null when there is no context (editing).
  final Widget? contextPane;
  final Widget editorPane;

  /// Under the editor; null when empty.
  final Widget? attachments;

  /// The collapsed editor shown in Read.
  final Widget? draftStrip;

  /// The editor pane's least height: 3 lines and its padding.
  final double editorMinimumHeight;

  /// The context pane's least height: the parent's author row.
  final double contextMinimumHeight;

  @override
  State<ReplyPaneLayout> createState() => _ReplyPaneLayoutState();
}

class _ReplyPaneLayoutState extends State<ReplyPaneLayout> {
  /// Keeps the editor's state when it moves into or out of the column.
  final GlobalKey _editorKey = GlobalKey();

  late _PaneShape _shape = _PaneShape(
    contextShown: widget.contextPane != null,
    handleShown: false,
    fallback: false,
  );

  /// The shape the last layout asked for, applied after the frame.
  _PaneShape? _pendingShape;

  void _requestShape(_PaneShape shape) {
    if (_pendingShape == null && shape == _shape) {
      return;
    }
    // A second layout in the same frame can revert the first request.
    final schedule = _pendingShape == null;
    _pendingShape = shape;
    if (schedule) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        final next = _pendingShape;
        _pendingShape = null;
        if (!mounted || next == null || next == _shape) {
          return;
        }
        if (!next.handleShown) {
          widget.controller._cancelDrag();
        }
        // Removing the context disposes its SelectionArea. Dispatching a
        // separate clear here can race the region's selectable updates.
        setState(() => _shape = next);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final delegate = _PaneLayoutDelegate(
      controller: controller,
      shape: _shape,
      hasContext: widget.contextPane != null,
      editorMinimumHeight: widget.editorMinimumHeight,
      contextMinimumHeight: widget.contextMinimumHeight,
      onShape: _requestShape,
    );
    final reading = controller.reading;
    // Hidden in Read without unmounting, so its caret and scroll survive
    final editor = Offstage(
      offstage: reading,
      child: ExcludeFocusTraversal(
        excluding: reading,
        child: KeyedSubtree(key: _editorKey, child: widget.editorPane),
      ),
    );
    final contextPane = widget.contextPane;
    final draftStrip = widget.draftStrip;
    if (reading) {
      return CustomMultiChildLayout(
        delegate: delegate,
        children: [
          if (contextPane != null)
            LayoutId(id: _Slot.context, child: contextPane),
          LayoutId(id: _Slot.editor, child: editor),
          if (draftStrip != null)
            LayoutId(id: _Slot.draftStrip, child: draftStrip),
        ],
      );
    }
    final attachments = widget.attachments;
    if (_shape.fallback) {
      return CustomMultiChildLayout(
        delegate: delegate,
        children: [
          LayoutId(
            id: _Slot.column,
            child: SingleChildScrollView(
              controller: controller.columnScroll,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: widget.editorMinimumHeight, child: editor),
                  ?attachments,
                ],
              ),
            ),
          ),
        ],
      );
    }
    return CustomMultiChildLayout(
      delegate: delegate,
      children: [
        if (contextPane != null && _shape.contextShown)
          LayoutId(id: _Slot.context, child: contextPane),
        if (_shape.handleShown)
          LayoutId(
            id: _Slot.handle,
            child: PaneHandle(
              key: const ValueKey('replyPaneHandle'),
              controller: controller,
            ),
          ),
        LayoutId(id: _Slot.editor, child: editor),
        if (attachments != null)
          LayoutId(id: _Slot.attachments, child: attachments),
      ],
    );
  }
}

class _PaneLayoutDelegate extends MultiChildLayoutDelegate {
  _PaneLayoutDelegate({
    required this.controller,
    required this.shape,
    required this.hasContext,
    required this.editorMinimumHeight,
    required this.contextMinimumHeight,
    required this.onShape,
  }) : super(
         relayout: Listenable.merge([
           controller,
           controller.expansion,
           controller.peekLeavesOut,
         ]),
       );

  final ReplyPaneController controller;
  final _PaneShape shape;
  final bool hasContext;
  final double editorMinimumHeight;
  final double contextMinimumHeight;
  final ValueChanged<_PaneShape> onShape;

  @override
  void performLayout(Size size) {
    final width = size.width;
    if (controller.reading) {
      _layoutRead(size);
      return;
    }
    if (shape.fallback) {
      controller._editorSize = Size(width, editorMinimumHeight);
      layoutChild(_Slot.column, BoxConstraints.tight(size));
      positionChild(_Slot.column, Offset.zero);
      // The column holds the editor at its least height,
      // then the attachments: it ends once the editor fits beside them
      final columnScroll = controller.columnScroll;
      final position = columnScroll.hasClients ? columnScroll.position : null;
      if (position != null &&
          position.hasContentDimensions &&
          position.maxScrollExtent <= 0) {
        onShape(
          const _PaneShape(
            contextShown: false,
            handleShown: false,
            fallback: false,
          ),
        );
      }
      return;
    }

    var attachmentsHeight = 0.0;
    if (hasChild(_Slot.attachments)) {
      attachmentsHeight = layoutChild(
        _Slot.attachments,
        BoxConstraints.tightFor(width: width),
      ).height;
    }
    // Decide both thresholds without the previous frame's handle, otherwise
    // adding the handle can push the author out and hide it again.
    final paneSpace = size.height - attachmentsHeight;
    final spare = paneSpace - editorMinimumHeight - contextMinimumHeight;
    final contextShown = hasContext && spare >= 0;
    final handleFits = spare >= replyPaneHandleHeight;
    final handleHeight = hasChild(_Slot.handle) && handleFits
        ? replyPaneHandleHeight
        : 0.0;
    final available = math.max(0, paneSpace - handleHeight);
    var handleShown = false;
    var top = 0.0;
    if (hasChild(_Slot.context)) {
      final room = math.max<double>(0, available - editorMinimumHeight);
      // Without a divider, keep a compact author row instead of cutting a
      // line of conversation in half directly above the editable text.
      final peekCap = math.min(
        handleFits ? available * 0.4 : contextMinimumHeight,
        room,
      );
      final splitHeight = handleFits
          ? math.min(available * 0.6, room)
          : peekCap;
      var peekScrolls = false;
      double paneHeight;
      if (controller.showsFullContent) {
        final peekHeight = math.min(controller._peekContentHeight, peekCap);
        controller._peekHeight = peekHeight;
        paneHeight = lerpDouble(
          peekHeight,
          splitHeight,
          controller.expansion.value,
        )!;
        layoutChild(
          _Slot.context,
          BoxConstraints.tightFor(width: width, height: paneHeight),
        );
      } else {
        paneHeight = layoutChild(
          _Slot.context,
          BoxConstraints(minWidth: width, maxWidth: width, maxHeight: peekCap),
        ).height;
        final position = controller.contextScroll.hasClients
            ? controller.contextScroll.position
            : null;
        final hidden = position != null && position.hasContentDimensions
            ? position.maxScrollExtent
            : 0.0;
        peekScrolls = hidden > 0;
        controller
          .._peekContentHeight = paneHeight + hidden
          .._peekHeight = paneHeight;
      }
      controller._splitHeight = splitHeight;
      positionChild(_Slot.context, Offset.zero);
      top = paneHeight;
      handleShown =
          handleFits &&
          (controller.showsFullContent ||
              controller.peekLeavesOut.value ||
              peekScrolls);
    }

    if (hasChild(_Slot.handle)) {
      layoutChild(
        _Slot.handle,
        BoxConstraints.tightFor(width: width, height: handleHeight),
      );
      positionChild(_Slot.handle, Offset(0, top));
      top += handleHeight;
    }
    final editorHeight = math.max<double>(0, paneSpace - top);
    controller._editorSize = Size(width, editorHeight);
    layoutChild(_Slot.editor, BoxConstraints.tight(controller._editorSize));
    positionChild(_Slot.editor, Offset(0, top));
    if (hasChild(_Slot.attachments)) {
      positionChild(_Slot.attachments, Offset(0, top + editorHeight));
    }

    onShape(
      _PaneShape(
        contextShown: contextShown,
        handleShown: handleShown,
        fallback: !hasChild(_Slot.context) && paneSpace < editorMinimumHeight,
      ),
    );
  }

  /// Read: preserve a way back to the editor even in a short window. The
  /// draft preview scrolls before it can displace the author's row.
  void _layoutRead(Size size) {
    final stripHeight = hasChild(_Slot.draftStrip)
        ? layoutChild(
            _Slot.draftStrip,
            BoxConstraints(
              minWidth: size.width,
              maxWidth: size.width,
              maxHeight: math.min(
                size.height,
                math.max(
                  kMinInteractiveDimension,
                  size.height - contextMinimumHeight,
                ),
              ),
            ),
          ).height
        : 0.0;
    final contextHeight = size.height - stripHeight;
    if (hasChild(_Slot.context)) {
      layoutChild(
        _Slot.context,
        BoxConstraints.tightFor(width: size.width, height: contextHeight),
      );
      positionChild(_Slot.context, Offset.zero);
    }
    layoutChild(_Slot.editor, BoxConstraints.tight(controller._editorSize));
    positionChild(_Slot.editor, Offset(0, contextHeight));
    if (hasChild(_Slot.draftStrip)) {
      positionChild(_Slot.draftStrip, Offset(0, contextHeight));
    }
  }

  @override
  bool shouldRelayout(_PaneLayoutDelegate oldDelegate) => true;
}
