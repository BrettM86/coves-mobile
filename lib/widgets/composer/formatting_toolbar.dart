import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../constants/app_spacing.dart';
import '../../theme/coves_palette.dart';
import '../icons/lucide_icon_painter.dart';
import '../icons/lucide_paths.dart';
import 'facet_editing_controller.dart';

/// The composer's formatting buttons over a [FacetEditingController].
///
/// The buttons scroll horizontally between the host's [leading] and
/// [trailing] controls, which stay in place; a fade at each edge of the
/// row shows while more buttons lie past that edge. Tapping a button never
/// takes focus from the text field, so the field keeps its selection.
///
/// The Heading button opens a heading strip above the row: one entry per
/// heading level 1–3, an entry for a loaded level 4–6 while every touched
/// line has that level, and 'Normal text', which removes the heading from
/// every touched line. The strip closes on a pick, on a second tap of
/// Heading, or when the button row, editor or its enclosing column
/// scrolls. The toolbar has no focus
/// logic of its own: hosts unmount it when the editor loses focus, and that
/// is what closes the strip on focus loss.
class FormattingToolbar extends StatefulWidget {
  const FormattingToolbar({
    super.key,
    required this.controller,
    this.leading = const [],
    this.trailing = const [],
    this.editorScrollController,
    this.columnScrollController,
  });

  final FacetEditingController controller;
  final List<Widget> leading;
  final List<Widget> trailing;
  final ScrollController? editorScrollController;
  final ScrollController? columnScrollController;

  static const _inlineButtons = [
    (label: 'Bold', format: InlineFormat.bold, glyph: LucidePaths.bold),
    (label: 'Italic', format: InlineFormat.italic, glyph: LucidePaths.italic),
    (
      label: 'Strikethrough',
      format: InlineFormat.strikethrough,
      glyph: LucidePaths.strikethrough,
    ),
    (label: 'Spoiler', format: InlineFormat.spoiler, glyph: LucidePaths.eyeOff),
    (label: 'Code', format: InlineFormat.code, glyph: LucidePaths.code),
  ];

  static const _quote = (
    label: 'Quote',
    format: BlockFormat.blockquote,
    glyph: LucidePaths.textQuote,
  );
  static const _codeBlock = (
    label: 'Code block',
    format: BlockFormat.codeBlock,
    glyph: LucidePaths.squareCode,
  );

  @override
  State<FormattingToolbar> createState() => _FormattingToolbarState();
}

/// The heading strip's levels, which of them the budget allows, the active
/// level, whether any touched line is a heading, and whether the Heading
/// button is enabled.
typedef _HeadingState = ({
  List<({int level, bool allowed})> levels,
  int? activeLevel,
  bool hasHeading,
  bool enabled,
});

class _FormattingToolbarState extends State<FormattingToolbar> {
  final _rowScroll = ScrollController();
  bool _stripOpen = false;

  /// The editor's scrolling flag while a scroll that was already running
  /// when the strip opened (such as the editor revealing its caret) settles;
  /// that scroll does not close the strip.
  ValueListenable<bool>? _settlingEditorScroll;

