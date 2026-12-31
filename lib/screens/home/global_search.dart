import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../constants/app_spacing.dart';
import '../../models/comment.dart';
import '../../models/community.dart';
import '../../models/post.dart';
import '../../providers/auth_provider.dart';
import '../../providers/community_subscription_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/comment_change_broadcast.dart';
import '../../services/coves_api_service.dart';
import '../../services/post_change_broadcast.dart';
import '../../services/viewer_state_hydrator.dart';
import '../../theme/coves_palette.dart';
import '../../utils/community_handle_utils.dart';
import '../../utils/community_search_utils.dart';
import '../../utils/cursor_pagination_controller.dart';
import '../../utils/date_time_utils.dart';
import '../../utils/display_utils.dart';
import '../../utils/responsive_utils.dart';
import '../../widgets/app_menu_item.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/bot_badge.dart';
import '../../widgets/community_list_tile.dart';
import '../../widgets/icons/lucide_icon_painter.dart';
import '../../widgets/icons/lucide_paths.dart';
import '../../widgets/tappable_author.dart';
import '../../widgets/tappable_community.dart';
import '../../widgets/user_avatar.dart';

class GlobalSearchScreen extends StatelessWidget {
  const GlobalSearchScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.palette.canvas,
    body: const SafeArea(child: GlobalSearch()),
  );
}

enum _Section {
  posts('Posts', ['New', 'Relevance', 'Top']),
  comments('Comments', ['New', 'Relevance', 'Top']),
  people('People', []),
  communities('Communities', ['Relevance', 'Popular']);

  const _Section(this.label, this.sorts);
  final String label;
  final List<String> sorts;
}

typedef _CommentMatch = ({CommentView comment, PostView post});

/// Embedded in community discovery or opened directly from the feed.
class GlobalSearch extends StatefulWidget {
  const GlobalSearch({
    super.key,
    this.browse,
    this.onRefresh,
    this.fallbackCommunities = const [],
  }) : assert(browse == null || onRefresh != null);

  final List<Widget>? browse;
  final Future<void> Function()? onRefresh;
  final List<CommunityView> fallbackCommunities;

  @override
  State<GlobalSearch> createState() => _GlobalSearchState();
}

