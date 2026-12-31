import 'dart:async';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../constants/app_motion.dart';
import '../../constants/app_spacing.dart';
import '../../models/comment.dart';
import '../../models/liked_item.dart';
import '../../models/post.dart';
import '../../models/user_profile.dart';
import '../../providers/auth_provider.dart';
import '../../providers/block_provider.dart';
import '../../providers/saves_provider.dart';
import '../../providers/user_profile_provider.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/comment_change_broadcast.dart';
import '../../services/comment_service.dart';
import '../../services/coves_api_service.dart';
import '../../services/post_change_broadcast.dart';
import '../../services/profile_cache.dart';
import '../../services/viewer_state_hydrator.dart';
import '../../theme/coves_palette.dart';
import '../../utils/error_messages.dart';
import '../../utils/pagination_scroll_listener.dart';
import '../../utils/responsive_utils.dart';
import '../../utils/web_link_builder.dart';
import '../../widgets/app_menu_item.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/comment_card.dart';
import '../../widgets/icons/back_icon.dart';
import '../../widgets/icons/lucide_icon_painter.dart';
import '../../widgets/icons/lucide_paths.dart';
import '../../widgets/loading_error_states.dart';
import '../../widgets/paginated_sliver_list.dart';
import '../../widgets/post_card.dart';
import '../../widgets/post_tombstone_card.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/profile_header.dart';
import '../../widgets/share_button.dart';
import '../../widgets/status_bar_overlay.dart';
import '../compose/reply_screen.dart';
import '../saved_screen.dart';
import 'edit_profile_screen.dart';

/// Profile screen displaying user profile with header and posts
///
/// Supports viewing both own profile (via bottom nav) and other users
/// (via /profile/:actor route with DID or handle parameter).
///
/// Each screen owns its own [UserProfileProvider], created here and
/// disposed with the screen, so the own-profile tab and any pushed
/// profile pages never show each other's state. Only the [ProfileCache]
/// is shared between them. The scope is keyed by [actor], so a different
/// actor gets a fresh provider and view state instead of reusing the old.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({this.actor, super.key});

  /// User DID or handle to display. If null, shows current user's profile.
  final String? actor;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<UserProfileProvider>(
      key: ValueKey<String?>(actor),
      create: (context) {
        final authority = context.read<ViewerAuthorityProvider>();
        return UserProfileProvider(
          context.read<AuthProvider>(),
          apiService: context.read<CovesApiService>(),
          commentService: context.read<CommentService>(),
          profileCache: context.read<ProfileCache>(),
          postChangeBroadcast: context.read<PostChangeBroadcast>(),
          // Fully wired, subscriptions included: profile posts seed both
          // votes and community subscriptions through hydrateFeed.
          hydrator: context.read<ViewerStateHydrator>(),
          sessionKeyOf: () => authority.sessionKey,
          commentChangeBroadcast: context.read<CommentChangeBroadcast?>(),
        );
      },
      child: _ProfileView(actor: actor),
    );
  }
}

/// The profile view itself; its context sits below the screen's own
/// [UserProfileProvider].
class _ProfileView extends StatefulWidget {
  const _ProfileView({required this.actor});

  final String? actor;

