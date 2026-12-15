import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../constants/app_motion.dart';
import '../../constants/app_spacing.dart';
import '../../models/community.dart';
import '../../models/post.dart';
import '../../providers/auth_provider.dart';
import '../../providers/community_subscription_provider.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../providers/vote_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_gate.dart';
import '../../services/community_moderation_flow.dart';
import '../../services/community_roster.dart';
import '../../services/coves_api_service.dart';
import '../../services/moderation_errors.dart';
import '../../services/post_change_broadcast.dart';
import '../../services/seen_reporter.dart';
import '../../services/viewer_state_hydrator.dart';
import '../../theme/coves_palette.dart';
import '../../utils/community_handle_utils.dart';
import '../../utils/cursor_pagination_controller.dart';
import '../../utils/display_utils.dart';
import '../../utils/error_messages.dart';
import '../../utils/pagination_scroll_listener.dart';
import '../../utils/responsive_utils.dart';
import '../../utils/web_link_builder.dart';
import '../../widgets/app_menu_item.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/community/community_invitation_banner.dart';
import '../../widgets/community_avatar.dart';
import '../../widgets/community_ban_notice.dart';
import '../../widgets/community_header.dart';
import '../../widgets/community_moderators_section.dart';
import '../../widgets/community_software_logo.dart';
import '../../widgets/icons/app_icons.dart';
import '../../widgets/icons/back_icon.dart';
import '../../widgets/loading_error_states.dart';
import '../../widgets/paginated_sliver_list.dart';
import '../../widgets/post_card.dart';
import '../../widgets/post_tombstone_card.dart';
import '../../widgets/seen_tracker.dart';
import '../../widgets/separated_selection_area.dart';
import '../../widgets/share_button.dart';
import '../../widgets/sign_in_dialog.dart';
import '../../widgets/squish_on_press.dart';
import '../../widgets/status_bar_overlay.dart';

/// Screen displaying a community's feed with header info
///
/// Features a collapsing header similar to profile screen with:
/// - Banner image with gradient overlay
/// - Community avatar, name, and description
/// - Tabbed content (Feed, About)
/// - Subscribe button in app bar
class CommunityFeedScreen extends StatefulWidget {
  const CommunityFeedScreen({
    required this.identifier,
    this.community,
    this.invitationMarker = false,
    @visibleForTesting this.paginationClock,
    super.key,
  });

  /// Community DID or handle
  final String identifier;

  /// Pre-fetched community data (optional, for faster initial display)
  final CommunityView? community;

  /// Whether the screen was opened from an invitation notification
  /// (`?invitation=1`).
  final bool invitationMarker;

  /// The clock the pagination throttle reads; tests drive it so the
  /// throttle follows pumped time. Null means [DateTime.now].
  final DateTime Function()? paginationClock;

  @override
  State<CommunityFeedScreen> createState() => _CommunityFeedScreenState();
}

/// Shown when the viewer's invitation can no longer be answered.
const String _invitationNoLongerOpen = 'This invitation is no longer open.';

/// What answering one invitation under one session has come to. It applies
/// only while the screen shows that same invitation for that same session,
/// so nothing carries over to another account.
class _InvitationAnswerState {
  const _InvitationAnswerState({
    required this.communityDid,
    required this.invitationId,
    required this.role,
    required this.answer,
    required this.sessionKey,
    this.busy = false,
    this.answered = false,
    this.closedMessage,
    this.failureMessage,
    this.retryable = false,
  });

  final String communityDid;
  final String invitationId;
  final CommunityRole role;
  final CommunityInvitationAnswer answer;
  final Object? sessionKey;
  final bool busy;

  /// The answer landed; the banner is gone and the community is re-read.
  final bool answered;

  /// The invitation can no longer be answered; replaces the banner.
  final String? closedMessage;

  /// An answer failed with the invitation still open.
  final String? failureMessage;

  /// Whether the failure's outcome is unknown, so the same answer can be
  /// re-sent with Retry.
  final bool retryable;

  bool appliesTo(
    String communityDid,
    String invitationId,
    Object? sessionKey,
  ) =>
      this.communityDid == communityDid &&
      this.invitationId == invitationId &&
      this.sessionKey == sessionKey;

  _InvitationAnswerState copyWith({
    bool busy = false,
    bool answered = false,
    String? closedMessage,
    String? failureMessage,
    bool retryable = false,
  }) => _InvitationAnswerState(
    communityDid: communityDid,
    invitationId: invitationId,
    role: role,
    answer: answer,
    sessionKey: sessionKey,
    busy: busy,
    answered: answered,
    closedMessage: closedMessage,
    failureMessage: failureMessage,
    retryable: retryable,
  );
}

/// The backend caps `q` at 500 bytes of UTF-8, so a query is measured after
/// encoding rather than by character count.
const int _maxSearchQueryBytes = 500;

class _CommunityFeedScreenState extends State<CommunityFeedScreen> {
  // Shared app-wide API client (owned by main.dart) — do not dispose here
  late final CovesApiService _apiService;

  late final PostChangeBroadcast _postChangeBroadcast;
  final ScrollController _scrollController = ScrollController();

  // Tab state
  int _selectedTabIndex = 0;

  // Feed sort state. The timeframe applies only to Top; it is kept while
  // another sort is showing so returning to Top reuses it.
  String _feedSort = 'hot';
  String _feedTimeframe = 'all';

  // Search state. The controller and focus node are owned here, not in the
  // header: `_FeedSortDelegate.shouldRebuild` fires on every screen rebuild,
  // so anything created inside the header's build would drop the typed text.
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  // The query the feed is actually showing, committed on submit. Paging and
  // refresh read this, never the live controller text, so editing the field
  // without submitting cannot change what the next page asks for.
  String? _submittedQuery;

  late final ViewerAuthorityProvider _authority;

  /// Answers the viewer's invitation to a role in this community.
  late final CommunityModerationFlow _invitationFlow;
  _InvitationAnswerState? _invitationAnswer;

  /// The session under which an invitation was answered on this screen, so
  /// the notification marker does not then call it no longer open.
  Object? _invitationAnsweredUnder;

