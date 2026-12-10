import 'package:flutter/foundation.dart';

import '../models/post.dart';
import '../models/post_get_result.dart';

sealed class PostChange {
  const PostChange();
}

final class PostRemoved extends PostChange {
  const PostRemoved(this.uri);

  final String uri;
}

final class PostReplaced extends PostChange {
  const PostReplaced(this.post);

  final PostView post;
}

/// A removed post stays where it is shown, as [tombstone].
final class PostWithheld extends PostChange {
  const PostWithheld(this.tombstone);

  final PostTombstone tombstone;

  String get uri => tombstone.uri;
}

typedef PostChangeListener = void Function(PostChange change);

class PostChangeBroadcast {
  final List<PostChangeListener> _listeners = [];

  void removePost(String uri) => _dispatch(PostRemoved(uri));

  void replacePost(PostView post) => _dispatch(PostReplaced(post));

  void withholdPost(PostTombstone tombstone) =>
      _dispatch(PostWithheld(tombstone));

  void addPostChangeListener(PostChangeListener listener) {
    _listeners.add(listener);
  }

  void removePostChangeListener(PostChangeListener listener) {
    _listeners.remove(listener);
  }

  void _dispatch(PostChange change) {
    // Copied so a listener may remove itself while being notified. A
    // throwing listener is reported and must not stop the ones after it.
    for (final listener in List<PostChangeListener>.of(_listeners)) {
      try {
        listener(change);
      } on Object catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'post change broadcast',
            context: ErrorDescription('while notifying a post change listener'),
          ),
        );
      }
    }
  }
}
