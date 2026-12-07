/// The router location of the latest platform link that arrived while the
/// app could not open it yet (state loading, a legal gate, or a sign-in).
///
/// Created once per app run, outside `CovesApp.build`, so a new router
/// still follows it. A new link replaces the held one, and a link that
/// opens without waiting drops it; [take] hands it out once.
class PendingLinkDestination {
  String? _location;
  bool _opensOnTop = false;

  /// Holds [location] in place of any held one. [opensOnTop] true pushes it
  /// over the current screen when it opens (a warm link held only for a
  /// sign-in, so a composer under the sign-in is kept); false replaces the
  /// route stack with it.
  void hold(String location, {required bool opensOnTop}) {
    _location = location;
    _opensOnTop = opensOnTop;
  }

  /// Whether a held link is to be pushed over the current screen.
  bool get holdsLinkOpeningOnTop => _location != null && _opensOnTop;

  /// The held location, which is then no longer held.
  String? take() {
    final location = _location;
    _location = null;
    _opensOnTop = false;
    return location;
  }
}
