import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../models/community_moderation.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_moderation_flow.dart';
import '../../services/community_roster.dart';
import '../../services/coves_api_service.dart';
import '../../services/moderation_errors.dart';
import '../../theme/coves_palette.dart';
import '../../utils/cursor_pagination_controller.dart';
import '../community_ban_notice.dart';
import '../moderation/community_ban_sheet.dart';
import 'mod_tools_section.dart';

const String _bansUnavailable = 'Banned accounts could not load.';

/// The Banned accounts section of the Mod tools screen: the community's bans
/// page by page (the next page loads from the Load more button), Unban on
/// in-force bans when [canUnban], and "Ban an account" when [canBan].
///
/// Belongs to the session open when it was built: its owner keys it by
/// community and session, and answers landing after the session changed are
/// dropped. A dialog it opens closes when the session changes.
class CommunityBansSection extends StatefulWidget {
  const CommunityBansSection({
    required this.communityDid,
    required this.canBan,
    required this.canUnban,
    required this.onCapabilitiesStale,
    super.key,
  });

  final String communityDid;
  final bool canBan;
  final bool canUnban;

  /// Called when the server refused the viewer a ban, an unban or the bans
  /// list (Forbidden), so [canBan] and [canUnban] may be out of date.
  final VoidCallback onCapabilitiesStale;

  @override
  State<CommunityBansSection> createState() => _CommunityBansSectionState();
}

class _CommunityBansSectionState extends State<CommunityBansSection> {
  late final CovesApiService _apiService;
  late final ViewerAuthorityProvider _authority;
  late final Object? _sessionKey;

  /// One flow per banned account, so an unban left uncertain by an
  /// ambiguous failure is sent again, unchanged, on the next Unban.
  final Map<String, CommunityModerationFlow> _unbanFlows = {};
  late final CursorPaginationController<CommunityBan> _bans;

  final TextEditingController _query = TextEditingController();
  final FocusNode _queryFocus = FocusNode();

  /// The Forbidden bans read last reported through
  /// [CommunityBansSection.onCapabilitiesStale].
  Object? _reportedForbidden;

  /// DID to handle; a failed or pending lookup is absent and the row shows
  /// the DID.
  final Map<String, String> _handles = {};
  final Set<String> _lookedUp = {};

  /// The ban URIs with an unban in flight.
  final Set<String> _unbanning = {};

  bool _finding = false;

  /// The typed account no account was found for.
  String? _notFound;

  @override
  void initState() {
    super.initState();
    _apiService = context.read<CovesApiService>();
    _authority = context.read<ViewerAuthorityProvider>();
    _sessionKey = _authority.sessionKey;
    _bans = CursorPaginationController<CommunityBan>(
      fetchPage: (cursor) async {
        final page = await _apiService.listBans(
          community: widget.communityDid,
          cursor: cursor,
        );
        return CursorPage(items: page.bans, cursor: page.cursor);
      },
      idOf: (ban) => ban.uri,
      sessionKeyOf: () => _authority.sessionKey,
      errorMapper: (_) => _bansUnavailable,
      onPageLoaded: (bans) async => _lookUpHandles(bans),
      onUnexpectedError: (error, stackTrace) {
        if (error is! ApiException) {
          unawaited(Sentry.captureException(error, stackTrace: stackTrace));
        }
      },
    );
    unawaited(_bans.refresh());
    _bans.addListener(_onBansChanged);
  }

