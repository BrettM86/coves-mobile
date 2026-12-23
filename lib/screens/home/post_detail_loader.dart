import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../models/community_moderation.dart';
import '../../models/moderation.dart';
import '../../models/post.dart';
import '../../models/post_get_result.dart';
import '../../providers/auth_provider.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../providers/vote_provider.dart';
import '../../services/admin_tools_gate.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_record_catch_up.dart';
import '../../services/coves_api_service.dart';
import '../../services/post_change_broadcast.dart';
import '../../services/viewer_state_hydrator.dart';
import '../../theme/coves_palette.dart';
import '../../utils/community_handle_utils.dart';
import '../../utils/error_messages.dart';
import '../../utils/post_detail_route.dart';
import '../../utils/removal_copy.dart';
import '../../widgets/loading_error_states.dart';
import '../../widgets/moderation/post_restore.dart';
import 'post_detail_screen.dart';

/// Function that fetches a post by AT-URI.
///
/// Injectable for testing; defaults to [CovesApiService.getPost].
typedef PostFetcher = Future<PostGetResult> Function(String uri);

/// A post named by its author (handle or DID) and record key, as a post
/// link carries it.
typedef PostLink = ({String owner, String rkey});

/// A comment key, with an author only on canonical permalinks.
typedef CommentLink = ({String? commenter, String commentRkey});

/// Post Detail Loader
///
/// Cold-loads a post by AT-URI and renders [PostDetailScreen] once fetched.
/// Used when the `/post/:postUri` route is entered without a [FeedViewPost]
/// in route extras (e.g., OS state restoration or deep links). With
/// [loadedPost] (in-app navigation) that post is shown without a fetch.
///
/// A post withheld through [PostChangeBroadcast] shows as its tombstone,
/// and a replacement brings the live post back. When the shown post is
/// otherwise removed, the loader fetches it again and shows whatever the
/// server now returns.
///
/// States:
/// - Loading: full-screen spinner with a back button
/// - Success: renders [PostDetailScreen]
/// - Not found / blocked: user-friendly error with navigation back
/// - Removed by moderation: a tombstone that offers "Restore post" when the
///   server grants an admin or community restore to the session that
///   requested the post; a viewer granted both picks who to act as
/// - Fetch failure: error state with retry
/// - Link author not found ([PostDetailLoader.byOwner] only)
class PostDetailLoader extends StatefulWidget {
  const PostDetailLoader({
    required String this.postUri,
    this.fetchPost,
    this.focusCommentUri,
    this.loadedPost,
    super.key,
  }) : postLink = null,
       commentLink = null;

  /// Opens a post link: resolves the link's owner when it is a handle, then
  /// asks for the `postv2` and the legacy `post` at-URI in one request and
  /// shows whichever exists. With [commentLink] the post opens focused on
  /// that comment, or without focus when its author can't be found.
  const PostDetailLoader.byOwner({
    required PostLink this.postLink,
    this.commentLink,
    super.key,
  }) : postUri = null,
       fetchPost = null,
       focusCommentUri = null,
       loadedPost = null;

  /// The post a link names, when the loader was opened by owner.
  final PostLink? postLink;

  /// The comment a link focuses, when the loader was opened by owner.
  final CommentLink? commentLink;

  /// The post the opening surface already loaded, with the session it was
  /// loaded under; shown without a fetch.
  final PostDetailRouteExtra? loadedPost;

  /// Decoded AT-URI of the post to load (must start with `at://`); null
  /// when opened by owner.
  final String? postUri;

  /// Optional AT-URI of a comment to scroll to and highlight once loaded.
  final String? focusCommentUri;

  /// Optional fetcher override for testing.
  ///
  /// When null, a [CovesApiService] wired to [AuthProvider] is used.
  /// Anonymous access is fine - the endpoint is public.
  final PostFetcher? fetchPost;

  @override
  State<PostDetailLoader> createState() => _PostDetailLoaderState();
}

class _PostDetailLoaderState extends State<PostDetailLoader> {
  /// Result of the fetch, null while loading or on error
  PostGetResult? _result;

