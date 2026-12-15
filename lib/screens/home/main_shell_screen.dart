import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../constants/app_motion.dart';
import '../../constants/app_theme.dart';
import '../../constants/app_typography.dart';
import '../../models/bluesky_profile_import.dart';
import '../../providers/auth_provider.dart';
import '../../providers/bluesky_profile_import_offer_provider.dart';
import '../../providers/first_sign_in_provider.dart';
import '../../providers/unread_notification_count_provider.dart';
import '../../theme/coves_palette.dart';
import '../../utils/responsive_utils.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/bluesky_profile_import_dialog.dart';
import '../../widgets/icons/app_icons.dart';
import '../../widgets/sign_in_dialog.dart';
import '../../widgets/squish_on_press.dart';
import '../../widgets/verify_email_banner.dart';
import '../first_sign_in/first_sign_in_screen.dart';
import 'communities_screen.dart';
import 'create_post_screen.dart';
import 'feed_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';

class MainShellScreen extends StatefulWidget {
  const MainShellScreen({super.key});

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen> {
  int _selectedIndex = 0;
  final _feedScreenKey = GlobalKey<FeedScreenState>();

  /// Tab index of the home feed in the IndexedStack.
  static const int _homeTabIndex = 0;

  /// Tab index of the Create Post composer in the IndexedStack.
  static const int _createTabIndex = 2;

  /// Tabs that have been shown at least once. A tab is built on first visit
  /// and then kept alive in the IndexedStack, so the Communities and Profile
  /// tabs don't fire their requests at startup, competing with the feed the
  /// user is actually looking at.
  final Set<int> _visitedTabs = {0};

  late final BlueskyProfileImportOfferProvider _importOfferProvider;

  /// Whether a post-frame callback is already queued to show the offer.
  bool _isImportOfferScheduled = false;

  late final FirstSignInProvider _firstSignInProvider;

  /// Whether a post-frame callback is already queued to show the
  /// first-sign-in flow.
  bool _isFirstSignInScheduled = false;

  @override
  void initState() {
    super.initState();
    _importOfferProvider = context.read<BlueskyProfileImportOfferProvider>();
    _firstSignInProvider = context.read<FirstSignInProvider>();
    _importOfferProvider
      ..addListener(_onImportOfferChanged)
      ..addListener(_onFirstSignInChanged);
    _firstSignInProvider.addListener(_onFirstSignInChanged);
    _onImportOfferChanged();
    _onFirstSignInChanged();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Depending on ModalRoute rebuilds this state when a covering route pops,
    // so an offer held back while the shell was covered is presented then.
    ModalRoute.of(context);
    _onImportOfferChanged();
    _onFirstSignInChanged();
  }

  bool get _isShellRouteCurrent => ModalRoute.of(context)?.isCurrent ?? true;

  @override
  void dispose() {
    _importOfferProvider
      ..removeListener(_onImportOfferChanged)
      ..removeListener(_onFirstSignInChanged);
    _firstSignInProvider.removeListener(_onFirstSignInChanged);
    super.dispose();
  }

  /// The first-sign-in welcome flow waits until the Bluesky import offer check
  /// has settled, matching the web client (import offer first, then welcome).
  void _onFirstSignInChanged() {
    if (_firstSignInProvider.pendingFlow == null ||
        !_importOfferProvider.settled ||
        _isFirstSignInScheduled) {
      return;
    }
    _isFirstSignInScheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _showFirstSignIn())
      ..ensureVisualUpdate();
  }

