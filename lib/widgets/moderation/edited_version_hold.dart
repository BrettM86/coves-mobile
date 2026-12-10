/// The message for a community NSFW mark refused because the item was
/// edited, when the item's current version could not be loaded either.
const String editedVersionUnloadedMessage =
    'This item was edited, and its current version could not be loaded. '
    'Close and try again.';

/// The version of one post or comment that the community refused to mark
/// NSFW because it was edited, kept while its current version could not be
/// loaded. A later mark of that same version re-reads the item instead of
/// sending, so nothing is labelled before the moderator has seen the
/// current version.
///
/// A surface keeps one for each item its menu acts on; the hold outlives
/// the action, which is rebuilt from the shown item on every tap.
class EditedVersionHold {
  /// The held version's cid, until a re-read of the item succeeds.
  String? heldCid;

  /// Whether a mark of the version [cid] must re-read the item first.
  bool holds(String cid) => heldCid == cid;
}