  /// Error from the last fetch attempt, null while loading or on success
  Object? _error;

  /// [PostDetailLoader.loadedPost]'s post while it is shown in place of a
  /// fetched [_result].
  FeedViewPost? _handedOverPost;

  /// Session key when the request behind [_result] started; admin tools on
  /// the result are offered only while this session stays signed in.
  Object? _loadedUnderSessionKey;

  /// The gallery page [_handedOverPost] was showing where it was opened.
  int _handedOverImageIndex = 0;

  /// Monotonic id so a stale in-flight fetch can't overwrite a newer one
  int _requestId = 0;

  /// Null in a tree without one (a standalone cold load), where no other
  /// surface can change the post.
  PostChangeBroadcast? _postChangeBroadcast;

  /// The at-URI a by-owner load found, null until then.
  String? _linkedPostUri;

  /// The comment a by-owner load focuses, once its author is resolved.
  String? _linkedCommentUri;

  /// A by-owner load could not find the link's post author.
  bool _authorNotFound = false;

  /// The post's at-URI; null while a by-owner load has not found it.
  String? get _postUri => widget.postUri ?? _linkedPostUri;

  @override
  void initState() {
    super.initState();
    _postChangeBroadcast = context.read<PostChangeBroadcast?>()
      ?..addPostChangeListener(_onPostChanged);
    _showLoadedPostOrLoad();
  }

  @override
  void dispose() {
    _postChangeBroadcast?.removePostChangeListener(_onPostChanged);
    super.dispose();
  }

  /// A removal elsewhere shows this post's tombstone here without a
  /// re-read; a replacement while the tombstone shows brings the live post
  /// back.
  void _onPostChanged(PostChange change) {
    if (!mounted) {
      return;
    }
    switch (change) {
      case PostWithheld(:final uri, :final tombstone) when uri == _postUri:
        setState(() {
          // An in-flight fetch must not overwrite the broadcast read.
          _requestId++;
          _result = tombstone;
          _error = null;
          _handedOverPost = null;
          // Senders publish only reads made under the current session.
          _loadedUnderSessionKey = context
              .read<ViewerAuthorityProvider>()
              .sessionKey;
        });
      case PostReplaced(:final post)
          when post.uri == _postUri &&
              _handedOverPost == null &&
              _result is PostTombstone:
        setState(() {
          _requestId++;
          _result = PostGetSuccess(post);
          _loadedUnderSessionKey = context
              .read<ViewerAuthorityProvider>()
              .sessionKey;
        });
      case PostRemoved() || PostReplaced() || PostWithheld():
        break;
    }
  }

  @override
  void didUpdateWidget(PostDetailLoader oldWidget) {
    super.didUpdateWidget(oldWidget);

    // The router can reuse this State for a different /post/:postUri -
    // re-validate and refetch. Direct field mutation is safe here: the
    // framework always rebuilds this State after didUpdateWidget returns.
    if (oldWidget.postUri != widget.postUri ||
        oldWidget.postLink != widget.postLink ||
        oldWidget.commentLink != widget.commentLink) {
      _showLoadedPostOrLoad();
    }
  }

  /// Shows [PostDetailLoader.loadedPost] when it is this URI's post, else
  /// starts a load. Same rebuild contract as [_startLoad].
  void _showLoadedPostOrLoad() {
    final loadedPost = widget.loadedPost;
    if (loadedPost == null || loadedPost.post.post.uri != widget.postUri) {
      _startLoad();
      return;
    }
    _requestId++;
    _result = null;
    _error = null;
    _handedOverPost = loadedPost.post;
    _loadedUnderSessionKey = loadedPost.sessionStamp;
    _handedOverImageIndex = loadedPost.initialImageIndex;
  }

  /// The load [_startLoad] last started; completes with false only when
  /// the fetch failed.
  Future<bool> _load = Future.value(true);

  /// The shown post was removed: fetch it again so the server's answer,
  /// such as not found, replaces it.
  void _reloadAfterRemoval() {
    if (mounted) {
      setState(() => _startLoad(rereadLinkedPost: true));
    }
  }

