// Acceptance tests for the Communities discovery search.
//
// Search runs on the server (social.coves.community.search). It used to
// filter the first 100 *popular* communities on the device, so a community
// outside that page, which is most new ones, showed up under "Recently
// Created" but never in search. These tests pin the server search, and that
// a slow response for an older query never replaces the results for what the
// field says now.

import 'dart:async';
import 'dart:convert';

import 'package:coves_flutter/constants/app_spacing.dart';
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/community_subscription_provider.dart';
import 'package:coves_flutter/screens/home/communities_discovery_screen.dart';
import 'package:coves_flutter/screens/home/global_search.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comment_change_broadcast.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/utils/date_time_utils.dart';
import 'package:coves_flutter/widgets/icons/lucide_paths.dart';
import 'package:coves_flutter/widgets/user_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/comment_removal_fixtures.dart';
import '../test_helpers/error_copy_rows.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/link_delivery.dart' show recordSentryEvents;
import '../test_helpers/lucide_glyph_finder.dart';
import '../test_helpers/test_mocks.dart';

const Duration pastDebounce = Duration(milliseconds: 350);

// Section fixtures deliberately contain neither "ga" nor "gam" in any
// field that CommunitySearchUtils.filterByQuery inspects.
final List<CommunityView> popularFixtures = [
  CommunityView(did: 'did:plc:popular1', name: 'photos', displayName: 'Photos'),
];
final List<CommunityView> newFixtures = [
  CommunityView(did: 'did:plc:new1', name: 'hiking', displayName: 'Hiking'),
];

// Server-only fixtures: in no section, so the screen can only show them if
// it asked the server.
final CommunityView gamingCommunity = CommunityView(
  did: 'did:plc:gaming',
  name: 'gaming',
  displayName: 'Gaming',
);
final CommunityView gardenCommunity = CommunityView(
  did: 'did:plc:garden',
  name: 'garden',
  displayName: 'Garden',
);

/// One in-flight community.search request.
class PendingSearch {
  PendingSearch(this.query);

  final String query;
  final Completer<CommunitiesResponse> completer =
      Completer<CommunitiesResponse>();
}

class _RecoveringAuth extends FakeAuthProvider {
  _RecoveringAuth() : super(signedInDid: 'did:plc:reader');

  int _recoveries = 0;

  @override
  int get restoredSessionRecoveryCount => _recoveries;

  void recover() {
    _recoveries++;
    notifyListeners();
  }
}

