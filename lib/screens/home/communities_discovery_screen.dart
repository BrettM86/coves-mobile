import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../constants/app_spacing.dart';
import '../../models/community.dart';
import '../../providers/auth_provider.dart';
import '../../providers/community_subscription_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/coves_api_service.dart';
import '../../services/viewer_state_hydrator.dart';
import '../../theme/coves_palette.dart';
import '../../utils/error_messages.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/community_chip.dart';
import '../../widgets/community_hero_card.dart';
import '../../widgets/community_list_tile.dart';
import '../../widgets/icons/lucide_icon_painter.dart';
import '../../widgets/icons/lucide_paths.dart';
import 'communities_see_all_screen.dart';
import 'global_search.dart';

/// Communities discovery screen with sectioned layout.
///
/// Shows three sections with differentiated visual treatments:
/// - "Your Communities" (authenticated only) — horizontal chip row for
/// quick access
/// - "Popular" — horizontal scrolling hero cards
/// - "Recently Created" — list tiles with join buttons
///
/// Includes a search bar, pull-to-refresh, and "See all" navigation.
class CommunitiesDiscoveryScreen extends StatefulWidget {
  const CommunitiesDiscoveryScreen({super.key});

  @override
  State<CommunitiesDiscoveryScreen> createState() =>
      _CommunitiesDiscoveryScreenState();
}

