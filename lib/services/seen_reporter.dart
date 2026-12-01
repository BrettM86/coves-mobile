import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/post.dart';

/// The feed surfaces whose items are reported as seen.
enum SeenFeedSource { discover, home, community }

/// The feed generator record key that items loaded from [source] with
/// [sort] are reported under.
///
/// Discover's hot ranking has its own generator; every other source and sort
/// reports under the generator named after the sort.
String seenRecordKeyFor({
  required SeenFeedSource source,
  required String sort,
}) {
  if (source == SeenFeedSource.discover && sort == 'hot') {
    return 'discover-hot';
  }
  return sort;
}

/// One interaction with a feed item, as sent to
/// `social.coves.feed.sendInteractions`.
class SeenInteraction {
  SeenInteraction({
    required this.item,
    required this.event,
    this.feedContext,
    this.reqId,
  });

  final String item;
  final String event;
  final String? feedContext;
  final String? reqId;

  /// The lexicon shape; absent optional fields are omitted.
  Map<String, dynamic> toJson() => {
    'item': item,
    'event': event,
    'feedContext': ?feedContext,
    'reqId': ?reqId,
  };
}

/// Resolves built-in feed generator record keys to the at-uris the server
/// describes, so the client never builds them from a hardcoded DID.
///
/// One describe request is shared by every resolve; a failed one, or one
/// that describes no generators, is forgotten so the next resolve retries.
class FeedGeneratorResolver {
  FeedGeneratorResolver(this.describeFeedUris);

  final Future<List<String>> Function() describeFeedUris;

  Future<Map<String, String>>? _generators;

  /// The at-uri of the generator with [recordKey], or null when the server
  /// does not describe it or the describe request failed.
  Future<String?> resolve(String recordKey) async {
    final pending = _generators ??= _describe();
    final Map<String, String> byRecordKey;
    try {
      byRecordKey = await pending;
    } on Object catch (error) {
      if (identical(_generators, pending)) {
        _generators = null;
      }
      debugPrint(
        'Feed generators could not be described: ${error.runtimeType}',
      );
      return null;
    }
    final feedUri = byRecordKey[recordKey];
    if (feedUri == null) {
      debugPrint('Feed generator is not described: $recordKey');
    }
    return feedUri;
  }

  Future<Map<String, String>> _describe() async {
    final uris = await describeFeedUris();
    if (uris.isEmpty) {
      throw const FormatException('The server described no feed generators');
    }
    return {
      for (final uri in uris) uri.substring(uri.lastIndexOf('/') + 1): uri,
    };
  }
}

const String _seenEvent = 'social.coves.feed.defs#interactionSeen';
const String _clickthroughEvent = 'social.coves.feed.defs#clickthroughItem';
const Duration _flushInterval = Duration(seconds: 15);
const int _flushThreshold = 20;

/// The interactions queued for one feed generator record key, with the
/// resolution of that key started when the first of them was queued.
class _PendingBatch {
  _PendingBatch(this.feedUri);

  final Future<String?> feedUri;
  final List<SeenInteraction> interactions = [];
}

/// Queues seen and clickthrough interactions for the signed-in viewer and
/// sends them per feed every 15 seconds, at 20 queued items, or when the app
/// goes to the background. Each (feed, post, event) is sent at most once per
/// viewer. Pending items and deduplication belong to one viewer and are
/// dropped when the viewer changes.
///
/// Reporting is best effort: failed resolves and sends are logged and
/// dropped, never thrown.
class SeenReporter with WidgetsBindingObserver {
  SeenReporter({
    required this.send,
    required this.resolveFeed,
    required this.viewer,
  });

  final Future<void> Function(
    String feedUri,
    List<SeenInteraction> interactions,
  )
  send;
  final Future<String?> Function(String recordKey) resolveFeed;
  final String? Function() viewer;

  String? _owner;

  /// Bumped on every owner change, so a batch that was resolving across a
  /// change (including A -> signed out -> A) is recognised and dropped.
  int _ownerGeneration = 0;
  Map<String, _PendingBatch> _pending = {};
  int _pendingCount = 0;
  final Set<(String, String, String)> _reported = {};
  Timer? _timer;
  bool _disposed = false;
  final ValueNotifier<int> _viewerChanges = ValueNotifier(0);