  // Community state
  CommunityView? _community;

  /// The session whose own read loaded [_community]; null until the screen's
  /// first read lands (a preloaded community has no stamp). Viewer state is
  /// shown only through [communityViewerStateAllowed] against this stamp.
  Object? _communitySessionStamp;

  /// The session key last heard from [_authority], to tell an account change
  /// from its other notifications.
  Object? _observedSessionKey;

  /// The owner and moderators of a hosted community; null until loaded or
  /// when the roster is unavailable. Public, so read once, not per session.
  List<CommunityModeratorRow>? _moderators;
  bool _moderatorsRequested = false;

  /// Counts roster reads; only the latest one may set [_moderators].
  int _moderatorsGeneration = 0;

  bool _isLoadingCommunity = false;

  /// Set when a read was asked for while another was in flight and must
  /// not be skipped: the in-flight read may predate what it needs to see.
  bool _communityRereadRequested = false;
  String? _communityError;
  bool _communityIsAuthError = false;

  /// Whether the last load failed because the community does not exist,
  /// as opposed to a connection, server or other failure.
  bool _communityIsNotFound = false;

  // Feed state — items, cursor, loading flags and both error channels live
  // in the shared controller
  late final CursorPaginationController<FeedViewPost> _feedController;
  late final PaginationScrollListener _paginationListener;

  // Time for relative timestamps
  DateTime _currentTime = DateTime.now();

  // One pending post-frame "does the content fill the viewport?" check.
  bool _viewportFillCheckScheduled = false;

