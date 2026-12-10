import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../models/community_moderation.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_moderation_flow.dart';
import '../../services/coves_api_service.dart';
import 'community_failure_decision.dart';
import 'moderation_action_sheet.dart';

/// Shown in place of the helper while the ban reason is over its limits.
const String communityBanReasonTooLong =
    'Reason is too long (maximum 2,000 characters).';

/// Opens the ban sheet for the account [accountDid] in [communityDid].
/// [accountLabel] names the account in the sheet and its messages, such as
/// `@alice.test`. A lost community role runs [reloadSubject], which re-reads
/// the post or comment the ban was started from. Completes with whether the
/// account was banned (or already was) when the sheet closed.
Future<bool> runCommunityBan(
  BuildContext context, {
  required String communityDid,
  required String accountDid,
  required String accountLabel,
  required Future<void> Function() reloadSubject,
}) async {
  final apiService = context.read<CovesApiService>();
  final authority = context.read<ViewerAuthorityProvider>();
  final sessionKey = authority.sessionKey;
  final messenger = ScaffoldMessenger.of(context);
  final flow = CommunityModerationFlow(apiService, authority: authority);
  // Anything that lands after the session changed belongs to the previous
  // account and is not shown.
  void showMessage(String message) {
    if (messenger.mounted && authority.sessionKey == sessionKey) {
      messenger.showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
    }
  }

  var banned = false;
  await showModerationSheet<void>(
    context,
    (_) => CommunityBanSheet(
      authority: authority,
      accountLabel: accountLabel,
      onSubmit: (duration, reason) async {
        if (flow.retainedSubmission != null) {
          return (await flow.retry())!;
        }
        return flow.submitBan(
          communityDid: communityDid,
          accountDid: accountDid,
          reason: reason,
          duration: duration,
        );
      },
      onResult: (outcome) async {
        if (outcome is CommunityFlowSucceeded) {
          banned = true;
          showMessage(
            outcome.result.alreadyApplied
                ? '$accountLabel was already banned from the community.'
                : 'Banned $accountLabel from the community.',
          );
          return const ModerationSheetDecision();
        }
        return communityFailureDecision(
          outcome,
          showMessage: showMessage,
          reloadPost: reloadSubject,
          errorMessage: (error) => error.banMessage(accountLabel),
          tooLongMessage: communityBanReasonTooLong,
        );
      },
    ),
  );
  return banned;
}

/// The sheet a community moderator confirms an account ban in: a duration
/// (7 days preselected) and an optional reason shown to the banned account.
///
/// Like the removal sheet, it belongs to the session open when it was
/// shown: it closes with nothing shown as soon as the session key changes,
/// and ignores an answer that lands after that.
class CommunityBanSheet extends StatefulWidget {
  const CommunityBanSheet({
    required this.authority,
    required this.accountLabel,
    required this.onSubmit,
    required this.onResult,
    super.key,
  });

  final ViewerAuthorityProvider authority;

  /// Names the banned account, such as `@alice.test`.
  final String accountLabel;

  /// Sends the ban; the reason is passed untrimmed, null when blank.
  final Future<CommunityFlowResult> Function(
    CommunityBanDuration duration,
    String? reason,
  )
  onSubmit;

  /// Decides whether the sheet closes and what it shows when it stays.
  final Future<ModerationSheetDecision> Function(CommunityFlowResult result)
  onResult;

  @override
  State<CommunityBanSheet> createState() => _CommunityBanSheetState();
}

class _CommunityBanSheetState extends State<CommunityBanSheet> {
  final TextEditingController _reasonController = TextEditingController();
  CommunityBanDuration _duration = CommunityBanDuration.defaultDuration;
  bool _submitting = false;
  String? _failureMessage;
  bool _retryLocked = false;
  bool _terminal = false;
  bool _tooLong = false;
  late final Object? _sessionKey;
  bool _sessionEnded = false;

  @override
  void initState() {
    super.initState();
    _reasonController.addListener(_onReasonChanged);
    _sessionKey = widget.authority.sessionKey;
    widget.authority.addListener(_onAuthorityChanged);
  }

  void _onReasonChanged() {
    final tooLong = _reasonTooLong;
    if (tooLong != _tooLong) {
      setState(() => _tooLong = tooLong);
    }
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
    _reasonController.dispose();
    super.dispose();
  }

