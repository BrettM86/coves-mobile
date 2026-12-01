// Acceptance tests for the Communities discovery search.
//
// Search runs on the server (social.coves.community.search). It used to
// filter the first 100 *popular* communities on the device, so a community
// outside that page, which is most new ones, showed up under "Recently
// Created" but never in search. These tests pin the server search, and that
// a slow response for an older query never replaces the results for what the
// field says now.

import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/community_subscription_provider.dart';
import 'package:coves_flutter/screens/home/communities_discovery_screen.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/error_copy_rows.dart';
import '../test_helpers/fake_providers.dart';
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

void main() {
  late MockCovesApiService mockApiService;
  late List<PendingSearch> searches;

  setUp(() {
    mockApiService = MockCovesApiService();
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
      final search = PendingSearch(
        invocation.namedArguments[#query] as String,
      );
      searches.add(search);
      return search.completer.future;
    });
  });

  Future<void> pumpDiscovery(WidgetTester tester) async {
    final auth = FakeAuthProvider();
    final subscriptions = FakeSubscriptionProvider(
      authProvider: auth,
      apiService: mockApiService,
    );
    addTearDown(subscriptions.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<CovesApiService>.value(value: mockApiService),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<CommunitySubscriptionProvider>.value(
            value: subscriptions,
          ),
        ],
        // The screen is normally embedded in MainShellScreen, which owns
        // the Scaffold its Material widgets need.
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(body: CommunitiesDiscoveryScreen()),
        ),
      ),
    );
    // Post-frame section loads resolve immediately.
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

  testWidgets('A6 a full page of results is labelled as possibly incomplete', (
    tester,
  ) async {
    await pumpDiscovery(tester);

    await typeSearch(tester, 'gam');
    await answer(tester, 'gam', [
      for (var i = 0; i < 50; i++)
        CommunityView(did: 'did:plc:many$i', name: 'gam$i'),
    ]);
    expect(find.text('50+ results'), findsOneWidget);

    await unmount(tester);
  });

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