class _GlobalSearchState extends State<GlobalSearch>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _searchController = TextEditingController();
  Timer? _debounce;
  String _query = '';
  bool _tooLong = false;
  bool get _standalone => widget.browse == null;
  late _Section _section = _standalone ? _Section.posts : _Section.communities;
  final _visited = <_Section>{};
  int _generation = 0;
  late final AuthProvider _auth;
  late (String?, String?) _account;

  late int _recoveries;

  void _checkAccount() {
    final current = (_auth.did, _auth.session?.sessionId);
    final recovered = _recoveries != _auth.restoredSessionRecoveryCount;
    _recoveries = _auth.restoredSessionRecoveryCount;
    if (current != _account) {
      _account = current;
      _searchController.clear();
    } else if (recovered && _query.isNotEmpty && !_tooLong) {
      // The restored token may have returned anonymous results.
      _generation++;
      _visited.clear();
      _visit();
    }
  }

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthProvider>()..addListener(_checkAccount);
    _account = (_auth.did, _auth.session?.sessionId);
    _recoveries = _auth.restoredSessionRecoveryCount;
    _tabs = TabController(
      length: _Section.values.length,
      initialIndex: _section.index,
      vsync: this,
    )..addListener(_selectSection);
    _searchController.addListener(_edit);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _tabs.dispose();
    _searchController.dispose();
    _auth.removeListener(_checkAccount);
    super.dispose();
  }

  void _selectSection() {
    if (_tabs.index == _section.index) {
      return;
    }
    _section = _Section.values[_tabs.index];
    _visit();
  }

  void _visit() {
    _debounce?.cancel();
    if (_query.isNotEmpty && !_tooLong) {
      setState(() => _visited.add(_section));
    }
  }

  void _edit() {
    final next = _searchController.text.trim().toLowerCase();
    if (next == _query) {
      return;
    }
    _debounce?.cancel();
    // Drop every tab before the debounce so old requests cannot repopulate
    // this search, even if the user edits away and back in one frame.
    setState(() {
      _generation++;
      _visited.clear();
      _query = next;
      _tooLong = next.length > 500 || utf8.encode(next).length > 500;
    });
    if (next.isNotEmpty && !_tooLong) {
      _debounce = Timer(const Duration(milliseconds: 300), _visit);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = _query.isNotEmpty;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: ResponsiveUtils.maxContentWidth,
        ),
        child: Column(
          children: [
            Row(
              children: [
                if (_standalone) const BackButton(),
                Expanded(child: _buildSearchBar()),
              ],
            ),
            if (active || _standalone)
              TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.center,
                labelPadding: const EdgeInsets.symmetric(horizontal: 12),
                labelColor: palette.textPrimary,
                labelStyle: const TextStyle(fontWeight: FontWeight.w600),
                unselectedLabelColor: palette.textMeta,
                unselectedLabelStyle: const TextStyle(
                  fontWeight: FontWeight.w600,
                ),
                indicatorColor: palette.accent,
                indicatorWeight: 3,
                dividerColor: palette.hairline,
                tabs: [
                  for (final section in _Section.values)
                    Tab(text: section.label),
                ],
              ),
            Expanded(
              child: active || _standalone
                  ? TabBarView(
                      controller: _tabs,
                      children: [
                        for (final section in _Section.values)
                          _tabContent(section, palette),
                      ],
                    )
                  : RefreshIndicator(
                      color: palette.accent,
                      onRefresh: widget.onRefresh!,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: widget.browse!,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabContent(_Section section, CovesPalette palette) {
    if (_query.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          switch (section) {
            _Section.people => 'Search by name or @handle',
            _Section.communities => 'Search names and descriptions',
            _ => 'Use quotes for an exact phrase',
          },
          style: TextStyle(color: palette.textSecondary),
          textAlign: TextAlign.center,
        ),
      );
    }
    if (_tooLong) {
      return const Center(child: Text('Search is too long.'));
    }
    if (!_visited.contains(section)) {
      return Center(child: CircularProgressIndicator(color: palette.accent));
    }
    return _SearchResults(
      key: ValueKey((_generation, section)),
      section: section,
      query: _query,
      active: section == _section,
      fallbackCommunities: _standalone ? null : widget.fallbackCommunities,
    );
  }

  Widget _buildSearchBar() {
    final palette = context.palette;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.contentInset,
        8,
        AppSpacing.contentInset,
        4,
      ),
      child: TextField(
        controller: _searchController,
        autofocus: _standalone,
        cursorColor: palette.accent,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) {
          if (_debounce?.isActive ?? false) {
            _visit();
          }
        },
        style: TextStyle(color: palette.textPrimary, fontSize: 15),
        decoration: InputDecoration(
          hintText: 'Search Coves',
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
            borderSide: BorderSide(color: palette.accent, width: 1.5),
          ),
          prefixIcon: Icon(
            Icons.search_rounded,
            color: palette.textMuted.withValues(alpha: 0.8),
            size: 22,
          ),
          suffixIcon: _query.isNotEmpty
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: Icon(
                    Icons.clear_rounded,
                    color: palette.textMuted.withValues(alpha: 0.8),
                    size: 20,
                  ),
                  onPressed: _searchController.clear,
                )
              : null,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 12,
          ),
        ),
      ),
    );
  }
}

/// Each visited tab owns its requests, cursor, sort and scroll position.
/// Keeping the list mounted also preserves a page that is still loading.
class _SearchResults extends StatefulWidget {
  const _SearchResults({
    required super.key,
    required this.section,
    required this.query,
    required this.active,
    required this.fallbackCommunities,
  });

  final _Section section;
  final String query;
  final bool active;
  final List<CommunityView>? fallbackCommunities;