  bool get _reasonTooLong =>
      CommunityModerationFlow.banReasonTooLong(_reasonController.text);

  bool get _locked => _submitting || _retryLocked || _terminal;

  Future<void> _submit() async {
    if (_submitting || _terminal || _reasonTooLong) {
      return;
    }
    setState(() {
      _submitting = true;
      _failureMessage = null;
    });
    final reason = _reasonController.text;
    // Read before awaiting: the sheet can close while the request is out.
    final onSubmit = widget.onSubmit;
    final onResult = widget.onResult;
    ModerationSheetDecision decision;
    try {
      final result = await onSubmit(
        _duration,
        reason.trim().isEmpty ? null : reason,
      );
      // An answer for a session that has ended is not shown or applied.
      if (_sessionEnded) {
        return;
      }
      decision = await onResult(result);
    } on Object catch (error, stackTrace) {
      // Catch everything so the sheet never stays locked behind canPop:
      // false, but report anything other than an API failure. The reason is
      // deliberately left out of the report.
      if (error is! ApiException) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'community ban sheet',
            context: ErrorDescription('while banning an account'),
          ),
        );
      }
      if (mounted && !_sessionEnded) {
        setState(() {
          _failureMessage = "Couldn't ban this account. Try again.";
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
        _terminal = decision.terminal;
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
    final tooLong = _tooLong;
    final fieldRadius = BorderRadius.circular(12);
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${widget.accountLabel} will be banned from this community.',
          style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 16),
        const Text(
          'Duration',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        // Chips, not a dropdown: a dropdown would close as the sheet scrolls.
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final duration in CommunityBanDuration.values)
              ChoiceChip(
                label: Text(duration.label),
                selected: _duration == duration,
                showCheckmark: false,
                backgroundColor: AppColors.insetSurface,
                selectedColor: AppColors.error.withValues(alpha: 0.18),
                labelStyle: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _duration == duration
                      ? AppColors.error
                      : AppColors.textSecondary,
                ),
                side: BorderSide(
                  color: _duration == duration
                      ? AppColors.error.withValues(alpha: 0.45)
                      : AppColors.border,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                onSelected: _locked
                    ? null
                    : (_) => setState(() => _duration = duration),
              ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _reasonController,
          enabled: !_locked,
          maxLines: 3,
          minLines: 1,
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          style: const TextStyle(fontSize: 14, color: AppColors.textPrimary),
          decoration: InputDecoration(
            labelText: 'Reason (optional)',
            helperText: 'Shown to the banned account.',
            errorText: tooLong ? communityBanReasonTooLong : null,
            filled: true,
            fillColor: AppColors.insetSurface,
            labelStyle: const TextStyle(
              fontSize: 14,
              color: AppColors.textSecondary,
            ),
            floatingLabelStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.error,
            ),
            helperStyle: const TextStyle(
              fontSize: 12,
              color: AppColors.textMeta,
            ),
            errorStyle: const TextStyle(fontSize: 12, color: AppColors.error),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: fieldRadius,
              borderSide: const BorderSide(color: AppColors.inputBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: fieldRadius,
              borderSide: const BorderSide(color: AppColors.inputBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: fieldRadius,
              borderSide: const BorderSide(color: AppColors.error, width: 1.5),
            ),
          ),
        ),
      ],
    );
    final footer = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_failureMessage != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.error.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.error.withValues(alpha: 0.35),
              ),
            ),
            child: Text(
              _failureMessage!,
              style: const TextStyle(fontSize: 13, color: AppColors.error),
            ),
          ),
        ],
        // A terminal failure leaves only Close.
        if (!_terminal) ...[
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.black,
              minimumSize: const Size.fromHeight(46),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              textStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: tooLong || _submitting ? null : _submit,
            child: _submitting
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.black,
                    ),
                  )
                : Text(_retryLocked ? 'Try again' : 'Ban'),
          ),
        ],
      ],
    );
    return PopScope(
      canPop: !_submitting,
      child: ModerationSheetFrame(
        headerBuilder: (sheetHeight) => SizedBox(
          height: math.min(54, sheetHeight),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 10, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Ban from community',
                    style: TextStyle(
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
        body: SingleChildScrollView(
          reverse: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [form, footer],
            ),
          ),
        ),
      ),
    );
  }
}
