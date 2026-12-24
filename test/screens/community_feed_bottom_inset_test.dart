import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/widgets/icons/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/test_mocks.dart';
import '../test_helpers/theme_pump.dart';

void main() {
  Future<void> pumpFeed(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 48);
    addTearDown(tester.view.reset);

    final api = MockCovesApiService();
    when(api.getCommunity(community: anyNamed('community')))
        .thenAnswer((_) async => buildFeedTestCommunity());
    when(
      api.getCommunityFeed(
        community: anyNamed('community'),
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer(
      (_) async => TimelineResponse(
        feed: [
          for (var i = 0; i < 10; i++)
            buildFeedTestPost(rkey: 'post-$i', title: 'Post $i'),
        ],
      ),
    );

    await pumpCommunityFeedScreen(tester, api);
    await tester.pumpAndSettle();
  }

  testWidgets('status bar fades as the community toolbar pins', (tester) async {
    await pumpFeed(tester);
    final bar = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
    await expectStatusBarFade(
      tester,
      collapseOffset: bar.expandedHeight! - kToolbarHeight,
    );
  });

  testWidgets('the feed stops above the system navigation bar instead of '
      'scrolling under it', (tester) async {
    await pumpFeed(tester);
    final feed = find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    );
    expect(tester.getBottomLeft(feed.first).dy, 752);
  });

  testWidgets('the icon-only create FAB stays at the bottom right above the '
      'system inset while scrolling', (tester) async {
    await pumpFeed(tester);

    final fab = find.byType(FloatingActionButton);
    expect(fab, findsOneWidget);
    expect(find.byTooltip('Create post'), findsOneWidget);
    expect(find.text('Create post'), findsNothing);
    final icon = find.descendant(of: fab, matching: find.byType(AppIcon));
    expect(icon, findsOneWidget);
    expect(tester.widget<AppIcon>(icon).iconName, 'create');

    final before = tester.getRect(fab);
    expect(before.right, closeTo(400 - 16, 0.01));
    expect(before.bottom, closeTo(800 - 48 - 16, 0.01));
    expect(fab.hitTestable(), findsOneWidget);

    final scrollable = find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    );
    final scrollPosition = tester
        .state<ScrollableState>(scrollable.first)
        .position;
    final initialOffset = scrollPosition.pixels;
    await tester.drag(scrollable.first, const Offset(0, -500));
    await tester.pumpAndSettle();

    expect(scrollPosition.pixels, greaterThan(initialOffset));
    expect(tester.getRect(fab), before);
    expect(fab.hitTestable(), findsOneWidget);
  });
}
