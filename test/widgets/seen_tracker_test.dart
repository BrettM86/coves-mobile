// SeenTracker reports a feed card as seen after one continuous second with
// at least half the card, or at least half the screen height of it, visible.
// Time in the background, under a covering route, or on an off-screen
// PageView page does not count, and an interrupted dwell starts over.

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/services/seen_reporter.dart';
import 'package:coves_flutter/utils/app_route_observer.dart';
import 'package:coves_flutter/widgets/seen_tracker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../test_helpers/seen_reporter_fakes.dart';

const String _cardSeen =
    'at://did:web:dev.example/social.coves.feed.generator/discover-hot '
    'social.coves.feed.defs#interactionSeen '
    'at://did:plc:author/social.coves.community.post/card';

const double _screenHeight = 600;

FeedViewPost _post(String id, {String? seenRecordKey = 'discover-hot'}) {
  return FeedViewPost(
    post: PostView(
      uri: 'at://did:plc:author/social.coves.community.post/$id',
      cid: 'cid-$id',
      rkey: id,
      author: AuthorView(did: 'did:plc:author', handle: 'author.test'),
      community: CommunityRef(did: 'did:plc:community', name: 'testcove'),
      createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
      indexedAt: DateTime.parse('2026-01-01T00:00:00Z'),
      record: PostRecord(title: 'Post $id', content: 'Body $id'),
      stats: PostStats(upvotes: 1, downvotes: 0, score: 1, commentCount: 0),
    ),
    seenRecordKey: seenRecordKey,
  );
}