  FacetEditingController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _rowScroll.addListener(_closeStrip);
    widget.editorScrollController?.addListener(_onEditorScroll);
    widget.columnScrollController?.addListener(_closeStrip);
  }

  @override
  void didUpdateWidget(FormattingToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.columnScrollController != widget.columnScrollController) {
      oldWidget.columnScrollController?.removeListener(_closeStrip);
      widget.columnScrollController?.addListener(_closeStrip);
    }
    if (oldWidget.editorScrollController != widget.editorScrollController) {
      oldWidget.editorScrollController?.removeListener(_onEditorScroll);
      widget.editorScrollController?.addListener(_onEditorScroll);
      _stopSettling();
    }
  }

  @override
  void dispose() {
    widget.editorScrollController?.removeListener(_onEditorScroll);
    widget.columnScrollController?.removeListener(_closeStrip);
    _stopSettling();
    _rowScroll.dispose();
    super.dispose();
  }

  void _toggleStrip() {
    _stripOpen = !_stripOpen;
    _stopSettling();
    final editor = widget.editorScrollController;
    if (_stripOpen &&
        editor != null &&
        editor.positions.length == 1 &&
        editor.position.isScrollingNotifier.value) {
      _settlingEditorScroll = editor.position.isScrollingNotifier
        ..addListener(_onEditorScrollSettled);
    }
  }

  void _onEditorScrollSettled() {
    if (_settlingEditorScroll?.value == false) {
      _stopSettling();
    }
  }

  void _stopSettling() {
    _settlingEditorScroll?.removeListener(_onEditorScrollSettled);
    _settlingEditorScroll = null;
  }

  void _onEditorScroll() {
    if (_settlingEditorScroll == null) {
      _closeStrip();
    }
  }

  void _closeStrip() {
    if (_stripOpen) {
      setState(() => _stripOpen = false);
    }
  }

  void _pick(VoidCallback command) {
    setState(() => _stripOpen = false);
    command();
  }

  @override
  Widget build(BuildContext context) {
    return TextFieldTapRegion(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          // With no valid selection (never focused, or unfocused) there is
          // no caret to format, so every button is disabled and inactive.
          final hasSelection = controller.selection.isValid;
          final activeInline = hasSelection
              ? controller.activeInlineFormats()
              : const <InlineFormat>{};
          final activeBlock = hasSelection
              ? controller.activeBlockFormats()
              : const <BlockFormat>{};
          final inlineEnabled =
              hasSelection && !controller.isSelectionInCodeBlock();
          final heading = _headingState(hasSelection);
          // A strip over a stale selection or a disabled Heading never shows
          if (!heading.enabled) {
            _stripOpen = false;
          }
          if (_stripOpen) {
            // Reserve a touch target each for the header and editor. When
            // two toolbar rows won't fit, replace the buttons temporarily.
            // A Scaffold strips the keyboard inset from its body's
            // MediaQuery, so the view's own inset is read too.
            final view = View.of(context);
            final keyboard = math.max(
              MediaQuery.viewInsetsOf(context).bottom,
              view.viewInsets.bottom / view.devicePixelRatio,
            );
            final height = MediaQuery.sizeOf(context).height - keyboard;
            if (height < 4 * kMinInteractiveDimension) {
              return Row(
                children: [
                  Expanded(child: _headingStrip(heading, hasSelection)),
                  _FormatButton(
                    label: 'Close headings',
                    glyph: LucidePaths.x,
                    active: false,
                    enabled: true,
                    onPressed: _closeStrip,
                  ),
                ],
              );
            }
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_stripOpen) _headingStrip(heading, hasSelection),
              Row(
                children: [
                  ...widget.leading,
                  Expanded(
                    child: _buttonRow([
                      for (final button in FormattingToolbar._inlineButtons)
                        _FormatButton(
                          label: button.label,
                          glyph: button.glyph,
                          active: activeInline.contains(button.format),
                          enabled:
                              inlineEnabled &&
                              controller.canToggleInline(button.format),
                          onPressed: () =>
                              controller.toggleInline(button.format),
                        ),
                      // The group divider: inline formats, then blocks
                      SizedBox(
                        height: 24,
                        child: VerticalDivider(
                          width: _groupDividerWidth,
                          thickness: 1,
                          color: context.palette.border,
                        ),
                      ),
                      _blockButton(
                        FormattingToolbar._quote,
                        activeBlock,
                        hasSelection,
                      ),
                      _FormatButton(
                        label: 'Heading',
                        glyph: LucidePaths.heading,
                        active: activeBlock.contains(BlockFormat.heading),
                        enabled: heading.enabled,
                        onPressed: () => setState(_toggleStrip),
                      ),
                      _blockButton(
                        FormattingToolbar._codeBlock,
                        activeBlock,
                        hasSelection,
                      ),
                    ]),
                  ),
                  ...widget.trailing,
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  _HeadingState _headingState(bool hasSelection) {
    final activeLevel = hasSelection ? controller.activeHeadingLevel() : null;
    final levels = [
      // A loaded level 4–6 heading gets its own entry while every touched
      // line has it; the editor itself only applies levels 1–3.
      for (final level in [
        1,
        2,
        3,
        if (activeLevel != null && activeLevel >= 4) activeLevel,
      ])
        (
          level: level,
          allowed:
              hasSelection &&
              controller.canToggleBlock(BlockFormat.heading, level: level),
        ),
    ];
    final hasHeading = hasSelection && controller.touchesHeading();
    return (
      levels: levels,
      activeLevel: activeLevel,
      hasHeading: hasHeading,
      enabled: hasHeading || levels.any((entry) => entry.allowed),
    );
  }

  /// The heading strip: scrolls on its own at narrow widths without closing.
  Widget _headingStrip(_HeadingState heading, bool hasSelection) =>
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final entry in heading.levels)
              _PickerEntry(
                label: 'Heading ${entry.level}',
                text: 'H${entry.level}',
                selected: heading.activeLevel == entry.level,
                enabled: entry.allowed,
                onPressed: () => _pick(
                  () => controller.toggleBlock(
                    BlockFormat.heading,
                    level: entry.level,
                  ),
                ),
              ),
            SizedBox(
              height: 24,
              child: VerticalDivider(
                width: 16,
                thickness: 1,
                color: context.palette.border,
              ),
            ),
            _PickerEntry(
              label: 'Normal text',
              text: 'Normal text',
              selected: hasSelection && !heading.hasHeading,
              enabled: hasSelection,
              onPressed: () => _pick(controller.removeHeadings),
            ),
          ],
        ),
      );

  /// The scrolling button row, with a fade at each edge while more buttons
  /// lie past it.
  Widget _buttonRow(List<Widget> buttons) => LayoutBuilder(
    builder: (context, constraints) => Stack(
      children: [
        SingleChildScrollView(
          controller: _rowScroll,
          scrollDirection: Axis.horizontal,
          child: Row(children: buttons),
        ),
        Positioned.fill(
          child: ListenableBuilder(
            listenable: _rowScroll,
            builder: (context, _) {
              // The buttons and the divider have fixed widths, so the fade is
              // known before the row lays out
              final offset = _rowScroll.hasClients ? _rowScroll.offset : 0.0;
              final canScrollLeft = offset > 0.5;
              final canScrollRight =
                  offset + constraints.maxWidth < _rowWidth - 0.5;
              return Stack(
                children: [
                  if (canScrollLeft) _edgeFade(atStart: true),
                  if (canScrollRight) _edgeFade(atStart: false),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );

  /// A fade over the row's start or end edge, opaque at the edge.
  Widget _edgeFade({required bool atStart}) {
    final surface = context.palette.surface;
    final transparent = surface.withValues(alpha: 0);
    return Positioned(
      key: ValueKey(
        atStart
            ? 'formattingToolbarScrollFadeStart'
            : 'formattingToolbarScrollFade',
      ),
      top: 0,
      left: atStart ? 0 : null,
      right: atStart ? null : 0,
      bottom: 0,
      width: 24,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: atStart ? [surface, transparent] : [transparent, surface],
            ),
          ),
        ),
      ),
    );
  }

  /// The button row's width: eight 44-wide buttons and the group divider.
  static const _rowWidth = 8 * _FormatButton.size + _groupDividerWidth;
  static const _groupDividerWidth = 16.0;

  Widget _blockButton(
    ({String label, BlockFormat format, List<String> glyph}) button,
    Set<BlockFormat> activeBlock,
    bool hasSelection,
  ) => _FormatButton(
    label: button.label,
    glyph: button.glyph,
    active: activeBlock.contains(button.format),
    enabled: hasSelection && controller.canToggleBlock(button.format),
    onPressed: () => controller.toggleBlock(button.format),
  );
}

class _PickerEntry extends StatelessWidget {
  const _PickerEntry({
    required this.label,
    required this.text,
    required this.selected,
    required this.enabled,
    required this.onPressed,
  });

  /// The semantic label, such as 'Heading 2'
  final String label;

  /// The visible text, such as 'H2'
  final String text;
  final bool selected;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = !enabled
        ? palette.textMuted
        : selected
        ? palette.accent
        : palette.textPrimary;
    final onTap = enabled ? onPressed : null;
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: _FormatButton.size,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(text, style: TextStyle(color: color, fontSize: 15)),
              ),
              if (selected) ...[
                const SizedBox(width: AppSpacing.sm),
                Icon(Icons.check, size: 20, color: color),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FormatButton extends StatelessWidget {
  const _FormatButton({
    required this.label,
    required this.glyph,
    required this.active,
    required this.enabled,
    required this.onPressed,
  });

  final String label;
  final List<String> glyph;
  final bool active;
  final bool enabled;
  final VoidCallback onPressed;

  /// Each button's width and height.
  static const size = 44.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = !enabled
        ? palette.textMuted
        : active
        ? palette.accent
        : palette.textSecondary;
    final onTap = enabled ? onPressed : null;
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      selected: active,
      enabled: enabled,
      label: label,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          // Active: an accent tile behind the matching glyph
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: active && enabled
                  ? palette.accent.withValues(alpha: 0.16)
                  : null,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(child: LucideGlyph(glyph, size: 20, color: color)),
          ),
        ),
      ),
    );
  }
}