  @override
  State<_ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<_ProfileView> {
  int _selectedTabIndex = 0;
  bool _commentsLoadedOnce = false;
  bool _likesLoadedOnce = false;
  final _saved = GlobalKey<SavedScreenState>();
  final _filterMenu = MenuController();
  late final PageController _pages = PageController(
    keepPage: false,
    onAttach: (_) {
      // Retry remounts the pager. Restore the surviving selection, not a
      // private page saved by a previous session.
      if (_selectedTabIndex != 0 && _pages.positions.length == 1) {
        _pages.jumpToPage(_effectiveTab(context.read<UserProfileProvider>()));
      }
    },
  );
  final _nested = GlobalKey<NestedScrollViewState>();

  final ScrollController _scrollController = ScrollController();

  // One pending post-frame "does the content fill the viewport?" check.
  bool _viewportFillCheckScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadProfile();
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Fall back to Posts if a session change hides the private tabs.
  int _effectiveTab(UserProfileProvider profileProvider) {
    if (_selectedTabIndex >= 2 && !profileProvider.isOwnProfile) {
      return 0;
    }
    return _selectedTabIndex;
  }

  void _loadMoreForActiveTab() {
    if (!mounted) {
      return;
    }
    final profileProvider = context.read<UserProfileProvider>();
    final tab = _effectiveTab(profileProvider);
    if (tab == 0) {
      profileProvider.loadMorePosts();
    } else if (tab == 1) {
      profileProvider.loadMoreComments();
    } else if (tab == 2) {
      profileProvider.loadMoreLikes();
    } else if (tab == 3) {
      _saved.currentState?.loadMore();
    }
  }

  /// Keep loading while the active tab's content does not fill the
  /// viewport.
  ///
  /// Scroll notifications only fire on scroll events, so a short first
  /// page would never trigger loading more. This runs after layout instead of
  /// during build, with at most one callback outstanding.
  void _scheduleViewportFillCheck({
    required bool isLoading,
    required bool isLoadingMore,
    required bool hasMore,
    required String? loadMoreError,
  }) {
    if (_viewportFillCheckScheduled ||
        isLoading ||
        isLoadingMore ||
        loadMoreError != null ||
        !hasMore) {
      return;
    }

    _viewportFillCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportFillCheckScheduled = false;
      final inner = _nested.currentState?.innerController;
      // During a swipe both lists are attached. Check once the page settles.
      if (inner != null &&
          inner.positions.length == 1 &&
          isNearScrollEnd(inner.position)) {
        _loadMoreForActiveTab();
      }
    });
  }

  void _onTabChanged(int index) {
    // A Likes selection that fell back to Posts no longer has loaded likes
    // behind it: the next switch to Likes loads them again.
    if (_effectiveTab(context.read<UserProfileProvider>()) !=
        _selectedTabIndex) {
      _likesLoadedOnce = false;
    }
    setState(() {
      _selectedTabIndex = index;
    });

    _ensureTabLoaded(index);
  }

  void _ensureTabLoaded(int index) {
    // Lazy load comments when first switching to Comments tab
    if (index == 1 && !_commentsLoadedOnce) {
      _commentsLoadedOnce = true;
      context.read<UserProfileProvider>().loadComments(refresh: true);
    }

    // Lazy load likes when first switching to the Likes tab
    if (index == 2 && !_likesLoadedOnce) {
      _likesLoadedOnce = true;
      context.read<UserProfileProvider>().loadLikes(refresh: true);
    }
  }

  /// Loads the profile, then seeds block state and loads posts (and
  /// comments or likes, if their tab is selected). Retry reruns this whole
  /// load with [forceRefresh].
  Future<void> _loadProfile({bool forceRefresh = false}) async {
    final authProvider = context.read<AuthProvider>();
    final profileProvider = context.read<UserProfileProvider>();

    // Determine which profile to load
    final actor = widget.actor ?? authProvider.did;

    if (actor == null) {
      // No actor available - set error state instead of silently failing
      profileProvider.setError('Unable to determine profile to load');
      return;
    }

    await profileProvider.loadProfile(actor, forceRefresh: forceRefresh);

    // Check mounted after async gap (CLAUDE.md requirement)
    if (!mounted) {
      return;
    }

    // Only seed block state / load posts if the profile loaded successfully
    // (a profile and no error) — a failed load can leave a stale cached
    // profile whose viewer state must not be seeded, and a load dropped by
    // a session change leaves no profile at all.
    final profile = profileProvider.profile;
    if (profile != null && profileProvider.profileError == null) {
      // Seed block state from the profile's viewer data so block/unblock
      // menus reflect the server-side block after an app restart (the
      // seed never clobbers fresher in-session optimistic state). Only
      // seed when a viewer object is present: an unauthenticated response
      // omits it entirely, and that absence must not be read as "false".
      final viewer = profile.viewer;
      if (viewer != null && profile.did != authProvider.did) {
        context.read<BlockProvider>().setInitialUserBlockState(
          userDid: profile.did,
          isBlocked: viewer.blocked,
        );
      }

      // A full load (including Retry after a session reset cleared both
      // feeds) starts comments and likes over: load them now if their tab
      // is showing, otherwise lazily on the next switch to it.
      final tab = _effectiveTab(profileProvider);
      _commentsLoadedOnce = tab == 1;
      if (_commentsLoadedOnce) {
        unawaited(profileProvider.loadComments(refresh: true));
      }
      _likesLoadedOnce = tab == 2;
      if (_likesLoadedOnce) {
        unawaited(profileProvider.loadLikes(refresh: true));
      }

      await profileProvider.loadPosts(refresh: true);
    }
  }

  void _showMenuSheet(BuildContext context) {
    AppSheet.show<void>(
      context: context,
      builder: (sheetContext) {
        final sheetPalette = sheetContext.palette;
        return AppSheet(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (context.read<SavesProvider?>() != null) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.bookmark_border,
                    color: sheetPalette.textSecondary,
                  ),
                  title: const Text('Saved'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    context.push('/saved');
                  },
                ),
                Divider(color: sheetPalette.hairline, height: 1),
              ],
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: LucideGlyph(
                  LucidePaths.settings,
                  color: sheetPalette.textSecondary,
                ),
                title: Text(
                  'Settings',
                  style: TextStyle(
                    color: sheetPalette.textPrimary,
                    fontSize: 16,
                  ),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  context.push('/settings');
                },
              ),
              Divider(color: sheetPalette.hairline, height: 1),
              // View EULA
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: LucideGlyph(
                  LucidePaths.fileText,
                  color: sheetPalette.textSecondary,
                ),
                title: Text(
                  'End User License Agreement',
                  style: TextStyle(
                    color: sheetPalette.textPrimary,
                    fontSize: 16,
                  ),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  context.push('/eula?viewOnly=true');
                },
              ),
              Divider(color: sheetPalette.hairline, height: 1),
              // View Community Guidelines
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: LucideGlyph(
                  LucidePaths.users,
                  color: sheetPalette.textSecondary,
                ),
                title: Text(
                  'Community Guidelines',
                  style: TextStyle(
                    color: sheetPalette.textPrimary,
                    fontSize: 16,
                  ),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  context.push('/community-guidelines?viewOnly=true');
                },
              ),
              Divider(color: sheetPalette.hairline, height: 1),
              // Sign out option
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: LucideGlyph(
                  LucidePaths.logOut,
                  color: sheetPalette.error,
                ),
                title: Text(
                  'Sign Out',
                  style: TextStyle(color: sheetPalette.error, fontSize: 16),
                ),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await _handleSignOut();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _handleSignOut() async {
    final authProvider = context.read<AuthProvider>();
    await authProvider.signOut();

    // Check mounted after async gap
    if (!mounted) {
      return;
    }

    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (authProvider.isAuthenticated) {
      messenger.showSnackBar(
        appSnackBar(
          "Couldn't sign out. Please try again.",
          kind: SnackBarKind.error,
          action: SnackBarAction(label: 'Retry', onPressed: _handleSignOut),
        ),
      );
      return;
    }

    // A link held during the sign-out opens when it finishes; let the router
    // settle first and leave for /login only if this screen still shows.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !(ModalRoute.isCurrentOf(context) ?? false)) {
      return;
    }
    context.go('/login');
  }

  void _navigateToEditProfile(BuildContext context, UserProfile profile) {
    // The pushed route sits outside this screen's subtree, so hand it the
    // owning provider explicitly: saving refreshes this screen's header.
    final profileProvider = context.read<UserProfileProvider>();
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (context) => ChangeNotifierProvider<UserProfileProvider>.value(
          value: profileProvider,
          child: EditProfileScreen(profile: profile),
        ),
      ),
    );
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
    final content = _buildContent(context);
    // The shell's own profile tab (no actor) is handled by MainShellScreen's
    // PopScope, which assumes tab content installs none.
    if (widget.actor == null) {
      return content;
    }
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
      child: content,
    );
  }

  Widget _buildContent(BuildContext context) {
    final palette = context.palette;
    final authProvider = context.watch<AuthProvider>();
    final profileProvider = context.watch<UserProfileProvider>();
    final activeTab = _effectiveTab(profileProvider);

    // If no actor specified and not authenticated, show sign-in prompt
    if (widget.actor == null && !authProvider.isAuthenticated) {
      return _buildSignInPrompt(context);
    }

    // Show loading state
    if (profileProvider.isLoadingProfile && profileProvider.profile == null) {
      return Scaffold(
        backgroundColor: palette.canvas,
        appBar: _buildAppBar(context, null),
        body: const FullScreenLoading(),
      );
    }

    // Show error state
    if (profileProvider.profileError != null &&
        profileProvider.profile == null) {
      // Only show sign out option for own profile (no actor param)
      // This prevents users from being trapped with a misconfigured profile
      final isOwnProfile = widget.actor == null;

      return Scaffold(
        backgroundColor: palette.canvas,
        appBar: _buildAppBar(context, null),
        body: FullScreenError(
          title: 'Failed to load profile',
          message: profileProvider.profileError!,
          onRetry: () => _loadProfile(forceRefresh: true),
          secondaryActionLabel: isOwnProfile ? 'Sign Out' : null,
          onSecondaryAction: isOwnProfile ? _handleSignOut : null,
          secondaryActionDestructive: true,
        ),
      );
    }

    // Header height derived from the toolbar, banner overhang, and text
    // scale so the banner/avatar/DID land identically on all screens.
    // SliverAppBar adds the status-bar inset to this itself.
    final expandedHeight = ProfileHeader.expandedHeightFor(context);

    final profile = profileProvider.profile;

    final saves = activeTab == 3 ? context.watch<SavesProvider>() : null;
    if (saves != null) {
      _scheduleViewportFillCheck(
        isLoading: saves.loading,
        isLoadingMore: false,
        hasMore: saves.hasMore,
        loadMoreError: saves.message,
      );
    }
    final tabBar = Container(
      color: palette.canvas,
      child: _ProfileTabBar(
        filterMenu: _filterMenu,
        pages: _pages,
        selectedIndex: activeTab,
        showPrivateTabs: profileProvider.isOwnProfile,
        onTabChanged: (index) {
          _onTabChanged(index);
          if (MediaQuery.disableAnimationsOf(context)) {
            _pages.jumpToPage(index);
          } else {
            _pages.animateToPage(
              index,
              duration: AppMotion.page,
              curve: Curves.easeInOut,
            );
          }
        },
        likesFilter: profileProvider.likesFilter,
        onLikesFilterChanged: profileProvider.setLikesFilter,
        savesFilter: LikesFilter.values.byName(saves?.filter ?? 'all'),
        onSavesFilterChanged: (filter) =>
            _saved.currentState?.selectFilter(filter.wireValue),
      ),
    );

    final page = Scaffold(
      backgroundColor: palette.canvas,
      body: RefreshIndicator(
        // The list's overscroll passes through the pager and outer header.
        notificationPredicate: (notification) {
          if (notification.metrics.axis != Axis.vertical) {
            return false;
          }
          // MenuAnchor follows the horizontal strip, not the profile below it.
          if (notification is ScrollUpdateNotification && _filterMenu.isOpen) {
            _filterMenu.close();
          }
          return notification.depth == 2;
        },
        color: palette.accent,
        backgroundColor: palette.surface,
        onRefresh: () async {
          final actor = widget.actor ?? authProvider.did;
          if (actor != null) {
            await profileProvider.loadProfile(actor, forceRefresh: true);
            if (!mounted) {
              return;
            }
            // Refresh the active tab content, as of after the profile load.
            final tab = _effectiveTab(profileProvider);
            if (tab == 0) {
              await profileProvider.loadPosts(refresh: true);
            } else if (tab == 1) {
              await profileProvider.loadComments(refresh: true);
            } else if (tab == 2) {
              await profileProvider.loadLikes(refresh: true);
            } else if (tab == 3) {
              await _saved.currentState?.refresh();
            }
          }
        },
        child: NestedScrollView(
          key: _nested,
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          headerSliverBuilder: (context, _) => [
            // Collapsing app bar with profile header and frosted glass effect
            SliverAppBar(
              backgroundColor: Colors.transparent,
              foregroundColor: palette.textPrimary,
              expandedHeight: expandedHeight,
              // Not pinned: the top bar scrolls away and the tab bar pins
              // under the status bar instead.
              stretch: true,
              leading: widget.actor != null
                  ? IconButton(icon: const BackIcon(), onPressed: _goBack)
                  : null,
              automaticallyImplyLeading: widget.actor != null,
              actions: [
                if (profileProvider.isOwnProfile && profile != null)
                  IconButton(
                    icon: const LucideGlyph(LucidePaths.pencil, size: 18),
                    onPressed: () => _navigateToEditProfile(context, profile),
                    tooltip: 'Edit Profile',
                  ),
                // Anyone who can see a profile can share it; editing and the
                // menu act on the viewer's own account.
                if (profile != null)
                  ShareButton(
                    url: WebLinkBuilder.current().profile(
                      did: profile.did,
                      handle: profile.handle,
                    ),
                    useIconButton: true,
                    color: palette.textPrimary,
                    tooltip: 'Share Profile',
                  ),
                if (profileProvider.isOwnProfile)
                  IconButton(
                    icon: const Icon(Icons.menu),
                    onPressed: () => _showMenuSheet(context),
                    tooltip: 'Menu',
                  ),
              ],
              flexibleSpace: LayoutBuilder(
                builder: (context, constraints) {
                  // Calculate collapse progress (0 = expanded, 1 = collapsed).
                  // The upper bound is the sliver's real max extent, which
                  // includes the status-bar inset SliverAppBar adds on top
                  // of expandedHeight.
                  final collapsedHeight = ProfileHeader.collapsedExtentFor(
                    context,
                  );
                  final maxExtent = ProfileHeader.maxExtentFor(context);
                  final currentHeight = constraints.maxHeight;
                  final collapseProgress =
                      1 -
                      ((currentHeight - collapsedHeight) /
                              (maxExtent - collapsedHeight))
                          .clamp(0.0, 1.0);

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      // Profile header background (parallax effect)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: ProfileHeader(profile: profileProvider.profile),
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
                    ],
                  );
                },
              ),
            ),
            // Bio, stats, and join date as normal scroll content so they
            // are never clipped by the collapsing header
            SliverToBoxAdapter(
              child: ProfileDetails(profile: profileProvider.profile),
            ),
            // Tab bar header, pinned under the status bar. Over the last
            // status-bar-inset pixels before it reaches the top, it grows
            // background-colored space above the strip, so the strip stops
            // at the inset line and its labels never sit under the status
            // bar, without adding a gap at rest.
            SliverLayoutBuilder(
              builder: (context, constraints) {
                final statusBarInset = MediaQuery.paddingOf(context).top;
                final distanceToTop = constraints.scrollOffset > 0
                    ? 0.0
                    : constraints.viewportMainAxisExtent -
                          constraints.remainingPaintExtent;
                return SliverOverlapAbsorber(
                  handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                    context,
                  ),
                  sliver: SliverPersistentHeader(
                    pinned: true,
                    delegate: _ProfileTabBarDelegate(
                      topSpace: (statusBarInset - distanceToTop).clamp(
                        0.0,
                        statusBarInset,
                      ),
                      child: tabBar,
                    ),
                  ),
                );
              },
            ),
          ],
          body: NotificationListener<ScrollEndNotification>(
            onNotification: (notification) {
              // Like the home feed, commit swipes only once the page settles.
              if (notification.metrics case PageMetrics(:final page?)
                  when notification.depth == 0) {
                _onTabChanged(page.round());
              }
              return false;
            },
            child: PageView.builder(
              key: ValueKey(profileProvider.isOwnProfile),
              controller: _pages,
              dragStartBehavior: DragStartBehavior.down,
              itemCount: profileProvider.isOwnProfile ? 4 : 2,
              itemBuilder: (context, index) {
                final pending =
                    (index == 1 && !_commentsLoadedOnce) ||
                    (index == 2 && !_likesLoadedOnce);
                if (pending) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (context.mounted) {
                      _ensureTabLoaded(index);
                    }
                  });
                }
                return NotificationListener<ScrollUpdateNotification>(
                  onNotification: (notification) {
                    if (notification.depth == 0 &&
                        index == activeTab &&
                        notification.metrics.extentAfter <
                            notification.metrics.viewportDimension *
                                kPaginationPrefetchViewports) {
                      _loadMoreForActiveTab();
                    }
                    return false;
                  },
                  child: CustomScrollView(
                    controller: PrimaryScrollController.of(context),
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverOverlapInjector(
                        handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                          context,
                        ),
                      ),
                      if (pending)
                        const SliverFillRemaining(child: FullScreenLoading())
                      else
                        switch (index) {
                          0 => _buildPostsList(profileProvider),
                          1 => _buildCommentsList(profileProvider),
                          2 => _buildLikesList(profileProvider),
                          _ => SavedScreen.profileSliver(key: _saved),
                        },
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    return StatusBarOverlay.overScrollingBanner(
      controller: _scrollController,
      expandedHeight: expandedHeight,
      child: page,
    );
  }

  AppBar _buildAppBar(BuildContext context, String? title) {
    final palette = context.palette;
    return AppBar(
      backgroundColor: palette.canvas,
      foregroundColor: palette.textPrimary,
      title: Text(title ?? 'Profile'),
      leading: widget.actor != null
          ? IconButton(icon: const BackIcon(), onPressed: _goBack)
          : null,
      automaticallyImplyLeading: widget.actor != null,
    );
  }

  Widget _buildSignInPrompt(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        foregroundColor: palette.textPrimary,
        title: const Text('Profile'),
        automaticallyImplyLeading: false,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.person, size: 64, color: palette.accent),
              const SizedBox(height: 24),
              Text(
                'Profile',
                style: TextStyle(
                  fontSize: 28,
                  color: palette.textPrimary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Sign in to view your profile',
                style: TextStyle(fontSize: 16, color: palette.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 48),
              PrimaryButton(
                title: 'Sign in',
                onPressed: () => context.go('/login'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPostsList(UserProfileProvider profileProvider) {
    final palette = context.palette;
    final postsState = profileProvider.postsState;

    // Loading state for posts
    if (postsState.isLoading && postsState.posts.isEmpty) {
      return SliverFillRemaining(
        child: Center(child: CircularProgressIndicator(color: palette.accent)),
      );
    }

    // Error state for posts — only while there is nothing to read. With
    // posts on screen the same failure (a pull-to-refresh that failed)
    // goes to the footer below instead of blanking the tab.
    if (postsState.error != null && postsState.posts.isEmpty) {
      return SliverFillRemaining(
        child: Center(
          child: InlineError(
            message: postsState.error!,
            onRetry: () => profileProvider.retryPosts(),
          ),
        ),
      );
    }

    _scheduleViewportFillCheck(
      isLoading: postsState.isLoading,
      isLoadingMore: postsState.isLoadingMore,
      hasMore: postsState.hasMore,
      loadMoreError: postsState.loadMoreError,
    );

    // Posts list. Pagination failures show in the footer via
    // loadMoreError; a failed refresh shows there too, via refreshError.
    return PaginatedSliverList<FeedViewPost>(
      items: postsState.posts,
      isLoadingMore: postsState.isLoadingMore,
      hasMore: postsState.hasMore,
      loadMoreError: postsState.loadMoreError,
      refreshError: postsState.posts.isEmpty ? null : postsState.error,
      onRetryRefresh: () => profileProvider.retryPosts(),
      onRetryLoadMore: profileProvider.retryLoadMorePosts,
      idOf: (feedViewPost) => feedViewPost.post.uri,
      footerKey: const ValueKey<String>('profile_posts_footer'),
      emptyWidget: const FeedEmptyState(
        icon: Icons.forum,
        title: 'No posts yet',
      ),
      itemBuilder: (context, feedViewPost, index) {
        final tombstone = feedViewPost.tombstone;
        final postCard = tombstone != null
            ? PostTombstoneCard(
                tombstone: tombstone,
                sessionStamp: profileProvider.postsSessionStamp,
                communityDid: feedViewPost.post.community.did,
              )
            : PostCard(
                post: feedViewPost,
                sessionStamp: profileProvider.postsSessionStamp,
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

  Widget _buildCommentsList(UserProfileProvider profileProvider) {
    final palette = context.palette;
    final commentsState = profileProvider.commentsState;

    // Loading state for comments
    if (commentsState.isLoading && commentsState.comments.isEmpty) {
      return SliverFillRemaining(
        child: Center(child: CircularProgressIndicator(color: palette.accent)),
      );
    }

    // Error state for comments
    if (commentsState.error != null && commentsState.comments.isEmpty) {
      return SliverFillRemaining(
        child: Center(
          child: InlineError(
            message: commentsState.error!,
            onRetry: () => profileProvider.retryComments(),
          ),
        ),
      );
    }

    _scheduleViewportFillCheck(
      isLoading: commentsState.isLoading,
      isLoadingMore: commentsState.isLoadingMore,
      hasMore: commentsState.hasMore,
      loadMoreError: commentsState.loadMoreError,
    );

    // Comments list — same footer/error split as the posts tab.
    return PaginatedSliverList<CommentView>(
      items: commentsState.comments,
      isLoadingMore: commentsState.isLoadingMore,
      hasMore: commentsState.hasMore,
      loadMoreError: commentsState.loadMoreError,
      refreshError: commentsState.comments.isEmpty ? null : commentsState.error,
      onRetryRefresh: () => profileProvider.retryComments(),
      onRetryLoadMore: profileProvider.retryLoadMoreComments,
      idOf: (comment) => comment.uri,
      footerKey: const ValueKey<String>('profile_comments_footer'),
      emptyWidget: const FeedEmptyState(
        icon: Icons.chat_bubble,
        title: 'No comments yet',
      ),
      itemBuilder: (context, comment, index) {
        final commentCard = _ProfileCommentCard(comment: comment);

        // Constrain width on tablets for better readability
        if (ResponsiveUtils.isTablet(context)) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: ResponsiveUtils.maxContentWidth,
              ),
              child: commentCard,
            ),
          );
        }
        return commentCard;
      },
    );
  }

  static String _likesEmptyText(LikesFilter filter) => switch (filter) {
    LikesFilter.all => 'No likes yet',
    LikesFilter.posts => 'No liked posts yet',
    LikesFilter.comments => 'No liked comments yet',
  };

  Widget _buildLikesList(UserProfileProvider profileProvider) {
    final palette = context.palette;
    final likesState = profileProvider.likesState;

    if (likesState.isLoading && likesState.items.isEmpty) {
      return SliverFillRemaining(
        child: Center(child: CircularProgressIndicator(color: palette.accent)),
      );
    }

    if (likesState.error != null && likesState.items.isEmpty) {
      return SliverFillRemaining(
        child: Center(
          child: InlineError(
            message: likesState.error!,
            onRetry: () => profileProvider.retryLikes(),
          ),
        ),
      );
    }

    _scheduleViewportFillCheck(
      isLoading: likesState.isLoading,
      isLoadingMore: likesState.isLoadingMore,
      hasMore: likesState.hasMore,
      loadMoreError: likesState.loadMoreError,
    );

    // With nothing on screen yet (empty pages whose cursor leads on), the
    // next page's failure or progress replaces the empty text: the list
    // footer only shows below loaded rows.
    if (likesState.items.isEmpty) {
      final loadMoreError = likesState.loadMoreError;
      if (loadMoreError != null) {
        return SliverFillRemaining(
          child: Center(
            child: InlineError(
              message: loadMoreError,
              onRetry: profileProvider.retryLoadMoreLikes,
            ),
          ),
        );
      }
      if (likesState.isLoadingMore || likesState.hasMore) {
        return SliverFillRemaining(
          child: Center(
            child: CircularProgressIndicator(color: palette.accent),
          ),
        );
      }
    }

    // Same footer/error split as the posts tab.
    return PaginatedSliverList<LikedItem>(
      items: likesState.items,
      isLoadingMore: likesState.isLoadingMore,
      hasMore: likesState.hasMore,
      loadMoreError: likesState.loadMoreError,
      refreshError: likesState.items.isEmpty ? null : likesState.error,
      onRetryRefresh: () => profileProvider.retryLikes(),
      onRetryLoadMore: profileProvider.retryLoadMoreLikes,
      idOf: (item) => item.uri,
      footerKey: const ValueKey<String>('profile_likes_footer'),
      emptyWidget: FeedEmptyState(
        icon: Icons.favorite,
        title: _likesEmptyText(profileProvider.likesFilter),
      ),
      itemBuilder: (context, item, index) {
        final card = switch (item) {
          LikedPost(:final feedViewPost) => switch (feedViewPost.tombstone) {
            final tombstone? => PostTombstoneCard(
              tombstone: tombstone,
              sessionStamp: profileProvider.likesSessionStamp,
              communityDid: feedViewPost.post.community.did,
            ),
            null => PostCard(
              post: feedViewPost,
              sessionStamp: profileProvider.likesSessionStamp,
            ),
          },
          LikedComment(:final comment, :final post) => _ProfileCommentCard(
            comment: comment,
            parentPost: post,
          ),
        };

        // Constrain width on tablets for better readability
        if (ResponsiveUtils.isTablet(context)) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: ResponsiveUtils.maxContentWidth,
              ),
              child: card,
            ),
          );
        }
        return card;
      },
    );
  }
}