class _CommunitiesDiscoveryScreenState
    extends State<CommunitiesDiscoveryScreen> {
  (String?, String?, int)? _account;
  int _generation = 0;

  // Null until the first success. An empty list is a valid refresh fallback.
  List<CommunityView>? _subscribedCommunities;
  List<CommunityView>? _popularCommunities;
  List<CommunityView>? _newCommunities;

  // Loading state per section
  bool _isLoadingSubscribed = false;
  bool _isLoadingPopular = false;
  bool _isLoadingNew = false;

  // Per-section error fields to avoid race conditions between parallel loads
  String? _subscribedError;
  String? _popularError;
  String? _newError;

  // Shared app-wide API client (owned by main.dart) — do not dispose here
  late final CovesApiService _apiService;

  @override
  void initState() {
    super.initState();
    _apiService = context.read<CovesApiService>();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider>();
    final current = (
      auth.did,
      auth.session?.sessionId,
      auth.restoredSessionRecoveryCount,
    );
    if (_account == current) {
      return;
    }
    // These sections also supply offline search results. Never reuse a
    // previous viewer's subscriptions or accept their pending requests.
    _account = current;
    _generation++;
    _subscribedCommunities = _popularCommunities = _newCommunities = null;
    _subscribedError = _popularError = _newError = null;
    _isLoadingSubscribed = _isLoadingPopular = _isLoadingNew = false;
    unawaited(_loadAllSections());
  }

  // --- Data Loading ---

  Future<void> _loadAllSections() async {
    final generation = _generation;
    final isAuthenticated = context.read<AuthProvider>().isAuthenticated;
    // A retry can arrive while a different section is still loading.
    final refreshErrors = await Future.wait([
      if (isAuthenticated && !_isLoadingSubscribed) _loadSubscribed(),
      if (!_isLoadingPopular) _loadPopular(),
      if (!_isLoadingNew) _loadNew(),
    ]);
    if (mounted &&
        generation == _generation &&
        refreshErrors.nonNulls.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        appSnackBar(
          'Could not refresh all communities. Pull to retry.',
          kind: SnackBarKind.error,
        ),
      );
    }
  }

  /// Report first-load failures inline. Return refresh errors to show a
  /// single message while keeping each section's last successful result.
  Future<String?> _loadSection({
    required bool hasData,
    required int limit,
    String sort = 'popular',
    bool? subscribed,
    required void Function(List<CommunityView> communities) onSuccess,
    required void Function({required bool isLoading, String? error})
    onStateChange,
    required String fallbackError,
  }) async {
    final generation = _generation;
    final auth = context.read<AuthProvider>();
    bool stillCurrent() =>
        mounted &&
        generation == _generation &&
        (
              auth.did,
              auth.session?.sessionId,
              auth.restoredSessionRecoveryCount,
            ) ==
            _account;
    onStateChange(isLoading: true);
    final String error;
    try {
      final response = await _apiService.listCommunities(
        limit: limit,
        sort: sort,
        subscribed: subscribed,
      );

      if (stillCurrent()) {
        onSuccess(response.communities);
        onStateChange(isLoading: false);
      }
      return null;
    } on ApiException catch (e) {
      error = ErrorMessage.loadCommunities(e);
    } on Object catch (e, stackTrace) {
      unawaited(
        Sentry.captureException(
          StateError('Community discovery failure: ${e.runtimeType}'),
          stackTrace: stackTrace,
        ),
      );
      error = fallbackError;
    }
    if (stillCurrent()) {
      onStateChange(isLoading: false, error: hasData ? null : error);
    }
    return hasData ? error : null;
  }

  /// Only ever called from the authenticated branch of [_loadAllSections],
  /// which is why the provider lookup below is unconditional.
  ///
  /// The LIST seeding skips a community whose `viewer` is null but coerces a
  /// present viewer's null `subscribed` to false - the opposite of how the
  /// single-community site treats that same input.
  Future<String?> _loadSubscribed() {
    // Capture providers before async gap to avoid context.read after await
    final hydrator = ViewerStateHydrator(
      authProvider: context.read<AuthProvider>(),
      subscriptionProvider: context.read<CommunitySubscriptionProvider>(),
    );
    return _loadSection(
      hasData: _subscribedCommunities != null,
      limit: 10,
      subscribed: true,
      onSuccess: (communities) {
        hydrator.hydrateCommunityListSubscriptions(communities);
        _subscribedCommunities = communities;
      },
      onStateChange: ({required isLoading, error}) {
        setState(() {
          _isLoadingSubscribed = isLoading;
          _subscribedError = error;
        });
      },
      fallbackError: 'Failed to load your communities. Pull to retry.',
    );
  }

  Future<String?> _loadPopular() {
    return _loadSection(
      hasData: _popularCommunities != null,
      limit: 8,
      onSuccess: (communities) {
        _popularCommunities = communities;
      },
      onStateChange: ({required isLoading, error}) {
        setState(() {
          _isLoadingPopular = isLoading;
          _popularError = error;
        });
      },
      fallbackError: 'Failed to load popular communities. Pull to retry.',
    );
  }

  Future<String?> _loadNew() {
    return _loadSection(
      hasData: _newCommunities != null,
      limit: 5,
      sort: 'new',
      onSuccess: (communities) {
        _newCommunities = communities;
      },
      onStateChange: ({required isLoading, error}) {
        setState(() {
          _isLoadingNew = isLoading;
          _newError = error;
        });
      },
      fallbackError: 'Failed to load new communities. Pull to retry.',
    );
  }

  List<CommunityView> _deduplicateCommunities(List<CommunityView> list) {
    final seen = <String>{};
    return list.where((c) => seen.add(c.did)).toList();
  }

  // --- Navigation ---

  void _onCommunityTap(CommunityView community) {
    context.push('/community/${community.did}');
  }

  // TODO: migrate to go_router route — currently uses Navigator.push because
  // CommunitiesSeeAllScreen does not have a registered go_router route. This is
  // inconsistent with _onCommunityTap which uses context.push() via go_router,
  // and breaks deep linking and go_router's route state for this path.
  void _onSeeAll({
    required String title,
    required String sort,
    bool? subscribed,
  }) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CommunitiesSeeAllScreen(
          title: title,
          sort: sort,
          subscribed: subscribed,
        ),
      ),
    );
  }

  // --- Build ---

  @override
  Widget build(BuildContext context) {
    return GlobalSearch(
      onRefresh: _loadAllSections,
      fallbackCommunities: _deduplicateCommunities([
        ...?_subscribedCommunities,
        ...?_popularCommunities,
        ...?_newCommunities,
      ]),
      browse: [
        if (_popularError != null &&
            _newError != null &&
            (!context.watch<AuthProvider>().isAuthenticated ||
                _subscribedError != null))
          _buildErrorState()
        else
          ..._buildSections(),
      ],
    );
  }

  Widget _buildErrorState() {
    final palette = context.palette;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: palette.error.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.wifi_off_rounded,
                size: 32,
                color: palette.error,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Something went wrong',
              style: TextStyle(
                color: palette.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _subscribedError ?? _popularError!,
              style: TextStyle(color: palette.textSecondary, fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.sectionGap),
            Semantics(
              label: 'Try again',
              button: true,
              child: Material(
                color: palette.accent,
                borderRadius: BorderRadius.circular(100),
                child: InkWell(
                  onTap: _loadAllSections,
                  borderRadius: BorderRadius.circular(100),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 10,
                    ),
                    child: Text(
                      'Try Again',
                      style: TextStyle(
                        color: palette.onPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- Sections ---

  /// The end-of-page entry to the moderation log, sized like the "Join your
  /// first community" card.
  Widget _buildModerationLogCard() {
    final palette = context.palette;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: palette.border),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.contentInset,
        AppSpacing.majorSectionGap,
        AppSpacing.contentInset,
        0,
      ),
      child: Semantics(
        button: true,
        child: Material(
          color: palette.recessed,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => context.push('/modlog'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                spacing: 12,
                children: [
                  ExcludeSemantics(
                    child: Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: palette.link.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: LucideGlyph(
                        LucidePaths.gavel,
                        size: 20,
                        color: palette.link,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          'Moderation log',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                        Text(
                          'See what moderators removed or restored, and why',
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textMeta,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ExcludeSemantics(
                    child: LucideGlyph(
                      LucidePaths.chevronRight,
                      size: 20,
                      color: palette.textMeta,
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

  List<Widget> _buildSections() {
    final palette = context.palette;
    final authProvider = context.watch<AuthProvider>();
    final isAuthenticated = authProvider.isAuthenticated;

    return [
      // Your Communities — horizontal chip row
      if (isAuthenticated) _buildSubscribedSection(),

      // Popular Communities — horizontal hero cards
      _buildPopularSection(),

      // New Communities — list tiles with accents
      _buildNewSection(),

      _buildModerationLogCard(),

      Padding(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 48),
        child: Center(
          child: Container(
            width: 40,
            height: 2,
            decoration: BoxDecoration(
              color: palette.border,
              borderRadius: BorderRadius.circular(1),
            ),
          ),
        ),
      ),
    ];
  }

  // --- Your Communities (Chip Row) ---

  Widget _buildSubscribedSection() {
    final palette = context.palette;
    final loading = _isLoadingSubscribed && _subscribedCommunities == null;
    final communities = _subscribedCommunities ?? const <CommunityView>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          title: 'Your Communities',
          icon: Icons.bookmark_rounded,
          iconColor: palette.accent,
          loading: loading,
          onSeeAll: communities.isNotEmpty
              ? () => _onSeeAll(
                  title: 'Your Communities',
                  sort: 'popular',
                  subscribed: true,
                )
              : null,
        ),
        if (_subscribedError != null)
          _buildSectionError(_subscribedError!)
        else if (!loading && communities.isEmpty)
          _buildEmptySubscribed()
        else
          SizedBox(
            height: 100,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: AppSpacing.contentPadding,
              physics: loading ? const NeverScrollableScrollPhysics() : null,
              itemCount: loading ? 10 : communities.length,
              separatorBuilder: (_, _) => const SizedBox(width: 4),
              itemBuilder: (context, index) {
                if (loading) {
                  return _buildChipSkeleton();
                }
                final community = communities[index];
                return CommunityChip(
                  community: community,
                  onTap: () => _onCommunityTap(community),
                );
              },
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildEmptySubscribed() {
    final palette = context.palette;

    return Padding(
      padding: AppSpacing.screenPadding,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: palette.border.withValues(alpha: 0.5),
            width: 0.5,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: palette.link.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.group_add_rounded,
                size: 20,
                color: palette.link,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Join your first community',
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Browse below and tap Join to get started',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 12,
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

  // --- Popular Communities (Hero Cards) ---

  Widget _buildPopularSection() {
    final palette = context.palette;
    final loading = _isLoadingPopular && _popularCommunities == null;
    final communities = _popularCommunities ?? const <CommunityView>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          title: 'Popular',
          icon: Icons.local_fire_department_rounded,
          iconColor: palette.link,
          loading: loading,
          onSeeAll: communities.isNotEmpty
              ? () => _onSeeAll(title: 'Popular Communities', sort: 'popular')
              : null,
        ),
        if (_popularError != null)
          _buildSectionError(_popularError!)
        else if (!loading && communities.isEmpty)
          _buildEmptyGeneric('No communities yet')
        else
          SizedBox(
            height: 140,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: AppSpacing.contentPadding,
              physics: loading ? const NeverScrollableScrollPhysics() : null,
              itemCount: loading ? 4 : communities.length,
              separatorBuilder: (_, _) => const SizedBox(width: 20),
              itemBuilder: (context, index) {
                if (loading) {
                  return _buildCardSkeleton();
                }
                final community = communities[index];
                return CommunityHeroCard(
                  community: community,
                  onTap: () => _onCommunityTap(community),
                  showJoinButton: true,
                );
              },
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  // --- New Communities (List Tiles) ---

  Widget _buildNewSection() {
    final palette = context.palette;
    final loading = _isLoadingNew && _newCommunities == null;
    final communities = _newCommunities ?? const <CommunityView>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          title: 'Recently Created',
          icon: Icons.auto_awesome_rounded,
          iconColor: palette.accent,
          loading: loading,
          onSeeAll: communities.isNotEmpty
              ? () => _onSeeAll(title: 'New Communities', sort: 'new')
              : null,
        ),
        if (loading)
          for (var i = 0; i < 5; i++)
            Padding(
              padding: AppSpacing.listItemPadding,
              child: _buildSkeletonRow(48, rounded: true),
            )
        else if (_newError != null)
          _buildSectionError(_newError!)
        else if (communities.isEmpty)
          _buildEmptyGeneric('No communities yet')
        else
          for (final community in communities)
            CommunityListTile(
              community: community,
              onTap: () => _onCommunityTap(community),
              showJoinButton: true,
            ),
      ],
    );
  }

  // --- Shared Components ---

  Widget _buildSectionHeader({
    required String title,
    required IconData icon,
    required Color iconColor,
    required bool loading,
    VoidCallback? onSeeAll,
  }) {
    final palette = context.palette;

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.contentInset, 20, 8, 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              semanticsLabel: loading ? '$title, loading' : null,
              style: TextStyle(
                color: palette.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
          // Reserve the button's scaled height without taking title space.
          Align(
            widthFactor: onSeeAll == null ? 0 : 1,
            child: Visibility(
              visible: onSeeAll != null,
              maintainSize: true,
              maintainState: true,
              maintainAnimation: true,
              child: Semantics(
                label: 'See all $title',
                button: true,
                // Own semantics boundary so screen readers and UI tests see the
                // button separately from the section title row.
                container: true,
                child: Material(
                  color: palette.link.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(100),
                  child: InkWell(
                    onTap: onSeeAll,
                    borderRadius: BorderRadius.circular(100),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'See all',
                            style: TextStyle(
                              color: palette.link.withValues(alpha: 0.9),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: palette.link.withValues(alpha: 0.9),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _block(double width, double height, {double radius = 100}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: context.palette.textPrimary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }

  Widget _buildChipSkeleton() {
    return SizedBox(
      width: 76,
      child: Column(
        children: [_block(56, 56), const SizedBox(height: 8), _block(52, 10)],
      ),
    );
  }

  Widget _buildCardSkeleton() {
    final palette = context.palette;
    return Container(
      width: 244,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.hairline, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSkeletonRow(40),
          const SizedBox(height: 16),
          _block(double.infinity, 10),
          const SizedBox(height: 6),
          _block(148, 10),
        ],
      ),
    );
  }

  Widget _buildSkeletonRow(double size, {bool rounded = false}) {
    return Row(
      children: [
        _block(size, size, radius: rounded ? 14 : size / 2),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _block(112, 12),
              const SizedBox(height: 6),
              _block(80, 10),
              if (rounded) ...[
                const SizedBox(height: 8),
                _block(double.infinity, 10),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        _block(54, 28),
      ],
    );
  }

  Widget _buildSectionError(String message) {
    final palette = context.palette;

    return Padding(
      padding: AppSpacing.screenPadding,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.error.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: palette.error.withValues(alpha: 0.3),
            width: 0.5,
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, size: 20, color: palette.error),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: palette.textSecondary, fontSize: 13),
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              label: 'Retry loading',
              button: true,
              child: Material(
                color: palette.accent,
                borderRadius: BorderRadius.circular(100),
                child: InkWell(
                  onTap: _loadAllSections,
                  borderRadius: BorderRadius.circular(100),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Text(
                      'Retry',
                      style: TextStyle(
                        color: palette.onPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyGeneric(String message) {
    final palette = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: AppSpacing.sectionGap,
        horizontal: AppSpacing.contentInset,
      ),
      child: Center(
        child: Text(
          message,
          style: TextStyle(color: palette.textMuted, fontSize: 14),
        ),
      ),
    );
  }
}
