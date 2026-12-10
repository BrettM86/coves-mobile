import '../models/community_moderation.dart';
import '../models/moderation.dart';
import '../providers/viewer_authority_provider.dart';

/// Whether an admin tool for [capability] may be offered on an item whose
/// [capabilities] were loaded under [loadedUnderSessionKey].
///
/// The capability comes only from the server's token on the item; the item
/// must have been loaded by the current signed-in session, and the session's
/// authority must not have been revoked since.
bool adminToolAllowed({
  required ModerationCapability capability,
  required Set<ModerationCapability> capabilities,
  required Object? loadedUnderSessionKey,
  required ViewerAuthorityProvider authority,
}) {
  final sessionKey = authority.sessionKey;
  return capabilities.contains(capability) &&
      !authority.isRevoked &&
      sessionKey != null &&
      sessionKey == loadedUnderSessionKey;
}

/// Whether a community tool for [capability] may be offered on an item whose
/// [capabilities] were loaded under [loadedUnderSessionKey].
///
/// The item must have been loaded by the current signed-in session. Instance
/// revocation does not apply: a community role is separate from instance
/// admin access.
bool communityToolAllowed({
  required CommunityModerationCapability capability,
  required Set<CommunityModerationCapability> capabilities,
  required Object? loadedUnderSessionKey,
  required ViewerAuthorityProvider authority,
}) {
  final sessionKey = authority.sessionKey;
  return capabilities.contains(capability) &&
      sessionKey != null &&
      sessionKey == loadedUnderSessionKey;
}
