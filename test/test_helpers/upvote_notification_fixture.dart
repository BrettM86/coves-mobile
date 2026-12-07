const aliceUpvoter = <String, dynamic>{
  'did': 'did:plc:alice',
  'handle': 'alice.test',
  'displayName': 'Alice',
  'avatar': 'https://cdn.test/alice.png',
};
const bobUpvoter = <String, dynamic>{
  'did': 'did:plc:bob',
  'handle': 'bob.test',
};
const carolUpvoter = <String, dynamic>{
  'did': 'did:plc:carol',
  'handle': 'carol.test',
  'displayName': 'Carol',
  'avatar': 'https://cdn.test/carol.png',
};
const didOnlyUpvoter = <String, dynamic>{'did': 'did:plc:ghost'};

const postUri = 'at://did:plc:me/social.coves.community.postv2/3kpost';
const commentUri = 'at://did:plc:me/social.coves.community.comment/3kcomment';
const postSubject = <String, dynamic>{'uri': postUri, 'cid': 'bafysubject'};
const commentSubject = <String, dynamic>{
  'uri': commentUri,
  'cid': 'bafysubject',
};

Map<String, dynamic> upvoteWire({
  List<Map<String, dynamic>>? upvoters,
  int? count,
  Map<String, dynamic> subject = postSubject,
  Map<String, dynamic> rootPost = const {'uri': postUri, 'cid': 'bafyroot'},
}) => {
  'reason': 'upvote',
  'sortAt': '2026-10-01T12:00:00.000Z',
  'isRead': true,
  'rootPost': rootPost,
  'subject': subject,
  'upvoteCount': ?count,
  'recentUpvoters': ?upvoters,
};

/// A contentLabeled or appealResolved notification as delivered by
/// listNotifications: a subject and, only for a comment subject, its root
/// post; never an author or a record.
Map<String, dynamic> labelNotificationWire({
  String reason = 'contentLabeled',
  Map<String, dynamic> subject = postSubject,
  Map<String, dynamic>? rootPost,
  String? appealOutcome,
  String sortAt = '2026-10-09T12:00:00.000Z',
}) => {
  'reason': reason,
  'sortAt': sortAt,
  'isRead': true,
  'subject': subject,
  'rootPost': ?rootPost,
  'appealOutcome': ?appealOutcome,
};

/// The root post of [commentSubject], for label notifications on a comment.
const commentSubjectRootPost = <String, dynamic>{
  'uri': postUri,
  'cid': 'bafyroot',
};

/// The community a ban or removal fixture is about, as the backend sends it:
/// did, handle and name, no origin.
const gardeningCommunity = <String, dynamic>{
  'did': 'did:plc:gardening',
  'handle': 'c-gardening.coves.social',
  'name': 'gardening',
};

/// A communityBanned or communityUnbanned notification as delivered by
/// listNotifications: a community and optional ban details; never a subject,
/// root post, record or author. A null argument leaves its key out.
Map<String, dynamic> banNotificationWire({
  String reason = 'communityBanned',
  Object? community = gardeningCommunity,
  Object? banReason,
  Object? banExpiresAt,
  Object? moderator,
  String sortAt = '2026-12-01T12:00:00.000Z',
}) => {
  'reason': reason,
  'sortAt': sortAt,
  'isRead': false,
  'community': ?community,
  'banReason': ?banReason,
  'banExpiresAt': ?banExpiresAt,
  'moderator': ?moderator,
};

/// A contentRemoved or contentRestored notification as delivered by
/// listNotifications: a subject, its root post only for a comment subject,
/// the community and the removal details. A null argument leaves its key out.
Map<String, dynamic> removalNotificationWire({
  String reason = 'contentRemoved',
  Object? subject = postSubject,
  Object? rootPost,
  Object? community = gardeningCommunity,
  Object? removalScope = 'community',
  Object? removalCode,
  Object? removalReason,
  Object? moderator,
  String sortAt = '2026-12-01T12:00:00.000Z',
}) => {
  'reason': reason,
  'sortAt': sortAt,
  'isRead': false,
  'subject': ?subject,
  'rootPost': ?rootPost,
  'community': ?community,
  'removalScope': ?removalScope,
  'removalCode': ?removalCode,
  'removalReason': ?removalReason,
  'moderator': ?moderator,
};
