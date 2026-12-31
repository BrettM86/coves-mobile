// The Likes tab on a profile: only the signed-in viewer's own profile has
// one, and opening it loads that viewer's liked posts and comments once.
//
// Filter control contract: while the Likes tab is selected, a glyph button
// with tooltip 'Filter likes' sits inside the Likes tab item, right of its
// label, in the tab bar (key 'profile_tab_bar'). It opens a menu whose
// entries are the texts 'All', 'Posts' and 'Comments'; tapping an entry
// selects that filter, and scrolling closes the menu. Tests find it with
// find.byTooltip('Filter likes') and then find.text('<entry>').last (the
// profile's own 'Posts' and 'Comments' tabs share those texts).

import 'dart:async';
import 'dart:ui' as ui;

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/liked_item.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/saved.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/saves_provider.dart';
import 'package:coves_flutter/screens/home/profile_screen.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/icons/lucide_icon_painter.dart';
import 'package:coves_flutter/widgets/icons/lucide_paths.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const String myDid = 'did:plc:me';
const String myHandle = 'me.coves.test';
const String otherDid = 'did:plc:other';
const String otherHandle = 'other.coves.test';
const String likedPostTitle = 'A post I liked';
const String secondLikedPostTitle = 'Another post I liked';
const String ownPostTitle = 'A post I wrote';
const String anotherDid = 'did:plc:another-account';
const String likedCommentText = 'A comment I liked';
const String rootPostUri =
    'at://did:plc:community/social.coves.community.post/root';
const String likedCommentUri =
    'at://did:plc:commenter/social.coves.community.comment/liked-comment';

FeedViewPost _post(String rkey, String title) {
  return FeedViewPost(
    post: PostView(
      uri: 'at://did:plc:community/social.coves.community.post/$rkey',
      cid: 'cid-$rkey',
      rkey: rkey,
      author: AuthorView(did: 'did:plc:author', handle: 'author.coves.test'),
      community: CommunityRef(did: 'did:plc:community', name: 'test-community'),
      createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
      indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
      record: PostRecord(title: title, content: 'body'),
      stats: PostStats(upvotes: 1, downvotes: 0, score: 1, commentCount: 0),
    ),
  );
}

FeedViewPost _likedPost() => _post('liked', likedPostTitle);

LikedPost _liked(FeedViewPost feedViewPost) => LikedPost(feedViewPost);

/// A liked comment by someone else on the post at [rootPostUri]; the item
/// carries that root post's view.
LikedComment _commentLike(String rkey, String content) {
  return LikedComment(
    comment: CommentView(
      uri: 'at://did:plc:commenter/social.coves.community.comment/$rkey',
      cid: 'cid-$rkey',
      record: CommentRecord(content: content),
      createdAt: DateTime.parse('2025-01-02T12:00:00Z'),
      indexedAt: DateTime.parse('2025-01-02T12:00:00Z'),
      author: AuthorView(
        did: 'did:plc:commenter',
        handle: 'commenter.coves.test',
      ),
      post: CommentRef(uri: rootPostUri, cid: 'cid-root'),
      stats: const CommentStats(score: 1, upvotes: 1),
    ),
    post: _post('root', 'The post that comment replies to').post,
  );
}

LikedComment _likedComment() => _commentLike('liked-comment', likedCommentText);

class _ProfileApi extends MockCovesApiService {
  Future<SavedPage>? savedPage;

  @override
  ({Object? session, String origin}) get savesContext =>
      (session: myDid, origin: 'profile.test');

  @override
  Future<SavedPage> getSaved({
    String filter = 'all',
    String? cursor,
    int limit = 50,
  }) async {
    final response = savedPage;
    if (response != null) {
      return response;
    }
    final post = _post('saved', 'A post I saved').post;
    final reply = _commentLike('saved-comment', 'A comment I saved');
    return SavedPage(
      syncState: 'ready',
      items: [
        if (filter == 'all' || filter == 'posts')
          SavedItem(subject: post.uri, saveVersion: 'v1', post: post),
        if (filter == 'all' || filter == 'comments')
          SavedItem(
            subject: reply.uri,
            saveVersion: 'v1',
            comment: reply.comment,
            root: reply.post,
          ),
      ],
    );
  }
}

