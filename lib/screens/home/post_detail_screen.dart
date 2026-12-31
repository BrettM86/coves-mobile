import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../constants/app_motion.dart';
import '../../models/comment.dart';
import '../../models/post.dart';
import '../../models/post_embed_input.dart';
import '../../models/post_get_result.dart';
import '../../providers/auth_provider.dart';
import '../../providers/comments_provider.dart';
import '../../providers/vote_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/comments_provider_cache.dart';
import '../../services/coves_api_service.dart';
import '../../services/post_change_broadcast.dart';
import '../../services/viewer_state_hydrator.dart';
import '../../theme/coves_palette.dart';
import '../../utils/community_handle_utils.dart';
import '../../utils/error_messages.dart';
import '../../utils/image_preparation.dart';
import '../../utils/pagination_scroll_listener.dart';
import '../../utils/post_web_link.dart';
import '../../utils/removal_copy.dart';
import '../../utils/responsive_utils.dart';
import '../../utils/web_link_builder.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/comment_thread.dart';
import '../../widgets/comments_header.dart';
import '../../widgets/community_avatar.dart';
import '../../widgets/detailed_post_view.dart';
import '../../widgets/loading_error_states.dart';
import '../../widgets/post_action_bar.dart';
import '../../widgets/post_options_menu.dart';
import '../../widgets/share_button.dart';
import '../../widgets/sign_in_dialog.dart';
import '../../widgets/status_bar_overlay.dart';
import '../../widgets/tappable_community.dart';
import '../compose/reply_screen.dart';
import 'focused_thread_screen.dart';

const _commentThreadMaxDepth = 6;

// Limit automatic requests driven by a single link. If a conversation is
// larger, the fetched comment can still open on its own.
const _maxFocusRequests = 20;

enum _CommentFocus { inactive, pending, inProgress }

/// Whether [VoteProvider] holds the post's vote state for the signed-in
/// account, which decides whether the action bar's vote can act.
enum _PostVoteHydration {
  /// The post's vote state came for the signed-in account.
  current,

  /// The signed-in account changed and the post's refetch for it is in
  /// flight.
  loading,

  /// The post's refetch for the signed-in account failed. Retry fetches it
  /// again.
  failed,
}