  void _showFirstSignIn() {
    _isFirstSignInScheduled = false;
    final flow = _firstSignInProvider.pendingFlow;
    if (flow == null ||
        !mounted ||
        !_isShellRouteCurrent ||
        !_importOfferProvider.settled) {
      return;
    }
    _firstSignInProvider.markShown();
    unawaited(
      showDialog<void>(
        context: context,
        // A stray tap outside would end the flow for good and drop any
        // edits; close, Do this later and system back still finish it.
        barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: 0.65),
        builder: (_) => FirstSignInScreen(
          flow: flow,
          imported: _importOfferProvider.importedPreview,
        ),
      ),
    );
  }

  void _onImportOfferChanged() {
    if (_importOfferProvider.pendingChoices == null ||
        _isImportOfferScheduled) {
      return;
    }
    _isImportOfferScheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => unawaited(_showImportOffer()))
      ..ensureVisualUpdate();
  }

  Future<void> _showImportOffer() async {
    _isImportOfferScheduled = false;
    final choices = _importOfferProvider.pendingChoices;
    if (choices == null || !mounted || !_isShellRouteCurrent) {
      return;
    }
    final shownFor = _importOfferProvider.markShown();
    final messenger = ScaffoldMessenger.of(context);
    final imported = await showBlueskyProfileImportDialog(
      context,
      choices: choices,
      onImport: _importOfferProvider.importFields,
      onDecline: _importOfferProvider.decline,
      handle: context.read<AuthProvider>().handle,
    );
    ImportedBlueskyProfilePreview? preview;
    if (imported != null && imported.isNotEmpty) {
      String? displayName;
      String? bio;
      String? avatarUrl;
      String? bannerUrl;
      for (final choice in choices) {
        if (!imported.contains(choice.view.field)) {
          continue;
        }
        switch (choice.view.field) {
          case BlueskyProfileField.displayName:
            displayName = choice.view.bluesky;
          case BlueskyProfileField.description:
            bio = choice.view.bluesky;
          case BlueskyProfileField.avatar:
            avatarUrl = choice.view.blueskyImageUrl;
          case BlueskyProfileField.banner:
            bannerUrl = choice.view.blueskyImageUrl;
        }
      }
      preview = ImportedBlueskyProfilePreview(
        displayName: displayName,
        bio: bio,
        avatarUrl: avatarUrl,
        bannerUrl: bannerUrl,
      );
    }
    _importOfferProvider.markSettled(shownFor: shownFor, imported: preview);
    if (imported == null || !mounted) {
      return;
    }
    messenger.showSnackBar(
      appSnackBar(
        blueskyImportResultMessage(imported),
        kind: imported.isEmpty ? SnackBarKind.info : SnackBarKind.success,
      ),
    );
  }

  void _onItemTapped(int index) {
    // A guest cannot post: ask them to sign in and stay on the current tab,
    // which is where signing in from the prompt returns them.
    if (index == _createTabIndex &&
        !context.read<AuthProvider>().isAuthenticated) {
      unawaited(
        promptSignIn(context, message: 'You need to sign in to create posts.'),
      );
      return;
    }
    // If already on feed tab, scroll to top
    if (index == 0 && _selectedIndex == 0) {
      unawaited(context.read<UnreadNotificationCountProvider>().refresh());
      _feedScreenKey.currentState?.scrollToTop();
      return;
    }
    _selectTab(index);
  }

  void _onNavigateToFeed() {
    _selectTab(_homeTabIndex);
  }

  void _selectTab(int index) {
    unawaited(context.read<UnreadNotificationCountProvider>().refresh());
    setState(() {
      _selectedIndex = index;
      _visitedTabs.add(index);
    });
  }

  /// Returns [tab] once it has been visited, a placeholder before that.
  Widget _lazyTab(int index, Widget tab) {
    return _visitedTabs.contains(index) ? tab : const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final isTablet = ResponsiveUtils.isTablet(context);
    final palette = context.palette;
    final unreadCount = context.watch<UnreadNotificationCountProvider>().count;

    final body = IndexedStack(
      index: _selectedIndex,
      children: [
        _lazyTab(
          0,
          FeedScreen(
            key: _feedScreenKey,
            onSearchTap: () => context.push('/search'),
          ),
        ),
        _lazyTab(1, const CommunitiesScreen()),
        _lazyTab(
          _createTabIndex,
          CreatePostScreen(onNavigateToFeed: _onNavigateToFeed),
        ),
        _lazyTab(3, NotificationsScreen(isSelected: _selectedIndex == 3)),
        _lazyTab(4, const ProfileScreen()),
      ],
    );
    // Guard the magic constant: _createTabIndex couples this children list
    // and the "plus" nav item indices.
    assert(
      !_visitedTabs.contains(_createTabIndex) ||
          body.children[_createTabIndex] is CreatePostScreen,
      '_createTabIndex must point at CreatePostScreen in the IndexedStack',
    );

    // Feed has no AppBar and Profile's can scroll out of view. Keep the
    // fallback on this route so fullscreen viewers retain their own chrome.
    final bodyWithBanner = AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.systemUiOverlayStyleFor(Theme.of(context).brightness),
      child: Column(
        children: [
          Expanded(child: body),
          const VerifyEmailBanner(),
        ],
      ),
    );

    // Tablet layout: NavigationRail on the left
    if (isTablet) {
      return _wrapWithBackGuard(
        Scaffold(
          body: Row(
            children: [
              // Wrap NavigationRail in a colored container that extends to
              // status bar, preventing content from bleeding behind it
              Container(
                color: palette.canvas,
                child: SafeArea(
                  right: false,
                  bottom: false,
                  child: NavigationRail(
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: _onItemTapped,
                    backgroundColor: palette.canvas,
                    indicatorColor: palette.accent.withValues(alpha: 0.18),
                    labelType: NavigationRailLabelType.all,
                    destinations: [
                      NavigationRailDestination(
                        icon: AppIcon.homeSimple(color: palette.textMeta),
                        selectedIcon: AppIcon.homeSimple(color: palette.accent),
                        label: const Text('Home'),
                      ),
                      NavigationRailDestination(
                        icon: AppIcon.communities(color: palette.textMeta),
                        selectedIcon: AppIcon.communities(
                          color: palette.accent,
                        ),
                        label: const Text('Communities'),
                      ),
                      NavigationRailDestination(
                        icon: AppIcon.create(color: palette.textMeta),
                        selectedIcon: AppIcon.create(color: palette.accent),
                        label: const Text('Create'),
                      ),
                      NavigationRailDestination(
                        icon: _notificationIcon(
                          palette: palette,
                          color: palette.textMeta,
                          unreadCount: unreadCount,
                        ),
                        selectedIcon: _notificationIcon(
                          palette: palette,
                          color: palette.accent,
                          unreadCount: unreadCount,
                        ),
                        label: Semantics(
                          label: _notificationLabel(unreadCount),
                          excludeSemantics: true,
                          child: const Text('Notifications'),
                        ),
                      ),
                      NavigationRailDestination(
                        icon: AppIcon.personSimple(color: palette.textMeta),
                        selectedIcon: AppIcon.personSimple(
                          color: palette.accent,
                        ),
                        label: const Text('Me'),
                      ),
                    ],
                  ),
                ),
              ),
              VerticalDivider(width: 1, thickness: 1, color: palette.hairline),
              Expanded(child: bodyWithBanner),
            ],
          ),
        ),
      );
    }

    // Phone layout: Bottom navigation bar
    return _wrapWithBackGuard(
      Scaffold(
        body: bodyWithBanner,
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: palette.canvas,
            border: Border(
              top: BorderSide(color: palette.hairline, width: 0.5),
            ),
          ),
          child: SafeArea(
            child: SizedBox(
              height: 54,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildNavItem(palette, 0, 'home', 'Home'),
                  _buildNavItem(palette, 1, 'communities', 'Communities'),
                  _buildNavItem(palette, 2, 'plus', 'Create'),
                  _buildNavItem(
                    palette,
                    3,
                    'bell',
                    'Notifications',
                    unreadCount,
                  ),
                  _buildNavItem(palette, 4, 'person', 'Me'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Shell-level back handling.
  ///
  /// System back on any tab other than Home switches to the Home tab instead
  /// of leaving the shell. Back on Home behaves normally (backgrounds the app
  /// or pops the shell route). Routes pushed over the shell sit above this
  /// PopScope's route, so back pops them first. A composer draft stays alive
  /// in the IndexedStack when back leaves the Create tab.
  ///
  /// Assumes no tab content on the shell route has its own PopScope: a pop
  /// blocked by one would also switch to Home here.
  Widget _wrapWithBackGuard(Widget child) {
    return PopScope(
      canPop: _selectedIndex == _homeTabIndex,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _selectedIndex != _homeTabIndex) {
          _onNavigateToFeed();
        }
      },
      child: child,
    );
  }

  Widget _buildNavItem(
    CovesPalette palette,
    int index,
    String iconName,
    String label, [
    int unreadCount = 0,
  ]) {
    final isSelected = _selectedIndex == index;
    final color = isSelected ? palette.accent : palette.textMeta;

    return Expanded(
      child: Semantics(
        label: index == 3 ? _notificationLabel(unreadCount) : label,
        button: true,
        selected: isSelected,
        child: SquishOnPress(
          child: InkWell(
            onTap: () => _onItemTapped(index),
            child: Center(
              child: AnimatedContainer(
                duration: AppMotion.duration(context, AppMotion.selection),
                width: 48,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isSelected
                      ? palette.accent.withValues(alpha: 0.14)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: TweenAnimationBuilder<Color?>(
                  tween: ColorTween(end: color),
                  duration: AppMotion.duration(context, AppMotion.selection),
                  builder: (_, tint, _) =>
                      _navIcon(palette, iconName, tint ?? color, unreadCount),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _navIcon(
    CovesPalette palette,
    String iconName,
    Color color,
    int unreadCount,
  ) {
    return switch (iconName) {
      'home' => AppIcon.homeSimple(color: color),
      'communities' => AppIcon.communities(color: color),
      'plus' => AppIcon.create(color: color),
      'bell' => _notificationIcon(
        palette: palette,
        color: color,
        unreadCount: unreadCount,
      ),
      'person' => AppIcon.personSimple(color: color),
      _ => AppIcon.homeOutline(color: color),
    };
  }

  String _notificationLabel(int count) => count > 0
      ? 'Notifications, ${count > 99 ? '99+' : count} unread'
      : 'Notifications';

  Widget _notificationIcon({
    required CovesPalette palette,
    required Color color,
    required int unreadCount,
  }) {
    final badgeText = unreadCount > 99 ? '99+' : '$unreadCount';
    return SizedBox(
      width: 24,
      height: 24,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AppIcon.bellOutline(color: color),
          // The badge overlaps the bell's upper right, as on the web: its
          // left edge sits at the bell's centre for one digit and further
          // left for longer counts.
          if (unreadCount > 0)
            Positioned(
              top: -4,
              left: badgeText.length == 1 ? 12 : 8,
              child: ExcludeSemantics(
                child: Container(
                  height: 16,
                  constraints: const BoxConstraints(minWidth: 16),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: palette.accent,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: palette.canvas,
                      width: 1.5,
                      strokeAlign: BorderSide.strokeAlignOutside,
                    ),
                  ),
                  child: Text(
                    badgeText,
                    style: AppTypography.textTheme.labelSmall?.copyWith(
                      color: palette.onPrimary,
                      fontSize: 11,
                      height: 1,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
