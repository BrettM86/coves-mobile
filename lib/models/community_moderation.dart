// Community moderation models for social.coves.moderation.getCommunityState
// and the social.coves.community moderation procedures.

import 'package:flutter/foundation.dart';

import 'comment.dart';
import 'community.dart';
import 'post.dart';

enum CommunityModerationKind { post, comment, account, roster, unknown }

enum CommunityPostStatus {
  none,
  pending,
  accepted,
  pendingReacceptance,
  rejected,
  removed,
  unknown,
}

class CommunityModerationState {
  const CommunityModerationState({
    required this.community,
    required this.subject,
    required this.kind,
    required this.version,
    this.postStatus,
    this.commentRemoved,
    this.ban,
    this.roster,
  });

  /// Throws [FormatException] when a required field is missing or has the
  /// wrong type.
  factory CommunityModerationState.fromJson(Map<String, dynamic> json) {
    final post = json['post'];
    final comment = json['comment'];
    final ban = json['ban'];
    if (ban != null && ban is! Map<String, dynamic>) {
      throw const FormatException('ban must be an object');
    }
    final roster = json['roster'];
    if (roster != null && roster is! Map<String, dynamic>) {
      throw const FormatException('roster must be an object');
    }
    return CommunityModerationState(
      community: _requiredString(json, 'community'),
      subject: _requiredString(json, 'subject'),
      kind: _parseKind(json['kind']),
      version: _requiredInteger(json, 'version'),
      postStatus: post is Map<String, dynamic>
          ? _parsePostStatus(post['status'])
          : null,
      commentRemoved: comment is Map<String, dynamic>
          ? _requiredBoolean(comment, 'removed')
          : null,
      ban: ban is Map<String, dynamic> ? CommunityBanState.fromJson(ban) : null,
      roster: roster is Map<String, dynamic>
          ? CommunityRosterState.fromJson(roster)
          : null,
    );
  }

  final String community;
  final String subject;
  final CommunityModerationKind kind;
  final int version;
  final CommunityPostStatus? postStatus;

  /// Whether the community removed the comment; null when the subject is not
  /// a comment (the response carries no `comment` object).
  final bool? commentRemoved;

  /// The account's active ban in the community; null when not banned or the
  /// subject is not an account.
  final CommunityBanState? ban;

  /// The community roster; null unless the response carries `roster`.
  final CommunityRosterState? roster;
}

/// The roster of a roster-kind getCommunityState.
class CommunityRosterState {
  const CommunityRosterState({this.owner, required this.moderators});

  /// Throws [FormatException] when `moderators` is missing or not a list, or
  /// a holder has no string `did`.
  factory CommunityRosterState.fromJson(Map<String, dynamic> json) {
    final owner = json['owner'];
    if (owner != null && owner is! Map<String, dynamic>) {
      throw const FormatException('owner must be an object');
    }
    final moderators = json['moderators'];
    if (moderators is! List) {
      throw const FormatException('moderators must be a list');
    }
    return CommunityRosterState(
      owner: owner is Map<String, dynamic>
          ? _requiredString(owner, 'did')
          : null,
      moderators: [
        for (final moderator in moderators)
          if (moderator is Map<String, dynamic>)
            _requiredString(moderator, 'did')
          else
            throw const FormatException('moderator must be an object'),
      ],
    );
  }

  /// The owner's DID; null when the community has no owner.
  final String? owner;

  /// The moderators' DIDs.
  final List<String> moderators;

  bool get ownerless => owner == null;
}

/// The output of inviteModerator and offerOwnership.
class CommunityInvitationResult {
  CommunityInvitationResult({required this.invitation, required this.version});

  /// Throws [FormatException] when the invitation is missing or malformed,
  /// or `version` is not an integer.
  factory CommunityInvitationResult.fromJson(Map<String, dynamic> json) {
    final invitation = json['invitation'];
    final parsed = invitation is Map<String, dynamic>
        ? InvitationView.tryFromJson(invitation)
        : null;
    if (parsed == null) {
      throw const FormatException('invitation must be an invitation view');
    }
    return CommunityInvitationResult(
      invitation: parsed,
      version: _requiredInteger(json, 'version'),
    );
  }

  final InvitationView invitation;
  final int version;
}

class CommunityBanState {
  const CommunityBanState({
    this.reason,
    this.expiresAt,
    required this.recordUri,
  });