/// Post Detail Screen
///
/// Displays a full post with its comments.
/// Architecture: Standalone screen for route destination and PageView child.
///
/// Features:
/// - Full post display (reuses PostCard widget)
/// - Sort selector (Hot/Top/New) using dropdown
/// - Comment list with ListView.builder for performance
/// - Pull-to-refresh with RefreshIndicator
/// - Loading, empty, and error states
/// - Automatic comment loading on screen init
class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({
    required this.post,
    required this.sessionStamp,
    this.isOptimistic = false,
    this.ownedImageFiles = const [],
    this.initialImageIndex = 0,
    this.focusCommentUri,
    this.onPostRemoved,
    super.key,
  });

  /// Post to display (passed via route extras)
  final FeedViewPost post;

  /// The session the post was loaded under; null denies admin tools.
  final Object? sessionStamp;

  /// Called when the shown post is removed, so the owner (the
  /// post detail loader) can show the server's answer in its place.
  final VoidCallback? onPostRemoved;

  /// Optional AT-URI of a comment to scroll to and highlight after the
  /// thread loads (e.g. tapping one of your comments on your profile).
  ///
  /// Expand hidden replies inline when possible. Comments still outside
  /// the visible tree open in a [FocusedThreadScreen] instead.
  final String? focusCommentUri;

  /// The gallery page to open on, carried from the feed card.
  final int initialImageIndex;

  /// Whether this is an optimistic post (just created, not yet indexed)
  /// When true, skips initial comment load since we know there are no comments
  final bool isOptimistic;

  /// Local image files of an optimistic post that this screen owns.
  final List<File> ownedImageFiles;

  /// The comment count to display in the comments header.
  ///
  /// The server-side [serverCount] includes comments the viewer never sees
  /// (deleted, blocked, filtered). When the thread resolved successfully but
  /// nothing is renderable (not loading, no error, no comments, no further
  /// pages), returns 0 so the header shows its empty state instead of a
  /// count over an empty list. In every other state the server count stands.
  @visibleForTesting
  static int displayedCommentCount({
    required int serverCount,
    required bool isLoading,
    required bool hasError,
    required bool hasComments,
    required bool hasMore,
  }) {
    final resolvedEmpty = !isLoading && !hasError && !hasComments && !hasMore;
    return resolvedEmpty ? 0 : serverCount;
  }

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  /// The gallery page the reader is on. The post header scrolls away and is
  /// rebuilt when it comes back, so the page lives here, not in the gallery.
  /// Not state: nothing redraws when it changes.
  late int _imageIndex = widget.initialImageIndex;

  bool _revealed = false;
  final _revealedSpoilers = <String>{};

  // ScrollController created lazily; explicit comment focus overrides
  // restoration.
  late ScrollController _scrollController;
  // Borrows _scrollController; throttles the load-more trigger.
  late PaginationScrollListener _paginationListener;
  final GlobalKey _commentsHeaderKey = GlobalKey();

  // Cached provider from CommentsProviderCache
  late CommentsProvider _commentsProvider;
  CommentsProviderCache? _commentsCache;

  // Stored for dispose: a context.read there throws a FlutterError (an
  // Error, which the old `on Exception` guard missed) when the tree is
  // being finalized and the provider ancestor is already deactivated.
  AuthProvider? _authProvider;

  // The DID this screen last saw. Only a change from a DID to none is a
  // sign-out; AuthProvider also notifies for a sign-in starting or being
  // cancelled and for token refreshes, which leave the DID as it was.
  String? _signedInDid;

  // Counts the DID changes this screen has seen, so a post fetched for one
  // account is not applied after another change.
  int _accountChangeGeneration = 0;

  // Voting on the post is disabled unless this is current: a vote request
  // against another account's vote state can delete the account's vote.
  _PostVoteHydration _postVoteHydration = _PostVoteHydration.current;

  // Track initialization state
  bool _isInitialized = false;

  // Track if provider has been invalidated (e.g., by sign-out)
  bool _providerInvalidated = false;

  // Deep-link comment focus: attached to the target CommentCard by
  // CommentThread so it can be scrolled into view once built.
  final GlobalKey _focusedCommentKey = GlobalKey();
  var _focus = _CommentFocus.inactive;
  var _remainingFocusRequests = _maxFocusRequests;

  /// The shown post: [PostDetailScreen.post] until a replacement of the same
  /// post is published, such as one carrying a new server NSFW label.
  late FeedViewPost _post;
  late final PostChangeBroadcast _postChangeBroadcast;

  /// Set once the viewer's delete of the shown post is accepted while detail
  /// is the current route and detail is leaving, so the removal it broadcasts
  /// does not reload the route on its way out. Left unset when another route
  /// is above detail, so the broadcast reloads detail as "Post Not Found".
  bool _leavingAfterDelete = false;

  @override
  void initState() {
    super.initState();
    _post = widget.post;
    _postChangeBroadcast = context.read<PostChangeBroadcast>();
    _postChangeBroadcast.addPostChangeListener(_onPostChanged);
    // ScrollController and provider initialization moved to
    // didChangeDependencies
    // where we have access to context for synchronous provider acquisition
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Initialize provider synchronously on first call (has context access)
    // This ensures cached data is available for the first build, avoiding
    // the flash from loading state → content → scroll position jump
    if (!_isInitialized) {
      _initializeProviderSync();
    }
  }

  /// Listen for auth state changes to handle sign-out
  void _setupAuthListener() {
    _authProvider = context.read<AuthProvider>();
    _signedInDid = _authProvider!.did;
    _authProvider!.addListener(_onAuthChanged);
  }

  /// Handle a change of signed-in account: sign-out pops the screen; a
  /// sign-in or account switch drops the author-only removal notice, moves
  /// to the thread for the new account and refetches the post for that
  /// account.
  void _onAuthChanged() {
    if (!mounted) {
      return;
    }

    final previousDid = _signedInDid;
    final signedInDid = _authProvider!.did;
    _signedInDid = signedInDid;

    if (previousDid == signedInDid || !_isInitialized || _providerInvalidated) {
      return;
    }
    _accountChangeGeneration++;

    if (signedInDid != null) {
      // The notice carries the moderators' private message to the
      // previous account; the refetch brings back what this one may see.
      if (_post.post.communityRemoval != null) {
        _post = _post.copyWith(post: _post.post.withoutCommunityRemoval());
      }
      _reacquireProvider();
      unawaited(_refreshPostVote());
      return;
    }

    // If user signed out while viewing this screen, navigate back
    // The CommentsProviderCache has already disposed our provider
    _providerInvalidated = true;

    if (kDebugMode) {
      debugPrint('🚪 User signed out - cleaning up PostDetailScreen');
    }

    // Remove listener from provider (it's disposed but this is safe)
    try {
      _commentsProvider.removeListener(_onProviderChanged);
    } on Exception {
      // Provider already disposed - expected
    }

    // Navigate back to feed
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  /// Move to the cache's provider for the newly signed-in account and load
  /// its thread.
  ///
  /// The cache disposed the old provider and dropped this screen's pin when
  /// the DID changed, so the pin acquired here is the only one to release.
  void _reacquireProvider() {
    _commentsProvider.removeListener(_onProviderChanged);
    setState(() {
      _commentsProvider = _commentsCache!.acquireProvider(
        postUri: _post.post.uri,
        postCid: _post.post.cid,
      );
    });
    _commentsProvider.addListener(_onProviderChanged);

    // As on first mount: an optimistic post is not indexed yet.
    if (!widget.isOptimistic) {
      _commentsProvider.loadComments(refresh: true);
    }
  }

  /// Fetch the post under the newly signed-in session, show that read and
  /// apply its vote.
  ///
  /// The post this screen shows carries the previous session's viewer state
  /// (none, when it was loaded signed out), and the comments provider
  /// hydrates only comments. The action bar's vote always sends a create,
  /// which the server toggles off when the account already voted that way,
  /// so a tap against the previous session's state can delete the account's
  /// vote. Voting stays disabled from the DID change (this runs
  /// synchronously up to the fetch) until the vote for this account lands.
  ///
  /// The response is dropped if the screen is gone, signed out, or the DID
  /// changed again while the request was in flight. On a failed request
  /// voting stays disabled and Retry is offered.
  Future<void> _refreshPostVote() async {
    // As in [_reacquireProvider]: an optimistic post is not indexed yet.
    if (widget.isOptimistic) {
      return;
    }
    final generation = _accountChangeGeneration;
    final fetchPost = context.read<CovesApiService>().getPost;
    final hydrator = ViewerStateHydrator(
      authProvider: _authProvider!,
      voteProvider: context.read<VoteProvider>(),
    );
    setState(() => _postVoteHydration = _PostVoteHydration.loading);

    bool isSuperseded() =>
        !mounted ||
        _providerInvalidated ||
        generation != _accountChangeGeneration;

    try {
      final result = await fetchPost(_post.post.uri);
      if (isSuperseded()) {
        return;
      }
      if (result is PostGetSuccess) {
        // VoteProvider does not notify when it adopts a snapshot, so the
        // action bar picks the vote up from this rebuild.
        setState(() {
          hydrator.hydratePost(result.post);
          _replacePost(_post.copyWith(post: result.post));
          _postVoteHydration = _PostVoteHydration.current;
        });
        return;
      }
      if (kDebugMode) {
        debugPrint(
          '⚠️ Could not refresh the post vote after an account change: '
          '${result.runtimeType}',
        );
      }
    } on Exception catch (error) {
      if (kDebugMode) {
        debugPrint(
          '⚠️ Could not refresh the post vote after an account change: '
          '${error.runtimeType}',
        );
      }
      if (isSuperseded()) {
        return;
      }
    }
    _showPostVoteRefreshFailed();
  }

  /// Keep voting disabled and offer Retry, which fetches the post again.
  void _showPostVoteRefreshFailed() {
    setState(() => _postVoteHydration = _PostVoteHydration.failed);
    // Replaces a failure shown for an earlier account change, whose Retry
    // would no longer apply.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        appSnackBar(
          "Couldn't load your vote on this post.",
          kind: SnackBarKind.error,
          action: SnackBarAction(
            label: 'Retry',
            onPressed: _retryPostVoteRefresh,
          ),
        ),
      );
  }

  /// Retry the post's refetch, unless a sign-out or a later account change
  /// has superseded the one that failed, or the screen is gone. A snack bar
  /// outlives the screen that showed it.
  void _retryPostVoteRefresh() {
    if (!mounted ||
        _providerInvalidated ||
        _postVoteHydration != _PostVoteHydration.failed) {
      return;
    }
    unawaited(_refreshPostVote());
  }

  /// Initialize provider synchronously from cache
  ///
  /// Called from didChangeDependencies to ensure cached data is available
  /// for the first build. Creates ScrollController with initialScrollOffset
  /// set to cached position unless an explicit comment focus takes precedence.
  void _initializeProviderSync() {
    // Get or create provider from cache
    final cache = context.read<CommentsProviderCache>();
    _commentsCache = cache;
    _commentsProvider = cache.acquireProvider(
      postUri: _post.post.uri,
      postCid: _post.post.cid,
    );

    // Focus scans downward from the top, so cached scroll restoration must
    // not start below the requested comment.
    final hasCommentFocus = widget.focusCommentUri != null;
    final initialScrollOffset = hasCommentFocus
        ? 0.0
        : _commentsProvider.scrollPosition;
    _scrollController = ScrollController(
      initialScrollOffset: initialScrollOffset,
    );
    _scrollController.addListener(_onScroll);
    _paginationListener = PaginationScrollListener(
      controller: _scrollController,
      onLoadMore: _onLoadMore,
    )..attach();

    if (kDebugMode && initialScrollOffset > 0) {
      debugPrint(
        '📍 Created ScrollController with initial offset: '
        '$initialScrollOffset',
      );
    }

    // Rebuilds come from the Consumer in _buildContent; this listener only
    // retries a pending comment focus once a load settles.
    _commentsProvider.addListener(_onProviderChanged);

    // Setup auth listener
    _setupAuthListener();

    // Mark as initialized before triggering any loads
    // This ensures the first build shows content (not loading) when cached
    _isInitialized = true;

    // Skip loading for optimistic posts (just created, not yet indexed)
    if (widget.isOptimistic) {
      if (kDebugMode) {
        debugPrint('✨ Optimistic post - skipping initial comment load');
      }
      // Don't load comments - there won't be any yet
    } else if (_commentsProvider.comments.isNotEmpty) {
      // Already have cached data - it will render immediately
      if (kDebugMode) {
        debugPrint(
          '📦 Using cached comments (${_commentsProvider.comments.length})',
        );
      }

      // Background refresh if data is stale (won't cause flicker). A focused
      // comment deep link always refreshes so replies posted since the thread
      // was cached are not missed.
      final cachedCount = _commentsProvider.threadCount;
      if (_commentsProvider.isStale ||
          hasCommentFocus ||
          (cachedCount != null &&
              cachedCount != _post.post.stats.commentCount)) {
        if (kDebugMode) {
          debugPrint('🔄 Refreshing cached thread in background');
        }
        // Another mounted route can still be listening to this same thread
        // when sign-in returns to a focused comment. Finish building first.
        final cached = _commentsProvider;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && cached == _commentsProvider) {
            cached.loadComments(refresh: true);
          }
        });
      }
    } else {
      // No cached data - load fresh
      _commentsProvider.loadComments(refresh: true);
    }

    if (widget.focusCommentUri != null) {
      _focus = _CommentFocus.pending;
      // Cached data renders on the first frame with no provider change
      // event, so kick the focus attempt from here as well.
      if (_commentsProvider.comments.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _tryFocusComment());
      }
    }
  }

  @override
  void didUpdateWidget(PostDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // FeedViewPost has no value equality and parents (the cold-load loader,
    // router page rebuilds) rebuild it from a stale snapshot; adopting it
    // for the same post would revert a published replacement.
    if (widget.post.post.uri != _post.post.uri) {
      _replacePost(widget.post);
      _imageIndex = widget.initialImageIndex;
    }
  }

  // The header may be offscreen when the post changes. Never apply its
  // reveal choices to another revision, even at the same character offsets.
  void _replacePost(FeedViewPost next) {
    if (_post.post.uri != next.post.uri ||
        _post.post.cid != next.post.cid ||
        _post.post.isSensitive != next.post.isSensitive ||
        next.tombstone != null) {
      _revealed = false;
      _revealedSpoilers.clear();
    }
    _post = next;
  }

  void _onPostChanged(PostChange change) {
    switch (change) {
      case PostReplaced(:final post) when post.uri == _post.post.uri:
        setState(
          () => _replacePost(_post.copyWith(post: post).withTombstone(null)),
        );
        // A server view no longer draws from the composer's files; a copy
        // of the optimistic post (a moderation update) still does.
        if (!_drawsFromOwnedImageFiles(post)) {
          _deleteOwnedImageFiles();
        }
      case PostRemoved(:final uri) when uri == _post.post.uri:
        _focus = _CommentFocus.inactive;
        if (!_leavingAfterDelete) {
          widget.onPostRemoved?.call();
        }
      case PostWithheld(:final uri, :final tombstone)
          when uri == _post.post.uri:
        _focus = _CommentFocus.inactive;
        setState(() => _replacePost(_post.withTombstone(tombstone)));
      case PostReplaced() || PostRemoved() || PostWithheld():
        break;
    }
  }

  /// Whether [post]'s images include one of
  /// [PostDetailScreen.ownedImageFiles].
  bool _drawsFromOwnedImageFiles(PostView post) {
    final images = switch (post.embed) {
      ImagesPostEmbed(:final images) ||
      ImagesWithAttachmentPostEmbed(:final images) => images,
      _ => const <EmbedImage>[],
    };
    final ownedPaths = {for (final file in widget.ownedImageFiles) file.path};
    return images.any(
      (image) =>
          image.localFile != null && ownedPaths.contains(image.localFile!.path),
    );
  }

  /// Whether [PostDetailScreen.ownedImageFiles] have been deleted.
  bool _ownedImageFilesDeleted = false;

  void _deleteOwnedImageFiles() {
    if (_ownedImageFilesDeleted) {
      return;
    }
    _ownedImageFilesDeleted = true;
    widget.ownedImageFiles.forEach(deletePreparedImageFile);
  }

  @override
  void dispose() {
    _postChangeBroadcast.removePostChangeListener(_onPostChanged);
    _deleteOwnedImageFiles();
    // Remove auth listener via the stored reference — context.read here is
    // unsafe once the ancestor is deactivated (tree finalization) and throws
    // a FlutterError that `on Exception` cannot catch.
    _authProvider?.removeListener(_onAuthChanged);
    _authProvider = null;

    // Release provider pin in cache (prevents LRU eviction disposing an active
    // provider while this screen is in the navigation stack). After a
    // sign-out the cache has already cleared every pin, so this screen holds
    // none and a release would consume another owner's.
    if (_isInitialized && !_providerInvalidated) {
      try {
        _commentsCache?.releaseProvider(_post.post.uri);
      } on Exception catch (e) {
        // Cache may already be disposed - expected behavior
        if (kDebugMode) {
          debugPrint('dispose: cache release failed: $e');
        }
      }
    }

    // Remove provider listener if not already invalidated
    if (_isInitialized && !_providerInvalidated) {
      try {
        _commentsProvider.removeListener(_onProviderChanged);
      } on Exception catch (e) {
        // Provider may already be disposed - expected behavior
        if (kDebugMode) {
          debugPrint('dispose: provider listener removal failed: $e');
        }
      }
    }
    _paginationListener.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Retry a pending comment focus after the provider settles.
  ///
  /// No setState: the Consumer in [_buildContent] already rebuilds the
  /// comment list, and a screen-level rebuild would double the work.
  void _onProviderChanged() {
    if (mounted &&
        _focus == _CommentFocus.pending &&
        !_commentsProvider.isRefreshing) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryFocusComment());
    }
  }

  /// Scroll to and highlight [PostDetailScreen.focusCommentUri].
  ///
  /// Runs once after the first successful thread load. The comment list is
  /// a lazy sliver, so the target's key has no context until its top-level
  /// ancestor has been laid out: we page the viewport down until it appears,
  /// then `ensureVisible` it. Try expanding a missing branch before falling
  /// back to a focused thread.
  Future<void> _tryFocusComment() async {
    final targetUri = widget.focusCommentUri;
    if (targetUri == null ||
        _focus != _CommentFocus.pending ||
        !mounted ||
        _providerInvalidated) {
      return;
    }
    final provider = _commentsProvider;
    if (provider.isRefreshing || _isPostUnavailable(provider)) {
      return;
    }
    if (provider.comments.isEmpty && provider.error != null) {
      // Thread failed to load; nothing to focus. Retry re-triggers via
      // _onProviderChanged, so leave focus pending.
      return;
    }
    _focus = _CommentFocus.inProgress;
    // Captured before the awaits below so the failure toast never touches
    // BuildContext across an async gap.
    final messenger = ScaffoldMessenger.of(context);
    // A sign-out or account switch during an await disposes [provider], so
    // the attempt stops rather than call into it or act on its results.
    final generation = provider.treeGeneration;
    void retryAfterLayout() {
      _focus = _CommentFocus.pending;
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _tryFocusComment())
        ..ensureVisualUpdate();
    }

    bool stop() {
      if (!mounted ||
          _focus != _CommentFocus.inProgress ||
          _providerInvalidated ||
          !identical(provider, _commentsProvider) ||
          _isPostUnavailable(provider)) {
        return true;
      }
      if (provider.isRefreshing || generation != provider.treeGeneration) {
        retryAfterLayout();
        return true;
      }
      return false;
    }

    try {
      final wasLoaded = provider.loadedComment(targetUri) != null;
      if (wasLoaded) {
        if (provider.expandToComment(targetUri)) {
          // ensureVisible clamps to the current scroll extent. A collapsed
          // final branch has no room to scroll until its size transition ends.
          final duration = AppMotion.duration(context, AppMotion.expand);
          await WidgetsBinding.instance.endOfFrame;
          if (duration != Duration.zero && !stop()) {
            await Future<void>.delayed(duration);
            await WidgetsBinding.instance.endOfFrame;
          }
          if (stop()) {
            return;
          }
        }
        final displayed = await _scrollToFocusedComment(stop);
        if (stop() || displayed) {
          return;
        }
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
        if (stop()) {
          return;
        }
      }

      if (_remainingFocusRequests-- <= 0) {
        _showFocusFailed(messenger);
        return;
      }
      final subtree = await provider.loadMoreReplies(targetUri);
      if (stop()) {
        return;
      }
      if (subtree != null && provider.loadedComment(targetUri) == null) {
        await _expandFocusBranch(subtree, provider, stop);
        if (stop()) {
          return;
        }
      }
      if (!wasLoaded && provider.loadedComment(targetUri) != null) {
        retryAfterLayout();
        return;
      }
      if (subtree == null) {
        _showFocusFailed(messenger);
        return;
      }
      // A route pushed over this one while the subtree loaded stays on top.
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return;
      }
      _onContinueThread(subtree, const []);
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('⚠️ Could not focus comment: ${e.runtimeType}');
      }
      if (!stop()) {
        _showFocusFailed(messenger);
      }
    } finally {
      if (_focus == _CommentFocus.inProgress) {
        _focus = _CommentFocus.inactive;
      }
    }
  }

  /// The initial tree caps siblings, so even the target's parent can be
  /// missing. Follow parent references back to a loaded row, then use the
  /// same expansion as “Load more replies” down that path only.
  Future<void> _expandFocusBranch(
    ThreadViewComment target,
    CommentsProvider provider,
    bool Function() stop,
  ) async {
    final path = <String>{target.comment.uri};
    var parent = target.comment.parent?.uri;
    try {
      while (parent != null &&
          parent != provider.postUri &&
          provider.loadedComment(parent) == null) {
        if (!path.add(parent) || _remainingFocusRequests-- <= 0) {
          return;
        }
        final snapshot = await provider.fetchCommentSnapshot(parent);
        if (stop() || snapshot == null) {
          return;
        }
        parent = snapshot.comment.parent?.uri;
      }

      // If no ancestor is loaded, find the root on a later post page.
      // Stop on a failed or non-advancing page rather than retrying forever.
      var branch = parent;
      for (final child in path.toList().reversed) {
        final cursors = <String>{};
        if (branch == null || branch == provider.postUri) {
          while (provider.loadedComment(child) == null) {
            final cursor = provider.nextPageCursor;
            if (cursor == null ||
                !cursors.add(cursor) ||
                _remainingFocusRequests-- <= 0) {
              return;
            }
            await provider.loadMoreComments();
            if (stop() || provider.loadMoreError != null) {
              return;
            }
          }
        } else {
          while (provider.loadedComment(child) == null) {
            if (_remainingFocusRequests-- <= 0) {
              return;
            }
            final page = await provider.loadMoreReplies(branch);
            final cursor = page?.repliesCursor;
            if (stop() ||
                cursor == null ||
                cursor.isEmpty ||
                !cursors.add(cursor)) {
              break;
            }
          }
        }
        if (stop() || provider.loadedComment(child) == null) {
          return;
        }
        branch = child;
      }
    } on ApiException catch (error) {
      // The target itself loaded, so it can still open independently.
      if (kDebugMode) {
        debugPrint('Could not expand comment context: ${error.runtimeType}');
      }
    } on Exception catch (error, stackTrace) {
      unawaited(Sentry.captureException(error, stackTrace: stackTrace));
    }
  }

  Future<bool> _scrollToFocusedComment(bool Function() stop) async {
    // The viewer may have scrolled past the branch during the lookup.
    if (_focusedCommentKey.currentContext == null &&
        _scrollController.hasClients &&
        _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
      await WidgetsBinding.instance.endOfFrame;
    }
    // Lazy sliver: page down until the keyed card is built, then align it.
    var previousOffset = -1.0;
    while (!stop()) {
      final targetContext = _focusedCommentKey.currentContext;
      if (targetContext != null && targetContext.mounted) {
        // The context is re-read from the key on every iteration after the
        // frame await above, so it is never stale here.
        await Scrollable.ensureVisible(
          targetContext,
          alignment: 0.15,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
        return mounted && !_providerInvalidated;
      }
      if (!_scrollController.hasClients) {
        return false;
      }
      final position = _scrollController.position;
      if (position.pixels <= previousOffset ||
          position.pixels >= position.maxScrollExtent) {
        // The list stopped advancing or the target disappeared mid-scan.
        return false;
      }
      previousOffset = position.pixels;
      _scrollController.jumpTo(
        (position.pixels + position.viewportDimension).clamp(
          0.0,
          position.maxScrollExtent,
        ),
      );
      await WidgetsBinding.instance.endOfFrame;
    }
    return false;
  }

  void _showFocusFailed(ScaffoldMessengerState messenger) {
    messenger.showSnackBar(
      appSnackBar(
        "Couldn't find that comment. It may have been deleted.",
        kind: SnackBarKind.error,
      ),
    );
  }

  /// Handle sort changes from dropdown
  Future<void> _onSortChanged(String newSort) async {
    final success = await _commentsProvider.setSortOption(newSort);

    // Show error snackbar if sort change failed. A post that is gone shows
    // its unavailable state instead: retrying the sort cannot help.
    if (!success && mounted && !_isPostUnavailable(_commentsProvider)) {
      ScaffoldMessenger.of(context).showSnackBar(
        appSnackBar(
          'Failed to change sort order. Please try again.',
          kind: SnackBarKind.error,
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () {
              _onSortChanged(newSort);
            },
          ),
        ),
      );
    }
  }

  /// Save scroll position to provider on every scroll event
  void _onScroll() {
    // Don't interact with disposed provider
    if (_providerInvalidated) {
      return;
    }

    if (_scrollController.hasClients) {
      _commentsProvider.scrollPosition = _scrollController.position.pixels;
    }
  }

  /// Load more comments when near bottom (fired by [_paginationListener])
  void _onLoadMore() {
    // Don't interact with disposed provider
    if (_providerInvalidated) {
      return;
    }

    _commentsProvider.loadMoreComments();
  }

  /// Whether the server reported the post gone (getComments RootNotFound).
  ///
  /// RootNotFound also covers a post the AppView has not indexed yet, so a
  /// post this client just created ([PostDetailScreen.isOptimistic]) treats
  /// it as an ordinary load error instead.
  bool _isPostUnavailable(CommentsProvider provider) =>
      !widget.isOptimistic &&
      provider.errorCode == CommentsProvider.rootNotFoundErrorCode;

  /// Handle pull-to-refresh
  Future<void> _onRefresh() async {
    // Don't interact with disposed provider
    if (_providerInvalidated) {
      return;
    }

    await _commentsProvider.refreshComments();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    // Show loading until provider is initialized
    if (!_isInitialized) {
      return Scaffold(
        backgroundColor: palette.canvas,
        body: const FullScreenLoading(),
      );
    }

    // If provider was invalidated (sign-out), show loading while navigating
    // away
    if (_providerInvalidated) {
      return Scaffold(
        backgroundColor: palette.canvas,
        body: const FullScreenLoading(),
      );
    }

    final tombstone = _post.tombstone;
    if (tombstone != null) {
      return NotFoundError(
        title: 'Post Removed',
        message: RemovalCopy.forTombstone(tombstone),
        onBackPressed: _goBack,
      );
    }

    // Provide the cached CommentsProvider to descendant widgets
    return ChangeNotifierProvider.value(
      value: _commentsProvider,
      child: Scaffold(
        backgroundColor: palette.canvas,
        body: _buildContent(),
        // Commenting on or voting for a post that is gone can never succeed.
        bottomNavigationBar: Selector<CommentsProvider, bool>(
          selector: (_, provider) => _isPostUnavailable(provider),
          builder: (context, postUnavailable, actionBar) =>
              postUnavailable ? const SizedBox.shrink() : actionBar!,
          child: _buildActionBar(),
        ),
      ),
    );
  }

  /// Build community title with avatar, name on top and instance below.
  ///
  /// Tapping the title navigates to the community's feed.
  Widget _buildCommunityTitle() {
    final community = _post.post.community;

    final displayHandle = CommunityHandleUtils.resolveDisplayHandle(
      name: community.name,
      origin: community.origin,
      handle: community.handle,
    );

    return TappableCommunity(
      communityDid: community.did,
      borderRadius: 8,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      // The avatar is only 28pt tall, so without a floor the tap target
      // lands short of the 48pt minimum. 48 still clears kToolbarHeight
      // (56), so the app bar is unaffected.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Community avatar
            CommunityAvatar(
              name: community.name,
              avatarUrl: community.avatar,
              size: 28,
            ),
            const SizedBox(width: 10),
            // Text column
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Community name with ! prefix
                  Text(
                    '!${community.name}',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: context.palette.community,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  // Instance below - smaller (omitted when unresolvable)
                  if (displayHandle != null)
                    Text(
                      displayHandle.instance,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        color: context.palette.textMeta,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The post's link on the web client, shared from here. Null
  /// when the post's at-URI yields no canonical URL.
  String? get _postWebUrl => _post.post.webUrl(WebLinkBuilder.current());

  Future<void> _handleVote(
    VoteProvider voteProvider, {
    required String direction,
  }) async {
    final authProvider = context.read<AuthProvider>();
    if (!authProvider.isAuthenticated) {
      await promptSignIn(
        context,
        message: 'You need to sign in to vote on posts.',
      );
      return;
    }

    // The action bar's old tap handler stays installed until the frame
    // after an account change, so check hydration here too.
    if (!mounted ||
        _providerInvalidated ||
        _postVoteHydration != _PostVoteHydration.current) {
      return;
    }

    final messenger = ScaffoldMessenger.of(context);

    // Do not delay VoteProvider's per-subject lock on non-essential haptics.
    HapticFeedback.lightImpact().ignore();

    try {
      await voteProvider.toggleVote(
        postUri: _post.post.uri,
        postCid: _post.post.cid,
        direction: direction,
      );
    } on Exception catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          appSnackBar(ErrorMessage.vote(e), kind: SnackBarKind.error),
        );
      }
    }
  }

  int _commentCount(CommentsProvider provider) =>
      PostDetailScreen.displayedCommentCount(
        serverCount: provider.commentCount(_post.post.stats.commentCount),
        isLoading: provider.isLoading,
        hasError: provider.error != null,
        hasComments: provider.comments.isNotEmpty,
        hasMore: provider.hasMore,
      );

  /// Build bottom action bar with voting and comment actions
  Widget _buildActionBar() {
    return Consumer<VoteProvider>(
      builder: (context, voteProvider, child) {
        final commentCount = context.select<CommentsProvider, int>(
          _commentCount,
        );
        final isVoted = voteProvider.isLiked(_post.post.uri);
        final isVotePending = voteProvider.isPending(_post.post.uri);
        final adjustedScore = voteProvider.getAdjustedScore(
          _post.post.uri,
          _post.post.stats.score,
        );

        // Create a modified post with adjusted score for display
        final displayPost = _post.copyWith(
          post: _post.post.copyWith(
            stats: _post.post.stats.copyWith(
              score: adjustedScore,
              commentCount: commentCount,
            ),
          ),
        );

        return PostActionBar(
          post: displayPost,
          isVoted: isVoted,
          isVotePending: isVotePending,
          votingEnabled: _postVoteHydration == _PostVoteHydration.current,
          onCommentInputTap: _openCommentComposer,
          onCommentCountTap: _scrollToComments,
          onVoteTap: () => _handleVote(voteProvider, direction: 'up'),
        );
      },
    );
  }

  /// Scroll to the comments section
  void _scrollToComments() {
    final context = _commentsHeaderKey.currentContext;
    if (context != null) {
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  /// Open the reply screen for composing a comment
  void _openCommentComposer() {
    // Check authentication
    final authProvider = context.read<AuthProvider>();
    if (!authProvider.isAuthenticated) {
      unawaited(
        promptSignIn(context, message: 'You need to sign in to comment.'),
      );
      return;
    }

    // Navigate to reply screen with full post context. A send outlives the
    // composer and can outlive this screen, so its messenger is taken now.
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ReplyScreen(
          post: _post,
          onSubmit: (content, facets, embed, {required isNsfw}) =>
              _handleCommentSubmit(
                messenger,
                content,
                facets,
                embed,
                isNsfw: isNsfw,
              ),
          commentsProvider: _commentsProvider,
        ),
      ),
    );
  }

  /// Handle comment submission (reply to post)
  Future<void> _handleCommentSubmit(
    ScaffoldMessengerState messenger,
    String content,
    List<RichTextFacet> facets,
    ImagesEmbedInput? embed, {
    required bool isNsfw,
  }) async {
    try {
      await _commentsProvider.createComment(
        content: content,
        contentFacets: facets,
        embed: embed,
        isNsfw: isNsfw,
      );

      if (mounted) {
        messenger.showSnackBar(
          appSnackBar('Comment posted', kind: SnackBarKind.success),
        );
      }
    } on Exception catch (e) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          appSnackBar(ErrorMessage.comment(e), kind: SnackBarKind.error),
        );
      }
      rethrow; // Let ReplyScreen know submission failed
    }
  }

  /// Handle reply to a comment (nested reply)
  Future<void> _handleCommentReply(
    ScaffoldMessengerState messenger,
    String content,
    List<RichTextFacet> facets,
    ImagesEmbedInput? embed,
    ThreadViewComment parentComment, {
    required bool isNsfw,
  }) async {
    try {
      await _commentsProvider.createComment(
        content: content,
        contentFacets: facets,
        parentComment: parentComment,
        embed: embed,
        isNsfw: isNsfw,
      );

      if (mounted) {
        messenger.showSnackBar(
          appSnackBar('Reply posted', kind: SnackBarKind.success),
        );
      }
    } on Exception catch (e) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          appSnackBar(ErrorMessage.comment(e), kind: SnackBarKind.error),
        );
      }
      rethrow; // Let ReplyScreen know submission failed
    }
  }

  /// Leave the unavailable state: pop when there is a route to return to,
  /// otherwise (a deep link opened the post directly) go to the feed, as
  /// PostDetailLoader does.
  void _goBack() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/feed');
    }
  }

  /// Leaves detail once the viewer's delete of the shown post has been
  /// accepted by the server, as [_goBack] does, when detail is the current
  /// route. When the viewer opened another route over detail while the
  /// delete was pending, detail stays where it is, and the removal broadcast
  /// reloads it so the viewer finds it as "Post Not Found" on coming back.
  void _leaveAfterDelete() {
    if (!mounted) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return;
    }
    _leavingAfterDelete = true;
    _goBack();
  }

  /// Open reply screen for replying to a comment below [ancestors], root
  /// first
  void _openReplyToComment(
    ThreadViewComment comment,
    List<ThreadViewComment> ancestors,
  ) {
    // Check authentication
    final authProvider = context.read<AuthProvider>();
    if (!authProvider.isAuthenticated) {
      unawaited(
        promptSignIn(context, message: 'You need to sign in to reply.'),
      );
      return;
    }

    // Navigate to reply screen with comment context
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ReplyScreen(
          comment: comment,
          community: _post.post.community,
          ancestors: ancestors,
          onSubmit: (content, facets, embed, {required isNsfw}) =>
              _handleCommentReply(
                messenger,
                content,
                facets,
                embed,
                comment,
                isNsfw: isNsfw,
              ),
          commentsProvider: _commentsProvider,
        ),
      ),
    );
  }

  /// Open the edit screen for the viewer's own [comment]
  void _openEditComment(CommentView comment) {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ReplyScreen(
          editing: comment,
          onSubmit: (content, facets, _, {required isNsfw}) =>
              _handleCommentEdit(
                messenger,
                content,
                facets,
                comment,
                isNsfw: isNsfw,
              ),
          commentsProvider: _commentsProvider,
        ),
      ),
    );
  }

  /// Save an edit; the provider patches the comment in the loaded tree
  Future<void> _handleCommentEdit(
    ScaffoldMessengerState messenger,
    String content,
    List<RichTextFacet> facets,
    CommentView comment, {
    required bool isNsfw,
  }) async {
    try {
      await _commentsProvider.updateComment(
        comment: comment,
        content: content,
        facets: facets,
        isNsfw: isNsfw,
      );
    } on Exception catch (e) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          appSnackBar(ErrorMessage.updateComment(e), kind: SnackBarKind.error),
        );
      }
      rethrow; // Let ReplyScreen know submission failed
    }
  }

  /// Navigate to focused thread screen for deep threads
  void _onContinueThread(
    ThreadViewComment thread,
    List<ThreadViewComment> ancestors,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => FocusedThreadScreen(
          thread: thread,
          ancestors: ancestors,
          commentsProvider: _commentsProvider,
          parentPost: _post.post,
        ),
      ),
    );
  }

  /// Load hidden replies for a comment (per-parent cap / depth cutoff)
  ///
  /// On a just-created post reported gone (see [_isPostUnavailable]) the
  /// provider requests nothing, so every tap says so and offers a Retry that
  /// reloads the thread, the only request that can clear that state.
  Future<void> _onLoadMoreReplies(ThreadViewComment thread) async {
    final messenger = ScaffoldMessenger.of(context);
    if (_isOptimisticPostGone(_commentsProvider)) {
      _showLoadRepliesFailed(messenger, null);
      return;
    }
    try {
      await _commentsProvider.loadMoreReplies(thread.comment.uri);
    } on Exception catch (e) {
      // A post that is gone shows its unavailable state instead.
      if (!_isPostUnavailable(_commentsProvider)) {
        _showLoadRepliesFailed(messenger, e);
      }
    }
  }

  bool _isOptimisticPostGone(CommentsProvider provider) =>
      widget.isOptimistic &&
      provider.errorCode == CommentsProvider.rootNotFoundErrorCode;

  /// A just-created post reported gone keeps [_loadRepliesFailedMessage],
  /// matching the footer; any other failure is mapped from [error].
  void _showLoadRepliesFailed(
    ScaffoldMessengerState messenger,
    Exception? error,
  ) {
    if (!mounted) {
      return;
    }
    final commentsProvider = _commentsProvider;
    messenger.showSnackBar(
      appSnackBar(
        error == null || _isOptimisticPostGone(commentsProvider)
            ? _loadRepliesFailedMessage
            : ErrorMessage.loadReplies(error),
        kind: SnackBarKind.error,
        action: _isOptimisticPostGone(commentsProvider)
            ? SnackBarAction(
                label: 'Retry',
                onPressed: commentsProvider.refreshComments,
              )
            : null,
      ),
    );
  }

  static const _loadRepliesFailedMessage =
      'Failed to load replies. Please try again.';

  /// Build main content area
  Widget _buildContent() {
    // Use Consumer to rebuild when comments provider changes
    return Consumer<CommentsProvider>(
      builder: (context, commentsProvider, child) {
        final isLoading = commentsProvider.isLoading;
        final error = commentsProvider.error;
        final comments = commentsProvider.comments;
        final isLoadingMore = commentsProvider.isLoadingMore;
        final loadMoreError = commentsProvider.loadMoreError;
        // Only a just-created post gets here with the post reported gone
        // (see [_isPostUnavailable]): votes cannot land, and the next page
        // cannot be fetched, so Retry reloads the thread from the top.
        final postGone =
            commentsProvider.errorCode ==
            CommentsProvider.rootNotFoundErrorCode;

        // The post is gone: replace the post and any loaded thread, whose
        // content the server no longer serves. Stays up while Check again
        // is in flight, and clears once a refresh succeeds.
        if (_isPostUnavailable(commentsProvider)) {
          // The action bar is hidden and there is no app bar here, so the
          // state carries its own way back.
          return SafeArea(
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: BackButton(onPressed: _goBack),
                ),
                Expanded(
                  // RootNotFound also means not indexed yet or not visible
                  // to this viewer, so the state can be checked again.
                  child: FullScreenError(
                    title: postUnavailableTitle,
                    message: postUnavailableMessage,
                    onRetry: null,
                    secondaryActionLabel: 'Check again',
                    onSecondaryAction: _onRefresh,
                  ),
                ),
              ],
            ),
          );
        }

        // The post is already known, so the first comments load and its
        // failure show in the footer below the post, never in place of it.
        final isInitialLoading = isLoading && comments.isEmpty;
        // Until the first load resolves (pending, or failed with nothing
        // loaded), the header has no count and no empty state to show.
        final threadUnresolved =
            isInitialLoading || (error != null && comments.isEmpty);
        final count = _commentCount(commentsProvider);
        // A zero with placeholders or further pages is not an empty thread.
        final headerCommentCount =
            threadUnresolved ||
                (count == 0 &&
                    (comments.isNotEmpty || commentsProvider.hasMore))
            ? null
            : count;

        final palette = context.palette;

        // Content with RefreshIndicator and floating SliverAppBar
        // Wrapped in Stack to add solid status bar background overlay
        return Stack(
          children: [
            RefreshIndicator(
              onRefresh: _onRefresh,
              color: palette.accent,
              child: CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  // Pinned app bar that stays visible when scrolling
                  SliverAppBar(
                    backgroundColor: palette.canvas,
                    surfaceTintColor: Colors.transparent,
                    foregroundColor: palette.textPrimary,
                    // A deep-linked post is the sole route, so there is no
                    // implied back control; give it one that goes to the feed.
                    leading: (ModalRoute.canPopOf(context) ?? false)
                        ? null
                        : BackButton(onPressed: _goBack),
                    title: _buildCommunityTitle(),
                    centerTitle: false,
                    elevation: 0,
                    pinned: true,
                    actions: [
                      // Share + horizontal ellipsis spaced 14px apart
                      // (7px + 7px) to mirror the feed card action spacing
                      // while keeping full 48x48 tap targets.
                      ShareButton(
                        url: _postWebUrl,
                        color: palette.textPrimary,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 7),
                      ),
                      PostOptionsMenu(
                        post: _post,
                        concealed: _post.post.isSensitive && !_revealed,
                        revealedSpoilers: _revealedSpoilers,
                        sessionStamp: widget.sessionStamp,
                        onDeleted: _leaveAfterDelete,
                        anchorBuilder: (context, controller) => Tooltip(
                          message: 'More options',
                          child: Semantics(
                            button: true,
                            label: 'More options',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(24),
                              onTap: () {
                                if (controller.isOpen) {
                                  controller.close();
                                } else {
                                  controller.open();
                                }
                              },
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: 1,
                                  heightFactor: 1,
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 7),
                                    child: Icon(
                                      Icons.more_horiz,
                                      size: 18,
                                      color: palette.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Post + comments + loading indicator
                  SliverSafeArea(
                    top: false,
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          // Post card (index 0)
                          if (index == 0) {
                            return ResponsiveUtils.wrapForTablet(
                              context,
                              Column(
                                children: [
                                  // Reuse PostCard (hide comment button in
                                  // detail view)
                                  // Use ValueListenableBuilder to only rebuild
                                  // when time changes
                                  _PostHeader(
                                    post: _post,
                                    revealed: _revealed,
                                    revealedSpoilers: _revealedSpoilers,
                                    onRevealChanged: (value) => setState(() {
                                      _revealed = value;
                                      _revealedSpoilers.clear();
                                    }),
                                    initialImageIndex: _imageIndex,
                                    onImagePageChanged: (index) =>
                                        _imageIndex = index,
                                    currentTimeNotifier:
                                        commentsProvider.currentTimeNotifier,
                                  ),

                                  // Visual divider before comments section
                                  Container(
                                    margin: const EdgeInsets.only(top: 12),
                                    height: 0.5,
                                    color: palette.hairline,
                                  ),

                                  // Comments header with sort dropdown.
                                  // The server-side commentCount includes
                                  // comments the viewer never sees (deleted,
                                  // blocked, filtered). When the thread
                                  // loaded successfully but nothing is
                                  // renderable, show the empty state instead
                                  // of a count over an empty list.
                                  CommentsHeader(
                                    key: _commentsHeaderKey,
                                    commentCount: headerCommentCount,
                                    currentSort: commentsProvider.sort,
                                    onSortChanged: _onSortChanged,
                                  ),
                                ],
                              ),
                            );
                          }

                          // Loading indicator or error at the end
                          if (index == comments.length + 1) {
                            if (isLoadingMore || isInitialLoading) {
                              return ResponsiveUtils.wrapForTablet(
                                context,
                                const InlineLoading(),
                              );
                            }
                            // A load-more error wins over a refresh error,
                            // as in PaginatedSliverList.
                            if (loadMoreError != null) {
                              return ResponsiveUtils.wrapForTablet(
                                context,
                                InlineError(
                                  message: loadMoreError,
                                  onRetry: postGone
                                      ? commentsProvider.refreshComments
                                      : commentsProvider.retryLoadMore,
                                ),
                              );
                            }
                            if (error != null) {
                              return ResponsiveUtils.wrapForTablet(
                                context,
                                InlineError(
                                  message: error,
                                  onRetry: commentsProvider.refreshComments,
                                ),
                              );
                            }
                            // A subtree load reported the post gone, which
                            // sets no error: keep a way to reload the thread.
                            if (postGone) {
                              return ResponsiveUtils.wrapForTablet(
                                context,
                                InlineError(
                                  message: _loadRepliesFailedMessage,
                                  onRetry: commentsProvider.refreshComments,
                                ),
                              );
                            }
                          }

                          // Comment item - use existing CommentThread widget
                          final comment = comments[index - 1];
                          return ResponsiveUtils.wrapForTablet(
                            context,
                            _CommentItem(
                              comment: comment,
                              currentTimeNotifier:
                                  commentsProvider.currentTimeNotifier,
                              onCommentTap: _openReplyToComment,
                              collapsedComments:
                                  commentsProvider.collapsedComments,
                              onCollapseToggle:
                                  commentsProvider.toggleCollapsed,
                              onContinueThread: _onContinueThread,
                              onLoadMoreReplies: _onLoadMoreReplies,
                              loadingMoreReplies:
                                  commentsProvider.loadingMoreReplies,
                              onDelete: (uri) => commentsProvider.deleteComment(
                                commentUri: uri,
                              ),
                              onEdit: _openEditComment,
                              focusedCommentUri: widget.focusCommentUri,
                              focusedCommentKey: _focusedCommentKey,
                              parentPost: _post.post,
                              sessionStamp: commentsProvider.sessionStamp,
                              reloadAfterModeration: () async {
                                await commentsProvider.loadComments(
                                  refresh: true,
                                  quiet: true,
                                );
                                return commentsProvider.error == null;
                              },
                              votingEnabled: !postGone,
                            ),
                          );
                        },
                        childCount:
                            1 +
                            comments.length +
                            (isLoadingMore ||
                                    isInitialLoading ||
                                    loadMoreError != null ||
                                    error != null ||
                                    postGone
                                ? 1
                                : 0),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Prevents content showing through transparent status bar
            const StatusBarOverlay(),
          ],
        );
      },
    );
  }
}

/// Post header widget that only rebuilds when time changes
///
/// Extracted to prevent unnecessary rebuilds when comment list changes.
/// Uses ValueListenableBuilder to listen only to time updates.
class _PostHeader extends StatelessWidget {
  const _PostHeader({
    required this.post,
    required this.revealed,
    required this.revealedSpoilers,
    required this.onRevealChanged,
    required this.initialImageIndex,
    required this.onImagePageChanged,
    required this.currentTimeNotifier,
  });

  final FeedViewPost post;
  final bool revealed;
  final Set<String> revealedSpoilers;
  final ValueChanged<bool> onRevealChanged;
  final int initialImageIndex;
  final ValueChanged<int> onImagePageChanged;
  final ValueNotifier<DateTime?> currentTimeNotifier;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DateTime?>(
      valueListenable: currentTimeNotifier,
      builder: (context, currentTime, child) {
        return DetailedPostView(
          post: post,
          revealed: revealed,
          revealedSpoilers: revealedSpoilers,
          onRevealChanged: onRevealChanged,
          currentTime: currentTime,
          initialImageIndex: initialImageIndex,
          onImagePageChanged: onImagePageChanged,
        );
      },
    );
  }
}