  /// Resets state, invalidates in-flight fetches, and starts a new load.
  /// With [catchUpCommunityRecord] the load re-reads, on the
  /// [communityRecordCatchUpDelays], a post its community still removes.
  /// [onRead] gets the answer even when this State is gone by then. With
  /// [rereadLinkedPost] a by-owner route reads the post its last load found
  /// instead of resolving the link again.
  ///
  /// Callers must ensure a rebuild is already scheduled (initState,
  /// didUpdateWidget) or wrap the call in setState (retry).
  void _startLoad({
    bool catchUpCommunityRecord = false,
    ValueSetter<PostGetResult>? onRead,
    bool rereadLinkedPost = false,
  }) {
    _requestId++;
    _result = null;
    _error = null;
    _handedOverPost = null;
    _authorNotFound = false;

    final postLink = widget.postLink;
    final linkedPostUri = rereadLinkedPost ? _linkedPostUri : null;
    if (linkedPostUri == null) {
      _linkedPostUri = null;
      _linkedCommentUri = null;
    }
    if (postLink != null && linkedPostUri == null) {
      _load = _fetchByOwner(postLink, widget.commentLink);
      return;
    }
    final postUri = _postUri!;

    // Invalid AT-URIs can never resolve - skip the network call entirely
    if (!postUri.startsWith('at://')) {
      _result = PostGetNotFound(postUri);
      _load = Future.value(true);
      return;
    }

    _load = _fetch(
      catchUpCommunityRecord: catchUpCommunityRecord,
      onRead: onRead,
    );
  }

  /// Retry handler: clears the previous error and refetches
  void _retry() {
    setState(_startLoad);
  }

  /// Resolves the fetcher: injected override or the shared API service
  PostFetcher _resolveFetcher() {
    final injected = widget.fetchPost;
    if (injected != null) {
      return injected;
    }

    // context.read doesn't subscribe, so it's safe outside of build
    return context.read<CovesApiService>().getPost;
  }

  /// Completes with false only when the fetch failed. A fetch that was
  /// superseded or outlived this State gives no verdict and completes with
  /// true.
  Future<bool> _fetch({
    bool catchUpCommunityRecord = false,
    ValueSetter<PostGetResult>? onRead,
  }) async {
    // Capture the request id and URI: if the widget moves to a new URI
    // while this fetch is in flight, its result must be discarded
    final requestId = _requestId;
    final postUri = _postUri!;

    try {
      // Stamped when the request starts: an answer landing after the session
      // changed belongs to the previous session.
      final authority = context.read<ViewerAuthorityProvider>();
      final sessionKey = authority.sessionKey;
      final fetcher = _resolveFetcher();
      final result = catchUpCommunityRecord
          ? await rereadWhileCommunityRecordLags(
              read: () => fetcher(postUri),
              stillRemovedByCommunity: (result) =>
                  result is PostGetCommunityRemoved,
              // A superseded load or a changed session ends the catch-up;
              // an unmounted one reads on, since its answer still reaches
              // other surfaces through [onRead].
              shouldContinue: () =>
                  requestId == _requestId && authority.sessionKey == sessionKey,
            )
          : await fetcher(postUri);
      // A cancelled catch-up has no current read: publish nothing.
      if (result == null) {
        return true;
      }
      onRead?.call(result);
      if (!mounted || requestId != _requestId) {
        return true;
      }
      _applyViewerVoteState(result);
      setState(() {
        _result = result;
        _loadedUnderSessionKey = sessionKey;
      });
      return true;
    } on ApiException catch (e) {
      if (!mounted || requestId != _requestId) {
        return true;
      }
      // A 400 means the URI itself is invalid (backend InvalidRequest) -
      // retrying can never succeed, so treat it as not found
      if (e.statusCode == 400) {
        setState(() => _result = PostGetNotFound(postUri));
        return true;
      }
      setState(() => _error = e);
      return false;
      // Deliberately broad: _fetch is fire-and-forget, so a thrown Error
      // (TypeError, ArgumentError, ...) would otherwise vanish into the
      // async zone and leave the spinner up forever. Every exit must set
      // exactly one of _result/_error.
      // ignore: avoid_catches_without_on_clauses
    } catch (e) {
      if (!mounted || requestId != _requestId) {
        return true;
      }
      setState(() => _error = e);
      return false;
    }
  }

