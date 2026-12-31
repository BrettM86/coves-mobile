// Post data models for Coves timeline feed
//
// These models match the backend response structure from:
// /xrpc/social.coves.feed.getTimeline
// /xrpc/social.coves.feed.getDiscover

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../constants/embed_types.dart';
import '../utils/url_policy.dart';
import 'bluesky_post.dart';
import 'community_moderation.dart';
import 'facet.dart';
import 'moderation.dart';
import 'post_get_result.dart';
import 'save_session.dart';

export 'facet.dart' show RichTextFacet, parseFacetsFromRecord;

class TimelineResponse {
  TimelineResponse({required this.feed, this.cursor, this.reqId});

  factory TimelineResponse.fromJson(Map<String, dynamic> json) {
    // Handle a null or non-list feed array from the backend
    final feedData = json['feed'];
    final feedList = <FeedViewPost>[];

    if (feedData is List) {
      // Parse feed items, skipping any that fail to parse. One bad post
      // must never cost the reader the whole feed, so the guard is broad:
      // items are type-checked rather than cast, and the catch is
      // `on Object` because an unchecked cast deep in a federated record
      // raises a TypeError, which is an Error and would otherwise escape.
      for (final item in feedData) {
        if (item is! Map<String, dynamic>) {
          continue;
        }
        try {
          feedList.add(FeedViewPost.fromJson(item));
        } on Object catch (e) {
          // Skip malformed posts (e.g., deleted posts with missing data)
          if (kDebugMode) {
            debugPrint('⚠️ Skipping malformed feed item: ${e.runtimeType}');
          }
        }
      }
    }

    // The cursor comes from the AppView's response envelope rather than a
    // federated record, but a wrong-typed value must degrade like every
    // other field here, not abort the whole feed parse.
    final cursor = json['cursor'];
    // The request id identifies this response for feed interaction reports;
    // each item carries it so a report can name the response it came from.
    final rawReqId = json['reqId'];
    final reqId = rawReqId is String ? rawReqId : null;
    return TimelineResponse(
      feed: reqId == null
          ? feedList
          : [for (final item in feedList) item.copyWith(reqId: reqId)],
      cursor: cursor is String ? cursor : null,
      reqId: reqId,
    );
  }
  final List<FeedViewPost> feed;
  final String? cursor;
  final String? reqId;
}

class FeedViewPost {
  FeedViewPost({
    required this.post,
    this.reason,
    this.feedContext,
    this.reqId,
    this.seenRecordKey,
    this.tombstone,
  });

  factory FeedViewPost.fromJson(Map<String, dynamic> json) {
    final feedContext = json['feedContext'];
    return FeedViewPost(
      post: PostView.fromJson(json['post'] as Map<String, dynamic>),
      reason: json['reason'] != null
          ? FeedReason.fromJson(json['reason'] as Map<String, dynamic>)
          : null,
      feedContext: feedContext is String ? feedContext : null,
    );
  }
  final PostView post;
  final FeedReason? reason;
  final String? feedContext;
  final String? reqId;

  /// The feed generator record key of the request that loaded this item,
  /// stamped by the client; null means the item is never reported as seen.
  final String? seenRecordKey;

  /// Set when the post was removed while shown: the row shows this
  /// tombstone in place of [post].
  final PostTombstone? tombstone;

  /// Returns a copy with the given fields replaced.
  ///
  /// Omitted fields are carried over; passing null does not clear a field.
  /// Use [withTombstone] to set or clear [tombstone].
  FeedViewPost copyWith({
    PostView? post,
    FeedReason? reason,
    String? feedContext,
    String? reqId,
    String? seenRecordKey,
  }) {
    return FeedViewPost(
      post: post ?? this.post,
      reason: reason ?? this.reason,
      feedContext: feedContext ?? this.feedContext,
      reqId: reqId ?? this.reqId,
      seenRecordKey: seenRecordKey ?? this.seenRecordKey,
      tombstone: tombstone,
    );
  }

  /// Returns a copy showing [tombstone] in place of [post]; null shows the
  /// live post again.
  FeedViewPost withTombstone(PostTombstone? tombstone) {
    return FeedViewPost(
      post: post,
      reason: reason,
      feedContext: feedContext,
      reqId: reqId,
      seenRecordKey: seenRecordKey,
      tombstone: tombstone,
    );
  }
}

class ViewerState {
  ViewerState({
    this.vote,
    this.voteUri,
    this.saved,
    this.saveVersion,
    this.saveSession,
    this.savedUri,
    this.tags,
    this.moderation = const {},
    this.communityModeration = const {},
  });

  factory ViewerState.fromJson(Map<String, dynamic> json) {
    return ViewerState(
      vote: json['vote'] as String?,
      voteUri: json['voteUri'] as String?,
      saved: json['saved'] as bool?,
      saveVersion: json['saveVersion'] as String?,
      saveSession: decodingSaveSession,
      savedUri: json['savedUri'] as String?,
      tags: (json['tags'] as List<dynamic>?)?.cast<String>(),
      moderation: parseModerationCapabilities(json['moderation']),
      communityModeration: parseCommunityModerationCapabilities(
        json['communityModeration'],
      ),
    );
  }

