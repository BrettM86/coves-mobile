// Who applied the NSFW label a subject carries, and whether its author may
// appeal it.

import '../constants/moderation_constants.dart';
import 'moderation.dart';

/// Who a subject's NSFW label is attributed to.
enum LabelAttribution {
  /// The author self-labelled the subject.
  author,

  /// Coves instance moderation applied the label.
  instance,

  /// Community moderators applied the label.
  community,

  /// Moderators of an unrecognised scope applied the label.
  moderators,
}

/// The attributions of a subject's NSFW label, author first, from its
/// [selfLabels] values and its moderation [contentLabels].
List<LabelAttribution> labelAttributions({
  required List<String> selfLabels,
  required List<ContentLabelView> contentLabels,
}) {
  final attributions = <LabelAttribution>{
    if (selfLabels.contains(nsfwLabelValue)) LabelAttribution.author,
  };
  for (final label in contentLabels) {
    if (label.value != nsfwLabelValue) {
      continue;
    }
    if (label.sources.isEmpty) {
      attributions.add(LabelAttribution.moderators);
    }
    for (final source in label.sources) {
      attributions.add(switch (source.scope.kind) {
        ModerationScopeKind.instance => LabelAttribution.instance,
        ModerationScopeKind.community => LabelAttribution.community,
        ModerationScopeKind.unknown => LabelAttribution.moderators,
      });
    }
  }
  return attributions.toList()..sort((a, b) => a.index.compareTo(b.index));
}

/// The line shown under the sensitive-content banner for [attribution].
String labelAttributionLine(LabelAttribution attribution) =>
    switch (attribution) {
      LabelAttribution.author => 'Labeled by the author.',
      LabelAttribution.instance => 'Labeled by Coves moderation.',
      LabelAttribution.community => 'Labeled by community moderators.',
      LabelAttribution.moderators => 'Labeled by moderators.',
    };

/// Whether [viewerDid] may appeal the instance NSFW label on content written
/// by [authorDid].
bool isLabelAppealEligible({
  required String? viewerDid,
  required String authorDid,
  required List<ContentLabelView> contentLabels,
}) =>
    viewerDid != null &&
    viewerDid == authorDid &&
    contentLabels.any(
      (label) =>
          label.value == nsfwLabelValue &&
          label.sources.any(
            (source) => source.scope.kind == ModerationScopeKind.instance,
          ),
    );

/// The community DID of the first community source of [contentLabels]' NSFW
/// label; null when no community applied one.
String? communityLabelSourceDid(List<ContentLabelView> contentLabels) {
  for (final label in contentLabels) {
    if (label.value != nsfwLabelValue) {
      continue;
    }
    for (final source in label.sources) {
      if (source.scope.kind == ModerationScopeKind.community) {
        return source.scope.communityDid;
      }
    }
  }
  return null;
}

/// Whether [viewerDid] may appeal the community NSFW label on content written
/// by [authorDid].
bool isCommunityLabelAppealEligible({
  required String? viewerDid,
  required String authorDid,
  required List<ContentLabelView> contentLabels,
}) =>
    viewerDid != null &&
    viewerDid == authorDid &&
    contentLabels.any(
      (label) =>
          label.value == nsfwLabelValue &&
          label.sources.any(
            (source) => source.scope.kind == ModerationScopeKind.community,
          ),
    );

/// Whether a community whose home instance is [origin] is moderated on
/// another instance than [localDomain].
bool isRemoteCommunityOrigin(String? origin, {required String localDomain}) {
  final normalizedOrigin = origin?.trim().toLowerCase() ?? '';
  if (normalizedOrigin.isEmpty) {
    return false;
  }
  return normalizedOrigin != localDomain.trim().toLowerCase();
}