/// Tab bar for profile content with icons
class _ProfileTabBar extends StatefulWidget {
  const _ProfileTabBar({
    required this.filterMenu,
    required this.pages,
    required this.selectedIndex,
    required this.showPrivateTabs,
    required this.onTabChanged,
    required this.likesFilter,
    required this.onLikesFilterChanged,
    required this.savesFilter,
    required this.onSavesFilterChanged,
  });

  final MenuController filterMenu;
  final PageController pages;
  final int selectedIndex;

  final bool showPrivateTabs;
  final ValueChanged<int> onTabChanged;
  final LikesFilter likesFilter;
  final ValueChanged<LikesFilter> onLikesFilterChanged;
  final LikesFilter savesFilter;
  final ValueChanged<LikesFilter> onSavesFilterChanged;

  @override
  State<_ProfileTabBar> createState() => _ProfileTabBarState();
}

class _ProfileTabBarState extends State<_ProfileTabBar> {
  final _strip = GlobalKey();
  final _anchors = List.generate(4, (_) => GlobalKey());

  @override
  Widget build(BuildContext context) {
    final _ProfileTabBar(
      :pages,
      :selectedIndex,
      :showPrivateTabs,
      :onTabChanged,
    ) = widget;
    final palette = context.palette;
    return Container(
      key: const ValueKey('profile_tab_bar'),
      height: 49, // 48 of content plus the 1px bottom border
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final publicTabWidth = showPrivateTabs
              ? null
              : constraints.maxWidth / 2;
          final row = CustomPaint(
            foregroundPainter: _ProfileUnderline(
              _strip,
              _anchors,
              pages,
              selectedIndex,
              palette.accent,
              showPrivateTabs: showPrivateTabs,
            ),
            child: Row(
              key: _strip,
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                SizedBox(
                  width: publicTabWidth,
                  child: _TabItem(
                    anchor: _anchors[0],
                    padding: showPrivateTabs
                        ? const EdgeInsetsDirectional.only(
                            start: AppSpacing.md,
                            end: AppSpacing.xl,
                          )
                        : const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                    label: 'Posts',
                    icon: Icons.grid_view,
                    isSelected: selectedIndex == 0,
                    onTap: () => onTabChanged(0),
                  ),
                ),
                SizedBox(
                  width: publicTabWidth,
                  child: _TabItem(
                    anchor: _anchors[1],
                    padding: EdgeInsets.symmetric(
                      horizontal: showPrivateTabs
                          ? AppSpacing.xl
                          : AppSpacing.lg,
                    ),
                    label: 'Comments',
                    icon: Icons.chat_bubble_outline,
                    isSelected: selectedIndex == 1,
                    onTap: () => onTabChanged(1),
                  ),
                ),
                if (showPrivateTabs) ...[
                  _TabItem(
                    anchor: _anchors[2],
                    padding: const EdgeInsetsDirectional.only(
                      start: AppSpacing.xl,
                    ),
                    label: 'Likes',
                    lucidePaths: LucidePaths.heart,
                    isSelected: selectedIndex == 2,
                    onTap: () => onTabChanged(2),
                    trailing: _ProfileFilterMenu(
                      controller: widget.filterMenu,
                      forSaves: false,
                      selected: widget.likesFilter,
                      onSelected: widget.onLikesFilterChanged,
                    ),
                  ),
                  _TabItem(
                    anchor: _anchors[3],
                    padding: EdgeInsets.zero,
                    label: 'Saves',
                    icon: Icons.bookmark_border,
                    isSelected: selectedIndex == 3,
                    onTap: () => onTabChanged(3),
                    trailing: _ProfileFilterMenu(
                      controller: widget.filterMenu,
                      forSaves: true,
                      selected: widget.savesFilter,
                      onSelected: widget.onSavesFilterChanged,
                    ),
                  ),
                ],
              ],
            ),
          );
          if (!showPrivateTabs) {
            return row;
          }
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: row,
            ),
          );
        },
      ),
    );
  }
}