  /// Vote direction: "up", "down", or null if not voted
  final String? vote;

  /// AT-URI of the vote record
  final String? voteUri;

  /// Null when the server did not supply private state.
  final bool? saved;
  final String? saveVersion;
  final Object? saveSession;

  /// AT-URI of the saved record
  final String? savedUri;

  /// User-applied tags
  final List<String>? tags;

  final Set<ModerationCapability> moderation;

  final Set<CommunityModerationCapability> communityModeration;
}

/// Reads the active self-label values out of a record's `labels` field.
///
/// Records come from federated repos and may be shaped however the writing
/// client left them, so every malformed part is skipped instead of throwing:
/// a throw here would make TimelineResponse.fromJson drop the whole post.
/// `com.atproto.label.defs#selfLabel` defines only `val`; `neg` is a Coves
/// extension, mirrored from the backend's `posts.SelfLabel` struct and the web
/// client's `hasNSFWLabel` rule: a label counts as active only when the `neg`
/// key is absent or its value is the boolean `false`. Anything else — an
/// explicit `null` included — is not a value either side writes, so it is
/// skipped rather than guessed at.
List<String> parseSelfLabels(Object? labels) {
  if (labels is! Map) {
    return const [];
  }
  final values = labels['values'];
  if (values is! List) {
    return const [];
  }

  final active = <String>[];
  for (final entry in values) {
    if (entry is! Map) {
      continue;
    }
    final value = entry['val'];
    if (value is! String) {
      continue;
    }
    if (entry.containsKey('neg') && entry['neg'] != false) {
      continue;
    }
    active.add(value);
  }
  return List.unmodifiable(active);
}

/// Record data for a post, containing the actual content.
///
/// This matches the backend's `social.coves.community.post` record type.
/// When a post is deleted, this record will be null and PostView.isDeleted
/// will be true.
class PostRecord {
  const PostRecord({
    this.title,
    this.content,
    this.facets,
    this.labels = const [],
  });

  factory PostRecord.fromJson(Map<String, dynamic> json) {
    return PostRecord(
      title: json['title'] as String?,
      content: json['content'] as String?,
      facets: parseFacetsFromRecord(json),
      labels: parseSelfLabels(json['labels']),
    );
  }

  final String? title;
  final String? content;
  final List<RichTextFacet>? facets;

  /// Active (non-negated) self-label values carried by the record.
  final List<String> labels;
}

/// A community moderator's removal of a post, shown only to its author.
class CommunityRemoval {
  const CommunityRemoval({required this.code, this.reason});

  /// The removal code; an open set, so unknown codes are kept.
  final String code;

  /// The moderator's message to the author, if any.
  final String? reason;

  /// Null when [json] is not a map or has no non-empty string code; a
  /// reason is kept only when it is a non-empty string.
  static CommunityRemoval? tryParse(Object? json) {
    if (json is! Map) {
      return null;
    }
    final code = json['code'];
    if (code is! String || code.isEmpty) {
      return null;
    }
    final reason = json['reason'];
    return CommunityRemoval(
      code: code,
      reason: reason is String && reason.isNotEmpty ? reason : null,
    );
  }
}

class PostView {
  PostView({
    required this.uri,
    required this.cid,
    required this.rkey,
    required this.author,
    required this.community,
    required this.createdAt,
    required this.indexedAt,
    this.record,
    this.isDeleted = false,
    this.deletionReason,
    required this.stats,
    this.embed,
    this.viewer,
    this.moderation,
    this.communityRemoval,
  }) : assert(
         !isDeleted || record == null,
         'Deleted posts must have null record',
       );

  factory PostView.fromJson(Map<String, dynamic> json) {
    // Parse record if present (will be null for deleted posts)
    PostRecord? record;
    if (json['record'] != null && json['record'] is Map<String, dynamic>) {
      record = PostRecord.fromJson(json['record'] as Map<String, dynamic>);
    }

    return PostView(
      uri: json['uri'] as String,
      cid: json['cid'] as String,
      rkey: json['rkey'] as String,
      author: AuthorView.fromJson(json['author'] as Map<String, dynamic>),
      community: CommunityRef.fromJson(
        json['community'] as Map<String, dynamic>,
      ),
      createdAt: DateTime.parse(json['createdAt'] as String),
      indexedAt: DateTime.parse(json['indexedAt'] as String),
      record: record,
      isDeleted: json['isDeleted'] as bool? ?? false,
      deletionReason: json['deletionReason'] as String?,
      stats: PostStats.fromJson(json['stats'] as Map<String, dynamic>),
      embed: json['embed'] != null
          ? PostEmbed.fromJson(
              json['embed'] as Map<String, dynamic>,
              recordEmbed: recordEmbedOf(json['record']),
            )
          : null,
      viewer: json['viewer'] != null
          ? ViewerState.fromJson(json['viewer'] as Map<String, dynamic>)
          : null,
      // Tolerant: a throw here would drop the post from its feed.
      moderation: ModerationView.tryParse(json['moderation']),
      communityRemoval: CommunityRemoval.tryParse(json['communityRemoval']),
    );
  }
  final String uri;
  final String cid;
  final String rkey;
  final AuthorView author;
  final CommunityRef community;
  final DateTime createdAt;
  final DateTime indexedAt;
  final PostRecord? record;

