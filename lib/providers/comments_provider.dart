import 'dart:async' show Completer, Timer, unawaited;
import 'dart:math' show max;

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../models/comment.dart';
import '../models/comment_thread_tree.dart';
import '../models/community_moderation.dart';
import '../models/image_attachment.dart';
import '../models/moderation.dart';
import '../models/moderation_action.dart';
import '../models/moderation_subject_state.dart';
import '../models/post.dart';
import '../models/post_embed_input.dart';
import '../services/api_exceptions.dart';
import '../services/comment_change_broadcast.dart';
import '../services/comment_service.dart';
import '../services/coves_api_service.dart';
import '../services/viewer_state_hydrator.dart';
import '../utils/cursor_pagination_controller.dart';
import '../utils/error_messages.dart';
import '../utils/image_preparation.dart';
import '../widgets/composer/composer_draft.dart';
import 'auth_provider.dart';
import 'vote_provider.dart';

class _CommentsPage extends CursorPage<ThreadViewComment> {
  const _CommentsPage({required super.items, super.cursor, this.total});

  final int? total;
}

/// What a refresh is for, which decides how its loading and failure show.
enum _RefreshKind {
  /// Shows as loading; a failure lands on [CommentsProvider.error].
  normal,

  /// Never shows as loading (createComment's indexing retries).
  quiet,

  /// Shows as loading; a failure is reported only through
  /// [CommentsProvider.setSortOption]'s return value.
  sortChange,
}

/// Thrown by [CommentsProvider.loadMoreReplies] for a comment AT-URI with no
/// record key, so it never reaches the API.
///
/// An [Exception] rather than an [ArgumentError] so screens can handle it
/// with their `on Exception` branches without catching every [Error] (such
/// as [RangeError]) that should reach Sentry instead.
class MalformedCommentUriException implements Exception {
  const MalformedCommentUriException(this.commentUri);

  /// The rejected comment URI.
  final String commentUri;

  @override
  String toString() =>
      'MalformedCommentUriException: malformed comment AT-URI: $commentUri';
}

/// Comments Provider
///
/// Manages comment state and fetching logic for a specific post.
/// Each provider instance is bound to a single post (immutable postUri/postCid).
/// Supports sorting (hot/top/new), pagination, vote integration, scroll position,
/// and draft text preservation.
///
/// IMPORTANT: Provider instances are managed by CommentsProviderCache which
/// handles LRU eviction and sign-out cleanup. Do not create directly in
/// widgets.
///
/// IMPORTANT: Accepts an AuthProvider so viewer-state hydration can tell
/// signed-in from signed-out. Fresh access tokens for the requests
/// themselves come from the shared CovesApiService's token callbacks.
class CommentsProvider with ChangeNotifier {
  CommentsProvider(
    AuthProvider authProvider, {
    required this._postUri,
    required this._postCid,
    required this._apiService,
    VoteProvider? voteProvider,
    this._commentService,
    List<Duration>? indexingRetryDelays,
    ViewerStateHydrator? hydrator,
    this._sessionKeyOf,
    this._commentChangeBroadcast,
  }) : _voteProvider = voteProvider,
       _hydrator =
           hydrator ??
           ViewerStateHydrator(
             authProvider: authProvider,
             voteProvider: voteProvider,
           ),
       _indexingRetryDelays =
           indexingRetryDelays ?? _defaultIndexingRetryDelays {
    // The controller owns the top-level comments, cursor, loading flags and
    // both error channels; this provider projects them through its getters.
    _controller = CursorPaginationController<ThreadViewComment>(
      fetchPage: _fetchCommentsPage,
      onFirstPageAccepted: (page) {
        _threadCount = (page as _CommentsPage).total ?? _threadCount;
      },
      onPageLoaded: _hydrateCommentVotes,
      // error and loadMoreError are rendered as-is, so map the thrown object
      // to its user-facing message while its type is still known.
      errorMapper: getErrorMessage,
      // Server-side cursor drift hands back overlapping pages; the thread
      // list keys its rows by this same URI.
      idOf: (thread) => thread.comment.uri,
      onUnexpectedError: _reportUnexpected,
    )..addListener(_onControllerChanged);
    _commentChangeBroadcast?.addCommentChangeListener(_onCommentChanged);
  }

  late final CursorPaginationController<ThreadViewComment> _controller;

  /// The current viewer session's key. Read when a first-page request
  /// starts, to stamp the thread with the session it was loaded under.
  /// Deliberately not passed to the pagination controller.
  final Object? Function()? _sessionKeyOf;

  // The session key the displayed thread was loaded under: the key read when
  // the first-page request that landed started. Replaced only when a
  // refresh lands, so a failed refresh keeps the stamp of the data it left
  // on screen.
  Object? _sessionStamp;

  /// The session key read when the displayed thread's first page was
  /// requested; null before any first page landed or without a session key
  /// source. Admin tools compare it with the current session key.
  Object? get sessionStamp => _sessionStamp;

  // Comments removed through [markCommentRemoved], keyed by comment URI:
  // the moderation the placeholder carries and the removal's sequence
  // number. A response requested before a removal (its sequence is above
  // the one the request captured) gets that removal's placeholder before it
  // is merged; a response requested after it reflects the server's own
  // state and is taken as served. [served] is the server's own placeholder
  // for the comment once [readBackRemovedComment] adopted it; it then
  // stands in for the locally built one.
  final Map<
    String,
    ({int sequence, ModerationView moderation, CommentView? served})
  >
  _removals = {};
  int _removalSequence = 0;

  /// Records a confirmed removal of [commentUri] and shows it as the
  /// removed placeholder wherever it is in the loaded tree, keeping its
  /// replies and reply pagination.
  ///
  /// The placeholder's moderation is built from the confirmed decision, not
  /// copied from [state]: the mutation response's moderation carries no
  /// removal sources. It takes [state]'s content labels and one
  /// instance-scoped source attributed to [state]'s local removal (else the
  /// [action]'s authority).
  void markCommentRemoved({
    required String commentUri,
    required ModerationSubjectState state,
    AdminModerationActionView? action,
  }) {
    if (_isDisposed) {
      return;
    }
    final authorityDid =
        state.localRemoval?.serviceDid ?? action?.action.authorityDid;
    _recordRemoval(
      commentUri,
      ModerationView(
        state: ModerationState.removed,
        contentLabels: state.moderation.contentLabels,
        sources: [
          if (authorityDid != null)
            ModerationSource(
              authorityDid: authorityDid,
              scope: const ModerationScope(kind: ModerationScopeKind.instance),
            ),
        ],
      ),
    );
  }

  /// Records a confirmed removal of [commentUri] by the moderators of
  /// [communityDid] and shows it as the removed placeholder, like
  /// [markCommentRemoved]. The placeholder's moderation carries one
  /// community-scoped source for [communityDid].
  void markCommentRemovedByCommunity({
    required String commentUri,
    required String communityDid,
  }) {
    if (_isDisposed) {
      return;
    }
    _recordRemoval(
      commentUri,
      ModerationView(
        state: ModerationState.removed,
        sources: [
          ModerationSource(
            authorityDid: communityDid,
            scope: ModerationScope(
              kind: ModerationScopeKind.community,
              communityDid: communityDid,
            ),
          ),
        ],
      ),
    );
  }

