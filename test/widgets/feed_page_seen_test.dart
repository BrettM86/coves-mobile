// FeedPage wires its cards to the app's SeenReporter: a card on screen for a
// second is reported seen, and opening a card's detail reports a
// clickthrough without waiting for the feed to resolve. A card outside a
// feed (no SeenTracker above it) reports no clickthrough.

import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/services/seen_reporter.dart';
import 'package:coves_flutter/utils/app_route_observer.dart';
import 'package:coves_flutter/widgets/feed_page.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/seen_reporter_fakes.dart';

const String _discoverHotFeed =
    'at://did:web:dev.example/social.coves.feed.generator/discover-hot';

const String _seenA =
    'at://did:web:dev.example/social.coves.feed.generator/discover-hot '
    'social.coves.feed.defs#interactionSeen '
    'at://did:plc:author/social.coves.community.post/a';

const String _clickthroughA =
    'at://did:web:dev.example/social.coves.feed.generator/discover-hot '
    'social.coves.feed.defs#clickthroughItem '
    'at://did:plc:author/social.coves.community.post/a';

const String _clickthroughProfile =
    'at://did:web:dev.example/social.coves.feed.generator/discover-hot '
    'social.coves.feed.defs#clickthroughItem '
    'at://did:plc:author/social.coves.community.post/profile';

FeedViewPost _stampedPost(String id) {
  return FeedViewPost(
    post: PostView(
      uri: 'at://did:plc:author/social.coves.community.post/$id',
      cid: 'cid-$id',
      rkey: id,
      author: AuthorView(did: 'did:plc:author', handle: 'test.user'),
      community: CommunityRef(did: 'did:plc:community', name: 'testcove'),
      createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
      indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
      record: PostRecord(content: 'Body $id', title: 'Post $id', facets: []),
      stats: PostStats(score: 1, upvotes: 1, downvotes: 0, commentCount: 0),
    ),
    reqId: 'r1',
    seenRecordKey: 'discover-hot',
  );
}

