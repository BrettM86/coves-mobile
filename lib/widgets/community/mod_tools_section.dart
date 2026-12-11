import 'package:flutter/material.dart';

import '../../theme/coves_palette.dart';

/// Shared styling for secondary pagination and retry [OutlinedButton]s on the
/// Mod tools screen.
ButtonStyle modToolsOutlinedButtonStyle(
  BuildContext context, {
  Color? foreground,
}) {
  final palette = context.palette;
  return OutlinedButton.styleFrom(
    foregroundColor: foreground ?? palette.textPrimary,
    side: BorderSide(color: palette.border),
    backgroundColor: palette.surface,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    minimumSize: const Size(0, 40),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
  );
}

/// Shared styling for compact tonal action [TextButton]s inside Mod tools rows
/// (Unban, Remove, Offer ownership, Dismiss).
ButtonStyle modToolsActionButtonStyle({
  required Color foreground,
  Color? background,
  Color? borderColor,
}) {
  return TextButton.styleFrom(
    foregroundColor: foreground,
    backgroundColor: background ?? foreground.withValues(alpha: 0.12),
    side: BorderSide(color: borderColor ?? foreground.withValues(alpha: 0.28)),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    minimumSize: const Size(0, 34),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
  );
}

/// Groups one moderation workflow under a screen-reader heading inside a
/// subtly elevated card with a tinted icon badge.
class ModToolsPanel extends StatelessWidget {
  const ModToolsPanel({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
    this.accentColor,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final String title;
  final IconData icon;
  final Color? accentColor;
  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final effectiveAccent = accentColor ?? palette.link;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      decoration: BoxDecoration(
        color: palette.recessed,
        border: Border.all(color: palette.hairline),
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: crossAxisAlignment,
        children: [
          Semantics(
            container: true,
            header: true,
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: effectiveAccent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: effectiveAccent.withValues(alpha: 0.28),
                      ),
                    ),
                    child: Icon(icon, size: 18, color: effectiveAccent),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: 17,
                      letterSpacing: -0.3,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Divider(
              height: 1,
              thickness: 1,
              color: palette.border.withValues(alpha: 0.7),
            ),
          ),
          ...children,
        ],
      ),
    );
  }
}

/// A dark-filled handle/DID input paired with an aligned submit button.
class ModToolsAccountInput extends StatelessWidget {
  const ModToolsAccountInput({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.buttonLabel,
    required this.onSubmit,
    this.hintText,
    this.prefixIcon = Icons.alternate_email_rounded,
    this.textInputAction = TextInputAction.send,
    this.accentColor,
    this.busy = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;
  final String? hintText;
  final String buttonLabel;
  final VoidCallback? onSubmit;
  final IconData prefixIcon;
  final TextInputAction textInputAction;
  final Color? accentColor;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final effectiveAccent = accentColor ?? palette.link;
    final borderRadius = BorderRadius.circular(12);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            container: true,
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: textInputAction,
              onTapOutside: (_) => focusNode.unfocus(),
              onSubmitted: (_) => onSubmit?.call(),
              style: TextStyle(fontSize: 14, color: palette.textPrimary),
              decoration: InputDecoration(
                labelText: label,
                hintText: hintText,
                isDense: true,
                filled: true,
                fillColor: palette.surface,
                prefixIcon: Icon(
                  prefixIcon,
                  size: 18,
                  color: palette.textMeta,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 40,
                  minHeight: 40,
                ),
                labelStyle: TextStyle(
                  fontSize: 14,
                  color: palette.textSecondary,
                ),
                floatingLabelStyle: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: effectiveAccent,
                ),
                hintStyle: TextStyle(fontSize: 14, color: palette.textMuted),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 13,
                ),
                border: OutlineInputBorder(
                  borderRadius: borderRadius,
                  borderSide: BorderSide(color: palette.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: borderRadius,
                  borderSide: BorderSide(color: palette.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: borderRadius,
                  borderSide: BorderSide(color: effectiveAccent, width: 1.5),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: onSubmit,
          style: FilledButton.styleFrom(
            backgroundColor: effectiveAccent.withValues(alpha: 0.18),
            foregroundColor: effectiveAccent,
            disabledBackgroundColor: palette.surface,
            disabledForegroundColor: palette.textMeta,
            side: BorderSide(color: effectiveAccent.withValues(alpha: 0.35)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            minimumSize: const Size(0, 46),
            shape: RoundedRectangleBorder(borderRadius: borderRadius),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy) ...[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: effectiveAccent,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Text(buttonLabel),
            ],
          ),
        ),
      ],
    );
  }
}

/// An inset card for an individual ban, team member, invitation, or report row.
class ModToolsItemCard extends StatelessWidget {
  const ModToolsItemCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
    this.margin = const EdgeInsets.only(bottom: 10),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border.withValues(alpha: 0.85)),
      ),
      child: child,
    );
  }
}

/// A calm empty state inside a Mod tools panel.
class ModToolsEmptyState extends StatelessWidget {
  const ModToolsEmptyState({
    super.key,
    required this.icon,
    required this.message,
    this.iconColor,
  });

  final IconData icon;
  final String message;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      decoration: BoxDecoration(
        color: palette.canvas.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.hairline),
      ),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Icon(icon, size: 18, color: iconColor ?? palette.textMeta),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 14, color: palette.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact inline error row used below account lookup/invite inputs.
class ModToolsInlineError extends StatelessWidget {
  const ModToolsInlineError({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        container: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.error_outline_rounded,
                  size: 15,
                  color: palette.error,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                message,
                style: TextStyle(fontSize: 13, color: palette.error),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A small status or reason pill badge.
class ModToolsBadge extends StatelessWidget {
  const ModToolsBadge({
    super.key,
    required this.label,
    required this.color,
    this.backgroundColor,
    this.borderColor,
  });

  final String label;
  final Color color;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor ?? color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor ?? color.withValues(alpha: 0.32)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