void main() {
  late MockCovesApiService mockApiService;
  late PostChangeBroadcast postChanges;
  late CommentChangeBroadcast commentChanges;
  late List<PendingSearch> searches;

  setUp(() {
    mockApiService = MockCovesApiService();
    postChanges = PostChangeBroadcast();
    commentChanges = CommentChangeBroadcast();
    searches = [];

    when(
      mockApiService.listCommunities(
        limit: 8,
        cursor: anyNamed('cursor'),
        sort: anyNamed('sort'),
        subscribed: anyNamed('subscribed'),
      ),
    ).thenAnswer(
      (_) async => CommunitiesResponse(communities: popularFixtures),
    );
    when(
      mockApiService.listCommunities(
        limit: 5,
        cursor: anyNamed('cursor'),
        sort: 'new',
        subscribed: anyNamed('subscribed'),
      ),
    ).thenAnswer((_) async => CommunitiesResponse(communities: newFixtures));
    // Each request gets its own completer, created when the screen asks, so
    // it completes on the testWidgets fake-async zone that tester.pump
    // drives.
    when(
      mockApiService.searchCommunities(
        query: anyNamed('query'),
        limit: anyNamed('limit'),
      ),
    ).thenAnswer((invocation) {
      final search = PendingSearch(invocation.namedArguments[#query] as String);
      searches.add(search);
      return search.completer.future;
    });
  });

  Future<void> pumpDiscovery(
    WidgetTester tester, {
    Widget screen = const Scaffold(body: CommunitiesDiscoveryScreen()),
    bool firstFrameOnly = false,
    String? signedInDid,
    FakeAuthProvider? authProvider,
  }) async {
    final auth = authProvider ?? FakeAuthProvider(signedInDid: signedInDid);
    final subscriptions = FakeSubscriptionProvider(
      authProvider: auth,
      apiService: mockApiService,
    );
    addTearDown(subscriptions.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<CovesApiService>.value(value: mockApiService),
          Provider<PostChangeBroadcast>.value(value: postChanges),
          Provider<CommentChangeBroadcast>.value(value: commentChanges),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<CommunitySubscriptionProvider>.value(
            value: subscriptions,
          ),
        ],
        // The screen is normally embedded in MainShellScreen, which owns
        // the Scaffold its Material widgets need.
        child: MaterialApp(theme: AppTheme.dark, home: screen),
      ),
    );
    if (firstFrameOnly) {
      return;
    }
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('Popular'), findsOneWidget);
    expect(find.text('Recently Created'), findsOneWidget);
  }

  Future<void> typeSearch(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(pastDebounce);
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// Completes the most recent request for [query].
  Future<void> answer(
    WidgetTester tester,
    String query,
    List<CommunityView> communities,
  ) async {
    searches
        .lastWhere((search) => search.query == query)
        .completer
        .complete(CommunitiesResponse(communities: communities));
    await settle(tester);
  }

  Future<void> fail(WidgetTester tester, String query) async {
    searches
        .lastWhere((search) => search.query == query)
        .completer
        .completeError(Exception('search unavailable'));
    await settle(tester);
  }

  void expectBrowseSections() {
    expect(
      find.text('Popular'),
      findsOneWidget,
      reason: 'the search field is blank, so the browse sections must show',
    );
    expect(find.text('Recently Created'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^\d+ results?$')), findsNothing);
    expect(find.textContaining('No communities match'), findsNothing);
    expect(find.text('Gaming'), findsNothing);
    expect(find.text('Garden'), findsNothing);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  Completer<CommunitiesResponse> holdSection(int limit) {
    final pending = Completer<CommunitiesResponse>();
    when(
      mockApiService.listCommunities(
        limit: limit,
        cursor: anyNamed('cursor'),
        sort: anyNamed('sort'),
        subscribed: anyNamed('subscribed'),
      ),
    ).thenAnswer((_) => pending.future);
    return pending;
  }

  testWidgets('Explore keeps the query across sections and ignores a late '
      'community response after switching to People', (tester) async {
    when(mockApiService.searchActors(q: 'gam')).thenAnswer(
      (_) async => (
        actors: [
          AuthorView(
            did: 'did:plc:player',
            handle: 'player.coves.test',
            displayName: 'Game designer',
          ),
        ],
        cursor: null,
      ),
    );
    when(mockApiService.searchComments(q: 'gam')).thenAnswer(
      (_) async => (
        comments: [
          (
            comment: liveTarget(text: 'Favorite game').comment,
            post: removalPost().post,
          ),
        ],
        cursor: null,
      ),
    );
    when(mockApiService.searchPosts(q: 'gam', sort: 'new'))
        .thenAnswer((_) async => TimelineResponse(feed: [removalPost()]));
    await pumpDiscovery(tester);
    await typeSearch(tester, 'gam');
    expect(searches.single.query, 'gam');

    Future<void> selectSection(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'gam',
      );
    }

    await selectSection('People');
    expect(find.text('Game designer'), findsOneWidget);
    await answer(tester, 'gam', [gamingCommunity]);
    expect(find.text('Game designer'), findsOneWidget);
    expect(find.text('Gaming'), findsNothing);

    await selectSection('Comments');
    expect(
      find.textContaining('Favorite game', findRichText: true),
      findsWidgets,
    );
    expect(find.text('Game designer'), findsNothing);

    await selectSection('Posts');
    expect(find.textContaining('Post P', findRichText: true), findsWidgets);
    expect(
      find.textContaining('Favorite game', findRichText: true),
      findsNothing,
    );

    await selectSection('Communities');
    expect(find.text('Gaming'), findsOneWidget);
    expect(searches, hasLength(1));
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump(pastDebounce);
    await settle(tester);
    expectBrowseSections();
    await unmount(tester);
  });

  void expectDiscussionHeader(
    WidgetTester tester,
    DateTime createdAt,
    AuthorView author,
  ) {
    final time = find.text(DateTimeUtils.formatTimeAgo(createdAt));
    final result = find.ancestor(of: time, matching: find.byType(InkWell));
    final handle = find.text('@${author.handle}');
    final username = tester.getRect(handle);
    final community = tester.getRect(find.text('!testcove'));
    final avatar = tester.getRect(find.byType(UserAvatar));
    expect(avatar.size, const Size.square(36));
    expect(tester.widget<Text>(handle).style?.fontSize, 14);
    expect(tester.widget<Text>(time).style?.fontSize, 12);
    expect(community.top, greaterThanOrEqualTo(username.bottom));
    expect(community.left, closeTo(username.left, 0.5));
    expect(tester.getCenter(time).dy, closeTo(username.center.dy, 2));
    expect(avatar.right, lessThanOrEqualTo(username.left));
    expect(avatar.top, lessThan(username.center.dy));
    expect(avatar.bottom, greaterThan(community.center.dy));
    expect(
      tester.getTopRight(time).dx,
      closeTo(tester.getTopRight(result).dx - AppSpacing.contentInset, 0.5),
    );
  }

  testWidgets('Post results show formatted score and comment count', (
    tester,
  ) async {
    final post = removalPost().post.copyWith(
      community: CommunityRef(
        did: 'did:plc:community',
        name: 'testcove',
        origin: 'remote.test',
      ),
      author: AuthorView(
        did: 'did:plc:postauthor',
        handle:
            'a-very-long-handle-for-the-ocean-research-community.coves.test',
      ),
      stats: PostStats(
        upvotes: 1900,
        downvotes: 700,
        score: 1200,
        commentCount: 3400,
      ),
    );
    when(mockApiService.searchPosts(q: 'ocean', sort: 'new')).thenAnswer(
      (_) async => TimelineResponse(feed: [FeedViewPost(post: post)]),
    );
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await typeSearch(tester, 'ocean');
    expect(find.text('Post P'), findsOneWidget);
    expect(findLucideGlyph(LucidePaths.heart), findsOneWidget);
    expect(find.text('1.2K'), findsOneWidget);
    expect(find.text('1.9K'), findsNothing);
    expect(findLucideGlyph(LucidePaths.messageSquare), findsOneWidget);
    expect(find.text('3.4K'), findsOneWidget);
    expect(find.textContaining('remote.test'), findsNothing);
    expectDiscussionHeader(tester, post.createdAt, post.author);
    await unmount(tester);
  });

  testWidgets('Comment results show the comment score and reply count', (
    tester,
  ) async {
    final comment = fixtureComment(
      uri: targetUri,
      authorDid: targetAuthorDid,
      text: 'Ocean currents',
      stats: const CommentStats(
        upvotes: 2900,
        downvotes: 600,
        score: 2300,
        replyCount: 1100,
      ),
    );
    when(mockApiService.searchComments(q: 'ocean')).thenAnswer(
      (_) async => (
        comments: [(comment: comment, post: removalPost().post)],
        cursor: null,
      ),
    );
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await tester.tap(find.text('Comments'));
    await tester.pumpAndSettle();
    await typeSearch(tester, 'ocean');
    expect(find.text('Ocean currents'), findsOneWidget);
    expect(findLucideGlyph(LucidePaths.heart), findsOneWidget);
    expect(find.text('2.3K'), findsOneWidget);
    expect(findLucideGlyph(LucidePaths.messageSquare), findsOneWidget);
    expect(find.text('1.1K'), findsOneWidget);
    expectDiscussionHeader(tester, comment.createdAt, comment.author!);
    await unmount(tester);
  });

  testWidgets('Community results show the instance under each title', (
    tester,
  ) async {
    await pumpDiscovery(tester);
    await typeSearch(tester, 'ocean');
    await answer(tester, 'ocean', [
      CommunityView(
        did: 'did:plc:ocean',
        name: 'ocean',
        displayName: 'Ocean',
        origin: 'remote.test',
        handle: 'ocean.bridge.test',
      ),
      CommunityView(
        did: 'did:plc:oceans',
        name: 'oceans',
        displayName: 'Oceans',
        handle: 'oceans.coves.test',
      ),
    ]);
    for (final (title, instance) in [
      ('Ocean', 'remote.test'),
      ('Oceans', 'coves.test'),
    ]) {
      final name = tester.getRect(find.text(title));
      final subtitle = tester.getRect(find.text(instance));
      expect(subtitle.top, greaterThanOrEqualTo(name.bottom));
      expect(subtitle.left, closeTo(name.left, 0.5));
    }
    await unmount(tester);
  });

  testWidgets('Community results show formatted subscriber and post counts', (
    tester,
  ) async {
    await pumpDiscovery(tester);
    await typeSearch(tester, 'ocean');
    await answer(tester, 'ocean', [
      CommunityView(
        did: 'did:plc:ocean',
        name: 'ocean',
        displayName: 'Ocean',
        subscriberCount: 5700,
        postCount: 8300,
      ),
    ]);
    expect(find.text('Ocean'), findsOneWidget);
    expect(findLucideGlyph(LucidePaths.users), findsOneWidget);
    expect(find.text('5.7K'), findsOneWidget);
    expect(findLucideGlyph(LucidePaths.fileText), findsOneWidget);
    expect(find.text('8.3K'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Standalone community search seeds Joined on every page', (
    tester,
  ) async {
    CommunityView joined(String name) => CommunityView(
      did: 'did:plc:$name',
      name: name,
      viewer: CommunityViewerState(subscribed: true),
    );
    when(mockApiService.searchCommunities(query: 'sea', cursor: '1'))
        .thenAnswer(
          (_) async => CommunitiesResponse(communities: [joined('seabirds')]),
        );
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
      signedInDid: 'did:plc:reader',
    );
    await tester.tap(find.text('Communities'));
    await tester.pumpAndSettle();
    await typeSearch(tester, 'sea');
    searches.single.completer.complete(
      CommunitiesResponse(communities: [joined('seals')], cursor: '1'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Joined'), findsOneWidget);
    await tester.tap(find.text('Show more'));
    await tester.pumpAndSettle();
    expect(find.text('Joined'), findsNWidgets(2));
    expect(find.text('Join'), findsNothing);
    await unmount(tester);
  });

  testWidgets('Community pagination explains a rejected cursor and reloads '
      'page one', (tester) async {
    when(mockApiService.searchCommunities(query: 'ga', cursor: '1')).thenThrow(
      ApiException(
        'Invalid cursor',
        statusCode: 400,
        errorCode: 'InvalidRequest',
      ),
    );
    await pumpDiscovery(tester);
    await typeSearch(tester, 'ga');
    searches.single.completer.complete(
      CommunitiesResponse(communities: [gamingCommunity], cursor: '1'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show more'));
    await tester.pumpAndSettle();
    expect(
      find.text('Results have changed. Reload to continue.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(searches, hasLength(2));
    await answer(tester, 'ga', [gardenCommunity]);
    expect(find.text('Garden'), findsOneWidget);
    expect(find.text('Gaming'), findsNothing);
    await unmount(tester);
  });

  testWidgets('Search parse failures reach Sentry without private data', (
    tester,
  ) async {
    const query = 'private-search-query';
    const marker = 'PRIVATE-SEARCH-RESULT';
    final events = await recordSentryEvents(tester);
    when(mockApiService.searchPosts(q: query, sort: 'new')).thenThrow(
      ApiException(
        'Failed to parse $query',
        errorCode: 'InvalidSearchResponse',
        originalError: const FormatException(marker),
      ),
    );
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await typeSearch(tester, query);
    await tester.pumpAndSettle();
    expect(events, hasLength(1));
    final payload = jsonEncode(events.single.toJson());
    expect(payload, contains('Search failure: ApiException'));
    expect(payload, isNot(contains(query)));
    expect(payload, isNot(contains(marker)));
    await unmount(tester);
  });

  testWidgets('Search enforces the 500 byte UTF-8 limit across tabs', (
    tester,
  ) async {
    final atLimit = 'é' * 250;
    final tooLong = '${atLimit}a';
    when(mockApiService.searchPosts(q: tooLong, sort: 'new'))
        .thenAnswer((_) async => TimelineResponse(feed: []));
    when(mockApiService.searchActors(q: atLimit))
        .thenAnswer((_) async => (actors: const <AuthorView>[], cursor: null));
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await typeSearch(tester, tooLong);
    expect(find.text('Search is too long.'), findsOneWidget);
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    expect(find.text('Search is too long.'), findsOneWidget);
    verifyNever(
      mockApiService.searchPosts(q: anyNamed('q'), sort: anyNamed('sort')),
    );
    verifyNever(mockApiService.searchActors(q: anyNamed('q')));
    await typeSearch(tester, atLimit);
    expect(find.text('Search is too long.'), findsNothing);
    verify(mockApiService.searchActors(q: atLimit)).called(1);
    await unmount(tester);
  });

  for (final pending in [false, true]) {
    testWidgets('Account changes discard ${pending ? 'pending' : 'loaded'} '
        'subscriptions in Explore and search fallback', (tester) async {
      final first = holdSection(10);
      await pumpDiscovery(tester, signedInDid: 'did:plc:first');
      final previous = CommunitiesResponse(communities: [gamingCommunity]);
      if (!pending) {
        first.complete(previous);
        await settle(tester);
        expect(find.text('Gaming'), findsOneWidget);
      }
      final auth =
          tester.element(find.byType(GlobalSearch)).read<AuthProvider>()
              as FakeAuthProvider;
      final second = holdSection(10);
      auth.setSignedInDid('did:plc:second');
      await tester.pump();
      expect(find.text('Gaming'), findsNothing);
      second.complete(CommunitiesResponse(communities: [gardenCommunity]));
      await settle(tester);
      if (pending) {
        first.complete(previous);
        await settle(tester);
      }
      expect(find.text('Gaming'), findsNothing);
      expect(find.text('Garden'), findsOneWidget);
      await typeSearch(tester, 'ga');
      await fail(tester, 'ga');
      expect(find.text('Gaming'), findsNothing);
      expect(find.text('Garden'), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('Standalone search focuses the field and starts with Posts', (
    tester,
  ) async {
    when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
        .thenAnswer((_) async => TimelineResponse(feed: []));
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await settle(tester);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    await typeSearch(tester, 'ocean');
    verify(mockApiService.searchPosts(q: 'ocean', sort: 'new')).called(1);
    expect(searches, isEmpty);
    await unmount(tester);
  });

  testWidgets('People keeps the first page and retries the same cursor', (
    tester,
  ) async {
    final first = AuthorView(did: 'did:plc:one', handle: 'one.coves.test');
    final second = AuthorView(did: 'did:plc:two', handle: 'two.coves.test');
    when(mockApiService.searchActors(q: 'coves'))
        .thenAnswer((_) async => (actors: [first], cursor: 'next-page'));
    var attempts = 0;
    when(mockApiService.searchActors(q: 'coves', cursor: 'next-page'))
        .thenAnswer((_) async {
          if (++attempts == 1) {
            throw Exception('Page unavailable');
          }
          return (actors: [second], cursor: null);
        });
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await tester.tap(find.text('People'));
    await settle(tester);
    await typeSearch(tester, 'coves');
    expect(find.text('@one.coves.test'), findsOneWidget);
    expect(find.byTooltip('Sort results'), findsNothing);
    expect(find.text('New'), findsNothing);
    await tester.tap(find.text('Show more'));
    await settle(tester);
    expect(find.text('@one.coves.test'), findsOneWidget);
    expect(find.text('@two.coves.test'), findsNothing);

    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(attempts, 2);
    expect(find.text('@one.coves.test'), findsOneWidget);
    expect(find.text('@two.coves.test'), findsOneWidget);
    expect(find.text('Show more'), findsNothing);
    expect(find.text('Try again'), findsNothing);
    await unmount(tester);
  });

  for (final failedReload in [false, true]) {
    testWidgets('People retry starts over after an invalid cursor'
        '${failedReload ? ' even if page one initially fails' : ''}', (
      tester,
    ) async {
      final first = AuthorView(did: 'did:plc:one', handle: 'one.coves.test');
      final updated = AuthorView(did: 'did:plc:two', handle: 'two.coves.test');
      when(mockApiService.searchActors(q: 'coves'))
          .thenAnswer((_) async => (actors: [first], cursor: 'expired'));
      when(mockApiService.searchActors(q: 'coves', cursor: 'expired'))
          .thenThrow(
            ApiException(
              'Invalid cursor',
              statusCode: 400,
              errorCode: 'InvalidCursor',
            ),
          );
      await pumpDiscovery(
        tester,
        screen: const GlobalSearchScreen(),
        firstFrameOnly: true,
      );
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      await typeSearch(tester, 'coves');
      expect(find.text('@one.coves.test'), findsOneWidget);
      await tester.tap(find.text('Show more'));
      await tester.pumpAndSettle();
      if (failedReload) {
        when(mockApiService.searchActors(q: 'coves'))
            .thenThrow(ApiException('Unavailable', statusCode: 503));
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(find.text('Show more'), findsNothing);
        expect(find.text('Try again'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Try again')).dy,
          greaterThan(tester.getTopLeft(find.text('@one.coves.test')).dy),
        );
      }
      when(mockApiService.searchActors(q: 'coves'))
          .thenAnswer((_) async => (actors: [updated], cursor: null));
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      verify(mockApiService.searchActors(q: 'coves', cursor: 'expired'))
          .called(1);
      verify(mockApiService.searchActors(q: 'coves'))
          .called(failedReload ? 3 : 2);
      expect(find.text('@one.coves.test'), findsNothing);
      expect(find.text('@two.coves.test'), findsOneWidget);
      await unmount(tester);
    });
  }

  Future<void> swipeResults(WidgetTester tester, {required bool left}) async {
    final bounds = tester.getRect(find.byType(Scaffold));
    final distance = Offset(bounds.width * (left ? -0.7 : 0.7), 0);
    await tester.dragFrom(bounds.center - distance / 2, distance);
    await tester.pumpAndSettle();
  }

  for (final startEmpty in [false, true]) {
    testWidgets('Swipe Posts to Comments and back '
        '${startEmpty ? 'before typing' : 'with an active query'}', (
      tester,
    ) async {
      when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
          .thenAnswer((_) async => TimelineResponse(feed: [removalPost()]));
      when(mockApiService.searchComments(q: 'ocean')).thenAnswer(
        (_) async => (
          comments: [
            (
              comment: liveTarget(text: 'Ocean currents').comment,
              post: removalPost().post,
            ),
          ],
          cursor: null,
        ),
      );
      await pumpDiscovery(
        tester,
        screen: const GlobalSearchScreen(),
        firstFrameOnly: true,
      );
      await settle(tester);
      if (!startEmpty) {
        await typeSearch(tester, 'ocean');
        expect(find.text('Post P body'), findsOneWidget);
      }
      await swipeResults(tester, left: true);
      if (startEmpty) {
        verifyNever(mockApiService.searchComments(q: ''));
        await typeSearch(tester, 'ocean');
      }
      expect(find.text('ocean'), findsOneWidget);
      expect(find.text('Ocean currents'), findsOneWidget);
      expect(find.text('Post P body'), findsNothing);
      await swipeResults(tester, left: false);
      expect(find.text('ocean'), findsOneWidget);
      expect(find.text('Post P body'), findsOneWidget);
      expect(find.text('Ocean currents'), findsNothing);
      verify(mockApiService.searchPosts(q: 'ocean', sort: 'new')).called(1);
      verify(mockApiService.searchComments(q: 'ocean')).called(1);
      await unmount(tester);
    });
  }

  Future<void> changeFromNew(WidgetTester tester, String sort) async {
    final selector = find.byTooltip('Sort results');
    expect(selector, findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Top'), findsNothing);
    expect(find.text('Relevance'), findsNothing);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    expect(find.byType(MenuAnchor), findsWidgets);
    expect(find.text('Top'), findsOneWidget);
    expect(find.text('Relevance'), findsOneWidget);
    await tester.tap(find.text(sort));
    await tester.pumpAndSettle();
    expect(selector, findsOneWidget);
    expect(find.text(sort), findsOneWidget);
    expect(find.text('New'), findsNothing);
    expect(find.text(sort == 'Top' ? 'Relevance' : 'Top'), findsNothing);
  }

  testWidgets('Comments retain Relevance independently of Posts', (
    tester,
  ) async {
    when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
        .thenAnswer((_) async => TimelineResponse(feed: [removalPost()]));
    when(mockApiService.searchComments(q: 'ocean'))
        .thenAnswer((_) async => (comments: const <Never>[], cursor: null));
    when(mockApiService.searchComments(q: 'ocean', sort: 'relevance'))
        .thenAnswer(
          (_) async => (
            comments: [
              (
                comment: liveTarget(text: 'Ocean currents').comment,
                post: removalPost().post,
              ),
            ],
            cursor: null,
          ),
        );
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await tester.tap(find.text('Comments'));
    await settle(tester);
    await typeSearch(tester, 'ocean');
    await changeFromNew(tester, 'Relevance');
    await swipeResults(tester, left: false);
    expect(find.text('New'), findsOneWidget);
    await swipeResults(tester, left: true);
    expect(find.text('Relevance'), findsOneWidget);
    verify(mockApiService.searchComments(q: 'ocean')).called(1);
    verify(mockApiService.searchComments(q: 'ocean', sort: 'relevance'))
        .called(1);
    expect(
      find.textContaining('Ocean currents', findRichText: true),
      findsWidgets,
    );
    await unmount(tester);
  });

  testWidgets('An empty post author handle falls back to the DID', (
    tester,
  ) async {
    final post = removalPost().post.copyWith(
      author: AuthorView(did: 'did:plc:postauthor', handle: ''),
    );
    when(mockApiService.searchPosts(q: 'ocean', sort: 'new')).thenAnswer(
      (_) async => TimelineResponse(feed: [FeedViewPost(post: post)]),
    );
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await typeSearch(tester, 'ocean');
    expect(find.text(post.author.did), findsOneWidget);
    expect(find.text('@'), findsNothing);
    await unmount(tester);
  });

  testWidgets('An invalid comment author handle falls back to the DID', (
    tester,
  ) async {
    final source = liveTarget().comment;
    final comment = CommentView(
      uri: source.uri,
      cid: source.cid,
      createdAt: source.createdAt,
      indexedAt: source.indexedAt,
      author: AuthorView(did: targetAuthorDid, handle: 'handle.invalid'),
      post: source.post,
      record: source.record,
      stats: source.stats,
    );
    when(mockApiService.searchComments(q: 'ocean')).thenAnswer(
      (_) async => (
        comments: [(comment: comment, post: removalPost().post)],
        cursor: null,
      ),
    );
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await tester.tap(find.text('Comments'));
    await tester.pumpAndSettle();
    await typeSearch(tester, 'ocean');
    expect(find.text(targetAuthorDid), findsOneWidget);
    expect(find.text('@handle.invalid'), findsNothing);
    await unmount(tester);
  });

  testWidgets('Restored session recovery refetches the current search', (
    tester,
  ) async {
    final auth = _RecoveringAuth();
    when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
        .thenAnswer((_) async => TimelineResponse(feed: []));
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
      authProvider: auth,
    );
    await typeSearch(tester, 'ocean');
    expect(find.text('No posts match "ocean"'), findsOneWidget);
    when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
        .thenAnswer((_) async => TimelineResponse(feed: [removalPost()]));
    auth.recover();
    await tester.pump(pastDebounce);
    await tester.pumpAndSettle();
    expect(find.text('ocean'), findsOneWidget);
    expect(find.text('Post P body'), findsOneWidget);
    verify(mockApiService.searchPosts(q: 'ocean', sort: 'new')).called(2);
    await unmount(tester);
  });

  testWidgets(
    'Failed refresh after last post removal retries without a cursor',
    (tester) async {
      when(mockApiService.searchPosts(q: 'ocean', sort: 'new')).thenAnswer(
        (_) async =>
            TimelineResponse(feed: [removalPost()], cursor: 'old-page'),
      );
      await pumpDiscovery(
        tester,
        screen: const GlobalSearchScreen(),
        firstFrameOnly: true,
      );
      await typeSearch(tester, 'ocean');
      expect(find.text('Show more'), findsOneWidget);
      postChanges.removePost(removalPostUri);
      await tester.pumpAndSettle();
      expect(find.text('Post P body'), findsNothing);
      when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
          .thenThrow(ApiException('Service unavailable', statusCode: 503));
      await tester.drag(find.byType(ListView), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(find.text('Show more'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
      when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
          .thenAnswer((_) async => TimelineResponse(feed: []));
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('No posts match "ocean"'), findsOneWidget);
      verifyNever(
        mockApiService.searchPosts(q: 'ocean', sort: 'new', cursor: 'old-page'),
      );
      await unmount(tester);
    },
  );

  Future<void> startPostSearch(WidgetTester tester) async {
    when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
        .thenAnswer((_) async => TimelineResponse(feed: [removalPost()]));
    when(mockApiService.searchComments(q: 'ocean'))
        .thenAnswer((_) async => (comments: const <Never>[], cursor: null));
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
      signedInDid: 'did:plc:first',
    );
    await typeSearch(tester, 'ocean');
    expect(find.text('Post P body'), findsOneWidget);
  }

  Future<void> cacheDiscussion(WidgetTester tester) async {
    await startPostSearch(tester);
    when(mockApiService.searchComments(q: 'ocean')).thenAnswer(
      (_) async => (
        comments: [(comment: liveTarget().comment, post: removalPost().post)],
        cursor: null,
      ),
    );
    await swipeResults(tester, left: true);
    expect(find.text(targetText), findsOneWidget);
    expect(find.text('Post P'), findsOneWidget);
  }

  testWidgets('Comment pagination continues past a page hidden by a post '
      'removal', (tester) async {
    await startPostSearch(tester);
    final post = removalPost().post;
    final other = post.copyWith(uri: '${post.uri}2', cid: 'cid-p2', rkey: 'p2');
    final sibling = liveSibling().comment;
    final visible = CommentView(
      uri: sibling.uri,
      cid: sibling.cid,
      author: sibling.author,
      record: sibling.record,
      post: CommentRef(uri: other.uri, cid: other.cid),
      createdAt: sibling.createdAt,
      indexedAt: sibling.indexedAt,
      stats: sibling.stats,
    );
    when(mockApiService.searchComments(q: 'ocean')).thenAnswer(
      (_) async => (
        comments: [(comment: liveTarget().comment, post: post)],
        cursor: 'second',
      ),
    );
    when(mockApiService.searchComments(q: 'ocean', cursor: 'second'))
        .thenAnswer(
          (_) async => (
            comments: [(comment: liveRoot().comment, post: post)],
            cursor: 'third',
          ),
        );
    when(mockApiService.searchComments(q: 'ocean', cursor: 'third')).thenAnswer(
      (_) async => (comments: [(comment: visible, post: other)], cursor: null),
    );
    await swipeResults(tester, left: true);
    expect(find.text(targetText), findsOneWidget);
    postChanges.removePost(removalPostUri);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show more'));
    await tester.pumpAndSettle();
    expect(find.text(rootText), findsNothing);
    expect(find.text('Show more'), findsOneWidget);
    await tester.tap(find.text('Show more'));
    await tester.pumpAndSettle();
    expect(find.text(siblingText), findsOneWidget);
    expect(find.text('Show more'), findsNothing);
    await unmount(tester);
  });

  testWidgets(
    'Manual refresh restores comments when the server restores their parent',
    (tester) async {
      await cacheDiscussion(tester);
      postChanges.removePost(removalPostUri);
      await tester.pumpAndSettle();
      expect(find.text(targetText), findsNothing);
      await tester.drag(find.byType(ListView), const Offset(0, 400));
      await tester.pumpAndSettle();
      verify(mockApiService.searchComments(q: 'ocean')).called(2);
      expect(find.text('Post P'), findsOneWidget);
      expect(find.text(targetText), findsOneWidget);
      await unmount(tester);
    },
  );

  for (final withheld in [false, true]) {
    testWidgets('A ${withheld ? 'withheld' : 'removed'} post and its comments '
        'disappear from search', (tester) async {
      await cacheDiscussion(tester);
      if (withheld) {
        postChanges.withholdPost(
          const PostGetCommunityRemoved(uri: removalPostUri),
        );
      } else {
        postChanges.removePost(removalPostUri);
      }
      await tester.pumpAndSettle();
      expect(find.text(targetText), findsNothing);
      expect(find.text('Post P'), findsNothing);
      await swipeResults(tester, left: false);
      expect(find.text('Post P'), findsNothing);
      expect(find.text('Post P body'), findsNothing);
      await unmount(tester);
    });
  }

  testWidgets(
    'Post replacements update both the comment parent and cached post',
    (tester) async {
      await cacheDiscussion(tester);
      postChanges.replacePost(
        removalPost().post.copyWith(
          record: const PostRecord(
            title: 'Updated title',
            content: 'Updated body',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Updated title'), findsOneWidget);
      expect(find.text(targetText), findsOneWidget);
      await swipeResults(tester, left: false);
      expect(find.text('Updated title'), findsOneWidget);
      expect(find.text('Updated body'), findsOneWidget);
      expect(find.text('Post P body'), findsNothing);
      await unmount(tester);
    },
  );

  testWidgets('A comment edit updates the cached Comments tab', (tester) async {
    await cacheDiscussion(tester);
    await swipeResults(tester, left: false);
    commentChanges.replaceComment(liveTarget(text: 'Edited comment').comment);
    await swipeResults(tester, left: true);
    expect(find.text('Edited comment'), findsOneWidget);
    expect(find.text(targetText), findsNothing);
    verify(mockApiService.searchComments(q: 'ocean')).called(1);
    await unmount(tester);
  });

  testWidgets('Editing the query invalidates inactive tabs', (tester) async {
    when(mockApiService.searchComments(q: 'lake'))
        .thenAnswer((_) async => (comments: const <Never>[], cursor: null));
    when(mockApiService.searchPosts(q: 'lake', sort: 'new'))
        .thenAnswer((_) async => TimelineResponse(feed: []));
    await startPostSearch(tester);
    await swipeResults(tester, left: true);
    await typeSearch(tester, 'lake');
    await swipeResults(tester, left: false);
    expect(find.text('Post P body'), findsNothing);
    expect(find.text('No posts match "lake"'), findsOneWidget);
    verify(mockApiService.searchPosts(q: 'lake', sort: 'new')).called(1);
    await unmount(tester);
  });

  testWidgets(
    'A failed pull refresh keeps the previous posts and offers retry',
    (tester) async {
      await startPostSearch(tester);
      when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
          .thenThrow(ApiException('Service unavailable', statusCode: 503));
      await tester.drag(find.byType(ListView), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(find.text('Post P body'), findsOneWidget);
      expect(find.text('Could not refresh results.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
          .thenAnswer((_) async => TimelineResponse(feed: []));
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Could not refresh results.'), findsNothing);
      expect(find.text('Post P body'), findsNothing);
      expect(find.text('No posts match "ocean"'), findsOneWidget);
      await unmount(tester);
    },
  );

  testWidgets(
    'A 429 search response shows rate limit guidance without raw server text',
    (tester) async {
      const serverText = 'Internal quota exceeded for ocean';
      when(mockApiService.searchPosts(q: 'ocean', sort: 'new'))
          .thenThrow(ApiException(serverText, statusCode: 429));
      await pumpDiscovery(
        tester,
        screen: const GlobalSearchScreen(),
        firstFrameOnly: true,
      );
      await typeSearch(tester, 'ocean');
      expect(find.text('Too many searches. Try again later.'), findsOneWidget);
      expect(find.textContaining(serverText), findsNothing);
      await unmount(tester);
    },
  );

  testWidgets('Pulling to refresh reloads only the current tab', (
    tester,
  ) async {
    await startPostSearch(tester);
    await swipeResults(tester, left: true);
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    verify(mockApiService.searchComments(q: 'ocean')).called(2);
    await swipeResults(tester, left: false);
    expect(find.text('Post P body'), findsOneWidget);
    verify(mockApiService.searchPosts(q: 'ocean', sort: 'new')).called(1);
    await unmount(tester);
  });

  testWidgets('An account change clears visible and cached results', (
    tester,
  ) async {
    await startPostSearch(tester);
    await swipeResults(tester, left: true);
    final auth =
        tester.element(find.byType(GlobalSearch)).read<AuthProvider>()
            as FakeAuthProvider;
    expect(find.text('No comments match "ocean"'), findsOneWidget);
    auth.notifyWithoutChange();
    await tester.pumpAndSettle();
    expect(find.text('No comments match "ocean"'), findsOneWidget);
    auth.setSignedInDid('did:plc:second');
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('No comments match "ocean"'), findsNothing);
    await tester.tap(find.text('Posts'));
    await tester.pumpAndSettle();
    expect(find.text('Post P body'), findsNothing);
    verify(mockApiService.searchComments(q: 'ocean')).called(1);
    await typeSearch(tester, 'ocean');
    verify(mockApiService.searchPosts(q: 'ocean', sort: 'new')).called(2);
    await unmount(tester);
  });

  testWidgets('Returning to a loading tab reuses its in-flight request', (
    tester,
  ) async {
    await startPostSearch(tester);
    for (final label in ['Communities', 'Posts', 'Communities']) {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
    }
    expect(searches, hasLength(1));
    await answer(tester, 'ocean', [gardenCommunity]);
    expect(find.text('Garden'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('People retains loaded pages and scroll position', (
    tester,
  ) async {
    AuthorView person(int i) =>
        AuthorView(did: 'did:plc:user$i', handle: 'person$i.coves.test');
    when(mockApiService.searchActors(q: 'ocean'))
        .thenAnswer((_) async => (actors: [person(0)], cursor: 'more'));
    when(mockApiService.searchActors(q: 'ocean', cursor: 'more')).thenAnswer(
      (_) async =>
          (actors: [for (var i = 1; i <= 20; i++) person(i)], cursor: null),
    );
    await startPostSearch(tester);
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show more'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -1500));
    await tester.pumpAndSettle();
    final last = find.text('@person20.coves.test').hitTestable();
    final position = tester.getTopLeft(last);
    await swipeResults(tester, left: false);
    await swipeResults(tester, left: true);
    expect(last, findsOneWidget);
    expect(tester.getTopLeft(last), position);
    verify(mockApiService.searchActors(q: 'ocean')).called(1);
    verify(mockApiService.searchActors(q: 'ocean', cursor: 'more')).called(1);
    await unmount(tester);
  });

  testWidgets('Top starts Posts again without the New cursor', (tester) async {
    when(mockApiService.searchPosts(q: 'ocean', sort: 'new')).thenAnswer(
      (_) async => TimelineResponse(feed: [removalPost()], cursor: 'new-page'),
    );
    when(mockApiService.searchPosts(q: 'ocean', sort: 'top'))
        .thenAnswer((_) async => TimelineResponse(feed: []));
    await pumpDiscovery(
      tester,
      screen: const GlobalSearchScreen(),
      firstFrameOnly: true,
    );
    await typeSearch(tester, 'ocean');
    expect(find.text('Post P'), findsOneWidget);
    expect(find.text('Show more'), findsOneWidget);
    await changeFromNew(tester, 'Top');
    verify(mockApiService.searchPosts(q: 'ocean', sort: 'top')).called(1);
    expect(find.text('Post P'), findsNothing);
    expect(find.text('Show more'), findsNothing);
    expect(find.text('No posts match "ocean"'), findsOneWidget);
    when(mockApiService.searchPosts(q: 'lake', sort: 'new'))
        .thenAnswer((_) async => TimelineResponse(feed: []));
    await typeSearch(tester, 'lake');
    expect(find.text('New'), findsOneWidget);
    verify(mockApiService.searchPosts(q: 'lake', sort: 'new')).called(1);
    await unmount(tester);
  });

  testWidgets('Explore reserves each section until its data arrives', (
    tester,
  ) async {
    final subscribed = holdSection(10);
    final popular = holdSection(8);
    final recent = holdSection(5);
    await pumpDiscovery(
      tester,
      firstFrameOnly: true,
      signedInDid: 'did:plc:reader',
    );

    // Look for the painted avatar footprints of chips, cards and list rows.
    Finder blocks(double side) => find.byElementPredicate(
      (element) =>
          element.widget is DecoratedBox && element.size == Size.square(side),
    );
    void expectPlaceholders() {
      expect(find.text('Your Communities'), findsOneWidget);
      expect(find.text('Popular'), findsOneWidget);
      expect(find.text('Recently Created'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(blocks(56), findsWidgets);
      expect(blocks(40), findsWidgets);
      expect(blocks(48), findsWidgets);
    }

    expectPlaceholders();
    await settle(tester);
    expectPlaceholders();
    final recentTop = tester.getTopLeft(find.text('Recently Created')).dy;
    popular.complete(CommunitiesResponse(communities: popularFixtures));
    await settle(tester);
    expect(find.text('Photos'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Recently Created')).dy, recentTop);
    expect(blocks(48), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    subscribed.complete(CommunitiesResponse(communities: [gamingCommunity]));
    recent.complete(CommunitiesResponse(communities: newFixtures));
    await settle(tester);
    expect(find.text('Gaming'), findsOneWidget);
    expect(find.text('Hiking'), findsOneWidget);
    await unmount(tester);
  });

  Future<void> startRefresh(WidgetTester tester) async {
    unawaited(
      tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show(),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await settle(tester);
  }

  testWidgets('refresh keeps the previous sections visible until replaced', (
    tester,
  ) async {
    await pumpDiscovery(tester);
    expect(find.text('Your Communities'), findsNothing);
    final popular = holdSection(8);
    final recent = holdSection(5);
    await startRefresh(tester);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Hiking'), findsOneWidget);
    popular.complete(CommunitiesResponse(communities: [gamingCommunity]));
    await settle(tester);
    expect(find.text('Gaming'), findsOneWidget);
    expect(find.text('Hiking'), findsOneWidget);
    recent.complete(CommunitiesResponse(communities: [gardenCommunity]));
    await tester.pumpAndSettle();
    expect(find.text('Gaming'), findsOneWidget);
    expect(find.text('Garden'), findsOneWidget);
    await unmount(tester);
  });

  for (final allFail in [false, true]) {
    testWidgets(
      '${allFail ? "total" : "partial"} refresh keeps rows on failure',
      (tester) async {
        await pumpDiscovery(tester);
        final popular = holdSection(8);
        final recent = holdSection(5);
        await startRefresh(tester);
        recent.completeError(ApiException('offline', statusCode: 503));
        await settle(tester);
        if (allFail) {
          popular.completeError(ApiException('offline', statusCode: 503));
        } else {
          popular.complete(CommunitiesResponse(communities: [gamingCommunity]));
        }
        await tester.pumpAndSettle();
        expect(find.text('Hiking'), findsOneWidget);
        expect(find.text(allFail ? 'Photos' : 'Gaming'), findsOneWidget);
        expect(find.byType(SnackBar), findsOneWidget);
        // A second queued message would appear as soon as the first closes.
        ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
            .removeCurrentSnackBar();
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
        await unmount(tester);
      },
    );
  }

  testWidgets('empty sections remain visible during and after failed refresh', (
    tester,
  ) async {
    for (final limit in [10, 8, 5]) {
      holdSection(limit).complete(CommunitiesResponse(communities: []));
    }
    await pumpDiscovery(tester, signedInDid: 'did:plc:reader');
    void expectEmptySections() {
      expect(find.text('Join your first community'), findsOneWidget);
      expect(find.text('No communities yet'), findsNWidgets(2));
    }

    expectEmptySections();
    final pending = [
      for (final limit in [10, 8, 5]) holdSection(limit),
    ];
    await startRefresh(tester);
    expectEmptySections();
    for (final section in pending) {
      section.completeError(ApiException('offline', statusCode: 503));
    }
    await tester.pumpAndSettle();
    expectEmptySections();
    expect(find.byType(SnackBar), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('A0 search asks the server and finds a community that is in no '
      'loaded section', (tester) async {
    await pumpDiscovery(tester);

    await typeSearch(tester, ' Gam ');
    expect(searches.map((search) => search.query), ['gam']);

    await answer(tester, 'gam', [gamingCommunity]);
    expect(find.text('Gaming'), findsOneWidget);
    expect(find.text('1 result'), findsOneWidget);
    verifyNever(
      mockApiService.listCommunities(
        limit: 100,
        cursor: anyNamed('cursor'),
        sort: anyNamed('sort'),
        subscribed: anyNamed('subscribed'),
      ),
    );

    await unmount(tester);
  });

  testWidgets('A1 a stale response for an earlier query does not replace the '
      'results for the query now in the field', (tester) async {
    await pumpDiscovery(tester);

    await typeSearch(tester, 'ga');
    await typeSearch(tester, 'gam');
    expect(searches.map((search) => search.query), ['ga', 'gam']);

    await answer(tester, 'gam', [gamingCommunity]);
    await answer(tester, 'ga', [gamingCommunity, gardenCommunity]);

    expect(find.text('Gaming'), findsOneWidget);
    expect(
      find.text('Garden'),
      findsNothing,
      reason: '"Garden" is from the stale "ga" response',
    );
    expect(find.text('1 result'), findsOneWidget);

    await unmount(tester);
  });

  for (final (label, clearedText) in [
    ('empty text', ''),
    ('whitespace-only text', '   '),
  ]) {
    testWidgets('A2 a response arriving after the field was cleared ($label) '
        'leaves the browse sections showing', (tester) async {
      await pumpDiscovery(tester);

      await typeSearch(tester, 'ga');
      await typeSearch(tester, clearedText);
      expect(find.text('Popular'), findsOneWidget);

      await answer(tester, 'ga', [gamingCommunity, gardenCommunity]);
      expectBrowseSections();

      await unmount(tester);
    });
  }

  testWidgets('A3 an edit that normalizes to the same query does not search '
      'again', (tester) async {
    await pumpDiscovery(tester);

    await typeSearch(tester, 'gam');
    await answer(tester, 'gam', [gamingCommunity]);
    await typeSearch(tester, ' GAM ');

    expect(searches.map((search) => search.query), ['gam']);
    expect(find.text('Gaming'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('A4 a response landing after the text changed but before the '
      'debounce fires is not shown', (tester) async {
    await pumpDiscovery(tester);

    await typeSearch(tester, 'ga');
    // Inside the 300ms debounce: no "gam" request yet.
    await tester.enterText(find.byType(TextField), 'gam');
    await tester.pump(const Duration(milliseconds: 50));
    await answer(tester, 'ga', [gamingCommunity, gardenCommunity]);

    expect(
      find.text('Garden'),
      findsNothing,
      reason: '"Garden" is from the "ga" response, and the field says "gam"',
    );

    await tester.pump(pastDebounce);
    expect(searches.map((search) => search.query), ['ga', 'gam']);
    await answer(tester, 'gam', [gamingCommunity]);
    expect(find.text('Gaming'), findsOneWidget);
    expect(find.text('1 result'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('A5 editing away and back to the in-flight query searches '
      'again instead of waiting on the abandoned request', (tester) async {
    await pumpDiscovery(tester);

    await typeSearch(tester, 'gam');
    await tester.enterText(find.byType(TextField), 'gamx');
    await tester.pump(const Duration(milliseconds: 50));
    await typeSearch(tester, 'gam');

    expect(searches.map((search) => search.query), ['gam', 'gam']);
    await answer(tester, 'gam', [gamingCommunity]);
    expect(find.text('Gaming'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await unmount(tester);
  });

  for (final (cursor, label) in [(null, '50 results'), ('50', '50+ results')]) {
    testWidgets('A6 full community page shows "$label" with cursor $cursor', (
      tester,
    ) async {
      await pumpDiscovery(tester);
      await typeSearch(tester, 'gam');
      searches.single.completer.complete(
        CommunitiesResponse(
          communities: [
            for (var i = 0; i < 50; i++)
              CommunityView(did: 'did:plc:many$i', name: 'gam$i'),
          ],
          cursor: cursor,
        ),
      );
      await settle(tester);
      expect(find.text(label), findsOneWidget);
      await unmount(tester);
    });
  }

  group('when the search request fails', () {
    // Section fixtures for the failure fallback, which filters the
    // deduplicated section data. "Gamers" matches both "ga" and "gam" and
    // appears in popular AND new under one DID, so it must be listed once;
    // "Gardeners" matches "ga" but not "gam".
    final gamersCommunity = CommunityView(
      did: 'did:plc:section-gamers',
      name: 'gamers',
      displayName: 'Gamers',
    );
    final gardenersCommunity = CommunityView(
      did: 'did:plc:section-gardeners',
      name: 'gardeners',
      displayName: 'Gardeners',
    );

    // Runs after the outer setUp; mockito answers with the latest matching
    // stub, so only this group sees these sections.
    setUp(() {
      when(
        mockApiService.listCommunities(
          limit: 8,
          cursor: anyNamed('cursor'),
          sort: anyNamed('sort'),
          subscribed: anyNamed('subscribed'),
        ),
      ).thenAnswer(
        (_) async => CommunitiesResponse(
          communities: [gamersCommunity, gardenersCommunity],
        ),
      );
      when(
        mockApiService.listCommunities(
          limit: 5,
          cursor: anyNamed('cursor'),
          sort: 'new',
          subscribed: anyNamed('subscribed'),
        ),
      ).thenAnswer(
        (_) async => CommunitiesResponse(communities: [gamersCommunity]),
      );
    });

    testWidgets('B1 the fallback filters the deduplicated sections and offers '
        'a retry', (tester) async {
      await pumpDiscovery(tester);

      await typeSearch(tester, 'gam');
      await fail(tester, 'gam');

      expect(find.text('Gamers'), findsOneWidget);
      expect(find.text('Gardeners'), findsNothing);
      expect(find.text('1 result'), findsOneWidget);
      expect(find.text('· tap to retry'), findsOneWidget);
      expect(find.textContaining('Could not search all'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets(
      'Partial results stay labelled after returning to Communities',
      (tester) async {
        when(
          mockApiService.searchActors(q: 'gam'),
        ).thenAnswer((_) async => (actors: const <AuthorView>[], cursor: null));
        await pumpDiscovery(tester);
        await typeSearch(tester, 'gam');
        await fail(tester, 'gam');
        await swipeResults(tester, left: false);
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
        await swipeResults(tester, left: true);
        expect(searches, hasLength(1));
        expect(find.text('Gamers'), findsOneWidget);
        expect(find.text('1 result'), findsOneWidget);
        expect(find.text('Partial results'), findsOneWidget);
        expect(find.text('· tap to retry'), findsOneWidget);
        await unmount(tester);
      },
    );

    testWidgets('B1b a failure whose fallback finds nothing says the search '
        'failed, not that nothing matches, and can retry', (tester) async {
      await pumpDiscovery(tester);

      await typeSearch(tester, 'zzz');
      await fail(tester, 'zzz');

      expect(find.textContaining('No communities match'), findsNothing);
      expect(find.text("Couldn't search all communities"), findsOneWidget);

      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(searches.map((search) => search.query), ['zzz', 'zzz']);

      await answer(tester, 'zzz', []);
      expect(find.text('No communities match "zzz"'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('B2 a failure arriving after the field was cleared leaves the '
        'browse sections showing', (tester) async {
      await pumpDiscovery(tester);

      await typeSearch(tester, 'ga');
      await typeSearch(tester, '');
      await fail(tester, 'ga');

      expect(find.text('Popular'), findsOneWidget);
      expect(find.text('Recently Created'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d+ results?$')), findsNothing);
      expect(find.textContaining('Could not search all'), findsNothing);

      await unmount(tester);
    });

    testWidgets('B3 tapping retry searches the server again and replaces the '
        'fallback', (tester) async {
      await pumpDiscovery(tester);

      await typeSearch(tester, 'gam');
      await fail(tester, 'gam');
      // Let the failure snackbar go so it cannot cover the retry link.
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('· tap to retry'));
      await tester.pump();
      expect(searches.map((search) => search.query), ['gam', 'gam']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await answer(tester, 'gam', [gamingCommunity]);
      expect(find.text('Gaming'), findsOneWidget);
      expect(find.text('Gamers'), findsNothing);
      expect(find.text('· tap to retry'), findsNothing);

      await unmount(tester);
    });
  });

  testWidgets('Popular can retry after a StateError during discovery', (
    tester,
  ) async {
    final first = holdSection(8);
    await pumpDiscovery(tester);
    first.completeError(StateError('Invalid community data'));
    await settle(tester);
    expect(find.text('Retry'), findsOneWidget);
    final retry = holdSection(8);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    retry.complete(CommunitiesResponse(communities: popularFixtures));
    await tester.pumpAndSettle();
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await unmount(tester);
  });

  group('section load failure copy', () {
    for (final row in errorCopyRows(
      'Could not load communities. Please try again.',
    )) {
      testWidgets('a ${row.name} Popular load failure shows '
          '"${row.expected}"', (tester) async {
        when(
          mockApiService.listCommunities(
            limit: 8,
            cursor: anyNamed('cursor'),
            sort: anyNamed('sort'),
            subscribed: anyNamed('subscribed'),
          ),
        ).thenThrow(row.error);

        await pumpDiscovery(tester);

        expect(find.text(row.expected), findsOneWidget);
        if (row.rawText case final rawText?) {
          expect(find.textContaining(rawText), findsNothing);
        }

        await unmount(tester);
      });
    }
  });
}
