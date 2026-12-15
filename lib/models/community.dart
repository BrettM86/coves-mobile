// Community data models for Coves
//
// These models match the backend API structure from:
// GET /xrpc/social.coves.community.list
// POST /xrpc/social.coves.community.post.create

import 'package:flutter/foundation.dart';

import 'post_embed_input.dart';

/// Response from GET /xrpc/social.coves.community.list
class CommunitiesResponse {
  CommunitiesResponse({required this.communities, this.cursor});

  factory CommunitiesResponse.fromJson(Map<String, dynamic> json) {
    // Handle a null or non-list communities array from the backend
    final communitiesData = json['communities'];
    final communitiesList = <CommunityView>[];

    // Parse community items, skipping any that fail to parse so one
    // malformed community never kills the whole list. `on Object` because
    // a bad cast raises a TypeError, which escapes `on Exception`.
    if (communitiesData is List) {
      for (final item in communitiesData) {
        if (item is! Map<String, dynamic>) {
          continue;
        }
        try {
          communitiesList.add(CommunityView.fromJson(item));
        } on Object catch (e) {
          if (kDebugMode) {
            debugPrint('⚠️ Skipping malformed community: ${e.runtimeType}');
          }
        }
      }
    }

    final cursor = json['cursor'];
    return CommunitiesResponse(
      communities: communitiesList,
      cursor: cursor is String ? cursor : null,
    );
  }

  final List<CommunityView> communities;
  final String? cursor;
}

/// Full community view data
class CommunityView {
  CommunityView({
    required this.did,
    required this.name,
    this.origin,
    this.originSoftware,
    this.originUrl,
    this.handle,
    this.displayName,
    this.description,
    this.avatar,
    this.banner,
    this.visibility,
    this.subscriberCount,
    this.memberCount,
    this.postCount,
    this.viewer,
  });

  factory CommunityView.fromJson(Map<String, dynamic> json) {
    return CommunityView(
      did: json['did'] as String,
      name: json['name'] as String,
      // Cosmetic field: a wrong-typed value must not sink the whole item.
      origin: json['origin'] is String ? json['origin'] as String : null,
      originSoftware: json['originSoftware'] is String
          ? json['originSoftware'] as String
          : null,
      originUrl: json['originUrl'] is String
          ? json['originUrl'] as String
          : null,
      handle: json['handle'] as String?,
      displayName: json['displayName'] as String?,
      description: json['description'] as String?,
      avatar: json['avatar'] as String?,
      // Cosmetic field, like origin.
      banner: json['banner'] is String ? json['banner'] as String : null,
      visibility: json['visibility'] as String?,
      subscriberCount: json['subscriberCount'] as int?,
      memberCount: json['memberCount'] as int?,
      postCount: json['postCount'] as int?,
      viewer: json['viewer'] != null
          ? CommunityViewerState.fromJson(
              json['viewer'] as Map<String, dynamic>,
            )
          : null,
    );
  }

  /// Community DID (decentralized identifier)
  final String did;

  /// Community name (unique identifier)
  final String name;

  /// Origin instance domain (e.g. `coves.social`, `lemmy.world`).
  /// Optional until the appview ships it; display falls back to [handle].
  final String? origin;

  /// Software of a bridged community's origin (e.g. `lemmy`, `piefed`);
  /// null for native Coves communities.
  final String? originSoftware;

  /// The community's page on its origin instance, for bridged communities
  /// (e.g. `https://lemmy.world/c/selfhosted`).
  final String? originUrl;

  /// Community handle
  final String? handle;

  /// Display name for UI
  final String? displayName;

  /// Community description
  final String? description;

  /// Avatar URL
  final String? avatar;

  /// Banner image URL, drawn across the community header when it is an
  /// allowed web URL; null when missing or not a string.
  final String? banner;

  /// Visibility setting (e.g., "public", "private")
  final String? visibility;

  /// Number of subscribers
  final int? subscriberCount;

  /// Number of members
  final int? memberCount;

  /// Number of posts
  final int? postCount;

  /// Current user's relationship with this community
  final CommunityViewerState? viewer;
}

/// Current user's relationship with a community
/// The viewer's role in a community. Any role string the app does not know
/// is [unknown].
enum CommunityRole { owner, moderator, unknown }

/// A community moderation action the viewer may take.
enum CommunityAction {
  banAccount,
  unbanAccount,
  grantRole,
  removeRole,
  transferOwnership,
}

class CommunityViewerState {
  CommunityViewerState({
    this.subscribed,
    this.member,
    this.role,
    this.banned,
    this.banReason,
    this.banExpiresAt,
    this.invitation,
    this.communityModeration = const {},
  });

