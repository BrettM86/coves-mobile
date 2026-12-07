import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/community_subscription_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/streamable_service.dart';
import 'package:coves_flutter/widgets/icons/app_icons.dart';
import 'package:coves_flutter/widgets/icons/back_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/semantics_helpers.dart';
import '../test_helpers/test_mocks.dart';
import 'a11y_helpers.dart';

void usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Stubs a loaded community with one post for every sort.
void stubLoaded(MockCovesApiService api) {
  when(api.getViewerAuthority())
      .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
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
      feed: [buildFeedTestPost(rkey: 'p1', title: 'First post')],
    ),
  );
}

/// Pumps a base route and pushes CommunityFeedScreen over it, so its back
/// button pops back to the base route.
Future<void> pushCommunityFeedScreen(
  WidgetTester tester,
  MockCovesApiService api,
) async {
  final auth = FakeAuthProvider();
  final votes = FakeVoteProvider(auth);
  addTearDown(votes.dispose);
  final subscriptions = FakeSubscriptionProvider(
    authProvider: auth,
    apiService: api,
  );
  addTearDown(subscriptions.dispose);
  final blocks = BlockProvider(apiService: api, authProvider: auth);
  addTearDown(blocks.dispose);
  final navigatorKey = GlobalKey<NavigatorState>();

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<CovesApiService>.value(value: api),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<VoteProvider>.value(value: votes),
        ChangeNotifierProvider<CommunitySubscriptionProvider>.value(
          value: subscriptions,
        ),
        ChangeNotifierProvider<BlockProvider>.value(value: blocks),
        Provider<StreamableService>(create: (_) => StreamableService()),
        Provider<PostChangeBroadcast>(create: (_) => PostChangeBroadcast()),
        viewerAuthorityRegistration(auth: auth, apiService: api),
        unloadedMultiFeedProvider(auth: auth, apiService: api),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('base route')),
      ),
    ),
  );
  unawaited(
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) =>
            const CommunityFeedScreen(identifier: communityFeedTestDid),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// The text of the one property (label or tooltip) a screen reader reads
/// for [node], or both joined when both are set.
String spokenName(SemanticsNode node) {
  final data = node.getSemanticsData();
  return [
    if (data.label.isNotEmpty) data.label,
    if (data.tooltip.isNotEmpty) data.tooltip,
  ].join(' | ');
}

