import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../models/community.dart';
import '../../services/api_exceptions.dart';
import '../../services/coves_api_service.dart';
import '../../theme/coves_palette.dart';
import '../../utils/community_search_utils.dart';
import '../../utils/display_utils.dart';
import '../../utils/error_messages.dart';
import '../../widgets/community_avatar.dart';

/// Community Picker Screen
///
/// Full-screen interface for selecting a community when creating a post.
///
/// Features:
/// - Search bar with 300ms debounce that searches every community on the
///   server; if that request fails it filters the loaded communities instead
///   and offers Try again
/// - Scroll pagination - loads more communities when near bottom (not while
///   a search is showing)
/// - Loading, error, and empty states
/// - Returns selected community on tap via Navigator.pop
///
/// Design:
/// - Header: [title] ("Post to" by default) with X close button
/// - Search bar: "Search for a community" with search icon
/// - List of communities showing:
///   - Avatar (CircleAvatar with first letter fallback)
///   - Community name (bold)
///   - Member count + optional description
class CommunityPickerScreen extends StatefulWidget {
  const CommunityPickerScreen({super.key, this.title = 'Post to'});

  /// Header text. Compose uses the default; other callers name their purpose.
  final String title;

  @override
  State<CommunityPickerScreen> createState() => _CommunityPickerScreenState();
}

