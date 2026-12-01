// The community feed reports its cards seen under the sort that loaded
// them, and reports nothing while it shows search results.

import 'package:coves_flutter/models/post.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/seen_reporter_fakes.dart';
import '../test_helpers/test_mocks.dart';

const String _hotSeenFirstPost =
    'at://did:web:dev.example/social.coves.feed.generator/hot '
    'social.coves.feed.defs#interactionSeen '
    'at://did:plc:author/social.coves.community.post/hot-post';

const String _newSeenNewPost =
    'at://did:web:dev.example/social.coves.feed.generator/new '
    'social.coves.feed.defs#interactionSeen '
    'at://did:plc:author/social.coves.community.post/new-post';

void main() {
  late Duration originalUpdateInterval;
  late MockCovesApiService apiService;
  late RecordingSeenReporter recording;

  setUp(() {
    originalUpdateInterval =
        VisibilityDetectorController.instance.updateInterval;
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    apiService = MockCovesApiService();
    recording = RecordingSeenReporter();

    when(apiService.getCommunity(community: anyNamed('community')))
        .thenAnswer((_) async => buildFeedTestCommunity());
    when(
      apiService.getCommunityFeed(
        community: anyNamed('community'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer(
      (_) async => TimelineResponse(
        feed: [buildFeedTestPost(rkey: 'hot-post', title: 'Hot post')],
        reqId: 'r-hot',
      ),
    );
    when(
      apiService.getCommunityFeed(
        community: anyNamed('community'),
        sort: 'new',
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer(
      (_) async => TimelineResponse(
        feed: [buildFeedTestPost(rkey: 'new-post', title: 'New post')],
        reqId: 'r-new',
      ),
    );
    when(
      apiService.searchPosts(
        q: anyNamed('q'),
        community: anyNamed('community'),
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer(
      (_) async => TimelineResponse(
        feed: [buildFeedTestPost(rkey: 'search-post', title: 'Search hit')],
      ),
    );
  });

  tearDown(() {
    VisibilityDetectorController.instance.updateInterval =
        originalUpdateInterval;
    recording.reporter.dispose();
  });

  /// Tall enough that the header and a feed card are both fully on screen.
  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> pumpLoadedScreen(WidgetTester tester) async {
    useTallSurface(tester);
    await pumpCommunityFeedScreen(
      tester,
      apiService,
      seenReporter: recording.reporter,
    );
    await tester.pumpAndSettle();
    expect(find.text('Hot post'), findsOneWidget);
  }

  testWidgets('a card is reported seen under the sort that loaded it, and '
      'after switching to New its cards are reported under new', (
    tester,
  ) async {
    await pumpLoadedScreen(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(await recording.flushed(), [_hotSeenFirstPost]);

    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();
    expect(find.text('New post'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));

    expect(await recording.flushed(), [_hotSeenFirstPost, _newSeenNewPost]);
  });

  testWidgets('search results on screen are never reported', (tester) async {
    await pumpLoadedScreen(tester);
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(
      find.byKey(const ValueKey<String>('community_feed_search_button')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('community_feed_search_field')),
      'hit',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Search hit'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));

    // Only the feed card seen before the search.
    expect(await recording.flushed(), [_hotSeenFirstPost]);
  });
}
