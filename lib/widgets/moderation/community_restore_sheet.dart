import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../constants/app_colors.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_moderation_flow.dart';
import 'acting_authority_sheet.dart';
import 'moderation_action_sheet.dart';

/// The sheet a community moderator confirms a post or comment restore in.
/// It asks for nothing: restorePost and restoreComment take no reason.
/// [CommunityRestoreSheet.label], [CommunityRestoreSheet.labelRetraction]
/// and [CommunityRestoreSheet.confirmation] reuse it for other confirm-only
/// actions, such as retracting the community's NSFW label and the Team
/// section's.
///
/// Like [ModerationActionSheet], the sheet belongs to the session open when
/// it was shown: it closes with nothing shown as soon as the session key
/// changes, and ignores an answer that lands after that.
class CommunityRestoreSheet extends StatefulWidget {
  CommunityRestoreSheet({
    required this.onSubmit,
    required this.onResult,
    required this.authority,
    this.actingAuthority,
    this.awaitingAuthority = false,
    CommunityContentKind contentKind = CommunityContentKind.post,
    super.key,
  }) : title = 'Restore to community',
       body = 'This ${contentKind.noun} will be restored to the community.',
       confirmLabel = 'Restore',
       failureMessage = "Couldn't restore this ${contentKind.noun}. Try again.",
       diagnosticLabel = 'restoring a ${contentKind.noun}',
       initialDecision = null;

  /// The sheet a community moderator confirms marking a post or comment
  /// NSFW with the community's label in. [initialDecision] opens it on a
  /// failure the one-tap mark already met, with its Retry.
  CommunityRestoreSheet.label({
    required this.onSubmit,
    required this.onResult,
    required this.authority,
    required CommunityContentKind contentKind,
    this.actingAuthority,
    this.awaitingAuthority = false,
    this.initialDecision,
    super.key,
  }) : title = 'Mark NSFW',
       body = 'The community will mark this ${contentKind.noun} NSFW.',
       confirmLabel = 'Mark NSFW',
       failureMessage =
           "Couldn't mark this ${contentKind.noun} NSFW. Try again.",
       diagnosticLabel = 'applying a community NSFW label';

  /// The sheet a community moderator confirms retracting the community's
  /// NSFW label from a post or comment in.
  CommunityRestoreSheet.labelRetraction({
    required this.onSubmit,
    required this.onResult,
    required this.authority,
    required CommunityContentKind contentKind,
    this.actingAuthority,
    this.awaitingAuthority = false,
    super.key,
  }) : initialDecision = null,
       title = 'Remove NSFW label',
       body =
           "The community's NSFW label will be removed from this "
           '${contentKind.noun}.',
       confirmLabel = 'Remove label',
       failureMessage =
           "Couldn't remove the NSFW label from this ${contentKind.noun}. "
           'Try again.',
       diagnosticLabel = 'retracting a community NSFW label';

  /// A confirm-only sheet with its own copy and no Act-as control.
  const CommunityRestoreSheet.confirmation({
    required this.onSubmit,
    required this.onResult,
    required this.authority,
    required this.title,
    required this.body,
    required this.confirmLabel,
    required this.failureMessage,
    this.diagnosticLabel = 'confirming a team action',
    super.key,
  }) : actingAuthority = null,
       awaitingAuthority = false,
       initialDecision = null;

  /// Sends the action; re-sends the retained request after an ambiguous
  /// failure.
  final Future<CommunityFlowResult> Function() onSubmit;

  /// Decides whether the sheet closes and what it shows when it stays.
  final Future<ModerationSheetDecision> Function(CommunityFlowResult result)
  onResult;

  final ViewerAuthorityProvider authority;

  /// The Act-as control shown above the form, if the viewer may choose.
  final ActingAuthorityControl? actingAuthority;

  /// Whether the Act-as default is still pending; confirm stays disabled.
  final bool awaitingAuthority;

  final String title;

  /// Text under the title; none when null.
  final String? body;

  /// The confirm button's label; it reads Try again after an ambiguous
  /// failure.
  final String confirmLabel;

  /// Shown when sending throws instead of answering with a result.
  final String failureMessage;

