import '../utils/moderation_copy.dart';
import '../utils/notification_timestamp.dart';
import '../utils/removal_copy.dart';
import 'moderation.dart';
import 'post.dart';

enum NotificationReason {
  postReply,
  commentReply,
  mention,
  upvote,

  /// Coves moderation labelled the viewer's post or comment NSFW.
  contentLabeled,

  /// A moderator resolved the viewer's appeal of an NSFW label; see
  /// [NotificationView.appealOutcome].
  appealResolved,

  /// The viewer was banned from a community.
  communityBanned,

  /// The viewer's community ban was lifted.
  communityUnbanned,

  /// A moderator or admin removed the viewer's post or comment.
  contentRemoved,

  /// A moderator or admin lifted the removal of the viewer's post or comment.
  contentRestored,
}

/// Who removed or restored the viewer's content: the community's moderators
/// or the instance's admins.
enum NotificationRemovalScope { community, instance }

/// How a moderator resolved the viewer's appeal of an NSFW label.
enum NotificationAppealOutcome { granted, denied }

enum NotificationReferenceStatus {
  deleted,
  removedByModerator,
  removedByServerAdmin,
  unknown,
}

class NotificationActor {
  const NotificationActor({
    required this.did,
    this.handle,
    this.displayName,
    this.avatar,
    this.aggregator = false,
  });

  factory NotificationActor.fromJson(Map<String, dynamic> json) =>
      NotificationActor(
        did: json['did'] as String,
        handle: json['handle'] is String ? json['handle'] as String : null,
        displayName: json['displayName'] is String
            ? json['displayName'] as String
            : null,
        avatar: json['avatar'] is String ? json['avatar'] as String : null,
        aggregator: json['aggregator'] == true,
      );

  final String did;
  final String? handle;
  final String? displayName;
  final String? avatar;

  /// Whether the account is a registered Coves aggregator (an automated
  /// account).
  final bool aggregator;

  String get name => displayName ?? handle ?? 'Unknown user';

  String? get handleLine => handle == null ? null : '@$handle';
}

class NotificationReference {
  const NotificationReference({
    required this.uri,
    required this.cid,
    this.status,
    this.title,
    this.preview,
    this.excerpt,
    this.createdAt,
    this.labels,
    this.moderation,
    this.thumbnail,
    this.thumbnailAlt,
    this.community,
    this.author,
    this.stats,
  });