void main() {
  late Duration originalUpdateInterval;
  late RecordingSeenReporter recording;
  late GlobalKey<NavigatorState> navigatorKey;
  late ScrollController scrollController;

  setUp(() {
    originalUpdateInterval =
        VisibilityDetectorController.instance.updateInterval;
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    recording = RecordingSeenReporter();
    navigatorKey = GlobalKey<NavigatorState>();
    scrollController = ScrollController();
  });

  tearDown(() {
    VisibilityDetectorController.instance.updateInterval =
        originalUpdateInterval;
    scrollController.dispose();
    recording.reporter.dispose();
  });

  void useFixedSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, _screenHeight);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget app(Widget home) {
    return Provider<SeenReporter>.value(
      value: recording.reporter,
      child: MaterialApp(
        theme: AppTheme.dark,
        navigatorKey: navigatorKey,
        navigatorObservers: [appRouteObserver],
        home: home,
      ),
    );
  }

  /// A scrolling list with [spacerHeight] of empty space, then the tracked
  /// card, then room to scroll it away.
  Widget trackedList({
    required double cardHeight,
    double spacerHeight = 0,
    List<Widget> extraCards = const [],
    String cardRecordKey = 'discover-hot',
  }) {
    return app(
      ListView(
        controller: scrollController,
        padding: EdgeInsets.zero,
        children: [
          SizedBox(height: spacerHeight),
          ...extraCards,
          SeenTracker(
            post: _post('card', seenRecordKey: cardRecordKey),
            child: SizedBox(height: cardHeight),
          ),
          const SizedBox(height: 4000),
        ],
      ),
    );
  }

  /// Scrolls the list to [offset] and lets the visibility change land.
  Future<void> scrollTo(WidgetTester tester, double offset) async {
    scrollController.jumpTo(offset);
    await tester.pump();
  }

  group('how much of the card is visible', () {
    // spacerHeight puts the card that far down the list; offset is where
    // the list is scrolled to while the dwell runs.
    final cases = [
      (
        description: 'a normal card fully visible',
        cardHeight: 200.0,
        spacerHeight: 0.0,
        offset: 0.0,
        seen: true,
      ),
      (
        description: 'exactly half of a normal card visible',
        cardHeight: 200.0,
        spacerHeight: 0.0,
        offset: 100.0,
        seen: true,
      ),
      (
        description: '40% of a normal card visible',
        cardHeight: 200.0,
        spacerHeight: 0.0,
        offset: 120.0,
        seen: false,
      ),
      (
        description:
            'a card three screens tall covering exactly half the '
            'screen',
        cardHeight: 3 * _screenHeight,
        spacerHeight: _screenHeight / 2,
        offset: 0.0,
        seen: true,
      ),
      (
        description:
            'a card three screens tall covering under half the '
            'screen',
        cardHeight: 3 * _screenHeight,
        spacerHeight: 360.0,
        offset: 0.0,
        seen: false,
      ),
    ];

    for (final row in cases) {
      testWidgets('${row.description} for one second '
          '${row.seen ? 'is' : 'is not'} seen', (tester) async {
        useFixedSurface(tester);
        await tester.pumpWidget(
          trackedList(
            cardHeight: row.cardHeight,
            spacerHeight: row.spacerHeight,
          ),
        );
        await scrollTo(tester, row.offset);

        if (row.seen) {
          await tester.pump(const Duration(seconds: 1));
          expect(await recording.flushed(), [_cardSeen]);
          return;
        }

        await tester.pump(const Duration(seconds: 2));
        expect(await recording.flushed(), isEmpty);

        // Bringing the card's top to the top of the screen makes it count.
        await scrollTo(tester, row.spacerHeight);
        await tester.pump(const Duration(seconds: 1));
        expect(await recording.flushed(), [_cardSeen]);
      });
    }
  });

  testWidgets('half a second visible then scrolled away is not seen; a '
      'later full second is', (tester) async {
    useFixedSurface(tester);
    await tester.pumpWidget(trackedList(cardHeight: 200));

    await tester.pump(const Duration(milliseconds: 500));
    await scrollTo(tester, 1000);
    await tester.pump(const Duration(seconds: 2));
    expect(await recording.flushed(), isEmpty);

    await scrollTo(tester, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(await recording.flushed(), [_cardSeen]);
  });

  testWidgets('two 600 ms stints split by a scroll away are not seen; a '
      'further full second is', (tester) async {
    useFixedSurface(tester);
    await tester.pumpWidget(trackedList(cardHeight: 200));

    await tester.pump(const Duration(milliseconds: 600));
    await scrollTo(tester, 1000);
    await tester.pump(const Duration(seconds: 1));
    await scrollTo(tester, 0);
    await tester.pump(const Duration(milliseconds: 600));
    expect(await recording.flushed(), isEmpty);

    await tester.pump(const Duration(seconds: 1));
    expect(await recording.flushed(), [_cardSeen]);
  });

  testWidgets('time with the app paused does not count; after resuming a '
      'fresh second is needed', (tester) async {
    useFixedSurface(tester);
    await tester.pumpWidget(trackedList(cardHeight: 200));

    await tester.pump(const Duration(milliseconds: 600));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 2));
    expect(await recording.flushed(), isEmpty);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(await recording.flushed(), isEmpty);

    await tester.pump(const Duration(seconds: 1));
    expect(await recording.flushed(), [_cardSeen]);
  });

  testWidgets('time under an opaque route does not count; after the route '
      'pops a fresh second is needed', (tester) async {
    useFixedSurface(tester);
    await tester.pumpWidget(trackedList(cardHeight: 200));

    await tester.pump(const Duration(milliseconds: 600));
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('covering route')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(await recording.flushed(), isEmpty);

    navigatorKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(await recording.flushed(), isEmpty);

    await tester.pump(const Duration(seconds: 1));
    expect(await recording.flushed(), [_cardSeen]);
  });

  testWidgets('a card on the PageView page not shown is not seen; once its '
      'page is shown it is', (tester) async {
    useFixedSurface(tester);
    final pageController = PageController();
    addTearDown(pageController.dispose);

    await tester.pumpWidget(
      app(
        PageView(
          controller: pageController,
          // Builds the neighbouring page off screen, like a kept-alive feed.
          allowImplicitScrolling: true,
          children: [
            const SizedBox.expand(),
            Align(
              alignment: Alignment.topCenter,
              child: SeenTracker(
                post: _post('card'),
                child: const SizedBox(height: 200, width: 400),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(await recording.flushed(), isEmpty);

    pageController.jumpToPage(1);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(await recording.flushed(), [_cardSeen]);
  });

  testWidgets('a post with no record key is never reported', (tester) async {
    useFixedSurface(tester);
    await tester.pumpWidget(
      trackedList(
        cardHeight: 200,
        extraCards: [
          SeenTracker(
            post: _post('unkeyed', seenRecordKey: null),
            child: const SizedBox(height: 200),
          ),
        ],
      ),
    );

    await tester.pump(const Duration(seconds: 2));

    // Only the keyed card below it is reported.
    expect(await recording.flushed(), [_cardSeen]);
  });

  // The card stays mounted and completely still across each viewer change
  // below: no scroll, no rebuild, so no fresh visibility callback.

  testWidgets('a card that dwelt while signed out is seen after sign in and '
      'a further second', (tester) async {
    useFixedSurface(tester);
    recording.viewerDid = null;
    recording.reporter.viewerChanged();
    await tester.pumpWidget(trackedList(cardHeight: 200));
    await tester.pump(const Duration(seconds: 1));
    expect(await recording.flushed(), isEmpty);

    recording.viewerDid = 'did:plc:viewer';
    recording.reporter.viewerChanged();
    await tester.pump(const Duration(seconds: 1));

    expect(await recording.flushed(), [_cardSeen]);
  });

  testWidgets('a card seen by viewer A is seen again for viewer B after a '
      'further second', (tester) async {
    useFixedSurface(tester);
    await tester.pumpWidget(trackedList(cardHeight: 200));
    await tester.pump(const Duration(seconds: 1));
    expect(await recording.flushed(), [_cardSeen]);
    recording.sent.clear();

    recording.viewerDid = 'did:plc:other';
    recording.reporter.viewerChanged();
    await tester.pump(const Duration(seconds: 1));

    expect(await recording.flushed(), [_cardSeen]);
  });

  testWidgets('time before an account switch does not count for the new '
      'viewer; a full second after the switch is needed', (tester) async {
    useFixedSurface(tester);
    await tester.pumpWidget(trackedList(cardHeight: 200));
    await tester.pump(const Duration(milliseconds: 600));

    recording.viewerDid = 'did:plc:other';
    recording.reporter.viewerChanged();
    await tester.pump(const Duration(milliseconds: 600));
    expect(await recording.flushed(), isEmpty);

    await tester.pump(const Duration(milliseconds: 400));
    expect(await recording.flushed(), [_cardSeen]);
  });

  testWidgets('a kept card rebuilt with a new record key is seen under it '
      'after a further second; the same key is not reported twice', (
    tester,
  ) async {
    useFixedSurface(tester);
    await tester.pumpWidget(trackedList(cardHeight: 200));
    await tester.pump(const Duration(seconds: 1));
    expect(await recording.flushed(), [_cardSeen]);

    await tester.pumpWidget(trackedList(cardHeight: 200));
    await tester.pump(const Duration(seconds: 2));
    expect(await recording.flushed(), [_cardSeen]);

    await tester.pumpWidget(trackedList(cardHeight: 200, cardRecordKey: 'new'));
    await tester.pump(const Duration(seconds: 1));
    const newSeen =
        'at://did:web:dev.example/social.coves.feed.generator/new '
        'social.coves.feed.defs#interactionSeen '
        'at://did:plc:author/social.coves.community.post/card';
    expect(await recording.flushed(), [_cardSeen, newSeen]);
  });
}