  /// Loads the post [postLink] names: resolves its owner and, after the
  /// post is found, [commentLink]'s author. A 400 or 404 for the owner is
  /// the author-not-found state, and a 400 from getPosts is not found. Any
  /// ApiException for the commenter opens the post without focus. Any other
  /// failure is the retry state, and retry resolves again. Completes with
  /// false only for that failure, like [_fetch].
  Future<bool> _fetchByOwner(
    PostLink postLink,
    CommentLink? commentLink,
  ) async {
    final requestId = _requestId;
    bool isStale() => !mounted || requestId != _requestId;
    try {
      final sessionKey = context.read<ViewerAuthorityProvider>().sessionKey;
      final api = context.read<CovesApiService>();
      final String ownerDid;
      try {
        ownerDid = await _didFor(api, postLink.owner);
      } on ApiException catch (e) {
        if (!_isUnknownHandle(e)) {
          rethrow;
        }
        if (!isStale()) {
          setState(() => _authorNotFound = true);
        }
        return true;
      }
      if (isStale()) {
        return true;
      }
      final uris = [
        'at://$ownerDid/social.coves.community.postv2/${postLink.rkey}',
        'at://$ownerDid/social.coves.community.post/${postLink.rkey}',
      ];
      final List<PostGetResult> results;
      try {
        results = await api.getPosts(uris: uris);
      } on ApiException catch (e) {
        // A 400 means the URI is invalid; retrying can never succeed.
        if (e.statusCode != 400) {
          rethrow;
        }
        if (!isStale()) {
          setState(() {
            _result = PostGetNotFound(uris.first);
            _linkedPostUri = uris.first;
          });
        }
        return true;
      }
      if (isStale()) {
        return true;
      }
      // Answers come in request order; the first that is not "not found"
      // is the post.
      final index = results.indexWhere((r) => r is! PostGetNotFound);
      final postUri = uris[index < 0 ? 0 : index];
      final result = index < 0 ? PostGetNotFound(postUri) : results[index];

      String? commentUri;
      if (commentLink != null && result is PostGetSuccess) {
        try {
          final (:commenter, :commentRkey) = commentLink;
          if (commenter == null) {
            // Fragment links omit the author. Resolve the anchor within
            // this post before handing its full URI to inline focus.
            final page = await api.getComments(
              postUri: postUri,
              parentRkey: commentRkey,
              depth: 0,
            );
            final anchor = page.comments.singleOrNull?.comment;
            if (anchor != null &&
                anchor.post.uri == postUri &&
                anchor.uri.endsWith(
                  '/social.coves.community.comment/$commentRkey',
                )) {
              commentUri = anchor.uri;
            }
          } else {
            final commenterDid = await _didFor(api, commenter);
            commentUri =
                'at://$commenterDid/social.coves.community.comment/$commentRkey';
          }
        } on ApiException {
          // Any failure to resolve the commenter opens the post unfocused.
        }
        if (isStale()) {
          return true;
        }
      }

      _applyViewerVoteState(result);
      setState(() {
        _result = result;
        _linkedPostUri = postUri;
        _linkedCommentUri = commentUri;
        _loadedUnderSessionKey = sessionKey;
      });
      return true;
      // Deliberately broad, as in _fetch: every exit must set a state.
      // ignore: avoid_catches_without_on_clauses
    } catch (e) {
      if (isStale()) {
        return true;
      }
      setState(() => _error = e);
      return false;
    }
  }

  /// [actor]'s DID: itself when it is one, else its handle resolved.
  static Future<String> _didFor(CovesApiService api, String actor) async =>
      actor.startsWith('did:') ? actor : api.resolveHandle(handle: actor);

  /// The handle is unknown or invalid, which retrying won't change.
  static bool _isUnknownHandle(ApiException error) =>
      error.statusCode == 400 || error.statusCode == 404;