  factory NotificationReference.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    final community = json['community'];
    final viewer = community is Map<String, dynamic>
        ? community['viewer']
        : null;
    return NotificationReference(
      uri: json['uri'] as String,
      cid: json['cid'] as String,
      status: status is String
          ? switch (status) {
              'deleted' => NotificationReferenceStatus.deleted,
              'removedByModerator' =>
                NotificationReferenceStatus.removedByModerator,
              'removedByServerAdmin' =>
                NotificationReferenceStatus.removedByServerAdmin,
              _ => NotificationReferenceStatus.unknown,
            }
          : null,
      title: json['title'] is String ? json['title'] as String : null,
      preview: json['preview'] is String ? json['preview'] as String : null,
      excerpt: json['excerpt'] is String ? json['excerpt'] as String : null,
      createdAt: _timestamp(json['createdAt']),
      labels: json['labels'] is Map<String, dynamic>
          ? json['labels'] as Map<String, dynamic>
          : null,
      moderation: ModerationView.tryParse(json['moderation']),
      thumbnail: json['thumbnail'] is String
          ? json['thumbnail'] as String
          : null,
      thumbnailAlt: json['thumbnailAlt'] is String
          ? json['thumbnailAlt'] as String
          : null,
      community:
          community is Map<String, dynamic> &&
              community['did'] is String &&
              community['name'] is String
          ? CommunityRef(
              did: community['did'] as String,
              name: community['name'] as String,
              origin: community['origin'] is String
                  ? community['origin'] as String
                  : null,
              handle: community['handle'] is String
                  ? community['handle'] as String
                  : null,
              avatar: community['avatar'] is String
                  ? community['avatar'] as String
                  : null,
              viewer: viewer is Map<String, dynamic>
                  ? CommunityRefViewerState(
                      subscribed: viewer['subscribed'] is bool
                          ? viewer['subscribed'] as bool
                          : null,
                    )
                  : null,
            )
          : null,
      author: _author(json['author']),
      stats: _stats(json['stats']),
    );
  }

  static final _didPattern = RegExp(r'^did:[a-z]+:[a-zA-Z0-9._:%-]+$');

  static String? _timestamp(Object? value) =>
      value is String && isNotificationTimestamp(value) ? value : null;

  /// A post author needs a valid DID and a handle to be shown.
  static NotificationActor? _author(Object? value) {
    if (value is! Map<String, dynamic>) {
      return null;
    }
    final did = value['did'];
    if (did is! String ||
        !_didPattern.hasMatch(did) ||
        value['handle'] is! String) {
      return null;
    }
    return NotificationActor.fromJson(value);
  }

  static PostStats? _stats(Object? value) {
    if (value is! Map<String, dynamic>) {
      return null;
    }
    final score = value['score'];
    final upvotes = value['upvotes'];
    final downvotes = value['downvotes'];
    final commentCount = value['commentCount'];
    if (score is! int ||
        upvotes is! int ||
        upvotes < 0 ||
        downvotes is! int ||
        downvotes < 0 ||
        commentCount is! int ||
        commentCount < 0) {
      return null;
    }
    return PostStats(
      upvotes: upvotes,
      downvotes: downvotes,
      score: score,
      commentCount: commentCount,
    );
  }

  final String uri;
  final String cid;
  final NotificationReferenceStatus? status;
  final String? title;
  final String? preview;
  final String? excerpt;
  final String? createdAt;
  final Map<String, dynamic>? labels;

  /// Active moderator and instance content labels; null when none.
  final ModerationView? moderation;
  final String? thumbnail;
  final String? thumbnailAlt;
  final CommunityRef? community;
  final NotificationActor? author;
  final PostStats? stats;

  /// Whether the author self-labelled this reference NSFW or a moderator
  /// applied an nsfw content label. Malformed labels read as not sensitive,
  /// as they do on posts.
  bool get isSensitive =>
      parseSelfLabels(labels).contains('nsfw') ||
      (moderation?.contentLabels.any((label) => label.value == 'nsfw') ??
          false);

  String? get placeholderCopy => switch (status) {
    null => null,
    NotificationReferenceStatus.deleted => RemovalCopy.deletedByUser,
    NotificationReferenceStatus.removedByModerator =>
      RemovalCopy.removedByCommunityModerator,
    NotificationReferenceStatus.removedByServerAdmin =>
      RemovalCopy.removedByServerAdmin,
    NotificationReferenceStatus.unknown => RemovalCopy.removedByModerator,
  };

  /// [placeholderCopy], else [preview], else "Image" for a live comment
  /// without text: a reply can be images only.
  String? get previewCopy => placeholderCopy ?? _textOrImage(preview);

  /// [placeholderCopy], else [excerpt], else "Image" for a live comment
  /// without text: a reply can be images only.
  String? get excerptCopy => placeholderCopy ?? _textOrImage(excerpt);

  String? _textOrImage(String? text) =>
      (text == null || text.isEmpty) &&
          status == null &&
          moderationSubjectUriKind(uri) == ModerationSubjectKind.comment
      ? 'Image'
      : text;
}

class NotificationView {
  const NotificationView({
    required this.reason,
    required this.sortAt,
    required this.isRead,
    this.rootPost,
    this.subject,
    this.record,
    this.author,
    this.upvoteCount,
    this.recentUpvoters = const [],
    this.appealOutcome,
    this.community,
    this.banReason,
    this.banExpiresAt,
    this.removalScope,
    this.removalCode,
    this.removalReason,
  });