class _CommunityPickerScreenState extends State<CommunityPickerScreen> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<CommunityView> _communities = [];
  List<CommunityView> _filteredCommunities = [];
  bool _isLoading = false;
  bool _isLoadingMore = false;
  String? _error;
  String? _cursor;
  bool _hasMore = true;
  Timer? _searchDebounce;

  /// Normalized query whose results are showing; empty when not searching.
  String _searchQuery = '';
  bool _isSearching = false;

  /// True when the last search request failed and [_filteredCommunities] were
  /// filtered from the loaded communities instead.
  bool _isUsingPartialData = false;

  /// Bumped whenever the field's query changes, so a slow response for an
  /// older query never replaces the results for what the field says now.
  int _searchGeneration = 0;

  /// The query the current [_searchGeneration] is searching for, or null
  /// once the field has moved away from it.
  String? _liveQuery;
  // Shared app-wide API client (owned by main.dart) — do not dispose here
  late final CovesApiService _apiService;

  @override
  void initState() {
    super.initState();
    _apiService = context.read<CovesApiService>();
    _searchController.addListener(_onSearchChanged);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadCommunities();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  String get _normalizedSearchText =>
      _searchController.text.trim().toLowerCase();

  void _onSearchChanged() {
    // Invalidate an in-flight search as soon as the text changes, not when
    // the debounce fires. Cursor and selection moves leave the query alone.
    if (_normalizedSearchText != _liveQuery) {
      _searchGeneration++;
      _liveQuery = null;
    }
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) {
        return;
      }
      final query = _normalizedSearchText;
      if (query.isEmpty) {
        _clearSearch();
      } else if (query != _liveQuery) {
        _runSearch(query);
      }
    });
  }

  void _clearSearch() {
    _searchGeneration++;
    _liveQuery = null;
    setState(() {
      _searchQuery = '';
      _filteredCommunities = _communities;
      _isSearching = false;
      _isUsingPartialData = false;
    });
  }

  Future<void> _runSearch(String query) async {
    final generation = ++_searchGeneration;
    _liveQuery = query;
    setState(() {
      _isSearching = true;
      _searchQuery = query;
    });

    try {
      final response = await _apiService.searchCommunities(query: query);
      if (!mounted || generation != _searchGeneration) {
        return;
      }
      setState(() {
        _filteredCommunities = response.communities;
        _isSearching = false;
        _isUsingPartialData = false;
      });
    } on Exception catch (e, stackTrace) {
      if (kDebugMode) {
        debugPrint('Community search failed: $e');
      }
      // ApiException is an expected network or server failure and is shown
      // to the user; only the unexpected goes to Sentry.
      if (e is! ApiException) {
        await Sentry.captureException(e, stackTrace: stackTrace);
      }
      if (!mounted || generation != _searchGeneration) {
        return;
      }
      setState(() {
        _filteredCommunities = CommunitySearchUtils.filterByQuery(
          _communities,
          query,
        );
        _isSearching = false;
        _isUsingPartialData = true;
      });
    }
  }

  void _onScroll() {
    // Load more when near bottom (80% scrolled)
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent * 0.8) {
      if (!_isLoadingMore && _hasMore && !_isLoading && _searchQuery.isEmpty) {
        _loadMoreCommunities();
      }
    }
  }

  Future<void> _loadCommunities() async {
    if (_isLoading) {
      return;
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final response = await _apiService.listCommunities();

      if (mounted) {
        setState(() {
          _communities = response.communities;
          // A search showing server results keeps them; a fallback search
          // re-filters against the newly loaded communities.
          if (_searchQuery.isEmpty) {
            _filteredCommunities = response.communities;
          } else if (_isUsingPartialData) {
            _filteredCommunities = CommunitySearchUtils.filterByQuery(
              _communities,
              _searchQuery,
            );
          }
          _cursor = response.cursor;
          _hasMore = response.cursor != null && response.cursor!.isNotEmpty;
          _isLoading = false;
        });
      }
    } on Exception catch (e) {
      if (mounted) {
        setState(() {
          _error = ErrorMessage.loadCommunities(e);
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadMoreCommunities() async {
    if (_isLoadingMore || !_hasMore || _cursor == null) {
      return;
    }

    setState(() {
      _isLoadingMore = true;
    });

    try {
      final response = await _apiService.listCommunities(cursor: _cursor);

      if (mounted) {
        setState(() {
          _communities.addAll(response.communities);
          _cursor = response.cursor;
          _hasMore = response.cursor != null && response.cursor!.isNotEmpty;
          _isLoadingMore = false;
          if (_searchQuery.isEmpty) {
            _filteredCommunities = _communities;
          } else if (_isUsingPartialData) {
            _filteredCommunities = CommunitySearchUtils.filterByQuery(
              _communities,
              _searchQuery,
            );
          }
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = ErrorMessage.loadCommunities(e);
          _isLoadingMore = false;
        });
      }
    } on Exception {
      if (mounted) {
        setState(() {
          _isLoadingMore = false;
        });
      }
    }
  }

  void _onCommunityTap(CommunityView community) {
    Navigator.pop(context, community);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        foregroundColor: palette.textPrimary,
        title: Text(widget.title),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Close',
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Search bar
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _searchController,
                style: TextStyle(color: palette.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Search for a community',
                  hintStyle: TextStyle(color: palette.textMuted),
                  filled: true,
                  fillColor: palette.recessed,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: palette.primary,
                      width: 2,
                    ),
                  ),
                  prefixIcon: Icon(
                    Icons.search,
                    color: palette.textMuted,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                ),
              ),
            ),

            // Community list
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    final palette = context.palette;
    // A search shows its own state; the browse list's loading and error
    // states apply only when no search is active.
    final isSearchActive = _searchQuery.isNotEmpty;

    // Loading state (initial load or a search in flight)
    if (_isSearching || (!isSearchActive && _isLoading)) {
      return Center(
        child: CircularProgressIndicator(color: palette.primary),
      );
    }

    // Error state
    if (!isSearchActive && _error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline,
                size: 48,
                color: palette.textMuted,
              ),
              const SizedBox(height: 16),
              Text(
                _error!,
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 16,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _loadCommunities,
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.primary,
                  foregroundColor: palette.onPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (_isUsingPartialData) {
      // The fallback only filtered the loaded communities, so say so.
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    "Couldn't search all communities. "
                    'Results may be incomplete.',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _runSearch(_searchQuery),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
          // With no loaded match the notice alone is the answer: the search
          // was incomplete, not empty.
          if (_filteredCommunities.isNotEmpty)
            Expanded(child: _buildCommunityList())
          else
            const Spacer(),
        ],
      );
    }
    return _buildCommunityList();
  }

  Widget _buildCommunityList() {
    final palette = context.palette;
    // Empty state
    if (_filteredCommunities.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.search_off,
                size: 48,
                color: palette.textMuted,
              ),
              const SizedBox(height: 16),
              Text(
                _searchController.text.trim().isEmpty
                    ? 'No communities found'
                    : 'No communities match your search',
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 16,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    // Community list; the pagination spinner belongs to the browse list only.
    final showsLoadMoreSpinner = _isLoadingMore && _searchQuery.isEmpty;
    return ListView.builder(
      controller: _scrollController,
      itemCount: _filteredCommunities.length + (showsLoadMoreSpinner ? 1 : 0),
      itemBuilder: (context, index) {
        // Loading indicator at bottom
        if (index == _filteredCommunities.length) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: CircularProgressIndicator(color: palette.primary),
            ),
          );
        }

        final community = _filteredCommunities[index];
        return _buildCommunityTile(community);
      },
    );
  }

  Widget _buildCommunityTile(CommunityView community) {
    final palette = context.palette;
    final memberCount = DisplayUtils.formatCount(community.memberCount ?? 0);
    final subscriberCount = DisplayUtils.formatCount(
      community.subscriberCount ?? 0,
    );

    // Build description line
    var descriptionLine = '';
    if (community.memberCount != null && community.memberCount! > 0) {
      descriptionLine = '$memberCount members';
      if (community.subscriberCount != null && community.subscriberCount! > 0) {
        descriptionLine += ' · $subscriberCount subscribers';
      }
    } else if (community.subscriberCount != null &&
        community.subscriberCount! > 0) {
      descriptionLine = '$subscriberCount subscribers';
    }

    if (community.description != null && community.description!.isNotEmpty) {
      if (descriptionLine.isNotEmpty) {
        descriptionLine += ' · ';
      }
      descriptionLine += community.description!;
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _onCommunityTap(community),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.hairline)),
          ),
          child: Row(
            children: [
              // Avatar
              CommunityAvatar(
                name: community.name,
                avatarUrl: community.avatar,
                size: 40,
                showLoadingIndicator: true,
              ),
              const SizedBox(width: 12),

              // Community info
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Community name
                    Text(
                      community.displayName ?? community.name,
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),

                    // Description line
                    if (descriptionLine.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        descriptionLine,
                        style: TextStyle(
                          color: palette.textSecondary,
                          fontSize: 14,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