  @override
  void initState() {
    super.initState();
    _apiService = context.read<CovesApiService>();
    _postChangeBroadcast = context.read<PostChangeBroadcast>();
    _community = widget.community;
    // The feed keeps its cards across an account change, so each page is
    // tied to the session that loaded it; admin tools follow that stamp.
    final authority = _authority = context.read<ViewerAuthorityProvider>();
    _observedSessionKey = authority.sessionKey;
    authority.addListener(_onAuthorityChanged);
    _invitationFlow = CommunityModerationFlow(
      _apiService,
      authority: authority,
    );

    _feedController = CursorPaginationController<FeedViewPost>(
      fetchPage: _fetchFeedPage,
      onPageLoaded: _syncViewerStates,
      // Read at the moment the failure lands, so the copy describes what
      // was actually asked for: a search while one is committed, the
      // community feed otherwise.
      errorMapper: (error) => _submittedQuery != null
          ? ErrorMessage.searchPosts(error)
          : ErrorMessage.loadFeed(error),
      // Cursor drift hands back overlapping pages; the list keys its rows
      // by this URI and asserts on duplicates.
      idOf: (post) => post.post.uri,
      onUnexpectedError: _reportUnexpected,
      sessionKeyOf: () => authority.sessionKey,
    )..addListener(_onFeedChanged);
    _postChangeBroadcast.addPostChangeListener(_onPostChanged);

    _paginationListener = PaginationScrollListener(
      controller: _scrollController,
      onLoadMore: _feedController.loadMore,
      clock: widget.paginationClock ?? DateTime.now,
    )..attach();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _initializeAndLoad();
      }
    });
  }

  @override
  void dispose() {
    _authority.removeListener(_onAuthorityChanged);
    _postChangeBroadcast.removePostChangeListener(_onPostChanged);
    _paginationListener.dispose();
    _feedController.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  /// On an account change the old session's viewer state is hidden at once
  /// (the gate refuses its stamp on rebuild) and the community is read again
  /// for the new session.
  void _onAuthorityChanged() {
    final sessionKey = _authority.sessionKey;
    if (!mounted || sessionKey == _observedSessionKey) {
      return;
    }
    _observedSessionKey = sessionKey;
    setState(() {});
    unawaited(_loadCommunity());
  }

  void _onPostChanged(PostChange change) {
    if (!mounted) {
      return;
    }
    switch (change) {
      case PostRemoved(:final uri):
        _feedController.removeById(uri);
      case PostReplaced(:final post):
        _feedController.replaceItemById(
          post.uri,
          (feedPost) => feedPost.copyWith(post: post).withTombstone(null),
        );
      case PostWithheld(:final uri, :final tombstone):
        _feedController.replaceItemById(
          uri,
          (feedPost) => feedPost.withTombstone(tombstone),
        );
    }
  }

  /// The controller owns the feed state; rebuild when it changes.
  void _onFeedChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
    _scheduleViewportFillCheck();
  }

  /// Keep loading while the loaded posts do not fill the viewport.
  ///
  /// [PaginationScrollListener] only fires on scroll events, so a first
  /// page shorter than the screen leaves nothing to scroll and pagination
  /// stalls (the profile screen's old build-phase trigger did not have this
  /// hole). Asked once per landed page, after layout.
  void _scheduleViewportFillCheck() {
    if (_viewportFillCheckScheduled ||
        _feedController.isLoading ||
        _feedController.isLoadingMore ||
        _feedController.loadMoreError != null ||
        !_feedController.hasMore) {
      return;
    }

    _viewportFillCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportFillCheckScheduled = false;
      if (mounted) {
        _paginationListener.checkNow();
      }
    });
  }

  void _onTabChanged(int index) {
    setState(() {
      _selectedTabIndex = index;
    });
  }

  void _onFeedSortChanged(String sort) {
    if (_feedSort == sort) {
      return;
    }
    _reloadFeedFor(() => _feedSort = sort);
  }

  void _onFeedTimeframeChanged(String timeframe) {
    if (_feedTimeframe == timeframe) {
      return;
    }
    _reloadFeedFor(() => _feedTimeframe = timeframe);
  }

  /// Applies a sort or timeframe change and reloads the feed for it.
  void _reloadFeedFor(VoidCallback change) {
    setState(change);
    // The previous selection's posts and next-page cursor are dropped at
    // once, so the new label never sits above the old selection's posts,
    // even when the new first page fails. Whatever is still in flight for
    // the previous selection is superseded and discarded when it lands.
    _feedController.reset();
    _loadFeed();
  }

  // The feed is fetched by identifier, not from the loaded community, so
  // the two requests run side by side instead of back to back. The community
  // is read even when one was passed in: only the screen's own read carries
  // a session stamp for its viewer state.
  Future<void> _initializeAndLoad() async {
    await Future.wait([_loadCommunity(), _loadFeed()]);
  }

  Future<void> _loadCommunity() async {
    if (_isLoadingCommunity) {
      return;
    }
    await _readCommunity();
    if (mounted && _communityRereadRequested) {
      _communityRereadRequested = false;
      await _loadCommunity();
    }
  }

  Future<void> _readCommunity() async {
    setState(() {
      _isLoadingCommunity = true;
      _communityError = null;
      _communityIsAuthError = false;
      _communityIsNotFound = false;
    });

    final requestedUnder = _authority.sessionKey;
    try {
      final community = await _apiService.getCommunity(
        community: widget.identifier,
      );

      if (!mounted) {
        return;
      }
      // Sent under another session: its viewer state is not this one's, so
      // drop it and read again.
      if (_authority.sessionKey != requestedUnder) {
        _isLoadingCommunity = false;
        await _loadCommunity();
        return;
      }

      if (mounted) {
        setState(() {
          _community = community;
          _communitySessionStamp = requestedUnder;
          _isLoadingCommunity = false;
        });
        unawaited(_loadModeratorsOnce(community));

        // A feed page that landed behind the full-screen loader or error
        // had no scroll view to measure; the feed appears only now.
        _scheduleViewportFillCheck();

        // Seed subscription state from this community's viewer data.
        //
        // The providers are looked up only once the snapshot is known to
        // say something, so a provider-less tree is never asked for them.
        // The hydrator repeats both checks; it skips a null `subscribed`
        // rather than coercing it to false, unlike the discovery LIST site.
        final authProvider = context.read<AuthProvider>();
        if (authProvider.isAuthenticated &&
            community.viewer?.subscribed != null) {
          ViewerStateHydrator(
            authProvider: authProvider,
            subscriptionProvider: context.read<CommunitySubscriptionProvider>(),
          ).hydrateCommunitySubscription(community);
        }
      }
    } on Object catch (e) {
      if (kDebugMode) {
        debugPrint('Error loading community: $e');
      }
      if (mounted && _authority.sessionKey != requestedUnder) {
        _isLoadingCommunity = false;
        return _loadCommunity();
      }
      if (mounted) {
        setState(() {
          _communityError = ErrorMessage.community(e);
          _communityIsAuthError = isAuthError(e);
          _communityIsNotFound = e is NotFoundException;
          _isLoadingCommunity = false;
        });
      }
    }
  }

  /// Whether the gated [viewer] holds a role or any community action, which
  /// opens the Mod tools screen.
  static bool _opensModTools(CommunityViewerState? viewer) =>
      viewer != null &&
      (viewer.role != null || viewer.communityModeration.isNotEmpty);

  /// The invitation banner, its closed notice, or the marker's "no longer
  /// open", for the gated [viewer]; null when there is nothing to say.
  Widget? _buildInvitation(
    CommunityView? community,
    CommunityViewerState? viewer,
  ) {
    if (community == null || viewer == null) {
      // Still loading, or loaded under another session: say nothing.
      return null;
    }
    final sessionKey = _authority.sessionKey;
    final invitation = viewer.invitation;
    if (invitation == null) {
      return widget.invitationMarker && _invitationAnsweredUnder != sessionKey
          ? const CommunityInvitationNotice(message: _invitationNoLongerOpen)
          : null;
    }
    final answer = _invitationAnswer;
    final state =
        answer != null &&
            answer.appliesTo(community.did, invitation.id, sessionKey)
        ? answer
        : null;
    if (state?.answered ?? false) {
      return null;
    }
    if (state?.closedMessage case final message?) {
      return CommunityInvitationNotice(message: message);
    }
    return CommunityInvitationBanner(
      role: invitation.role,
      busy: state?.busy ?? false,
      failureMessage: state?.failureMessage,
      onRetry: (state?.retryable ?? false) ? _retryInvitationAnswer : null,
      onAccept: () => _answerInvitation(
        community.did,
        invitation,
        CommunityInvitationAnswer.accept,
      ),
      onDecline: () => _answerInvitation(
        community.did,
        invitation,
        CommunityInvitationAnswer.decline,
      ),
    );
  }

  Future<void> _answerInvitation(
    String communityDid,
    CommunityViewerInvitation invitation,
    CommunityInvitationAnswer answer,
  ) async {
    final pending = _InvitationAnswerState(
      communityDid: communityDid,
      invitationId: invitation.id,
      role: invitation.role,
      answer: answer,
      sessionKey: _authority.sessionKey,
      busy: true,
    );
    setState(() => _invitationAnswer = pending);
    final result = await _invitationFlow.submitInvitationAnswer(
      invitationId: invitation.id,
      answer: answer,
    );
    await _applyInvitationResult(pending, result);
  }

  /// Re-sends the failed answer with its body and idempotency key.
  Future<void> _retryInvitationAnswer() async {
    final failed = _invitationAnswer;
    if (failed == null) {
      return;
    }
    final pending = failed.copyWith(busy: true);
    setState(() => _invitationAnswer = pending);
    final result = await _invitationFlow.retry();
    if (result == null) {
      // Nothing is retained any more: offer the answer afresh.
      if (mounted && identical(_invitationAnswer, pending)) {
        setState(() => _invitationAnswer = null);
      }
      return;
    }
    await _applyInvitationResult(pending, result);
  }

  Future<void> _applyInvitationResult(
    _InvitationAnswerState pending,
    CommunityFlowResult result,
  ) async {
    if (!mounted || !identical(_invitationAnswer, pending)) {
      return;
    }
    if (result is CommunityFlowInvitationAnswered) {
      setState(() {
        _invitationAnswer = pending.copyWith(answered: true);
        _invitationAnsweredUnder = pending.sessionKey;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        appSnackBar(switch (pending.answer) {
          CommunityInvitationAnswer.decline => 'Invitation declined.',
          CommunityInvitationAnswer.accept
              when pending.role == CommunityRole.owner =>
            "You're now the owner of this community.",
          CommunityInvitationAnswer.accept =>
            "You're now a moderator of this community.",
        }, kind: SnackBarKind.success),
      );
      // The re-read brings the new role badge and drops the invitation. A
      // read already in flight may predate the answer, so one follows it.
      if (_isLoadingCommunity) {
        _communityRereadRequested = true;
      } else {
        await _loadCommunity();
      }
      return;
    }
    final error = switch (result) {
      CommunityFlowPreflightFailed(:final error) => error,
      CommunityFlowMutationFailed(:final error) => error,
      _ => null,
    };
    setState(() {
      if (result is CommunityFlowInvitationClosed) {
        _invitationAnswer = pending.copyWith(
          closedMessage: _invitationNoLongerOpen,
        );
      } else if (error == null) {
        // A stale session: the answer belonged to another account, whose
        // own read follows.
        _invitationAnswer = null;
      } else if (_closesInvitation(error.code)) {
        // Forbidden on an answer means the invitation is no longer open,
        // not the community's own Forbidden copy.
        _invitationAnswer = pending.copyWith(
          closedMessage: error.code == ModerationErrorCode.forbidden
              ? _invitationNoLongerOpen
              : error.message,
        );
      } else {
        _invitationAnswer = pending.copyWith(
          failureMessage: error.message,
          retryable:
              result is CommunityFlowMutationFailed &&
              error.recovery == ModerationRecovery.ambiguousRetry,
        );
      }
    });
  }

  /// Whether [code] means the invitation can no longer be answered.
  static bool _closesInvitation(ModerationErrorCode code) => switch (code) {
    ModerationErrorCode.invitationLapsed ||
    ModerationErrorCode.invitationNotOpen ||
    ModerationErrorCode.invitationNotFound ||
    ModerationErrorCode.invitationStale ||
    ModerationErrorCode.forbidden => true,
    _ => false,
  };

  /// Opens Mod tools and reads the community again on return: what the
  /// viewer did there (resigning, losing a role) can change its viewer
  /// state and the roster. A read already in flight may predate the change,
  /// so one follows it.
  Future<void> _openModTools(String communityDid) async {
    await context.push('/community/$communityDid/mod-tools');
    if (!mounted) {
      return;
    }
    _moderatorsRequested = false;
    if (_isLoadingCommunity) {
      _communityRereadRequested = true;
    } else {
      await _loadCommunity();
    }
  }

  /// Reads the roster of a hosted community once. A bridged community is
  /// moderated on its origin, so it has no roster here. A read overtaken by
  /// a later one (sent on return from Mod tools) is dropped.
  Future<void> _loadModeratorsOnce(CommunityView community) async {
    if (_moderatorsRequested || community.originUrl != null) {
      return;
    }
    _moderatorsRequested = true;
    final generation = ++_moderatorsGeneration;
    final moderators = await loadCommunityModerators(
      _apiService,
      community.did,
    );
    if (mounted && generation == _moderatorsGeneration) {
      setState(() => _moderators = moderators);
    }
  }

  /// Everything the feed controller swallows.
  ///
  /// Typed [ApiException]s are skipped: they are the expected,
  /// already-on-screen failures. What matters here is the rest — above all
  /// a viewer-state hydration failure, which silently leaves votes and
  /// subscriptions wrong in the UI.
  void _reportUnexpected(Object error, StackTrace stackTrace) {
    if (error is ApiException) {
      return;
    }
    unawaited(Sentry.captureException(error, stackTrace: stackTrace));
  }

  /// Reload the feed from the top (also the initial load).
  ///
  /// The controller clears both error channels and supersedes any in-flight
  /// request, so a stale load-more error or a page of the previous sort can
  /// never survive into the new feed.
  Future<void> _loadFeed() async {
    await _feedController.refresh();
    if (mounted) {
      setState(() {
        _currentTime = DateTime.now();
      });
    }
  }

  Future<CursorPage<FeedViewPost>> _fetchFeedPage(String? cursor) async {
    final query = _submittedQuery;
    if (query != null) {
      // Search results are never reported as seen, so they stay unstamped.
      final response = await _apiService.searchPosts(
        q: query,
        community: widget.identifier,
        cursor: cursor,
      );
      return CursorPage<FeedViewPost>(
        items: response.feed,
        cursor: response.cursor,
      );
    }

    // Captured before the request: cards keep the sort that loaded them.
    final sort = _feedSort;
    final response = await _apiService.getCommunityFeed(
      community: widget.identifier,
      sort: sort,
      timeframe: sort == 'top' ? _feedTimeframe : null,
      cursor: cursor,
    );
    final recordKey = seenRecordKeyFor(
      source: SeenFeedSource.community,
      sort: sort,
    );
    return CursorPage<FeedViewPost>(
      items: [
        for (final feedPost in response.feed)
          feedPost.copyWith(seenRecordKey: recordKey),
      ],
      cursor: response.cursor,
    );
  }

  /// Seeds votes and subscription state for a landed page.
  ///
  /// [posts] is whatever the controller deduplicated down to - a
  /// cursor-drift duplicate never reaches here, unlike MultiFeedProvider,
  /// which hydrates straight off the raw response. The controller also
  /// notifies before calling this and catches whatever it throws, keeping
  /// the page on screen. Both belong to the controller, not the hydrator.
  ///
  /// The providers are read only after the auth gate so provider-less trees
  /// never look them up.
  Future<void> _syncViewerStates(List<FeedViewPost> posts) async {
    if (!mounted) {
      return;
    }

    final authProvider = context.read<AuthProvider>();
    if (!authProvider.isAuthenticated) {
      return;
    }

    ViewerStateHydrator(
      authProvider: authProvider,
      voteProvider: context.read<VoteProvider>(),
      subscriptionProvider: context.read<CommunitySubscriptionProvider>(),
    ).hydrateFeed(posts);
  }

  Future<void> _onRefresh() async {
    await Future.wait([_loadCommunity(), _loadFeed()]);
  }

  /// Pops when there is a route below; otherwise (deep-linked entry) goes to
  /// the feed instead of failing to pop or exiting the app.
  void _goBack() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/feed');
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
      child: _buildScaffold(),
    );
  }

  Widget _buildScaffold() {
    final palette = context.palette;

    // Loading community info
    if (_isLoadingCommunity && _community == null) {
      return Scaffold(
        backgroundColor: palette.canvas,
        appBar: _buildSimpleAppBar(),
        body: const FullScreenLoading(),
      );
    }

    // Error loading community
    if (_communityError != null && _community == null) {
      return Scaffold(
        backgroundColor: palette.canvas,
        appBar: _buildSimpleAppBar(),
        body: FullScreenError(
          title: _communityIsNotFound
              ? 'Community not found'
              : 'Failed to load community',
          message: _communityError!,
          onRetry: _loadCommunity,
          secondaryActionLabel: _communityIsAuthError ? 'Sign In' : null,
          onSecondaryAction: _communityIsAuthError
              ? () => context.push('/login')
              : null,
        ),
      );
    }

    // Null for the one frame that precedes the load: the header renders
    // without a community, and there is nothing to share yet.
    final community = _community;
    final viewer =
        communityViewerStateAllowed(
          loadedUnderSessionKey: _communitySessionStamp,
          authority: _authority,
        )
        ? community?.viewer
        : null;

    const expandedHeight = 220.0;
    final page = Scaffold(
      backgroundColor: palette.canvas,
      // An opaque strip over the system bottom inset (the Android navigation
      // bar, the iOS home indicator), as the main shell's bottom bar gives
      // the home feed, so posts never scroll behind it.
      bottomNavigationBar: ColoredBox(
        color: palette.canvas,
        child: const SafeArea(
          top: false,
          child: SizedBox(width: double.infinity),
        ),
      ),
      body: RefreshIndicator(
        color: palette.accent,
        backgroundColor: palette.surface,
        onRefresh: _onRefresh,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // Collapsing app bar with community header
            SliverAppBar(
              backgroundColor: Colors.transparent,
              foregroundColor: palette.textPrimary,
              expandedHeight: expandedHeight,
              pinned: true,
              stretch: true,
              leading: IconButton(
                icon: const BackIcon(),
                tooltip: 'Back',
                onPressed: _goBack,
              ),
              actions: [
                _buildSubscribeButton(),
                if (community != null)
                  ShareButton(
                    url: WebLinkBuilder.current().community(
                      did: community.did,
                      name: community.name,
                      origin: community.origin,
                    ),
                    useIconButton: true,
                    color: palette.textPrimary,
                    tooltip: 'Share Community',
                  ),
              ],
              flexibleSpace: LayoutBuilder(
                builder: (context, constraints) {
                  final collapsedHeight =
                      kToolbarHeight + MediaQuery.of(context).padding.top;
                  final currentHeight = constraints.maxHeight;
                  final collapseProgress =
                      1 -
                      ((currentHeight - collapsedHeight) /
                              (expandedHeight - collapsedHeight))
                          .clamp(0.0, 1.0);

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      // Community header background
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: CommunityHeader(
                          community: _community,
                          viewerRole: viewer?.role,
                        ),
                      ),
                      // Frosted glass overlay when collapsed
                      if (collapseProgress > 0)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: collapsedHeight,
                          child: ClipRect(
                            child: BackdropFilter(
                              filter: ImageFilter.blur(
                                sigmaX: 10 * collapseProgress,
                                sigmaY: 10 * collapseProgress,
                              ),
                              child: Container(
                                color: palette.canvas.withValues(
                                  alpha: 0.7 * collapseProgress,
                                ),
                              ),
                            ),
                          ),
                        ),
                      // Community name in collapsed app bar
                      if (collapseProgress > 0.5)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: collapsedHeight,
                          child: SafeArea(
                            bottom: false,
                            child: Opacity(
                              opacity: ((collapseProgress - 0.5) * 2).clamp(
                                0.0,
                                1.0,
                              ),
                              child: Padding(
                                // Left padding: back button (48) + small
                                // gap (8)
                                // Right padding: action buttons space
                                padding: const EdgeInsets.only(
                                  left: 56,
                                  right: 100,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      CommunityAvatar(
                                        name: _community?.name ?? '',
                                        avatarUrl: _community?.avatar,
                                        size: 28,
                                      ),
                                      const SizedBox(width: 10),
                                      Flexible(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            // The name ellipsizes before
                                            // the logo is squeezed out.
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    '!${community?.name ?? ''}',
                                                    style: TextStyle(
                                                      fontSize: 17,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: palette.community,
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                CommunitySoftwareLogo(
                                                  software:
                                                      community?.originSoftware,
                                                ),
                                              ],
                                            ),
                                            if (_resolveInstance()
                                                case final instance?)
                                              Text(
                                                instance,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w400,
                                                  color: palette.textSecondary
                                                      .withValues(alpha: 0.8),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            // Visible on both tabs.
            if (viewer?.banned == true)
              SliverToBoxAdapter(
                child: CommunityBanNotice(
                  reason: viewer!.banReason,
                  expiresAt: viewer.banExpiresAt,
                ),
              ),
            if (_buildInvitation(community, viewer) case final invitation?)
              SliverToBoxAdapter(child: invitation),
            if (community != null && _opensModTools(viewer))
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.contentInset,
                    8,
                    AppSpacing.contentInset,
                    0,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _CommunityActionPill(
                      label: 'Mod tools',
                      icon: Icons.shield_outlined,
                      accented: true,
                      onTap: () => _openModTools(community.did),
                    ),
                  ),
                ),
              ),
            // Tab bar header (scrolls away)
            SliverPersistentHeader(
              delegate: _CommunityTabBarDelegate(
                child: Container(
                  color: palette.canvas,
                  child: _CommunityTabBar(
                    selectedIndex: _selectedTabIndex,
                    onTabChanged: _onTabChanged,
                  ),
                ),
              ),
            ),
            // Feed sort selector (only shown on Feed tab). It scrolls away
            // with the header, except while a search is open: then it pins
            // so the query field stays in reach over the results.
            if (_selectedTabIndex == 0)
              SliverPersistentHeader(
                pinned: _isSearching,
                delegate: _FeedSortDelegate(child: _buildFeedSortHeader()),
              ),
            // Content based on selected tab
            if (_selectedTabIndex == 0)
              _buildPostsList()
            else
              _buildAboutSection(),
          ],
        ),
      ),
    );
    return StatusBarOverlay.overScrollingBanner(
      controller: _scrollController,
      expandedHeight: expandedHeight,
      child: page,
    );
  }

  /// The 56px feed header: sort chips plus a search button, which scroll away
  /// with the community header, or the search field while a search is open,
  /// which stays pinned. With 4px of padding above and 3px plus the 1px
  /// bottom border below, exactly 48px of content is left: the tap targets
  /// fill it and the smaller visuals sit centered in it. The right padding
  /// is 12 so the 48px trailing buttons keep their icons where the old 40px
  /// buttons with 16px padding had them.
  Widget _buildFeedSortHeader() {
    final palette = context.palette;

    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpacing.contentInset, 4, 12, 3),
      decoration: BoxDecoration(
        color: palette.canvas,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: _isSearching ? _buildFeedSearchRow() : _buildFeedSortRow(),
    );
  }

  Widget _buildFeedSortRow() {
    final palette = context.palette;

    return Row(
      children: [
        // The chips scroll rather than shrink: at 320dp the three of them
        // plus the search button do not fit, and truncating a sort label
        // is worse than letting the row slide.
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _FeedSortChip(
                  label: 'Hot',
                  icon: Icons.local_fire_department,
                  isSelected: _feedSort == 'hot',
                  onTap: () => _onFeedSortChanged('hot'),
                ),
                const SizedBox(width: 8),
                _FeedSortChip(
                  label: 'New',
                  icon: Icons.schedule,
                  isSelected: _feedSort == 'new',
                  onTap: () => _onFeedSortChanged('new'),
                ),
                const SizedBox(width: 8),
                _FeedSortChip(
                  label: 'Top',
                  icon: Icons.trending_up,
                  isSelected: _feedSort == 'top',
                  onTap: () => _onFeedSortChanged('top'),
                ),
                if (_feedSort == 'top') ...[
                  const SizedBox(width: 8),
                  _FeedTimeframeChip(
                    key: const ValueKey('community_feed_timeframe_chip'),
                    timeframe: _feedTimeframe,
                    onSelected: _onFeedTimeframeChanged,
                  ),
                ],
              ],
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'Search posts',
          child: GestureDetector(
            key: const ValueKey('community_feed_search_button'),
            behavior: HitTestBehavior.opaque,
            onTap: _onSearchOpened,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: AppIcon.search(color: palette.textSecondary, size: 20),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeedSearchRow() {
    final palette = context.palette;

    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 40,
            child: TextField(
              key: const ValueKey('community_feed_search_field'),
              controller: _searchController,
              focusNode: _searchFocusNode,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: _onSearchSubmitted,
              style: TextStyle(color: palette.textPrimary, fontSize: 15),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search posts in this community',
                hintStyle: TextStyle(
                  color: palette.textMuted.withValues(alpha: 0.8),
                  fontSize: 15,
                ),
                filled: true,
                fillColor: palette.recessed,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(
                    color: palette.border.withValues(alpha: 0.5),
                    width: 0.5,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: palette.link),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
              ),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'Close search',
          child: GestureDetector(
            key: const ValueKey('community_feed_search_close'),
            behavior: HitTestBehavior.opaque,
            onTap: _onSearchClosed,
            // 48 wide takes in the 4px gap that used to sit before it.
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(Icons.close, size: 20, color: palette.textSecondary),
            ),
          ),
        ),
      ],
    );
  }

  void _onSearchOpened() {
    setState(() {
      _isSearching = true;
    });
  }

  /// Commits the typed query.
  ///
  /// A blank one is not a search: with nothing committed it leaves the feed
  /// on screen untouched, and over a running search it drops the results and
  /// brings the community feed back, keeping the field open so the user can
  /// type again. A query the backend would reject for length is refused here
  /// instead, with the field and its text left alone to be shortened.
  void _onSearchSubmitted(String value) {
    final query = value.trim();
    if (query.isEmpty) {
      if (_submittedQuery == null) {
        return;
      }
      setState(() {
        _submittedQuery = null;
      });
      _feedController.reset();
      _loadFeed();
      return;
    }
    if (utf8.encode(query).length > _maxSearchQueryBytes) {
      ScaffoldMessenger.of(context).showSnackBar(
        appSnackBar('Search is too long.', kind: SnackBarKind.error),
      );
      return;
    }
    setState(() {
      _submittedQuery = query;
    });
    // Drop the feed the search is replacing. Without this a search that
    // fails or matches nothing would leave the community's own posts under
    // the error banner, since refresh() keeps the loaded items on failure.
    _feedController.reset();
    _loadFeed();
  }

  /// Closes the field, restoring the community feed if a search replaced it.
  void _onSearchClosed() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    final hadSearch = _submittedQuery != null;
    setState(() {
      _isSearching = false;
      _submittedQuery = null;
    });
    // A field that was never submitted replaced nothing, so there is nothing
    // to restore: refetching would throw away the user's place in the list
    // already on screen. After a real search, the results must not linger
    // under what replaces them. `_feedSort` was never touched by the search,
    // so this reloads at whatever sort the user had chosen before opening it.
    if (!hadSearch) {
      return;
    }
    _feedController.reset();
    _loadFeed();
  }

  AppBar _buildSimpleAppBar() {
    final palette = context.palette;

    return AppBar(
      backgroundColor: palette.canvas,
      foregroundColor: palette.textPrimary,
      title: const Text('Community'),
      leading: IconButton(
        icon: const BackIcon(),
        tooltip: 'Back',
        onPressed: _goBack,
      ),
    );
  }

  String? _resolveInstance() {
    final community = _community;
    if (community == null) {
      return null;
    }
    return CommunityHandleUtils.resolveDisplayHandle(
      name: community.name,
      origin: community.origin,
      handle: community.handle,
    )?.instance;
  }

  Widget _buildSubscribeButton() {
    // Shown to guests too: their tap asks them to sign in.
    if (_community == null) {
      return const SizedBox.shrink();
    }

    return Consumer<CommunitySubscriptionProvider>(
      builder: (context, provider, _) {
        final palette = context.palette;
        final isSubscribed = provider.isSubscribed(_community!.did);
        final isPending = provider.isPending(_community!.did);

        return AnimatedSwitcher(
          duration: AppMotion.duration(context, AppMotion.content),
          child: isPending
              ? Container(
                  key: const ValueKey('loading'),
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: palette.textPrimary,
                    ),
                  ),
                )
              : _CommunityActionPill(
                  key: ValueKey('button_$isSubscribed'),
                  label: isSubscribed ? 'Joined' : 'Join',
                  icon: isSubscribed ? Icons.check : Icons.add_circle_outline,
                  accented: false,
                  filled: !isSubscribed,
                  onTap: () async {
                    if (!context.read<AuthProvider>().isAuthenticated) {
                      await promptSignIn(
                        context,
                        message:
                            'You need to sign in to subscribe to '
                            'communities.',
                      );
                      return;
                    }
                    try {
                      await provider.toggleSubscription(
                        communityDid: _community!.did,
                      );
                      await _loadCommunity();
                    } on Exception catch (e) {
                      if (kDebugMode) {
                        debugPrint('Error toggling subscription: $e');
                      }
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          appSnackBar(
                            ErrorMessage.subscription(e),
                            kind: SnackBarKind.error,
                          ),
                        );
                      }
                    }
                  },
                ),
        );
      },
    );
  }

  Widget _buildPostsList() {
    final palette = context.palette;
    final posts = _feedController.items;

    // Loading state
    if (_feedController.isLoading && posts.isEmpty) {
      return SliverFillRemaining(
        child: Center(child: CircularProgressIndicator(color: palette.accent)),
      );
    }

    // Full-screen error only while there is nothing to read. With posts on
    // screen the same failure (a pull-to-refresh that failed) goes to the
    // footer instead — blanking readable content would be worse, and
    // showing nothing at all was the old bug.
    final feedError = _feedController.error;
    if (feedError != null && posts.isEmpty) {
      return SliverFillRemaining(
        child: Center(
          child: InlineError(message: feedError, onRetry: _loadFeed),
        ),
      );
    }

    return PaginatedSliverList<FeedViewPost>(
      items: posts,
      isLoadingMore: _feedController.isLoadingMore,
      hasMore: _feedController.hasMore,
      loadMoreError: _feedController.loadMoreError,
      refreshError: posts.isEmpty ? null : feedError,
      onRetryRefresh: _loadFeed,
      onRetryLoadMore: _feedController.retryLoadMore,
      idOf: (post) => post.post.uri,
      footerKey: const ValueKey<String>('community_feed_footer'),
      endOfFeedWidget: _buildEndOfFeed(),
      emptyWidget: _buildEmptyPostsState(),
      itemBuilder: (context, post, index) {
        final tombstone = post.tombstone;
        // A removed post is neither reported as seen nor opened.
        final postCard = tombstone != null
            ? PostTombstoneCard(
                tombstone: tombstone,
                sessionStamp: _feedController.sessionStamp,
                communityDid: post.post.community.did,
              )
            : SeenTracker(
                post: post,
                child: PostCard(
                  post: post,
                  currentTime: _currentTime,
                  sessionStamp: _feedController.sessionStamp,
                ),
              );

        // Constrain width on tablets for better readability
        if (ResponsiveUtils.isTablet(context)) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: ResponsiveUtils.maxContentWidth,
              ),
              child: postCard,
            ),
          );
        }
        return postCard;
      },
    );
  }

  Widget _buildEmptyPostsState() {
    final palette = context.palette;
    final communityName =
        _community?.displayName ?? _community?.name ?? 'this community';
    // A search with no matches is not an empty community: saying "No posts
    // yet" here would be false whenever the community has posts.
    final isSearch = _submittedQuery != null;
    final title = isSearch ? 'No posts match' : 'No posts yet';
    final subtitle = isSearch
        ? 'Try a different search.'
        : 'Be the first to share something in $communityName!';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: palette.link.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                Icons.article_outlined,
                size: 40,
                color: palette.link,
              ),
            ),
            const SizedBox(height: AppSpacing.sectionGap),
            Text(
              title,
              style: TextStyle(
                fontSize: 20,
                color: palette.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 14,
                color: palette.textSecondary,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEndOfFeed() {
    final palette = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: palette.link.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.check_rounded, color: palette.link, size: 24),
          ),
          const SizedBox(height: 12),
          Text(
            "You're all caught up!",
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAboutSection() {
    final palette = context.palette;

    if (_community == null) {
      return SliverFillRemaining(
        child: Center(child: CircularProgressIndicator(color: palette.accent)),
      );
    }

    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.contentInset,
          vertical: AppSpacing.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Description section
            if (_community!.description != null &&
                _community!.description!.isNotEmpty) ...[
              const _SectionHeader(title: 'About'),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: palette.border),
                ),
                child: SeparatedSelectionArea(
                  child: Text(
                    _community!.description!,
                    style: TextStyle(
                      fontSize: 15,
                      color: palette.textPrimary,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sectionGap),
            ],
            CommunityModeratorsSection(
              community: _community!,
              moderators: _moderators,
            ),
            // Stats section
            const _SectionHeader(title: 'Community Stats'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: palette.border),
              ),
              child: Column(
                children: [
                  if (_community!.subscriberCount != null)
                    _AboutStatRow(
                      icon: Icons.notifications_active_outlined,
                      label: 'Subscribers',
                      value: _formatCount(_community!.subscriberCount!),
                    ),
                  if (_community!.memberCount != null) ...[
                    const SizedBox(height: 12),
                    _AboutStatRow(
                      icon: Icons.group_outlined,
                      label: 'Members',
                      value: _formatCount(_community!.memberCount!),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sectionGap),
            // Community info
            const _SectionHeader(title: 'Info'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: palette.border),
              ),
              child: Column(
                children: [
                  _AboutStatRow(
                    icon: _community!.visibility == 'public'
                        ? Icons.public
                        : Icons.lock_outline,
                    label: 'Visibility',
                    value: _community!.visibility == 'public'
                        ? 'Public'
                        : 'Private',
                  ),
                  const SizedBox(height: 12),
                  _AboutStatRow(
                    icon: Icons.qr_code_2,
                    label: 'DID',
                    value: _community!.did,
                    isMonospace: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 80),
          ],
        ),
      ),
    );
  }

  String _formatCount(int count) => DisplayUtils.formatCount(count);
}

