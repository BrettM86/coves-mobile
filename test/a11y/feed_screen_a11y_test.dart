import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/feed_state.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/screens/home/feed_screen.dart';
import 'package:coves_flutter/widgets/icons/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/semantics_helpers.dart';
import '../test_helpers/sign_in_flow_fakes.dart';
import 'a11y_helpers.dart';

/// An idle feed provider whose Discover feed already holds [posts].
class _LoadedDiscoverFeedProvider extends IdleFeedProvider {
  _LoadedDiscoverFeedProvider(
    super.authProvider, {
    required super.apiService,
    required this.posts,
  });

  final List<FeedViewPost> posts;

  @override
  FeedState getState(FeedType type) => type == FeedType.discover
      ? FeedState.initial().copyWith(posts: posts, hasMore: false)
      : super.getState(type);
}

void main() {
  late int communitiesTaps;

  setUp(() => communitiesTaps = 0);

  Future<MultiFeedProvider> pumpFeed(
    WidgetTester tester, {
    required bool signedIn,
    List<FeedViewPost>? discoverPosts,
  }) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = FakeAuthProvider(
      signedInDid: signedIn ? 'did:plc:viewer' : null,
    );
    final feeds = discoverPosts == null
        ? IdleFeedProvider(auth, apiService: tokenlessApiService())
        : _LoadedDiscoverFeedProvider(
            auth,
            apiService: tokenlessApiService(),
            posts: discoverPosts,
          );
    addTearDown(feeds.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ...postCardProviders(auth: auth),
          ChangeNotifierProvider<MultiFeedProvider>.value(value: feeds),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: FeedScreen(onSearchTap: () => communitiesTaps++),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return feeds;
  }

  Finder tab(String name) => find.bySemanticsLabel(RegExp('^$name feed'));

  void expectTab(WidgetTester tester, String name, {required bool selected}) {
    final node = tester.getSemantics(tab(name));
    expect(node.label, '$name feed');
    expect(
      node,
      isSemantics(
        isButton: true,
        hasTapAction: true,
        hasSelectedState: true,
        isSelected: selected,
      ),
      reason: '$name feed must report selected=$selected',
    );
  }

  testWidgets('B8 signed out: Discover tab is one selected label, not a '
      'control', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpFeed(tester, signedIn: false);

    // The only feed when signed out: a selected label, not a control.
    final node = tester.getSemantics(tab('Discover'));
    expect(node.label, 'Discover feed');
    expect(
      node,
      isSemantics(
        isButton: false,
        hasTapAction: false,
        hasSelectedState: true,
        isSelected: true,
      ),
    );
    expect(
      announcedLabels(
        tester,
        tab('Discover'),
      ).where((label) => label.contains('Discover')),
      ['Discover feed'],
      reason: 'the visible "Discover" text must not be announced again',
    );

    handle.dispose();
  });

  testWidgets('B8 signed in: Discover and Subscribed announce one label, '
      'report selection, are at least 48 tall, and selection moves', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final feeds = await pumpFeed(tester, signedIn: true);

    expectTab(tester, 'Discover', selected: true);
    expectTab(tester, 'Subscribed', selected: false);
    expectTapTargetAtLeast48(tester, tab('Discover'));
    expectTapTargetAtLeast48(tester, tab('Subscribed'));
    expect(
      announcedLabels(tester, tab('Discover')).where(
        (label) => label.contains('Discover') || label.contains('Subscribed'),
      ),
      ['Discover feed', 'Subscribed feed'],
    );

    activateBySemantics(tester, tab('Subscribed'));
    await tester.pumpAndSettle();
    expect(feeds.currentFeedType, FeedType.forYou);
    expectTab(tester, 'Discover', selected: false);
    expectTab(tester, 'Subscribed', selected: true);

    // A tap in the area the taller target adds switches back.
    await tapInsideAddedArea(
      tester,
      tab('Discover'),
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(find.text('Discover')),
        width: tester.getSize(find.text('Discover')).width,
        height: 28,
      ),
    );
    await tester.pumpAndSettle();
    expect(feeds.currentFeedType, FeedType.discover);
    expectTab(tester, 'Discover', selected: true);
    expectTab(tester, 'Subscribed', selected: false);

    handle.dispose();
  });

  testWidgets('B9 Navigate to Communities is at least 48x48 and acts', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpFeed(tester, signedIn: false);
    final button = find.bySemanticsLabel('Navigate to Communities');

    expect(
      tester.getSemantics(button),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expectTapTargetAtLeast48(tester, button);

    activateBySemantics(tester, button);
    expect(communitiesTaps, 1);

    await tapInsideAddedArea(
      tester,
      button,
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(
          find.descendant(of: button, matching: find.byType(AppIcon)),
        ),
        width: 40,
        height: 40,
      ),
    );
    expect(communitiesTaps, 2);

    handle.dispose();
  });

  testWidgets('B8 the first feed post starts below the 48-tall header', (
    tester,
  ) async {
    final post = buildFeedTestPost(rkey: 'p1', title: 'First post');
    await pumpFeed(tester, signedIn: false, discoverPosts: [post]);

    final header = find.ancestor(
      of: find.text('Discover'),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.foregroundDecoration is BoxDecoration &&
            (widget.foregroundDecoration! as BoxDecoration).border != null,
      ),
    );
    final headerBottom = tester.getRect(header).bottom;
    expect(headerBottom, 48);

    final firstPostTop = tester
        .getRect(find.byKey(ValueKey(post.post.uri)))
        .top;
    expect(
      firstPostTop,
      greaterThanOrEqualTo(headerBottom),
      reason: 'the first post must not sit under the header',
    );
  });

  testWidgets('B8 the sliding underline sits under Discover, then moves 105px '
      'to Subscribed', (tester) async {
    await pumpFeed(tester, signedIn: true);

    final underline = find.descendant(
      of: find.byType(Transform),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).borderRadius ==
                BorderRadius.circular(2),
      ),
    );
    expect(underline, findsOneWidget);

    final atDiscover = tester.getCenter(underline).dx;
    expect(atDiscover, closeTo(tester.getCenter(find.text('Discover')).dx, 1));

    activateBySemantics(tester, tab('Subscribed'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(underline).dx, closeTo(atDiscover + 105, 1));
  });
}
