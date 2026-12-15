import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../models/community_moderation.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_moderation_flow.dart';
import '../../services/coves_api_service.dart';
import '../../services/moderation_errors.dart';
import '../../theme/coves_palette.dart';
import '../../utils/cursor_pagination_controller.dart';
import '../../utils/date_time_utils.dart';
import '../app_snack_bar.dart';
import '../moderation/community_failure_decision.dart';
import '../moderation/community_removal_sheet.dart';
import '../moderation/community_restore_sheet.dart';
import '../moderation/moderation_action_sheet.dart';
import '../moderation/post_community_tools.dart';
import 'community_appeal_entry.dart';
import 'mod_tools_section.dart';

const String _reportsUnavailable = 'The reports could not be loaded.';
const String _reportsForbidden =
    "You no longer have access to this community's reports.";

/// The Reports section of the Mod tools screen: the community's open report
/// queue, a page at a time behind a Load more footer, with Remove on items
/// the server served and Dismiss on every report entry, and Grant and Deny
/// on every appeal entry. Once every loaded entry has been dropped, the
/// next page loads by itself.
///
/// Belongs to the session open when it was built: its owner keys it by
/// community and session, and answers landing after the session changed are
/// dropped.
class CommunityReportsSection extends StatefulWidget {
  const CommunityReportsSection({
    required this.communityDid,
    required this.onCapabilitiesStale,
    super.key,
  });

  final String communityDid;

  /// Called when the server refused the viewer the reports (Forbidden).
  final VoidCallback onCapabilitiesStale;

  @override
  State<CommunityReportsSection> createState() =>
      _CommunityReportsSectionState();
}

