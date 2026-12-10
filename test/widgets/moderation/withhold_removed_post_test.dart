// After a removal, withholdRemovedPost re-reads the post: a live view the
// server still returns (the author's own removed post) replaces the post in
// place instead of taking it off every surface.
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/widgets/moderation/post_admin_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../../test_helpers/mod_tools_report_fixtures.dart';
import '../../test_helpers/test_mocks.dart';

void main() {
  setUpAll(() => provideDummy<PostGetResult>(const PostGetNotFound('dummy')));

  test('a live read after the removal replaces the post in place', () async {
    final api = MockCovesApiService();
    final broadcast = PostChangeBroadcast();
    final changes = <PostChange>[];
    broadcast.addPostChangeListener(changes.add);
    final post = reportPostView();
    when(api.getPost(post.uri)).thenAnswer((_) async => PostGetSuccess(post));

    final refreshed = await withholdRemovedPost(
      apiService: api,
      broadcast: broadcast,
      postUri: post.uri,
      sessionChanged: () => false,
    );

    expect(refreshed, isTrue);
    expect(changes, hasLength(1));
    expect(
      changes.single,
      isA<PostReplaced>().having((change) => change.post, 'post', post),
    );
  });

  test(
    'a live read that lands after the session changed removes the post',
    () async {
      final api = MockCovesApiService();
      final broadcast = PostChangeBroadcast();
      final changes = <PostChange>[];
      broadcast.addPostChangeListener(changes.add);
      final post = reportPostView();
      var changed = false;
      when(api.getPost(post.uri)).thenAnswer((_) async {
        changed = true;
        return PostGetSuccess(post);
      });

      await withholdRemovedPost(
        apiService: api,
        broadcast: broadcast,
        postUri: post.uri,
        sessionChanged: () => changed,
      );

      expect(changes.single, isA<PostRemoved>());
    },
  );
}