  /// Throws [FormatException] when `recordUri` is missing or not a string.
  factory CommunityBanState.fromJson(Map<String, dynamic> json) {
    final reason = json['reason'];
    final expiresAt = json['expiresAt'];
    return CommunityBanState(
      reason: reason is String ? reason : null,
      expiresAt: expiresAt is String ? expiresAt : null,
      recordUri: _requiredString(json, 'recordUri'),
    );
  }

  final String? reason;
  final String? expiresAt;
  final String recordUri;
}

enum CommunityBanDuration {
  days3,
  days7,
  days30,
  days90,
  days365,
  permanent;

  static const CommunityBanDuration defaultDuration = days7;

  /// Length in days; null for a permanent ban.
  int? get days => switch (this) {
    days3 => 3,
    days7 => 7,
    days30 => 30,
    days90 => 90,
    days365 => 365,
    permanent => null,
  };

  String get label {
    final count = days;
    return count == null ? 'Permanent' : '$count days';
  }

  /// The ban's `expiresAt` for a ban starting at [now]: UTC, whole seconds,
  /// `YYYY-MM-DDTHH:MM:SSZ`. Null for a permanent ban (no expiry is sent).
  String? expiresAtFrom(DateTime now) {
    final count = days;
    if (count == null) {
      return null;
    }
    final expires = now.toUtc().add(Duration(days: count));
    final whole = DateTime.utc(
      expires.year,
      expires.month,
      expires.day,
      expires.hour,
      expires.minute,
      expires.second,
    );
    return '${whole.toIso8601String().split('.').first}Z';
  }
}

class CommunityMutationResult {
  const CommunityMutationResult({
    required this.uri,
    required this.version,
    this.actionId,
    required this.alreadyApplied,
  });

  /// Throws [FormatException] when a required field is missing or has the
  /// wrong type.
  factory CommunityMutationResult.fromJson(Map<String, dynamic> json) {
    final actionId = json['actionId'];
    final alreadyApplied = json['alreadyApplied'];
    if (alreadyApplied is! bool) {
      throw const FormatException('alreadyApplied must be a boolean');
    }
    return CommunityMutationResult(
      uri: _requiredString(json, 'uri'),
      version: _requiredInteger(json, 'version'),
      actionId: actionId is String ? actionId : null,
      alreadyApplied: alreadyApplied,
    );
  }

  final String uri;
  final int version;
  final String? actionId;
  final bool alreadyApplied;
}

/// One listBans item: a ban of the account [subject].
class CommunityBan {
  const CommunityBan({
    required this.subject,
    required this.uri,
    this.reason,
    this.expiresAt,
    required this.active,
  });

  final String subject;
  final String uri;
  final String? reason;

  /// When the ban ends (UTC); null for a permanent ban.
  final DateTime? expiresAt;
  final bool active;
}

/// One page of listBans.
class CommunityBansPage {
  const CommunityBansPage({required this.bans, this.cursor});

  /// Items missing `subject` or `uri`, or without a boolean `active`, are
  /// dropped and counted in a debug log. Throws [FormatException] when
  /// `bans` is missing or not a list.
  factory CommunityBansPage.fromJson(Map<String, dynamic> json) {
    final items = json['bans'];
    if (items is! List) {
      throw const FormatException('bans must be a list');
    }
    final cursor = json['cursor'];
    final bans = [
      for (final item in items)
        if (item is Map<String, dynamic> &&
            item['subject'] is String &&
            item['uri'] is String &&
            item['active'] is bool)
          CommunityBan(
            subject: item['subject'] as String,
            uri: item['uri'] as String,
            reason: item['reason'] is String ? item['reason'] as String : null,
            expiresAt: _optionalUtc(item['expiresAt']),
            active: item['active'] as bool,
          ),
    ];
    _logDroppedEntries('listBans', items.length, bans.length);
    return CommunityBansPage(
      bans: bans,
      cursor: cursor is String ? cursor : null,
    );
  }

  final List<CommunityBan> bans;
  final String? cursor;
}

/// An invitation to a role in a community, as listViewerInvitations serves it.
class InvitationView {
  InvitationView({
    required this.id,
    required this.community,
    required this.subject,
    required this.role,
    required this.inviter,
    required this.createdAt,
    required this.expiresAt,
  });

