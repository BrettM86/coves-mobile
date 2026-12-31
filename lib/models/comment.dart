// Comment data models for Coves
//
// These models match the backend response structure from:
// /xrpc/social.coves.community.comment.getComments

import 'package:flutter/foundation.dart';

import 'community_moderation.dart';
import 'moderation.dart';
import 'post.dart';
import 'save_session.dart';

class CommentsResponse {
  CommentsResponse({required this.post, this.cursor, required this.comments});

  factory CommentsResponse.fromJson(Map<String, dynamic> json) {
    // Handle a null or non-list comments array from the backend
    final commentsData = json['comments'];
    final commentsList = <ThreadViewComment>[];

    if (commentsData is List) {
      // Parse comment items, skipping any that fail to parse so one
      // malformed comment never kills the whole thread load. Items are
      // type-checked rather than cast, and the catch is `on Object`
      // because an unchecked cast deep in a federated record raises a
      // TypeError, which is an Error and would escape `on Exception`.
      for (final item in commentsData) {
        if (item is! Map<String, dynamic>) {
          continue;
        }
        try {
          commentsList.add(ThreadViewComment.fromJson(item));
        } on Object catch (e) {
          if (kDebugMode) {
            debugPrint('⚠️ Skipping malformed comment: $e');
          }
        }
      }
    }

    final cursor = json['cursor'];
    return CommentsResponse(
      post: json['post'],
      cursor: cursor is String ? cursor : null,
      comments: commentsList,
    );
  }

  final dynamic post;
  final String? cursor;
  final List<ThreadViewComment> comments;

  int? get commentCount => switch (post) {
    {'stats': {'commentCount': final int count}} when count >= 0 => count,
    _ => null,
  };
}

class ThreadViewComment {
  ThreadViewComment({
    required this.comment,
    List<ThreadViewComment>? replies,
    this.hasMore = false,
    this.repliesCursor,
  }) : replies = replies == null ? null : List.unmodifiable(replies);

  factory ThreadViewComment.fromJson(Map<String, dynamic> json) {
    // Parse replies with the same skip-malformed guard as the top level,
    // so one bad nested reply drops only itself (and its subtree), not
    // every ancestor up to the thread root.
    final repliesData = json['replies'];
    List<ThreadViewComment>? repliesList;
    if (repliesData is List) {
      repliesList = <ThreadViewComment>[];
      for (final item in repliesData) {
        if (item is! Map<String, dynamic>) {
          continue;
        }
        try {
          repliesList.add(ThreadViewComment.fromJson(item));
        } on Object catch (e) {
          if (kDebugMode) {
            debugPrint('⚠️ Skipping malformed reply: $e');
          }
        }
      }
    }

    return ThreadViewComment(
      comment: CommentView.fromJson(json['comment'] as Map<String, dynamic>),
      replies: repliesList,
      hasMore: json['hasMore'] as bool? ?? false,
    );
  }

  final CommentView comment;

  /// Direct replies to this comment. Unmodifiable (wrapped at construction)
  /// so the tree stays immutable-by-convention.
  final List<ThreadViewComment>? replies;
  final bool hasMore;

  /// Count loaded replies once per immutable subtree, excluding placeholders.
  late final int loadedCount = (replies ?? const <ThreadViewComment>[])
      .fold<int>(
        comment.isTombstoned ? 0 : 1,
        (count, reply) => count + reply.loadedCount,
      );

  /// Pagination cursor for this node's direct replies.
  ///
  /// Client-side state (never present in server JSON): set when a
  /// load-more-replies subtree fetch returns a cursor, and passed back on
  /// the next fetch so subsequent pages of direct replies can be appended
  /// rather than refetching page 1 forever. Null when there is no next page.
  final String? repliesCursor;

  /// Creates a copy with the given fields replaced.
  ///
  /// Used when merging a freshly fetched subtree (load-more replies) into
  /// an existing comment tree without mutating the original nodes.
  ///
  /// [repliesCursor] uses a sentinel so callers can distinguish "not
  /// provided" (keep current value) from "explicitly set to null" (clear
  /// the cursor, e.g. when the last page has been fetched).
  ThreadViewComment copyWith({
    CommentView? comment,
    List<ThreadViewComment>? replies,
    bool? hasMore,
    Object? repliesCursor = _sentinel,
  }) {
    return ThreadViewComment(
      comment: comment ?? this.comment,
      replies: replies ?? this.replies,
      hasMore: hasMore ?? this.hasMore,
      repliesCursor: repliesCursor == _sentinel
          ? this.repliesCursor
          : repliesCursor as String?,
    );
  }

