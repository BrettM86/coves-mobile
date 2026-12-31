import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/comment.dart';
import '../models/moderation.dart';
import '../models/post.dart';
import '../models/saved.dart';
import '../providers/block_provider.dart';
import '../providers/saves_provider.dart';
import '../services/comment_change_broadcast.dart';
import '../services/post_change_broadcast.dart';
import '../services/viewer_state_hydrator.dart';
import '../theme/coves_palette.dart';
import '../utils/app_route_observer.dart';
import '../widgets/comment_card.dart';
import '../widgets/loading_error_states.dart';
import '../widgets/post_card.dart';
import '../widgets/save_button.dart';
import '../widgets/sensitive_content.dart';

class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key}) : _inProfile = false;

  /// The profile owns the scroll view, refresh gesture and pinned filter.
  const SavedScreen.profileSliver({super.key}) : _inProfile = true;

  final bool _inProfile;

  @override
  SavedScreenState createState() => SavedScreenState();
}

class SavedScreenState extends State<SavedScreen> with RouteAware {
  ModalRoute<void>? _route;
  late final _saves = context.read<SavesProvider>();
  late final _posts = context.read<PostChangeBroadcast?>();
  late final _comments = context.read<CommentChangeBroadcast?>();
  final _changedPosts = <String, PostView?>{};
  final _changedComments = <String, CommentView>{};
  static const _retrySeconds = [1, 2, 4];
  Timer? _retry;
  int _attempt = 0;
  late int _generation;

