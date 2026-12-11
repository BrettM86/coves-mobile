import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/post.dart';
import '../../providers/auth_provider.dart';
import '../../providers/multi_feed_provider.dart';
import '../../theme/coves_palette.dart';
import '../../utils/pagination_scroll_listener.dart';
import '../../widgets/feed_page.dart';
import '../../widgets/icons/app_icons.dart';

/// Header layout constants
///
/// The header ([kFeedHeaderHeight]) is as tall as the 48px minimum tap
/// target, so the feed tabs and the Communities button can fill it.
const double _kMinTapTarget = 48;
const double _kTabUnderlineWidth = 28;
const double _kTabUnderlineHeight = 3;
const double _kInactiveTabOpacity = 0.5;

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, this.onSearchTap});

  /// Callback when search icon is tapped (to switch to communities tab)
  final VoidCallback? onSearchTap;

  @override
  State<FeedScreen> createState() => FeedScreenState();
}

class FeedScreenState extends State<FeedScreen> {
  late PageController _pageController;
  final Map<FeedType, ScrollController> _scrollControllers = {};
  late AuthProvider _authProvider;
  String? _authDid;

  // Throttle pagination calls per feed type (100ms minimum between calls).
  // Prevents rapid-fire pagination requests during fast scrolling which can
  // cause duplicate posts or race conditions with cursor-based pagination.
  final Map<FeedType, DateTime> _lastPaginationTime = {};

  // Track last synced page to avoid redundant state updates
  int _lastSyncedPage = 0;