class _CommunityReportsSectionState extends State<CommunityReportsSection>
    with AutomaticKeepAliveClientMixin {
  late final CovesApiService _apiService;
  late final ViewerAuthorityProvider _authority;
  late final Object? _sessionKey;
  late final CursorPaginationController<ReportQueueEntry> _reports;

  /// The Forbidden reports read last reported through
  /// [CommunityReportsSection.onCapabilitiesStale].
  Object? _reportedForbidden;

  /// The next-page failure last shown in a snackbar.
  Object? _reportedLoadMoreError;

  @override
  void initState() {
    super.initState();
    _apiService = context.read<CovesApiService>();
    _authority = context.read<ViewerAuthorityProvider>();
    _sessionKey = _authority.sessionKey;
    _reports = CursorPaginationController<ReportQueueEntry>(
      fetchPage: (cursor) async {
        final page = await _apiService.listReports(
          community: widget.communityDid,
          cursor: cursor,
        );
        return CursorPage(items: page.reports, cursor: page.cursor);
      },
      idOf: _entryId,
      sessionKeyOf: () => _authority.sessionKey,
      errorMapper: (_) => _reportsUnavailable,
      // Malformed entries are skipped, so a page can arrive empty mid-queue.
      followCursorPastEmptyPages: true,
      onUnexpectedError: (error, stackTrace) {
        if (error is! ApiException) {
          unawaited(Sentry.captureException(error, stackTrace: stackTrace));
        }
      },
    );
    _reports.addListener(_onReportsChanged);
    unawaited(_reports.refresh());
  }

  @override
  void dispose() {
    _reports
      ..removeListener(_onReportsChanged)
      ..dispose();
    super.dispose();
  }

  @override
  bool get wantKeepAlive => true;

  bool get _isCurrentSession => mounted && _authority.sessionKey == _sessionKey;

  /// A report entry and an appeal entry on the same subject are separate
  /// entries, so an appeal is identified by its appeal.
  static String _entryId(ReportQueueEntry entry) => switch (entry.appeal) {
    final appeal? => 'appeal:${appeal.appealId}',
    null => entry.subject,
  };

  static bool _isForbidden(Object? error) =>
      error is ApiException &&
      (error.errorCode == 'Forbidden' || error.statusCode == 403);

  Object? get _forbiddenRead {
    final first = _reports.errorCause;
    if (_isForbidden(first)) {
      return first;
    }
    final next = _reports.loadMoreErrorCause;
    return _isForbidden(next) ? next : null;
  }

  void _onReportsChanged() {
    if (!_isCurrentSession) {
      return;
    }
    final forbidden = _forbiddenRead;
    if (forbidden != null && !identical(forbidden, _reportedForbidden)) {
      _reportedForbidden = forbidden;
      widget.onCapabilitiesStale();
    }
    final nextPageFailure = _reports.loadMoreErrorCause;
    if (nextPageFailure != null &&
        forbidden == null &&
        !identical(nextPageFailure, _reportedLoadMoreError)) {
      _reportedLoadMoreError = nextPageFailure;
      _showMessage(_reportsUnavailable);
    }
    setState(() {});
  }

  void _showMessage(String message, {SnackBarKind kind = SnackBarKind.error}) {
    if (!_isCurrentSession) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(appSnackBar(message, kind: kind));
  }

  /// Reads the queue again, unless the session changed.
  Future<void> _refreshInSession() async {
    if (_isCurrentSession) {
      await _reports.refresh();
    }
  }

  void _drop(ReportQueueEntry entry) {
    if (!_isCurrentSession) {
      return;
    }
    _reports.removeById(_entryId(entry));
    // An emptied list shows nothing to act on: the next page loads by
    // itself.
    if (_reports.items.isEmpty && _reports.hasMore) {
      unawaited(_reports.loadMore());
    }
  }

  Future<void> _remove(ReportQueueEntry entry) async {
    final post = entry.post;
    if (post != null) {
      final sheet = prepareCommunityPostRemoval(
        context,
        shownPost: post,
        onRemoved: () => _drop(entry),
        onFailureReload: _refreshInSession,
      );
      await showModerationSheet<void>(context, (_) => sheet());
      return;
    }
    final commentUri = entry.comment!.uri;
    final flow = CommunityModerationFlow(_apiService, authority: _authority);
    await showModerationSheet<void>(
      context,
      (_) => CommunityRemovalSheet(
        authority: _authority,
        contentKind: CommunityContentKind.comment,
        onSubmit: (code, message) async {
          if (flow.retainedSubmission != null) {
            return (await flow.retry())!;
          }
          return flow.submitCommentRemoval(
            commentUri: commentUri,
            code: code,
            message: message,
          );
        },
        onResult: (outcome) async {
          if (outcome is CommunityFlowSucceeded) {
            _drop(entry);
            _showMessage(
              outcome.result.alreadyApplied
                  ? 'This comment was already removed from the community.'
                  : 'Comment removed from the community.',
              kind: outcome.result.alreadyApplied
                  ? SnackBarKind.info
                  : SnackBarKind.success,
            );
            return const ModerationSheetDecision();
          }
          return communityFailureDecision(
            outcome,
            showMessage: _showMessage,
            reloadPost: _refreshInSession,
          );
        },
      ),
    );
  }

  /// Grants the appeal [entry] by retracting the community's NSFW label
  /// from its subject; the subject URI alone is enough, so a subject served
  /// with no view can be granted too.
  Future<void> _grant(ReportQueueEntry entry) async {
    final contentKind = entry.subjectType == 'comment'
        ? CommunityContentKind.comment
        : CommunityContentKind.post;
    final noun = contentKind.noun;
    final flow = CommunityModerationFlow(_apiService, authority: _authority);
    await showModerationSheet<void>(
      context,
      (_) => CommunityRestoreSheet.labelRetraction(
        authority: _authority,
        contentKind: contentKind,
        onSubmit: () async {
          // The flow retains a request only after an ambiguous failure.
          if (flow.retainedSubmission != null) {
            return (await flow.retry())!;
          }
          return flow.submitLabelRetraction(subject: entry.subject);
        },
        onResult: (outcome) async {
          if (outcome is CommunityFlowLabelRetracted) {
            _drop(entry);
            _showMessage(
              outcome.result.alreadyApplied
                  ? "This $noun's NSFW label was already removed."
                  : "Appeal granted. The $noun's NSFW label was removed.",
              kind: outcome.result.alreadyApplied
                  ? SnackBarKind.info
                  : SnackBarKind.success,
            );
            return const ModerationSheetDecision();
          }
          return communityFailureDecision(
            outcome,
            showMessage: _showMessage,
            reloadPost: _refreshInSession,
            errorMessage: (error) => error.labelMessage,
          );
        },
      ),
    );
  }

  Future<void> _dismiss(ReportQueueEntry entry) async {
    final flow = CommunityModerationFlow(_apiService, authority: _authority);
    await showModerationSheet<void>(
      context,
      (_) => CommunityRestoreSheet.confirmation(
        authority: _authority,
        title: 'Dismiss these reports?',
        body: 'The open reports on this item are closed. The item stays up.',
        confirmLabel: 'Dismiss',
        failureMessage: "Couldn't dismiss these reports. Try again.",
        diagnosticLabel: 'dismissing reports',
        onSubmit: () async {
          // The flow retains a request only after an ambiguous failure.
          if (flow.retainedSubmission != null) {
            return (await flow.retry())!;
          }
          return flow.submitReportDismissal(
            communityDid: widget.communityDid,
            subject: entry.subject,
          );
        },
        onResult: (outcome) async {
          if (!_isCurrentSession) {
            return const ModerationSheetDecision();
          }
          final error = switch (outcome) {
            CommunityFlowReportsDismissed() => null,
            CommunityFlowPreflightFailed(:final error) => error,
            CommunityFlowMutationFailed(:final error) => error,
            _ => null,
          };
          if (outcome is CommunityFlowReportsDismissed) {
            _drop(entry);
            _showMessage('Reports dismissed.', kind: SnackBarKind.success);
            return const ModerationSheetDecision();
          }
          if (error == null) {
            return const ModerationSheetDecision();
          }
          if (error.code == ModerationErrorCode.forbidden) {
            _showMessage(_reportsForbidden);
            widget.onCapabilitiesStale();
            return const ModerationSheetDecision();
          }
          if (error.recovery == ModerationRecovery.reloadSubject) {
            _showMessage(error.message);
            await _refreshInSession();
            return const ModerationSheetDecision();
          }
          return ModerationSheetDecision(
            close: false,
            failureMessage: switch (error.code) {
              ModerationErrorCode.idempotencyConflict =>
                'This request conflicted with an earlier one. Try again.',
              ModerationErrorCode.rateLimitExceeded =>
                'Too many requests. Try again later.',
              _ => error.message,
            },
            retryLocked: error.recovery == ModerationRecovery.ambiguousRetry,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final palette = context.palette;
    return ModToolsPanel(
      title: 'Reports',
      icon: Icons.outlined_flag_rounded,
      accentColor: palette.accent,
      children: [..._buildList(context, palette)],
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
          message: _reportsForbidden,
        ),
      ];
    }
    if (_reports.isLoading) {
      return [spinner];
    }
    if (_reports.error != null) {
      return [
        Text(_reportsUnavailable, style: noteStyle),
        const SizedBox(height: 10),
        OutlinedButton(
          style: modToolsOutlinedButtonStyle(context),
          onPressed: _reports.retry,
          child: const Text('Retry'),
        ),
      ];
    }
    final entries = _reports.items;
    return [
      if (entries.isEmpty && !_reports.hasMore)
        ModToolsEmptyState(
          icon: Icons.verified_outlined,
          iconColor: palette.link,
          message: 'No open reports.',
        ),
      for (final (i, entry) in entries.indexed)
        if (entry.appeal != null)
          CommunityAppealEntry(
            key: ValueKey(_entryId(entry)),
            entry: entry,
            subject: _QueueSubject(entry: entry, accentColor: palette.warning),
            isLast: i == entries.length - 1,
            onGrant: () => _grant(entry),
            onDecided: (message, kind) {
              _drop(entry);
              _showMessage(message, kind: kind);
            },
            onAccessLost: widget.onCapabilitiesStale,
          )
        else
          _ReportEntry(
            key: ValueKey(_entryId(entry)),
            entry: entry,
            isLast: i == entries.length - 1,
            onRemove: () => _remove(entry),
            onDismiss: () => _dismiss(entry),
          ),
      if (_reports.isLoadingMore)
        spinner
      else if (_reports.loadMoreError != null) ...[
        const SizedBox(height: 12),
        OutlinedButton(
          style: modToolsOutlinedButtonStyle(context),
          onPressed: _reports.retryLoadMore,
          child: const Text('Retry'),
        ),
      ] else if (_reports.hasMore) ...[
        const SizedBox(height: 12),
        Center(
          child: OutlinedButton(
            style: modToolsOutlinedButtonStyle(context),
            onPressed: _reports.loadMore,
            child: const Text('Load more'),
          ),
        ),
      ],
    ];
  }
}

/// The subject of a queue entry: its preview text and author in an inset
/// card that opens the item when tapped, or why it cannot be shown.
class _QueueSubject extends StatelessWidget {
  const _QueueSubject({required this.entry, this.accentColor});

  final ReportQueueEntry entry;

  /// The stripe on the preview card's leading edge.
  final Color? accentColor;

  /// The item's preview text, author handle and route; null when the server
  /// served no showable view.
  ({String text, String? handle, String route})? get _item {
    final post = entry.post;
    if (post != null) {
      final title = post.record?.title?.trim() ?? '';
      final content = post.record?.content?.trim() ?? '';
      return (
        text: title.isNotEmpty
            ? title
            : content.isNotEmpty
            ? content
            : 'Post with no text',
        handle: post.author.handle,
        route: '/post/${Uri.encodeComponent(post.uri)}',
      );
    }
    final comment = entry.comment;
    if (comment != null && !comment.isDeleted) {
      final content = comment.record?.content.trim() ?? '';
      return (
        text: content.isNotEmpty ? content : 'Comment with no text',
        handle: comment.author?.handle,
        route:
            '/post/${Uri.encodeComponent(comment.post.uri)}'
            '?comment=${Uri.encodeQueryComponent(comment.uri)}',
      );
    }
    return null;
  }

  String get _stateText =>
      switch ((entry.subjectType, entry.postState, entry.commentState)) {
        ('post', 'blocked', _) ||
        ('comment', _, 'blocked') => 'You blocked this author.',
        ('post', 'removed', _) => 'Removed by the community.',
        ('post', 'moderated', _) => 'Removed by Coves moderators.',
        ('post', 'notFound', _) => 'This post is not available.',
        _ => 'This item cannot be shown.',
      };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final effectiveAccent = accentColor ?? palette.accent;
    final detailStyle = TextStyle(fontSize: 13, color: palette.textSecondary);
    final item = _item;
    if (item == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: palette.recessed,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: palette.hairline),
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(
                Icons.visibility_off_outlined,
                size: 16,
                color: palette.textMeta,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(_stateText, style: detailStyle)),
          ],
        ),
      );
    }
    return Material(
      color: palette.recessed,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: palette.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          // Keep the keyboard closed when returning to the reports.
          FocusManager.instance.primaryFocus?.unfocus();
          context.push(item.route);
        },
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: effectiveAccent.withValues(alpha: 0.65),
                width: 3,
              ),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.text,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                        color: palette.textPrimary,
                      ),
                    ),
                    if (item.handle != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        '@${item.handle}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.textMeta,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              ExcludeSemantics(
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: palette.textMeta,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One report entry: the reported item (or why it cannot be shown), its
/// reasons, report count and last report, and its actions.
class _ReportEntry extends StatelessWidget {
  const _ReportEntry({
    required this.entry,
    required this.onRemove,
    required this.onDismiss,
    this.isLast = false,
    super.key,
  });

  final ReportQueueEntry entry;
  final VoidCallback onRemove;
  final VoidCallback onDismiss;
  final bool isLast;

  static const _reasonLabels = {
    'spam': 'Spam',
    'harassment': 'Harassment',
    'doxing': 'Doxing',
    'other': 'Other',
  };

  /// Whether the server served a view of the item to remove.
  bool get _hasItem =>
      entry.post != null ||
      (entry.comment != null && !entry.comment!.isDeleted);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final reasons = {
      for (final reason in entry.reasons)
        _reasonLabels[reason] ?? 'Other reason',
    };
    final count = entry.reportCount;
    // One node per entry reading its texts, with its buttons as children.
    return Semantics(
      container: true,
      child: ModToolsItemCard(
        padding: const EdgeInsets.all(14),
        margin: EdgeInsets.only(bottom: isLast ? 0 : 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _QueueSubject(entry: entry),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final reason in reasons)
                  ModToolsBadge(
                    label: reason,
                    color: palette.accent,
                    backgroundColor: palette.accent.withValues(alpha: 0.12),
                    borderColor: palette.accent.withValues(alpha: 0.28),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        Icons.flag_outlined,
                        size: 14,
                        color: palette.accent,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      count == 1 ? '1 report' : '$count reports',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
                Text(
                  'Last reported '
                  '${DateTimeUtils.formatTimeAgo(entry.lastReportedAt)}',
                  style: TextStyle(fontSize: 12, color: palette.textMeta),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 10),
              child: Divider(
                height: 1,
                thickness: 1,
                color: palette.border.withValues(alpha: 0.6),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: onDismiss,
                    style: modToolsActionButtonStyle(
                      foreground: palette.textSecondary,
                      background: palette.recessed,
                      borderColor: palette.border,
                    ),
                    child: const Text('Dismiss'),
                  ),
                  if (_hasItem)
                    TextButton(
                      onPressed: onRemove,
                      style: modToolsActionButtonStyle(
                        foreground: palette.error,
                      ),
                      child: const Text('Remove'),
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