  /// Seeds VoteProvider from a cold-loaded post's viewer state so a
  /// deep-linked post the user already voted on renders a lit heart.
  ///
  /// The response is fresh from getPost, so applying it honors
  /// [VoteProvider.applyServerVoteState]'s fresh-snapshots-only contract.
  ///
  /// Skipped when signed out, and the [VoteProvider] lookup stays behind
  /// that guard so provider-less widget trees (tests, and any screen that
  /// only ever renders anonymously) never look it up. The hydrator gates on
  /// auth too; this outer gate is about the lookup, not the work, so both
  /// stay.
  void _applyViewerVoteState(PostGetResult result) {
    if (result is! PostGetSuccess) {
      return;
    }
    final authProvider = context.read<AuthProvider>();
    if (!authProvider.isAuthenticated) {
      return;
    }

    ViewerStateHydrator(
      authProvider: authProvider,
      voteProvider: context.read<VoteProvider>(),
    ).hydratePost(result.post);
  }

  /// Navigate away: pop if possible, otherwise fall back to the feed
  void _goBack() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/feed');
    }
  }

  /// Wraps loading/error bodies in a Scaffold so the user can always leave
  Widget _buildScaffold(Widget body) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        foregroundColor: palette.textPrimary,
        elevation: 0,
        leading: BackButton(onPressed: _goBack),
      ),
      body: body,
    );
  }

  /// Content-free tombstone for a removed post: who removed it and, when
  /// known, its community. Never shows the author.
  Widget _buildRemoved(
    String removalCopy,
    CommunityRef? community, {
    bool showModerationLog = false,
    VoidCallback? onRestore,
  }) {
    String? communityLabel;
    if (community != null) {
      communityLabel =
          CommunityHandleUtils.resolveDisplayHandle(
            name: community.name,
            origin: community.origin,
            handle: community.handle,
          )?.toString() ??
          community.name;
    }
    return NotFoundError(
      title: 'Post Removed',
      message: communityLabel == null
          ? removalCopy
          : '$removalCopy\nin $communityLabel',
      onBackPressed: _goBack,
      extraActions: [
        if (showModerationLog)
          (
            label: 'View moderation log',
            onPressed: () => context.push(
              Uri(
                path: '/modlog',
                queryParameters: {'subject': _postUri},
              ).toString(),
            ),
          ),
        if (onRestore != null) (label: 'Restore post', onPressed: onRestore),
      ],
    );
  }

  /// Opens the restore sheet for the removed post (see [runPostRestore]);
  /// every re-read reloads this screen, which then shows whatever the server
  /// returns.
  Future<void> _restorePost({
    required bool asAdmin,
    required bool asCommunity,
    String? communityDid,
  }) {
    final authority = context.read<ViewerAuthorityProvider>();
    final sessionKey = authority.sessionKey;
    final subjectUri = _postUri!;
    bool stillShowing() =>
        mounted && _postUri == subjectUri && authority.sessionKey == sessionKey;

    Future<PostGetResult?> reload({bool catchUpCommunityRecord = false}) async {
      if (!stillShowing()) {
        return null;
      }
      PostGetResult? read;
      setState(
        () => _startLoad(
          catchUpCommunityRecord: catchUpCommunityRecord,
          onRead: (result) => read = result,
          rereadLinkedPost: true,
        ),
      );
      if (!await _load) {
        return null;
      }
      // A 400 answer is shown as not found without a read.
      return read ?? (mounted ? _result : null);
    }

    return runPostRestore(
      context,
      postUri: subjectUri,
      asAdmin: asAdmin,
      asCommunity: asCommunity,
      communityDid: communityDid,
      reread: reload,
      stillShowing: stillShowing,
    );
  }

  /// User-facing message for a blocked post based on who blocked it
  String _blockedMessage(BlockedBy blockedBy) {
    switch (blockedBy) {
      case BlockedBy.author:
        return 'This post is from an account you\'ve blocked.';
      case BlockedBy.community:
        return 'This post is from a community you\'ve blocked.';
      case BlockedBy.moderator:
        return 'This post was removed by moderators.';
      case BlockedBy.unknown:
        return 'This post is unavailable because it\'s from a blocked '
            'source.';
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Route-relative and dependency-registering: dialogs or sheets above
      // this route must not count, and the value must refresh when they close.
      canPop: ModalRoute.canPopOf(context) ?? false,
      onPopInvokedWithResult: (didPop, _) {
        // Re-check instead of inferring from !didPop alone: a pop blocked by
        // another PopScope on a route with history must not jump to the feed.
        if (didPop || !mounted || (ModalRoute.canPopOf(context) ?? false)) {
          return;
        }
        context.go('/feed');
      },
      child: _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final result = _result;
    final error = _error;
    final handedOverPost = _handedOverPost;
    final focusCommentUri = widget.focusCommentUri ?? _linkedCommentUri;

    if (handedOverPost != null) {
      return PostDetailScreen(
        post: handedOverPost,
        sessionStamp: _loadedUnderSessionKey,
        initialImageIndex: _handedOverImageIndex,
        focusCommentUri: focusCommentUri,
        onPostRemoved: _reloadAfterRemoval,
      );
    }

    if (_authorNotFound) {
      return NotFoundError(
        title: 'Author Not Found',
        message: "This link's author could not be found",
        onBackPressed: _goBack,
      );
    }

    if (error != null) {
      return _buildScaffold(
        FullScreenError(
          title: 'Failed to load post',
          message: getErrorMessage(error),
          onRetry: _retry,
        ),
      );
    }

    if (result == null) {
      return _buildScaffold(const FullScreenLoading());
    }

    switch (result) {
      case PostGetSuccess(:final post):
        return PostDetailScreen(
          post: FeedViewPost(post: post),
          sessionStamp: _loadedUnderSessionKey,
          focusCommentUri: focusCommentUri,
          onPostRemoved: _reloadAfterRemoval,
        );
      case PostGetModerated(
        :final moderation,
        :final community,
        :final viewerModeration,
        :final viewerCommunityModeration,
      ):
        final authority = context.watch<ViewerAuthorityProvider>();
        final asAdmin = adminToolAllowed(
          capability: ModerationCapability.restore,
          capabilities: viewerModeration,
          loadedUnderSessionKey: _loadedUnderSessionKey,
          authority: authority,
        );
        final asCommunity = communityToolAllowed(
          capability: CommunityModerationCapability.restore,
          capabilities: viewerCommunityModeration,
          loadedUnderSessionKey: _loadedUnderSessionKey,
          authority: authority,
        );
        return _buildRemoved(
          RemovalCopy.forModeration(moderation),
          community,
          showModerationLog: true,
          onRestore: asAdmin || asCommunity
              ? () => _restorePost(
                  asAdmin: asAdmin,
                  asCommunity: asCommunity,
                  communityDid: community?.did,
                )
              : null,
        );
      case PostGetCommunityRemoved(:final viewerCommunityModeration):
        // Authority is looked up only for a tombstone that grants a
        // community restore: most trees showing one have nothing to gate.
        final asCommunity =
            viewerCommunityModeration.isNotEmpty &&
            communityToolAllowed(
              capability: CommunityModerationCapability.restore,
              capabilities: viewerCommunityModeration,
              loadedUnderSessionKey: _loadedUnderSessionKey,
              authority: context.watch<ViewerAuthorityProvider>(),
            );
        return _buildRemoved(
          RemovalCopy.removedByCommunityModerator,
          null,
          onRestore: asCommunity
              ? () => _restorePost(asAdmin: false, asCommunity: true)
              : null,
        );
      case PostGetNotFound():
        return NotFoundError(
          title: 'Post Not Found',
          message:
              'This post could not be loaded. It may have been '
              'deleted or the link is invalid.',
          onBackPressed: _goBack,
        );
      case PostGetBlocked(:final blockedBy):
        return NotFoundError(
          title: 'Post Unavailable',
          message: _blockedMessage(blockedBy),
          onBackPressed: _goBack,
        );
    }
  }
}