  @override
  void initState() {
    super.initState();
    _generation = _saves.generation;
    _saves.addListener(_savesChanged);
    _posts?.addPostChangeListener(_postChanged);
    _comments?.addCommentChangeListener(_commentChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_load(filter: widget._inProfile ? _saves.filter : 'all'));
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_route == route) {
      return;
    }
    appRouteObserver.unsubscribe(this);
    _route = route;
    if (route != null) {
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPopNext() {
    // Page transitions drive the underlying page's secondary animation;
    // dismissing a dialog or popup menu leaves it dismissed.
    if (_route?.secondaryAnimation?.isDismissed == false && _saves.firstPage) {
      unawaited(_load(quiet: true));
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    _saves.removeListener(_savesChanged);
    appRouteObserver.unsubscribe(this);
    _posts?.removePostChangeListener(_postChanged);
    _comments?.removeCommentChangeListener(_commentChanged);
    super.dispose();
  }

  void _postChanged(PostChange change) {
    setState(() {
      switch (change) {
        case PostRemoved(:final uri) || PostWithheld(:final uri):
          _changedPosts[uri] = null;
        case PostReplaced(:final post):
          _changedPosts[post.uri] = post;
      }
    });
  }

  void _commentChanged(CommentView comment) {
    setState(() => _changedComments[comment.uri] = comment);
  }

  Future<void> refresh() => _load();

  void _savesChanged() {
    if (_generation != _saves.generation) {
      _generation = _saves.generation;
      _retry?.cancel();
      _changedPosts.clear();
      _changedComments.clear();
      // A successful reauthentication may already have started its own read.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _saves.canLoad &&
            !_saves.loading &&
            _saves.syncState == null &&
            _saves.message == null) {
          unawaited(_load());
        }
      });
    }
    if (!_saves.needsRecheck) {
      _retry?.cancel();
      _attempt = 0;
    } else if (_retry?.isActive != true && _attempt < _retrySeconds.length) {
      _retry = Timer(Duration(seconds: _retrySeconds[_attempt]), () {
        if (_saves.needsRecheck) {
          unawaited(_load(attempt: _attempt + 1, quiet: true));
        }
      });
    }
  }

  void selectFilter(String filter) {
    if (filter != _saves.filter) {
      unawaited(_load(filter: filter));
    }
  }

  void loadMore() {
    if (!_saves.loading && _saves.hasMore && _saves.message == null) {
      unawaited(_load(more: true));
    }
  }

  Future<void> _load({
    String? filter,
    bool more = false,
    bool quiet = false,
    int attempt = 0,
  }) async {
    _retry?.cancel();
    _attempt = attempt;
    final previous = _saves.indexedItems.toSet();
    final generation = _generation;
    if (quiet) {
      await _saves.load(filter: _saves.filter, quiet: true);
    } else if (more) {
      await _saves.loadMore();
    } else {
      _changedPosts.clear();
      _changedComments.clear();
      if (filter == null) {
        await _saves.refresh();
      } else {
        await _saves.load(filter: filter);
      }
    }
    if (!mounted || generation != _generation) {
      return;
    }
    final hydrator = context.read<ViewerStateHydrator?>();
    final fresh = _saves.indexedItems.where((item) => !previous.contains(item));
    hydrator?.hydrateFeed(
      fresh
          .map((item) => item.post)
          .nonNulls
          .map((post) => FeedViewPost(post: post)),
    );
    hydrator?.hydrateComments(fresh.map((item) => item.comment).nonNulls);
  }

  @override
  Widget build(BuildContext context) {
    final saves = context.watch<SavesProvider>();
    final items = saves.items;
    final quiet =
        saves.needsRecheck &&
        saves.syncState != 'syncing' &&
        _attempt < _retrySeconds.length;
    if (widget._inProfile &&
        items.isEmpty &&
        saves.message == null &&
        (saves.loading || saves.syncState == null || quiet)) {
      return const SliverFillRemaining(child: FullScreenLoading());
    }
    final empty =
        saves.syncState == 'ready' &&
        items.isEmpty &&
        !saves.hasMore &&
        !quiet &&
        !saves.loading &&
        saves.message == null;
    final (title, hint) = switch (saves.filter) {
      _ when saves.libraryEmpty => (
        'No saves yet',
        'Save a post or comment to find it here.',
      ),
      'all' => ('No items to display', 'Pull to refresh.'),
      final filter => ('No saved $filter.', null),
    };
    if (widget._inProfile && empty && !saves.showImportNotice) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Semantics(
          liveRegion: true,
          child: FeedEmptyState(
            icon: Icons.bookmark,
            title: title,
            message: hint,
          ),
        ),
      );
    }
    final status =
        saves.message ??
        switch (saves.syncState) {
          'delayed' when quiet => null,
          'syncing' => 'Syncing saves…',
          'delayed' =>
            'Updating saves… Some changes may take longer to appear.',
          'failed' => 'Could not sync saves.',
          'ready' when empty && !saves.showImportNotice =>
            hint == null ? title : '$title. $hint',
          _ => null,
        };
    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: Column(
          children: [
            if (!widget._inProfile)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final label in ['All', 'Posts', 'Comments'])
                      ChoiceChip(
                        label: Text(label),
                        selected: saves.filter == label.toLowerCase(),
                        onSelected: (selected) {
                          if (selected) {
                            selectFilter(label.toLowerCase());
                          }
                        },
                      ),
                  ],
                ),
              ),
            if (saves.showImportNotice)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          'Some saves couldn’t be imported.',
                          style: TextStyle(
                            color: context.palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: saves.dismissImportNotice,
                      icon: const Icon(
                        Icons.close,
                        size: 18,
                        semanticLabel: 'Dismiss',
                      ),
                    ),
                  ],
                ),
              ),
            if (status != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Semantics(
                  liveRegion: true,
                  child: Text(status, textAlign: TextAlign.center),
                ),
              ),
            if (saves.needsSignIn)
              FilledButton(
                onPressed: savesSignInAction(context, saves, reload: _load),
                child: const Text('Sign in again'),
              )
            else if (!saves.loading &&
                !quiet &&
                ((saves.retryable && saves.syncState != 'ready') ||
                    (saves.retryable && saves.message != null) ||
                    (saves.syncState == null && items.isEmpty) ||
                    saves.syncState == 'syncing' ||
                    saves.syncState == 'delayed'))
              TextButton(
                onPressed: () =>
                    _load(more: saves.hasMore && saves.message != null),
                child: Text(saves.retryable ? 'Retry' : 'Refresh'),
              ),
          ],
        ),
      ),
      SliverList.builder(
        itemCount: items.length,
        itemBuilder: (context, index) => KeyedSubtree(
          key: ValueKey(items[index].subject),
          child: _row(context, items[index]),
        ),
      ),
      if ((saves.loading && (items.isEmpty || saves.hasMore)) ||
          (quiet && items.isEmpty))
        const SliverToBoxAdapter(child: LinearProgressIndicator())
      else if (saves.hasMore)
        SliverToBoxAdapter(
          child: TextButton(
            onPressed: () => _load(more: true),
            child: const Text('Load more'),
          ),
        ),
    ];
    if (widget._inProfile) {
      return SliverMainAxisGroup(slivers: slivers);
    }
    return Scaffold(
      backgroundColor: context.palette.canvas,
      appBar: AppBar(title: const Text('Saved')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: refresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: slivers,
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, SavedItem item) {
    final blocks = context.watch<BlockProvider>();
    final original = item.post ?? item.root;
    final post = _changedPosts.containsKey(original?.uri)
        ? _changedPosts[original?.uri]
        : original;
    final comment = _changedComments[item.subject] ?? item.comment;
    if (post == null ||
        post.record == null ||
        post.isDeleted ||
        post.moderation?.state == ModerationState.removed ||
        blocks.isUserBlocked(post.author.did) ||
        blocks.isCommunityBlocked(post.community.did) ||
        (comment != null &&
            (comment.post.uri != post.uri ||
                comment.isTombstoned ||
                comment.record == null ||
                comment.moderation?.state == ModerationState.removed ||
                blocks.isUserBlocked(comment.author!.did)))) {
      return ListTile(
        title: const Text('Item unavailable'),
        trailing: SaveButton.unavailable(item.subject),
      );
    }
    if (comment == null) {
      return PostCard(post: FeedViewPost(post: post), sessionStamp: null);
    }
    void openThread() {
      final root = Uri.encodeComponent(post.uri);
      final reply = Uri.encodeQueryComponent(comment.uri);
      context.push('/post/$root?comment=$reply');
    }

    final card = InkWell(
      onTap: openThread,
      excludeFromSemantics: true,
      child: CommentCard(
        comment: comment,
        parentPost: post,
        sessionStamp: null,
        showThreadLine: false,
        onTap: openThread,
      ),
    );
    if (!post.isSensitive || comment.isSensitive) {
      return card;
    }
    return _SensitiveReply(subject: item.subject, child: card);
  }
}

// CommentCard handles its own warning but not a sensitive root post.
class _SensitiveReply extends StatefulWidget {
  const _SensitiveReply({required this.subject, required this.child});
  final String subject;
  final Widget child;

  @override
  State<_SensitiveReply> createState() => _SensitiveReplyState();
}

class _SensitiveReplyState extends State<_SensitiveReply> {
  bool _concealed = true;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: SensitiveContentBanner(
              concealed: _concealed,
              onToggle: () => setState(() => _concealed = !_concealed),
            ),
          ),
          if (_concealed) SaveButton.unavailable(widget.subject),
        ],
      ),
      if (!_concealed) widget.child,
    ],
  );
}
