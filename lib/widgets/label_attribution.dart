import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/environment_config.dart';
import '../models/label_attribution.dart';
import '../models/moderation.dart';
import '../models/moderation_subject_state.dart';
import '../models/post.dart';
import '../providers/auth_provider.dart';
import '../services/api_exceptions.dart';
import '../services/coves_api_service.dart';
import '../services/label_appeal_errors.dart';
import '../theme/coves_palette.dart';
import '../utils/community_handle_utils.dart';
import 'moderation/moderation_action_sheet.dart';

/// The longest appeal reason the appeal sheet accepts, in characters.
const int labelAppealReasonMaxLength = 2000;

/// The lines under a sensitive-content banner saying who applied the NSFW
/// label, each followed by a circled '!' button that opens a sheet explaining
/// the label and, for the author of content carrying a Coves moderation or
/// local community moderation label, offers an appeal.
///
/// Shared by PostCard, DetailedPostView and CommentCard. Renders nothing
/// when the subject carries no NSFW label.
class LabelAttributionLines extends StatelessWidget {
  const LabelAttributionLines({
    required this.subject,
    required this.authorDid,
    required this.selfLabels,
    required this.contentLabels,
    this.community,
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

  /// The community the subject is shown in.
  final CommunityRef? community;

  @override
  Widget build(BuildContext context) {
    final attributions = labelAttributions(
      selfLabels: selfLabels,
      contentLabels: contentLabels,
    );
    if (attributions.isEmpty) {
      return const SizedBox.shrink();
    }
    final palette = context.palette;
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
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.textSecondary,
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
                    color: palette.link,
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
    if (attribution == LabelAttribution.community) {
      _showCommunityExplanation(context);
      return;
    }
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
    showModerationSheet<void>(
      context,
      (sheetContext) => _LabelExplanationSheet(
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

  /// Opens the sheet explaining the community NSFW label, naming the
  /// community whose moderators applied it. The shown [community] names it
  /// without a lookup when it applied the label; another community is looked
  /// up once per DID.
  void _showCommunityExplanation(BuildContext context) {
    final viewerDid = context.read<AuthProvider>().did;
    final author = authorDid;
    final mayAppeal =
        author != null &&
        isCommunityLabelAppealEligible(
          viewerDid: viewerDid,
          authorDid: author,
          contentLabels: contentLabels,
        );
    final markingDid = communityLabelSourceDid(contentLabels);
    final shown = community;
    _LabelSourceCommunity? known;
    Future<_LabelSourceCommunity?>? lookup;
    if (markingDid != null) {
      if (shown != null && shown.did == markingDid) {
        known = _LabelSourceCommunity(
          name: shown.name,
          origin: shown.origin,
          handle: shown.handle,
        );
      } else {
        known = _communityLabelSourceCache[markingDid];
        if (known == null) {
          lookup = _lookUpLabelSourceCommunity(
            context.read<CovesApiService>(),
            markingDid,
          );
        }
      }
    }
    showModerationSheet<void>(
      context,
      (sheetContext) => _CommunityLabelExplanationSheet(
        known: known,
        lookup: lookup,
        onAppeal: mayAppeal
            ? () {
                Navigator.of(sheetContext).pop();
                if (context.mounted) {
                  _showLabelAppealSheet(
                    context,
                    subject: subject,
                    toCommunity: true,
                  );
                }
              }
            : null,
      ),
    );
  }
}

/// A community whose moderators applied a label, as the label sheet names it.
class _LabelSourceCommunity {
  const _LabelSourceCommunity({required this.name, this.origin, this.handle});

  final String name;
  final String? origin;
  final String? handle;

  /// The community's display handle, such as '!gaming@coves.social'.
  String get displayName =>
      CommunityHandleUtils.resolveDisplayHandle(
        name: name,
        origin: origin,
        handle: handle,
      )?.toString() ??
      '!$name';

  /// Whether the community is moderated on another instance than this one.
  bool get isRemote => isRemoteCommunityOrigin(
    origin,
    localDomain: EnvironmentConfig.current.communityHandleDomain,
  );
}

/// Communities looked up for the label sheet, by DID; successful lookups
/// only, so a failed one is tried again on the next open.
final Map<String, _LabelSourceCommunity> _communityLabelSourceCache = {};

/// Resets the per-DID community lookup cache.
@visibleForTesting
void clearCommunityLabelSourceCache() => _communityLabelSourceCache.clear();

/// Looks up the community [did] and caches it; null when the lookup fails,
/// so the sheet falls back to the unnamed copy.
Future<_LabelSourceCommunity?> _lookUpLabelSourceCommunity(
  CovesApiService apiService,
  String did,
) async {
  try {
    final view = await apiService.getCommunity(community: did);
    final found = _LabelSourceCommunity(
      name: view.name,
      origin: view.origin,
      handle: view.handle,
    );
    _communityLabelSourceCache[did] = found;
    return found;
  } on ApiException {
    return null;
  }
}

/// The explanation of each attribution shown in the label sheet.
String _explanation(LabelAttribution attribution) => switch (attribution) {
  LabelAttribution.author =>
    'The author marked this NSFW. Only the author can remove the label.',
  LabelAttribution.instance =>
    'Coves moderation marked this NSFW. Only a Coves admin can remove the '
        'label.',
  // Community labels open _CommunityLabelExplanationSheet instead.
  LabelAttribution.community =>
    "This community's moderators marked this NSFW. It is hidden behind a "
        'warning for anyone who blurs NSFW content.',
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
    final bodyStyle = _sheetBodyStyle(context.palette);
    final appeal = onAppeal;
    return _LabelSheetFrame(
      title: labelAttributionLine(attribution),
      onClose: () => Navigator.of(context).pop(),
      children: [
        Text(_explanation(attribution), style: bodyStyle),
        if (appeal != null) ...[
          const SizedBox(height: 8),
          Text(
            'If you think the label is wrong, you can appeal it once '
            'for this version.',
            style: bodyStyle,
          ),
          const SizedBox(height: 16),
          FilledButton(
            style: _sheetConfirmStyle,
            onPressed: appeal,
            child: const Text('Appeal'),
          ),
        ],
      ],
    );
  }
}

class _CommunityLabelExplanationSheet extends StatefulWidget {
  const _CommunityLabelExplanationSheet({
    required this.known,
    required this.lookup,
    this.onAppeal,
  });

  /// The community that applied the label, when known without a lookup.
  final _LabelSourceCommunity? known;

  /// The pending lookup of the community that applied the label; null when
  /// none is needed.
  final Future<_LabelSourceCommunity?>? lookup;

  /// Opens the appeal sheet; null when the viewer may not appeal.
  final VoidCallback? onAppeal;

  @override
  State<_CommunityLabelExplanationSheet> createState() =>
      _CommunityLabelExplanationSheetState();
}

class _CommunityLabelExplanationSheetState
    extends State<_CommunityLabelExplanationSheet> {
  _LabelSourceCommunity? _community;
  bool _resolving = false;

  @override
  void initState() {
    super.initState();
    _community = widget.known;
    final lookup = widget.lookup;
    if (lookup != null) {
      _resolving = true;
      lookup.then((found) {
        if (mounted) {
          setState(() {
            _community = found;
            _resolving = false;
          });
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bodyStyle = _sheetBodyStyle(context.palette);
    final community = _community;
    final remote = community != null && community.isRemote;
    final appeal = remote || _resolving ? null : widget.onAppeal;
    return _LabelSheetFrame(
      title: labelAttributionLine(LabelAttribution.community),
      onClose: () => Navigator.of(context).pop(),
      children: [
        if (_resolving)
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: 'Loading community',
              ),
            ),
          )
        else ...[
          Text(
            community == null
                ? "This community's moderators marked this NSFW. It is "
                      'hidden behind a warning for anyone who blurs NSFW '
                      'content.'
                : 'Moderators of ${community.displayName} marked this '
                      'NSFW. It is hidden behind a warning for anyone who '
                      'blurs NSFW content.',
            style: bodyStyle,
          ),
          if (remote) ...[
            const SizedBox(height: 8),
            Text(
              '${community.displayName} is moderated on its home '
              'instance, ${community.origin?.trim()}. Its moderators '
              'there decide appeals of this label.',
              style: bodyStyle,
            ),
          ],
        ],
        if (appeal != null) ...[
          const SizedBox(height: 8),
          Text(
            community == null
                ? 'If you think this label is wrong, ask this '
                      "community's moderators to review it."
                : 'If you think this label is wrong, ask the moderators '
                      'of ${community.displayName} to review it.',
            style: bodyStyle,
          ),
          const SizedBox(height: 16),
          FilledButton(
            style: _sheetConfirmStyle,
            onPressed: appeal,
            child: const Text('Appeal'),
          ),
        ],
      ],
    );
  }
}

/// Opens the sheet that appeals the Coves moderation NSFW label on
/// [subject], the signed-in user's own post or comment.
///
/// The sheet closes by its Close button or back, and only while no send is
/// in flight.
Future<void> showLabelAppealSheet(
  BuildContext context, {
  required StrongRef subject,
}) => _showLabelAppealSheet(context, subject: subject, toCommunity: false);

/// Opens the sheet that appeals a community's NSFW label on [subject], the
/// signed-in user's own post or comment, to that community's moderators.
Future<void> showCommunityLabelAppealSheet(
  BuildContext context, {
  required StrongRef subject,
}) => _showLabelAppealSheet(context, subject: subject, toCommunity: true);

/// Opens the appeal sheet for [subject]; [toCommunity] sends the appeal to
/// the community moderators who applied the label instead of to Coves
/// moderation.
Future<void> _showLabelAppealSheet(
  BuildContext context, {
  required StrongRef subject,
  required bool toCommunity,
}) {
  final apiService = context.read<CovesApiService>();
  final auth = context.read<AuthProvider>();
  final messenger = ScaffoldMessenger.of(context);
  return showModerationSheet<void>(
    context,
    (_) => _LabelAppealSheet(
      subject: subject,
      toCommunity: toCommunity,
      apiService: apiService,
      auth: auth,
      messenger: messenger,
    ),
  );
}

class _LabelAppealSheet extends StatefulWidget {
  const _LabelAppealSheet({
    required this.subject,
    required this.toCommunity,
    required this.apiService,
    required this.auth,
    required this.messenger,
  });

  final StrongRef subject;

  /// Whether the appeal goes to the community moderators who applied the
  /// label rather than to Coves moderation.
  final bool toCommunity;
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
    final toCommunity = widget.toCommunity;
    try {
      if (toCommunity) {
        await widget.apiService.appealCommunityContentLabel(
          subject: widget.subject,
          reason: _reasonController.text,
        );
      } else {
        await widget.apiService.createLabelAppeal(
          subject: widget.subject,
          reason: _reasonController.text,
        );
      }
    } on ApiException catch (error) {
      if (!mounted || _sessionEnded) {
        return;
      }
      final message = toCommunity
          ? communityLabelAppealErrorMessage(error)
          : labelAppealErrorMessage(error);
      final isFinal = toCommunity
          ? isFinalCommunityLabelAppealError(error)
          : isFinalLabelAppealError(error);
      if (isFinal) {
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
    _showMessage(
      toCommunity
          ? "Appeal sent to the community's moderators. They will review "
                'the label.'
          : 'Appeal sent',
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final failureMessage = _failureMessage;
    return PopScope(
      canPop: !_sending,
      child: ModerationSheetFrame(
        headerBuilder: (sheetHeight) => _LabelSheetHeader(
          title: 'Appeal NSFW label',
          sheetHeight: sheetHeight,
          onClose: _sending ? null : _close,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: palette.error.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: palette.error.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    failureMessage,
                    style: TextStyle(fontSize: 13, color: palette.error),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                style: _sheetConfirmStyle,
                onPressed: _sending ? null : _send,
                child: _sending
                    ? SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.onPrimary,
                          semanticsLabel: 'Sending appeal',
                        ),
                      )
                    : const Text('Send appeal'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Body copy in the label sheets.
TextStyle _sheetBodyStyle(CovesPalette palette) =>
    TextStyle(fontSize: 14, height: 1.4, color: palette.textSecondary);

/// The full-width confirm button in the label sheets.
final _sheetConfirmStyle = FilledButton.styleFrom(
  minimumSize: const Size.fromHeight(46),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
);

/// A label sheet's title and Close button; [onClose] null disables Close.
class _LabelSheetHeader extends StatelessWidget {
  const _LabelSheetHeader({
    required this.title,
    required this.sheetHeight,
    required this.onClose,
  });

  final String title;
  final double sheetHeight;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // A minimum, not a fixed height: a long title wraps.
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: math.min(54, sheetHeight)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 10, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: palette.textPrimary,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Close',
              color: palette.textSecondary,
              constraints: BoxConstraints(
                minWidth: 40,
                maxWidth: 48,
                maxHeight: math.min(48, sheetHeight),
              ),
              onPressed: onClose,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}

/// An explanation sheet: [title] and Close above a scrolling body of
/// [children].
class _LabelSheetFrame extends StatelessWidget {
  const _LabelSheetFrame({
    required this.title,
    required this.onClose,
    required this.children,
  });

  final String title;
  final VoidCallback onClose;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ModerationSheetFrame(
      headerBuilder: (sheetHeight) => _LabelSheetHeader(
        title: title,
        sheetHeight: sheetHeight,
        onClose: onClose,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}