  @override
  void dispose() {
    _bans
      ..removeListener(_onBansChanged)
      ..dispose();
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  bool get _isCurrentSession => mounted && _authority.sessionKey == _sessionKey;

  static bool _isForbidden(Object? error) =>
      error is ApiException &&
      (error.errorCode == 'Forbidden' || error.statusCode == 403);

  /// The Forbidden error behind the list's first or next page, if any.
  Object? get _forbiddenRead {
    final first = _bans.errorCause;
    if (_isForbidden(first)) {
      return first;
    }
    final next = _bans.loadMoreErrorCause;
    return _isForbidden(next) ? next : null;
  }

  void _onBansChanged() {
    if (!_isCurrentSession) {
      return;
    }
    final forbidden = _forbiddenRead;
    if (forbidden != null && !identical(forbidden, _reportedForbidden)) {
      _reportedForbidden = forbidden;
      widget.onCapabilitiesStale();
    }
    setState(() {});
  }

  void _showMessage(String message) {
    if (!_isCurrentSession) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  /// After a Forbidden ban or unban: the capabilities are read again and
  /// the list from its first page.
  Future<void> _reloadAfterRefusal() async {
    if (!_isCurrentSession) {
      return;
    }
    widget.onCapabilitiesStale();
    await _bans.refresh();
  }

  void _lookUpHandles(List<CommunityBan> page) {
    for (final did in {for (final ban in page) ban.subject}) {
      if (_lookedUp.add(did)) {
        unawaited(_lookUpHandle(did));
      }
    }
  }

  Future<void> _lookUpHandle(String did) async {
    final handle = await _profileHandle(did);
    if (handle != null && _isCurrentSession) {
      setState(() => _handles[did] = handle);
    }
  }

  /// The usable handle of [did]'s profile; null when it cannot be read.
  Future<String?> _profileHandle(String did) async {
    try {
      return usableHandle((await _apiService.getProfile(actor: did)).handle);
    } on Object catch (error) {
      debugPrint('Banned account profile unavailable: ${error.runtimeType}');
      return null;
    }
  }

  String _label(String did) {
    final handle = _handles[did];
    return handle == null ? did : '@$handle';
  }

  Future<void> _unban(CommunityBan ban) async {
    final label = _label(ban.subject);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _UnbanDialog(authority: _authority, accountLabel: label),
    );
    if (confirmed != true || !_isCurrentSession) {
      return;
    }
    setState(() => _unbanning.add(ban.uri));
    final flow = _unbanFlows.putIfAbsent(
      ban.subject,
      () => CommunityModerationFlow(_apiService, authority: _authority),
    );
    // The flow retains a request only after an ambiguous failure.
    final replayed = flow.retainedSubmission != null;
    final outcome = replayed
        ? await flow.retry()
        : await flow.submitUnban(
            communityDid: widget.communityDid,
            accountDid: ban.subject,
          );
    if (!_isCurrentSession) {
      return;
    }
    setState(() => _unbanning.remove(ban.uri));
    final error = switch (outcome) {
      CommunityFlowSucceeded() => null,
      CommunityFlowPreflightFailed(:final error) => error,
      CommunityFlowMutationFailed(:final error) => error,
      _ => const ModerationError(
        ModerationErrorCode.unknown,
        authority: ModerationAuthorityKind.community,
      ),
    };
    if (error != null) {
      _showMessage(error.unbanMessage(label));
      if (error.code == ModerationErrorCode.forbidden) {
        unawaited(_reloadAfterRefusal());
      } else if (error.recovery == ModerationRecovery.reloadSubject ||
          error.recovery == ModerationRecovery.reloadAndConfirm) {
        unawaited(_bans.refresh());
      }
      return;
    }
    final alreadyApplied =
        (outcome! as CommunityFlowSucceeded).result.alreadyApplied;
    _showMessage(
      alreadyApplied ? '$label was not banned.' : 'Unbanned $label.',
    );
    if (replayed) {
      // The replayed request may predate a newer ban of the same account,
      // so only the server knows which bans it ended.
      unawaited(_bans.refresh());
      return;
    }
    for (final entry in _bans.items) {
      if (entry.subject == ban.subject && entry.active) {
        _bans.replaceItemById(
          entry.uri,
          (item) => CommunityBan(
            subject: item.subject,
            uri: item.uri,
            reason: item.reason,
            expiresAt: item.expiresAt,
            active: false,
          ),
        );
      }
    }
  }

  Future<void> _findAccount() async {
    final typed = _query.text.trim();
    final account = typed.startsWith('@') ? typed.substring(1) : typed;
    if (_finding || account.isEmpty) {
      return;
    }
    setState(() {
      _finding = true;
      _notFound = null;
    });
    final String did;
    final String label;
    try {
      if (account.startsWith('did:')) {
        did = account;
        final handle = await _profileHandle(account);
        label = handle == null ? account : '@$handle';
      } else {
        did = await _apiService.resolveHandle(handle: account);
        label = '@$account';
      }
    } on Object catch (error) {
      if (!_isCurrentSession) {
        return;
      }
      final notFound =
          error is NotFoundException ||
          (error is ApiException && error.statusCode == 400);
      setState(() {
        _finding = false;
        if (notFound) {
          _notFound = account;
        }
      });
      if (!notFound) {
        debugPrint('Account lookup failed: ${error.runtimeType}');
        _showMessage(
          const ModerationError(ModerationErrorCode.moderationUnavailable)
              .message,
        );
      }
      return;
    }
    if (!mounted || _authority.sessionKey != _sessionKey) {
      return;
    }
    setState(() => _finding = false);
    // Otherwise the field takes focus back when the sheet closes and the
    // keyboard opens over the list.
    _queryFocus.unfocus();
    final banned = await runCommunityBan(
      context,
      communityDid: widget.communityDid,
      accountDid: did,
      accountLabel: label,
      // Also runs for a ban the subject's state refused; reading the
      // capabilities again then costs one community read.
      reloadSubject: _reloadAfterRefusal,
    );
    if (!banned || !_isCurrentSession) {
      return;
    }
    _query.clear();
    await _bans.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ModToolsPanel(
      title: 'Banned accounts',
      icon: Icons.block_rounded,
      accentColor: palette.error,
      children: [
        if (widget.canBan && _forbiddenRead == null) ...[
          _buildBanField(palette),
          const SizedBox(height: 14),
        ],
        ..._buildList(context, palette),
      ],
    );
  }

  Widget _buildBanField(CovesPalette palette) {
    final notFound = _notFound;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ModToolsAccountInput(
          controller: _query,
          focusNode: _queryFocus,
          label: 'Ban an account',
          hintText: 'Handle or DID',
          buttonLabel: 'Find account',
          prefixIcon: Icons.person_search_outlined,
          textInputAction: TextInputAction.search,
          accentColor: palette.error,
          busy: _finding,
          onSubmit: _finding ? null : _findAccount,
        ),
        if (notFound != null)
          ModToolsInlineError(message: 'No account found for $notFound.'),
      ],
    );
  }

  List<Widget> _buildList(BuildContext context, CovesPalette palette) {
    final noteStyle = TextStyle(fontSize: 14, color: palette.textSecondary);
    final spinner = Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(child: CircularProgressIndicator(color: palette.primary)),
    );
    if (_forbiddenRead != null) {
      return const [
        ModToolsEmptyState(
          icon: Icons.lock_outline_rounded,
          message:
              "You no longer have access to this community's moderator area.",
        ),
      ];
    }
    if (_bans.isLoading) {
      return [spinner];
    }
    if (_bans.error != null) {
      return [
        Text(_bansUnavailable, style: noteStyle),
        const SizedBox(height: 10),
        OutlinedButton(
          style: modToolsOutlinedButtonStyle(context),
          onPressed: _bans.retry,
          child: const Text('Retry'),
        ),
      ];
    }
    final bans = _bans.items;
    if (bans.isEmpty) {
      return [
        ModToolsEmptyState(
          icon: Icons.check_circle_outline_rounded,
          iconColor: palette.link,
          message: 'No banned accounts.',
        ),
      ];
    }
    return [
      for (var i = 0; i < bans.length; i++)
        _buildRow(bans[i], palette, isLast: i == bans.length - 1),
      if (_bans.isLoadingMore)
        spinner
      else if (_bans.loadMoreError != null) ...[
        const SizedBox(height: 12),
        Text(_bansUnavailable, style: noteStyle),
        const SizedBox(height: 8),
        OutlinedButton(
          style: modToolsOutlinedButtonStyle(context),
          onPressed: _bans.retryLoadMore,
          child: const Text('Retry'),
        ),
      ] else if (_bans.hasMore) ...[
        const SizedBox(height: 12),
        Center(
          child: OutlinedButton(
            style: modToolsOutlinedButtonStyle(context),
            onPressed: _bans.loadMore,
            child: const Text('Load more'),
          ),
        ),
      ],
    ];
  }

  Widget _buildRow(
    CommunityBan ban,
    CovesPalette palette, {
    bool isLast = false,
  }) {
    final reason = ban.reason;
    final expiresAt = ban.expiresAt;
    final detailStyle = TextStyle(fontSize: 13, color: palette.textSecondary);
    // One node per row reading its texts, with its Unban button as a child
    // node.
    return Semantics(
      key: ValueKey(ban.uri),
      container: true,
      child: ModToolsItemCard(
        margin: EdgeInsets.only(bottom: isLast ? 0 : 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _label(ban.subject),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  if (reason != null && reason.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text('Reason: $reason', style: detailStyle),
                  ],
                  const SizedBox(height: 6),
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
                          expiresAt == null
                              ? 'Permanent'
                              : 'Ends ${formatCommunityBanDate(expiresAt)}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.textMeta,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                ModToolsBadge(
                  label: ban.active ? 'In force' : 'Ended',
                  color: ban.active ? palette.error : palette.textMeta,
                  backgroundColor: ban.active
                      ? null
                      : palette.border.withValues(alpha: 0.45),
                  borderColor: ban.active ? null : palette.border,
                ),
                if (ban.active && widget.canUnban) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    style: modToolsActionButtonStyle(foreground: palette.link),
                    onPressed: _unbanning.contains(ban.uri)
                        ? null
                        : () => _unban(ban),
                    child: const Text('Unban'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Confirms an unban of [accountLabel]. Belongs to the session open when it
/// was shown: it closes, answering nothing, when the session changes.
class _UnbanDialog extends StatefulWidget {
  const _UnbanDialog({required this.authority, required this.accountLabel});

  final ViewerAuthorityProvider authority;
  final String accountLabel;

  @override
  State<_UnbanDialog> createState() => _UnbanDialogState();
}

class _UnbanDialogState extends State<_UnbanDialog> {
  late final Object? _sessionKey;
  bool _sessionEnded = false;

  @override
  void initState() {
    super.initState();
    _sessionKey = widget.authority.sessionKey;
    widget.authority.addListener(_onAuthorityChanged);
  }

  void _onAuthorityChanged() {
    if (_sessionEnded || widget.authority.sessionKey == _sessionKey) {
      return;
    }
    _sessionEnded = true;
    // A dialog already closing has left the top of the stack; popping now
    // would close the route it was opened from instead.
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop(false);
    }
  }

  @override
  void dispose() {
    widget.authority.removeListener(_onAuthorityChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = widget.accountLabel;
    return AlertDialog(
      backgroundColor: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.border),
      ),
      title: Text(
        'Unban $label?',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: palette.textPrimary,
        ),
      ),
      content: Text(
        '$label will be able to take part in this community again.',
        style: TextStyle(fontSize: 14, color: palette.textSecondary),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: palette.textSecondary),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          style: modToolsActionButtonStyle(foreground: palette.link),
          onPressed: _sessionEnded
              ? null
              : () => Navigator.of(context).pop(true),
          child: const Text('Unban'),
        ),
      ],
    );
  }
}
