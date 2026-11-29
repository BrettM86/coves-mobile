import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../utils/display_utils.dart';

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
    // Show empty state if no comments
    if (commentCount == 0) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Column(
          children: [
            const Icon(
              Icons.chat_bubble_outline,
              size: 48,
              color: AppColors.textSecondary,
            ),
            const SizedBox(height: 16),
            Text(
              'No comments yet',
              style: TextStyle(
                fontSize: 16,
                color: AppColors.textPrimary.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Be the first to comment',
              style: TextStyle(
                fontSize: 14,
                color: AppColors.textSecondary.withValues(alpha: 0.7),
              ),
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

    // Show comment count (when resolved) and sort dropdown. The sort
    // control's 48px tall tap area replaces the header's vertical padding,
    // so the count text sits within 2px of where the padded ~21px row put it.
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          // Comment count with dropdown
          Expanded(
            child: PopupMenuButton<String>(
              initialValue: currentSort,
              onSelected: onSortChanged,
              // Opens where it did when the control was the padded row.
              offset: const Offset(0, 52),
              tooltip: 'Sort comments',
              color: AppColors.backgroundSecondary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              // One button announcing the count and the current sort.
              child: Semantics(
                button: true,
                label: '$countText, sorted by ${_sortLabel(currentSort)}',
                excludeSemantics: true,
                child: SizedBox(
                  height: 48,
                  child: Row(
                    children: [
                      Icon(
                        _getSortIcon(currentSort),
                        color: AppColors.textSecondary,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        countText,
                        style: const TextStyle(
                          fontSize: 15,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(
                        Icons.arrow_drop_down,
                        color: AppColors.textSecondary,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
              itemBuilder: (context) => [
                for (var i = 0; i < _sortOptions.length; i++)
                  PopupMenuItem<String>(
                    value: _sortOptions[i],
                    child: Row(
                      children: [
                        Icon(
                          _getSortIcon(_sortOptions[i]),
                          color: AppColors.textPrimary,
                          size: 18,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _sortLabels[i],
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.normal,
                            ),
                          ),
                        ),
                        if (currentSort == _sortOptions[i])
                          const Icon(
                            Icons.check,
                            color: AppColors.primary,
                            size: 20,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
