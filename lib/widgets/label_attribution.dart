import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../constants/app_colors.dart';
import '../models/label_attribution.dart';
import '../models/moderation.dart';
import '../models/moderation_subject_state.dart';
import '../providers/auth_provider.dart';
import '../services/api_exceptions.dart';
import '../services/coves_api_service.dart';
import '../services/label_appeal_errors.dart';

/// The longest appeal reason the appeal sheet accepts, in characters.
const int labelAppealReasonMaxLength = 2000;

/// The lines under a sensitive-content banner saying who applied the NSFW
/// label, each followed by a circled '!' button that opens a sheet explaining
/// the label and, for the author of content carrying a Coves moderation
/// label, offers an appeal.
///
/// Shared by PostCard, DetailedPostView and CommentCard. Renders nothing
/// when the subject carries no NSFW label.
class LabelAttributionLines extends StatelessWidget {
  const LabelAttributionLines({
    required this.subject,
    required this.authorDid,
    required this.selfLabels,
    required this.contentLabels,
    super.key,
  });

  /// The labelled post or comment, which an appeal names.
  final StrongRef subject;

  /// The DID of the subject's author; null when the author is withheld.
  final String? authorDid;

  /// The self-label values on the subject's record.
  final List<String> selfLabels;

  /// The moderation content labels on the subject.
  final List<ContentLabelView> contentLabels;