  /// Whether this post has been deleted
  final bool isDeleted;

  /// Reason for deletion (e.g., "author", "moderator"), null if not deleted
  final String? deletionReason;
  final PostStats stats;
  final PostEmbed? embed;
  final ViewerState? viewer;

  /// Effective server moderation state; null when the server sent none.
  final ModerationView? moderation;

  /// The community moderators' removal, present only on the author's view.
  final CommunityRemoval? communityRemoval;

  /// Convenience getter for the post title from [record].
  ///
  /// Returns null when [record] is null (e.g., for deleted posts) or when
  /// the post has no title.
  String? get title => record?.title;

  /// Convenience getter for the post text content from [record].
  ///
  /// Returns empty string when [record] is null (e.g., for deleted posts).
  /// Check [isDeleted] to distinguish between deleted posts and posts that
  /// genuinely have no content.
  String get text => record?.content ?? '';

  /// Rich text facets for the post content (links, mentions, hashtags) from
  /// [record].
  ///
  /// Returns null when [record] is null or when the post has no facets.
  List<RichTextFacet>? get facets => record?.facets;

  /// Whether the author self-labelled this post as sensitive or a moderator
  /// applied an nsfw content label.
  bool get isSensitive =>
      (record?.labels.contains('nsfw') ?? false) ||
      (moderation?.contentLabels.any((label) => label.value == 'nsfw') ??
          false);

  /// Whether [title] repeats the text of the quoted Bluesky post.
  ///
  /// Full post views render the quoted post's text inside the embed card, so
  /// they hide a title that merely restates it. Compact views keep the title.
  /// The title counts as a duplicate when it is the quoted text, or exactly
  /// the title the bluesky-topics aggregator builds from it: "{name}: {text}"
  /// with name the displayName or handle, cut to 279 code points plus "…"
  /// when longer than 280. Comparison ignores leading/trailing whitespace and
  /// treats any whitespace run (including newlines) as a single space.
  bool get titleDuplicatesBlueskyEmbed {
    final resolved = embed?.blueskyPost?.resolved;
    if (resolved == null || resolved.unavailable) {
      return false;
    }
    final normalizedTitle = _normalizeWhitespace(title ?? '');
    if (normalizedTitle.isEmpty) {
      return false;
    }
    final normalizedText = _normalizeWhitespace(resolved.text);
    // A non-empty title cannot repeat empty text, and the aggregator titles
    // a text-less post "{name} on Bluesky", not "{name}: ".
    if (normalizedText.isEmpty) {
      return false;
    }
    final displayName = resolved.author.displayName?.trim();
    final candidates = [
      normalizedText,
      if (displayName != null && displayName.isNotEmpty)
        _aggregatorTitle(displayName, resolved.text),
      _aggregatorTitle(resolved.author.handle, resolved.text),
    ];
    return candidates.contains(normalizedTitle);
  }

  /// The whitespace-normalized title bluesky-topics writes for a post by
  /// [name] with [text], cut by code points as the aggregator does.
  static String _aggregatorTitle(String name, String text) {
    final full = '$name: ${_normalizeWhitespace(text)}';
    final runes = full.runes;
    if (runes.length <= 280) {
      return _normalizeWhitespace(full);
    }
    return _normalizeWhitespace('${String.fromCharCodes(runes.take(279))}…');
  }

  static final _whitespaceRun = RegExp(r'\s+');

  static String _normalizeWhitespace(String value) =>
      value.trim().replaceAll(_whitespaceRun, ' ');

  /// Returns a copy with the given fields replaced.
  ///
  /// Omitted fields are carried over; passing null does not clear a field
  /// (nothing needs to null out a field, and rebuilding a post while
  /// silently dropping [viewer] or the deletion flags is the bug this
  /// exists to prevent).
  PostView copyWith({
    String? uri,
    String? cid,
    String? rkey,
    AuthorView? author,
    CommunityRef? community,
    DateTime? createdAt,
    DateTime? indexedAt,
    PostRecord? record,
    bool? isDeleted,
    String? deletionReason,
    PostStats? stats,
    PostEmbed? embed,
    ViewerState? viewer,
    ModerationView? moderation,
    CommunityRemoval? communityRemoval,
  }) {
    return PostView(
      uri: uri ?? this.uri,
      cid: cid ?? this.cid,
      rkey: rkey ?? this.rkey,
      author: author ?? this.author,
      community: community ?? this.community,
      createdAt: createdAt ?? this.createdAt,
      indexedAt: indexedAt ?? this.indexedAt,
      record: record ?? this.record,
      isDeleted: isDeleted ?? this.isDeleted,
      deletionReason: deletionReason ?? this.deletionReason,
      stats: stats ?? this.stats,
      embed: embed ?? this.embed,
      viewer: viewer ?? this.viewer,
      moderation: moderation ?? this.moderation,
      communityRemoval: communityRemoval ?? this.communityRemoval,
    );
  }