  /// Returns this subtree with the node whose URI matches [replacement]
  /// (this node or any descendant) replaced by [replacement].
  ///
  /// Preserves reference identity on a miss: when no node matches, returns
  /// `this` (and untouched sibling branches keep their identity), so callers
  /// can detect a no-op merge via `identical(result, root)`.
  ThreadViewComment replaceDescendant(ThreadViewComment replacement) {
    if (comment.uri == replacement.comment.uri) {
      return replacement;
    }
    final currentReplies = replies;
    if (currentReplies == null || currentReplies.isEmpty) {
      return this;
    }
    var changed = false;
    final mapped = <ThreadViewComment>[];
    for (final reply in currentReplies) {
      final result = reply.replaceDescendant(replacement);
      if (!identical(result, reply)) {
        changed = true;
      }
      mapped.add(result);
    }
    if (!changed) {
      return this;
    }
    return copyWith(replies: mapped);
  }

  /// Depth-first search for a comment with the given [uri] in this subtree.
  ThreadViewComment? findByUri(String uri) {
    if (comment.uri == uri) {
      return this;
    }
    for (final reply in replies ?? const <ThreadViewComment>[]) {
      final found = reply.findByUri(uri);
      if (found != null) {
        return found;
      }
    }
    return null;
  }
}

/// Record data for a comment, containing the actual content.
///
/// This matches the backend's `social.coves.community.comment` record type.
/// When a comment is deleted, this record will be null in CommentView.
class CommentRecord {
  const CommentRecord({
    required this.content,
    this.facets,
    this.embed,
    this.langs,
    this.labels,
  });

  factory CommentRecord.fromJson(Map<String, dynamic> json) {
    return CommentRecord(
      content: json['content'] as String,
      facets: parseFacetsFromRecord(json),
      embed: json['embed'] is Map<String, dynamic>
          ? json['embed'] as Map<String, dynamic>
          : null,
      langs: json['langs'] is List
          ? (json['langs'] as List).whereType<String>().toList()
          : null,
      labels: json['labels'] is Map<String, dynamic>
          ? json['labels'] as Map<String, dynamic>
          : null,
    );
  }

  final String content;
  final List<RichTextFacet>? facets;
  final Map<String, dynamic>? embed;
  final List<String>? langs;
  final Map<String, dynamic>? labels;

  /// This record with new [content] and [facets] (null or empty means
  /// none), keeping [embed], [langs] and [labels].
  CommentRecord withContent(String content, List<RichTextFacet>? facets) {
    return CommentRecord(
      content: content,
      facets: facets == null || facets.isEmpty ? null : facets,
      embed: embed,
      langs: langs,
      labels: labels,
    );
  }

  /// This record with the `nsfw` self-label turned on or off per [enabled],
  /// keeping every other self-label value and key.
  /// Turning it on replaces any existing `nsfw` entry, negated ones included.
  /// Drops the `labels` key when `nsfw` was the only value.
  CommentRecord withNsfwSelfLabel({required bool enabled}) {
    final currentlyEnabled = parseSelfLabels(labels).contains('nsfw');
    if (currentlyEnabled == enabled) {
      return this;
    }
    final Map<String, dynamic>? updatedLabels;
    if (enabled) {
      final existing = labels;
      final existingValues = existing?['values'];
      updatedLabels = {
        ...?existing,
        r'$type': 'com.atproto.label.defs#selfLabels',
        'values': [
          {'val': 'nsfw'},
          if (existingValues is List)
            for (final entry in existingValues)
              if (entry is! Map || entry['val'] != 'nsfw') entry,
        ],
      };
    } else {
      final existingValues = labels!['values'] as List;
      final remaining = [
        for (final entry in existingValues)
          if (entry is! Map || entry['val'] != 'nsfw') entry,
      ];
      updatedLabels = remaining.isEmpty
          ? null
          : {...labels!, 'values': remaining};
    }
    return CommentRecord(
      content: content,
      facets: facets,
      embed: embed,
      langs: langs,
      labels: updatedLabels,
    );
  }
}