  factory CommunityViewerState.fromJson(Map<String, dynamic> json) {
    return CommunityViewerState(
      subscribed: json['subscribed'] as bool?,
      member: json['member'] as bool?,
      role: _parseRole(json['role']),
      banned: json['banned'] is bool ? json['banned'] as bool : null,
      banReason: json['banReason'] is String
          ? json['banReason'] as String
          : null,
      banExpiresAt: _parseUtc(json['banExpiresAt']),
      invitation: CommunityViewerInvitation.tryFromJson(json['invitation']),
      communityModeration: _parseCommunityActions(json['communityModeration']),
    );
  }

  /// Whether the user is subscribed to this community
  final bool? subscribed;

  /// Whether the user is a member of this community
  final bool? member;

  /// The viewer's role in this community, if any.
  final CommunityRole? role;

  /// Whether the viewer is banned from this community.
  final bool? banned;

  /// The reason given for the viewer's ban.
  final String? banReason;

  /// When the viewer's ban ends (UTC); null for a permanent ban.
  final DateTime? banExpiresAt;

  /// The viewer's open invitation to a role in this community, if any.
  final CommunityViewerInvitation? invitation;

  /// The community moderation actions the viewer may take.
  final Set<CommunityAction> communityModeration;
}

/// An open invitation for the viewer to take [role] in a community.
class CommunityViewerInvitation {
  CommunityViewerInvitation({
    required this.id,
    required this.role,
    required this.expiresAt,
  });

  /// Null when [value] is not an invitation with an id, a known role and an
  /// expiry, so a malformed invitation never fails the community.
  static CommunityViewerInvitation? tryFromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      return null;
    }
    final id = value['id'];
    final role = _parseRole(value['role']);
    final expiresAt = _parseUtc(value['expiresAt']);
    if (id is! String ||
        role == null ||
        role == CommunityRole.unknown ||
        expiresAt == null) {
      return null;
    }
    return CommunityViewerInvitation(id: id, role: role, expiresAt: expiresAt);
  }

  final String id;
  final CommunityRole role;

  /// When the invitation lapses (UTC).
  final DateTime expiresAt;
}

/// One role holder in a community roster.
class CommunityRoleView {
  CommunityRoleView({
    required this.subject,
    required this.role,
    required this.createdAt,
  });

  final String subject;
  final CommunityRole role;
  final DateTime createdAt;
}

/// The owner and moderators of a community, as served by getModerators.
class CommunityRoster {
  CommunityRoster({this.owner, required this.moderators});

  /// Throws [FormatException] when the roster is malformed.
  factory CommunityRoster.fromJson(Map<String, dynamic> json) {
    final owner = json['owner'];
    final moderators = json['moderators'];
    if (moderators != null && moderators is! List) {
      throw const FormatException('getModerators: moderators is not a list');
    }
    return CommunityRoster(
      owner: owner == null ? null : _parseRoleView(owner),
      moderators: [
        for (final moderator in (moderators as List?) ?? const [])
          _parseRoleView(moderator),
      ],
    );
  }

  final CommunityRoleView? owner;
  final List<CommunityRoleView> moderators;
}

CommunityRole? _parseRole(Object? value) {
  if (value is! String) {
    return null;
  }
  return switch (value) {
    'owner' => CommunityRole.owner,
    'moderator' => CommunityRole.moderator,
    _ => CommunityRole.unknown,
  };
}

/// Unknown tokens are dropped; anything other than a list yields no actions.
Set<CommunityAction> _parseCommunityActions(Object? value) {
  if (value is! List) {
    return const {};
  }
  return {
    for (final token in value)
      ?switch (token) {
        'ban-account' => CommunityAction.banAccount,
        'unban-account' => CommunityAction.unbanAccount,
        'grant-role' => CommunityAction.grantRole,
        'remove-role' => CommunityAction.removeRole,
        'transfer-ownership' => CommunityAction.transferOwnership,
        _ => null,
      },
  };
}

DateTime? _parseUtc(Object? value) {
  if (value is! String) {
    return null;
  }
  return DateTime.tryParse(value)?.toUtc();
}

CommunityRoleView _parseRoleView(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('getModerators: role view is not an object');
  }
  final subject = value['subject'];
  final role = _parseRole(value['role']);
  final createdAt = _parseUtc(value['createdAt']);
  if (subject is! String || role == null || createdAt == null) {
    throw const FormatException('getModerators: malformed role view');
  }
  return CommunityRoleView(subject: subject, role: role, createdAt: createdAt);
}

