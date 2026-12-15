import 'package:flutter/material.dart';

import '../constants/app_motion.dart';
import '../theme/coves_palette.dart';
import 'squish_on_press.dart';

enum ButtonVariant { solid, outline, tertiary }

/// Primary button with Coves design language.
///
/// Features warm coral accent with refined styling across all variants.
///
/// ## Variants
/// - [ButtonVariant.solid]: Filled coral background with subtle shadow.
///   Use for primary actions (e.g., "Sign in", "Submit").
/// - [ButtonVariant.outline]: Transparent with coral border. Use for secondary
///   actions that still need prominence (e.g., "Create account").
/// - [ButtonVariant.tertiary]: Subtle gray background. Use for less important
///   actions (e.g., "Cancel", "Skip").
///
/// ## Icon Parameter
/// Optional widget displayed before the title. Typically an [Icon] widget.
/// The icon inherits the button's text color for consistency.
class PrimaryButton extends StatefulWidget {
  const PrimaryButton({
    super.key,
    required this.title,
    required this.onPressed,
    this.variant = ButtonVariant.solid,
    this.disabled = false,
    this.icon,
  });

  final String title;
  final VoidCallback onPressed;
  final ButtonVariant variant;
  final bool disabled;

  /// Optional icon widget displayed before the title text.
  final Widget? icon;

  @override
  State<PrimaryButton> createState() => _PrimaryButtonState();
}

class _PrimaryButtonState extends State<PrimaryButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    return SizedBox(
      width: MediaQuery.of(context).size.width * 0.75,
      height: 52,
      // One button node carrying the title. The gesture detector and ink
      // well below would otherwise expose an unlabeled tappable wrapper and
      // a separate text node.
      child: Semantics(
        container: true,
        button: true,
        enabled: !widget.disabled,
        label: widget.title,
        onTap: widget.disabled ? null : widget.onPressed,
        excludeSemantics: true,
        child: SquishOnPress.subtle(
          enabled: !widget.disabled,
          child: GestureDetector(
            onTapDown: (_) => setState(() => _isPressed = true),
            onTapUp: (_) => setState(() => _isPressed = false),
            onTapCancel: () => setState(() => _isPressed = false),
            child: AnimatedContainer(
              duration: AppMotion.duration(
                context,
                _isPressed ? AppMotion.press : AppMotion.release,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(100),
                color: _getBackgroundColor(palette),
                border: _getBorder(palette),
                boxShadow: _getBoxShadow(palette),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: widget.disabled ? null : widget.onPressed,
                  borderRadius: BorderRadius.circular(100),
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.icon != null) ...[
                          widget.icon!,
                          const SizedBox(width: 10),
                        ],
                        Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: widget.variant == ButtonVariant.tertiary
                                ? 14
                                : 16,
                            fontWeight: widget.variant == ButtonVariant.tertiary
                                ? FontWeight.w600
                                : FontWeight.w700,
                            color: _getTextColor(palette, onPrimary),
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color _getBackgroundColor(CovesPalette palette) {
    if (widget.disabled) {
      return _getBaseBackgroundColor(palette).withValues(alpha: 0.4);
    }
    if (_isPressed) {
      return _getPressedBackgroundColor(palette);
    }
    return _getBaseBackgroundColor(palette);
  }

  Color _getBaseBackgroundColor(CovesPalette palette) {
    switch (widget.variant) {
      case ButtonVariant.solid:
        return palette.accent;
      case ButtonVariant.outline:
        return Colors.transparent;
      case ButtonVariant.tertiary:
        return palette.surface;
    }
  }

  Color _getPressedBackgroundColor(CovesPalette palette) {
    switch (widget.variant) {
      case ButtonVariant.solid:
        return palette.accent.withValues(alpha: 0.85);
      case ButtonVariant.outline:
        return palette.accent.withValues(alpha: 0.1);
      case ButtonVariant.tertiary:
        return palette.recessed;
    }
  }

  Color _getTextColor(CovesPalette palette, Color onPrimary) {
    if (widget.disabled) {
      return _getBaseTextColor(palette, onPrimary).withValues(alpha: 0.5);
    }
    return _getBaseTextColor(palette, onPrimary);
  }

  Color _getBaseTextColor(CovesPalette palette, Color onPrimary) {
    switch (widget.variant) {
      case ButtonVariant.solid:
        return onPrimary;
      case ButtonVariant.outline:
        return palette.textPrimary;
      case ButtonVariant.tertiary:
        return palette.textSecondary;
    }
  }

  Border? _getBorder(CovesPalette palette) {
    switch (widget.variant) {
      case ButtonVariant.solid:
        return null;
      case ButtonVariant.outline:
        return Border.all(
          color: widget.disabled
              ? palette.accent.withValues(alpha: 0.3)
              : _isPressed
              ? palette.accent.withValues(alpha: 0.75)
              : palette.accent,
          width: 2,
        );
      case ButtonVariant.tertiary:
        return Border.all(color: palette.border);
    }
  }

  List<BoxShadow>? _getBoxShadow(CovesPalette palette) {
    if (widget.disabled || widget.variant != ButtonVariant.solid) {
      return null;
    }

    if (_isPressed) {
      return null;
    }

    return [
      // Subtle bottom shadow
      BoxShadow(
        color: palette.accent.withValues(alpha: 0.3),
        blurRadius: 8,
        offset: const Offset(0, 4),
      ),
    ];
  }
}