  /// Null when `id` or `community` is missing, or any other field is
  /// missing or malformed (including a role the app does not know).
  static InvitationView? tryFromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final community = json['community'];
    final subject = json['subject'];
    final inviter = json['inviter'];
    final role = switch (json['role']) {
      'owner' => CommunityRole.owner,
      'moderator' => CommunityRole.moderator,
      _ => null,
    };
    final createdAt = _optionalUtc(json['createdAt']);
    final expiresAt = _optionalUtc(json['expiresAt']);
    if (id is! String ||
        community is! String ||
        subject is! String ||
        inviter is! String ||
        role == null ||
        createdAt == null ||
        expiresAt == null) {
      return null;
    }
    return InvitationView(
      id: id,
      community: community,
      subject: subject,
      role: role,
      inviter: inviter,
      createdAt: createdAt,
      expiresAt: expiresAt,
    );
  }

  final String id;
  final String community;
  final String subject;
  final CommunityRole role;
  final String inviter;
  final DateTime createdAt;
  final DateTime expiresAt;
}

/// One listViewerInvitations item: the invitation and the roster version to
/// answer it at.
class ViewerInvitation {
  ViewerInvitation({required this.invitation, required this.rosterVersion});

  final InvitationView invitation;
  final int rosterVersion;
}

class ViewerInvitationsResponse {
  ViewerInvitationsResponse({required this.invitations});

  /// Items without a well-formed invitation are dropped and counted in a
  /// debug log. Throws [FormatException] when `invitations` is missing or
  /// not a list, or a well-formed invitation has no integer rosterVersion
  /// (dropping it would read as an invitation that is no longer open).
  factory ViewerInvitationsResponse.fromJson(Map<String, dynamic> json) {
    final items = json['invitations'];
    if (items is! List) {
      throw const FormatException('invitations must be a list');
    }
    final invitations = <ViewerInvitation>[];
    for (final item in items) {
      if (item is! Map<String, dynamic>) {
        continue;
      }
      final invitationJson = item['invitation'];
      final invitation = invitationJson is Map<String, dynamic>
          ? InvitationView.tryFromJson(invitationJson)
          : null;
      if (invitation == null) {
        continue;
      }
      invitations.add(
        ViewerInvitation(
          invitation: invitation,
          rosterVersion: _requiredInteger(item, 'rosterVersion'),
        ),
      );
    }
    _logDroppedEntries(
      'listViewerInvitations',
      items.length,
      invitations.length,
    );
    return ViewerInvitationsResponse(invitations: invitations);
  }

  final List<ViewerInvitation> invitations;
}

/// The output of a roster procedure such as acceptInvitation.
class RosterMutationResult {
  const RosterMutationResult({
    required this.community,
    required this.subject,
    required this.version,
  });

  /// Throws [FormatException] when a field is missing or has the wrong type.
  factory RosterMutationResult.fromJson(Map<String, dynamic> json) =>
      RosterMutationResult(
        community: _requiredString(json, 'community'),
        subject: _requiredString(json, 'subject'),
        version: _requiredInteger(json, 'version'),
      );

  final String community;
  final String subject;
  final int version;
}

/// Whether a listReports item groups a subject's open reports or is an open
/// appeal of the community's content label.
enum ReportQueueEntryType { report, appeal }

/// An open appeal of the community's content label, as listReports serves it.
class CommunityAppealView {
  const CommunityAppealView({
    required this.appealId,
    required this.appellant,
    this.reason,
    required this.createdAt,
  });

  /// Null when a required field is missing or has the wrong type, or the
  /// date does not parse.
  static CommunityAppealView? tryFromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final appealId = json['appealId'];
    final appellant = json['appellant'];
    final reason = json['reason'];
    final createdAt = _optionalUtc(json['createdAt']);
    if (appealId is! String ||
        appellant is! String ||
        (reason != null && reason is! String) ||
        createdAt == null) {
      return null;
    }
    return CommunityAppealView(
      appealId: appealId,
      appellant: appellant,
      reason: reason as String?,
      createdAt: createdAt,
    );
  }

  final String appealId;
  final String appellant;
  final String? reason;
  final DateTime createdAt;
}

/// The output of denyAppeal.
class CommunityAppealDenial {
  const CommunityAppealDenial({
    required this.appealId,
    required this.status,
    required this.outcome,
    required this.resolvedAt,
  });

  /// Throws [FormatException] when a required field is missing or has the
  /// wrong type, or the date does not parse.
  factory CommunityAppealDenial.fromJson(Map<String, dynamic> json) {
    final resolvedAt = _optionalUtc(json['resolvedAt']);
    if (resolvedAt == null) {
      throw const FormatException('resolvedAt must be a datetime');
    }
    return CommunityAppealDenial(
      appealId: _requiredString(json, 'appealId'),
      status: _requiredString(json, 'status'),
      outcome: _requiredString(json, 'outcome'),
      resolvedAt: resolvedAt,
    );
  }