  /// Whether [reason] is a moderation outcome on the viewer's account or
  /// content: a label, an appeal, a ban or a removal.
  bool get isModerationNotification =>
      isLabelNotification ||
      isBanNotification ||
      reason == NotificationReason.contentRemoved ||
      reason == NotificationReason.contentRestored;

  /// Whether [reason] is a community ban or unban, so the row has a
  /// [community] and no [subject].
  bool get isBanNotification =>
      reason == NotificationReason.communityBanned ||
      reason == NotificationReason.communityUnbanned;

  /// Whether [reason] is about a label on the viewer's own content, so the
  /// row has a [subject] and no [author] or [record].
  bool get isLabelNotification =>
      reason == NotificationReason.contentLabeled ||
      reason == NotificationReason.appealResolved;

  String get identity => switch (reason) {
    NotificationReason.postReply => 'postReply|${record!.uri}',
    NotificationReason.commentReply => 'commentReply|${record!.uri}',
    NotificationReason.mention => 'mention|${record!.uri}',
    NotificationReason.upvote => 'upvote|${subject!.uri}',
    // One subject can be labelled, appealed and labelled again over time,
    // so the time keeps each of those rows distinct.
    NotificationReason.contentLabeled || NotificationReason.appealResolved =>
      '${reason.name}|${subject!.uri}|$sortAt',
    NotificationReason.communityBanned ||
    NotificationReason.communityUnbanned =>
      '${reason.name}|${community!.did}|$sortAt',
    NotificationReason.contentRemoved || NotificationReason.contentRestored =>
      '${reason.name}|${subject!.uri}|$sortAt',
  };

  /// This notification with [isRead] replaced and every other field kept.
  NotificationView withReadState({required bool isRead}) => NotificationView(
    reason: reason,
    sortAt: sortAt,
    isRead: isRead,
    rootPost: rootPost,
    subject: subject,
    record: record,
    author: author,
    upvoteCount: upvoteCount,
    recentUpvoters: recentUpvoters,
    appealOutcome: appealOutcome,
    community: community,
    banReason: banReason,
    banExpiresAt: banExpiresAt,
    removalScope: removalScope,
    removalCode: removalCode,
    removalReason: removalReason,
  );

  static NotificationView? tryFromJson(Map<String, dynamic> json) {
    final reason = switch (json['reason']) {
      'postReply' => NotificationReason.postReply,
      'commentReply' => NotificationReason.commentReply,
      'mention' => NotificationReason.mention,
      'upvote' => NotificationReason.upvote,
      'contentLabeled' => NotificationReason.contentLabeled,
      'appealResolved' => NotificationReason.appealResolved,
      'communityBanned' => NotificationReason.communityBanned,
      'communityUnbanned' => NotificationReason.communityUnbanned,
      'contentRemoved' => NotificationReason.contentRemoved,
      'contentRestored' => NotificationReason.contentRestored,
      _ => null,
    };
    if (reason == null ||
        json['sortAt'] is! String ||
        json['isRead'] is! bool) {
      return null;
    }

    NotificationReference? reference(value) {
      if (value is! Map<String, dynamic> ||
          value['uri'] is! String ||
          value['cid'] is! String) {
        return null;
      }
      return NotificationReference.fromJson(value);
    }

    final subject = reference(json['subject']);
    if (reason
        case NotificationReason.contentLabeled ||
            NotificationReason.appealResolved) {
      return _labelNotification(json, reason, subject, reference);
    }
    if (reason
        case NotificationReason.communityBanned ||
            NotificationReason.communityUnbanned) {
      return _banNotification(json, reason);
    }
    if (reason
        case NotificationReason.contentRemoved ||
            NotificationReason.contentRestored) {
      return _removalNotification(json, reason, subject, reference);
    }

    final rootPost = reference(json['rootPost']);
    final record = reference(json['record']);
    if (rootPost == null ||
        (reason == NotificationReason.upvote
            ? subject == null
            : record == null)) {
      return null;
    }

    NotificationActor? actor(value) {
      if (value is! Map<String, dynamic> || value['did'] is! String) {
        return null;
      }
      return NotificationActor.fromJson(value);
    }

    final upvoters = json['recentUpvoters'];
    return NotificationView(
      reason: reason,
      sortAt: json['sortAt'] as String,
      isRead: json['isRead'] as bool,
      rootPost: rootPost,
      subject: subject,
      record: record,
      author: actor(json['author']),
      upvoteCount: json['upvoteCount'] is int
          ? json['upvoteCount'] as int
          : null,
      recentUpvoters: upvoters is List
          ? [for (final value in upvoters) ?actor(value)]
          : const [],
    );
  }

