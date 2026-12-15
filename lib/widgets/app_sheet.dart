import 'package:flutter/material.dart';

import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../constants/app_typography.dart';
import '../theme/coves_palette.dart';

/// Shared frame for draggable sheets. Editors and short lists scroll as a
/// whole. A grid or selectable document keeps its own scrollable body.
class AppSheet extends StatelessWidget {
  const AppSheet({
    required this.child,
    this.title,
    this.trailing,
    this.scrollableBody = false,
    super.key,
  });

  final Widget child;
  final String? title;
  final Widget? trailing;
  final bool scrollableBody;

  static Future<T?> show<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    BoxConstraints? constraints,
  }) => showModalBottomSheet<T>(
    context: context,
    sheetAnimationStyle: AppMotion.sheet(context),
    isScrollControlled: true,
    useSafeArea: true,
    constraints: constraints,
    builder: builder,
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title case final heading?) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  heading,
                  style: AppTypography.overlayTitle.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (scrollableBody) Flexible(child: child) else child,
      ],
    );
    // Keep the handle out of the scroll view so a drag there always
    // reaches the sheet, even when the content overflows.
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.sheetInset,
          AppSpacing.sm,
          AppSpacing.sheetInset,
          AppSpacing.sheetInset,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Flexible(
              child: scrollableBody
                  ? content
                  : SingleChildScrollView(child: content),
            ),
          ],
        ),
      ),
    );
  }
}