  final String appealId;
  final String status;
  final String outcome;
  final DateTime resolvedAt;
}

/// One listReports item: the open reports on one subject, or an open appeal
/// of the community's content label on it.
class ReportQueueEntry {
  const ReportQueueEntry({
    this.entryType = ReportQueueEntryType.report,
    this.appeal,
    required this.subject,
    required this.subjectType,
    this.post,
    this.postState,
    this.comment,
    this.commentState,
    required this.reasons,
    required this.reportCount,
    required this.firstReportedAt,
    required this.lastReportedAt,
  });

  /// Null when a required field is missing or has the wrong type, a date
  /// does not parse, the entry type is unknown, or an appeal entry has no
  /// well-formed appeal. A served post or comment view that does not parse
  /// leaves the entry without that preview.
  static ReportQueueEntry? tryFromJson(Map<String, dynamic> json) {
    final ReportQueueEntryType entryType;
    CommunityAppealView? appeal;
    switch (json['entryType']) {
      // An entry without a type predates appeals: it is a report entry.
      case null || 'report':
        entryType = ReportQueueEntryType.report;
      case 'appeal':
        entryType = ReportQueueEntryType.appeal;
        appeal = CommunityAppealView.tryFromJson(json['appeal']);
        if (appeal == null) {
          return null;
        }
      default:
        return null;
    }
    final subject = json['subject'];
    final subjectType = json['subjectType'];
    final reasons = json['reasons'];
    final reportCount = json['reportCount'];
    final firstReportedAt = _optionalUtc(json['firstReportedAt']);
    final lastReportedAt = _optionalUtc(json['lastReportedAt']);
    final postState = json['postState'];
    final commentState = json['commentState'];
    if (subject is! String ||
        subjectType is! String ||
        reasons is! List ||
        reasons.any((reason) => reason is! String) ||
        reportCount is! int ||
        firstReportedAt == null ||
        lastReportedAt == null ||
        (postState != null && postState is! String) ||
        (commentState != null && commentState is! String)) {
      return null;
    }
    return ReportQueueEntry(
      entryType: entryType,
      appeal: appeal,
      subject: subject,
      subjectType: subjectType,
      post: _optionalView(json['post'], PostView.fromJson),
      postState: postState as String?,
      comment: _optionalView(json['comment'], CommentView.fromJson),
      commentState: commentState as String?,
      reasons: List.unmodifiable(reasons.cast<String>()),
      reportCount: reportCount,
      firstReportedAt: firstReportedAt,
      lastReportedAt: lastReportedAt,
    );
  }

  /// Null when [value] is absent, not an object, or does not parse.
  static T? _optionalView<T>(
    Object? value,
    T Function(Map<String, dynamic>) parse,
  ) {
    if (value is! Map<String, dynamic>) {
      return null;
    }
    try {
      return parse(value);
    } on FormatException {
      return null;
      // A served view of the wrong shape throws TypeError from its parse.
      // ignore: avoid_catching_errors
    } on TypeError {
      return null;
    }
  }

  final ReportQueueEntryType entryType;
  final CommunityAppealView? appeal;

  /// How an appeal entry names its appellant: the handle of the served
  /// post or comment author when that author is the appellant, else the
  /// appellant DID. Null on a report entry.
  String? get appellantLabel {
    final appellant = appeal?.appellant;
    if (appellant == null) {
      return null;
    }
    final author = post?.author ?? comment?.author;
    return author != null && author.did == appellant
        ? author.handle
        : appellant;
  }

  final String subject;
  final String subjectType;
  final PostView? post;
  final String? postState;
  final CommentView? comment;
  final String? commentState;
  final List<String> reasons;
  final int reportCount;
  final DateTime firstReportedAt;
  final DateTime lastReportedAt;
}

/// One page of listReports.
class CommunityReportsPage {
  const CommunityReportsPage({required this.reports, this.cursor});

  /// Malformed entries are dropped and counted in a debug log. Throws
  /// [FormatException] when `reports` is missing or not a list.
  factory CommunityReportsPage.fromJson(Map<String, dynamic> json) {
    final items = json['reports'];
    if (items is! List) {
      throw const FormatException('reports must be a list');
    }
    final cursor = json['cursor'];
    final reports = [
      for (final item in items)
        if (item is Map<String, dynamic>) ?ReportQueueEntry.tryFromJson(item),
    ];
    _logDroppedEntries('listReports', items.length, reports.length);
    return CommunityReportsPage(
      reports: reports,
      cursor: cursor is String ? cursor : null,
    );
  }

