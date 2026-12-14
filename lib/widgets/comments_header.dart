import 'package:flutter/material.dart';

import '../theme/coves_palette.dart';
import '../utils/display_utils.dart';
import 'icons/lucide_icon_painter.dart';
import 'icons/lucide_paths.dart';

/// Comments section header with sort dropdown
///
/// Displays:
/// - Comment count with pluralization
/// - Sort dropdown (Hot/Top/New)
/// - Empty state when no comments
///
/// A null [commentCount] means the thread has not resolved yet (first load
/// pending or failed): the header shows the sort dropdown with no count and
/// never the empty state.
class CommentsHeader extends StatelessWidget {
  const CommentsHeader({
    required this.commentCount,
    required this.currentSort,
    required this.onSortChanged,
    super.key,
  });

  final int? commentCount;
  final String currentSort;
  final void Function(String) onSortChanged;

  static const _sortOptions = ['hot', 'top', 'new'];
  static const _sortLabels = ['Hot', 'Top', 'New'];

  /// Display name of [sortType], as the menu lists it.
  String _sortLabel(String sortType) {
    final index = _sortOptions.indexOf(sortType);
    return index == -1 ? sortType : _sortLabels[index];
  }

  /// Get icon for a sort type
  IconData _getSortIcon(String sortType) {
    switch (sortType) {
      case 'hot':
        return Icons.local_fire_department;
      case 'top':
        return Icons.auto_awesome_rounded;
      case 'new':
        return Icons.fiber_new;
      default:
        return Icons.sort;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    // Show empty state if no comments
    if (commentCount == 0) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Column(
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 48,
              color: palette.textSecondary,
            ),
            const SizedBox(height: 16),
            Text(
              'No comments yet',
              style: TextStyle(
                fontSize: 16,
                color: palette.textPrimary.withValues(alpha: 0.75),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Be the first to comment',
              style: TextStyle(fontSize: 14, color: palette.textMeta),
            ),
          ],
        ),
      );
    }

    final count = commentCount;
    final countText = count == null
        ? 'Comments'
        : '${DisplayUtils.formatCount(count)} '
              '${count == 1 ? 'Comment' : 'Comments'}';

    // Show comment count (when resolved) and sort dropdown. Uses MenuAnchor
    // rather than PopupMenuButton so scrolling dismisses the open menu.
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.hairline, width: 0.5)),
      ),
      child: Row(
        children: [
          MenuAnchor(
            style: MenuStyle(
              backgroundColor: WidgetStatePropertyAll(palette.surface),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: palette.hairline),
                ),
              ),
            ),
            alignmentOffset: const Offset(0, 4),
            menuChildren: [
              for (var i = 0; i < _sortOptions.length; i++)
                MenuItemButton(
                  onPressed: () => onSortChanged(_sortOptions[i]),
                  leadingIcon: Icon(
                    _getSortIcon(_sortOptions[i]),
                    color: palette.textPrimary,
                    size: 18,
                  ),
                  trailingIcon: currentSort == _sortOptions[i]
                      ? Icon(Icons.check, color: palette.accent, size: 20)
                      : null,
                  child: Semantics(
                    selected: currentSort == _sortOptions[i],
                    child: Text(
                      _sortLabels[i],
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontWeight: currentSort == _sortOptions[i]
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                ),
            ],
            builder: (context, controller, _) {
              void toggleMenu() {
                if (controller.isOpen) {
                  controller.close();
                } else {
                  controller.open();
                }
              }

              return Tooltip(
                message: 'Sort comments',
                excludeFromSemantics: true,
                child: Semantics(
                  button: true,
                  label: '$countText, sorted by ${_sortLabel(currentSort)}',
                  onTap: toggleMenu,
                  excludeSemantics: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: toggleMenu,
                    child: SizedBox(
                      height: 48,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.recessed,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: palette.hairline,
                              width: 0.75,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _getSortIcon(currentSort),
                                color: palette.textSecondary,
                                size: 15,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                countText,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: palette.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 4),
                              LucideGlyph(
                                LucidePaths.chevronDown,
                                color: palette.textSecondary,
                                size: 14,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