  /// A contentLabeled or appealResolved row: a [subject] post or comment and,
  /// for a comment, its root post. A post subject is its own root post. Null
  /// when the subject is neither, a comment arrives without its root post, or
  /// an appealResolved row lacks a known outcome.
  static NotificationView? _labelNotification(
    Map<String, dynamic> json,
    NotificationReason reason,
    NotificationReference? subject,
    NotificationReference? Function(Object?) reference,
  ) {
    if (subject == null) {
      return null;
    }
    final rootPost = switch (moderationSubjectUriKind(subject.uri)) {
      ModerationSubjectKind.post => subject,
      ModerationSubjectKind.comment => reference(json['rootPost']),
      ModerationSubjectKind.item || ModerationSubjectKind.hidden => null,
    };
    final appealOutcome = switch (json['appealOutcome']) {
      'granted' => NotificationAppealOutcome.granted,
      'denied' => NotificationAppealOutcome.denied,
      _ => null,
    };
    if (rootPost == null ||
        (reason == NotificationReason.appealResolved &&
            appealOutcome == null)) {
      return null;
    }
    return NotificationView(
      reason: reason,
      sortAt: json['sortAt'] as String,
      isRead: json['isRead'] as bool,
      rootPost: rootPost,
      subject: subject,
      appealOutcome: reason == NotificationReason.appealResolved
          ? appealOutcome
          : null,
    );
  }

  /// A communityBanned or communityUnbanned row: a community and, for a ban,
  /// its optional reason and expiry. Null when the community is invalid, or
  /// a ban's banExpiresAt is present but not a timestamp. An unban carries
  /// no reason or expiry, so those fields are not read for it.
  static NotificationView? _banNotification(
    Map<String, dynamic> json,
    NotificationReason reason,
  ) {
    final community = _community(json['community']);
    final isBan = reason == NotificationReason.communityBanned;
    final banExpiresAt = isBan ? json['banExpiresAt'] : null;
    if (community == null ||
        (banExpiresAt != null &&
            (banExpiresAt is! String ||
                !isNotificationTimestamp(banExpiresAt)))) {
      return null;
    }
    return NotificationView(
      reason: reason,
      sortAt: json['sortAt'] as String,
      isRead: json['isRead'] as bool,
      community: community,
      banReason: isBan ? _text(json['banReason']) : null,
      banExpiresAt: banExpiresAt as String?,
    );
  }

