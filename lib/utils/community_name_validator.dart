/// Validation for a new community's name — the DNS-style slug that becomes
/// the community's handle.
///
/// Pure: no widgets, no state, no `setState`. It answers "is this name
/// acceptable, and if not why", and the caller decides what to do with the
/// answer.
library;

/// Validates and normalizes a community name.
abstract final class CommunityNameValidator {
  /// Prefix the community handle puts before the name: the handle's first
  /// label is `<handlePrefix><name>`.
  static const String handlePrefix = 'c-';

  /// Longest first handle label the PDS accepts, in characters.
  ///
  /// The stock PDS rejects a handle whose part before the first dot is
  /// longer than 18 characters with `InvalidHandle: Handle too long`. The
  /// backend documents the same cap in `tests/testkit/fixtures.go`
  /// (`MaxIDLength`). It is far tighter than the 63-octet DNS label limit,
  /// so it is the one that binds.
  static const int pdsHandleLabelMaxLength = 18;

  /// Longest accepted name, in characters.
  ///
  /// The name shares the handle's first label with [handlePrefix], so its
  /// budget is [pdsHandleLabelMaxLength] minus the prefix length.
  static const int maxLength = pdsHandleLabelMaxLength - handlePrefix.length;

  /// DNS-valid community names: lowercase alphanumerics, interior hyphens.
  ///
  /// Anchored, and the optional middle group forbids a leading or trailing
  /// hyphen while still accepting a single-character name.
  static final RegExp _dnsNameRegex = RegExp(
    r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?$',
  );

  /// The stored and transmitted form of [rawName]: trimmed, then lowercased.
  ///
  /// The single definition of the transformation [validate] applies, so
  /// validation, the handle preview and the create request cannot drift
  /// apart.
  static String normalize(String rawName) => rawName.trim().toLowerCase();

  /// Returns null when [rawName] is acceptable, or the user-facing error
  /// message explaining why it is not.
  ///
  /// The name is [normalize]d — trimmed AND LOWERCASED — before it is
  /// tested, so uppercase is accepted and stored lowercase (`MyCommunity`
  /// becomes `mycommunity`). The create request normalizes the same way, so
  /// what is sent always matches what was validated.
  ///
  /// The empty-name branch is currently unreachable from the create forms —
  /// their submit buttons are disabled while a required field is blank, and
  /// [normalize] cannot empty a non-empty string — but it is the contract
  /// for any other caller and is kept deliberately.
  static String? validate(String rawName) {
    final name = normalize(rawName);

    if (name.isEmpty) {
      return 'Name is required';
    }

    if (name.length > maxLength) {
      return 'Name must be $maxLength characters or less';
    }

    if (!_dnsNameRegex.hasMatch(name)) {
      return 'Name must use letters, numbers, and hyphens only '
          '(stored lowercase)';
    }

    // The backend reserves the prefix: it namespaces community handles, and
    // clients strip one leading `c-` to show them, so `c-sharp` would
    // display as the different community `sharp`.
    if (name.startsWith(handlePrefix)) {
      return 'Name cannot start with "$handlePrefix"';
    }

    return null;
  }
}