  @override
  Widget build(BuildContext context) {
    final attributions = labelAttributions(
      selfLabels: selfLabels,
      contentLabels: contentLabels,
    );
    if (attributions.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final attribution in attributions)
          Row(
            children: [
              // The line itself also opens the sheet. It is excluded from
              // semantics because the icon button already names the line, so
              // a screen reader gets one target. An InkWell rather than a
              // GestureDetector: a pressed child InkWell stops a tappable card
              // around the line from rippling too.
              Flexible(
                child: InkWell(
                  excludeFromSemantics: true,
                  onTap: () => _showExplanation(context, attribution),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: 1,
                      child: Text(
                        labelAttributionLine(attribution),
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // A 48dp tap target with the icon at its leading edge, so the
              // icon sits close to the text. The circled '!' glyph is the
              // product's chosen look for this control. The semantics label
              // names the line, so lines with two attributions do not
              // announce two identical buttons.
              Semantics(
                container: true,
                button: true,
                label: 'About this label: ${labelAttributionLine(attribution)}',
                onTap: () => _showExplanation(context, attribution),
                child: ExcludeSemantics(
                  child: IconButton(
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    padding: const EdgeInsetsDirectional.only(start: 6),
                    alignment: AlignmentDirectional.centerStart,
                    iconSize: 18,
                    color: AppColors.textLink,
                    tooltip: 'About this label',
                    onPressed: () => _showExplanation(context, attribution),
                    icon: const Icon(Icons.error_outline),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  /// Opens the sheet explaining [attribution]. Eligibility is read here, on
  /// tap, so surfaces without an [AuthProvider] still render the lines.
  void _showExplanation(BuildContext context, LabelAttribution attribution) {
    final viewerDid = context.read<AuthProvider>().did;
    final author = authorDid;
    final canAppeal =
        attribution == LabelAttribution.instance &&
        author != null &&
        isLabelAppealEligible(
          viewerDid: viewerDid,
          authorDid: author,
          contentLabels: contentLabels,
        );
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => _LabelExplanationSheet(
        attribution: attribution,
        onAppeal: canAppeal
            ? () {
                Navigator.of(sheetContext).pop();
                if (context.mounted) {
                  showLabelAppealSheet(context, subject: subject);
                }
              }
            : null,
      ),
    );
  }
}

/// The explanation of each attribution shown in the label sheet.
String _explanation(LabelAttribution attribution) => switch (attribution) {
  LabelAttribution.author =>
    'The author marked this NSFW. Only the author can remove the label.',
  LabelAttribution.instance =>
    'Coves moderation marked this NSFW. Only a Coves admin can remove the '
        'label.',
  LabelAttribution.community =>
    'The community moderators marked this NSFW. Only they can remove the '
        'label.',
  LabelAttribution.moderators =>
    'Moderators marked this NSFW. Only they can remove the label.',
};

class _LabelExplanationSheet extends StatelessWidget {
  const _LabelExplanationSheet({required this.attribution, this.onAppeal});

  final LabelAttribution attribution;

  /// Opens the appeal sheet; null when the viewer may not appeal.
  final VoidCallback? onAppeal;

  @override
  Widget build(BuildContext context) {
    final appeal = onAppeal;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              labelAttributionLine(attribution),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Text(_explanation(attribution)),
            if (appeal != null) ...[
              const SizedBox(height: 8),
              const Text(
                'If you think the label is wrong, you can appeal it once '
                'for this version.',
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: appeal,
                child: const Text('Appeal'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Opens the sheet that appeals the Coves moderation NSFW label on
/// [subject], the signed-in user's own post or comment.
///
/// The sheet does not drag closed, and a barrier tap or back closes it only
/// while no send is in flight.
Future<void> showLabelAppealSheet(
  BuildContext context, {
  required StrongRef subject,
}) {
  final apiService = context.read<CovesApiService>();
  final auth = context.read<AuthProvider>();
  final messenger = ScaffoldMessenger.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    // A drag closes the sheet without asking PopScope, so it would close a
    // sheet with a send in flight.
    enableDrag: false,
    builder: (_) => _LabelAppealSheet(
      subject: subject,
      apiService: apiService,
      auth: auth,
      messenger: messenger,
    ),
  );
}

class _LabelAppealSheet extends StatefulWidget {
  const _LabelAppealSheet({
    required this.subject,
    required this.apiService,
    required this.auth,
    required this.messenger,
  });

  final StrongRef subject;
  final CovesApiService apiService;
  final AuthProvider auth;
  final ScaffoldMessengerState messenger;

  @override
  State<_LabelAppealSheet> createState() => _LabelAppealSheetState();
}

class _LabelAppealSheetState extends State<_LabelAppealSheet> {
  final TextEditingController _reasonController = TextEditingController();
  late final String? _sessionDid;
  bool _sessionEnded = false;
  bool _sending = false;
  String? _failureMessage;

  @override
  void initState() {
    super.initState();
    _sessionDid = widget.auth.did;
    widget.auth.addListener(_onAuthChanged);
  }

  /// An appeal belongs to the account that opened the sheet; a session
  /// change closes it and drops any answer still in flight.
  void _onAuthChanged() {
    if (_sessionEnded || widget.auth.did == _sessionDid) {
      return;
    }
    _sessionEnded = true;
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    widget.auth.removeListener(_onAuthChanged);
    _reasonController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (widget.messenger.mounted) {
      widget.messenger.showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
    }
  }

  /// Closes the sheet itself. Marks the session ended first so a session
  /// change during the closing animation pops nothing more; a sheet that has
  /// already left the top of the stack pops nothing, so the route under it
  /// stays.
  void _close() {
    _sessionEnded = true;
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _send() async {
    if (_sending) {
      return;
    }
    setState(() {
      _sending = true;
      _failureMessage = null;
    });
    try {
      await widget.apiService.createLabelAppeal(
        subject: widget.subject,
        reason: _reasonController.text,
      );
    } on ApiException catch (error) {
      if (!mounted || _sessionEnded) {
        return;
      }
      final message = labelAppealErrorMessage(error);
      if (isFinalLabelAppealError(error)) {
        _close();
        _showMessage(message);
      } else {
        setState(() {
          _sending = false;
          _failureMessage = message;
        });
      }
      return;
    }
    if (!mounted || _sessionEnded) {
      return;
    }
    _close();
    _showMessage('Appeal sent');
  }

  @override
  Widget build(BuildContext context) {
    final failureMessage = _failureMessage;
    return PopScope(
      canPop: !_sending,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Appeal NSFW label',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('appeal-reason-field'),
                  controller: _reasonController,
                  enabled: !_sending,
                  maxLength: labelAppealReasonMaxLength,
                  maxLines: 4,
                  minLines: 1,
                  decoration: const InputDecoration(
                    labelText: 'Reason (optional)',
                  ),
                ),
                if (failureMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    failureMessage,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: _sending ? null : _send,
                  child: _sending
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            semanticsLabel: 'Sending appeal',
                          ),
                        )
                      : const Text('Send appeal'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