/// Request body for POST /xrpc/social.coves.community.post.create
class CreatePostRequest {
  CreatePostRequest({
    required this.community,
    this.title,
    this.content,
    this.embed,
    this.langs,
    this.labels,
  });

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{'community': community};

    if (title != null) {
      json['title'] = title;
    }
    if (content != null) {
      json['content'] = content;
    }
    if (embed != null) {
      json['embed'] = embed!.toJson();
    }
    if (langs != null && langs!.isNotEmpty) {
      json['langs'] = langs;
    }
    if (labels != null) {
      json['labels'] = labels!.toJson();
    }

    return json;
  }

  /// Community DID or handle
  final String community;

  /// Post title
  final String? title;

  /// Post content/text
  final String? content;

  /// External link embed
  final ExternalEmbedInput? embed;

  /// Language codes (e.g., ["en", "es"])
  final List<String>? langs;

  /// Self-applied content labels
  final SelfLabels? labels;
}

/// Response from POST /xrpc/social.coves.community.post.create
class CreatePostResponse {
  const CreatePostResponse({required this.uri, required this.cid});

  factory CreatePostResponse.fromJson(Map<String, dynamic> json) {
    return CreatePostResponse(
      uri: json['uri'] as String,
      cid: json['cid'] as String,
    );
  }

  /// AT-URI of the created post
  final String uri;

  /// Content identifier (CID) of the created post
  final String cid;
}

/// Self-applied content labels
class SelfLabels {
  const SelfLabels({required this.values});

  Map<String, dynamic> toJson() {
    return {'values': values.map((label) => label.toJson()).toList()};
  }

  /// List of self-applied labels
  final List<SelfLabel> values;
}

/// Individual self-applied label
class SelfLabel {
  const SelfLabel({required this.val});

  Map<String, dynamic> toJson() {
    return {'val': val};
  }

  /// Label value (e.g., "nsfw", "spoiler")
  final String val;
}

/// Response from GET /xrpc/social.coves.community.getCreationAllowance
class CommunityCreationAllowance {
  const CommunityCreationAllowance({
    required this.canCreate,
    this.limit,
    this.remaining,
    this.nextAvailableAt,
  });

  /// Lenient: a missing or wrong-typed optional field parses as null.
  factory CommunityCreationAllowance.fromJson(Map<String, dynamic> json) {
    final limit = json['limit'];
    final remaining = json['remaining'];
    final nextAvailableAt = json['nextAvailableAt'];
    return CommunityCreationAllowance(
      canCreate: json['canCreate'] == true,
      limit: limit is int ? limit : null,
      remaining: remaining is int ? remaining : null,
      nextAvailableAt: nextAvailableAt is String
          ? DateTime.tryParse(nextAvailableAt)
          : null,
    );
  }

  final bool canCreate;
  final int? limit;
  final int? remaining;
  final DateTime? nextAvailableAt;
}

/// Response from POST /xrpc/social.coves.community.create
class CreateCommunityResponse {
  const CreateCommunityResponse({
    required this.uri,
    required this.cid,
    required this.did,
    required this.handle,
  });

  /// Parse response from JSON with defensive validation.
  ///
  /// Throws [FormatException] if required fields are missing or invalid.
  factory CreateCommunityResponse.fromJson(Map<String, dynamic> json) {
    final uri = json['uri'];
    final cid = json['cid'];
    final did = json['did'];
    final handle = json['handle'];

    if (uri == null || uri is! String) {
      throw const FormatException('Missing or invalid "uri" in response');
    }
    if (cid == null || cid is! String) {
      throw const FormatException('Missing or invalid "cid" in response');
    }
    if (did == null || did is! String) {
      throw const FormatException('Missing or invalid "did" in response');
    }
    if (handle == null || handle is! String) {
      throw const FormatException('Missing or invalid "handle" in response');
    }

    return CreateCommunityResponse(
      uri: uri,
      cid: cid,
      did: did,
      handle: handle,
    );
  }

  /// AT-URI of the created community profile
  final String uri;

  /// Content identifier (CID) of the created community profile
  final String cid;

  /// DID of the created community
  final String did;

  /// Scoped handle of the created community
  final String handle;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is CreateCommunityResponse &&
        other.uri == uri &&
        other.cid == cid &&
        other.did == did &&
        other.handle == handle;
  }

  @override
  int get hashCode => Object.hash(uri, cid, did, handle);

  @override
  String toString() {
    return 'CreateCommunityResponse(uri: $uri, cid: $cid, did: $did, '
        'handle: $handle)';
  }
}