/// Tab bar for community content
class _CommunityTabBar extends StatelessWidget {
  const _CommunityTabBar({
    required this.selectedIndex,
    required this.onTabChanged,
  });

  final int selectedIndex;
  final ValueChanged<int> onTabChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Container(
      height: 48,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _TabItem(
              label: 'Feed',
              icon: Icons.grid_view,
              isSelected: selectedIndex == 0,
              onTap: () => onTabChanged(0),
            ),
          ),
          Expanded(
            child: _TabItem(
              label: 'About',
              icon: Icons.info_outline,
              isSelected: selectedIndex == 1,
              onTap: () => onTabChanged(1),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: isSelected
                      ? palette.textPrimary
                      : palette.textSecondary,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected
                        ? FontWeight.bold
                        : FontWeight.normal,
                    color: isSelected
                        ? palette.textPrimary
                        : palette.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              height: 3,
              width: 50,
              decoration: BoxDecoration(
                color: isSelected ? palette.link : Colors.transparent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CommunityActionPill extends StatelessWidget {
  const _CommunityActionPill({
    super.key,
    required this.label,
    required this.icon,
    required this.accented,
    this.filled = false,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool accented;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final foregroundColor = filled
        ? palette.onPrimary
        : accented
        ? palette.link
        : palette.textSecondary;
    final backgroundColor = filled
        ? palette.primary
        : accented
        ? Colors.transparent
        : palette.recessed;
    final borderColor = filled
        ? palette.primary
        : accented
        ? palette.link
        : palette.border;
    final radius = BorderRadius.circular(14);
    return Semantics(
      button: true,
      child: SquishOnPress.subtle(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: backgroundColor,
                      borderRadius: radius,
                      border: Border.all(color: borderColor),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 12, color: foregroundColor),
                        const SizedBox(width: 3),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: foregroundColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Delegate for pinned tab bar header
class _CommunityTabBarDelegate extends SliverPersistentHeaderDelegate {
  _CommunityTabBarDelegate({required this.child});

  final Widget child;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return child;
  }

  @override
  double get maxExtent => 48;

  @override
  double get minExtent => 48;

  @override
  bool shouldRebuild(covariant _CommunityTabBarDelegate oldDelegate) {
    return child != oldDelegate.child;
  }
}

/// Delegate for the feed sort header, pinned only while a search is open
class _FeedSortDelegate extends SliverPersistentHeaderDelegate {
  _FeedSortDelegate({required this.child});

  final Widget child;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return child;
  }

  @override
  double get maxExtent => 56;

  @override
  double get minExtent => 56;

  @override
  bool shouldRebuild(covariant _FeedSortDelegate oldDelegate) {
    return child != oldDelegate.child;
  }
}

/// Section header for About tab
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Text(
      title,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: palette.textSecondary,
        letterSpacing: 1.2,
      ),
    );
  }
}

/// Stat row for About tab
class _AboutStatRow extends StatelessWidget {
  const _AboutStatRow({
    required this.icon,
    required this.label,
    required this.value,
    this.isMonospace = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool isMonospace;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Row(
      children: [
        Icon(icon, size: 18, color: palette.link),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(fontSize: 12, color: palette.textSecondary),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  fontSize: 14,
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w500,
                  fontFamily: isMonospace ? 'monospace' : null,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Chip button for feed sort selection
class _FeedSortChip extends StatelessWidget {
  const _FeedSortChip({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    // One button node with the sort name and its selected state. The 48px
    // tall tap area holds the smaller chip visual centered.
    return Semantics(
      container: true,
      button: true,
      selected: isSelected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: SquishOnPress.subtle(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Center(
              child: AnimatedContainer(
                duration: AppMotion.duration(context, AppMotion.selection),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? palette.accent.withValues(alpha: 0.14)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isSelected ? palette.accent : palette.hairline,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 14,
                      color: isSelected
                          ? palette.accent
                          : palette.textSecondary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: isSelected
                            ? FontWeight.w600
                            : FontWeight.normal,
                        color: isSelected
                            ? palette.accent
                            : palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Period picker shown next to the Top chip
class _FeedTimeframeChip extends StatelessWidget {
  const _FeedTimeframeChip({
    required this.timeframe,
    required this.onSelected,
    super.key,
  });

  /// Timeframe value to label, in menu order.
  static const _labels = <String, String>{
    'hour': 'Past hour',
    'day': 'Past day',
    'week': 'Past week',
    'month': 'Past month',
    'year': 'Past year',
    'all': 'All time',
  };

  final String timeframe;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    // A MenuAnchor rather than a PopupMenuButton: it has no modal barrier,
    // so a touch outside closes it and still scrolls the feed, like the
    // post options menu.
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        for (final MapEntry(key: value, value: label) in _labels.entries)
          AppMenuItem(
            label: label,
            selected: timeframe == value,
            onPressed: () => onSelected(value),
          ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: 'Time period',
        child: Semantics(
          button: true,
          child: SquishOnPress.subtle(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: () =>
                    controller.isOpen ? controller.close() : controller.open(),
                customBorder: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                // The 48px tall InkWell holds the smaller chip visual centered.
                child: SizedBox(
                  height: 48,
                  child: Center(
                    child: Ink(
                      padding: const EdgeInsets.only(
                        left: 12,
                        right: 8,
                        top: 6,
                        bottom: 6,
                      ),
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: palette.accent),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.access_time,
                            size: 14,
                            color: palette.accent,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _labels[timeframe]!,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: palette.accent,
                            ),
                          ),
                          Icon(
                            Icons.arrow_drop_down,
                            size: 16,
                            color: palette.accent,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
