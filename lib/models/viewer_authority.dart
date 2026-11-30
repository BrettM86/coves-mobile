/// The signed-in viewer's authority on this instance, from
/// `social.coves.actor.getViewerAuthority`.
class ViewerAuthority {
  const ViewerAuthority({required this.instanceAdmin, this.canCreateCommunity});

  /// Parses the response body. Throws [FormatException] when
  /// `instanceAdmin` is missing or not a bool.
  factory ViewerAuthority.fromJson(Map<String, dynamic> json) {
    final instanceAdmin = json['instanceAdmin'];
    if (instanceAdmin is! bool) {
      throw const FormatException('instanceAdmin must be a bool');
    }
    final canCreate = json['canCreateCommunity'];
    return ViewerAuthority(
      instanceAdmin: instanceAdmin,
      canCreateCommunity: canCreate is bool ? canCreate : null,
    );
  }

  /// Whether the viewer is an instance admin.
  final bool instanceAdmin;

  /// Whether the instance's community creation policy lets the viewer
  /// create a community. Null when the server does not send it (older
  /// AppViews); callers then fall back to [instanceAdmin], which matches the
  /// backend's default `instance-admins` policy.
  final bool? canCreateCommunity;
}