  final List<ReportQueueEntry> reports;
  final String? cursor;
}

enum CommunityRemovalCode {
  ruleViolation,
  spam,
  offTopic,
  illegalContent,
  harassment,
  doxing,
  moderatorDiscretion,
  authorBanned,
  unknown,
}

extension CommunityRemovalCodeWire on CommunityRemovalCode {
  String? get wireToken => switch (this) {
    CommunityRemovalCode.ruleViolation => 'rule-violation',
    CommunityRemovalCode.spam => 'spam',
    CommunityRemovalCode.offTopic => 'off-topic',
    CommunityRemovalCode.illegalContent => 'illegal-content',
    CommunityRemovalCode.harassment => 'harassment',
    CommunityRemovalCode.doxing => 'doxing',
    CommunityRemovalCode.moderatorDiscretion => 'moderator-discretion',
    CommunityRemovalCode.authorBanned => 'author-banned',
    CommunityRemovalCode.unknown => null,
  };
}

CommunityRemovalCode parseCommunityRemovalCode(String? token) {
  for (final code in CommunityRemovalCode.values) {
    if (code.wireToken != null && code.wireToken == token) {
      return code;
    }
  }
  return CommunityRemovalCode.unknown;
}

/// The codes a moderator can choose, in the web client's order.
/// `author-banned` is written by the ban flow, never offered for a removal.
const List<CommunityRemovalCode> offeredCommunityRemovalCodes = [
  CommunityRemovalCode.ruleViolation,
  CommunityRemovalCode.spam,
  CommunityRemovalCode.offTopic,
  CommunityRemovalCode.illegalContent,
  CommunityRemovalCode.harassment,
  CommunityRemovalCode.doxing,
  CommunityRemovalCode.moderatorDiscretion,
];

enum CommunityModerationCapability {
  remove,
  restore,
  banAuthor,
  label,
  retractLabel,
}

/// Parses the viewer's community moderation capabilities. Unknown tokens are
/// skipped; anything other than a list yields no capabilities.
Set<CommunityModerationCapability> parseCommunityModerationCapabilities(
  Object? json,
) {
  if (json is! List) {
    return const {};
  }
  return {
    for (final token in json)
      if (token == 'remove')
        CommunityModerationCapability.remove
      else if (token == 'restore')
        CommunityModerationCapability.restore
      else if (token == 'ban-author')
        CommunityModerationCapability.banAuthor
      else if (token == 'label')
        CommunityModerationCapability.label
      else if (token == 'retract-label')
        CommunityModerationCapability.retractLabel,
  };
}

CommunityModerationKind _parseKind(Object? token) => switch (token) {
  'post' => CommunityModerationKind.post,
  'comment' => CommunityModerationKind.comment,
  'account' => CommunityModerationKind.account,
  'roster' => CommunityModerationKind.roster,
  _ => CommunityModerationKind.unknown,
};

CommunityPostStatus _parsePostStatus(Object? token) => switch (token) {
  'none' => CommunityPostStatus.none,
  'pending' => CommunityPostStatus.pending,
  'accepted' => CommunityPostStatus.accepted,
  'pending_reacceptance' => CommunityPostStatus.pendingReacceptance,
  'rejected' => CommunityPostStatus.rejected,
  'removed' => CommunityPostStatus.removed,
  _ => CommunityPostStatus.unknown,
};

/// Debug-logs how many of [total] [list] entries were dropped as malformed.
/// Counts only: the entries carry DIDs and reasons.
void _logDroppedEntries(String list, int total, int kept) {
  if (kDebugMode && kept < total) {
    debugPrint('⚠️ $list dropped ${total - kept} of $total malformed entries');
  }
}

DateTime? _optionalUtc(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;

String _requiredString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String) {
    throw FormatException('$key must be a string');
  }
  return value;
}

bool _requiredBoolean(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! bool) {
    throw FormatException('$key must be a boolean');
  }
  return value;
}

int _requiredInteger(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! int) {
    throw FormatException('$key must be an integer');
  }
  return value;
}

/// The answer to social.coves.community.appealContentLabel.
class CommunityLabelAppealResult {
  const CommunityLabelAppealResult({
    required this.appealId,
    required this.createdAt,
  });

  factory CommunityLabelAppealResult.fromJson(Map<String, dynamic> json) =>
      CommunityLabelAppealResult(
        appealId: _requiredString(json, 'appealId'),
        createdAt: DateTime.parse(_requiredString(json, 'createdAt')),
      );

  final String appealId;
  final DateTime createdAt;
}