class CommentView {
  CommentView({
    required this.uri,
    required this.cid,
    this.record,
    this.isDeleted = false,
    this.deletionReason,
    required this.createdAt,
    required this.indexedAt,
    this.author,
    required this.post,
    this.parent,
    required this.stats,
    this.viewer,
    this.embed,
    this.parsedEmbed,
    this.moderation,
    this.deletedAt,
  }) : assert(
         !isDeleted || record == null,
         'Deleted comments must have null record',
       ),
       assert(
         author != null || isDeleted,
         'Non-deleted comments must have an author',
       );

  factory CommentView.fromJson(Map<String, dynamic> json) {
    // A non-map embed is dropped rather than sinking the whole comment.
    final rawEmbed = json['embed'];
    final embed = rawEmbed is Map<String, dynamic> ? rawEmbed : null;

    // Parse record if present (will be null for deleted comments)
    CommentRecord? record;
    if (json['record'] != null && json['record'] is Map<String, dynamic>) {
      record = CommentRecord.fromJson(json['record'] as Map<String, dynamic>);
    }

    // Parse dates with error handling for malformed values
    final DateTime createdAt;
    final DateTime indexedAt;
    try {
      createdAt = DateTime.parse(json['createdAt'] as String);
    } on FormatException {
      throw FormatException(
        'CommentView: Invalid createdAt date format: ${json['createdAt']}',
      );
    }
    try {
      indexedAt = DateTime.parse(json['indexedAt'] as String);
    } on FormatException {
      throw FormatException(
        'CommentView: Invalid indexedAt date format: ${json['indexedAt']}',
      );
    }

    return CommentView(
      uri: json['uri'] as String,
      cid: json['cid'] as String,
      record: record,
      isDeleted: json['isDeleted'] as bool? ?? false,
      deletionReason: json['deletionReason'] as String?,
      createdAt: createdAt,
      indexedAt: indexedAt,
      // Placeholders carry only {did, handle: "handle.invalid"}; older
      // servers omitted the key entirely.
      author: json['author'] != null
          ? AuthorView.fromJson(json['author'] as Map<String, dynamic>)
          : null,
      post: CommentRef.fromJson(json['post'] as Map<String, dynamic>),
      parent: json['parent'] != null
          ? CommentRef.fromJson(json['parent'] as Map<String, dynamic>)
          : null,
      stats: CommentStats.fromJson(json['stats'] as Map<String, dynamic>),
      viewer: json['viewer'] != null
          ? CommentViewerState.fromJson(json['viewer'] as Map<String, dynamic>)
          : null,
      embed: embed,
      parsedEmbed: embed != null
          ? PostEmbed.fromJson(
              embed,
              recordEmbed: recordEmbedOf(json['record']),
            )
          : null,
      moderation: ModerationView.tryParse(json['moderation']),
      deletedAt: json['deletedAt'] is String
          ? DateTime.tryParse(json['deletedAt'] as String)
          : null,
    );
  }

  final String uri;
  final String cid;
  final CommentRecord? record;
  final bool isDeleted;
  final String? deletionReason;
  final DateTime createdAt;
  final DateTime indexedAt;

  /// The comment author.
  ///
  /// On deleted or removed placeholders the backend sends only
  /// `{did, handle: "handle.invalid"}` (older servers omitted it, leaving
  /// this null). Check [isTombstoned] before rendering author info.
  final AuthorView? author;
  final CommentRef post;
  final CommentRef? parent;
  final CommentStats stats;
  final CommentViewerState? viewer;

  /// Raw embed data for comment attachments.
  ///
  /// May contain media, link previews, or other embedded content.
  /// Stored as raw JSON since comment embed structure may vary.
  final Map<String, dynamic>? embed;

  /// [embed] parsed with [PostEmbed.fromJson], or null when the comment has
  /// no embed. Malformed embeds parse to [UnknownPostEmbed].
  final PostEmbed? parsedEmbed;

  /// Effective server moderation state; null when the server sent none.
  final ModerationView? moderation;