  /// A copy without [communityRemoval], which only the post's author may
  /// see.
  PostView withoutCommunityRemoval() => PostView(
    uri: uri,
    cid: cid,
    rkey: rkey,
    author: author,
    community: community,
    createdAt: createdAt,
    indexedAt: indexedAt,
    record: record,
    isDeleted: isDeleted,
    deletionReason: deletionReason,
    stats: stats,
    embed: embed,
    viewer: viewer,
    moderation: moderation,
  );
}

class AuthorView {
  AuthorView({
    required this.did,
    required this.handle,
    this.displayName,
    this.avatar,
    this.aggregator = false,
  });

  factory AuthorView.fromJson(Map<String, dynamic> json) {
    return AuthorView(
      did: json['did'] as String,
      handle: json['handle'] as String,
      displayName: json['displayName'] as String?,
      avatar: json['avatar'] as String?,
      aggregator: json['aggregator'] == true,
    );
  }
  final String did;
  final String handle;
  final String? displayName;
  final String? avatar;

  /// Whether the account is a registered Coves aggregator (an automated
  /// account); the appview omits the key otherwise.
  final bool aggregator;
}

class CommunityRef {
  CommunityRef({
    required this.did,
    required this.name,
    this.origin,
    this.originSoftware,
    this.handle,
    this.avatar,
    this.viewer,
  });

  factory CommunityRef.fromJson(Map<String, dynamic> json) {
    return CommunityRef(
      did: json['did'] as String,
      name: json['name'] as String,
      // Cosmetic field: a wrong-typed value must not sink the whole item.
      origin: json['origin'] is String ? json['origin'] as String : null,
      originSoftware: json['originSoftware'] is String
          ? json['originSoftware'] as String
          : null,
      handle: json['handle'] as String?,
      avatar: json['avatar'] as String?,
      viewer: json['viewer'] != null
          ? CommunityRefViewerState.fromJson(
              json['viewer'] as Map<String, dynamic>,
            )
          : null,
    );
  }
  final String did;
  final String name;

  /// Origin instance domain (e.g. `coves.social`, `lemmy.world`).
  /// Optional until the appview ships it; display falls back to [handle].
  final String? origin;

  /// Origin software name (lowercase nodeinfo name, e.g. `lemmy`).
  final String? originSoftware;
  final String? handle;
  final String? avatar;

  /// Current user's relationship with this community (if available)
  final CommunityRefViewerState? viewer;
}

/// Viewer state for community ref embedded in posts
class CommunityRefViewerState {
  CommunityRefViewerState({this.subscribed});

  factory CommunityRefViewerState.fromJson(Map<String, dynamic> json) {
    return CommunityRefViewerState(subscribed: json['subscribed'] as bool?);
  }

  /// Whether the current user is subscribed to this community
  final bool? subscribed;
}

class PostStats {
  PostStats({
    required this.upvotes,
    required this.downvotes,
    required this.score,
    required this.commentCount,
  });

  factory PostStats.fromJson(Map<String, dynamic> json) {
    return PostStats(
      upvotes: json['upvotes'] as int,
      downvotes: json['downvotes'] as int,
      score: json['score'] as int,
      commentCount: json['commentCount'] as int,
    );
  }
  final int upvotes;
  final int downvotes;
  final int score;
  final int commentCount;

  /// Returns a copy with the given fields replaced.
  ///
  /// Omitted fields are carried over; passing null does not clear a field.
  PostStats copyWith({
    int? upvotes,
    int? downvotes,
    int? score,
    int? commentCount,
  }) {
    return PostStats(
      upvotes: upvotes ?? this.upvotes,
      downvotes: downvotes ?? this.downvotes,
      score: score ?? this.score,
      commentCount: commentCount ?? this.commentCount,
    );
  }
}

/// An embed attached to a post, discriminated by its lexicon `$type`.
///
/// The appview serves embeds as a `$type`-tagged union. Hydration is
/// all-or-nothing: when it fails, the *record* shape (no `#view` suffix) is
/// served with atproto blob refs instead of URLs. Those are unrenderable, so
/// they parse to [UnknownPostEmbed] — the client must never build blob URLs
/// itself, media has to flow through the appview's proxied URLs.
sealed class PostEmbed {
  const PostEmbed({required this.type, required this.data});

