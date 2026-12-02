import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../constants/app_colors.dart';
import '../../models/community.dart';
import '../../models/post.dart';
import '../../providers/auth_provider.dart';
import '../../providers/community_subscription_provider.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../providers/vote_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/coves_api_service.dart';
import '../../services/post_change_broadcast.dart';
import '../../services/seen_reporter.dart';
import '../../services/viewer_state_hydrator.dart';
import '../../utils/community_handle_utils.dart';
import '../../utils/cursor_pagination_controller.dart';
import '../../utils/display_utils.dart';
import '../../utils/error_messages.dart';
import '../../utils/pagination_scroll_listener.dart';
import '../../utils/responsive_utils.dart';
import '../../utils/web_link_builder.dart';
import '../../widgets/community_avatar.dart';
import '../../widgets/community_header.dart';
import '../../widgets/community_software_logo.dart';
import '../../widgets/icons/app_icons.dart';
import '../../widgets/icons/back_icon.dart';
import '../../widgets/loading_error_states.dart';
import '../../widgets/paginated_sliver_list.dart';
import '../../widgets/post_card.dart';
import '../../widgets/seen_tracker.dart';
import '../../widgets/separated_selection_area.dart';
import '../../widgets/share_button.dart';
import '../../widgets/sign_in_dialog.dart';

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
    @visibleForTesting this.paginationClock,
    super.key,
  });

  /// Community DID or handle
  final String identifier;

  /// Pre-fetched community data (optional, for faster initial display)
  final CommunityView? community;

  /// The clock the pagination throttle reads; tests drive it so the
  /// throttle follows pumped time. Null means [DateTime.now].
  final DateTime Function()? paginationClock;

  @override
  State<CommunityFeedScreen> createState() => _CommunityFeedScreenState();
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

  // Community state
  CommunityView? _community;
  bool _isLoadingCommunity = false;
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
    final authority = context.read<ViewerAuthorityProvider>();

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
    _postChangeBroadcast.removePostChangeListener(_onPostChanged);
    _paginationListener.dispose();
    _feedController.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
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
          (feedPost) => feedPost.copyWith(post: post),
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
  // the two requests run side by side instead of back to back.
  Future<void> _initializeAndLoad() async {
    await Future.wait([if (_community == null) _loadCommunity(), _loadFeed()]);
  }

  Future<void> _loadCommunity() async {
    if (_isLoadingCommunity) {
      return;
    }

    setState(() {
      _isLoadingCommunity = true;
      _communityError = null;
      _communityIsAuthError = false;
      _communityIsNotFound = false;
    });

    try {
      final community = await _apiService.getCommunity(
        community: widget.identifier,
      );

      if (mounted) {
        setState(() {
          _community = community;
          _isLoadingCommunity = false;
        });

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
    // Loading community info
    if (_isLoadingCommunity && _community == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: _buildSimpleAppBar(),
        body: const FullScreenLoading(),
      );
    }

    // Error loading community
    if (_communityError != null && _community == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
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

    return Scaffold(
      backgroundColor: AppColors.background,
      // An opaque strip over the system bottom inset (the Android navigation
      // bar, the iOS home indicator), as the main shell's bottom bar gives
      // the home feed, so posts never scroll behind it.
      bottomNavigationBar: const ColoredBox(
        color: AppColors.background,
        child: SafeArea(top: false, child: SizedBox(width: double.infinity)),
      ),
      body: RefreshIndicator(
        color: AppColors.primary,
        backgroundColor: AppColors.backgroundSecondary,
        onRefresh: _onRefresh,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // Collapsing app bar with community header
            SliverAppBar(
              backgroundColor: Colors.transparent,
              foregroundColor: AppColors.textPrimary,
              expandedHeight: 220,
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
                    color: AppColors.textPrimary,
                    tooltip: 'Share Community',
                  ),
              ],
              flexibleSpace: LayoutBuilder(
                builder: (context, constraints) {
                  const expandedHeight = 220.0;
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
                        child: CommunityHeader(community: _community),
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
                                color: AppColors.background.withValues(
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
                                                    style: const TextStyle(
                                                      fontSize: 17,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: AppColors
                                                          .communityName,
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
                                                  color: AppColors.textSecondary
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
            // Tab bar header (scrolls away)
            SliverPersistentHeader(
              delegate: _CommunityTabBarDelegate(
                child: Container(
                  color: AppColors.background,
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
  }

  /// The 56px feed header: sort chips plus a search button, which scroll away
  /// with the community header, or the search field while a search is open,
  /// which stays pinned. With 4px of padding above and 3px plus the 1px
  /// bottom border below, exactly 48px of content is left: the tap targets
  /// fill it and the smaller visuals sit centered in it. The right padding
  /// is 12 so the 48px trailing buttons keep their icons where the old 40px
  /// buttons with 16px padding had them.
  Widget _buildFeedSortHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 12, 3),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: _isSearching ? _buildFeedSearchRow() : _buildFeedSortRow(),
    );
  }

  Widget _buildFeedSortRow() {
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
                child: AppIcon.search(color: AppColors.textSecondary, size: 20),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeedSearchRow() {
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
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 15,
              ),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search posts in this community',
                hintStyle: TextStyle(
                  color: AppColors.textMuted.withValues(alpha: 0.8),
                  fontSize: 15,
                ),
                filled: true,
                fillColor: AppColors.backgroundTertiary,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(
                    color: AppColors.border.withValues(alpha: 0.5),
                    width: 0.5,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: AppColors.teal),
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
            child: const SizedBox(
              width: 48,
              height: 48,
              child: Icon(
                Icons.close,
                size: 20,
                color: AppColors.textSecondary,
              ),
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
        const SnackBar(
          content: Text('Search is too long.'),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.primary,
        ),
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
    return AppBar(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.textPrimary,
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
    final isAuthenticated = context.watch<AuthProvider>().isAuthenticated;
    if (_community == null) {
      return const SizedBox.shrink();
    }

    return Consumer<CommunitySubscriptionProvider>(
      builder: (context, provider, _) {
        final isSubscribed = provider.isSubscribed(_community!.did);
        final isPending = provider.isPending(_community!.did);

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: isPending
              ? Container(
                  key: const ValueKey('loading'),
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  child: const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: AppColors.textPrimary,
                    ),
                  ),
                )
              : Material(
                  key: ValueKey('button_$isSubscribed'),
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    onTap: () async {
                      if (!isAuthenticated) {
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
                            SnackBar(
                              content: Text(ErrorMessage.subscription(e)),
                              behavior: SnackBarBehavior.floating,
                              backgroundColor: AppColors.primary,
                            ),
                          );
                        }
                      }
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSubscribed
                              ? AppColors.teal
                              : AppColors.textSecondary.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isSubscribed
                                ? Icons.check
                                : Icons.add_circle_outline,
                            size: 12,
                            color: isSubscribed
                                ? AppColors.teal
                                : AppColors.textSecondary,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            isSubscribed ? 'Joined' : 'Join',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isSubscribed
                                  ? AppColors.teal
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }

  Widget _buildPostsList() {
    final posts = _feedController.items;

    // Loading state
    if (_feedController.isLoading && posts.isEmpty) {
      return const SliverFillRemaining(
        child: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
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
        final postCard = SeenTracker(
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
                color: AppColors.teal.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Icon(
                Icons.article_outlined,
                size: 40,
                color: AppColors.teal,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              title,
              style: const TextStyle(
                fontSize: 20,
                color: AppColors.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 14,
                color: AppColors.textSecondary,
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.teal.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check_rounded,
              color: AppColors.teal,
              size: 24,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            "You're all caught up!",
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAboutSection() {
    if (_community == null) {
      return const SliverFillRemaining(
        child: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }

    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.all(20),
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
                  color: AppColors.backgroundSecondary,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: SeparatedSelectionArea(
                  child: Text(
                    _community!.description!,
                    style: const TextStyle(
                      fontSize: 15,
                      color: AppColors.textPrimary,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
            // Stats section
            const _SectionHeader(title: 'Community Stats'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.backgroundSecondary,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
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
            const SizedBox(height: 24),
            // Community info
            const _SectionHeader(title: 'Info'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.backgroundSecondary,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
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
    return Container(
      height: 48,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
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
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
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
                        ? AppColors.textPrimary
                        : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              height: 3,
              width: 50,
              decoration: BoxDecoration(
                color: isSelected ? AppColors.teal : Colors.transparent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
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
    return Text(
      title,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: AppColors.textSecondary,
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
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.teal),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  fontSize: 14,
                  color: AppColors.textPrimary,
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
    // One button node with the sort name and its selected state. The 48px
    // tall tap area holds the smaller chip visual centered.
    return Semantics(
      container: true,
      button: true,
      selected: isSelected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: isSelected
                    ? AppColors.teal.withValues(alpha: 0.15)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isSelected ? AppColors.teal : AppColors.border,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 14,
                    color: isSelected
                        ? AppColors.teal
                        : AppColors.textSecondary,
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
                          ? AppColors.teal
                          : AppColors.textSecondary,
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
    // A MenuAnchor rather than a PopupMenuButton: it has no modal barrier,
    // so a touch outside closes it and still scrolls the feed, like the
    // post options menu.
    return MenuAnchor(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(
          AppColors.backgroundSecondary,
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        for (final MapEntry(key: value, value: label) in _labels.entries)
          MenuItemButton(
            onPressed: () => onSelected(value),
            trailingIcon: timeframe == value
                ? const Icon(Icons.check, color: AppColors.primary, size: 20)
                : null,
            child: Semantics(
              selected: timeframe == value,
              child: Text(
                label,
                style: const TextStyle(color: AppColors.textPrimary),
              ),
            ),
          ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: 'Time period',
        child: Semantics(
          button: true,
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
                      color: AppColors.teal.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.teal),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.access_time,
                          size: 14,
                          color: AppColors.teal,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _labels[timeframe]!,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.teal,
                          ),
                        ),
                        const Icon(
                          Icons.arrow_drop_down,
                          size: 16,
                          color: AppColors.teal,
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
    );
  }
}
