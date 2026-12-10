import '../providers/viewer_authority_provider.dart';

/// Whether community viewer state loaded under [loadedUnderSessionKey] may be
/// shown for the current session.
bool communityViewerStateAllowed({
  required Object? loadedUnderSessionKey,
  required ViewerAuthorityProvider authority,
}) {
  final sessionKey = authority.sessionKey;
  return sessionKey != null && sessionKey == loadedUnderSessionKey;
}
