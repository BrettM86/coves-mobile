import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/widgets/icons/reply_icon.dart';
import 'package:coves_flutter/widgets/post_action_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/semantics_helpers.dart';
import 'a11y_helpers.dart';

FeedViewPost _post({int score = 4, int commentCount = 56}) => FeedViewPost(
  post: PostView(
    uri: 'at://did:plc:author/social.coves.community.post/123',
    cid: 'cid123',
    rkey: '123',
    author: AuthorView(did: 'did:plc:author', handle: 'author.test'),
    community: CommunityRef(did: 'did:plc:community', name: 'test-community'),
    createdAt: DateTime(2024),
    indexedAt: DateTime(2024),
    stats: PostStats(
      upvotes: score + 1,
      downvotes: 1,
      score: score,
      commentCount: commentCount,
    ),
  ),
);

void main() {
  late int saves;
  late int commentCountTaps;
  late int commentInputTaps;

  setUp(() {
    saves = 0;
    commentCountTaps = 0;
    commentInputTaps = 0;
  });

  Future<void> pumpBar(
    WidgetTester tester, {
    FeedViewPost? post,
    bool isSaved = false,
    double width = 400,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          bottomNavigationBar: PostActionBar(
            post: post ?? _post(),
            isSaved: isSaved,
            onVoteTap: () {},
            onSaveTap: () => saves++,
            onCommentCountTap: () => commentCountTaps++,
            onCommentInputTap: () => commentInputTaps++,
          ),
        ),
      ),
    );
  }

  Finder save() => find.bySemanticsLabel(RegExp('^Save post'));
  Finder unsave() => find.bySemanticsLabel(RegExp('^Unsave post'));
  Finder commentCount(String label) => find.bySemanticsLabel(RegExp('^$label'));
  Finder composer() => find.bySemanticsLabel(RegExp(r'^Comment$'));

  testWidgets('B4 Save post is labelled exactly, at least 48x48, and acts', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpBar(tester);

    expect(tester.getSemantics(save()).label, 'Save post');
    expect(
      tester.getSemantics(save()),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expectTapTargetAtLeast48(tester, save());

    activateBySemantics(tester, save());
    expect(saves, 1);

    await tapInsideAddedArea(
      tester,
      save(),
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(find.byIcon(Icons.bookmark_border)),
        width: 41,
        height: 24,
      ),
    );
    expect(saves, 2);
    handle.dispose();
  });

  testWidgets('B4 a saved post announces exactly "Unsave post"', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpBar(tester, isSaved: true);

    expect(tester.getSemantics(unsave()).label, 'Unsave post');
    expectTapTargetAtLeast48(tester, unsave());
    activateBySemantics(tester, unsave());
    expect(saves, 1);
    handle.dispose();
  });

  testWidgets('B3/B4 comment count is announced once, 48x48, and acts', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpBar(tester);

    final button = commentCount('View 56 comments');
    expect(tester.getSemantics(button).label, 'View 56 comments');
    expect(announcedLabels(tester, button), isNot(contains('56')));
    expectTapTargetAtLeast48(tester, button);

    activateBySemantics(tester, button);
    expect(commentCountTaps, 1);

    await tapInsideAddedArea(
      tester,
      button,
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(find.byType(ReplyIcon)),
        width: 39,
        height: 22,
      ),
    );
    expect(commentCountTaps, 2);
    handle.dispose();
  });

  testWidgets('B3 comment count singular label', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpBar(tester, post: _post(commentCount: 1));

    expect(
      tester.getSemantics(commentCount('View 1 comment')).label,
      'View 1 comment',
    );
    handle.dispose();
  });

  testWidgets('B4 the Comment composer entry is a 48-tall button that acts', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpBar(tester);

    expect(
      tester.getSemantics(composer()),
      isSemantics(label: 'Comment', isButton: true, hasTapAction: true),
    );
    expect(
      tester.getSemantics(composer()).rect.height,
      greaterThanOrEqualTo(48),
    );

    activateBySemantics(tester, composer());
    expect(commentInputTaps, 1);

    // A tap in the 4px band outside the 40-tall pill opens the composer.
    await tapInsideAddedArea(
      tester,
      composer(),
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(composer()),
        width: tester.getSize(composer()).width,
        height: 40,
      ),
    );
    expect(commentInputTaps, 2);
    handle.dispose();
  });

  testWidgets('B4 at 320px with large counts every control fits and acts', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpBar(tester, post: _post(score: 1234), isSaved: true, width: 320);
    expect(tester.takeException(), isNull);

    for (final control in [
      composer(),
      find.bySemanticsLabel('Upvote post'),
      unsave(),
      commentCount('View 56 comments'),
    ]) {
      expect(tester.getSemantics(control), isSemantics(hasTapAction: true));
      expect(
        tester.getSemantics(control).rect.height,
        greaterThanOrEqualTo(48),
      );
    }
    for (final control in [
      find.bySemanticsLabel('Upvote post'),
      unsave(),
      commentCount('View 56 comments'),
    ]) {
      expectTapTargetAtLeast48(tester, control);
    }
    expect(tester.getSemantics(unsave()).label, 'Unsave post');
    expect(
      tester.getSemantics(commentCount('View 56 comments')).label,
      'View 56 comments',
    );
    handle.dispose();
  });
}