  /// Parses any embed json. Never throws on map input: anything unrecognized
  /// or malformed degrades to [UnknownPostEmbed].
  ///
  /// [recordEmbed] is the raw `embed` of the stored record the view was
  /// hydrated from. The `images#view` carries no MIME type, so the record's
  /// blobs are the only place a gallery image is known to be a GIF; see
  /// [EmbedImage.isGif]. Its shape is never trusted.
  factory PostEmbed.fromJson(Map<String, dynamic> json, {Object? recordEmbed}) {
    final rawType = json[r'$type'];
    final embedType = rawType is String ? rawType : 'unknown';
    final record = recordEmbed is Map<String, dynamic> ? recordEmbed : null;

    if (embedType == EmbedTypes.imagesView) {
      final images = _parseEmbedImages(
        json['images'],
        recordImages: record?[r'$type'] == EmbedTypes.images
            ? record!['images']
            : null,
      );
      if (images == null) {
        return UnknownPostEmbed(type: embedType, data: json);
      }
      return ImagesPostEmbed(type: embedType, images: images, data: json);
    }

    if (embedType == EmbedTypes.imagesWithAttachmentView) {
      // The gallery is a nested `images#view`, not a bare list.
      final imagesView = json['images'];
      final recordGallery = record?[r'$type'] == EmbedTypes.imagesWithAttachment
          ? record!['images']
          : null;
      final images = imagesView is Map<String, dynamic>
          ? _parseEmbedImages(
              imagesView['images'],
              recordImages: recordGallery is Map<String, dynamic>
                  ? recordGallery['images']
                  : null,
            )
          : null;
      if (images == null) {
        return UnknownPostEmbed(type: embedType, data: json);
      }
      return ImagesWithAttachmentPostEmbed(
        type: embedType,
        images: images,
        attachment: _parseEmbedAttachment(json['attachment']),
        data: json,
      );
    }

    if (embedType == EmbedTypes.videoView) {
      final video = json['video'];
      final thumbnail = json['thumbnail'];
      if (video is! String ||
          !_isRenderableMediaUrl(video) ||
          thumbnail is! String? ||
          (thumbnail != null && !_isRenderableMediaUrl(thumbnail))) {
        return UnknownPostEmbed(type: embedType, data: json);
      }
      final duration = json['duration'];
      return VideoPostEmbed(
        type: embedType,
        video: video,
        thumbnail: thumbnail,
        alt: parseAltText(json['alt']),
        duration: duration is int ? duration : null,
        data: json,
      );
    }

    // Unhydrated record shapes carry blob refs, never renderable URLs.
    if (embedType == EmbedTypes.images ||
        embedType == EmbedTypes.imagesWithAttachment ||
        embedType == EmbedTypes.video) {
      return UnknownPostEmbed(type: embedType, data: json);
    }

    if (embedType == EmbedTypes.post || embedType == EmbedTypes.postView) {
      try {
        return QuotePostEmbed(
          type: embedType,
          post: BlueskyPostEmbed.fromJson(json),
          data: json,
        );
        // Broader than FormatException: a defensive backstop for any
        // non-FormatException error left in BlueskyPostEmbed parsing.
      } on Object catch (e) {
        if (kDebugMode) {
          debugPrint(
            'PostEmbed: unparseable $embedType embed: ${e.runtimeType}',
          );
        }
        return UnknownPostEmbed(type: embedType, data: json);
      }
    }

    if (embedType == EmbedTypes.external ||
        embedType == EmbedTypes.externalView) {
      final external = json['external'];
      if (external is Map<String, dynamic>) {
        // ExternalEmbed.fromJson casts its fields without checking, and
        // EmbedSource.fromJson throws outright on a bad source url. Wrap
        // the whole branch so any of that — including future drift —
        // degrades to an unrenderable embed instead of escaping.
        try {
          return ExternalPostEmbed(
            type: embedType,
            external: ExternalEmbed.fromJson(external),
            data: json,
          );
        } on Object {
          if (kDebugMode) {
            debugPrint('PostEmbed: unparseable $embedType external payload');
          }
          return UnknownPostEmbed(type: embedType, data: json);
        }
      }
    }

    // Fallback: if no typed embed was parsed but we have a uri field at the
    // top level, treat it as an external link embed. This handles cases where
    // the backend returns simple link embeds without the full $type wrapper.
    // Media embeds are excluded above so a malformed images/video embed that
    // happens to carry a uri stays unknown rather than rendering as a link.
    if (json['uri'] is String) {
      if (kDebugMode) {
        debugPrint(
          'PostEmbed fallback: treating unrecognized embed as external link.',
        );
      }
      // Guarded for the same reason as the typed branch above: the fallback
      // hands the whole embed to the same unchecked casts.
      try {
        return ExternalPostEmbed(
          type: embedType,
          external: ExternalEmbed.fromJson(json),
          data: json,
        );
      } on Object {
        if (kDebugMode) {
          debugPrint('PostEmbed fallback: payload was not a usable link');
        }
        return UnknownPostEmbed(type: embedType, data: json);
      }
    }

    return UnknownPostEmbed(type: embedType, data: json);
  }

