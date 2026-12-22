import 'package:flutter/widgets.dart';

/// Keeps the draft's place through the temporary, keyboard-down layout
/// between leaving Read and the keyboard reopening.
class ReplyEditorScrollController extends ScrollController {
  ReplyEditorScrollController() {
    // A gesture or EditableText revealing the caret takes precedence over
    // restoration. Layout corrections themselves don't send scroll events.
    addListener(cancelRestore);
  }

  double? _resumeOffset;

  void cancelRestore() => _resumeOffset = null;

  void rememberOffset(FocusNode focus, TextSelection selection) {
    if (_resumeOffset != null ||
        !hasClients ||
        offset <= 0 ||
        !selection.isValid) {
      return;
    }
    final editor = focus.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.renderEditable;
    // Don't re-hide an offscreen caret or restore over a newly inserted quote.
    if (editor == null || editor.selection != selection) {
      return;
    }
    final caret = editor.getLocalRectForCaret(selection.extent);
    if (caret.top >= 0 && caret.bottom <= editor.size.height) {
      _resumeOffset = offset;
    }
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _EditorPosition(
    controller: this,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _EditorPosition extends ScrollPositionWithSingleContext {
  _EditorPosition({
    required this.controller,
    required super.physics,
    required super.context,
    required super.oldPosition,
  });

  final ReplyEditorScrollController controller;

  @override
  bool correctForNewDimensions(
    ScrollMetrics oldPosition,
    ScrollMetrics newPosition,
  ) {
    final target = controller._resumeOffset;
    // Clamp during layout rather than letting a bounce back into range
    // look like a user scroll and cancel the saved position. Returns true
    // because RenderEditable never lays out again on false, which would leave
    // dragging disabled from the size at which the draft still fit.
    if (target != null &&
        viewportDimension > oldPosition.viewportDimension &&
        pixels > maxScrollExtent) {
      correctPixels(maxScrollExtent);
      return true;
    }
    if (target != null &&
        viewportDimension < oldPosition.viewportDimension &&
        View.of(context.storageContext).viewInsets.bottom > 0) {
      if (target <= maxScrollExtent) {
        controller._resumeOffset = null;
      }
      final restored = target.clamp(minScrollExtent, maxScrollExtent);
      if (pixels != restored) {
        correctPixels(restored);
        return true;
      }
    }
    return super.correctForNewDimensions(oldPosition, newPosition);
  }
}
