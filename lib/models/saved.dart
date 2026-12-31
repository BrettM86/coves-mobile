import 'comment.dart';
import 'post.dart';

class SaveException implements Exception {
  const SaveException(this.code);

  final String code;
}

class SavedPage {
  const SavedPage({
    required this.items,
    required this.syncState,
    this.reason,
    this.cursor,
    this.retryable,
  });

  factory SavedPage.fromJson(Map<String, dynamic> json) => SavedPage(
    items: (json['items'] as List<dynamic>)
        .map((row) => SavedItem.fromJson(row as Map<String, dynamic>))
        .toList(),
    syncState: json['syncState'] as String,
    cursor: json['cursor'] as String?,
    reason: json['reason'] as String?,
    retryable: json['retryable'] as bool?,
  );

  final List<SavedItem> items;
  final String syncState;
  final String? reason;
  final String? cursor;
  final bool? retryable;
}

class SavedItem {
  const SavedItem({
    required this.subject,
    required this.saveVersion,
    this.post,
    this.comment,
    this.root,
  });

  factory SavedItem.fromJson(Map<String, dynamic> json) {
    final subject = json['subject'] as String;
    final version = json['saveVersion'] as String;
    final view = json['view'] as Map<String, dynamic>;
    const prefix = 'social.coves.actor.getSaved#';
    PostView? post;
    CommentView? comment;
    PostView? root;
    switch (view[r'$type']) {
      case '${prefix}savedPost':
        post = PostView.fromJson(view['post'] as Map<String, dynamic>);
      case '${prefix}savedComment':
        comment = CommentView.fromJson(view['comment'] as Map<String, dynamic>);
        root = PostView.fromJson(view['root'] as Map<String, dynamic>);
      // Unavailable or unknown variants remain removable by version.
    }
    if (version.isEmpty || (post?.uri ?? comment?.uri ?? subject) != subject) {
      throw const SaveException('InvalidResponse');
    }
    return SavedItem(
      subject: subject,
      saveVersion: version,
      post: post,
      comment: comment,
      root: root,
    );
  }

  final String subject;
  final String saveVersion;
  final PostView? post;
  final CommentView? comment;
  final PostView? root;
}