/// Measure after layout so the line follows the icon and text, excluding the
/// filter button, at any text scale and scroll offset.
class _ProfileUnderline extends CustomPainter {
  _ProfileUnderline(
    this.strip,
    this.anchors,
    this.pages,
    this.selectedIndex,
    this.color, {
    required this.showPrivateTabs,
  }) : super(repaint: pages);

  final GlobalKey strip;
  final List<GlobalKey> anchors;
  final PageController pages;
  final int selectedIndex;
  final bool showPrivateTabs;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final page =
        ((pages.positions.length == 1 ? pages.page : null) ??
                selectedIndex.toDouble())
            .clamp(0.0, showPrivateTabs ? 3.0 : 1.0);
    final row = strip.currentContext!.findRenderObject()!;
    Rect bounds(int index) {
      final box =
          anchors[index].currentContext!.findRenderObject()! as RenderBox;
      return box.localToGlobal(Offset.zero, ancestor: row) & box.size;
    }

    final line = Rect.lerp(
      bounds(page.floor()),
      bounds(page.ceil()),
      page % 1,
    )!;
    canvas.drawRRect(
      RRect.fromRectAndRadius(line, const Radius.circular(2)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_ProfileUnderline old) =>
      old.selectedIndex != selectedIndex ||
      old.color != color ||
      old.showPrivateTabs != showPrivateTabs;
}

class _TabItem extends StatefulWidget {
  const _TabItem({
    required this.anchor,
    required this.padding,
    required this.label,
    this.icon,
    this.lucidePaths,
    required this.isSelected,
    required this.onTap,
    this.trailing,
  });