  /// Records the removal of [commentUri] held by [moderation] and applies
  /// its placeholder to the loaded tree.
  void _recordRemoval(String commentUri, ModerationView moderation) {
    final sequence = ++_removalSequence;
    _removals[commentUri] = (
      sequence: sequence,
      served: null,
      moderation: moderation,
    );

    final current = _controller.items;
    final overlaid = [
      for (final thread in current) _overlay(thread, since: sequence - 1),
    ];
    final changed = Iterable<int>.generate(current.length)
        .any((index) => !identical(current[index], overlaid[index]));
    if (changed) {
      // Notifies through [_onControllerChanged].
      _controller.replaceItems(overlaid);
    } else {
      // Screens holding their own snapshots re-apply the overlay.
      _safeNotifyListeners();
    }
  }

  /// Shows [moderation] as [commentUri]'s moderation wherever it is in the
  /// loaded tree, with no viewer moderation tokens until the next server
  /// read, after an admin label change.
  void replaceCommentModeration({
    required String commentUri,
    required ModerationView moderation,
  }) {
    if (_isDisposed) {
      return;
    }
    final node = _tree.findByUri(commentUri);
    if (node == null) {
      return;
    }
    _controller.replaceItems(
      _tree
          .replaceNode(
            node.copyWith(
              comment: node.comment.withAppliedModeration(moderation),
            ),
          )
          .tree
          .nodes,
    );
  }

  /// Shows the server's [served] copy of a loaded comment in place of the
  /// loaded one, keeping the node's replies. Nothing when the tree does not
  /// hold it.
  void replaceServedComment(CommentView served) {
    if (_isDisposed) {
      return;
    }
    final node = _tree.findByUri(served.uri);
    if (node == null) {
      return;
    }
    _controller.replaceItems(
      _tree.replaceNode(node.copyWith(comment: served)).tree.nodes,
    );
  }

  /// Forgets the removal of [commentUri] recorded through
  /// [markCommentRemoved], after the comment was restored, so the overlay
  /// no longer replaces it. Nodes already showing the placeholder keep it
  /// until a reload replaces them with what the server serves.
  void clearCommentRemoval(String commentUri) {
    _removals.remove(commentUri);
  }

  /// The loaded copy of the comment at [commentUri], wherever it is in the
  /// loaded tree; null when the tree does not hold it.
  CommentView? loadedComment(String commentUri) {
    CommentView? find(List<ThreadViewComment> threads) {
      for (final thread in threads) {
        if (thread.comment.uri == commentUri) {
          return thread.comment;
        }
        final found = find(thread.replies ?? const []);
        if (found != null) {
          return found;
        }
      }
      return null;
    }

    return find(_controller.items);
  }

  /// The sequence number of the latest removal recorded through
  /// [markCommentRemoved]; 0 before any. A screen holding its own snapshot
  /// reads it when it requests that snapshot and passes it to
  /// [applyRemovalOverlay] as `since`.
  int get removalSequence => _removalSequence;

  /// [thread] with every comment removed through [markCommentRemoved] (the
  /// node itself or any descendant) replaced by its removed placeholder.
  /// Returns [thread] itself when nothing in it was removed.
  ///
  /// With [since], only removals recorded after that [removalSequence]
  /// apply: a snapshot requested after a removal reflects the server's own
  /// state and is taken as served.
  ThreadViewComment applyRemovalOverlay(
    ThreadViewComment thread, {
    int since = 0,
  }) => _overlay(thread, since: since);

  /// [node] with the placeholder applied for every removal whose sequence
  /// is above [since]; [node] itself when none applies.
  ThreadViewComment _overlay(ThreadViewComment node, {required int since}) {
    if (_removals.isEmpty) {
      return node;
    }
    final removal = _removals[node.comment.uri];
    final comment = removal == null || removal.sequence <= since
        ? node.comment
        : _removedPlaceholder(node.comment, removal);

    final replies = node.replies;
    List<ThreadViewComment>? overlaidReplies;
    if (replies != null) {
      final mapped = [
        for (final reply in replies) _overlay(reply, since: since),
      ];
      final repliesChanged = Iterable<int>.generate(replies.length)
          .any((index) => !identical(replies[index], mapped[index]));
      if (repliesChanged) {
        overlaidReplies = mapped;
      }
    }

    if (identical(comment, node.comment) && overlaidReplies == null) {
      return node;
    }
    return node.copyWith(comment: comment, replies: overlaidReplies);
  }

  /// The removed placeholder for [live] under [removal].
  ///
  /// Returns [live] when it already is a removed placeholder the server
  /// served: it carries the server's own moderation and capabilities (such
  /// as restore), which the local placeholder would drop. Otherwise, for a
  /// live comment or for [removal]'s own local placeholder (which carries
  /// [removal]'s moderation object), returns the server's placeholder that
  /// [readBackRemovedComment] adopted, else the locally built one: no
  /// record or embed, a DID-only author, no moderation capabilities, and
  /// [removal]'s moderation.
  CommentView _removedPlaceholder(
    CommentView live,
    ({int sequence, ModerationView moderation, CommentView? served}) removal,
  ) {
    final isLocalPlaceholder = identical(live.moderation, removal.moderation);
    if (live.isDeleted && live.moderation != null && !isLocalPlaceholder) {
      return live;
    }
    final served = removal.served;
    if (served != null) {
      return served;
    }
    if (isLocalPlaceholder) {
      return live;
    }
    final author = live.author;
    return CommentView(
      uri: live.uri,
      cid: live.cid,
      isDeleted: true,
      deletionReason: 'moderator',
      createdAt: live.createdAt,
      indexedAt: live.indexedAt,
      author: author == null
          ? null
          : AuthorView(did: author.did, handle: 'handle.invalid'),
      post: live.post,
      parent: live.parent,
      stats: live.stats,
      viewer: CommentViewerState(
        vote: live.viewer?.vote,
        voteUri: live.viewer?.voteUri,
        saved: live.viewer?.saved,
        saveVersion: live.viewer?.saveVersion,
        saveSession: live.viewer?.saveSession,
      ),
      moderation: removal.moderation,
    );
  }

  /// Maximum comment length in characters (matches backend limit)
  /// Note: This counts Unicode grapheme clusters, so emojis count correctly
  static const int maxCommentLength = 10000;

  /// Default staleness threshold for background refresh
  static const Duration stalenessThreshold = Duration(minutes: 5);

  /// The getComments error code for a post that no longer exists (removed
  /// or deleted). See [errorCode].
  static const String rootNotFoundErrorCode = 'RootNotFound';

  /// Default backoff schedule while waiting for the AppView to index a
  /// newly created comment (~1-2s firehose lag). Injectable via the
  /// constructor so tests don't need real delays.
  static const List<Duration> _defaultIndexingRetryDelays = [
    Duration(milliseconds: 400),
    Duration(milliseconds: 800),
    Duration(milliseconds: 1200),
  ];

  final CovesApiService _apiService;
  final VoteProvider? _voteProvider;

  /// Seeds vote state from each comments response. Injected by the cache
  /// that builds these providers; when omitted, built from the raw vote
  /// provider this constructor still accepts.
  final ViewerStateHydrator _hydrator;

  final CommentService? _commentService;