  /// When the comment was deleted or removed; the server omits it for
  /// removals attributed to moderation sources.
  final DateTime? deletedAt;

  /// Convenience getter for the comment text content from [record].
  ///
  /// Returns empty string when [record] is null (e.g., for deleted comments).
  /// Check [isDeleted] to distinguish between deleted comments and comments
  /// that genuinely have no content.
  String get content => record?.content ?? '';

  /// Rich text facets for the comment content (links, mentions, hashtags) from
  /// [record].
  ///
  /// Returns null when [record] is null or when the comment has no facets.
  List<RichTextFacet>? get contentFacets => record?.facets;

  /// Whether this comment should render as a tombstone (deleted placeholder).
  ///
  /// True when the comment is deleted or the backend withheld the author
  /// (which it only does for deleted content). Prefer this over checking
  /// [isDeleted] alone when deciding whether author info can be rendered.
  bool get isTombstoned => isDeleted || author == null;

  /// Whether the author self-labelled this comment `nsfw` or a moderator
  /// applied an `nsfw` content label.
  bool get isSensitive =>
      parseSelfLabels(record?.labels).contains('nsfw') ||
      (moderation?.contentLabels.any((label) => label.value == 'nsfw') ??
          false);

  /// This view after an admin label change: [moderation] as its moderation
  /// and no viewer moderation tokens, which only the next server read
  /// restores; everything else unchanged.
  CommentView withAppliedModeration(ModerationView moderation) {
    final currentViewer = viewer;
    return CommentView(
      uri: uri,
      cid: cid,
      record: record,
      isDeleted: isDeleted,
      deletionReason: deletionReason,
      createdAt: createdAt,
      indexedAt: indexedAt,
      author: author,
      post: post,
      parent: parent,
      stats: stats,
      viewer: currentViewer == null
          ? null
          : CommentViewerState(
              vote: currentViewer.vote,
              voteUri: currentViewer.voteUri,
              saved: currentViewer.saved,
              saveVersion: currentViewer.saveVersion,
              saveSession: currentViewer.saveSession,
            ),
      embed: embed,
      parsedEmbed: parsedEmbed,
      moderation: moderation,
      deletedAt: deletedAt,
    );
  }

  /// This view after an edit: a new [record] and [cid], everything else
  /// unchanged.
  CommentView withEditedRecord({
    required CommentRecord record,
    required String cid,
  }) {
    return CommentView(
      uri: uri,
      cid: cid,
      record: record,
      isDeleted: isDeleted,
      deletionReason: deletionReason,
      createdAt: createdAt,
      indexedAt: indexedAt,
      author: author,
      post: post,
      parent: parent,
      stats: stats,
      viewer: viewer,
      embed: embed,
      parsedEmbed: parsedEmbed,
      moderation: moderation,
      deletedAt: deletedAt,
    );
  }
}

class CommentRef {
  CommentRef({required this.uri, required this.cid});

  factory CommentRef.fromJson(Map<String, dynamic> json) {
    return CommentRef(uri: json['uri'] as String, cid: json['cid'] as String);
  }

  final String uri;
  final String cid;
}

class CommentStats {
  const CommentStats({
    this.upvotes = 0,
    this.downvotes = 0,
    this.score = 0,
    this.replyCount = 0,
  });

  factory CommentStats.fromJson(Map<String, dynamic> json) {
    return CommentStats(
      upvotes: json['upvotes'] as int? ?? 0,
      downvotes: json['downvotes'] as int? ?? 0,
      score: json['score'] as int? ?? 0,
      replyCount: json['replyCount'] as int? ?? 0,
    );
  }

  final int upvotes;
  final int downvotes;
  final int score;
  final int replyCount;
}

class CommentViewerState {
  CommentViewerState({
    this.vote,
    this.voteUri,
    this.saved,
    this.saveVersion,
    this.saveSession,
    this.moderation = const {},
    this.communityModeration = const {},
  });

  factory CommentViewerState.fromJson(Map<String, dynamic> json) {
    return CommentViewerState(
      vote: json['vote'] as String?,
      voteUri: json['voteUri'] as String?,
      saved: json['saved'] as bool?,
      saveVersion: json['saveVersion'] as String?,
      saveSession: decodingSaveSession,
      moderation: parseModerationCapabilities(json['moderation']),
      communityModeration: parseCommunityModerationCapabilities(
        json['communityModeration'],
      ),
    );
  }