  final Key anchor;
  final EdgeInsetsGeometry padding;
  final String label;
  final IconData? icon;

  /// Lucide glyph drawn instead of [icon], to match the vote heart.
  final List<String>? lucidePaths;
  final bool isSelected;
  final VoidCallback onTap;

  /// Shown right of the label; it handles its own taps.
  final Widget? trailing;

  @override
  State<_TabItem> createState() => _TabItemState();
}

class _TabItemState extends State<_TabItem> {
  @override
  void didUpdateWidget(_TabItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isSelected && !oldWidget.isSelected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.isSelected) {
          return;
        }
        // Only move the strip, never the profile's vertical scroll position.
        Scrollable.maybeOf(
          context,
          axis: Axis.horizontal,
        )?.position.ensureVisible(
          context.findRenderObject()!,
          alignment: 0.5,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final _TabItem(
      :label,
      :icon,
      :lucidePaths,
      :isSelected,
      :onTap,
      :trailing,
    ) = widget;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: widget.padding,
        alignment: Alignment.center,
        // The underline spans the icon and label. A trailing control (the
        // Likes filter) sits beside them in its own full-height hit area.
        // The label shrinks and ellipsizes so large text never overflows
        // the cell, keeping the trailing control at full size.
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (lucidePaths case final paths?)
                          LucideGlyph(
                            paths,
                            size: 16,
                            color: isSelected
                                ? palette.textPrimary
                                : palette.textSecondary,
                          )
                        else if (icon != null)
                          Icon(
                            icon,
                            size: 16,
                            color: isSelected
                                ? palette.textPrimary
                                : palette.textSecondary,
                          ),
                        if (icon != null || lucidePaths != null)
                          const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            softWrap: false,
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
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SizedBox(key: widget.anchor, height: 3),
                  ],
                ),
              ),
            ),
            // The filter occupies the same gap as two 24px tab insets.
            // Keep that space when inactive so Saves never moves away.
            if (trailing != null)
              SizedBox.square(
                dimension: kMinInteractiveDimension,
                child: isSelected ? trailing : null,
              ),
          ],
        ),
      ),
    );
  }
}