  /// App-owned; carries edits to and from other screens' providers and
  /// must not be disposed here.
  final CommentChangeBroadcast? _commentChangeBroadcast;
  final List<Duration> _indexingRetryDelays;

  // Post context - immutable per provider instance
  final String _postUri;
  final String _postCid;

  /// The current thread as a value tree, for lookup and node replacement.
  ///
  /// Cheap to build per use: [CommentThreadTree] wraps [comments] by
  /// reference instead of copying it.
  CommentThreadTree get _tree => CommentThreadTree(_controller.items);

  // The most recently started refresh: its number, the sort it fetches,
  // its kind and the session key read when it started. Set only when a
  // refresh starts, so an older refresh landing never changes it.
  ({int number, String sort, _RefreshKind kind, Object? sessionKey})
  _latestRefresh = (
    number: 0,
    sort: 'hot',
    kind: _RefreshKind.normal,
    sessionKey: null,
  );

  // The number of the last refresh that failed while it was current.
  // Superseded refreshes never get here: their results are dropped whole.
  int? _failedRefreshRequest;

  // Last known total from an accepted first page. Some responses omit it.
  int? _threadCount;

  // Set when a comments request of the current refresh (its first page, a
  // later page, or a subtree load against the current tree) fails with
  // [rootNotFoundErrorCode]: the post is gone, so pagination and subtree
  // loads stop and [errorCode] reports it. Cleared only when the
  // current refresh's first page succeeds; a refresh that fails any other
  // way (a 500, no connection) says nothing about the post.
  bool _postGone = false;

  // The controller's first-page loading flag as of its previous
  // notification, so [_onControllerChanged] can tell when a refresh lands.
  bool _wasLoadingFirstPage = false;

  // Bumped whenever a whole-tree refresh lands (refresh/sort change/delete).
  // In-flight subtree fetches capture it at start and discard their response
  // if it changed, so a stale subtree is never merged into a newer tree.
  int _treeGeneration = 0;

  // Collapsed thread state - stores URIs of collapsed comments
  final Set<String> _collapsedComments = {};

  // In-flight "load more replies" subtree fetches, keyed by comment URI,
  // with the tree generation each one started under. Duplicate calls for the
  // same URI under the same generation get the existing future back so every
  // caller receives the real result instead of null. A call after a refresh
  // landed replaces the entry with a fresh fetch instead of joining the
  // stale one, whose result would be discarded.
  final Map<String, ({Future<ThreadViewComment?> future, int generation})>
  _loadingMoreReplies = {};

  /// Saved scroll offset. Passive state; updates do not notify listeners.
  double scrollPosition = 0;

  // Draft replies - text and attached images, stored per-parent-URI (null
  // key = top-level reply to post)
  // This allows users to have separate drafts for different comments within
  // the same post. A draft is its text and formatting plus its images; it
  // owns its attachments' files until they are taken.
  final Map<
    String?,
    ({ComposerDraft composer, List<ImageAttachment> attachments})
  >
  _drafts = {};

  // Staleness tracking for background refresh
  DateTime? _lastRefreshTime;

  // Comment configuration
  String _sort = 'hot';
  String? _timeframe;

  // The sort of the comments actually displayed. [sort] reverts to it when
  // the current refresh fails, and pagination and reply fetches always use
  // it so a cursor travels with the sort that produced it. It changes only
  // when a refresh lands, together with [_treeGeneration].
  String _loadedSort = 'hot';

  // Time update mechanism for periodic UI refreshes
  Timer? _timeUpdateTimer;
  final ValueNotifier<DateTime?> _currentTimeNotifier = ValueNotifier(null);

  bool _isDisposed = false;

  void _safeNotifyListeners() {
    if (_isDisposed) {
      return;
    }
    notifyListeners();
  }

  // Getters
  String get postUri => _postUri;
  String get postCid => _postCid;
  List<ThreadViewComment> get comments => _controller.items;

  int? get threadCount => _threadCount;

  /// Use the post as a fallback, never undercounting loaded replies.
  int commentCount(int postCount) => max(
    _threadCount ?? postCount,
    comments.fold<int>(0, (sum, node) => sum + node.loadedCount),
  );

  /// First-page load in flight. A quiet refresh never shows as loading.
  bool get isLoading =>
      isRefreshing && _latestRefresh.kind != _RefreshKind.quiet;

  /// Includes quiet refreshes that can still replace the entire tree.
  bool get isRefreshing => _controller.isLoading;
  bool get isLoadingMore => _controller.isLoadingMore;
  String? get error => _controller.error;

  /// Server error code of the last first-page load or refresh failure, or
  /// [rootNotFoundErrorCode] when a next page or subtree load failed with
  /// it; null on success or when the failure carried no code.
  ///
  /// [rootNotFoundErrorCode] whenever any comments request of the current
  /// refresh (first page, sort change, next page, or a subtree load against
  /// the current tree) failed with it. That state is terminal for the thread
  /// until a refresh lands: [hasMore] is false, and load-more and
  /// [loadMoreReplies] request nothing.
  String? get errorCode {
    if (_postGone) {
      return rootNotFoundErrorCode;
    }
    return switch (_controller.errorCause) {
      final ApiException exception => exception.errorCode,
      _ => null,
    };
  }

  /// Pagination error for the list footer; never drives the full-screen
  /// error.
  String? get loadMoreError => _controller.loadMoreError;
  bool get hasMore => !_postGone && _controller.hasMore;
  String? get nextPageCursor => hasMore ? _controller.cursor : null;
  String get sort => _sort;
  String? get timeframe => _timeframe;
  ValueNotifier<DateTime?> get currentTimeNotifier => _currentTimeNotifier;
  Set<String> get collapsedComments => Set.unmodifiable(_collapsedComments);

  /// Comment URIs with an in-flight "load more replies" subtree fetch
  /// (for spinner state in the UI).
  Set<String> get loadingMoreReplies =>
      Set.unmodifiable(_loadingMoreReplies.keys);
  DateTime? get lastRefreshTime => _lastRefreshTime;

  /// Changes whenever a whole-tree refresh lands. A caller that sees
  /// [loadMoreReplies] return null can compare this against the value it
  /// read before the call: a change means a refresh landed while its fetch
  /// was in flight and the subtree was discarded as stale, not that the
  /// comment was missing.
  int get treeGeneration => _treeGeneration;

  /// Get draft text for a specific parent URI
  ///
  /// [parentUri] - URI of parent comment (null for top-level post reply)
  /// Returns the draft's text and formatting, or null if no draft exists
  ComposerDraft? getDraft({String? parentUri}) => _drafts[parentUri]?.composer;

  /// Legacy getters for backward compatibility
  /// @deprecated Use getDraft(parentUri: ...) instead
  String get draftText => _drafts.values.firstOrNull?.composer.text ?? '';
  String? get draftParentUri => _drafts.keys.firstOrNull;

  /// Check if cached data is stale and should be refreshed in background
  bool get isStale {
    if (_lastRefreshTime == null) {
      return true;
    }
    return DateTime.now().difference(_lastRefreshTime!) > stalenessThreshold;
  }