  /// What an error report says the sheet was doing. Fixed text: the title
  /// can name an account, which must not reach error reports.
  final String diagnosticLabel;

  /// A failure the action met before the sheet opened; the sheet opens
  /// showing it, and its confirm button reads Retry until the next submit.
  final ModerationSheetDecision? initialDecision;

  @override
  State<CommunityRestoreSheet> createState() => _CommunityRestoreSheetState();
}

class _CommunityRestoreSheetState extends State<CommunityRestoreSheet> {
  bool _submitting = false;
  String? _failureMessage;
  bool _retryLocked = false;
  bool _retryOffered = false;
  late final Object? _sessionKey;
  bool _sessionEnded = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialDecision case final decision?) {
      _failureMessage = decision.failureMessage;
      _retryLocked = decision.retryLocked;
      _retryOffered = true;
    }
    _sessionKey = widget.authority.sessionKey;
    widget.authority.addListener(_onAuthorityChanged);
  }

  void _onAuthorityChanged() {
    if (_sessionEnded || widget.authority.sessionKey == _sessionKey) {
      return;
    }
    _sessionEnded = true;
    // A sheet already closing has left the top of the stack; popping now
    // would close the route it was opened from instead.
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    widget.authority.removeListener(_onAuthorityChanged);
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || widget.awaitingAuthority) {
      return;
    }
    setState(() {
      _submitting = true;
      _failureMessage = null;
      _retryOffered = false;
    });
    // Read before awaiting: the sheet can close while the request is out.
    final onSubmit = widget.onSubmit;
    final onResult = widget.onResult;
    ModerationSheetDecision decision;
    try {
      final result = await onSubmit();
      // An answer for a session that has ended is not shown or applied.
      if (_sessionEnded) {
        return;
      }
      decision = await onResult(result);
    } on Object catch (error, stackTrace) {
      // Catch everything so the sheet never stays locked behind canPop:
      // false, but report anything other than an API failure.
      if (error is! ApiException) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'community restore sheet',
            context: ErrorDescription('while ${widget.diagnosticLabel}'),
          ),
        );
      }
      if (mounted && !_sessionEnded) {
        setState(() {
          _failureMessage = widget.failureMessage;
          _retryLocked = false;
          _submitting = false;
        });
      }
      return;
    }
    if (!mounted || _sessionEnded) {
      return;
    }
    if (!decision.close) {
      setState(() {
        _submitting = false;
        _failureMessage = decision.failureMessage;
        _retryLocked = decision.retryLocked;
      });
      return;
    }
    setState(() => _submitting = false);
    // Let PopScope update its route entry before closing after a submission.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && !_sessionEnded) {
      _close();
    }
  }

  /// Closes the sheet itself. Marks the session ended first so a session
  /// change during the closing animation pops nothing more.
  void _close() {
    _sessionEnded = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final sheetHeight = math
        .max(0, 0.8 * MediaQuery.sizeOf(context).height)
        .toDouble();
    return PopScope(
      canPop: !_submitting,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: sheetHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A minimum, not a fixed height: a long title wraps.
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: math.min(54, sheetHeight),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 10, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.title,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        color: AppColors.textSecondary,
                        constraints: BoxConstraints(
                          minWidth: 40,
                          maxWidth: 48,
                          maxHeight: math.min(48, sheetHeight),
                        ),
                        onPressed: _submitting ? null : _close,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1, thickness: 1, color: AppColors.border),
              Flexible(
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ?widget.actingAuthority?.call(
                          locked: _submitting || _retryLocked,
                        ),
                        if (widget.body case final body?)
                          Text(
                            body,
                            style: const TextStyle(
                              fontSize: 14,
                              height: 1.4,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        if (_failureMessage != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.error.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppColors.error.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              _failureMessage!,
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppColors.error,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: widget.awaitingAuthority || _submitting
                              ? null
                              : _submit,
                          child: _submitting
                              ? const SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.black,
                                  ),
                                )
                              : Text(
                                  _retryLocked
                                      ? 'Try again'
                                      : _retryOffered
                                      ? 'Retry'
                                      : widget.confirmLabel,
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
