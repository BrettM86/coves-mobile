import 'package:flutter/material.dart';

import '../../models/community.dart';
import '../../theme/coves_palette.dart';

TextStyle _titleStyle(CovesPalette palette) => TextStyle(
  fontSize: 15,
  fontWeight: FontWeight.w700,
  color: palette.textPrimary,
);
TextStyle _bodyStyle(CovesPalette palette) => TextStyle(
  fontSize: 13.5,
  height: 1.35,
  color: palette.textSecondary,
);
TextStyle _failureStyle(CovesPalette palette) =>
    TextStyle(fontSize: 13, color: palette.error);

/// Offers the viewer's open invitation to [role] in a community, with Accept
/// and Decline. An ownership offer also says the current owner becomes a
/// moderator. [failureMessage] shows under the buttons after an answer that
/// failed but left the invitation open; [onRetry] adds Retry for one whose
/// outcome is unknown, and disables Accept and Decline meanwhile.
class CommunityInvitationBanner extends StatelessWidget {
  const CommunityInvitationBanner({
    required this.role,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
    this.failureMessage,
    this.onRetry,
    super.key,
  });

  final CommunityRole role;

  /// Whether an answer is in flight; the buttons are disabled meanwhile.
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final String? failureMessage;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isOwnerOffer = role == CommunityRole.owner;
    final failureMessage = this.failureMessage;
    final onRetry = this.onRetry;
    // While Retry is offered, a fresh answer would drop the retained
    // submission and its idempotency key.
    final answerable = !busy && onRetry == null;
    final accent = isOwnerOffer ? palette.accent : palette.link;
    return _InvitationPanel(
      accentColor: accent,
      icon: isOwnerOffer
          ? Icons.workspace_premium_outlined
          : Icons.shield_outlined,
      children: [
        Text(
          isOwnerOffer
              ? "You're offered ownership of this community."
              : "You're invited to moderate this community.",
          style: _titleStyle(palette),
        ),
        if (isOwnerOffer) ...[
          const SizedBox(height: 4),
          Text(
            'Accepting makes you the owner. '
            'The current owner becomes a moderator.',
            style: _bodyStyle(palette),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 9,
                ),
                minimumSize: const Size(0, 38),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                textStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: answerable ? onAccept : null,
              child: const Text('Accept'),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: answerable ? onDecline : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: palette.textSecondary,
                side: BorderSide(color: palette.border),
                backgroundColor: palette.surface,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 9,
                ),
                minimumSize: const Size(0, 38),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                textStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('Decline'),
            ),
          ],
        ),
        if (failureMessage != null) ...[
          const SizedBox(height: 10),
          Text(failureMessage, style: _failureStyle(palette)),
          if (onRetry != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: accent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: busy ? null : onRetry,
                child: const Text('Retry'),
              ),
            ),
        ],
      ],
    );
  }
}

/// Stands in for the invitation banner once the invitation can no longer be
/// answered, saying why.
class CommunityInvitationNotice extends StatelessWidget {
  const CommunityInvitationNotice({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return _InvitationPanel(
      accentColor: palette.textMeta,
      icon: Icons.info_outline_rounded,
      children: [Text(message, style: _bodyStyle(palette))],
    );
  }
}

class _InvitationPanel extends StatelessWidget {
  const _InvitationPanel({
    required this.children,
    required this.accentColor,
    required this.icon,
  });

  final List<Widget> children;
  final Color accentColor;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accentColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: accentColor.withValues(alpha: 0.3)),
              ),
              child: Icon(icon, size: 17, color: accentColor),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}