  /// Save a draft reply's text, formatting ranges and attached images,
  /// replacing the draft
  ///
  /// [draft] - The draft text and ranges; a draft whose text is blank is
  /// not stored and removes any stored draft
  /// [parentUri] - URI of parent comment (null for top-level post reply)
  /// [attachments] - The draft's images; the draft owns their files
  ///
  /// Each parent URI gets its own draft, so switching between replies
  /// preserves drafts for each context. Owned files of the old draft's
  /// attachments that are not in [attachments] are deleted. A disposed
  /// provider keeps no draft and deletes the owned files of [attachments].
  void saveDraft(
    ComposerDraft draft, {
    String? parentUri,
    List<ImageAttachment> attachments = const [],
  }) {
    if (_isDisposed) {
      _deleteOwnedFiles(attachments);
      return;
    }
    final previous = _drafts[parentUri];
    if (draft.text.trim().isEmpty && attachments.isEmpty) {
      // Remove empty drafts to avoid clutter
      _drafts.remove(parentUri);
    } else {
      _drafts[parentUri] = (composer: draft, attachments: List.of(attachments));
    }
    if (previous != null) {
      _deleteOwnedFiles(
        previous.attachments.where(
          (old) => !attachments.any((kept) => identical(kept, old)),
        ),
      );
    }
    // No notifyListeners - this is passive state save
  }

  /// Clear the draft for a specific parent (call after successful
  /// submission), deleting the owned files of its attachments
  ///
  /// [parentUri] - URI of parent comment (null for top-level post reply)
  void clearDraft({String? parentUri}) {
    final removed = _drafts.remove(parentUri);
    if (removed != null) {
      _deleteOwnedFiles(removed.attachments);
    }
  }

  /// Removes and returns the draft's attachments without deleting their
  /// files; the caller owns them from then on. The draft's text stays.
  List<ImageAttachment> takeDraftAttachments({String? parentUri}) {
    final draft = _drafts[parentUri];
    if (draft == null) {
      return const [];
    }
    if (draft.composer.text.trim().isEmpty) {
      _drafts.remove(parentUri);
    } else {
      _drafts[parentUri] = (composer: draft.composer, attachments: const []);
    }
    return draft.attachments;
  }

  /// Whether the draft for [parentUri] has non-blank text or any attachment.
  bool hasDraft({String? parentUri}) {
    final draft = _drafts[parentUri];
    return draft != null &&
        (draft.composer.text.trim().isNotEmpty || draft.attachments.isNotEmpty);
  }

  void _deleteOwnedFiles(Iterable<ImageAttachment> attachments) {
    for (final attachment in attachments) {
      if (attachment.ownsFile) {
        deletePreparedImageFile(attachment.file);
      }
    }
  }

  /// Toggle collapsed state for a comment thread
  ///
  /// When collapsed, the comment's replies are hidden from view.
  /// Long-pressing the same comment again will expand the thread.
  void toggleCollapsed(String uri) {
    if (_collapsedComments.contains(uri)) {
      _collapsedComments.remove(uri);
    } else {
      _collapsedComments.add(uri);
    }
    _safeNotifyListeners();
  }

  /// Check if a specific comment is collapsed
  bool isCollapsed(String uri) => _collapsedComments.contains(uri);

  /// Reveal a linked comment without opening unrelated collapsed threads.
  bool expandToComment(String uri) {
    final before = _collapsedComments.length;
    _collapsedComments.removeWhere(
      (ancestor) => _tree.findByUri(ancestor)?.findByUri(uri) != null,
    );
    if (_collapsedComments.length == before) {
      return false;
    }
    _safeNotifyListeners();
    return true;
  }

