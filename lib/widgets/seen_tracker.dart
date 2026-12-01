import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../models/post.dart';
import '../services/seen_reporter.dart';
import '../utils/app_route_observer.dart';

/// Reports a feed card to the app's [SeenReporter] as seen each time it has
/// been on screen for one continuous second (the reporter drops repeats for
/// the same viewer, so a new viewer gets the card after a fresh dwell), and
/// lets the card's detail opener report a clickthrough (see
/// [SeenTracker.reportClickthrough]).
///
/// On screen means at least half the card is visible, or its visible part
/// covers at least half the screen height (for cards taller than the
/// screen). The dwell only runs while the app is resumed and the card's
/// route is the current one; any interruption starts it over.
///
/// Does nothing when [post] carries no seen record key or no [SeenReporter]
/// is provided above it.
class SeenTracker extends StatefulWidget {
  const SeenTracker({required this.post, required this.child, super.key});

  final FeedViewPost post;
  final Widget child;

  /// Reports a clickthrough for [post] when the widget at [context] sits
  /// inside a [SeenTracker] for that post. Returns immediately; reporting
  /// never delays navigation.
  static void reportClickthrough(BuildContext context, FeedViewPost post) {
    final tracker = context.findAncestorStateOfType<_SeenTrackerState>();
    if (tracker == null || tracker.widget.post.post.uri != post.post.uri) {
      return;
    }
    tracker._reporter()?.clickthrough(tracker.widget.post);
  }

  @override
  State<SeenTracker> createState() => _SeenTrackerState();
}

const Duration _dwell = Duration(seconds: 1);

class _SeenTrackerState extends State<SeenTracker>
    with WidgetsBindingObserver, RouteAware {
  final Key _visibilityKey = UniqueKey();
  ModalRoute<void>? _subscribedRoute;
  bool _isOnScreen = false;
  bool _isRouteCurrent = true;
  Timer? _dwellTimer;
  SeenReporter? _subscribedReporter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _subscribeToReporter(_reporter(listen: true));
    final route = ModalRoute.of(context);
    if (_subscribedRoute == route) {
      return;
    }
    appRouteObserver.unsubscribe(this);
    _subscribedRoute = route;
    _isRouteCurrent = route?.isCurrent ?? true;
    if (route != null) {
      appRouteObserver.subscribe(this, route);
    }
    _updateDwell();
  }

  @override
  void didUpdateWidget(SeenTracker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.post.uri != widget.post.post.uri ||
        oldWidget.post.seenRecordKey != widget.post.seenRecordKey) {
      _restartDwell();
    }
  }

  @override
  void dispose() {
    _dwellTimer?.cancel();
    _subscribeToReporter(null);
    // visibility_detector keeps per-key state until told to forget it.
    VisibilityDetectorController.instance.forget(_visibilityKey);
    appRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _updateDwell();
    } else {
      _cancelDwell();
    }
  }

  @override
  void didPushNext() {
    _isRouteCurrent = false;
    _cancelDwell();
  }

  @override
  void didPopNext() {
    _isRouteCurrent = true;
    _updateDwell();
  }

  SeenReporter? _reporter({bool listen = false}) {
    try {
      return Provider.of<SeenReporter>(context, listen: listen);
    } on ProviderNotFoundException {
      return null;
    }
  }

  /// Listens for viewer changes on [reporter] only, so a new viewer gets a
  /// fresh dwell.
  void _subscribeToReporter(SeenReporter? reporter) {
    if (identical(_subscribedReporter, reporter)) {
      return;
    }
    _subscribedReporter?.viewerChanges.removeListener(_restartDwell);
    _subscribedReporter = reporter;
    reporter?.viewerChanges.addListener(_restartDwell);
  }

  void _onVisibilityChanged(VisibilityInfo info) {
    if (!mounted) {
      return;
    }
    final screenHeight = MediaQuery.maybeSizeOf(context)?.height;
    final visibleHeight = info.visibleBounds.height;
    _isOnScreen =
        info.visibleFraction >= 0.5 ||
        (screenHeight != null &&
            visibleHeight > 0 &&
            visibleHeight >= screenHeight / 2);
    _updateDwell();
  }

  bool get _isAppResumed {
    final state = WidgetsBinding.instance.lifecycleState;
    // Host tests leave the lifecycle state unset.
    return state == null || state == AppLifecycleState.resumed;
  }

  /// Starts the dwell when every condition holds, cancels it otherwise. A
  /// running dwell is left running.
  void _updateDwell() {
    final canDwell =
        _isOnScreen &&
        _isRouteCurrent &&
        _isAppResumed &&
        widget.post.seenRecordKey != null;
    if (!canDwell) {
      _cancelDwell();
      return;
    }
    _dwellTimer ??= Timer(_dwell, _onDwellComplete);
  }

  void _restartDwell() {
    _cancelDwell();
    _updateDwell();
  }

  void _cancelDwell() {
    _dwellTimer?.cancel();
    _dwellTimer = null;
  }

  void _onDwellComplete() {
    _dwellTimer = null;
    if (!mounted) {
      return;
    }
    final reporter = _reporter();
    if (reporter == null) {
      return;
    }
    reporter.seen(widget.post);
  }

  @override
  Widget build(BuildContext context) {
    // Nothing to measure for a post that is never reported, or without a
    // reporter to report to.
    if (widget.post.seenRecordKey == null || _reporter() == null) {
      return widget.child;
    }
    return VisibilityDetector(
      key: _visibilityKey,
      onVisibilityChanged: _onVisibilityChanged,
      child: widget.child,
    );
  }
}