void main() {
  late MockCovesApiService api;

  setUp(() => api = MockCovesApiService());

  Finder searchPosts() => find.bySemanticsLabel('Search posts');
  Finder closeSearch() => find.bySemanticsLabel('Close search');
  Finder chip(String name) => find.bySemanticsLabel(RegExp('^$name'));

  testWidgets('B9 Search posts on the community feed is at least 48x48 and '
      'opens search', (tester) async {
    final handle = tester.ensureSemantics();
    usePhoneViewport(tester);
    stubLoaded(api);
    await pumpCommunityFeedScreen(tester, api);
    await tester.pumpAndSettle();

    expect(
      tester.getSemantics(searchPosts()),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expectTapTargetAtLeast48(tester, searchPosts());

    activateBySemantics(tester, searchPosts());
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('community_feed_search_field')),
      findsOneWidget,
    );

    // Close, then open again through the area the larger target adds.
    activateBySemantics(tester, closeSearch());
    await tester.pumpAndSettle();
    await tapInsideAddedArea(
      tester,
      searchPosts(),
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(
          find.descendant(
            of: find.byKey(const ValueKey('community_feed_search_button')),
            matching: find.byType(AppIcon),
          ),
        ),
        width: 40,
        height: 39,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('community_feed_search_field')),
      findsOneWidget,
    );

    handle.dispose();
  });

  testWidgets('B9 search-open layout: the field stays a usable text field '
      'and Close search is at least 48x48 and closes', (tester) async {
    final handle = tester.ensureSemantics();
    usePhoneViewport(tester);
    stubLoaded(api);
    await pumpCommunityFeedScreen(tester, api);
    await tester.pumpAndSettle();
    activateBySemantics(tester, searchPosts());
    await tester.pumpAndSettle();

    final field = find.byKey(const ValueKey('community_feed_search_field'));
    expect(
      tester.getSemantics(
        find.descendant(of: field, matching: find.byType(EditableText)),
      ),
      isSemantics(isTextField: true),
    );
    await tester.enterText(field, 'query');
    expect(find.text('query'), findsOneWidget);

    expect(
      tester.getSemantics(closeSearch()),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expectTapTargetAtLeast48(tester, closeSearch());

    activateBySemantics(tester, closeSearch());
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(searchPosts(), findsOneWidget);
    expect(tester.takeException(), isNull);

    handle.dispose();
  });

  testWidgets('B10 loaded community back button is labelled Back and pops', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    usePhoneViewport(tester);
    stubLoaded(api);
    await pushCommunityFeedScreen(tester, api);
    await tester.pumpAndSettle();

    final back = find.descendant(
      of: find.byType(SliverAppBar),
      matching: find.byType(BackIcon),
    );
    final node = tester.getSemantics(back);
    expect(spokenName(node), 'Back');
    expect(node, isSemantics(isButton: true, hasTapAction: true));

    activateSemanticsNode(node);
    await tester.pumpAndSettle();
    expect(find.byType(CommunityFeedScreen), findsNothing);
    expect(find.text('base route'), findsOneWidget);

    handle.dispose();
  });

  testWidgets('B10 loading community app bar back button is labelled Back '
      'and pops', (tester) async {
    final handle = tester.ensureSemantics();
    usePhoneViewport(tester);
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    when(api.getCommunity(community: anyNamed('community')))
        .thenAnswer((_) => Completer<CommunityView>().future);
    when(
      api.getCommunityFeed(
        community: anyNamed('community'),
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) => Completer<TimelineResponse>().future);
    await pushCommunityFeedScreen(tester, api);

    expect(find.text('Community'), findsOneWidget, reason: 'loading app bar');
    final node = tester.getSemantics(find.byType(BackIcon));
    expect(spokenName(node), 'Back');
    expect(node, isSemantics(isButton: true, hasTapAction: true));

    activateSemanticsNode(node);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CommunityFeedScreen), findsNothing);
    expect(find.text('base route'), findsOneWidget);

    handle.dispose();
  });

  testWidgets('B11 sort chips are buttons with exactly one selected, at '
      'least 48 tall, and selection moves', (tester) async {
    final handle = tester.ensureSemantics();
    usePhoneViewport(tester);
    stubLoaded(api);
    await pumpCommunityFeedScreen(tester, api);
    await tester.pumpAndSettle();

    void expectSelected(String selectedName) {
      for (final name in ['Hot', 'New', 'Top']) {
        final node = tester.getSemantics(chip(name));
        expect(node.label, name);
        expect(
          node,
          isSemantics(
            isButton: true,
            hasTapAction: true,
            hasSelectedState: true,
            isSelected: name == selectedName,
          ),
          reason: '$name chip must report selected=${name == selectedName}',
        );
        expectTapTargetAtLeast48(tester, chip(name));
      }
    }

    expectSelected('Hot');

    activateBySemantics(tester, chip('New'));
    await tester.pumpAndSettle();
    verify(
      api.getCommunityFeed(
        community: anyNamed('community'),
        sort: 'new',
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).called(1);
    expectSelected('New');

    // A tap in the area the taller chip adds selects it.
    await tapInsideAddedArea(
      tester,
      chip('Top'),
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(find.text('Top')),
        width: tester.getSize(find.text('Top')).width + 42,
        height: 33,
      ),
    );
    await tester.pumpAndSettle();
    expectSelected('Top');

    handle.dispose();
  });

  testWidgets('B11 Top timeframe chip is at least 48 tall and a tap in the '
      'added area opens its menu', (tester) async {
    final handle = tester.ensureSemantics();
    usePhoneViewport(tester);
    stubLoaded(api);
    await pumpCommunityFeedScreen(tester, api);
    await tester.pumpAndSettle();

    activateBySemantics(tester, chip('Top'));
    await tester.pumpAndSettle();

    final timeframe = find.descendant(
      of: find.byKey(const ValueKey('community_feed_timeframe_chip')),
      matching: find.byType(InkWell),
    );
    expect(timeframe, findsOneWidget);
    await tester.ensureVisible(timeframe);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(timeframe),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expectTapTargetAtLeast48(tester, timeframe);

    // A tap in the area the taller chip adds opens the timeframe menu.
    await tapInsideAddedArea(
      tester,
      timeframe,
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(find.text('All time')),
        width: tester.getSize(find.text('All time')).width + 56,
        height: 33,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Past hour'), findsOneWidget);

    handle.dispose();
  });
}