  /// Vote direction: "up", "down", or null if not voted
  final String? vote;

  /// AT-URI of the vote record (if backend provides it)
  final String? voteUri;

  final bool? saved;
  final String? saveVersion;
  final Object? saveSession;

  final Set<ModerationCapability> moderation;

  /// What the viewer may do to this comment as a moderator of its community.
  final Set<CommunityModerationCapability> communityModeration;
}

/// Sentinel value for copyWith to distinguish "not provided" from "null"
const _sentinel = Object();

/// State container for a comments list (e.g., actor comments)
///
/// Holds all state for a paginated comments list including loading states,
/// pagination, and errors.
///
/// The [comments] list is immutable - callers cannot modify it externally.
class CommentsState {
  /// Creates a new CommentsState with an immutable comments list.
  CommentsState({
    List<CommentView> comments = const [],
    this.cursor,
    this.hasMore = true,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.error,
    this.loadMoreError,
  }) : comments = List.unmodifiable(comments);

  /// Create a default empty state
  factory CommentsState.initial() {
    return CommentsState();
  }

  /// Unmodifiable list of comments
  final List<CommentView> comments;

  /// Pagination cursor for next page
  final String? cursor;

  /// Whether more pages are available
  final bool hasMore;

  /// Initial load in progress
  final bool isLoading;

  /// Pagination (load more) in progress
  final bool isLoadingMore;

  /// First-page error message, if any.
  ///
  /// Drives the full-screen error state. A pagination failure must never
  /// land here — see [loadMoreError].
  final String? error;

  /// Pagination error message, if any.
  ///
  /// Drives the list's footer error, kept separate from [error] so a
  /// load-more hiccup cannot blank a list that already has comments.
  final String? loadMoreError;

  /// Create a copy with modified fields (immutable updates)
  ///
  /// Nullable fields (cursor, error, loadMoreError) use a sentinel pattern
  /// to distinguish between "not provided" and "explicitly set to null".
  CommentsState copyWith({
    List<CommentView>? comments,
    Object? cursor = _sentinel,
    bool? hasMore,
    bool? isLoading,
    bool? isLoadingMore,
    Object? error = _sentinel,
    Object? loadMoreError = _sentinel,
  }) {
    return CommentsState(
      comments: comments ?? this.comments,
      cursor: cursor == _sentinel ? this.cursor : cursor as String?,
      hasMore: hasMore ?? this.hasMore,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: error == _sentinel ? this.error : error as String?,
      loadMoreError: loadMoreError == _sentinel
          ? this.loadMoreError
          : loadMoreError as String?,
    );
  }
}

/// Response from social.coves.actor.getComments endpoint.
///
/// Returns a flat list of comments by a specific user for their profile page.
/// The endpoint returns an empty array when the user has no comments,
/// and 404 when the user doesn't exist.
class ActorCommentsResponse {
  ActorCommentsResponse({required this.comments, this.cursor});

  /// Parses the JSON response from the API.
  ///
  /// Handles null comments array gracefully by returning an empty list.
  factory ActorCommentsResponse.fromJson(Map<String, dynamic> json) {
    final commentsData = json['comments'];
    final commentsList = <CommentView>[];

    // Same skip-malformed guard as CommentsResponse: one bad comment must
    // not blank the whole profile comments tab.
    if (commentsData is List) {
      for (final item in commentsData) {
        if (item is! Map<String, dynamic>) {
          continue;
        }
        try {
          commentsList.add(CommentView.fromJson(item));
        } on Object catch (e) {
          if (kDebugMode) {
            debugPrint('⚠️ Skipping malformed actor comment: $e');
          }
        }
      }
    }

    final cursor = json['cursor'];
    return ActorCommentsResponse(
      comments: commentsList,
      cursor: cursor is String ? cursor : null,
    );
  }

  /// List of comments by the actor, ordered newest first.
  final List<CommentView> comments;

  /// Pagination cursor for fetching the next page of comments.
  /// Null when there are no more comments to fetch.
  final String? cursor;
}
