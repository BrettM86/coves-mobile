/// One community in which an account holds a role
/// (social.coves.community.getActorRoles#actorRoleView).
class ActorRoleView {
  const ActorRoleView({
    required this.community,
    required this.role,
    required this.createdAt,
  });

  /// Parses one role entry; throws [FormatException] when a required field
  /// is missing or has the wrong type.
  factory ActorRoleView.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('actor role must be an object');
    }
    final community = json['community'];
    final role = json['role'];
    final createdAt = json['createdAt'];
    if (community is! String || role is! String || createdAt is! String) {
      throw const FormatException(
        'actor role needs community, role and createdAt strings',
      );
    }
    return ActorRoleView(
      community: community,
      role: role,
      createdAt: DateTime.parse(createdAt),
    );
  }

  /// DID of the community.
  final String community;

  /// The account's effective role, e.g. owner or moderator.
  final String role;

  /// createdAt of the role record.
  final DateTime createdAt;
}