void main() {
  late Duration originalUpdateInterval;
  late FakeAuthProvider auth;
  late ScrollController scrollController;

  setUp(() {
    originalUpdateInterval =
        VisibilityDetectorController.instance.updateInterval;
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    auth = FakeAuthProvider(signedInDid: 'did:plc:viewer');
    scrollController = ScrollController();
  });

  tearDown(() {
    VisibilityDetectorController.instance.updateInterval =
        originalUpdateInterval;
    scrollController.dispose();
    auth.dispose();
  });

  void useFixedSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget feedPage(
    List<FeedViewPost> posts, {
    FeedType type = FeedType.discover,
  }) {
    return FeedPage(
      feedType: type,
      posts: posts,
      isLoading: false,
      isLoadingMore: false,
      hasMore: false,
      error: null,
      scrollController: scrollController,
      onRefresh: () async {},
      onRetry: () {},
      onClearErrorAndLoadMore: () {},
      isAuthenticated: true,
      currentTime: DateTime.parse('2025-01-01T13:00:00Z'),
      sessionStamp: null,
    );
  }

  /// The app shell: [home] at `/`, a placeholder detail screen at
  /// `/post/:uri`, and [reporter] provided above the router.
  Future<void> pumpApp(
    WidgetTester tester, {
    required SeenReporter reporter,
    required Widget home,
  }) async {
    final router = GoRouter(
      observers: [appRouteObserver],
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(body: home),
        ),
        GoRoute(
          path: '/post/:uri',
          builder: (context, state) =>
              const Scaffold(body: Text('DETAIL SCREEN')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ...postCardProviders(auth: auth),
          Provider<SeenReporter>.value(value: reporter),
        ],
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
    await tester.pump();
  }

  Finder commentsAction() => find.descendant(
    of: find.byWidgetPredicate(
      (widget) =>
          widget is Semantics && widget.properties.label == 'View 0 comments',
    ),
    matching: find.byType(InkWell),
  );

  testWidgets('a feed card on screen for a second is reported seen under '
      'the discover-hot generator', (tester) async {
    useFixedSurface(tester);
    final recording = RecordingSeenReporter();
    addTearDown(recording.reporter.dispose);

    await pumpApp(
      tester,
      reporter: recording.reporter,
      home: feedPage([_stampedPost('a')]),
    );
    await tester.pump(const Duration(seconds: 1));

    expect(await recording.flushed(), [_seenA]);
  });

  final openers = [
    (description: 'the title', target: () => find.text('Post a')),
    (description: 'the card body', target: () => find.text('Body a')),
    (description: 'the comments action', target: commentsAction),
  ];

  for (final opener in openers) {
    testWidgets('tapping ${opener.description} opens the detail and sends a '
        'clickthrough', (tester) async {
      useFixedSurface(tester);
      final recording = RecordingSeenReporter();
      addTearDown(recording.reporter.dispose);

      await pumpApp(
        tester,
        reporter: recording.reporter,
        home: feedPage([_stampedPost('a')]),
      );
      await tester.tap(opener.target());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('DETAIL SCREEN'), findsOneWidget);
      expect(await recording.flushed(), [_clickthroughA]);
      GoRouter.of(tester.element(find.text('DETAIL SCREEN'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Post a'), findsOneWidget);
    });
  }

  testWidgets('outside taps dismiss post options, but the first drag scrolls', (
    tester,
  ) async {
    useFixedSurface(tester);
    final recording = RecordingSeenReporter();
    addTearDown(recording.reporter.dispose);
    await pumpApp(
      tester,
      reporter: recording.reporter,
      home: feedPage(List.generate(10, (i) => _stampedPost('$i'))),
    );

    final options = find.byTooltip('Post options').first;
    final menu = find.text('Report post');
    final body = find.text('Body 0');
    Future<void> openMenu() async {
      await tester.tap(options);
      await tester.pumpAndSettle();
      expect(menu, findsOneWidget);
    }

    await openMenu();
    final dismissal = await tester.startGesture(tester.getCenter(body));
    await tester.pump(const Duration(milliseconds: 250));
    await dismissal.up();
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(find.text('DETAIL SCREEN'), findsNothing);

    await openMenu();
    await tester.tap(
      body,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(menu, findsNothing);

    await openMenu();
    await tester.drag(body, const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(menu, findsNothing);

    await openMenu();
    await tester.drag(body, const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(scrollController.offset, greaterThan(0));
    expect(find.text('DETAIL SCREEN'), findsNothing);
    expect(
      (await recording.flushed()).where(
        (event) => event.contains('#clickthroughItem'),
      ),
      isEmpty,
    );
  });

  for (final type in FeedType.values) {
    testWidgets(
      '$type card padding opens the tapped post once but drags scroll',
      (tester) async {
        useFixedSurface(tester);
        final recording = RecordingSeenReporter();
        addTearDown(recording.reporter.dispose);
        final posts = List.generate(10, (i) => _stampedPost('$i'));
        await pumpApp(
          tester,
          reporter: recording.reporter,
          home: feedPage(posts, type: type),
        );

        await tester.drag(find.text('Body 1'), const Offset(0, -80));
        await tester.pumpAndSettle();
        expect(scrollController.offset, greaterThan(0));
        expect(find.text('DETAIL SCREEN'), findsNothing);

        final card = find.widgetWithText(PostCard, 'Post 2');
        await tester.tapAt(tester.getTopLeft(card) + const Offset(3, 3));
        await tester.pumpAndSettle();
        final detail = find.text('DETAIL SCREEN');
        expect(detail, findsOneWidget);
        final context = tester.element(detail);
        expect(
          GoRouterState.of(context).pathParameters['uri'],
          posts[2].post.uri,
        );
        GoRouter.of(context).pop();
        await tester.pumpAndSettle();
        expect(card, findsOneWidget);
        expect(await recording.flushed(), [
          endsWith('#clickthroughItem ${posts[2].post.uri}'),
        ]);
      },
    );
  }

  testWidgets('the detail opens while the feed is still resolving, and the '
      'clickthrough is sent once it resolves', (tester) async {
    useFixedSurface(tester);
    final resolution = Completer<String?>();
    final recording = RecordingSeenReporter(
      resolve: (recordKey) => resolution.future,
    );
    addTearDown(recording.reporter.dispose);

    await pumpApp(
      tester,
      reporter: recording.reporter,
      home: feedPage([_stampedPost('a')]),
    );
    await tester.tap(find.text('Post a'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('DETAIL SCREEN'), findsOneWidget);

    resolution.complete(_discoverHotFeed);
    expect(await recording.flushed(), [_clickthroughA]);
  });

  testWidgets('a card outside a feed sends no clickthrough; a feed card '
      'opened after it does', (tester) async {
    useFixedSurface(tester);
    final recording = RecordingSeenReporter();
    addTearDown(recording.reporter.dispose);

    await pumpApp(
      tester,
      reporter: recording.reporter,
      home: Column(
        children: [
          // A PostCard as the profile screen shows one: stamped, but with
          // no SeenTracker above it.
          PostCard(post: _stampedPost('profile'), sessionStamp: null),
          Expanded(child: feedPage([_stampedPost('a')])),
        ],
      ),
    );

    await tester.tap(find.text('Post profile'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('DETAIL SCREEN'), findsOneWidget);

    GoRouter.of(tester.element(find.text('DETAIL SCREEN'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('Post a'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final sent = await recording.flushed();
    expect(sent, contains(_clickthroughA));
    expect(sent, isNot(contains(_clickthroughProfile)));
  });
}