  /// The raw `$type`, or `'unknown'` when the embed carried no usable one.
  final String type;

  /// The raw embed json, preserved so unrecognized shapes are not lost.
  final Map<String, dynamic> data;

  /// The link payload — non-null only on [ExternalPostEmbed].
  ExternalEmbed? get external => null;

  /// The quoted Bluesky post — non-null only on [QuotePostEmbed].
  BlueskyPostEmbed? get blueskyPost => null;
}

/// An external link card.
final class ExternalPostEmbed extends PostEmbed {
  const ExternalPostEmbed({
    required super.type,
    required this.external,
    required super.data,
  });

  @override
  final ExternalEmbed external;
}

/// A quoted Bluesky post.
final class QuotePostEmbed extends PostEmbed {
  const QuotePostEmbed({
    required super.type,
    required this.post,
    required super.data,
  });

  /// Reference to the quoted post, with resolved data when the appview
  /// managed to fetch it.
  final BlueskyPostEmbed post;

  @override
  BlueskyPostEmbed get blueskyPost => post;
}

/// A hydrated image gallery. [images] is guaranteed non-empty and every entry
/// has renderable urls — a partially hydrated gallery parses as unknown.
final class ImagesPostEmbed extends PostEmbed {
  /// Throws [ArgumentError] when [images] is empty. Checked rather than
  /// asserted because asserts are stripped in release, and an empty gallery
  /// would reach the widgets as a `first` on an empty list.
  ImagesPostEmbed({
    required super.type,
    required List<EmbedImage> images,
    required super.data,
  }) : images = List.unmodifiable(images) {
    if (images.isEmpty) {
      throw ArgumentError.value(
        images,
        'images',
        'ImagesPostEmbed requires at least one image',
      );
    }
  }

  final List<EmbedImage> images;
}

/// A hydrated image gallery with an optional attachment, parsed from an
/// `imagesWithAttachment#view` whose `images` is a nested `images#view`.
/// [images] holds the same guarantees as on [ImagesPostEmbed]; [attachment]
/// is null when the view carried none, or one this client does not
/// recognize.
final class ImagesWithAttachmentPostEmbed extends PostEmbed {
  /// Throws [ArgumentError] when [images] is empty, for the same reason as
  /// [ImagesPostEmbed].
  ImagesWithAttachmentPostEmbed({
    required super.type,
    required List<EmbedImage> images,
    this.attachment,
    required super.data,
  }) : images = List.unmodifiable(images) {
    if (images.isEmpty) {
      throw ArgumentError.value(
        images,
        'images',
        'ImagesWithAttachmentPostEmbed requires at least one image',
      );
    }
  }

  final List<EmbedImage> images;
  final EmbedAttachment? attachment;

  /// The link, when the attachment is an [ExternalAttachment].
  @override
  ExternalEmbed? get external => switch (attachment) {
    ExternalAttachment(:final external) => external,
    _ => null,
  };
}

/// What an [ImagesWithAttachmentPostEmbed] carries next to its images.
sealed class EmbedAttachment {
  const EmbedAttachment();
}

/// A link attachment, parsed from a flattened `external#viewExternal`.
final class ExternalAttachment extends EmbedAttachment {
  const ExternalAttachment(this.external);

  final ExternalEmbed external;
}

/// A quoted post, Coves or Bluesky, referenced only by its strongRef (nested
/// under `post` in the `post#view`). The appview does not resolve nested
/// quotes, so there is nothing to render.
final class QuoteAttachment extends EmbedAttachment {
  const QuoteAttachment({required this.uri, required this.cid});

  final String uri;
  final String cid;
}

/// A hydrated video with a playable url.
final class VideoPostEmbed extends PostEmbed {
  const VideoPostEmbed({
    required super.type,
    required this.video,
    required super.data,
    this.thumbnail,
    this.alt,
    this.duration,
  });

  /// Playable video url served by the appview.
  final String video;

  /// Poster image url, when the appview provided one.
  final String? thumbnail;

  /// Alt text supplied by the author.
  final String? alt;

  /// Video length in seconds, when known.
  final int? duration;
}

/// An embed this client cannot render: an unknown `$type`, an unhydrated
/// record shape, or a malformed payload. Renders as no media.
final class UnknownPostEmbed extends PostEmbed {
  const UnknownPostEmbed({required super.type, required super.data});
}

/// A single image from a hydrated gallery embed.
class EmbedImage {
  const EmbedImage({
    required this.thumb,
    required this.fullsize,
    this.alt,
    this.aspectRatio,
    this.isGif = false,
  }) : localFile = null;

