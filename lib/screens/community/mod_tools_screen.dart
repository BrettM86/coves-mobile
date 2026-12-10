import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../models/community.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/community_gate.dart';
import '../../services/coves_api_service.dart';
import '../../utils/error_messages.dart';
import '../../widgets/community/community_bans_section.dart';
import '../../widgets/community/community_reports_section.dart';
import '../../widgets/community/community_team_section.dart';
import '../../widgets/community_avatar.dart';
import '../../widgets/keyboard_dismiss_scope.dart';
import '../../widgets/loading_error_states.dart';

/// A Mod tools section a link can open the screen at.
enum ModToolsSection { reports }

/// The Mod tools screen of the community [identifier]: the moderator
/// sections the signed-in viewer's role and community actions open.
///
/// The community is read under the current session and shown only through
/// [communityViewerStateAllowed]; an account change hides every section at
/// once and reads the community again for the new session.
class ModToolsScreen extends StatefulWidget {
  const ModToolsScreen({
    super.key,
    required this.identifier,
    this.initialSection,
  });

  /// The community's DID or handle, as the route gives it.
  final String identifier;

  /// The section the screen opens at, when set: the list is anchored at
  /// it, with the sections above it in place but scrolled past.
  final ModToolsSection? initialSection;

  @override
  State<ModToolsScreen> createState() => _ModToolsScreenState();
}

class _ModToolsScreenState extends State<ModToolsScreen> {
  late final CovesApiService _apiService;
  late final ViewerAuthorityProvider _authority;

  CommunityView? _community;

  /// The session whose own read loaded [_community].
  Object? _communitySessionStamp;

  /// The session key last heard from [_authority].
  Object? _observedSessionKey;