  @override
  void initState() {
    super.initState();

    // Initialize PageController
    // Start on page 0 (Discover) or 1 (For You) based on current feed
    final provider = context.read<MultiFeedProvider>();
    final initialPage = provider.currentFeedType == FeedType.forYou ? 1 : 0;
    _pageController = PageController(initialPage: initialPage);
    _lastSyncedPage = initialPage;

    // Listen to page controller to detect when page settles
    _pageController.addListener(_onPageControllerUpdate);

    // Save reference to AuthProvider for listener management
    _authProvider = context.read<AuthProvider>();
    _authDid = _authProvider.did;

    // Listen to auth changes to sync PageController with provider state
    _authProvider.addListener(_onAuthChanged);

    // Load initial feed after frame is built
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _loadInitialFeed();
      }
    });
  }

  @override
  void dispose() {
    _authProvider.removeListener(_onAuthChanged);
    _pageController
      ..removeListener(_onPageControllerUpdate)
      ..dispose();
    for (final controller in _scrollControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Detect when the page settles and sync state.
  /// This avoids jank from onPageChanged firing during the animation.
  void _onPageControllerUpdate() {
    if (!mounted) {
      return;
    }
    if (!_pageController.hasClients) {
      return;
    }

    // Clamp page value to valid range (iOS bounce physics can over-scroll)
    final page = (_pageController.page ?? 0.0).clamp(0.0, 1.0);
    final roundedPage = page.round();

    // Only sync when page is very close to an integer (settled)
    // and different from last synced page
    if ((page - roundedPage).abs() < 0.01 && roundedPage != _lastSyncedPage) {
      _lastSyncedPage = roundedPage;
      final type = roundedPage == 0 ? FeedType.discover : FeedType.forYou;
      context.read<MultiFeedProvider>().setCurrentFeed(type);
      _ensureFeedLoaded(type);
      _restoreScrollPosition(type);
    }
  }

  /// Handle auth state changes to sync PageController with provider
  ///
  /// When user signs out while on For You tab, the provider switches to
  /// Discover but PageController stays on page 1. This listener ensures
  /// they stay in sync.
  void _onAuthChanged() {
    if (!mounted) {
      return;
    }

    final authDid = _authProvider.did;
    if (_authDid == authDid) {
      return;
    }
    _authDid = authDid;

    // On sign-out: jump to Discover (page 0) to match provider state
    if (authDid == null) {
      _lastSyncedPage = 0;
      if (_pageController.hasClients && _pageController.page != 0) {
        _pageController.jumpToPage(0);
      }
    }

    _loadInitialFeed();
  }

  /// Load initial feed based on authentication
  ///
  /// Reuses a page-one load that startup already has in flight (or just
  /// finished) instead of refetching it.
  void _loadInitialFeed() {
    context.read<MultiFeedProvider>().loadInitialFeeds();
  }

  /// Get or create scroll controller for a feed type
  ScrollController _getOrCreateScrollController(FeedType type) {
    if (!_scrollControllers.containsKey(type)) {
      final provider = context.read<MultiFeedProvider>();
      final state = provider.getState(type);
      _scrollControllers[type] = ScrollController(
        initialScrollOffset: state.scrollPosition,
      );
      _scrollControllers[type]!.addListener(() => _onScroll(type));
    }
    return _scrollControllers[type]!;
  }

  /// Handle scroll events for pagination and scroll position saving
  void _onScroll(FeedType type) {
    final controller = _scrollControllers[type];
    if (controller != null && controller.hasClients) {
      final position = controller.position.pixels;

      // Save scroll position passively (no rebuild needed)
      context.read<MultiFeedProvider>().saveScrollPosition(type, position);

      // Trigger pagination when near bottom (with 100ms throttle per feed)
      if (isNearScrollEnd(controller.position)) {
        final now = DateTime.now();
        final lastTime = _lastPaginationTime[type];
        if (lastTime == null || now.difference(lastTime).inMilliseconds > 100) {
          _lastPaginationTime[type] = now;
          context.read<MultiFeedProvider>().loadMore(type);
        }
      }
    }
  }

  /// Scroll the current feed to the top with animation
  void scrollToTop() {
    final currentFeed = context.read<MultiFeedProvider>().currentFeedType;
    final controller = _scrollControllers[currentFeed];
    if (controller != null && controller.hasClients) {
      controller.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Use select to only rebuild when specific fields change
    final isAuthenticated = context.select<AuthProvider, bool>(
      (p) => p.isAuthenticated,
    );
    final currentFeed = context.select<MultiFeedProvider, FeedType>(
      (p) => p.currentFeedType,
    );

    final palette = context.palette;

    return Scaffold(
      backgroundColor: palette.canvas,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(
              palette: palette,
              feedType: currentFeed,
              isAuthenticated: isAuthenticated,
            ),
            // Feed content with PageView for swipe navigation
            Expanded(child: _buildBody(isAuthenticated: isAuthenticated)),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader({
    required CovesPalette palette,
    required FeedType feedType,
    required bool isAuthenticated,
  }) {
    return Container(
      height: kFeedHeaderHeight,
      color: palette.canvas,
      // A foreground border: as a decoration border it would pad the content
      // and shrink the 48px tap targets by its width.
      foregroundDecoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.hairline, width: 0.5)),
      ),
      // The right inset is 4 less than the left so the icon centred in the
      // 48px Communities target stays where it sat in the old 40px target.
      padding: const EdgeInsets.only(left: 16, right: 12),
      child: Row(
        children: [
          // Feed type tabs in the center
          Expanded(
            child: _buildFeedTypeTabs(
              palette: palette,
              feedType: feedType,
              isAuthenticated: isAuthenticated,
            ),
          ),
          // Search/Communities icon on the right
          if (widget.onSearchTap != null)
            Semantics(
              label: 'Navigate to Communities',
              button: true,
              child: InkWell(
                onTap: widget.onSearchTap,
                borderRadius: BorderRadius.circular(20),
                splashColor: palette.accent.withValues(alpha: 0.2),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: _kMinTapTarget,
                    minHeight: _kMinTapTarget,
                  ),
                  child: Center(
                    child: AppIcon.search(color: palette.textPrimary),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFeedTypeTabs({
    required CovesPalette palette,
    required FeedType feedType,
    required bool isAuthenticated,
  }) {
    // If not authenticated, only show Discover
    if (!isAuthenticated) {
      return Center(
        child: _buildFeedTypeTab(
          palette: palette,
          label: 'Discover',
          isActive: true,
          // Discover is the only feed when signed out: a selected label,
          // not a control.
          onTap: null,
        ),
      );
    }

    // Authenticated: show both tabs with sliding underline
    return AnimatedBuilder(
      animation: _pageController,
      builder: (context, child) {
        // Get current page position (0.0 to 1.0) for smooth animation
        final pageValue = _pageController.hasClients
            ? (_pageController.page ?? 0.0)
            : 0.0;

        return _FeedTabsWithSlidingUnderline(
          pageValue: pageValue,
          onDiscoverTap: () => _switchToFeedType(FeedType.discover, 0),
          onForYouTap: () => _switchToFeedType(FeedType.forYou, 1),
        );
      },
    );
  }

  Widget _buildFeedTypeTab({
    required CovesPalette palette,
    required String label,
    required bool isActive,
    required VoidCallback? onTap,
  }) {
    return Semantics(
      container: true,
      label: '$label feed',
      button: onTap != null,
      selected: isActive,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: TextStyle(
                color: isActive
                    ? palette.textPrimary
                    : palette.textSecondary.withValues(
                        alpha: _kInactiveTabOpacity,
                      ),
                fontSize: 16,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
            const SizedBox(height: 2),
            // Placeholder for underline height
            const SizedBox(
              width: _kTabUnderlineWidth,
              height: _kTabUnderlineHeight,
            ),
          ],
        ),
      ),
    );
  }

  /// Switch to a feed type and animate PageView
  void _switchToFeedType(FeedType type, int pageIndex) {
    context.read<MultiFeedProvider>().setCurrentFeed(type);

    // Animate to the corresponding page
    _pageController.animateToPage(
      pageIndex,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );

    // Load the feed if it hasn't been loaded yet
    _ensureFeedLoaded(type);

    // Restore scroll position after page animation completes
    _restoreScrollPosition(type);
  }

  /// Ensure a feed is loaded (trigger initial load if needed)
  ///
  /// Called when switching to a feed that may not have been loaded yet,
  /// e.g., when user signs in after app start and taps "Subscribed" tab.
  void _ensureFeedLoaded(FeedType type) {
    final provider = context.read<MultiFeedProvider>();
    final state = provider.getState(type);

    // If the feed has no posts and isn't currently loading, trigger a load
    if (state.posts.isEmpty && !state.isLoading) {
      provider.loadFeed(type, refresh: true);
    }
  }

  /// Restore scroll position for a feed type
  void _restoreScrollPosition(FeedType type) {
    // Wait for the next frame to ensure the controller has clients
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }

      final controller = _scrollControllers[type];
      if (controller != null && controller.hasClients) {
        final provider = context.read<MultiFeedProvider>();
        final savedPosition = provider.getState(type).scrollPosition;

        // Only jump if the saved position differs from current
        if ((controller.offset - savedPosition).abs() > 1) {
          controller.jumpTo(savedPosition);
        }
      }
    });
  }

  Widget _buildBody({required bool isAuthenticated}) {
    // For unauthenticated users, show only Discover feed (no PageView)
    if (!isAuthenticated) {
      return _buildFeedPage(FeedType.discover, isAuthenticated);
    }

    // For authenticated users, use PageView for swipe navigation.
    // Uses platform-default physics (BouncingScrollPhysics on iOS,
    // ClampingScrollPhysics on Android).
    // Note: We don't use onPageChanged here because it fires during the
    // animation and causes jank. Instead, we sync state when the page
    // settles (detected in _onPageControllerUpdate via the controller
    // listener).
    return PageView(
      controller: _pageController,
      children: [
        _buildFeedPage(FeedType.discover, isAuthenticated),
        _buildFeedPage(FeedType.forYou, isAuthenticated),
      ],
    );
  }

  /// Build a FeedPage widget with all required state from provider
  ///
  /// Selects only this feed's render state, so a notification about the
  /// other feed (its loads, a feed swipe via setCurrentFeed) doesn't
  /// rebuild this page and every PostCard it has built. Each page loads
  /// with two notifications and both pages stay alive in the PageView, so
  /// a plain Consumer rebuilt both lists for every load of either one.
  /// `posts` is always replaced, never mutated, so identity is enough.
  Widget _buildFeedPage(FeedType feedType, bool isAuthenticated) {
    return Selector<
      MultiFeedProvider,
      (
        List<FeedViewPost>,
        bool,
        bool,
        bool,
        String?,
        String?,
        DateTime?,
        Object?,
      )
    >(
      selector: (_, provider) {
        final state = provider.getState(feedType);
        return (
          state.posts,
          state.isLoading,
          state.isLoadingMore,
          state.hasMore,
          state.error,
          state.loadMoreError,
          provider.currentTime,
          provider.sessionStampFor(feedType),
        );
      },
      builder: (context, selected, _) {
        final (
          posts,
          isLoading,
          isLoadingMore,
          hasMore,
          error,
          loadMoreError,
          currentTime,
          sessionStamp,
        ) = selected;
        final provider = context.read<MultiFeedProvider>();

        // Handle error: treat null and empty string as no error
        final hasError = error != null && error.isNotEmpty;

        return FeedPage(
          feedType: feedType,
          posts: posts,
          isLoading: isLoading,
          isLoadingMore: isLoadingMore,
          hasMore: hasMore,
          error: hasError ? error : null,
          loadMoreError: loadMoreError,
          scrollController: _getOrCreateScrollController(feedType),
          onRefresh: () => provider.loadFeed(feedType, refresh: true),
          onRetry: () => provider.retry(feedType),
          onClearErrorAndLoadMore: () => provider
            ..clearError(feedType)
            ..loadMore(feedType),
          onRetryLoadMore: () => provider.retryLoadMore(feedType),
          isAuthenticated: isAuthenticated,
          currentTime: currentTime,
          sessionStamp: sessionStamp,
        );
      },
    );
  }
}

/// Feed tabs with a smoothly sliding underline indicator.
///
/// The underline position interpolates based on [pageValue] (0.0 = Discover,
/// 1.0 = For You), creating a smooth animation during swipe gestures.
class _FeedTabsWithSlidingUnderline extends StatelessWidget {
  const _FeedTabsWithSlidingUnderline({
    required this.pageValue,
    required this.onDiscoverTap,
    required this.onForYouTap,
  });

  /// Current page position (0.0 to 1.0) for underline animation
  final double pageValue;
  final VoidCallback onDiscoverTap;
  final VoidCallback onForYouTap;

  // Tab spacing constant (matches the SizedBox width between tabs)
  static const double _tabSpacing = 24;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Calculate opacity for each tab (smooth interpolation, no threshold snap)
    // Discover: fully visible at page 0, faded at page 1
    // Subscribed: faded at page 0, fully visible at page 1
    final discoverOpacity = 1.0 - pageValue;
    final forYouOpacity = pageValue;

    // The tabs fill the header's height so each tap target is 48px tall.
    // The sliding underline sits in the Discover column, in place of its
    // underline spacer, so it stays directly under the labels.
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _buildTabLabel(
          palette: palette,
          label: 'Discover',
          opacity: discoverOpacity,
          isSelected: pageValue.round() == 0,
          onTap: onDiscoverTap,
          underline: _buildSlidingUnderline(palette),
        ),
        const SizedBox(width: _tabSpacing),
        _buildTabLabel(
          palette: palette,
          label: 'Subscribed',
          opacity: forYouOpacity,
          isSelected: pageValue.round() == 1,
          onTap: onForYouTap,
        ),
      ],
    );
  }

  Widget _buildTabLabel({
    required CovesPalette palette,
    required String label,
    required double opacity,
    required bool isSelected,
    required VoidCallback onTap,
    Widget? underline,
  }) {
    // Use consistent font weight to avoid layout jank during swipe.
    // Only opacity changes smoothly with the swipe.
    return Semantics(
      container: true,
      label: '$label feed',
      button: true,
      selected: isSelected,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: TextStyle(
                color: Color.lerp(
                  palette.textSecondary.withValues(alpha: _kInactiveTabOpacity),
                  palette.textPrimary,
                  opacity,
                ),
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            underline ?? const SizedBox(height: _kTabUnderlineHeight),
          ],
        ),
      ),
    );
  }

  Widget _buildSlidingUnderline(CovesPalette palette) {
    // Calculate the horizontal offset for the underline.
    // At pageValue 0, underline is centered under "Discover"
    // At pageValue 1, underline is centered under "Subscribed"
    //
    // The underline is laid out centered under "Discover" and translated
    // toward "Subscribed". With the Row centered, each label's center sits
    // half of (spacing + the other label's width) from the Row center:
    // - "Discover" (~69px): center at -(24 + 91) / 2 = -58px
    // - "Subscribed" (~91px): center at +(24 + 69) / 2 = +47px
    // Widths measured on the iOS simulator (SF, 16pt w600), so the centers
    // are 105px apart. We interpolate based on pageValue.
    const discoverToForYou = 47.0 - -58.0;

    return Transform.translate(
      offset: Offset(pageValue * discoverToForYou, 0),
      child: Container(
        width: _kTabUnderlineWidth,
        height: _kTabUnderlineHeight,
        decoration: BoxDecoration(
          color: palette.accent,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}