/// Comment item wrapper that only rebuilds when time changes
///
/// Uses ValueListenableBuilder to prevent rebuilds when unrelated
/// provider state changes (like loading state or error state).
class _CommentItem extends StatelessWidget {
  const _CommentItem({
    required this.comment,
    required this.currentTimeNotifier,
    required this.sessionStamp,
    this.onCommentTap,
    this.collapsedComments = const {},
    this.onCollapseToggle,
    this.onContinueThread,
    this.onLoadMoreReplies,
    this.loadingMoreReplies = const {},
    this.onDelete,
    this.onEdit,
    this.focusedCommentUri,
    this.focusedCommentKey,
    this.parentPost,
    this.reloadAfterModeration,
    this.votingEnabled = true,
  });

  final ThreadViewComment comment;

  /// See [CommentThread.votingEnabled].
  final bool votingEnabled;

  /// The session key the thread was loaded under.
  final Object? sessionStamp;

  /// Reloads the thread quietly after a moderation action finds a comment
  /// changed or gone, completing with whether the reload landed.
  final Future<bool> Function()? reloadAfterModeration;

  /// The post these comments belong to. Supplies what a comment permalink
  /// needs.
  final PostView? parentPost;
  final ValueNotifier<DateTime?> currentTimeNotifier;
  final void Function(ThreadViewComment, List<ThreadViewComment>)? onCommentTap;
  final Set<String> collapsedComments;
  final void Function(String uri)? onCollapseToggle;
  final void Function(ThreadViewComment, List<ThreadViewComment>)?
  onContinueThread;
  final void Function(ThreadViewComment)? onLoadMoreReplies;
  final Set<String> loadingMoreReplies;
  final Future<void> Function(String commentUri)? onDelete;
  final void Function(CommentView comment)? onEdit;
  final String? focusedCommentUri;
  final Key? focusedCommentKey;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DateTime?>(
      valueListenable: currentTimeNotifier,
      builder: (context, currentTime, child) {
        return CommentThread(
          thread: comment,
          currentTime: currentTime,
          maxDepth: _commentThreadMaxDepth,
          onCommentTap: onCommentTap,
          collapsedComments: collapsedComments,
          onCollapseToggle: onCollapseToggle,
          onContinueThread: onContinueThread,
          onLoadMoreReplies: onLoadMoreReplies,
          loadingMoreReplies: loadingMoreReplies,
          onDelete: onDelete,
          onEdit: onEdit,
          focusedCommentUri: focusedCommentUri,
          focusedCommentKey: focusedCommentKey,
          parentPost: parentPost,
          sessionStamp: sessionStamp,
          reloadAfterModeration: reloadAfterModeration,
          votingEnabled: votingEnabled,
        );
      },
    );
  }
}