  /// Bumped by every read, so only the latest one lands.
  int _readGeneration = 0;
  bool _notFound = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _apiService = context.read<CovesApiService>();
    _authority = context.read<ViewerAuthorityProvider>();
    _observedSessionKey = _authority.sessionKey;
    _authority.addListener(_onAuthorityChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_loadCommunity());
      }
    });
  }

  @override
  void dispose() {
    _authority.removeListener(_onAuthorityChanged);
    super.dispose();
  }

  void _onAuthorityChanged() {
    final sessionKey = _authority.sessionKey;
    if (!mounted || sessionKey == _observedSessionKey) {
      return;
    }
    _observedSessionKey = sessionKey;
    // The gate refuses the previous session's read on this rebuild.
    setState(() {});
    unawaited(_loadCommunity());
  }

  Future<void> _loadCommunity() async {
    final requestedUnder = _authority.sessionKey;
    if (requestedUnder == null) {
      context.go('/login');
      return;
    }
    final generation = ++_readGeneration;
    setState(() {
      _notFound = false;
      _error = null;
    });
    try {
      final community = await _apiService.getCommunity(
        community: widget.identifier,
      );
      if (!mounted ||
          generation != _readGeneration ||
          _authority.sessionKey != requestedUnder) {
        return;
      }
      setState(() {
        _community = community;
        _communitySessionStamp = requestedUnder;
      });
    } on Object catch (error) {
      if (kDebugMode) {
        debugPrint('Mod tools community read failed: ${error.runtimeType}');
      }
      if (!mounted ||
          generation != _readGeneration ||
          _authority.sessionKey != requestedUnder) {
        return;
      }
      setState(() {
        _notFound = error is NotFoundException;
        _error = ErrorMessage.community(error);
      });
    }
  }

  /// Back to the community screen, which reads the community again on
  /// return; opened without one below, Mod tools is replaced by it.
  void _leaveAfterResigning(String communityDid) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/community/$communityDid');
    }
  }

  /// The community whose tools are shown: loaded under the current session
  /// and giving the viewer a role or a community action. Null otherwise.
  CommunityView? _toolsCommunity() {
    final community = _community;
    if (_notFound ||
        _error != null ||
        community == null ||
        !communityViewerStateAllowed(
          loadedUnderSessionKey: _communitySessionStamp,
          authority: _authority,
        )) {
      return null;
    }
    final viewer = community.viewer;
    if (viewer?.role == null &&
        (viewer?.communityModeration ?? const {}).isEmpty) {
      return null;
    }
    return community;
  }

  @override
  Widget build(BuildContext context) {
    final toolsCommunity = _toolsCommunity();
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.textPrimary,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 4,
        toolbarHeight: 68,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: AppColors.navDivider),
        ),
        title: Row(
          children: [
            if (toolsCommunity != null) ...[
              ExcludeSemantics(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: CommunityAvatar(
                    name: toolsCommunity.name,
                    avatarUrl: toolsCommunity.avatar,
                    size: 36,
                    shape: CommunityAvatarShape.roundedRect,
                    borderRadius: 10,
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Mod tools',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  if (toolsCommunity != null)
                    Text(
                      toolsCommunity.displayName ?? toolsCommunity.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (toolsCommunity != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton.icon(
                icon: const Icon(Icons.history_rounded, size: 17),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.teal,
                  backgroundColor: AppColors.teal.withValues(alpha: 0.12),
                  side: BorderSide(
                    color: AppColors.teal.withValues(alpha: 0.28),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  minimumSize: const Size(0, 34),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: () => context.push(
                  Uri(
                    path: '/modlog',
                    queryParameters: {
                      'community': toolsCommunity.handle ?? toolsCommunity.did,
                    },
                  ).toString(),
                ),
                label: const Text('Modlog'),
              ),
            ),
        ],
      ),
      body: Theme(
        data: Theme.of(context).copyWith(
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
        ),
        child: KeyboardDismissScope(child: _buildBody()),
      ),
    );
  }

  Widget _buildBody() {
    if (_notFound) {
      return const _NotFound();
    }
    final error = _error;
    if (error != null) {
      return FullScreenError(message: error, onRetry: _loadCommunity);
    }
    final community = _community;
    if (community == null ||
        !communityViewerStateAllowed(
          loadedUnderSessionKey: _communitySessionStamp,
          authority: _authority,
        )) {
      return const FullScreenLoading();
    }
    final viewer = community.viewer;
    final actions = viewer?.communityModeration ?? const {};
    if (viewer?.role == null && actions.isEmpty) {
      return const _NotFound();
    }
    final canBan = actions.contains(CommunityAction.banAccount);
    final canUnban = actions.contains(CommunityAction.unbanAccount);
    final canInvite = actions.contains(CommunityAction.grantRole);
    final canRemove = actions.contains(CommunityAction.removeRole);
    final canOfferOwnership = actions.contains(
      CommunityAction.transferOwnership,
    );
    // A new session builds new sections, with nothing of the old.
    final session = (community.did, _communitySessionStamp);
    final reports = CommunityReportsSection(
      key: ValueKey((CommunityReportsSection, session)),
      communityDid: community.did,
      onCapabilitiesStale: () => unawaited(_loadCommunity()),
    );
    // Opened at Reports, the list is anchored at the section: the sections
    // above it grow upward as they load, so it stays on screen however long
    // they become.
    const reportsAnchor = ValueKey('reports');
    final openAtReports = widget.initialSection == ModToolsSection.reports;
    return CustomScrollView(
      center: openAtReports ? reportsAnchor : null,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 10)),
        if (canBan || canUnban)
          SliverToBoxAdapter(
            child: CommunityBansSection(
              key: ValueKey((CommunityBansSection, session)),
              communityDid: community.did,
              canBan: canBan,
              canUnban: canUnban,
              onCapabilitiesStale: () => unawaited(_loadCommunity()),
            ),
          ),
        if (viewer?.role != null || canInvite || canRemove || canOfferOwnership)
          SliverToBoxAdapter(
            child: CommunityTeamSection(
              key: ValueKey((CommunityTeamSection, session)),
              communityDid: community.did,
              viewerRole: viewer?.role,
              canInvite: canInvite,
              canRemove: canRemove,
              canOfferOwnership: canOfferOwnership,
              onCapabilitiesStale: () => unawaited(_loadCommunity()),
              onResigned: () => _leaveAfterResigning(community.did),
            ),
          ),
        SliverToBoxAdapter(key: reportsAnchor, child: reports),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

class _NotFound extends StatelessWidget {
  const _NotFound();

  @override
  Widget build(BuildContext context) {
    return const FullScreenError(
      title: 'Not found',
      message: "This community's mod tools are not available to you.",
      onRetry: null,
    );
  }
}