void main() {
  late FakeAuthProvider authProvider;
  late MockCovesApiService apiService;

  setUp(() {
    authProvider = FakeAuthProvider(
      signedInDid: myDid,
      signedInHandle: myHandle,
    );
    apiService = _ProfileApi();
    when(apiService.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    for (final (did, handle) in [(myDid, myHandle), (otherDid, otherHandle)]) {
      when(apiService.getProfile(actor: did))
          .thenAnswer((_) async => UserProfile(did: did, handle: handle));
      when(
        apiService.getAuthorPosts(
          actor: did,
          filter: anyNamed('filter'),
          community: anyNamed('community'),
          limit: anyNamed('limit'),
          cursor: anyNamed('cursor'),
        ),
      ).thenAnswer((_) async => TimelineResponse(feed: []));
    }
  });

  tearDown(() {
    authProvider.dispose();
  });

  void stubLikes(List<LikedItem> feed) {
    when(
      apiService.getActorLikes(
        actor: anyNamed('actor'),
        filter: anyNamed('filter'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => LikesResponse(feed: feed));
  }

  /// Every getActorLikes request as (actor, cursor).
  late List<(String, String?)> likesRequests;

  /// Every getActorLikes request as (filter, cursor).
  late List<(LikesFilter, String?)> likesFilterRequests;

  /// Answers getActorLikes with [pages] in order (the last repeats); a page
  /// may be an exception to throw, or a Future (a Completer's) to answer
  /// later.
  void stubLikesPages(List<Object> pages) {
    likesRequests = <(String, String?)>[];
    likesFilterRequests = <(LikesFilter, String?)>[];
    var call = 0;
    when(
      apiService.getActorLikes(
        actor: anyNamed('actor'),
        filter: anyNamed('filter'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((invocation) async {
      likesRequests.add((
        invocation.namedArguments[#actor] as String,
        invocation.namedArguments[#cursor] as String?,
      ));
      likesFilterRequests.add((
        invocation.namedArguments[#filter] as LikesFilter,
        invocation.namedArguments[#cursor] as String?,
      ));
      final page = pages[call < pages.length ? call : pages.length - 1];
      call++;
      if (page is Exception) {
        throw page;
      }
      if (page is Future<LikesResponse>) {
        return page;
      }
      return page as LikesResponse;
    });
  }

  /// Whether the profile tab labeled [label] is the selected one (the
  /// selected tab's label is bold).
  bool isTabSelected(WidgetTester tester, String label) {
    final labelText = tester.widget<Text>(find.text(label));
    return labelText.style?.fontWeight == FontWeight.bold;
  }

  Finder postCardWithTitle(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(PostCard));

  Finder commentCardWithText(String text) =>
      find.ancestor(of: find.text(text), matching: find.byType(CommentCard));

  /// Every location the app routed to under /post/, as the full location.
  late List<String> openedPostLocations;

  Future<void> pumpProfile(
    WidgetTester tester, {
    String? actor,
    bool withSaves = false,
    Size size = const Size(540, 960),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    openedPostLocations = <String>[];
    final router = GoRouter(
      initialLocation: '/profile',
      routes: [
        GoRoute(
          path: '/profile',
          builder: (context, state) => ProfileScreen(actor: actor),
        ),
        GoRoute(
          path: '/post/:uri',
          builder: (context, state) {
            openedPostLocations.add(state.uri.toString());
            return const Scaffold(body: Text('Post placeholder'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ...profileScreenProviders(
            auth: authProvider,
            apiService: apiService,
            commentService: MockCommentService(),
          ),
          if (withSaves)
            ChangeNotifierProvider(
              create: (_) => SavesProvider(
                apiService: apiService,
                authProvider: authProvider,
              ),
            ),
        ],
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
    await pumpFrames(tester);
  }

  /// Chooses [entry] ('All', 'Posts' or 'Comments') in the Likes tab's
  /// filter control.
  Future<void> chooseLikesFilter(WidgetTester tester, String entry) async {
    await tester.tap(find.byTooltip('Filter likes'));
    await pumpFrames(tester);
    await tester.tap(find.text(entry).last);
    await pumpFrames(tester);
  }

  const phone = Size(390, 844);
  Finder profileTabBar() => find.byKey(const ValueKey('profile_tab_bar'));

  Finder tabIcon(String label) => find.descendant(
    of: profileTabBar(),
    matching: switch (label) {
      'Posts' => find.byIcon(Icons.grid_view),
      'Comments' => find.byIcon(Icons.chat_bubble_outline),
      'Likes' => find.byWidgetPredicate(
        (widget) => widget is LucideGlyph && widget.paths == LucidePaths.heart,
      ),
      'Saves' => find.byIcon(Icons.bookmark_border),
      _ => throw ArgumentError(label),
    },
  );

  void expectOnPhone(WidgetTester tester, Finder target) {
    expect(target, findsOneWidget);
    final rect = tester.getRect(target);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(phone.width));
  }

  final tabRows = <({String name, String? actor, Matcher privateTab})>[
    (name: 'own profile', actor: null, privateTab: findsOneWidget),
    (
      name: 'another user\'s profile',
      actor: otherDid,
      privateTab: findsNothing,
    ),
  ];
  for (final row in tabRows) {
    testWidgets('the ${row.name} shows its tabs', (tester) async {
      stubLikes([]);
      await pumpProfile(tester, actor: row.actor, withSaves: true, size: phone);

      expect(find.text('Posts'), findsOneWidget);
      expect(find.text('Comments'), findsOneWidget);
      expect(find.text('Likes'), row.privateTab);
      expect(find.text('Saves'), row.privateTab);
      if (row.actor == null) {
        expect(
          tester.getCenter(find.text('Saves')).dx,
          greaterThan(tester.getCenter(find.text('Likes')).dx),
        );
      }
    });
  }

  for (final size in [phone, const Size(800, 960)]) {
    testWidgets(
      'own profile at ${size.width}px evenly spaces natural-width tab labels',
      (tester) async {
        await pumpProfile(tester, withSaves: true, size: size);
        // Measure the strip, not the viewport: Ahem can push Saves offscreen.
        final gaps = <double>[];
        double? previousRight;
        for (final label in ['Posts', 'Comments', 'Likes', 'Saves']) {
          final icon = tester.getRect(tabIcon(label));
          final text = find.text(label);
          final bounds = tester.getRect(text);
          final paragraph = tester.renderObject<RenderBox>(text);
          expect(
            bounds.width,
            closeTo(paragraph.getMaxIntrinsicWidth(double.infinity), 1),
            reason: label,
          );
          expect(icon.right, lessThan(bounds.left));
          if (previousRight != null) {
            gaps.add(icon.left - previousRight);
          }
          previousRight = bounds.right;
        }
        expect(gaps, everyElement(greaterThanOrEqualTo(16)));
        expect(gaps, everyElement(closeTo(gaps.first, 1)));
      },
    );
  }

  testWidgets('dragging the strip reveals Saves without leaving Posts', (
    tester,
  ) async {
    await pumpProfile(tester, withSaves: true, size: phone);
    final saves = find.text('Saves');
    final before = tester.getCenter(saves).dx;
    await tester.dragFrom(
      tester.getCenter(profileTabBar()) + const Offset(140, 0),
      const Offset(-300, 0),
    );
    await pumpFrames(tester);
    expect(tester.getCenter(saves).dx, lessThan(before));
    expectOnPhone(tester, saves);
    expect(isTabSelected(tester, 'Posts'), isTrue);
  });

  testWidgets('swiping profile content moves through all four tabs and back', (
    tester,
  ) async {
    when(
      apiService.getActorComments(
        actor: myDid,
        community: anyNamed('community'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => ActorCommentsResponse(comments: []));
    stubLikes([_liked(_likedPost())]);
    await pumpProfile(tester, withSaves: true, size: phone);
    expect(isTabSelected(tester, 'Posts'), isTrue);

    // Measure relative edges so scrolling the entire strip doesn't count.
    double likesToSavesGap() =>
        tester.getRect(tabIcon('Saves')).left -
        tester.getRect(find.text('Likes')).right;
    final initialGap = likesToSavesGap();

    Future<void> swipe(double dx, String tab) async {
      final gesture = await tester.startGesture(Offset(dx < 0 ? 320 : 70, 620));
      await gesture.moveBy(Offset(dx / 2, 0));
      await tester.pump();
      expect(likesToSavesGap(), closeTo(initialGap, 1));
      await gesture.moveBy(Offset(dx / 2, 0));
      await gesture.up();
      // The strip scrolls the selected filter into view after the page snaps.
      await tester.pumpAndSettle();
      expect(likesToSavesGap(), closeTo(initialGap, 1));
      expect(
        isTabSelected(tester, tab),
        isTrue,
        reason: 'Expected $tab after swipe',
      );
      expectOnPhone(tester, find.text(tab));
      expectOnPhone(tester, tabIcon(tab));
      if (tab == 'Likes' || tab == 'Saves') {
        final filter = find.byTooltip('Filter ${tab.toLowerCase()}');
        expectOnPhone(tester, filter.hitTestable());
      }
    }

    await swipe(-250, 'Comments');
    await swipe(-250, 'Likes');
    expect(postCardWithTitle(likedPostTitle), findsOneWidget);
    await swipe(-250, 'Saves');
    expect(postCardWithTitle('A post I saved'), findsOneWidget);
    await swipe(250, 'Likes');
    expect(postCardWithTitle(likedPostTitle), findsOneWidget);
    await swipe(250, 'Comments');
    await swipe(250, 'Posts');
  });

  testWidgets('partial profile drag follows the finger and cancels back', (
    tester,
  ) async {
    when(
      apiService.getActorComments(
        actor: myDid,
        community: anyNamed('community'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => ActorCommentsResponse(comments: []));
    await pumpProfile(tester, withSaves: true, size: phone);
    final body = find.text('No posts yet');
    final before = tester.getCenter(body);

    Rect underline() {
      final strip = find.descendant(
        of: profileTabBar(),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.foregroundPainter != null,
        ),
      );
      final canvas = TestRecordingCanvas();
      tester
          .widget<CustomPaint>(strip)
          .foregroundPainter!
          .paint(canvas, tester.getSize(strip));
      final draw = canvas.invocations.singleWhere(
        (call) => call.invocation.memberName == #drawRRect,
      );
      final line = draw.invocation.positionalArguments.first as RRect;
      return line.outerRect.shift(tester.getTopLeft(strip));
    }

    final underlineBefore = underline();
    final commentsLeft = tester.getTopLeft(tabIcon('Comments')).dx;
    final commentsRight = tester.getTopRight(find.text('Comments')).dx;
    final gesture = await tester.startGesture(const Offset(320, 620));
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    final first = tester.getCenter(body);
    final underlineFirst = underline();
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    final second = tester.getCenter(body);
    final underlineSecond = underline();
    await gesture.cancel();
    await pumpFrames(tester);
    final underlineAfter = underline();

    expect(first.dx, lessThan(before.dx - 10));
    expect(second.dx - first.dx, closeTo(-40, 3));
    expect(tester.getCenter(body).dx, closeTo(before.dx, 1));
    expect(isTabSelected(tester, 'Posts'), isTrue);
    for (final (position, painted) in [
      (first, underlineFirst),
      (second, underlineSecond),
    ]) {
      final fraction = (before.dx - position.dx) / phone.width;
      expect(
        painted.left,
        closeTo(
          ui.lerpDouble(underlineBefore.left, commentsLeft, fraction)!,
          2,
        ),
        reason: 'Underline left follows the page fraction',
      );
      expect(
        painted.right,
        closeTo(
          ui.lerpDouble(underlineBefore.right, commentsRight, fraction)!,
          2,
        ),
        reason: 'Underline right follows the page fraction',
      );
    }
    expect(underlineAfter.left, closeTo(underlineBefore.left, 1));
    expect(underlineAfter.right, closeTo(underlineBefore.right, 1));
  });

  for (final tab in ['Posts', 'Comments', 'Likes', 'Saves']) {
    testWidgets('empty profile $tab has a feed-style 64px category icon', (
      tester,
    ) async {
      stubLikes([]);
      when(
        apiService.getActorComments(
          actor: myDid,
          community: anyNamed('community'),
          limit: anyNamed('limit'),
          cursor: anyNamed('cursor'),
        ),
      ).thenAnswer((_) async => ActorCommentsResponse(comments: []));
      (apiService as _ProfileApi).savedPage = Future.value(
        const SavedPage(syncState: 'ready', items: []),
      );
      await pumpProfile(tester, withSaves: true, size: phone);
      await tester.ensureVisible(find.text(tab));
      await pumpFrames(tester);
      await tester.tap(find.text(tab));
      await pumpFrames(tester);

      final emptyText = find.textContaining('No ${tab.toLowerCase()} yet');
      expect(emptyText, findsOneWidget);
      final glyph = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byWidgetPredicate(
          (widget) => widget is Icon && widget.size == 64,
        ),
      );
      expect(glyph, findsOneWidget);
      expect(tester.getSize(glyph), const Size(64, 64));
      expect(
        tester.getBottomLeft(glyph).dy,
        lessThan(tester.getTopLeft(emptyText).dy),
      );
      if (tab == 'Posts') {
        expect(tester.widget<Icon>(glyph).icon, Icons.forum);
      }
    });
  }

  testWidgets('own profile menu shows Settings but no Saved destination', (
    tester,
  ) async {
    await pumpProfile(tester, withSaves: true);
    await tester.tap(find.byTooltip('Menu'));
    await pumpFrames(tester);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Saved'), findsNothing);
  });

  testWidgets('profile Saves recovers by pulling down after polling stops', (
    tester,
  ) async {
    final api = (apiService as _ProfileApi)
      ..savedPage = Future.value(
        const SavedPage(syncState: 'syncing', items: []),
      );
    await pumpProfile(tester, withSaves: true, size: phone);
    await tester.ensureVisible(find.text('Saves'));
    await pumpFrames(tester);
    await tester.tap(find.text('Saves'));
    await pumpFrames(tester);

    final hint = find.text('Pull down to refresh');
    for (final seconds in [1, 2, 4]) {
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('No saves yet'), findsNothing);
      expect(find.textContaining('No items to display'), findsNothing);
      expect(find.textContaining('Syncing saves'), findsNothing);
      expect(find.text('Refresh'), findsNothing);
      expect(hint, findsNothing);
      await tester.pump(Duration(seconds: seconds));
      await tester.pump();
    }
    expect(hint, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('No saves yet'), findsNothing);
    expect(find.textContaining('Syncing saves'), findsNothing);
    expect(find.text('Refresh'), findsNothing);
    expect(find.text('Retry'), findsNothing);

    api.savedPage = null;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(isTabSelected(tester, 'Saves'), isTrue);
    expect(postCardWithTitle('A post I saved'), findsOneWidget);
    expect(hint, findsNothing);
  });

  testWidgets('initial profile Saves loading has no linear progress strip', (
    tester,
  ) async {
    final page = Completer<SavedPage>();
    (apiService as _ProfileApi).savedPage = page.future;
    await pumpProfile(tester, withSaves: true, size: phone);
    await tester.ensureVisible(find.text('Saves'));
    await pumpFrames(tester);
    await tester.tap(find.text('Saves'));
    await pumpFrames(tester);

    try {
      final context = tester.element(find.byType(ProfileScreen));
      expect(context.read<SavesProvider>().loading, isTrue);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    } finally {
      page.complete(const SavedPage(syncState: 'ready', items: []));
      await pumpFrames(tester);
    }
  });

  testWidgets(
    'Filter saves narrows saved cards independently of Filter likes',
    (tester) async {
      stubLikesPages([
        LikesResponse(feed: [_liked(_likedPost()), _likedComment()]),
        LikesResponse(feed: [_likedComment()]),
      ]);
      await pumpProfile(tester, withSaves: true, size: phone);
      await tester.ensureVisible(find.text('Likes'));
      await pumpFrames(tester);
      await tester.tap(find.text('Likes'));
      await pumpFrames(tester);
      await chooseLikesFilter(tester, 'Comments');
      expect(find.byTooltip('Filter saves'), findsNothing);
      expect(find.text('Saves'), findsOneWidget);
      await tester.ensureVisible(find.text('Saves'));
      await pumpFrames(tester);
      await tester.tap(find.text('Saves'));
      await pumpFrames(tester);
      expect(find.byTooltip('Filter likes'), findsNothing);
      final post = postCardWithTitle('A post I saved');
      final comment = commentCardWithText('A comment I saved');
      expect(post, findsOneWidget);
      expect(comment, findsOneWidget);

      Future<void> chooseSaveFilter(String entry) async {
        await tester.tap(find.byTooltip('Filter saves'));
        await pumpFrames(tester);
        await tester.tap(find.widgetWithText(MenuItemButton, entry));
        await pumpFrames(tester);
      }

      await chooseSaveFilter('Comments');
      expect(post, findsNothing);
      expect(comment, findsOneWidget);
      await chooseSaveFilter('All');
      expect(post, findsOneWidget);
      expect(comment, findsOneWidget);
      await chooseSaveFilter('Posts');
      expect(post, findsOneWidget);
      expect(comment, findsNothing);
      await tester.tap(find.text('Likes'));
      await pumpFrames(tester);
      expect(commentCardWithText(likedCommentText), findsOneWidget);
      expect(postCardWithTitle(likedPostTitle), findsNothing);
    },
  );

  testWidgets('the likes filter control is at least 48x48', (tester) async {
    stubLikes([_liked(_likedPost())]);
    await pumpProfile(tester);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    final size = tester.getSize(
      find
          .descendant(
            of: find.byTooltip('Filter likes'),
            matching: find.byType(GestureDetector),
          )
          .first,
    );
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });

  // The selected Likes tab carries a 48px filter target beside its label.
  for (final textScale in <double>[1.5, 2]) {
    testWidgets('the selected Likes tab with its filter fits a 320-wide '
        'screen at text scale $textScale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      stubLikes([_liked(_likedPost())]);
      await pumpProfile(tester, size: const Size(320, 960));

      await tester.ensureVisible(find.text('Likes'));
      await pumpFrames(tester);
      await tester.tap(find.text('Likes'));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Filter likes'), findsOneWidget);
    });
  }

  testWidgets('opening Likes on the own profile loads the liked posts once', (
    tester,
  ) async {
    stubLikes([_liked(_likedPost())]);
    await pumpProfile(tester);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    expect(
      find.ancestor(
        of: find.text(likedPostTitle),
        matching: find.byType(PostCard),
      ),
      findsOneWidget,
    );

    // Leaving and returning to the tab reuses the loaded page.
    await tester.ensureVisible(find.text('Posts'));
    await pumpFrames(tester);
    await tester.tap(find.text('Posts'));
    await pumpFrames(tester);
    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    verify(
      apiService.getActorLikes(
        actor: myDid,
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).called(1);
    expect(find.text(likedPostTitle), findsOneWidget);
  });

  testWidgets('pull-to-refresh on the own profile opened by handle keeps '
      'the Likes tab and refreshes the likes', (tester) async {
    // Enough likes to make the profile scrollable, so it can be pulled.
    stubLikesPages(<Object>[
      LikesResponse(
        feed: <LikedItem>[
          _liked(_likedPost()),
          for (var i = 1; i <= 5; i++)
            _liked(_post('filler-$i', 'Filler like $i')),
        ],
      ),
    ]);
    // The refresh's profile fetch is still in flight for at least a frame,
    // as over a real network.
    final refreshedProfile = Completer<UserProfile>();
    var handleLookups = 0;
    when(apiService.getProfile(actor: myHandle)).thenAnswer((_) {
      handleLookups++;
      if (handleLookups == 1) {
        return Future.value(UserProfile(did: myDid, handle: myHandle));
      }
      return refreshedProfile.future;
    });

    await pumpProfile(tester, actor: myHandle);
    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);
    expect(postCardWithTitle(likedPostTitle), findsOneWidget);
    expect(likesRequests, <(String, String?)>[(myDid, null)]);

    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 600),
      1000,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    refreshedProfile.complete(UserProfile(did: myDid, handle: myHandle));
    await pumpFrames(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(handleLookups, 2);
    expect(find.text('Likes'), findsOneWidget);
    expect(isTabSelected(tester, 'Likes'), isTrue);
    expect(postCardWithTitle(likedPostTitle), findsOneWidget);
    expect(likesRequests, <(String, String?)>[(myDid, null), (myDid, null)]);
  });

  testWidgets('a short first page of likes loads the next page to fill the '
      'screen', (tester) async {
    stubLikesPages(<Object>[
      LikesResponse(feed: <LikedItem>[_liked(_likedPost())], cursor: 'c1'),
      LikesResponse(
        feed: <LikedItem>[_liked(_post('liked-2', secondLikedPostTitle))],
      ),
    ]);
    await pumpProfile(tester);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    expect(likesRequests, <(String, String?)>[(myDid, null), (myDid, 'c1')]);
    await tester.scrollUntilVisible(
      find.text(secondLikedPostTitle),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(postCardWithTitle(likedPostTitle), findsOneWidget);
    expect(postCardWithTitle(secondLikedPostTitle), findsOneWidget);
  });

  testWidgets('an empty first page with a cursor whose next page fails '
      'shows the error with Retry, and Retry loads that page', (tester) async {
    stubLikesPages(<Object>[
      LikesResponse(feed: <LikedItem>[], cursor: 'c1'),
      Exception('page 2 exploded'),
      LikesResponse(feed: <LikedItem>[_likedComment()]),
    ]);
    await pumpProfile(tester);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    expect(likesRequests, <(String, String?)>[(myDid, null), (myDid, 'c1')]);
    expect(
      find.text('Could not load likes. Please try again.'),
      findsOneWidget,
    );
    expect(find.text('No likes yet'), findsNothing);

    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    await pumpFrames(tester);

    expect(likesRequests, <(String, String?)>[
      (myDid, null),
      (myDid, 'c1'),
      (myDid, 'c1'),
    ]);
    expect(commentCardWithText(likedCommentText), findsOneWidget);
    expect(find.text('Could not load likes. Please try again.'), findsNothing);
  });

  testWidgets('an empty first page with a cursor shows a spinner, not the '
      'empty text, while the next page loads', (tester) async {
    final nextPage = Completer<LikesResponse>();
    stubLikesPages(<Object>[
      LikesResponse(feed: <LikedItem>[], cursor: 'c1'),
      nextPage.future,
    ]);
    await pumpProfile(tester);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('No likes yet'), findsNothing);

    nextPage.complete(LikesResponse(feed: <LikedItem>[_likedComment()]));
    await pumpFrames(tester);

    expect(likesRequests, <(String, String?)>[(myDid, null), (myDid, 'c1')]);
    expect(commentCardWithText(likedCommentText), findsOneWidget);
  });

  testWidgets('a failed first page of likes shows the error, and Retry '
      'loads the likes', (tester) async {
    stubLikesPages(<Object>[
      Exception('likes exploded'),
      LikesResponse(feed: <LikedItem>[_liked(_likedPost())]),
    ]);
    await pumpProfile(tester);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    expect(
      find.text('Could not load likes. Please try again.'),
      findsOneWidget,
    );
    expect(find.text(likedPostTitle), findsNothing);

    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    await pumpFrames(tester);

    expect(find.text('Could not load likes. Please try again.'), findsNothing);
    expect(postCardWithTitle(likedPostTitle), findsOneWidget);
    expect(likesRequests, <(String, String?)>[(myDid, null), (myDid, null)]);
  });

  testWidgets('Retry after the signed-in account changes on the own profile '
      'drops the Likes tab and shows Posts', (tester) async {
    stubLikesPages(<Object>[
      LikesResponse(feed: <LikedItem>[_liked(_likedPost())]),
    ]);
    when(
      apiService.getAuthorPosts(
        actor: myDid,
        filter: anyNamed('filter'),
        community: anyNamed('community'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer(
      (_) async =>
          TimelineResponse(feed: <FeedViewPost>[_post('mine', ownPostTitle)]),
    );
    await pumpProfile(tester, actor: myDid);
    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);
    expect(postCardWithTitle(likedPostTitle), findsOneWidget);
    expect(likesRequests, <(String, String?)>[(myDid, null)]);

    authProvider.setSignedInDid(anotherDid);
    await pumpFrames(tester);
    expect(
      find.text('Your session changed. Retry to reload this profile.'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(ElevatedButton, 'Retry'));
    await pumpFrames(tester);

    expect(find.text('Likes'), findsNothing);
    expect(isTabSelected(tester, 'Posts'), isTrue);
    expect(postCardWithTitle(ownPostTitle), findsOneWidget);
    expect(find.text(likedPostTitle), findsNothing);
    expect(likesRequests, <(String, String?)>[(myDid, null)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an own profile with no likes says so', (tester) async {
    stubLikes([]);
    await pumpProfile(tester);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    expect(find.text('No likes yet'), findsOneWidget);
  });

  testWidgets('the own Likes tab lists liked posts and liked comments '
      'together, and Comments narrows it to the comments', (tester) async {
    stubLikesPages(<Object>[
      LikesResponse(feed: <LikedItem>[_liked(_likedPost()), _likedComment()]),
      LikesResponse(feed: <LikedItem>[_likedComment()]),
    ]);
    await pumpProfile(tester);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    expect(postCardWithTitle(likedPostTitle), findsOneWidget);
    expect(commentCardWithText(likedCommentText), findsOneWidget);
    expect(likesFilterRequests, <(LikesFilter, String?)>[
      (LikesFilter.all, null),
    ]);

    await chooseLikesFilter(tester, 'Comments');

    expect(likesFilterRequests, <(LikesFilter, String?)>[
      (LikesFilter.all, null),
      (LikesFilter.comments, null),
    ]);
    expect(find.byType(PostCard), findsNothing);
    final commentCard = commentCardWithText(likedCommentText);
    expect(commentCard, findsOneWidget);
    expect(
      tester.widget<CommentCard>(commentCard).parentPost?.uri,
      'at://did:plc:community/social.coves.community.post/root',
    );
  });

  testWidgets('tapping a liked comment opens its root post scrolled to the '
      'comment', (tester) async {
    // The card awaits HapticFeedback before navigating; without a handler
    // the platform channel call never completes in tests.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (methodCall) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    stubLikes([_liked(_likedPost()), _likedComment()]);
    await pumpProfile(tester);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);
    final commentCard = commentCardWithText(likedCommentText);
    expect(commentCard, findsOneWidget);
    expect(
      tester.widget<CommentCard>(commentCard).parentPost?.uri,
      'at://did:plc:community/social.coves.community.post/root',
    );

    await tester.ensureVisible(find.text(likedCommentText));
    await tester.pump();
    await tester.tap(find.text(likedCommentText));
    await pumpFrames(tester);

    const rootPostWithComment =
        '/post/at%3A%2F%2Fdid%3Aplc%3Acommunity%2Fsocial.coves.community.post'
        '%2Froot'
        '?comment=at%3A%2F%2Fdid%3Aplc%3Acommenter%2F'
        'social.coves.community.comment%2Fliked-comment';
    expect(openedPostLocations, <String>[rootPostWithComment]);
  });

  final emptyRows = <({String entry, String text})>[
    (entry: 'All', text: 'No likes yet'),
    (entry: 'Posts', text: 'No liked posts yet'),
    (entry: 'Comments', text: 'No liked comments yet'),
  ];
  for (final row in emptyRows) {
    testWidgets('an empty Likes tab with ${row.entry} selected says '
        '"${row.text}"', (tester) async {
      stubLikes([]);
      await pumpProfile(tester);
      await tester.tap(find.text('Likes'));
      await pumpFrames(tester);

      await chooseLikesFilter(tester, row.entry);

      expect(find.text(row.text), findsOneWidget);
    });
  }

  testWidgets('pull-to-refresh on Likes with Comments selected refreshes '
      'the liked comments', (tester) async {
    // Enough liked comments to make the profile scrollable, so it can be
    // pulled.
    final likedComments = LikesResponse(
      feed: <LikedItem>[
        _likedComment(),
        for (var i = 1; i <= 9; i++)
          _commentLike('filler-$i', 'Filler liked comment $i'),
      ],
    );
    stubLikesPages(<Object>[
      LikesResponse(feed: <LikedItem>[_liked(_likedPost())]),
      likedComments,
    ]);
    await pumpProfile(tester);
    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);
    await chooseLikesFilter(tester, 'Comments');
    expect(commentCardWithText(likedCommentText), findsOneWidget);

    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 600),
      1000,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await pumpFrames(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(likesFilterRequests, <(LikesFilter, String?)>[
      (LikesFilter.all, null),
      (LikesFilter.comments, null),
      (LikesFilter.comments, null),
    ]);
    expect(isTabSelected(tester, 'Likes'), isTrue);
    expect(commentCardWithText(likedCommentText), findsOneWidget);
    expect(find.byType(PostCard), findsNothing);
  });

  testWidgets('with Comments selected, an empty first page that has a '
      'cursor loads the next page of liked comments', (tester) async {
    stubLikesPages(<Object>[
      LikesResponse(feed: <LikedItem>[_liked(_likedPost())]),
      LikesResponse(feed: <LikedItem>[], cursor: 'c1'),
      LikesResponse(feed: <LikedItem>[_likedComment()]),
    ]);
    await pumpProfile(tester);
    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    await chooseLikesFilter(tester, 'Comments');

    expect(likesFilterRequests, <(LikesFilter, String?)>[
      (LikesFilter.all, null),
      (LikesFilter.comments, null),
      (LikesFilter.comments, 'c1'),
    ]);
    expect(commentCardWithText(likedCommentText), findsOneWidget);
    expect(find.text('No liked comments yet'), findsNothing);
  });

  Finder tabBarFilterControl() => find.descendant(
    of: profileTabBar(),
    matching: find.byTooltip('Filter likes'),
  );

  testWidgets('the filter glyph sits in the tab bar right of the Likes label '
      'and shows only while Likes is selected', (tester) async {
    stubLikesPages(<Object>[
      LikesResponse(feed: <LikedItem>[_liked(_likedPost())]),
    ]);
    await pumpProfile(tester);

    expect(isTabSelected(tester, 'Posts'), isTrue);
    expect(find.byTooltip('Filter likes'), findsNothing);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    expect(find.byTooltip('Filter likes'), findsOneWidget);
    expect(tabBarFilterControl(), findsOneWidget);
    expect(
      tester.getCenter(tabBarFilterControl()).dx,
      greaterThan(tester.getCenter(find.text('Likes')).dx),
    );

    await tester.ensureVisible(find.text('Posts'));
    await pumpFrames(tester);
    await tester.tap(find.text('Posts'));
    await pumpFrames(tester);

    expect(isTabSelected(tester, 'Posts'), isTrue);
    expect(find.byTooltip('Filter likes'), findsNothing);
  });

  testWidgets('with Likes selected, tapping the Likes label keeps the filter '
      'menu closed, and tapping the glyph opens it', (tester) async {
    stubLikesPages(<Object>[
      LikesResponse(feed: <LikedItem>[_liked(_likedPost())]),
    ]);
    const size = Size(390, 844);
    await pumpProfile(tester, size: size);
    await tester.ensureVisible(find.text('Likes'));
    await pumpFrames(tester);
    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);
    expect(find.text('All'), findsNothing);

    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    // 'All' is only ever a menu entry; 'Posts' and 'Comments' are also tabs.
    expect(find.text('All'), findsNothing);
    expect(find.text('Posts'), findsOneWidget);
    expect(find.text('Comments'), findsOneWidget);
    expect(isTabSelected(tester, 'Likes'), isTrue);
    expect(likesFilterRequests, <(LikesFilter, String?)>[
      (LikesFilter.all, null),
    ]);

    await tester.tap(tabBarFilterControl());
    await pumpFrames(tester);

    expect(find.text('All'), findsOneWidget);
    expect(find.text('Posts'), findsNWidgets(2));
    expect(find.text('Comments'), findsNWidgets(2));
    final row = find.widgetWithText(MenuItemButton, 'All');
    expect(size.width - tester.getTopRight(row).dx, greaterThanOrEqualTo(16));
  });

  testWidgets('vertical scroll closes Filter likes without a pointer down', (
    tester,
  ) async {
    stubLikes([
      for (var i = 0; i < 6; i++) _liked(_post('like-$i', 'Like $i')),
    ]);
    await pumpProfile(tester, size: phone);
    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);
    await tester.tap(tabBarFilterControl());
    await pumpFrames(tester);
    expect(find.text('All'), findsOneWidget);

    final profile = tester.state<NestedScrollViewState>(
      find.byType(NestedScrollView),
    );
    final before = profile.outerController.offset;
    profile.outerController.jumpTo(before + 80);
    await pumpFrames(tester);
    expect(profile.outerController.offset, greaterThan(before));
    expect(find.text('All'), findsNothing);
  });

  testWidgets('scrolling the likes list closes an open filter menu without '
      'changing the filter', (tester) async {
    // Enough likes to make the profile scrollable.
    stubLikesPages(<Object>[
      LikesResponse(
        feed: <LikedItem>[
          _liked(_likedPost()),
          for (var i = 1; i <= 5; i++)
            _liked(_post('filler-$i', 'Filler like $i')),
        ],
      ),
    ]);
    await pumpProfile(tester, size: phone);
    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    await tester.tap(find.byTooltip('Filter likes'));
    await pumpFrames(tester);
    expect(find.text('All'), findsOneWidget);
    final likedPostTopBefore = tester
        .getTopLeft(postCardWithTitle(likedPostTitle))
        .dy;

    // Drag the list from its lower-left corner, clear of the menu.
    final listBottom = tester.getBottomLeft(find.byType(CustomScrollView)).dy;
    await tester.dragFrom(Offset(40, listBottom - 100), const Offset(0, -300));
    await pumpFrames(tester);

    expect(find.text('All'), findsNothing);
    expect(find.text('Posts'), findsOneWidget);
    expect(find.text('Comments'), findsOneWidget);
    expect(
      tester.getTopLeft(postCardWithTitle(likedPostTitle)).dy,
      lessThan(likedPostTopBefore),
    );
    expect(isTabSelected(tester, 'Likes'), isTrue);
    expect(postCardWithTitle(likedPostTitle), findsOneWidget);
    expect(likesFilterRequests, <(LikesFilter, String?)>[
      (LikesFilter.all, null),
    ]);
  });

  testWidgets('a liked comment on the profile paints no thread line', (
    tester,
  ) async {
    stubLikes([_likedComment()]);
    await pumpProfile(tester);
    await tester.tap(find.text('Likes'));
    await pumpFrames(tester);

    final commentCard = commentCardWithText(likedCommentText);
    expect(commentCard, findsOneWidget);
    expect(tester.renderObject(commentCard), isNot(paints..line()));
  });
}
