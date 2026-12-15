import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../constants/app_motion.dart';
import '../providers/auth_provider.dart';
import '../providers/community_subscription_provider.dart';
import '../services/api_exceptions.dart';
import '../theme/coves_palette.dart';
import '../utils/error_messages.dart';
import 'app_snack_bar.dart';
import 'app_touch_target.dart';
import 'sign_in_dialog.dart';
import 'squish_on_press.dart';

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
        final previous = provider.subscriptionBeforePendingToggle(communityDid);
        final isPending = previous != null;
        final joined = previous ?? provider.isSubscribed(communityDid);
        return SquishOnPress.subtle(
          enabled: !isPending,
          child: Semantics(
            container: true,
            button: true,
            enabled: !isPending,
            excludeSemantics: isPending,
            label: isPending
                ? (joined ? 'Leaving community' : 'Joining community')
                : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // Keep pending taps from opening the enclosing community card.
              onTap: isPending ? () {} : () => _onTap(context, provider),
              child: AppTouchTarget(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Opacity(
                      opacity: isPending ? 0 : 1,
                      child: style == CommunityJoinButtonStyle.compact
                          ? _buildCompact(context, joined, palette)
                          : _buildNormal(context, joined, palette),
                    ),
                    if (isPending)
                      SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: palette.link,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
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
          appSnackBar(ErrorMessage.subscription(e), kind: SnackBarKind.error),
        );
      }
    } on Exception catch (e, stackTrace) {
      await Sentry.captureException(e, stackTrace: stackTrace);
      if (messenger.mounted) {
        messenger.showSnackBar(
          appSnackBar(ErrorMessage.subscription(e), kind: SnackBarKind.error),
        );
      }
    }
  }

  Widget _buildCompact(
    BuildContext context,
    bool isSubscribed,
    CovesPalette palette,
  ) {
    return AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.selection),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: isSubscribed ? palette.recessed : palette.primary,
        border: Border.all(
          color: isSubscribed ? palette.border : palette.primary,
          width: 0.75,
        ),
      ),
      child: Text(
        isSubscribed ? 'Joined' : 'Join',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: isSubscribed ? palette.textSecondary : palette.onPrimary,
        ),
      ),
    );
  }

  Widget _buildNormal(
    BuildContext context,
    bool isSubscribed,
    CovesPalette palette,
  ) {
    final foreground = isSubscribed ? palette.textSecondary : palette.onPrimary;
    return AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.selection),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: isSubscribed ? palette.recessed : palette.primary,
        border: Border.all(
          color: isSubscribed ? palette.border : palette.primary,
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isSubscribed ? Icons.check : Icons.add,
            size: 13,
            color: foreground,
          ),
          const SizedBox(width: 4),
          Text(
            isSubscribed ? 'Joined' : 'Join',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }
}