  /// A contentRemoved or contentRestored row: a [subject] post or comment,
  /// the root post of a comment (a post is its own), the community and the
  /// removal details. Null when the subject, a comment's root post, the
  /// community or a known removalScope is missing.
  static NotificationView? _removalNotification(
    Map<String, dynamic> json,
    NotificationReason reason,
    NotificationReference? subject,
    NotificationReference? Function(Object?) reference,
  ) {
    if (subject == null) {
      return null;
    }
    final rootPost = switch (moderationSubjectUriKind(subject.uri)) {
      ModerationSubjectKind.post => subject,
      ModerationSubjectKind.comment => reference(json['rootPost']),
      ModerationSubjectKind.item || ModerationSubjectKind.hidden => null,
    };
    final community = _community(json['community']);
    final removalScope = switch (json['removalScope']) {
      'community' => NotificationRemovalScope.community,
      'instance' => NotificationRemovalScope.instance,
      _ => null,
    };
    if (rootPost == null || community == null || removalScope == null) {
      return null;
    }
    return NotificationView(
      reason: reason,
      sortAt: json['sortAt'] as String,
      isRead: json['isRead'] as bool,
      rootPost: rootPost,
      subject: subject,
      community: community,
      removalScope: removalScope,
      removalCode: _text(json['removalCode']),
      removalReason: _text(json['removalReason']),
    );
  }

  /// A ban or removal row's community; null without a valid DID and a
  /// non-blank name.
  static CommunityRef? _community(Object? value) {
    if (value is! Map<String, dynamic>) {
      return null;
    }
    final did = value['did'];
    final name = value['name'];
    if (did is! String ||
        !NotificationReference._didPattern.hasMatch(did) ||
        name is! String ||
        name.trim().isEmpty) {
      return null;
    }
    return CommunityRef(
      did: did,
      name: name,
      origin: _text(value['origin']),
      handle: _text(value['handle']),
    );
  }

  static String? _text(Object? value) => value is String ? value : null;

  final NotificationReason reason;
  final String sortAt;
  final bool isRead;

  /// The post the notification's thread hangs from. For a label, removal or
  /// restore row on a post this is the post itself; null on a ban row.
  final NotificationReference? rootPost;
  final NotificationReference? subject;
  final NotificationReference? record;
  final NotificationActor? author;
  final int? upvoteCount;
  final List<NotificationActor> recentUpvoters;

  /// The outcome of an appealResolved notification; null for other reasons.
  final NotificationAppealOutcome? appealOutcome;

  /// The community a ban or removal row is about.
  final CommunityRef? community;

  /// The moderator's free-text ban reason.
  final String? banReason;

  /// When a ban ends, as an RFC 3339 timestamp; null for a permanent ban.
  final String? banExpiresAt;

  /// Who removed or restored the content of a removal row.
  final NotificationRemovalScope? removalScope;

  /// The removal's reason code: a community code or a lexicon token.
  final String? removalCode;

  /// The removal's free-text reason, or a lexicon token at instance scope.
  final String? removalReason;
}

class NotificationPage {
  const NotificationPage({
    required this.notifications,
    this.cursor,
    this.seenAt,
    this.latestSortAt,
  });

  factory NotificationPage.fromJson(Map<String, dynamic> json) {
    final rows = json['notifications'];
    if (rows is! List) {
      throw const FormatException('Expected notifications array');
    }
    String? latestSortAt;
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        continue;
      }
      final sortAt = row['sortAt'];
      if (sortAt is! String) {
        continue;
      }
      try {
        final comparison = compareNotificationTimestamps(
          sortAt,
          latestSortAt ?? sortAt,
        );
        if (latestSortAt == null || comparison > 0) {
          latestSortAt = sortAt;
        }
      } on FormatException {
        // A row with an unparseable sortAt cannot define the seen boundary.
      }
    }
    return NotificationPage(
      notifications: [
        for (final row in rows)
          if (row is Map<String, dynamic>) ?NotificationView.tryFromJson(row),
      ],
      cursor: json['cursor'] is String ? json['cursor'] as String : null,
      seenAt: json['seenAt'] is String ? json['seenAt'] as String : null,
      latestSortAt: latestSortAt,
    );
  }

  final List<NotificationView> notifications;
  final String? cursor;
  final String? seenAt;

  /// The newest parseable `sortAt` across every row the server sent,
  /// including rows [notifications] dropped (unknown reason, missing
  /// reference). The server counts unread across all of them, so this is
  /// the boundary that marks the page seen. Null when no row had one.
  final String? latestSortAt;
}
