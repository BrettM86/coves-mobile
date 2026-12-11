import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../providers/auth_provider.dart';
import '../providers/community_subscription_provider.dart';
import '../services/api_exceptions.dart';
import '../theme/coves_palette.dart';
import '../utils/error_messages.dart';
import 'sign_in_dialog.dart';

/// Style variant for the join button.
enum CommunityJoinButtonStyle {
  /// Compact style used in hero cards — no icon, smaller padding.
  compact,

  /// Normal style used in list tiles — includes icon, animated container.
  normal,
}

/// Shared join/leave button for community widgets.
///
/// Accepts a [communityDid] and a [style] variant to adapt its appearance
/// for different contexts (hero cards vs list tiles). Uses
/// [CommunitySubscriptionProvider] for state management. A signed-out
/// viewer's tap asks them to sign in instead of subscribing.
class CommunityJoinButton extends StatelessWidget {
  const CommunityJoinButton({
    required this.communityDid,
    this.style = CommunityJoinButtonStyle.normal,
    super.key,
  });

  final String communityDid;
  final CommunityJoinButtonStyle style;

  @override
  Widget build(BuildContext context) {
    return Consumer<CommunitySubscriptionProvider>(
      builder: (context, provider, _) {
        final palette = context.palette;
        final isSubscribed = provider.isSubscribed(communityDid);
        final isPending = provider.isPending(communityDid);

        if (isPending) {
          return SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: palette.link,
            ),
          );
        }

        return GestureDetector(
          onTap: () => _onTap(context, provider),
          child: style == CommunityJoinButtonStyle.compact
              ? _buildCompact(isSubscribed, palette)
              : _buildNormal(isSubscribed, palette),
        );
      },
    );
  }

  Future<void> _onTap(
    BuildContext context,
    CommunitySubscriptionProvider provider,
  ) async {
    if (!context.read<AuthProvider>().isAuthenticated) {
      await promptSignIn(
        context,
        message: 'You need to sign in to subscribe to communities.',
      );
      return;
    }
    // Captured before the await: a lazy list can dispose this button while
    // the request is in flight, and the failure must still be shown.
    final messenger = ScaffoldMessenger.of(context);
    try {
      await provider.toggleSubscription(communityDid: communityDid);
    } on ApiException catch (e) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(ErrorMessage.subscription(e))),
        );
      }
    } on Exception catch (e, stackTrace) {
      await Sentry.captureException(e, stackTrace: stackTrace);
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(ErrorMessage.subscription(e))),
        );
      }
    }
  }

  Widget _buildCompact(bool isSubscribed, CovesPalette palette) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: isSubscribed
            ? palette.link.withValues(alpha: 0.15)
            : palette.recessed,
        border: Border.all(
          color: isSubscribed
              ? palette.link.withValues(alpha: 0.5)
              : palette.border,
        ),
      ),
      child: Text(
        isSubscribed ? 'Joined' : 'Join',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: isSubscribed ? palette.link : palette.textPrimary,
        ),
      ),
    );
  }

  Widget _buildNormal(bool isSubscribed, CovesPalette palette) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: isSubscribed
            ? palette.link.withValues(alpha: 0.12)
            : Colors.transparent,
        border: Border.all(
          color: isSubscribed
              ? palette.link
              : palette.textSecondary.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isSubscribed ? Icons.check : Icons.add,
            size: 13,
            color: isSubscribed ? palette.link : palette.textSecondary,
          ),
          const SizedBox(width: 4),
          Text(
            isSubscribed ? 'Joined' : 'Join',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: isSubscribed ? palette.link : palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
