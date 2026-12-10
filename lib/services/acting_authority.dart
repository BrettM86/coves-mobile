import 'coves_api_service.dart';

/// The authority a viewer who is both a Coves admin and a community
/// moderator acts with.
enum ActingAuthority { community, admin }

/// The authority offered first: [ActingAuthority.community] when the viewer
/// holds a role in [communityDid], otherwise [ActingAuthority.admin]. With
/// no viewer or no community no lookup is made, and a failed lookup also
/// falls back to [ActingAuthority.admin].
Future<ActingAuthority> defaultActingAuthority(
  CovesApiService api, {
  required String? viewerDid,
  required String? communityDid,
}) async {
  if (viewerDid == null || communityDid == null) {
    return ActingAuthority.admin;
  }
  try {
    final roles = await api.getActorRoles(viewerDid);
    return roles.any((role) => role.community == communityDid)
        ? ActingAuthority.community
        : ActingAuthority.admin;
  } on Exception {
    return ActingAuthority.admin;
  }
}
