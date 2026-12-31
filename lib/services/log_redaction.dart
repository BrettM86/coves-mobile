/// Credential redaction for debug logs.
///
/// Shared by every service that prints request/response data — credentials
/// must never reach the logs, even in debug builds. Covers two shapes:
/// Authorization-header text (`Bearer <token>`) and token-like key/value
/// fields in JSON or Map.toString() output (`access_token: ...`,
/// `"refreshJwt": "..."`). Anything else (e.g. a bare token with no key
/// next to it) is NOT caught — don't log raw bodies from new token-bearing
/// endpoints on the strength of this function alone.
library;

// Even otherwise public feeds can contain session-private viewer data.
bool containsSaveData(Object? data) => switch (data) {
  Map() =>
    data.containsKey('saved') ||
        data.containsKey('saveVersion') ||
        data.values.any(containsSaveData),
  List() => data.any(containsSaveData),
  _ => false,
};

/// Community moderation, invitation and team procedures, the viewer's and
/// the community's invitation lists, the ban list and the report queue (they
/// carry reasons and DIDs), and community.get (its authenticated response
/// carries viewer.banReason and viewer.invitation). Other
/// social.coves.community routes (list, getModerators, subscribe, ...) are
/// public and keep their full logs.
const Set<String> _privateCommunityModerationPaths = {
  '/xrpc/social.coves.community.get',
  '/xrpc/social.coves.community.removePost',
  '/xrpc/social.coves.community.restorePost',
  '/xrpc/social.coves.community.removeComment',
  '/xrpc/social.coves.community.restoreComment',
  '/xrpc/social.coves.community.banAccount',
  '/xrpc/social.coves.community.unbanAccount',
  '/xrpc/social.coves.community.listBans',
  '/xrpc/social.coves.community.listReports',
  '/xrpc/social.coves.community.dismissReports',
  '/xrpc/social.coves.community.listViewerInvitations',
  '/xrpc/social.coves.community.acceptInvitation',
  '/xrpc/social.coves.community.declineInvitation',
  '/xrpc/social.coves.community.inviteModerator',
  '/xrpc/social.coves.community.offerOwnership',
  '/xrpc/social.coves.community.removeModerator',
  '/xrpc/social.coves.community.resignModerator',
  '/xrpc/social.coves.community.listInvitations',
  '/xrpc/social.coves.community.labelContent',
  '/xrpc/social.coves.community.retractContentLabel',
  '/xrpc/social.coves.community.denyAppeal',
  '/xrpc/social.coves.community.appealContentLabel',
};

/// Private moderation, community moderation and admin routes must log only
/// request metadata. listActions is the public exception; query values never
/// affect the classification. createReport carries a label appeal's free-text
/// reason.
bool isPrivateModerationPath(String requestPath) {
  final path = requestPath.split('?').first;
  return path.startsWith('/xrpc/social.coves.admin.') ||
      _privateCommunityModerationPaths.contains(path) ||
      path == '/xrpc/com.atproto.moderation.createReport' ||
      (path.contains('social.coves.moderation.') &&
          path != '/xrpc/social.coves.moderation.listActions');
}

/// Notification responses, requests and errors can contain private account
/// and activity data; query values do not affect classification.
bool isPrivateNotificationPath(String requestPath) =>
    requestPath.split('?').first.startsWith('/xrpc/social.coves.notification.');

/// Whether [requestPath] reads the signed-in user's private like history.
bool isPrivateLikesPath(String requestPath) =>
    requestPath.split('?').first == '/xrpc/social.coves.actor.getLikes';

/// Whether [requestPath] reports the signed-in user's feed interactions
/// (which posts they saw and opened).
bool isPrivateFeedInteractionsPath(String requestPath) =>
    requestPath.split('?').first == '/xrpc/social.coves.feed.sendInteractions';

/// Whether [requestPath] sends or confirms an email verification code.
bool isPrivateEmailVerificationPath(String requestPath) {
  final path = requestPath.split('?').first;
  return path == '/xrpc/social.coves.actor.requestEmailVerification' ||
      path == '/xrpc/social.coves.actor.confirmEmailVerification';
}

/// Matches a bearer scheme (case-insensitive) followed by any run of
/// non-whitespace characters. Greedy on purpose: a charset-based match
/// would leak the tail of tokens containing characters outside the set.
final RegExp _bearerTokenPattern = RegExp(
  r'Bearer\s+\S+',
  caseSensitive: false,
);

/// Matches token-like fields in JSON bodies (`"access_token": "..."`) and
/// Dart Map.toString() output (`sealed_token: ...`). The key must contain
/// `token` or `jwt`; the value run stops at whitespace, commas, or braces
/// so surrounding structure survives.
final RegExp _tokenFieldPattern = RegExp(
  '(["\']?[a-z_-]*(?:token|jwt)[a-z_-]*["\']?\\s*[:=]\\s*)["\']?[^"\'\\s,}]+["\']?',
  caseSensitive: false,
);

/// Replaces bearer tokens and token-like field values with a placeholder
/// so credentials never appear in logs.
String redactBearerTokens(String line) {
  return line
      .replaceAll(_bearerTokenPattern, 'Bearer [REDACTED]')
      .replaceAllMapped(_tokenFieldPattern, (m) => '${m[1]}[REDACTED]');
}

/// Whether [requestPath] is one of the sign-up endpoints, whose bodies or
/// query carry the handle, email, password, code and ticket.
bool isPrivateSignupPath(String requestPath) {
  final path = requestPath.split('?').first;
  return path == '/xrpc/social.coves.actor.checkHandleAvailability' ||
      path == '/xrpc/social.coves.actor.requestSignupEmailCode' ||
      path == '/xrpc/social.coves.actor.createAccount';
}

/// Search terms can contain private information.
bool isPrivateSearchPath(String requestPath) => const {
  '/xrpc/social.coves.feed.searchPosts',
  '/xrpc/social.coves.feed.searchComments',
  '/xrpc/social.coves.actor.searchActors',
  '/xrpc/social.coves.community.search',
}.contains(requestPath.split('?').first);
