import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/community.dart';
import '../../models/community_moderation.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_moderation_flow.dart';
import '../../services/community_roster.dart';
import '../../services/coves_api_service.dart';
import '../../services/moderation_errors.dart';
import '../../theme/coves_palette.dart';
import '../app_snack_bar.dart';
import '../community_ban_notice.dart';
import '../community_role_badge.dart';
import '../moderation/community_restore_sheet.dart';
import '../moderation/moderation_action_sheet.dart';
import 'mod_tools_section.dart';

/// Failures after which the roster on screen may be out of date.
const Set<ModerationErrorCode> _rosterChangedCodes = {
  ModerationErrorCode.stateConflict,
  ModerationErrorCode.cannotRemoveOwner,
  ModerationErrorCode.roleNotFound,
  ModerationErrorCode.ownerMustTransfer,
};

/// A failed team action: its message, whether the identical request can be
/// sent again, and whether the viewer was refused (Forbidden).
typedef _TeamFailure = ({String message, bool retry, bool forbidden});

/// The Team section of the Mod tools screen: the owner and moderators, with
/// Remove ([canRemove]) and Offer ownership ([canOfferOwnership]) on each
/// moderator; the invite field and pending invitations ([canInvite]); an
/// instance admin's "Offer ownership to an account" field; and Resign when
/// the viewer holds [viewerRole].
///
/// Belongs to the session open when it was built: its owner keys it by
/// community and session, and answers landing after the session changed are
/// dropped. A sheet it opens closes when the session changes.
class CommunityTeamSection extends StatefulWidget {
  const CommunityTeamSection({
    required this.communityDid,
    required this.viewerRole,
    required this.canInvite,
    required this.canRemove,
    required this.canOfferOwnership,
    required this.onCapabilitiesStale,
    required this.onResigned,
    super.key,
  });

  final String communityDid;
  final CommunityRole? viewerRole;
  final bool canInvite;
  final bool canRemove;
  final bool canOfferOwnership;

  /// Called when the server refused the viewer a team action (Forbidden),
  /// so the capabilities above may be out of date.
  final VoidCallback onCapabilitiesStale;

  /// Called once the viewer's resignation went through and its sheet closed.
  final VoidCallback onResigned;

  @override
  State<CommunityTeamSection> createState() => _CommunityTeamSectionState();
}

class _CommunityTeamSectionState extends State<CommunityTeamSection> {
  late final CovesApiService _apiService;
  late final ViewerAuthorityProvider _authority;
  late final Object? _sessionKey;
  late final CommunityModerationFlow _inviteFlow;

  final TextEditingController _inviteText = TextEditingController();
  final FocusNode _inviteFocus = FocusNode();
  final TextEditingController _offerText = TextEditingController();
  final FocusNode _offerFocus = FocusNode();

  /// Null while the first read is out, or when it failed.
  List<CommunityModeratorRow>? _rows;
  bool _rosterFailed = false;
  int _rosterGeneration = 0;

  /// Null while the read is out, or when it failed.
  List<InvitationView>? _invitations;
  bool _invitationsFailed = false;
  int _invitationsGeneration = 0;

  /// Invitee DID to handle; a failed or pending lookup is absent.
  final Map<String, String> _handles = {};
  final Set<String> _lookedUp = {};

  bool _inviting = false;

  /// The subject of the invitation last sent from the invite field.
  String _invitedSubject = '';
  _TeamFailure? _inviteFailure;

  @override
  void initState() {
    super.initState();
    _apiService = context.read<CovesApiService>();
    _authority = context.read<ViewerAuthorityProvider>();
    _sessionKey = _authority.sessionKey;
    _inviteFlow = CommunityModerationFlow(_apiService, authority: _authority);
    unawaited(_loadRoster());
    if (widget.canInvite) {
      unawaited(_loadInvitations());
    }
  }

  @override
  void didUpdateWidget(CommunityTeamSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A capabilities re-read can grant the invite field to this same state.
    if (widget.canInvite && !oldWidget.canInvite && _invitations == null) {
      unawaited(_loadInvitations());
    }
  }