  /// An image drawn from a local file rather than the network.
  ///
  /// Only the optimistic copy of a freshly created post uses this: its blobs
  /// are not served until the record is indexed. [thumb] and [fullsize] hold
  /// the file's URI, which keys the image but is never fetched.
  EmbedImage.local(File file, {this.alt, this.aspectRatio, this.isGif = false})
    : localFile = file,
      thumb = file.uri.toString(),
      fullsize = file.uri.toString();

  /// Feed-sized rendering url (800w).
  final String thumb;

  /// Lightbox-sized rendering url (1600w).
  final String fullsize;

  /// The file to draw instead of fetching [thumb] or [fullsize].
  final File? localFile;

  /// Alt text supplied by the author.
  final String? alt;

  /// Intrinsic dimensions, used to reserve layout space before load.
  final EmbedAspectRatio? aspectRatio;

  /// Whether the stored blob is an animated GIF.
  final bool isGif;
}

/// Intrinsic dimensions of an embedded image.
class EmbedAspectRatio {
  /// Throws [ArgumentError] on a dimension below 1. Checked rather than
  /// asserted: asserts are stripped in release, and a zero height would
  /// reach the layout as a division by zero.
  EmbedAspectRatio({required this.width, required this.height}) {
    if (width < 1) {
      throw ArgumentError.value(width, 'width', 'must be at least 1');
    }
    if (height < 1) {
      throw ArgumentError.value(height, 'height', 'must be at least 1');
    }
  }

  final int width;
  final int height;
}

/// Whether a hydrated media url is safe to hand to the image/video stack.
///
/// The appview's hydration no-ops on `#view` types and the firehose consumer
/// stores embeds verbatim, so a federated repo can publish a pre-stamped view
/// carrying `file://`, `content://` or `javascript:` urls. The model is the
/// last line of defence, so it applies the app-wide web allowlist —
/// [isAllowedWebUrl], the same predicate `UrlLauncher` enforces for outbound
/// links: http(s) with a host.
bool _isRenderableMediaUrl(String url) => isAllowedWebUrl(url);

/// Lexicon caps for a hydrated gallery: at most 8 images, alt text at most
/// 10000 characters.
const int _maxGalleryImages = 8;
const int _maxAltLength = 10000;

/// Reads alt text, truncated to the lexicon's limit.
///
/// Lenient about type — alt is decorative enough that a malformed one is
/// dropped rather than poisoning the embed — but not about length: nothing
/// downstream bounds it before it reaches the semantics tree.
String? parseAltText(Object? raw) {
  if (raw is! String) {
    return null;
  }
  return raw.length > _maxAltLength ? raw.substring(0, _maxAltLength) : raw;
}

/// Parses the `images` list of a hydrated gallery embed.
///
/// Returns null when the gallery must not be rendered at all: a missing,
/// non-list or empty value, or any entry lacking a String `thumb` and
/// `fullsize` (e.g. one still carrying a blob ref) or carrying one that is
/// not an http(s) url. This mirrors the appview's all-or-nothing hydration —
/// half a gallery is never shown, and one hostile url poisons the rest.
///
/// [recordImages] is the record's own `images` list, index-aligned with the
/// view's; it only sets [EmbedImage.isGif]. When it is not a list of the
/// same length, no image is flagged.
List<EmbedImage>? _parseEmbedImages(Object? raw, {Object? recordImages}) {
  // The lexicon caps a gallery at 8 and the appview never serves more, so a
  // longer list is a malformed or hostile record rather than something to
  // render partially. Checked before the loop so an absurd list costs a
  // length read, not a walk.
  if (raw is! List || raw.isEmpty || raw.length > _maxGalleryImages) {
    return null;
  }

  final aligned = recordImages is List && recordImages.length == raw.length
      ? recordImages
      : null;
  final images = <EmbedImage>[];
  for (final (index, entry) in raw.indexed) {
    if (entry is! Map<String, dynamic>) {
      return null;
    }

    final thumb = entry['thumb'];
    final fullsize = entry['fullsize'];
    if (thumb is! String ||
        fullsize is! String ||
        !_isRenderableMediaUrl(thumb) ||
        !_isRenderableMediaUrl(fullsize)) {
      return null;
    }

    images.add(
      EmbedImage(
        thumb: thumb,
        fullsize: fullsize,
        alt: parseAltText(entry['alt']),
        aspectRatio: _parseEmbedAspectRatio(entry['aspectRatio']),
        isGif: aligned != null && _isGifBlob(aligned[index]),
      ),
    );
  }

  return images;
}

/// The raw `embed` of a post or comment record, or null when [record] is
/// not a map.
Object? recordEmbedOf(Object? record) =>
    record is Map<String, dynamic> ? record['embed'] : null;

/// Whether a record image entry (`{image: blob, alt}`) stores an
/// `image/gif` blob.
bool _isGifBlob(Object? recordImage) {
  if (recordImage is! Map<String, dynamic>) {
    return false;
  }
  final blob = recordImage['image'];
  return blob is Map<String, dynamic> && blob['mimeType'] == 'image/gif';
}

