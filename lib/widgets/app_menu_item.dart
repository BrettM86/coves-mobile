import 'package:flutter/material.dart';

import '../theme/coves_palette.dart';

/// A choice (selected or unselected) or an action in a MenuAnchor.
class AppMenuItem extends StatelessWidget {
  const AppMenuItem({
    required this.label,
    required this.onPressed,
    this.leadingIcon,
    this.selected,
    this.destructive = false,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget? leadingIcon;
  final bool? selected;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MenuItemButton(
      onPressed: onPressed,
      style: destructive
          ? MenuItemButton.styleFrom(
              foregroundColor: palette.error,
              iconColor: palette.error,
            )
          : null,
      leadingIcon: leadingIcon,
      trailingIcon: selected == true
          ? Icon(Icons.check, color: palette.accent, size: 20)
          : null,
      child: Semantics(
        selected: selected,
        child: Text(
          label,
          style: selected == true
              ? const TextStyle(fontWeight: FontWeight.w600)
              : null,
        ),
      ),
    );
  }
}
