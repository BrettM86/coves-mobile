import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../models/community_moderation.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_moderation_flow.dart';
import '../../services/coves_api_service.dart';
import '../../services/moderation_errors.dart';
import '../../utils/date_time_utils.dart';
import 'mod_tools_section.dart';

const String _appealsForbidden =
    "You no longer have access to this community's appeals.";

/// One appeal entry of the Reports section: an open appeal of the
/// community's NSFW label on [entry]'s subject, with Grant and Deny.
///
/// Deny is sent from the entry itself; a failure shows inline, with Retry
/// when the denial may have landed. While a denial is in flight or after
/// one failed, Grant is disabled: the denial may already be committed, and
/// granting would remove the label while the appeal stays denied.
class CommunityAppealEntry extends StatefulWidget {
  const CommunityAppealEntry({
    required this.entry,
    required this.subject,
    required this.onGrant,
    required this.onDecided,
    required this.onAccessLost,
    this.isLast = false,
    super.key,
  });

  /// An appeal entry: its [ReportQueueEntry.appeal] is set.
  final ReportQueueEntry entry;

  /// The appealed item's preview, or why it cannot be shown.
  final Widget subject;

  /// Opens the label retraction that grants the appeal.
  final VoidCallback onGrant;

  /// The appeal was denied or already decided: drop it and show the message.
  final void Function(String message) onDecided;

  /// The server refused the viewer the appeal (Forbidden).
  final VoidCallback onAccessLost;

  /// Whether this is the queue's last entry: no gap below its card.
  final bool isLast;

  @override
  State<CommunityAppealEntry> createState() => _CommunityAppealEntryState();
}

class _CommunityAppealEntryState extends State<CommunityAppealEntry> {
  late final CommunityModerationFlow _flow;
  bool _denying = false;
  bool _denyFailed = false;
  String? _failure;
  bool _retryable = false;

  /// Whether the flow kept the last denial for Retry.
  bool _retained = false;

  @override
  void initState() {
    super.initState();
    _flow = CommunityModerationFlow(
      context.read<CovesApiService>(),
      authority: context.read<ViewerAuthorityProvider>(),
    );
  }

  CommunityAppealView get _appeal => widget.entry.appeal!;

  Future<void> _deny({required bool retry}) async {
    if (_denying) {
      return;
    }
    setState(() {
      _denying = true;
      _failure = null;
      _retryable = false;
    });
    CommunityFlowResult? outcome;
    var sessionChanged = false;
    try {
      // A retained denial re-sends its own key, never a fresh one; when the
      // session changed since, retry() returns null and nothing is sent.
      if (retry && _retained) {
        outcome = await _flow.retry();
        sessionChanged = outcome == null;
      } else {
        outcome = await _flow.submitAppealDenial(appealId: _appeal.appealId);
      }
    } on Object catch (error, stackTrace) {
      if (error is! ApiException) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'community appeal entry',
            context: ErrorDescription('while denying an appeal'),
          ),
        );
      }
    }
    if (!mounted) {
      return;
    }
    if (outcome is CommunityFlowAppealDenied) {
      widget.onDecided('Appeal denied.');
      return;
    }
    if (outcome is CommunityFlowAppealAlreadyDecided) {
      widget.onDecided('This appeal was already decided.');
      return;
    }
    _retained = _flow.retainedSubmission != null;
    if (sessionChanged || outcome is CommunityFlowStaleSession) {
      setState(() => _denying = false);
      return;
    }
    final error = switch (outcome) {
      CommunityFlowMutationFailed(:final error) => error,
      CommunityFlowPreflightFailed(:final error) => error,
      _ => null,
    };
    setState(() {
      _denying = false;
      _denyFailed = true;
      _failure = switch (error?.code) {
        ModerationErrorCode.forbidden => _appealsForbidden,
        ModerationErrorCode.rateLimitExceeded =>
          'Too many requests. Try again later.',
        _ => error?.message ?? "Couldn't complete this action.",
      };
      _retryable =
          error != null &&
          (error.recovery == ModerationRecovery.ambiguousRetry ||
              error.code == ModerationErrorCode.rateLimitExceeded);
    });
    if (error?.code == ModerationErrorCode.forbidden) {
      widget.onAccessLost();
    }
  }

  @override
  Widget build(BuildContext context) {
    final reason = _appeal.reason;
    // One node per entry reading its texts, with its buttons as children.
    return Semantics(
      container: true,
      child: ModToolsItemCard(
        padding: const EdgeInsets.all(14),
        margin: EdgeInsets.only(bottom: widget.isLast ? 0 : 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            widget.subject,
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const ModToolsBadge(
                  label: 'Appeal',
                  color: AppColors.nsfwLabel,
                ),
                Text(
                  'Appealed by ${widget.entry.appellantLabel}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  DateTimeUtils.formatTimeAgo(_appeal.createdAt),
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMeta,
                  ),
                ),
              ],
            ),
            if (reason != null) ...[
              const SizedBox(height: 10),
              Text(
                '“$reason”',
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
            if (_failure case final failure?) ...[
              ModToolsInlineError(message: failure),
              if (_retryable) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _denying ? null : () => _deny(retry: true),
                  style: modToolsActionButtonStyle(
                    foreground: AppColors.textPrimary,
                    background: AppColors.insetSurface,
                    borderColor: AppColors.border,
                  ),
                  child: const Text('Retry'),
                ),
              ],
            ],
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 10),
              child: Divider(
                height: 1,
                thickness: 1,
                color: AppColors.border.withValues(alpha: 0.6),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: _denying || _retryable
                        ? null
                        : () => _deny(retry: false),
                    style: modToolsActionButtonStyle(
                      foreground: AppColors.textSecondary,
                      background: AppColors.insetSurface,
                      borderColor: AppColors.border,
                    ),
                    child: const Text('Deny'),
                  ),
                  TextButton(
                    onPressed: _denying || _denyFailed ? null : widget.onGrant,
                    style: modToolsActionButtonStyle(
                      foreground: AppColors.teal,
                    ),
                    child: const Text('Grant'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
