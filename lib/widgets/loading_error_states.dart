import 'package:flutter/material.dart';

import '../theme/coves_palette.dart';
import 'icons/lucide_icon_painter.dart';
import 'icons/lucide_paths.dart';

/// Title and message of the state shown when getComments reports
/// RootNotFound: the post was removed or deleted after it was opened.
const postUnavailableTitle = 'This post is no longer available';
const postUnavailableMessage = 'It may have been deleted or removed.';

class FeedEmptyState extends StatelessWidget {
  const FeedEmptyState({
    required this.icon,
    required this.title,
    this.message,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: palette.accent),
            const SizedBox(height: 24),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                color: palette.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 8),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: palette.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Full-screen loading indicator
class FullScreenLoading extends StatelessWidget {
  const FullScreenLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: CircularProgressIndicator(color: context.palette.accent),
    );
  }
}

/// Full-screen error state with retry button and optional secondary action
///
/// A null [onRetry] hides the Retry button, for failures a retry can never
/// fix.
class FullScreenError extends StatelessWidget {
  const FullScreenError({
    required this.message,
    required this.onRetry,
    this.title = 'Failed to load',
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.secondaryActionDestructive = false,
    super.key,
  });

  final String title;
  final String message;
  final VoidCallback? onRetry;

  /// Optional secondary action button label (e.g., "Sign Out")
  final String? secondaryActionLabel;

  /// Optional secondary action callback
  final VoidCallback? onSecondaryAction;

  /// Whether the secondary action is destructive (shows in red)
  final bool secondaryActionDestructive;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            LucideGlyph(
              LucidePaths.circleAlert,
              size: 64,
              color: palette.accent,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: 20,
                color: palette.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              style: TextStyle(fontSize: 14, color: palette.textSecondary),
              textAlign: TextAlign.center,
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: onRetry,
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                ),
                child: const Text('Retry'),
              ),
            ],
            if (secondaryActionLabel != null && onSecondaryAction != null) ...[
              const SizedBox(height: 12),
              TextButton(
                onPressed: onSecondaryAction,
                style: TextButton.styleFrom(
                  foregroundColor: secondaryActionDestructive
                      ? palette.error
                      : palette.textSecondary,
                ),
                child: Text(secondaryActionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Footprint of [InlineLoading], and of the idle spacer that stands in for
/// it in a paginated list's footer slot.
///
/// Both sides are sized from this constant so the two are identical by
/// construction: a footer that changes height when the spinner appears
/// moves the scroll offset under the user's finger. (The spinner's
/// intrinsic size is 68px — padding plus a 36px indicator — which is why
/// "80" cannot be left implicit on either side.)
const double kInlineLoadingHeight = 80;

/// Inline loading indicator (for pagination)
class InlineLoading extends StatelessWidget {
  const InlineLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: kInlineLoadingHeight,
      child: Center(
        child: CircularProgressIndicator(color: context.palette.accent),
      ),
    );
  }
}

/// Inline error state with retry button (for pagination)
class InlineError extends StatelessWidget {
  const InlineError({required this.message, required this.onRetry, super.key});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.canvas,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.accent),
      ),
      child: Column(
        children: [
          LucideGlyph(LucidePaths.circleAlert, size: 32, color: palette.accent),
          const SizedBox(height: 8),
          Text(
            message,
            style: TextStyle(color: palette.textSecondary, fontSize: 14),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(foregroundColor: palette.accent),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

/// Full-screen not found error state with back button
///
/// Used when a resource cannot be found (e.g., missing post in route extras).
/// Provides a user-friendly message and navigation option.
class NotFoundError extends StatelessWidget {
  const NotFoundError({
    required this.title,
    required this.message,
    required this.onBackPressed,
    this.extraActions = const [],
    super.key,
  });

  final String title;
  final String message;
  final VoidCallback onBackPressed;

  /// Text buttons shown below Go Back, in order.
  final List<({String label, VoidCallback onPressed})> extraActions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        foregroundColor: palette.textPrimary,
        title: Text(title),
        elevation: 0,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.search_off, size: 64, color: palette.accent),
              const SizedBox(height: 16),
              Text(
                title,
                style: TextStyle(
                  fontSize: 20,
                  color: palette.textPrimary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: TextStyle(fontSize: 14, color: palette.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: onBackPressed,
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                ),
                child: const Text('Go Back'),
              ),
              for (final action in extraActions) ...[
                const SizedBox(height: 12),
                TextButton(
                  onPressed: action.onPressed,
                  child: Text(action.label),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
