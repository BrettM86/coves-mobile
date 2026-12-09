/// Validation for a new community's name — the DNS-style slug that becomes
/// the community's handle.
///
/// Pure: no widgets, no state, no `setState`. It answers "is this name
/// acceptable, and if not why", and the caller decides what to do with the
/// answer.
library;

import 'package:characters/characters.dart';

/// Validates and normalizes a community name.
abstract final class CommunityNameValidator {
  /// Prefix a name may not start with. Older communities hold
  /// `c-<name>` handles, and clients strip one leading `c-` to show them, so
  /// a community named `c-sharp` would read as the older community `sharp`.
  static const String reservedPrefix = 'c-';

  /// Longest first handle label the PDS accepts, in characters.
  ///
  /// Coves runs a patched PDS whose everyday handle label cap is 24 (the
  /// stock PDS stops at 18). The backend caps community names at the same 24
  /// (`maxCommunityNameLength` in `internal/core/communities/service.go`).
  static const int pdsHandleLabelMaxLength = 24;

  /// Shortest first handle label the PDS accepts, in characters.
  static const int pdsHandleLabelMinLength = 3;

  /// Longest accepted name, in characters.
  ///
  /// The handle is `<name>.<domain>`, so the name is the whole first label.
  static const int maxLength = pdsHandleLabelMaxLength;

  /// Shortest accepted name, in characters.
  static const int minLength = pdsHandleLabelMinLength;

  /// DNS-valid community names: lowercase alphanumerics, interior hyphens.
  ///
  /// Anchored, and the optional middle group forbids a leading or trailing
  /// hyphen.
  static final RegExp _dnsNameRegex = RegExp(
    r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?$',
  );

  /// A single character allowed in a community name.
  static final RegExp _allowedCharRegex = RegExp(r'^[a-z0-9-]$');

  /// The stored and transmitted form of [rawName]: trimmed, then lowercased.
  ///
  /// The single definition of the transformation [validate] applies, so
  /// validation, the handle preview and the create request cannot drift
  /// apart.
  static String normalize(String rawName) => rawName.trim().toLowerCase();

  /// The first character in the normalized [rawName] that is not a lowercase
  /// ASCII letter, digit, or hyphen, or null when every character is allowed.
  ///
  /// Walks grapheme clusters, so a flag, a skin-toned or ZWJ emoji, or a
  /// letter with a combining accent is returned whole.
  static String? firstInvalidChar(String rawName) {
    for (final character in normalize(rawName).characters) {
      if (!_allowedCharRegex.hasMatch(character)) {
        return character;
      }
    }
    return null;
  }

  /// Error message naming the disallowed [char], matching coves-frontend.
  static String invalidSymbolMessage(String char) =>
      'Cannot contain "$char". Use lowercase letters, numbers and hyphens.';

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

    if (name.length < minLength) {
      return 'Name must be at least $minLength characters';
    }

    // The backend reserves the prefix: older communities hold `c-<name>`
    // handles, and clients strip one leading `c-` to show them, so `c-sharp`
    // would display as the different community `sharp`.
    if (name.startsWith(reservedPrefix)) {
      return 'Name cannot start with "$reservedPrefix"';
    }

    return null;
  }
}