  @override
  void dispose() {
    _inviteText.dispose();
    _inviteFocus.dispose();
    _offerText.dispose();
    _offerFocus.dispose();
    super.dispose();
  }

  bool get _isCurrentSession => mounted && _authority.sessionKey == _sessionKey;

  Future<void> _loadRoster() async {
    final generation = ++_rosterGeneration;
    final rows = await loadCommunityModerators(
      _apiService,
      widget.communityDid,
    );
    if (!_isCurrentSession || generation != _rosterGeneration) {
      return;
    }
    setState(() {
      _rows = rows;
      _rosterFailed = rows == null;
    });
  }

  Future<void> _retryRoster() async {
    setState(() => _rosterFailed = false);
    await _loadRoster();
  }

  Future<void> _loadInvitations() async {
    final generation = ++_invitationsGeneration;
    setState(() => _invitationsFailed = false);
    try {
      final invitations = await _apiService.listInvitations(
        community: widget.communityDid,
      );
      if (!_isCurrentSession || generation != _invitationsGeneration) {
        return;
      }
      setState(() => _invitations = invitations);
      invitations.forEach(_lookUpHandle);
    } on Object catch (error) {
      if (kDebugMode) {
        debugPrint('Pending invitations read failed: ${error.runtimeType}');
      }
      if (!_isCurrentSession || generation != _invitationsGeneration) {
        return;
      }
      setState(() => _invitationsFailed = true);
      if (error is ApiException &&
          (error.errorCode == 'Forbidden' || error.statusCode == 403)) {
        widget.onCapabilitiesStale();
      }
    }
  }

  void _lookUpHandle(InvitationView invitation) {
    final did = invitation.subject;
    if (!_lookedUp.add(did)) {
      return;
    }
    unawaited(() async {
      try {
        final profile = await _apiService.getProfile(actor: did);
        final handle = usableHandle(profile.handle);
        if (handle != null && _isCurrentSession) {
          setState(() => _handles[did] = handle);
        }
      } on Object catch (error) {
        debugPrint('Invitee profile unavailable: ${error.runtimeType}');
      }
    }());
  }

  /// A sent invitation goes to the top of the pending list, in place of any
  /// earlier one to the same account. While the list is loading or failed to
  /// load, it is read again instead, so it includes the invitation.
  void _addInvitation(InvitationView invitation) {
    final invitations = _invitations;
    if (invitations == null) {
      unawaited(_loadInvitations());
    } else {
      // A read still out predates the invitation.
      _invitationsGeneration++;
      setState(() {
        _invitations = [
          invitation,
          for (final pending in invitations)
            if (pending.subject != invitation.subject) pending,
        ];
      });
    }
    _lookUpHandle(invitation);
  }

  void _showMessage(String message, {SnackBarKind kind = SnackBarKind.error}) {
    if (!_isCurrentSession) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(appSnackBar(message, kind: kind));
  }

  /// The typed account with surrounding space and one leading `@` removed.
  static String _typedAccount(TextEditingController text) {
    final typed = text.text.trim();
    return typed.startsWith('@') ? typed.substring(1) : typed;
  }

  /// The failure behind [outcome], after reading again what it made stale;
  /// null when [outcome] is not a failure or belongs to an ended session.
  _TeamFailure? _failureOf(
    CommunityFlowResult outcome,
    CommunityTeamAction action, {
    String? account,
  }) {
    final error = switch (outcome) {
      CommunityFlowPreflightFailed(:final error) => error,
      CommunityFlowMutationFailed(:final error) => error,
      _ => null,
    };
    if (error == null || !_isCurrentSession) {
      return null;
    }
    final forbidden = error.code == ModerationErrorCode.forbidden;
    if (forbidden) {
      widget.onCapabilitiesStale();
    } else if (_rosterChangedCodes.contains(error.code)) {
      unawaited(_loadRoster());
    }
    return (
      message: error.teamMessage(action, account: account),
      retry:
          outcome is CommunityFlowMutationFailed &&
          error.recovery == ModerationRecovery.ambiguousRetry,
      forbidden: forbidden,
    );
  }

