import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../constants/app_colors.dart';
import '../../models/community_moderation.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_moderation_flow.dart';
import '../../utils/removal_copy.dart';
import 'acting_authority_sheet.dart';
import 'moderation_action_sheet.dart';

/// Shown in place of the helper while the message is over its limits.
const String communityMessageTooLong =
    'Message is too long (maximum 1,000 characters).';

/// The sheet a community moderator confirms a post or comment removal in: a
/// required removal code and an optional message to the author.
///
/// Like [ModerationActionSheet], the sheet belongs to the session open when
/// it was shown: it closes with nothing shown as soon as the session key
/// changes, and ignores an answer that lands after that.
class CommunityRemovalSheet extends StatefulWidget {
  const CommunityRemovalSheet({
    required this.onSubmit,
    required this.onResult,
    required this.authority,
    this.actingAuthority,
    this.awaitingAuthority = false,
    this.contentKind = CommunityContentKind.post,
    super.key,
  });

  /// Sends the removal; the message is passed untrimmed, null when blank.
  final Future<CommunityFlowResult> Function(
    CommunityRemovalCode code,
    String? message,
  )
  onSubmit;

  /// Decides whether the sheet closes and what it shows when it stays.
  final Future<ModerationSheetDecision> Function(CommunityFlowResult result)
  onResult;

  final ViewerAuthorityProvider authority;

  /// The Act-as control shown above the form, if the viewer may choose.
  final ActingAuthorityControl? actingAuthority;

  /// Whether the Act-as default is still pending; confirm stays disabled.
  final bool awaitingAuthority;

  /// What is being removed; it names the subject in the sheet's copy.
  final CommunityContentKind contentKind;

  @override
  State<CommunityRemovalSheet> createState() => _CommunityRemovalSheetState();
}

class _CommunityRemovalSheetState extends State<CommunityRemovalSheet> {
  final TextEditingController _messageController = TextEditingController();
  CommunityRemovalCode? _code;
  bool _submitting = false;
  String? _failureMessage;
  bool _retryLocked = false;
  bool _tooLong = false;
  late final Object? _sessionKey;
  bool _sessionEnded = false;

  @override
  void initState() {
    super.initState();
    _messageController.addListener(_onMessageChanged);
    _sessionKey = widget.authority.sessionKey;
    widget.authority.addListener(_onAuthorityChanged);
  }

  void _onMessageChanged() {
    final tooLong = _messageTooLong;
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
    _messageController.dispose();
    super.dispose();
  }

  bool get _messageTooLong =>
      CommunityModerationFlow.messageTooLong(_messageController.text);

  bool get _locked => _submitting || _retryLocked;

  Future<void> _submit() async {
    final code = _code;
    if (_submitting ||
        widget.awaitingAuthority ||
        code == null ||
        _messageTooLong) {
      return;
    }
    setState(() {
      _submitting = true;
      _failureMessage = null;
    });
    final message = _messageController.text;
    // Read before awaiting: the sheet can close while the request is out.
    final onSubmit = widget.onSubmit;
    final onResult = widget.onResult;
    ModerationSheetDecision decision;
    try {
      final result = await onSubmit(
        code,
        message.trim().isEmpty ? null : message,
      );
      // An answer for a session that has ended is not shown or applied.
      if (_sessionEnded) {
        return;
      }
      decision = await onResult(result);
    } on Object catch (error, stackTrace) {
      // Catch everything so the sheet never stays locked behind canPop:
      // false, but report anything other than an API failure. The message
      // is deliberately left out of the report.
      if (error is! ApiException) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'community removal sheet',
            context: ErrorDescription(
              'while removing a ${widget.contentKind.noun}',
            ),
          ),
        );
      }
      if (mounted && !_sessionEnded) {
        setState(() {
          _failureMessage =
              "Couldn't remove this ${widget.contentKind.noun}. Try again.";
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
    final tooLong = _tooLong;
    final fieldRadius = BorderRadius.circular(12);
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?widget.actingAuthority?.call(locked: _locked),
        Text(
          'This ${widget.contentKind.noun} will be removed from the community.',
          style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 12),
        Material(
          color: AppColors.insetSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: AppColors.insetBorder),
          ),
          clipBehavior: Clip.hardEdge,
          child: RadioGroup<CommunityRemovalCode>(
            groupValue: _code,
            onChanged: _locked
                ? (_) {}
                : (value) => setState(() => _code = value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final code in offeredCommunityRemovalCodes)
                  RadioListTile<CommunityRemovalCode>(
                    title: Text(
                      communityRemovalCodeLabel(code),
                      style: const TextStyle(
                        fontSize: 14,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    value: code,
                    enabled: !_locked,
                    dense: true,
                    activeColor: AppColors.coral,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _messageController,
          enabled: !_locked,
          maxLines: 3,
          minLines: 1,
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          style: const TextStyle(fontSize: 14, color: AppColors.textPrimary),
          decoration: InputDecoration(
            labelText: 'Message to the author (optional)',
            helperText: 'The author sees this message.',
            errorText: tooLong ? communityMessageTooLong : null,
            filled: true,
            fillColor: AppColors.insetSurface,
            labelStyle: const TextStyle(
              fontSize: 14,
              color: AppColors.textSecondary,
            ),
            floatingLabelStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.coral,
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
              borderSide: const BorderSide(color: AppColors.coral, width: 1.5),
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
          onPressed:
              widget.awaitingAuthority ||
                  _code == null ||
                  tooLong ||
                  _submitting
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
              : Text(_retryLocked ? 'Try again' : 'Remove'),
        ),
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
                    'Remove from community',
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
