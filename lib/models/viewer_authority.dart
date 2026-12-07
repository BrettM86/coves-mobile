/// The signed-in viewer's authority on this instance, from
/// `social.coves.actor.getViewerAuthority`.
class ViewerAuthority {
  const ViewerAuthority({required this.instanceAdmin});

  /// Parses the response body. Throws [FormatException] when
  /// `instanceAdmin` is missing or not a bool.
  factory ViewerAuthority.fromJson(Map<String, dynamic> json) {
    final instanceAdmin = json['instanceAdmin'];
    if (instanceAdmin is! bool) {
      throw const FormatException('instanceAdmin must be a bool');
    }
    return ViewerAuthority(instanceAdmin: instanceAdmin);
  }

  /// Whether the viewer is an instance admin.
  final bool instanceAdmin;
}