  Future<void> _invite({bool retry = false}) async {
    final subject = _typedAccount(_inviteText);
    if (_inviting || (!retry && subject.isEmpty)) {
      return;
    }
    setState(() {
      _inviting = true;
      _inviteFailure = null;
    });
    if (!retry) {
      _invitedSubject = subject;
    }
    final invited = _invitedSubject;
    final CommunityFlowResult? outcome;
    try {
      outcome = retry
          ? await _inviteFlow.retry()
          : await _inviteFlow.submitModeratorInvite(
              communityDid: widget.communityDid,
              subject: invited,
            );
    } finally {
      if (_isCurrentSession) {
        setState(() => _inviting = false);
      }
    }
    if (!_isCurrentSession) {
      return;
    }
    if (outcome is CommunityFlowTeamInvitationSent) {
      _inviteText.clear();
      _addInvitation(outcome.result.invitation);
      _showMessage('Invited $invited to moderate.', kind: SnackBarKind.success);
      return;
    }
    if (outcome != null) {
      final failure = _failureOf(outcome, CommunityTeamAction.invite);
      setState(() => _inviteFailure = failure);
      // The capabilities re-read may remove the field and its failure text.
      if (failure != null && failure.forbidden) {
        _showMessage(failure.message);
      }
    }
  }

  /// Opens a confirmation sheet that sends [submit] once confirmed; Try again
  /// in the sheet re-sends the same request. [onSucceeded] runs as the request
  /// succeeds. Completes, once the sheet closed, with whether it succeeded.
  Future<bool> _confirm({
    required String title,
    String? body,
    required String confirmLabel,
    required CommunityTeamAction action,
    String? account,
    required Future<CommunityFlowResult> Function(CommunityModerationFlow flow)
    submit,
    void Function(CommunityFlowResult outcome)? onSucceeded,
  }) async {
    // Otherwise a field takes focus back when the sheet closes and the
    // keyboard opens over the list.
    _inviteFocus.unfocus();
    _offerFocus.unfocus();
    final flow = CommunityModerationFlow(_apiService, authority: _authority);
    var succeeded = false;
    await showModerationSheet<void>(
      context,
      (_) => CommunityRestoreSheet.confirmation(
        authority: _authority,
        title: title,
        body: body,
        confirmLabel: confirmLabel,
        failureMessage: "Couldn't complete this action. Try again.",
        onSubmit: () async {
          // The flow retains a request only after an ambiguous failure.
          if (flow.retainedSubmission != null) {
            return (await flow.retry())!;
          }
          return submit(flow);
        },
        onResult: (outcome) async {
          if (!_isCurrentSession) {
            return const ModerationSheetDecision();
          }
          if (outcome is CommunityFlowTeamInvitationSent ||
              outcome is CommunityFlowRosterChanged) {
            succeeded = true;
            onSucceeded?.call(outcome);
            return const ModerationSheetDecision();
          }
          final failure = _failureOf(outcome, action, account: account);
          if (failure == null) {
            return const ModerationSheetDecision();
          }
          if (failure.forbidden) {
            _showMessage(failure.message);
            return const ModerationSheetDecision();
          }
          return ModerationSheetDecision(
            close: false,
            failureMessage: failure.message,
            retryLocked: failure.retry,
          );
        },
      ),
    );
    return succeeded && _isCurrentSession;
  }

  Future<void> _offerOwnership(String subject, String label) => _confirm(
    title: 'Offer ownership to $label?',
    body:
        'Ownership transfers to $label when they accept. '
        'The current owner then becomes a moderator.',
    confirmLabel: 'Offer ownership',
    action: CommunityTeamAction.offer,
    account: label,
    submit: (flow) => flow.submitOwnershipOffer(
      communityDid: widget.communityDid,
      subject: subject,
    ),
    onSucceeded: (outcome) {
      _offerText.clear();
      _addInvitation(
        (outcome as CommunityFlowTeamInvitationSent).result.invitation,
      );
      _showMessage('Offered ownership to $label.', kind: SnackBarKind.success);
    },
  );

