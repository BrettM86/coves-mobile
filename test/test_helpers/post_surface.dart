// A surface showing one post card that subscribes to PostChangeBroadcast,
// so a test can watch a production action replace or remove the post.
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// A surface showing one post card, as a feed does: it applies a published
/// replacement of its post in place, drops the card when the post is
/// published as removed, and keeps its own session stamp.
///
/// With [stampFollowsSession] the surface re-stamps its card with the
/// current session key, as a surface reloaded under a new session would, so
/// any post it is handed after a session change would show that post's
/// admin items.
class PostSurface extends StatefulWidget {
  const PostSurface({
    required this.initialPost,
    required this.broadcast,
    required this.sessionStamp,
    this.stampFollowsSession = false,
    super.key,
  });

  final PostView initialPost;
  final PostChangeBroadcast broadcast;
  final Object? sessionStamp;
  final bool stampFollowsSession;

  @override
  State<PostSurface> createState() => _PostSurfaceState();
}

class _PostSurfaceState extends State<PostSurface> {
  late FeedViewPost _post = FeedViewPost(post: widget.initialPost);
  bool _removed = false;

  @override
  void initState() {
    super.initState();
    widget.broadcast.addPostChangeListener(_onPostChanged);
  }

  @override
  void dispose() {
    widget.broadcast.removePostChangeListener(_onPostChanged);
    super.dispose();
  }

  void _onPostChanged(PostChange change) {
    if (change is PostReplaced && change.post.uri == _post.post.uri) {
      setState(() => _post = _post.copyWith(post: change.post));
    } else if (change is PostRemoved && change.uri == _post.post.uri) {
      setState(() => _removed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_removed) {
      return const SizedBox.shrink();
    }
    final stamp = widget.stampFollowsSession
        ? context.watch<ViewerAuthorityProvider>().sessionKey
        : widget.sessionStamp;
    return PostCard(post: _post, sessionStamp: stamp);
  }
}
