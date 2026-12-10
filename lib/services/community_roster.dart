import 'package:flutter/foundation.dart';

import '../models/community.dart';
import 'coves_api_service.dart';

/// One row of a community's moderator list.
class CommunityModeratorRow {
  CommunityModeratorRow({
    required this.did,
    required this.role,
    this.handle,
    this.displayName,
  });

  final String did;
  final CommunityRole role;
  final String? handle;
  final String? displayName;

  /// The name shown for this row: display name, else handle, else DID.
  String get label => displayName ?? handle ?? did;

  /// The actor a tap on this row opens: handle, else DID.
  String get profileActor => handle ?? did;
}

/// Loads the owner and moderators of [community] with their profiles, or
/// null when the roster cannot be read.
///
/// Rows are the owner, then the moderators in served order. A row whose
/// profile cannot be read keeps only its DID.
Future<List<CommunityModeratorRow>?> loadCommunityModerators(
  CovesApiService api,
  String community,
) async {
  final CommunityRoster roster;
  try {
    roster = await api.getModerators(community: community);
  } on Object catch (error) {
    debugPrint('Community moderators unavailable: ${error.runtimeType}');
    return null;
  }
  final holders = [?roster.owner, ...roster.moderators];
  return Future.wait([for (final holder in holders) _loadRow(api, holder)]);
}

Future<CommunityModeratorRow> _loadRow(
  CovesApiService api,
  CommunityRoleView holder,
) async {
  String? handle;
  String? displayName;
  try {
    final profile = await api.getProfile(actor: holder.subject);
    handle = usableHandle(profile.handle);
    displayName = _usable(profile.displayName);
  } on Object catch (error) {
    debugPrint('Moderator profile unavailable: ${error.runtimeType}');
  }
  return CommunityModeratorRow(
    did: holder.subject,
    role: holder.role,
    handle: handle,
    displayName: displayName,
  );
}

/// [handle] when it names the account; null when missing, empty or
/// `handle.invalid`.
String? usableHandle(String? handle) =>
    handle == 'handle.invalid' ? null : _usable(handle);

String? _usable(String? value) => value == null || value.isEmpty ? null : value;