  Future<void> _remove(CommunityModeratorRow row) => _confirm(
    title: 'Remove ${row.label} as a moderator?',
    confirmLabel: 'Remove',
    action: CommunityTeamAction.remove,
    account: row.label,
    submit: (flow) => flow.submitModeratorRemoval(
      communityDid: widget.communityDid,
      moderatorDid: row.did,
    ),
    onSucceeded: (_) {
      // A roster read still out predates the removal.
      _rosterGeneration++;
      setState(() {
        _rows = [
          for (final kept in _rows ?? const <CommunityModeratorRow>[])
            if (kept.did != row.did) kept,
        ];
      });
      _showMessage(
        'Removed ${row.label} as a moderator.',
        kind: SnackBarKind.success,
      );
    },
  );

  Future<void> _resign() async {
    final resigned = await _confirm(
      title: 'Resign as a moderator?',
      confirmLabel: 'Resign',
      action: CommunityTeamAction.resign,
      submit: (flow) =>
          flow.submitResignation(communityDid: widget.communityDid),
    );
    if (resigned) {
      widget.onResigned();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isInstanceAdmin = context.select<ViewerAuthorityProvider, bool>(
      (authority) => authority.isInstanceAdmin,
    );
    return ModToolsPanel(
      title: 'Team',
      icon: Icons.people_outline_rounded,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._buildRoster(context, palette),
        if (widget.viewerRole != null) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.logout_rounded, size: 16),
              style: TextButton.styleFrom(
                foregroundColor: palette.textSecondary,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                minimumSize: const Size(0, 34),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: _resign,
              label: const Text('Resign'),
            ),
          ),
        ],
        if (isInstanceAdmin && widget.canOfferOwnership) ...[
          const SizedBox(height: 16),
          ModToolsAccountInput(
            controller: _offerText,
            focusNode: _offerFocus,
            label: 'Offer ownership to an account',
            buttonLabel: 'Offer',
            prefixIcon: Icons.workspace_premium_outlined,
            accentColor: palette.accent,
            onSubmit: () {
              final subject = _typedAccount(_offerText);
              if (subject.isNotEmpty) {
                unawaited(_offerOwnership(subject, subject));
              }
            },
          ),
        ],
        if (widget.canInvite) ...[
          const SizedBox(height: 16),
          ModToolsAccountInput(
            controller: _inviteText,
            focusNode: _inviteFocus,
            label: 'Handle or DID',
            buttonLabel: 'Invite',
            prefixIcon: Icons.person_add_alt_1_outlined,
            busy: _inviting,
            // While Retry is up, a new invite would abandon the uncertain one.
            onSubmit: _inviting || (_inviteFailure?.retry ?? false)
                ? null
                : _invite,
          ),
          ..._buildInviteFailure(palette),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Divider(
              height: 1,
              thickness: 1,
              color: palette.border.withValues(alpha: 0.7),
            ),
          ),
          ..._buildInvitations(context, palette),
        ],
      ],
    );
  }

  List<Widget> _buildRoster(BuildContext context, CovesPalette palette) {
    final noteStyle = TextStyle(fontSize: 14, color: palette.textSecondary);
    final rows = _rows;
    if (_rosterFailed) {
      return [
        Text('The team could not load.', style: noteStyle),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            style: modToolsOutlinedButtonStyle(context),
            onPressed: _retryRoster,
            child: const Text('Retry'),
          ),
        ),
      ];
    }
    if (rows == null) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Center(
            child: CircularProgressIndicator(color: palette.primary),
          ),
        ),
      ];
    }
    return [
      if (!rows.any((row) => row.role == CommunityRole.owner))
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: palette.warning.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.warning.withValues(alpha: 0.35)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: palette.warning,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'This community has no owner. '
                  'An instance admin must assign one.',
                  style: TextStyle(fontSize: 13, color: palette.textPrimary),
                ),
              ),
            ],
          ),
        ),
      for (var i = 0; i < rows.length; i++)
        _buildRow(
          palette,
          key: ValueKey(rows[i].did),
          label: rows[i].label,
          role: rows[i].role,
          isLast: i == rows.length - 1,
          actions: [
            if (rows[i].role != CommunityRole.owner && widget.canOfferOwnership)
              TextButton(
                style: modToolsActionButtonStyle(foreground: palette.link),
                onPressed: () => _offerOwnership(rows[i].did, rows[i].label),
                child: const Text('Offer ownership'),
              ),
            if (rows[i].role != CommunityRole.owner && widget.canRemove)
              TextButton(
                style: modToolsActionButtonStyle(foreground: palette.error),
                onPressed: () => _remove(rows[i]),
                child: const Text('Remove'),
              ),
          ],
        ),
    ];
  }

  List<Widget> _buildInviteFailure(CovesPalette palette) {
    final failure = _inviteFailure;
    if (failure == null) {
      return const [];
    }
    return [
      ModToolsInlineError(message: failure.message),
      if (failure.retry)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: modToolsActionButtonStyle(foreground: palette.link),
              onPressed: _inviting ? null : () => _invite(retry: true),
              child: const Text('Retry'),
            ),
          ),
        ),
    ];
  }

  List<Widget> _buildInvitations(BuildContext context, CovesPalette palette) {
    final noteStyle = TextStyle(fontSize: 14, color: palette.textSecondary);
    final heading = Row(
      children: [
        ExcludeSemantics(
          child: Icon(
            Icons.mail_outline_rounded,
            size: 16,
            color: palette.textMeta,
          ),
        ),
        const SizedBox(width: 7),
        Text(
          'Pending invitations',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
      ],
    );
    final invitations = _invitations;
    return [
      Semantics(container: true, header: true, child: heading),
      const SizedBox(height: 10),
      if (_invitationsFailed) ...[
        Text('Pending invitations could not load.', style: noteStyle),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            style: modToolsOutlinedButtonStyle(context),
            onPressed: _loadInvitations,
            child: const Text('Retry'),
          ),
        ),
      ] else if (invitations == null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Center(
            child: CircularProgressIndicator(color: palette.primary),
          ),
        )
      else if (invitations.isEmpty)
        const ModToolsEmptyState(
          icon: Icons.mark_email_read_outlined,
          message: 'No pending invitations.',
        )
      else
        for (var i = 0; i < invitations.length; i++)
          _buildRow(
            palette,
            key: ValueKey(invitations[i].id),
            label: _handles[invitations[i].subject] ?? invitations[i].subject,
            role: invitations[i].role,
            detail:
                'Expires ${formatCommunityBanDate(invitations[i].expiresAt)}',
            isLast: i == invitations.length - 1,
          ),
    ];
  }

  static String _initialOf(String label) {
    final cleaned = label.startsWith('@') ? label.substring(1) : label;
    if (cleaned.isEmpty) {
      return '?';
    }
    return cleaned.substring(0, 1).toUpperCase();
  }

  /// One roster or pending invitation row: one semantics node reading its
  /// texts, with its buttons as child nodes.
  Widget _buildRow(
    CovesPalette palette, {
    required Key key,
    required String label,
    required CommunityRole role,
    String? detail,
    List<Widget> actions = const [],
    bool isLast = false,
  }) {
    final avatarAccent = role == CommunityRole.owner
        ? palette.accent
        : palette.link;
    return Semantics(
      key: key,
      container: true,
      child: ModToolsItemCard(
        margin: EdgeInsets.only(bottom: isLast ? 0 : 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ExcludeSemantics(
                  child: Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: avatarAccent.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: avatarAccent.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      _initialOf(label),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: avatarAccent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                CommunityRoleBadge(role: role),
              ],
            ),
            if (detail != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: palette.textMeta,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      detail,
                      style: TextStyle(fontSize: 12.5, color: palette.textMeta),
                    ),
                  ),
                ],
              ),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ],
        ),
      ),
    );
  }
}