/// The private tabs' All / Posts / Comments menu; the glyph turns the primary
/// color while a filter narrows the list.
///
/// A MenuAnchor rather than a PopupMenuButton: it has no modal barrier and
/// closes when the profile scrolls.
class _ProfileFilterMenu extends StatelessWidget {
  const _ProfileFilterMenu({
    required this.controller,
    required this.forSaves,
    required this.selected,
    required this.onSelected,
  });

  final MenuController controller;
  final bool forSaves;
  final LikesFilter selected;
  final ValueChanged<LikesFilter> onSelected;

  /// The same icons the profile tabs use, so each filter reads at a glance.
  Widget _icon(LikesFilter filter, Color color) => switch (filter) {
    LikesFilter.all when forSaves => Icon(
      Icons.bookmark_border,
      size: 18,
      color: color,
    ),
    LikesFilter.all => LucideGlyph(LucidePaths.heart, size: 18, color: color),
    LikesFilter.posts => Icon(Icons.grid_view, size: 18, color: color),
    LikesFilter.comments => Icon(
      Icons.chat_bubble_outline,
      size: 18,
      color: color,
    ),
  };

  static String _label(LikesFilter filter) => switch (filter) {
    LikesFilter.all => 'All',
    LikesFilter.posts => 'Posts',
    LikesFilter.comments => 'Comments',
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = MenuTheme.of(context).style;
    return MenuAnchor(
      controller: controller,
      // reservedPadding limits the panel width but still allows the panel
      // to touch the screen edge. Give the visible surface its own margin.
      style: const MenuStyle(
        backgroundColor: WidgetStatePropertyAll(Colors.transparent),
        elevation: WidgetStatePropertyAll(0),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder()),
        padding: WidgetStatePropertyAll(EdgeInsets.zero),
      ),
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        Padding(
          padding: const EdgeInsetsDirectional.only(
            end: AppSpacing.contentInset,
          ),
          child: Material(
            color: style?.backgroundColor?.resolve(const {}),
            surfaceTintColor: style?.surfaceTintColor?.resolve(const {}),
            elevation: style?.elevation?.resolve(const {}) ?? 0,
            shape: style?.shape?.resolve(const {}),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final filter in LikesFilter.values)
                    AppMenuItem(
                      label: _label(filter),
                      selected: filter == selected,
                      leadingIcon: _icon(filter, palette.textSecondary),
                      onPressed: () => onSelected(filter),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: forSaves ? 'Filter saves' : 'Filter likes',
        child: Semantics(
          button: true,
          // No ink splash: the ripple made the menu feel slow to open.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () =>
                controller.isOpen ? controller.close() : controller.open(),
            // A 48x48 target (accessibility minimum) with the glyph drawn
            // near the label rather than centred in it.
            child: SizedBox(
              width: 48,
              height: 48,
              child: Align(
                alignment: const Alignment(-0.5, -0.2),
                child: LucideGlyph(
                  LucidePaths.listFilter,
                  size: 16,
                  color: selected == LikesFilter.all
                      ? palette.textSecondary
                      : palette.accent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Delegate for the pinned tab bar header: the 49px strip (48 of content
/// plus its 1px bottom border) with [topSpace]
/// of background-colored space above it.
class _ProfileTabBarDelegate extends SliverPersistentHeaderDelegate {
  _ProfileTabBarDelegate({required this.topSpace, required this.child});

  final double topSpace;
  final Widget child;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return ColoredBox(
      color: context.palette.canvas,
      child: Padding(
        padding: EdgeInsets.only(top: topSpace),
        child: child,
      ),
    );
  }

  @override
  double get maxExtent => 49 + topSpace;

  @override
  double get minExtent => 49 + topSpace;

  @override
  bool shouldRebuild(covariant _ProfileTabBarDelegate oldDelegate) {
    return topSpace != oldDelegate.topSpace || child != oldDelegate.child;
  }
}

/// A simplified comment card for the profile Comments and Likes lists
///
/// Displays a flat comment without threading since these are shown in
/// a profile context without parent/child relationships visible.
class _ProfileCommentCard extends StatelessWidget {
  const _ProfileCommentCard({required this.comment, this.parentPost});

  final CommentView comment;

  /// The comment's root post, when the list has its view (liked comments);
  /// it gives the card's Share its permalink context.
  final PostView? parentPost;

  @override
  Widget build(BuildContext context) {
    final profileProvider = context.read<UserProfileProvider>();

    return CommentCard(
      comment: comment,
      parentPost: parentPost,
      // A profile list has no thread to trace.
      showThreadLine: false,
      // A profile's comment list offers no admin tools.
      sessionStamp: null,
      onTap: () {
        // Open the parent post's thread, scrolled to and highlighting this
        // comment. The post is cold-loaded by URI (no FeedViewPost here).
        final encodedPost = Uri.encodeComponent(comment.post.uri);
        final encodedComment = Uri.encodeQueryComponent(comment.uri);
        context.push('/post/$encodedPost?comment=$encodedComment');
      },
      onDelete: (commentUri) async {
        await profileProvider.deleteComment(commentUri: commentUri);
      },
      onEdit: (comment) => _openEditComment(context, profileProvider, comment),
    );
  }

  /// Open the edit screen for the viewer's own [comment]; the profile
  /// provider patches its list on save. A failed save shows an error and
  /// rethrows so the composer stays open.
  void _openEditComment(
    BuildContext context,
    UserProfileProvider profileProvider,
    CommentView comment,
  ) {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReplyScreen(
          editing: comment,
          onSubmit: (content, facets, _, {required isNsfw}) async {
            try {
              await profileProvider.updateComment(
                comment: comment,
                content: content,
                facets: facets,
                isNsfw: isNsfw,
              );
            } on Exception catch (e) {
              if (messenger.mounted) {
                messenger.showSnackBar(
                  appSnackBar(
                    ErrorMessage.updateComment(e),
                    kind: SnackBarKind.error,
                  ),
                );
              }
              rethrow;
            }
          },
        ),
      ),
    );
  }
}