  /// Start periodic time updates for "time ago" strings
  ///
  /// Updates currentTime every minute to trigger UI rebuilds for
  /// comment timestamps. This ensures "5m ago" updates to "6m ago" without
  /// requiring user interaction.
  ///
  /// Uses ValueNotifier to avoid triggering full provider rebuilds.
  void startTimeUpdates() {
    // Cancel existing timer if any
    _timeUpdateTimer?.cancel();

    // Update current time immediately
    _currentTimeNotifier.value = DateTime.now();

    // Set up periodic updates (every minute)
    _timeUpdateTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _currentTimeNotifier.value = DateTime.now();
    });

    if (kDebugMode) {
      debugPrint('⏰ Started periodic time updates for comment timestamps');
    }
  }

  /// Stop periodic time updates
  void stopTimeUpdates() {
    _timeUpdateTimer?.cancel();
    _timeUpdateTimer = null;
    _currentTimeNotifier.value = null;

    if (kDebugMode) {
      debugPrint('⏰ Stopped periodic time updates');
    }
  }

  /// Load comments for this provider's post
  ///
  /// Parameters:
  /// - [refresh]: Whether to refresh from the beginning (true) or paginate
  /// (false)
  /// - [quiet]: When refreshing, don't flip [isLoading] (no full-list loading
  ///   flicker). Used for background retries while waiting for the AppView to
  ///   index a newly created comment.
  ///
  /// A refresh supersedes anything in flight, including another refresh.
  /// Never throws; failures land on [error] (refresh) or [loadMoreError]
  /// (pagination). A no-op once disposed.
  Future<void> loadComments({bool refresh = false, bool quiet = false}) async {
    if (_isDisposed) {
      return;
    }
    if (!refresh) {
      await loadMoreComments();
      return;
    }

    await _refresh(quiet ? _RefreshKind.quiet : _RefreshKind.normal);
  }

  /// Refresh [sort] from the first page and return this refresh's request
  /// number (compare it with [_failedRefreshRequest]).
  ///
  /// Only this method may call the controller's refresh, retry or reset:
  /// [_onControllerChanged] treats every fall of the controller's
  /// first-page loading flag without an error as [_latestRefresh] landing,
  /// so a first-page load started anywhere else would be credited to it.
  Future<int> _refresh(_RefreshKind kind) async {
    final request = _latestRefresh.number + 1;
    _latestRefresh = (
      number: request,
      sort: _sort,
      kind: kind,
      sessionKey: _sessionKeyOf?.call(),
    );
    if (kDebugMode) {
      debugPrint('📡 Fetching comments: sort=$_sort, postUri=$_postUri');
    }
    await _controller.refresh();
    return request;
  }

  Future<_CommentsPage> _fetchCommentsPage(String? cursor) async {
    // Every page, first or next, belongs to the latest refresh when it
    // starts; one that a newer refresh superseded must not mark the post
    // gone.
    final refreshNumber = _latestRefresh.number;
    final removalsBefore = _removalSequence;
    try {
      final response = await _apiService.getComments(
        postUri: _postUri,
        sort: cursor == null ? _latestRefresh.sort : _loadedSort,
        timeframe: _timeframe,
        cursor: cursor,
      );
      // A removal confirmed while this page was in flight must not be
      // undone by the content the page still carries.
      return _CommentsPage(
        total: response.commentCount,
        items: [
          for (final thread in response.comments)
            _overlay(thread, since: removalsBefore),
        ],
        cursor: response.cursor,
      );
    } on ApiException catch (error) {
      if (error.errorCode == rootNotFoundErrorCode &&
          refreshNumber == _latestRefresh.number) {
        // Set before the controller records the failure, so its
        // notification already carries the new errorCode.
        _postGone = true;
      }
      rethrow;
    }
  }

  /// Apply viewer vote state from the page that just landed. The controller
  /// hands over only its fresh (deduplicated) comments, and nothing for a
  /// stale or disposed response.
  Future<void> _hydrateCommentVotes(List<ThreadViewComment> newItems) async {
    _hydrator.hydrateCommentTree(newItems);
  }

  /// Everything the pagination controller swallows: fetch failures the UI
  /// already reports, vote-hydration failures it does not, and failures of
  /// superseded requests. Typed [ApiException]s are the expected,
  /// user-presentable failures and are skipped, as in UserProfileProvider.
  void _reportUnexpected(Object error, StackTrace stackTrace) {
    if (error is ApiException) {
      return;
    }
    unawaited(Sentry.captureException(error, stackTrace: stackTrace));
  }

  void _onControllerChanged() {
    // The first-page flag only falls when the current refresh settles: with
    // no error when its page reached the controller, with the error set when
    // it failed. A superseded refresh never touches the controller's state.
    final refreshSettled = _wasLoadingFirstPage && !_controller.isLoading;
    _wasLoadingFirstPage = _controller.isLoading;

    if (refreshSettled && _controller.error != null) {
      _failedRefreshRequest = _latestRefresh.number;
      // The displayed comments are still the loaded sort's.
      _sort = _loadedSort;
      if (_latestRefresh.kind == _RefreshKind.sortChange && !_postGone) {
        // setSortOption reports this failure through its return value (the
        // screen's snackbar), so the error is cleared before any listener
        // sees it. clearError re-enters this method, which forwards the
        // notification with the error already gone. A post that is gone
        // keeps its error: the thread itself is unavailable, not the sort.
        _controller.clearError();
        return;
      }
    } else if (refreshSettled) {
      // The current refresh's first page landed: the post is served again.
      _postGone = false;
      _loadedSort = _latestRefresh.sort;
      _sessionStamp = _latestRefresh.sessionKey;
      _lastRefreshTime = DateTime.now();
      // The whole tree was replaced - invalidate in-flight subtree fetches
      // so they don't merge stale data into the new tree.
      _treeGeneration++;
      if (kDebugMode) {
        debugPrint(
          '✅ Comments loaded: ${_controller.items.length} comments total',
        );
      }
    }
    // Any landing can bring the first comments (e.g. a next page after an
    // empty first page), not just a refresh.
    if (!_isDisposed &&
        _controller.items.isNotEmpty &&
        _timeUpdateTimer == null) {
      startTimeUpdates();
    }
    _safeNotifyListeners();
  }

  /// Refresh comments (pull-to-refresh)
  ///
  /// Reloads comments from the beginning for the current post.
  Future<void> refreshComments() async {
    await loadComments(refresh: true);
  }

  Future<void>? _nextPageLoad;

  /// Join a page already requested by scrolling so a simultaneous comment
  /// lookup waits for its results. A refresh supersedes that page and clears
  /// the controller's loading-more flag even before the old request returns.
  ///
  /// A no-op while refreshing, at the end of the thread, while
  /// [loadMoreError] is set, once the post is gone (see [errorCode]), or
  /// once disposed; the footer's Retry goes through [retryLoadMore].
  Future<void> loadMoreComments() => _loadPage(retry: false);

  /// The footer's Retry: clears [loadMoreError] and fetches the same page
  /// again. A no-op once the post is gone or once disposed.
  Future<void> retryLoadMore() => _loadPage(retry: true);

  Future<void> _loadPage({required bool retry}) async {
    if (_isDisposed || _postGone) {
      return;
    }
    if (isLoadingMore) {
      await _nextPageLoad;
      return;
    }
    _nextPageLoad = retry
        ? _controller.retryLoadMore()
        : _controller.loadMore();
    await _nextPageLoad;
  }

  /// Fetches the server's current copy of the comment at [commentUri] with
  /// its first page of replies, without merging it into the loaded tree.
  ///
  /// For screens holding their own snapshot of a comment (a focused
  /// thread's ancestor rows). Returns null when the response does not carry
  /// that comment, or once disposed. A removal confirmed while the request
  /// was out is applied to the result.
  ///
  /// Throws [MalformedCommentUriException] for a comment URI with no rkey.
  /// Throws ApiException/AuthenticationException on network or auth errors.
  Future<ThreadViewComment?> fetchCommentSnapshot(String commentUri) async {
    if (_isDisposed || _postGone) {
      return null;
    }
    final removalsBefore = _removalSequence;
    final refreshNumber = _latestRefresh.number;
    final generation = _treeGeneration;
    final sessionKey = _sessionKeyOf?.call();
    try {
      final entry = await _fetchServedComment(commentUri);
      if (_isDisposed || entry == null) {
        return null;
      }
      return _overlay(entry, since: removalsBefore);
    } on ApiException catch (error) {
      _recordSubtreeRootNotFound(
        error,
        refreshNumber: refreshNumber,
        generation: generation,
        sessionKey: sessionKey,
      );
      rethrow;
    }
  }

  void _recordSubtreeRootNotFound(
    ApiException error, {
    required int refreshNumber,
    required int generation,
    required Object? sessionKey,
  }) {
    if (!_isDisposed &&
        error.errorCode == rootNotFoundErrorCode &&
        refreshNumber == _latestRefresh.number &&
        generation == _treeGeneration &&
        sessionKey == _sessionKeyOf?.call()) {
      _postGone = true;
      _safeNotifyListeners();
    }
  }

  /// The server's current copy of the comment at [commentUri] with its
  /// first page of replies, as served; null when the response does not
  /// carry that comment.
  Future<ThreadViewComment?> _fetchServedComment(String commentUri) async {
    final rkey = _rkeyOf(commentUri);
    final response = await _apiService.getComments(
      postUri: _postUri,
      sort: _loadedSort,
      timeframe: _timeframe,
      parentRkey: rkey,
    );
    return response.comments
        .where((thread) => thread.comment.uri == commentUri)
        .firstOrNull;
  }

  /// Reads the comment at [commentUri], just removed through
  /// [markCommentRemoved], back from the server once, so its placeholder
  /// carries the server's moderation and capabilities (such as restore).
  ///
  /// When the server serves it as a removed placeholder offering restore
  /// and the removal recorded when the read started is still the current
  /// one, that placeholder replaces the local one wherever it shows (the
  /// comment only; its replies and reply pagination stay) and the overlay
  /// applies it from then on. Any other answer, a failed read, a removal
  /// cleared or recorded again while the read was out, or disposal changes
  /// nothing. Never retries and never throws ApiException.
  Future<void> readBackRemovedComment(String commentUri) async {
    final removal = _removals[commentUri];
    if (_isDisposed || removal == null) {
      return;
    }
    final ThreadViewComment? entry;
    try {
      entry = await _fetchServedComment(commentUri);
    } on ApiException {
      return;
    }
    if (_isDisposed || _removals[commentUri]?.sequence != removal.sequence) {
      return;
    }
    final served = entry?.comment;
    final viewer = served?.viewer;
    final offersRestore =
        viewer != null &&
        (viewer.moderation.contains(ModerationCapability.restore) ||
            viewer.communityModeration.contains(
              CommunityModerationCapability.restore,
            ));
    if (served == null ||
        !served.isDeleted ||
        served.moderation?.state != ModerationState.removed ||
        !offersRestore) {
      return;
    }
    _removals[commentUri] = (
      sequence: removal.sequence,
      moderation: removal.moderation,
      served: served,
    );

    final current = _controller.items;
    final adopted = [
      for (final thread in current)
        _replaceLocalPlaceholder(thread, removal.moderation, served),
    ];
    final changed = Iterable<int>.generate(current.length)
        .any((index) => !identical(current[index], adopted[index]));
    if (changed) {
      // Notifies through [_onControllerChanged].
      _controller.replaceItems(adopted);
    } else {
      // Screens holding their own snapshots re-apply the overlay.
      _safeNotifyListeners();
    }
  }

  /// [node] with every comment that is the local placeholder carrying
  /// [localModeration] replaced by [served], keeping replies and reply
  /// pagination; [node] itself when none is.
  ThreadViewComment _replaceLocalPlaceholder(
    ThreadViewComment node,
    ModerationView localModeration,
    CommentView served,
  ) {
    final comment = identical(node.comment.moderation, localModeration)
        ? served
        : node.comment;

    final replies = node.replies;
    List<ThreadViewComment>? replacedReplies;
    if (replies != null) {
      final mapped = [
        for (final reply in replies)
          _replaceLocalPlaceholder(reply, localModeration, served),
      ];
      final repliesChanged = Iterable<int>.generate(replies.length)
          .any((index) => !identical(replies[index], mapped[index]));
      if (repliesChanged) {
        replacedReplies = mapped;
      }
    }

    if (identical(comment, node.comment) && replacedReplies == null) {
      return node;
    }
    return node.copyWith(comment: comment, replies: replacedReplies);
  }

  /// The record key of a comment AT-URI: its last path segment.
  ///
  /// Throws [MalformedCommentUriException] when there is none. Note:
  /// Uri.parse cannot handle at:// URIs (the DID's colons look like an
  /// invalid port).
  static String _rkeyOf(String commentUri) {
    final segments = commentUri.split('/');
    final rkey = segments.length > 1 ? segments.last : '';
    if (rkey.isEmpty) {
      throw MalformedCommentUriException(commentUri);
    }
    return rkey;
  }

  /// Load more replies for a specific comment ("Load more replies" button)
  ///
  /// Fetches the subtree rooted at [commentUri] via the getComments
  /// `parentRkey` parameter and merges it into the in-memory comment tree.
  /// This surfaces replies hidden by the per-parent sibling cap or the
  /// nesting-depth cutoff of the original thread fetch. When the node
  /// already has a [ThreadViewComment.repliesCursor] (a previous page was
  /// fetched), the cursor is sent and the new page of direct replies is
  /// appended instead of replacing what's already loaded.
  ///
  /// Returns the merged subtree so callers (e.g. the focused thread screen)
  /// can render it even when the node is no longer present in the top-level
  /// tree. If a fetch for the same comment is already in flight and started
  /// against the current tree, the EXISTING future is returned, so every
  /// caller gets the real result. If it started before a whole-tree refresh
  /// landed, a fresh fetch against the current tree is issued instead; the
  /// stale fetch still settles with null for its own callers.
  /// Returns null when the server returned no/mismatched subtree (the
  /// node's hasMore/cursor are cleared on an empty response so the UI stops
  /// offering a load-more that can never succeed), when the response became
  /// stale (a whole-tree refresh landed mid-flight), or when the provider
  /// was disposed. Also returns null, without a request, while the post is
  /// gone ([errorCode] is [rootNotFoundErrorCode]).
  ///
  /// A failure with [rootNotFoundErrorCode] against the current tree marks
  /// the post gone, as a failed first or next page does, then rethrows.
  ///
  /// Throws [MalformedCommentUriException] for a comment URI with no rkey.
  /// Throws ApiException/AuthenticationException on network or auth errors.
  Future<ThreadViewComment?> loadMoreReplies(String commentUri) {
    if (_isDisposed || _postGone) {
      return Future.value();
    }
    final inFlight = _loadingMoreReplies[commentUri];
    if (inFlight != null && inFlight.generation == _treeGeneration) {
      return inFlight.future;
    }

    final rkey = _rkeyOf(commentUri);

    // Register the in-flight future BEFORE starting the work: the fetch can
    // fail synchronously, and _doLoadMoreReplies' cleanup must always run
    // after the map entry exists or the entry would leak forever.
    final completer = Completer<ThreadViewComment?>();
    _loadingMoreReplies[commentUri] = (
      future: completer.future,
      generation: _treeGeneration,
    );
    _safeNotifyListeners();
    completer.complete(_doLoadMoreReplies(commentUri, rkey, completer.future));
    return completer.future;
  }

  Future<ThreadViewComment?> _doLoadMoreReplies(
    String commentUri,
    String rkey,
    Future<ThreadViewComment?> registeredFuture,
  ) async {
    // Capture the tree generation before the fetch: if the tree is wholesale
    // replaced (refresh/sort change/delete) while we're in flight, this
    // response no longer belongs to what's on screen. A sort change still in
    // flight does not make it stale - the fetch uses the loaded sort, which
    // only changes when a refresh lands and bumps the generation.
    final startGeneration = _treeGeneration;
    final refreshNumber = _latestRefresh.number;
    final sessionKey = _sessionKeyOf?.call();

    // Pass the stored cursor (if any) so a node with more than one page of
    // direct replies advances through pages instead of refetching page 1.
    //
    // Captured BEFORE the fetch, while the existing node is looked up AFTER
    // it: a concurrent refetch can drop the node while this page is in
    // flight, and the two observations are then allowed to disagree. Pinned
    // by a test - do not collapse them into one lookup.
    final requestCursor = _tree.findByUri(commentUri)?.repliesCursor;
    final removalsBefore = _removalSequence;

    try {
      final response = await _apiService.getComments(
        postUri: _postUri,
        sort: _loadedSort,
        timeframe: _timeframe,
        parentRkey: rkey,
        cursor: requestCursor,
      );

      if (_isDisposed) {
        return null;
      }

      if (_treeGeneration != startGeneration) {
        if (kDebugMode) {
          debugPrint(
            '⚠️ loadMoreReplies: discarding stale subtree for $rkey '
            '(tree refreshed mid-flight)',
          );
        }
        return null;
      }

      final existingNode = _tree.findByUri(commentUri);

      if (response.comments.isEmpty) {
        // Nothing to load - clear the node's pagination state so the
        // "load more" affordance disappears instead of spinning forever.
        //
        // Deliberately BEFORE the anchoring guard below, and with no
        // changed-check of its own: the outer condition is what keeps this
        // a genuine no-op for a node with nothing to clear.
        if (existingNode != null &&
            (existingNode.hasMore || existingNode.repliesCursor != null)) {
          final cleared = existingNode.copyWith(
            hasMore: false,
            repliesCursor: null,
          );
          _controller.replaceItems(_tree.replaceNode(cleared).tree.nodes);
        }
        return null;
      }

      // Contract guard: the response must contain the subtree rooted at the
      // requested comment as its sole top-level entry.
      // A removal confirmed while this subtree was in flight must not be
      // undone by the content it still carries.
      final fresh = _overlay(response.comments.first, since: removalsBefore);
      if (fresh.comment.uri != commentUri) {
        if (kDebugMode) {
          debugPrint(
            '⚠️ loadMoreReplies: response anchored at ${fresh.comment.uri}, '
            'expected $commentUri - discarding',
          );
        }
        return null;
      }

      // The response cursor paginates this node's direct replies; if
      // present there are more direct replies beyond this page.
      final subtree = CommentThreadTree.subtreeFromResponse(
        fresh: fresh,
        existingNode: existingNode,
        requestCursor: requestCursor,
        responseCursor: response.cursor,
      );

      final merge = _tree.replaceNode(subtree);
      if (merge.replaced) {
        _controller.replaceItems(merge.tree.nodes);
      } else {
        // The walk changed nothing. Usually that means the node is not in
        // the top-level tree at all (e.g. below the depth cap, when the
        // focused thread screen calls this) - but the merge is also a no-op
        // if the subtree were already the instance sitting there, and the
        // walk cannot tell the two apart. Either way the returned subtree
        // is still useful to the caller.
        if (kDebugMode) {
          debugPrint(
            'ℹ️ loadMoreReplies: nothing in the top-level tree changed for '
            '$commentUri - returning the subtree unmerged',
          );
        }
      }

      // Apply viewer vote state from [fresh] - the nodes this response
      // actually delivered - NOT from the merged subtree. The merge
      // preserves earlier-hydrated branches whose snapshots are old;
      // re-applying those could roll back a vote the server has since
      // confirmed through another surface (they were applied when their
      // own response arrived, which is enough). Nodes with an optimistic
      // vote the server has not indexed yet are protected either way.
      _hydrator.hydrateCommentTree([fresh]);

      if (kDebugMode) {
        debugPrint(
          '✅ Loaded replies subtree for $rkey '
          '(${subtree.replies?.length ?? 0} direct replies)',
        );
      }

      return subtree;
    } on ApiException catch (error) {
      _recordSubtreeRootNotFound(
        error,
        refreshNumber: refreshNumber,
        generation: startGeneration,
        sessionKey: sessionKey,
      );
      rethrow;
    } finally {
      // Remove only this fetch's own entry: a stale fetch must not remove
      // the fresh fetch that replaced it after a refresh.
      if (!_isDisposed &&
          identical(
            _loadingMoreReplies[commentUri]?.future,
            registeredFuture,
          )) {
        _loadingMoreReplies.remove(commentUri);
        _safeNotifyListeners();
      }
    }
  }

  /// Change sort order
  ///
  /// Updates the sort option and refreshes comments with it, superseding
  /// anything in flight. Available options: 'hot', 'top', 'new'
  ///
  /// Returns false only when this sort change is still the current request
  /// and its refresh failed. Then [sort] reverts to the sort of the
  /// comments on screen and [error] stays null, so the return value (the
  /// screen's snackbar) is the only report of the failure. A failure with
  /// [rootNotFoundErrorCode] is the exception: [error] and [errorCode] keep
  /// it, since the thread itself is unavailable, not the sort. A sort change
  /// superseded by a newer refresh or sort change returns true and reverts
  /// nothing; the newer request decides the outcome. Once disposed it
  /// changes nothing and returns true.
  Future<bool> setSortOption(String newSort) async {
    if (_isDisposed || _sort == newSort) {
      return true;
    }

    _sort = newSort;
    _safeNotifyListeners();

    final request = await _refresh(_RefreshKind.sortChange);
    return _failedRefreshRequest != request;
  }

  /// Vote on a comment
  ///
  /// Delegates to VoteProvider for optimistic updates and API calls.
  /// The VoteProvider handles:
  /// - Optimistic UI updates
  /// - API call to user's PDS
  /// - Rollback on error
  ///
  /// Parameters:
  /// - [commentUri]: AT-URI of the comment
  /// - [commentCid]: Content ID of the comment
  /// - [voteType]: Vote direction ('up' or 'down')
  ///
  /// Returns:
  /// - true if vote was created
  /// - false if vote was removed (toggled off)
  Future<bool> voteOnComment({
    required String commentUri,
    required String commentCid,
    String voteType = 'up',
  }) async {
    if (_voteProvider == null) {
      throw Exception('VoteProvider not available');
    }

    try {
      final result = await _voteProvider.toggleVote(
        postUri: commentUri,
        postCid: commentCid,
        direction: voteType,
      );

      if (kDebugMode) {
        debugPrint('✅ Comment vote ${result ? 'created' : 'removed'}');
      }

      return result;
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('❌ Failed to vote on comment: $e');
      }
      rethrow;
    }
  }

  /// Create a comment on the current post or as a reply to another comment
  ///
  /// Parameters:
  /// - [content]: The comment text content
  /// - [parentComment]: Optional parent comment for nested replies.
  ///   If null, this is a top-level reply to the post.
  /// - [isNsfw]: whether the record self-labels the comment `nsfw`
  ///
  /// The reply reference structure:
  /// - Root: Always points to the original post (_postUri, _postCid)
  /// - Parent: Points to the post (top-level) or the parent comment (nested)
  ///
  /// After successful creation, refreshes the comments list.
  ///
  /// Throws:
  /// - ValidationException if content is empty or too long
  /// - ApiException if CommentService is not available or no post is loaded
  /// - ApiException for API errors
  Future<void> createComment({
    required String content,
    List<RichTextFacet>? contentFacets,
    ThreadViewComment? parentComment,
    ImagesEmbedInput? embed,
    bool isNsfw = false,
  }) async {
    // Validate content; an image-only reply has no text and no facets
    final trimmedContent = content.trim();
    final hasImages = embed != null && embed.images.isNotEmpty;
    if (trimmedContent.isEmpty && !hasImages) {
      throw ValidationException('Comment cannot be empty');
    }
    final facets = trimmedContent.isEmpty ? null : contentFacets;

    // Use characters.length for proper Unicode/emoji counting
    final charCount = trimmedContent.characters.length;
    if (charCount > maxCommentLength) {
      throw ValidationException(
        'Comment too long ($charCount characters). '
        'Maximum is $maxCommentLength characters.',
      );
    }

    if (_commentService == null) {
      throw ApiException('CommentService not available');
    }

    // Root is always the original post
    final rootUri = _postUri;
    final rootCid = _postCid;

    // Parent depends on whether this is a top-level or nested reply
    final String parentUri;
    final String parentCid;

    if (parentComment != null) {
      // Nested reply - parent is the comment being replied to
      parentUri = parentComment.comment.uri;
      parentCid = parentComment.comment.cid;
    } else {
      // Top-level reply - parent is the post
      parentUri = rootUri;
      parentCid = rootCid;
    }

    if (kDebugMode) {
      debugPrint('💬 Creating comment');
      debugPrint('   Root: $rootUri');
      debugPrint('   Parent: $parentUri');
      debugPrint('   Is nested: ${parentComment != null}');
    }

    try {
      final response = await _commentService.createComment(
        rootUri: rootUri,
        rootCid: rootCid,
        parentUri: parentUri,
        parentCid: parentCid,
        content: trimmedContent,
        contentFacets: facets,
        embed: embed,
        selfLabels: isNsfw ? const ['nsfw'] : const [],
      );

      if (kDebugMode) {
        debugPrint('✅ Comment created: ${response.uri}');
      }

      // Surface the new comment. The AppView indexes new comments
      // asynchronously (firehose lag ~1-2s), so the first fetch can race
      // indexing and miss the comment we just created — retry briefly with
      // backoff until it shows up. Bounded so a comment that legitimately
      // falls outside the first page (deep pagination) can't loop forever.
      if (parentComment == null ||
          _tree.containsUri(parentComment.comment.uri)) {
        // Parent is visible in the top-level tree (or this is a top-level
        // reply): a refresh can surface the new comment. Retries use the
        // quiet path so the full list doesn't flicker into a loading state
        // on every attempt.
        await refreshComments();
        var attempt = 0;
        while (!_isDisposed &&
            attempt < _indexingRetryDelays.length &&
            !_tree.containsUri(response.uri)) {
          await Future<void>.delayed(_indexingRetryDelays[attempt]);
          attempt++;
          if (_isDisposed) {
            break;
          }
          await loadComments(refresh: true, quiet: true);
        }

        // Deep replies can still sit past the per-parent sibling cap or the
        // depth cutoff of the top-level refresh. Pull the parent's subtree
        // so the new reply is merged into the tree at its correct position.
        if (parentComment != null &&
            !_isDisposed &&
            !_tree.containsUri(response.uri)) {
          try {
            await loadMoreReplies(parentComment.comment.uri);
          } on Exception catch (e) {
            // The comment was created successfully; failing to hydrate the
            // subtree is not fatal — the reply is reachable via load-more.
            if (kDebugMode) {
              debugPrint('⚠️ Failed to hydrate reply subtree: $e');
            }
          }
        }
      } else {
        // The parent is NOT in the top-level tree (below the depth cap):
        // full refreshes can never surface the new reply, so retry the
        // parent's subtree fetch instead, verifying against the RETURNED
        // subtree (the merge into the top-level tree is a no-op here).
        var subtree = await _tryLoadReplySubtree(parentUri);
        var attempt = 0;
        while (!_isDisposed &&
            attempt < _indexingRetryDelays.length &&
            (subtree == null || subtree.findByUri(response.uri) == null)) {
          await Future<void>.delayed(_indexingRetryDelays[attempt]);
          attempt++;
          if (_isDisposed) {
            break;
          }
          subtree = await _tryLoadReplySubtree(parentUri);
        }
      }
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('❌ Failed to create comment: $e');
      }
      rethrow;
    }
  }

  /// Fetches the subtree rooted at [parentUri], swallowing fetch errors.
  ///
  /// Used by the post-create verification loop: the comment was already
  /// created successfully, so a failed hydration attempt is not fatal.
  Future<ThreadViewComment?> _tryLoadReplySubtree(String parentUri) async {
    try {
      return await loadMoreReplies(parentUri);
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('⚠️ Failed to hydrate reply subtree: $e');
      }
      return null;
    }
  }

  /// Edit one of the viewer's comments
  ///
  /// Sends [comment]'s stored record so its embed, langs and labels survive
  /// the full-record replace; a non-null [isNsfw] turns its `nsfw`
  /// self-label on or off first. When the comment is in the loaded tree its
  /// node, as it is when the save lands, is patched in place with the new
  /// content, facets and cid and returned; otherwise [comment] is returned
  /// with them. The edit is broadcast to other screens. There is no
  /// refetch: the AppView picks the edit up asynchronously, so an immediate
  /// read could still return the old text.
  ///
  /// Throws:
  /// - ValidationException if content is empty or too long
  /// - ApiException if CommentService is not available
  /// - ApiException without a request if [comment] has no stored record
  /// - ApiException for API errors (the tree is left unchanged)
  Future<CommentView> updateComment({
    required CommentView comment,
    required String content,
    List<RichTextFacet>? facets,
    bool? isNsfw,
  }) async {
    final trimmedContent = content.trim();
    if (trimmedContent.isEmpty) {
      throw ValidationException('Comment cannot be empty');
    }

    final charCount = trimmedContent.characters.length;
    if (charCount > maxCommentLength) {
      throw ValidationException(
        'Comment too long ($charCount characters). '
        'Maximum is $maxCommentLength characters.',
      );
    }

    if (_commentService == null) {
      throw ApiException('CommentService not available');
    }

    final storedRecord = comment.record;
    if (storedRecord == null) {
      // Saving without it would drop the embed, langs and labels.
      throw ApiException('Cannot edit a comment without its record');
    }
    final record = isNsfw == null
        ? storedRecord
        : storedRecord.withNsfwSelfLabel(enabled: isNsfw);

    final UpdateCommentResponse response;
    try {
      response = await _commentService.updateComment(
        uri: comment.uri,
        content: trimmedContent,
        facets: facets,
        record: record,
      );
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('❌ Failed to update comment: $e');
      }
      rethrow;
    }

    final edited = record.withContent(trimmedContent, facets);
    final updated =
        _applyCommentEdit(comment.uri, record: edited, cid: response.cid) ??
        comment.withEditedRecord(record: edited, cid: response.cid);
    _commentChangeBroadcast?.replaceComment(updated);

    return updated;
  }

  /// Patches the loaded node for [uri] with [record] and [cid], keeping its
  /// own stats, viewer state and replies; a tombstoned node (deleted, or
  /// removed by a moderator) is left alone. Returns the patched view, or
  /// null when nothing was patched.
  CommentView? _applyCommentEdit(
    String uri, {
    required CommentRecord record,
    required String cid,
  }) {
    if (_isDisposed) {
      return null;
    }
    final node = _tree.findByUri(uri);
    if (node == null || node.comment.isTombstoned) {
      return null;
    }
    final updated = node.comment.withEditedRecord(record: record, cid: cid);
    _controller.replaceItems(
      _tree.replaceNode(node.copyWith(comment: updated)).tree.nodes,
    );
    return updated;
  }

  void _onCommentChanged(CommentView comment) {
    final record = comment.record;
    // Same cid: this provider's own edit, already applied.
    if (record == null ||
        _tree.findByUri(comment.uri)?.comment.cid == comment.cid) {
      return;
    }
    _applyCommentEdit(comment.uri, record: record, cid: comment.cid);
  }

  /// Delete a comment
  ///
  /// Deletes a comment and refreshes the comment list.
  /// Only the comment author can delete their comments.
  ///
  /// Parameters:
  /// - [commentUri]: AT-URI of the comment to delete
  ///
  /// Throws:
  /// - ApiException if CommentService is not available
  /// - AuthenticationException if not authenticated
  /// - ApiException for API errors
  Future<void> deleteComment({required String commentUri}) async {
    if (_commentService == null) {
      throw ApiException('CommentService not available');
    }

    if (kDebugMode) {
      debugPrint('🗑️ Deleting comment: $commentUri');
    }

    try {
      await _commentService.deleteComment(uri: commentUri);

      if (kDebugMode) {
        debugPrint('✅ Comment deleted, refreshing comments');
      }

      // Refresh comments to reflect deletion
      await refreshComments();
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('❌ Failed to delete comment: $e');
      }
      rethrow;
    }
  }

  /// Retry loading after error
  Future<void> retry() => loadComments(refresh: true);

  @override
  void dispose() {
    _isDisposed = true;
    _commentChangeBroadcast?.removeCommentChangeListener(_onCommentChanged);
    // The drafts share the provider's lifetime
    for (final draft in _drafts.values) {
      _deleteOwnedFiles(draft.attachments);
    }
    _drafts.clear();
    // Stop time updates and cancel timer (also sets value to null)
    stopTimeUpdates();
    _controller.dispose();
    // Dispose the ValueNotifier last
    _currentTimeNotifier.dispose();
    super.dispose();
  }
}