  @override
  State<_SearchResults> createState() => _SearchResultsState();
}

class _SearchResultsState extends State<_SearchResults>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  _Section get _section => widget.section;
  String get _query => widget.query;
  PostChangeBroadcast? _postChanges;
  CommentChangeBroadcast? _commentChanges;
  bool _cursorRejected = false;
  final _hiddenParents = <String>{};
  late String? _sort = _section.sorts.firstOrNull;
  late final (String?, String?, int) _account;
  // The parent discards the query on account changes. Do not retry the
  // previous account's search under the replacement session.
  late final _pages = CursorPaginationController<Object>(
    fetchPage: _fetch,
    // Removed parents and unusable rows can hide an entire intermediate page.
    followCursorPastEmptyPages: true,
    onPageLoaded: _section == _Section.communities
        ? _hydrateSubscriptions
        : null,
    errorMapper: _searchError,
    onUnexpectedError: (error, stack) {
      if (error is! ApiException ||
          error.errorCode == 'InvalidSearchResponse') {
        // Exception messages may include private queries or result content.
        unawaited(
          Sentry.captureException(
            StateError('Search failure: ${error.runtimeType}'),
            stackTrace: stack,
          ),
        );
      }
    },
    idOf: (item) => switch (item) {
      final CommunityView community => community.did,
      final AuthorView actor => actor.did,
      final FeedViewPost post => post.post.uri,
      final _CommentMatch match => match.comment.uri,
      _ => throw StateError('Unknown search result'),
    },
  );

  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthProvider>();
    _account = (
      auth.did,
      auth.session?.sessionId,
      auth.restoredSessionRecoveryCount,
    );
    if (_section == _Section.posts || _section == _Section.comments) {
      _postChanges = context.read<PostChangeBroadcast?>()
        ?..addPostChangeListener(_onPostChanged);
    }
    if (_section == _Section.comments) {
      _commentChanges = context.read<CommentChangeBroadcast?>()
        ?..addCommentChangeListener(_onCommentChanged);
    }
    unawaited(_search());
  }

  @override
  void dispose() {
    _postChanges?.removePostChangeListener(_onPostChanged);
    _commentChanges?.removeCommentChangeListener(_onCommentChanged);
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return TickerMode(
      enabled: widget.active,
      child: RefreshIndicator(
        color: context.palette.accent,
        onRefresh: _search,
        child: ListenableBuilder(
          listenable: _pages,
          builder: (_, _) => _results(),
        ),
      ),
    );
  }

  void _onPostChanged(PostChange change) {
    switch (change) {
      case PostRemoved(:final uri) || PostWithheld(:final uri):
        if (_section == _Section.posts) {
          _pages.removeById(uri);
        } else {
          // A page already in flight may contain more replies to this post.
          _hiddenParents.add(uri);
          _pages.removeWhere((item) => (item as _CommentMatch).post.uri == uri);
        }
      case PostReplaced(:final post):
        if (_section == _Section.posts) {
          _pages.replaceItemById(
            post.uri,
            (item) => (item as FeedViewPost).copyWith(post: post),
          );
        } else {
          _hiddenParents.remove(post.uri);
          for (final match in _pages.items.cast<_CommentMatch>()) {
            if (match.post.uri == post.uri) {
              _pages.replaceItemById(
                match.comment.uri,
                (item) =>
                    (comment: (item as _CommentMatch).comment, post: post),
              );
            }
          }
        }
    }
  }

  void _onCommentChanged(CommentView comment) {
    _pages.replaceItemById(
      comment.uri,
      (item) => (comment: comment, post: (item as _CommentMatch).post),
    );
  }

  bool get _rejectedCursor => switch (_pages.loadMoreErrorCause) {
    ApiException(
      statusCode: 400,
      errorCode: 'InvalidCursor' || 'InvalidRequest',
    ) =>
      true,
    _ => false,
  };

  Future<void> _loadMore() async {
    if (_rejectedCursor) {
      _cursorRejected = true;
    }
    // Keep retries in the footer until a new first page replaces the cursor.
    if (_cursorRejected) {
      if (await _pages.replaceFirstPageForLoadMore()) {
        _cursorRejected = false;
      }
      return;
    }
    await _pages.retryLoadMore();
  }

  Future<void> _hydrateSubscriptions(List<Object> items) async {
    final auth = context.read<AuthProvider>();
    if (!auth.isAuthenticated ||
        (
              auth.did,
              auth.session?.sessionId,
              auth.restoredSessionRecoveryCount,
            ) !=
            _account) {
      return;
    }
    ViewerStateHydrator(
      authProvider: auth,
      subscriptionProvider: context.read<CommunitySubscriptionProvider>(),
    ).hydrateCommunityListSubscriptions(items.whereType<CommunityView>());
  }

  Future<CursorPage<Object>> _fetch(String? cursor) async {
    if (cursor == null) {
      _hiddenParents.clear();
    }
    final api = context.read<CovesApiService>();
    final sort = _sort?.toLowerCase();
    switch (_section) {
      case _Section.posts:
        final page = await api.searchPosts(
          q: _query,
          sort: sort!,
          cursor: cursor,
        );
        return CursorPage(items: page.feed, cursor: page.cursor);
      case _Section.comments:
        final page = await api.searchComments(
          q: _query,
          sort: sort!,
          cursor: cursor,
        );
        return CursorPage(
          items: [
            for (final match in page.comments)
              if (!_hiddenParents.contains(match.post.uri)) match,
          ],
          cursor: page.cursor,
        );
      case _Section.people:
        final page = await api.searchActors(q: _query, cursor: cursor);
        return CursorPage(items: page.actors, cursor: page.cursor);
      case _Section.communities:
        final page = await api.searchCommunities(
          query: _query,
          sort: sort!,
          cursor: cursor,
        );
        return CursorPage(items: page.communities, cursor: page.cursor);
    }
  }

  String _searchError(Object error) => switch (error) {
    NetworkException() => 'No connection. Please check your internet.',
    ApiException(statusCode: 429) => 'Too many searches. Try again later.',
    ApiException(statusCode: 401) => 'Please sign in to continue.',
    ApiException(statusCode: 400, errorCode: 'InvalidCursor') =>
      'Results have changed. Reload to continue.',
    ApiException(statusCode: 400) => 'Try a different search term.',
    _ => "Couldn't search ${_section.label.toLowerCase()}",
  };

  Future<void> _search() async {
    _cursorRejected = false;
    await _pages.refresh();
    if (mounted && widget.active && _partial && _fallback.isNotEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          appSnackBar(
            'Could not search all communities. '
            'Search results may be incomplete.',
            kind: SnackBarKind.error,
          ),
        );
    }
  }

  bool get _partial =>
      _section == _Section.communities &&
      _pages.items.isEmpty &&
      _pages.error != null &&
      widget.fallbackCommunities != null;
  List<CommunityView> get _fallback =>
      CommunitySearchUtils.filterByQuery(widget.fallbackCommunities!, _query);

  Widget _sortSelector(String current) {
    final palette = context.palette;
    IconData icon(String sort) => switch (sort) {
      'New' => Icons.schedule,
      'Top' => Icons.trending_up,
      'Popular' => Icons.local_fire_department,
      _ => Icons.manage_search,
    };

    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        for (final sort in _section.sorts)
          AppMenuItem(
            label: sort,
            leadingIcon: Icon(icon(sort), size: 18),
            selected: sort == current,
            onPressed: () {
              if (sort != current) {
                _pages.reset();
                setState(() => _sort = sort);
                unawaited(_search());
              }
            },
          ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: 'Sort results',
        child: TextButton(
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          style: TextButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.padded,
            minimumSize: const Size(48, 32),
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            foregroundColor: palette.accent,
            backgroundColor: palette.accent.withValues(alpha: 0.14),
            side: BorderSide(color: palette.accent),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon(current), size: 14),
              const SizedBox(width: 4),
              Text(current),
              const Icon(Icons.arrow_drop_down, size: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _results() {
    final palette = context.palette;
    final items = _partial ? _fallback : _pages.items;
    final loading = _pages.isLoading && items.isEmpty;
    final failed = _pages.error != null;
    final count = items.length;
    final more = _pages.hasMore;
    final refreshFailed = failed && _pages.items.isNotEmpty;
    final category = _section.label.toLowerCase();
    return ListView.builder(
      key: ValueKey(_sort),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: loading || items.isEmpty
          ? 2
          : count + 1 + (more && !refreshFailed ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.contentInset,
            ),
            child: Wrap(
              spacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (!loading && count > 0)
                  Text(
                    '$count${more ? '+' : ''} '
                    '${count == 1 && !more ? 'result' : 'results'}',
                    style: TextStyle(
                      fontSize: 13,
                      color: palette.textSecondary,
                    ),
                  )
                else
                  const SizedBox.shrink(),
                if (_partial && count > 0) ...[
                  const Text('Partial results'),
                  TextButton(
                    onPressed: _search,
                    child: const Text('· tap to retry'),
                  ),
                ] else if (_sort case final sort?)
                  _sortSelector(sort),
                if (refreshFailed) ...[
                  const Text('Could not refresh results.'),
                  TextButton(
                    onPressed: _search,
                    child: const Text('Try again'),
                  ),
                ],
              ],
            ),
          );
        }
        if (loading) {
          return Padding(
            padding: const EdgeInsets.all(48),
            child: Center(
              child: CircularProgressIndicator(color: palette.accent),
            ),
          );
        }
        if (items.isEmpty && (failed || !more)) {
          return Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              children: [
                Icon(
                  _pages.errorCause is NetworkException
                      ? Icons.wifi_off_rounded
                      : failed
                      ? Icons.error_outline
                      : Icons.search_off_rounded,
                  color: palette.textMuted,
                  size: 32,
                ),
                const SizedBox(height: 12),
                Text(
                  failed
                      ? (_partial
                            ? "Couldn't search all communities"
                            : _pages.error!)
                      : 'No $category match "$_query"',
                  textAlign: TextAlign.center,
                ),
                if (failed)
                  TextButton(
                    onPressed: _search,
                    child: const Text('Try again'),
                  ),
              ],
            ),
          );
        }
        if (index > count) {
          return Center(
            child: _pages.isLoadingMore || _pages.isLoading
                ? CircularProgressIndicator(color: palette.accent)
                : Column(
                    children: [
                      if (_pages.loadMoreError case final message?)
                        Text(
                          _rejectedCursor
                              ? 'Results have changed. Reload to continue.'
                              : message,
                          textAlign: TextAlign.center,
                        ),
                      TextButton(
                        onPressed: _loadMore,
                        child: Text(
                          _pages.loadMoreError == null
                              ? 'Show more'
                              : 'Try again',
                        ),
                      ),
                    ],
                  ),
          );
        }
        return _result(items[index - 1]);
      },
    );
  }

  Widget _result(Object item) {
    return switch (item) {
      final CommunityView community => CommunityListTile(
        community: community,
        instance: CommunityHandleUtils.resolveDisplayHandle(
          name: community.name,
          origin: community.origin,
          handle: community.handle,
        )?.instance,
        stats: _communityCounts(community),
        showJoinButton: true,
        onTap: () =>
            context.push('/community/${Uri.encodeComponent(community.did)}'),
      ),
      final AuthorView actor => _person(actor),
      final FeedViewPost post => _discussion(post.post),
      final _CommentMatch match => _discussion(match.post, match.comment),
      _ => throw StateError('Unknown search result'),
    };
  }

  String _authorLabel(AuthorView actor) =>
      actor.handle.isEmpty || actor.handle == 'handle.invalid'
      ? actor.did
      : '@${actor.handle}';

  Widget _person(AuthorView actor) {
    final handle = _authorLabel(actor);
    final name = actor.displayName?.trim();
    final title = name == null || name.isEmpty ? handle : name;
    return ListTile(
      leading: UserAvatar(
        name: title,
        did: actor.did,
        avatarUrl: actor.avatar,
        size: 40,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (actor.aggregator) const BotBadge(),
        ],
      ),
      subtitle: title == handle
          ? null
          : Text(handle, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () => context.push('/profile/${Uri.encodeComponent(actor.did)}'),
    );
  }

  Widget? _communityCounts(CommunityView community) {
    final subscribers = community.subscriberCount;
    final posts = community.postCount;
    if (subscribers == null && posts == null) {
      return null;
    }
    return Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        if (subscribers != null)
          _count(
            LucidePaths.users,
            subscribers,
            subscribers == 1 ? 'subscriber' : 'subscribers',
          ),
        if (posts != null)
          _count(LucidePaths.fileText, posts, posts == 1 ? 'post' : 'posts'),
      ],
    );
  }

  Widget _count(List<String> icon, int value, String label) {
    final color = context.palette.textSecondary;
    return Semantics(
      label: '$value $label',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LucideGlyph(icon, size: 16, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              DisplayUtils.formatCount(value),
              style: TextStyle(color: color, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _discussion(PostView post, [CommentView? comment]) {
    final palette = context.palette;
    final tombstoned = comment?.isTombstoned ?? post.isDeleted;
    final author = tombstoned ? null : comment?.author ?? post.author;
    final community = TappableCommunity(
      communityDid: post.community.did,
      child: Text(
        '!${post.community.name}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: palette.community, fontSize: 12),
      ),
    );
    final time = DateTimeUtils.formatTimeAgo(
      comment?.createdAt ?? post.createdAt,
    );
    final title = post.isDeleted
        ? 'Deleted post'
        : post.isSensitive
        ? 'Sensitive post'
        : post.title;
    final body = comment == null
        ? (post.isSensitive || post.isDeleted ? '' : post.text)
        : comment.isTombstoned
        ? 'Deleted comment'
        : comment.isSensitive
        ? 'Sensitive comment'
        : comment.content;
    final score = comment?.stats.score ?? post.stats.score;
    final responses = comment?.stats.replyCount ?? post.stats.commentCount;
    final responseLabel = comment == null
        ? (responses == 1 ? 'comment' : 'comments')
        : (responses == 1 ? 'reply' : 'replies');
    final route = '/post/${Uri.encodeComponent(post.uri)}';
    return InkWell(
      onTap: () => context.push(
        comment == null
            ? route
            : '$route?comment=${Uri.encodeQueryComponent(comment.uri)}',
      ),
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.hairline)),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.contentInset,
          vertical: 14,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (author != null) ...[
                  ExcludeSemantics(
                    child: TappableAuthor(
                      authorDid: author.did,
                      padding: EdgeInsets.zero,
                      child: UserAvatar(
                        name: _authorLabel(author),
                        did: author.did,
                        avatarUrl: author.avatar,
                        size: 36,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: author == null
                                ? Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: community,
                                  )
                                : Row(
                                    children: [
                                      Flexible(
                                        child: TappableAuthor(
                                          authorDid: author.did,
                                          padding: EdgeInsets.zero,
                                          child: Text(
                                            _authorLabel(author),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: palette.textPrimary,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (author.aggregator) const BotBadge(),
                                    ],
                                  ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            time,
                            style: TextStyle(
                              color: palette.textMeta,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      if (author != null) ...[
                        const SizedBox(height: 2),
                        community,
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (title != null && title.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: comment == null
                      ? const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        )
                      : TextStyle(color: palette.textMeta, fontSize: 13),
                ),
              ),
            if (body.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(body, maxLines: 4, overflow: TextOverflow.ellipsis),
              ),
            if (!tombstoned)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    _count(
                      LucidePaths.heart,
                      score,
                      score == 1 ? 'point' : 'points',
                    ),
                    _count(LucidePaths.messageSquare, responses, responseLabel),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