  /// Notifies listeners each time [viewerChanged] finds a different viewer.
  Listenable get viewerChanges => _viewerChanges;

  /// Queues a seen interaction for [post]; ignored when the post carries no
  /// record key or nobody is signed in.
  void seen(FeedViewPost post) => _enqueue(post, _seenEvent);

  /// Queues a clickthrough interaction for [post]; ignored when the post
  /// carries no record key or nobody is signed in.
  void clickthrough(FeedViewPost post) => _enqueue(post, _clickthroughEvent);

  /// Drops everything queued and reported when the viewer differs from the
  /// one last seen. Call on every authentication change.
  void viewerChanged() {
    final current = viewer();
    if (current != _owner) {
      _changeOwner(current);
      _viewerChanges.value++;
    }
  }

  /// Sends every queued batch to its feed. Never throws.
  Future<void> flush() async {
    if (_disposed) {
      return;
    }
    _cancelTimer();
    final owner = _owner;
    final generation = _ownerGeneration;
    final batches = _pending;
    _pending = {};
    _pendingCount = 0;
    if (owner == null) {
      return;
    }
    if (viewer() != owner) {
      // Start the next viewer, or the same one signing back in, fresh.
      _changeOwner(null);
      return;
    }
    await Future.wait([
      for (final MapEntry(key: recordKey, value: batch) in batches.entries)
        _sendBatch(owner, generation, recordKey, batch),
    ]);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        unawaited(flush());
      case AppLifecycleState.resumed:
      case AppLifecycleState.inactive:
        break;
    }
  }

  /// Cancels the pending flush timer, drops everything queued and stops
  /// batches still resolving from being sent. Later calls do nothing.
  void dispose() {
    _disposed = true;
    _viewerChanges.dispose();
    _ownerGeneration++;
    _cancelTimer();
    _pending = {};
    _pendingCount = 0;
  }

  void _enqueue(FeedViewPost post, String event) {
    if (_disposed) {
      return;
    }
    final recordKey = post.seenRecordKey;
    if (recordKey == null) {
      return;
    }
    final current = viewer();
    if (current == null) {
      return;
    }
    if (current != _owner) {
      _changeOwner(current);
    }

    if (!_reported.add((recordKey, post.post.uri, event))) {
      return;
    }

    // Resolving when the batch starts lets a background flush send without
    // waiting on the network.
    final batch = _pending.putIfAbsent(
      recordKey,
      () => _PendingBatch(_resolve(recordKey)),
    );
    batch.interactions.add(
      SeenInteraction(
        item: post.post.uri,
        event: event,
        feedContext: post.feedContext,
        reqId: post.reqId,
      ),
    );
    _pendingCount++;

    if (_pendingCount >= _flushThreshold) {
      unawaited(flush());
    } else {
      _timer ??= Timer(_flushInterval, () {
        _timer = null;
        unawaited(flush());
      });
    }
  }

  void _changeOwner(String? owner) {
    _owner = owner;
    _ownerGeneration++;
    _pending = {};
    _pendingCount = 0;
    _reported.clear();
    _cancelTimer();
  }

  /// Resolves [recordKey], turning any failure into null.
  Future<String?> _resolve(String recordKey) async {
    try {
      return await resolveFeed(recordKey);
    } on Object catch (error) {
      debugPrint('Feed $recordKey could not be resolved: ${error.runtimeType}');
      return null;
    }
  }

  Future<void> _sendBatch(
    String owner,
    int generation,
    String recordKey,
    _PendingBatch batch,
  ) async {
    final feedUri = await batch.feedUri;
    // The viewer may have changed while the feed was resolving.
    if (feedUri == null ||
        generation != _ownerGeneration ||
        viewer() != owner) {
      return;
    }
    try {
      await send(feedUri, batch.interactions);
    } on Object catch (error) {
      debugPrint(
        'Feed interactions for $recordKey were dropped: '
        '${error.runtimeType}',
      );
    }
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }
}