/// Parses an `imagesWithAttachment#view` attachment, or null when it is
/// absent, malformed or of a type this client does not render. A bad
/// attachment never costs the images, so it is dropped rather than rejected.
///
/// An `external#viewExternal` is flattened (`uri` at the top level); a
/// `post#view` nests its strongRef under `post` (`{post: {uri, cid}}`).
EmbedAttachment? _parseEmbedAttachment(Object? raw) {
  if (raw is! Map<String, dynamic>) {
    return null;
  }

  final type = raw[r'$type'];

  if (type == EmbedTypes.externalViewExternal) {
    if (raw['uri'] is! String) {
      return null;
    }
    // Same unchecked casts as the external branch of PostEmbed.fromJson.
    try {
      return ExternalAttachment(ExternalEmbed.fromJson(raw));
    } on Object {
      if (kDebugMode) {
        debugPrint('PostEmbed: unparseable imagesWithAttachment link');
      }
      return null;
    }
  }

  if (type == EmbedTypes.postView) {
    final strongRef = raw['post'];
    if (strongRef is! Map<String, dynamic>) {
      return null;
    }
    final uri = strongRef['uri'];
    final cid = strongRef['cid'];
    return uri is String && cid is String
        ? QuoteAttachment(uri: uri, cid: cid)
        : null;
  }

  return null;
}

/// Parses an image `aspectRatio`, or null when it is absent or malformed.
///
/// A bad ratio only costs layout hinting, so it is dropped without
/// rejecting the image itself.
EmbedAspectRatio? _parseEmbedAspectRatio(Object? raw) {
  if (raw is! Map) {
    return null;
  }

  final width = raw['width'];
  final height = raw['height'];
  if (width is! int || height is! int || width < 1 || height < 1) {
    return null;
  }

  return EmbedAspectRatio(width: width, height: height);
}

class ExternalEmbed {
  ExternalEmbed({
    required this.uri,
    this.title,
    this.description,
    this.thumb,
    this.domain,
    this.embedType,
    this.provider,
    this.images,
    this.totalCount,
    this.sources,
  });

  factory ExternalEmbed.fromJson(Map<String, dynamic> json) {
    // Thumb is always a string URL (backend transforms blob refs
    // before sending)

    // Handle images array if present
    List<Map<String, dynamic>>? imagesList;
    if (json['images'] != null && json['images'] is List) {
      imagesList = (json['images'] as List)
          .whereType<Map<String, dynamic>>()
          .toList();
    }

    // Handle sources array if present
    List<EmbedSource>? sourcesList;
    if (json['sources'] != null && json['sources'] is List) {
      sourcesList = (json['sources'] as List)
          .whereType<Map<String, dynamic>>()
          .map(EmbedSource.fromJson)
          .toList();
    }

    return ExternalEmbed(
      uri: json['uri'] as String,
      title: json['title'] as String?,
      description: json['description'] as String?,
      thumb: json['thumb'] as String?,
      domain: json['domain'] as String?,
      embedType: json['embedType'] as String?,
      provider: json['provider'] as String?,
      images: imagesList,
      totalCount: json['totalCount'] as int?,
      sources: sourcesList,
    );
  }
  final String uri;
  final String? title;
  final String? description;
  final String? thumb;

  /// Author-declared, unverified; never display as the link's site.
  final String? domain;
  final String? embedType;
  final String? provider;
  final List<Map<String, dynamic>>? images;
  final int? totalCount;
  final List<EmbedSource>? sources;
}

/// A source link aggregated into a megathread
class EmbedSource {
  EmbedSource({required this.uri, this.title, this.domain});

  factory EmbedSource.fromJson(Map<String, dynamic> json) {
    final uri = json['uri'];
    if (uri == null || uri is! String || uri.isEmpty) {
      throw const FormatException(
        'EmbedSource: Required field "uri" is missing or invalid',
      );
    }

    // Validate URI scheme and host for security
    if (!isAllowedWebUrl(uri)) {
      throw FormatException(
        'EmbedSource: URI has invalid or unsupported scheme: $uri',
      );
    }

    return EmbedSource(
      uri: uri,
      title: json['title'] as String?,
      domain: json['domain'] as String?,
    );
  }

  final String uri;
  final String? title;

  /// Author-declared, unverified; never display as the link's site.
  final String? domain;

  @override
  String toString() => 'EmbedSource(uri: $uri, title: $title, domain: $domain)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EmbedSource &&
          runtimeType == other.runtimeType &&
          uri == other.uri &&
          title == other.title &&
          domain == other.domain;

  @override
  int get hashCode => Object.hash(uri, title, domain);
}

class FeedReason {
  FeedReason({required this.type, required this.data});

  factory FeedReason.fromJson(Map<String, dynamic> json) {
    return FeedReason(type: json[r'$type'] as String? ?? 'unknown', data: json);
  }
  final String type;
  final Map<String, dynamic> data;
}
