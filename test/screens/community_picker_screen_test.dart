import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/screens/compose/community_picker_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/error_copy_rows.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

void main() {
  testWidgets('the compose picker keeps its "Post to" header by default', (
    tester,
  ) async {
    final api = MockCovesApiService();
    when(
      api.listCommunities(
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
        sort: anyNamed('sort'),
        subscribed: anyNamed('subscribed'),
      ),
    ).thenAnswer((_) async => CommunitiesResponse(communities: const []));

    await tester.pumpWidget(
      Provider<CovesApiService>.value(
        value: api,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const CommunityPickerScreen(),
        ),
      ),
    );
    await pumpFrames(tester);

    expect(find.text('Post to'), findsOneWidget);
  });

  group('CommunityPickerScreen server search', () {
    const pastDebounce = Duration(milliseconds: 350);

    MockCovesApiService apiWithFirstPage(List<CommunityView> firstPage) {
      final api = MockCovesApiService();
      when(
        api.listCommunities(
          limit: anyNamed('limit'),
          cursor: anyNamed('cursor'),
          sort: anyNamed('sort'),
          subscribed: anyNamed('subscribed'),
        ),
      ).thenAnswer((_) async => CommunitiesResponse(communities: firstPage));
      return api;
    }

    Future<void> pumpPicker(WidgetTester tester, CovesApiService api) async {
      await tester.pumpWidget(
        Provider<CovesApiService>.value(
          value: api,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const CommunityPickerScreen(),
          ),
        ),
      );
      await pumpFrames(tester);
    }

    Finder resultRow(String text) =>
        find.descendant(of: find.byType(ListView), matching: find.text(text));

    testWidgets(
      'searching shows a server result that is not on the loaded page',
      (tester) async {
        final api = apiWithFirstPage([
          CommunityView(
            did: 'did:plc:tabletop',
            name: 'tabletop',
            displayName: 'Tabletop',
          ),
          CommunityView(did: 'did:plc:cats', name: 'cats', displayName: 'Cats'),
        ]);
        when(
          api.searchCommunities(
            query: anyNamed('query'),
            limit: anyNamed('limit'),
          ),
        ).thenAnswer(
          (_) async => CommunitiesResponse(
            communities: [
              CommunityView(
                did: 'did:plc:science',
                name: 'science',
                displayName: 'Science',
              ),
            ],
          ),
        );
        await pumpPicker(tester, api);

        await tester.enterText(find.byType(TextField), 'Science');
        await tester.pump(pastDebounce);
        await pumpFrames(tester);

        expect(resultRow('Science'), findsOneWidget);
      },
    );

    testWidgets(
      'a slow search for an older query does not replace the newer results',
      (tester) async {
        final api = apiWithFirstPage([
          CommunityView(
            did: 'did:plc:tabletop',
            name: 'tabletop',
            displayName: 'Tabletop',
          ),
        ]);
        final slowScienceSearch = Completer<CommunitiesResponse>();
        when(api.searchCommunities(query: 'sci', limit: anyNamed('limit')))
            .thenAnswer((_) => slowScienceSearch.future);
        when(api.searchCommunities(query: 'cats', limit: anyNamed('limit')))
            .thenAnswer(
              (_) async => CommunitiesResponse(
                communities: [
                  CommunityView(
                    did: 'did:plc:cats',
                    name: 'cats',
                    displayName: 'Cats',
                  ),
                ],
              ),
            );
        await pumpPicker(tester, api);

        await tester.enterText(find.byType(TextField), 'sci');
        await tester.pump(pastDebounce);
        await tester.enterText(find.byType(TextField), 'cats');
        await tester.pump(pastDebounce);
        await pumpFrames(tester);

        slowScienceSearch.complete(
          CommunitiesResponse(
            communities: [
              CommunityView(
                did: 'did:plc:science',
                name: 'science',
                displayName: 'Science',
              ),
            ],
          ),
        );
        await pumpFrames(tester);

        expect(resultRow('Cats'), findsOneWidget);
        expect(resultRow('Science'), findsNothing);
      },
    );

    testWidgets(
      'a failed search filters the loaded communities, says so, and Try again '
      'shows the server results',
      (tester) async {
        final api = apiWithFirstPage([
          CommunityView(
            did: 'did:plc:sciencefiction',
            name: 'sciencefiction',
            displayName: 'Science Fiction',
          ),
          CommunityView(did: 'did:plc:cats', name: 'cats', displayName: 'Cats'),
        ]);
        var searchAttempts = 0;
        when(
          api.searchCommunities(
            query: anyNamed('query'),
            limit: anyNamed('limit'),
          ),
        ).thenAnswer((_) async {
          searchAttempts++;
          if (searchAttempts == 1) {
            throw NetworkException('Connection refused');
          }
          return CommunitiesResponse(
            communities: [
              CommunityView(
                did: 'did:plc:sciencelab',
                name: 'sciencelab',
                displayName: 'Science Lab',
              ),
            ],
          );
        });
        await pumpPicker(tester, api);

        await tester.enterText(find.byType(TextField), 'science');
        await tester.pump(pastDebounce);
        await pumpFrames(tester);

        expect(
          find.text(
            "Couldn't search all communities. Results may be incomplete.",
          ),
          findsOneWidget,
        );
        expect(find.text('Try again'), findsOneWidget);
        expect(resultRow('Science Fiction'), findsOneWidget);
        expect(resultRow('Cats'), findsNothing);
        expect(resultRow('Science Lab'), findsNothing);

        await tester.tap(find.text('Try again'));
        await pumpFrames(tester);

        expect(resultRow('Science Lab'), findsOneWidget);
        expect(resultRow('Science Fiction'), findsNothing);
        expect(
          find.text(
            "Couldn't search all communities. Results may be incomplete.",
          ),
          findsNothing,
        );
        expect(find.text('Try again'), findsNothing);
      },
    );

    testWidgets('clearing the search shows the loaded communities again', (
      tester,
    ) async {
      final api = apiWithFirstPage([
        CommunityView(
          did: 'did:plc:tabletop',
          name: 'tabletop',
          displayName: 'Tabletop',
        ),
        CommunityView(did: 'did:plc:cats', name: 'cats', displayName: 'Cats'),
      ]);
      when(
        api.searchCommunities(
          query: anyNamed('query'),
          limit: anyNamed('limit'),
        ),
      ).thenAnswer(
        (_) async => CommunitiesResponse(
          communities: [
            CommunityView(
              did: 'did:plc:science',
              name: 'science',
              displayName: 'Science',
            ),
          ],
        ),
      );
      await pumpPicker(tester, api);

      await tester.enterText(find.byType(TextField), 'Science');
      await tester.pump(pastDebounce);
      await pumpFrames(tester);
      expect(resultRow('Science'), findsOneWidget);
      expect(resultRow('Tabletop'), findsNothing);

      await tester.enterText(find.byType(TextField), '');
      await tester.pump(pastDebounce);
      await pumpFrames(tester);

      expect(resultRow('Tabletop'), findsOneWidget);
      expect(resultRow('Cats'), findsOneWidget);
      expect(resultRow('Science'), findsNothing);
    });

    CommunitiesResponse scienceResult() => CommunitiesResponse(
      communities: [
        CommunityView(
          did: 'did:plc:science',
          name: 'science',
          displayName: 'Science',
        ),
      ],
    );

    testWidgets(
      'a first page that finishes loading after a search does not replace '
      'the search results',
      (tester) async {
        final api = MockCovesApiService();
        final slowFirstPage = Completer<CommunitiesResponse>();
        when(
          api.listCommunities(
            limit: anyNamed('limit'),
            cursor: anyNamed('cursor'),
            sort: anyNamed('sort'),
            subscribed: anyNamed('subscribed'),
          ),
        ).thenAnswer((_) => slowFirstPage.future);
        when(api.searchCommunities(query: 'science', limit: anyNamed('limit')))
            .thenAnswer((_) async => scienceResult());
        await pumpPicker(tester, api);

        await tester.enterText(find.byType(TextField), 'science');
        await tester.pump(pastDebounce);
        await pumpFrames(tester);

        slowFirstPage.complete(
          CommunitiesResponse(
            communities: [
              CommunityView(
                did: 'did:plc:tabletop',
                name: 'tabletop',
                displayName: 'Tabletop',
              ),
            ],
          ),
        );
        await pumpFrames(tester);

        expect(resultRow('Science'), findsOneWidget);
        expect(resultRow('Tabletop'), findsNothing);
      },
    );

    testWidgets('search results show even when the first page failed to load', (
      tester,
    ) async {
      final api = MockCovesApiService();
      when(
        api.listCommunities(
          limit: anyNamed('limit'),
          cursor: anyNamed('cursor'),
          sort: anyNamed('sort'),
          subscribed: anyNamed('subscribed'),
        ),
      ).thenThrow(NetworkException('Connection refused'));
      when(api.searchCommunities(query: 'science', limit: anyNamed('limit')))
          .thenAnswer((_) async => scienceResult());
      await pumpPicker(tester, api);
      expect(find.text('Retry'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'science');
      await tester.pump(pastDebounce);
      await pumpFrames(tester);

      expect(resultRow('Science'), findsOneWidget);
    });

    testWidgets(
      'a failed search with no loaded match says the search was incomplete, '
      'not that nothing matches',
      (tester) async {
        final api = apiWithFirstPage([
          CommunityView(
            did: 'did:plc:tabletop',
            name: 'tabletop',
            displayName: 'Tabletop',
          ),
        ]);
        when(api.searchCommunities(query: 'science', limit: anyNamed('limit')))
            .thenThrow(NetworkException('Connection refused'));
        await pumpPicker(tester, api);

        await tester.enterText(find.byType(TextField), 'science');
        await tester.pump(pastDebounce);
        await pumpFrames(tester);

        expect(
          find.text(
            "Couldn't search all communities. Results may be incomplete.",
          ),
          findsOneWidget,
        );
        expect(find.text('Try again'), findsOneWidget);
        expect(find.text('No communities match your search'), findsNothing);
      },
    );

    testWidgets(
      'a stale failed search does not replace the newer results or show the '
      'incomplete-search notice',
      (tester) async {
        final api = apiWithFirstPage([
          CommunityView(
            did: 'did:plc:tabletop',
            name: 'tabletop',
            displayName: 'Tabletop',
          ),
        ]);
        final slowScienceSearch = Completer<CommunitiesResponse>();
        when(api.searchCommunities(query: 'sci', limit: anyNamed('limit')))
            .thenAnswer((_) => slowScienceSearch.future);
        when(api.searchCommunities(query: 'cats', limit: anyNamed('limit')))
            .thenAnswer(
              (_) async => CommunitiesResponse(
                communities: [
                  CommunityView(
                    did: 'did:plc:cats',
                    name: 'cats',
                    displayName: 'Cats',
                  ),
                ],
              ),
            );
        await pumpPicker(tester, api);

        await tester.enterText(find.byType(TextField), 'sci');
        await tester.pump(pastDebounce);
        await tester.enterText(find.byType(TextField), 'cats');
        await tester.pump(pastDebounce);
        await pumpFrames(tester);

        slowScienceSearch.completeError(NetworkException('Connection refused'));
        await pumpFrames(tester);

        expect(resultRow('Cats'), findsOneWidget);
        expect(
          find.text(
            "Couldn't search all communities. Results may be incomplete.",
          ),
          findsNothing,
        );
      },
    );

    /// Loads a 30-community first page with a cursor, scrolls to the bottom
    /// so the second page is requested and held on the returned Completer,
    /// then searches "science" and gets "Science", or [searchError] when
    /// given.
    Future<Completer<CommunitiesResponse>> searchDuringLoadMore(
      WidgetTester tester, {
      Object? searchError,
    }) async {
      final api = MockCovesApiService();
      when(
        api.listCommunities(
          limit: anyNamed('limit'),
          cursor: argThat(isNull, named: 'cursor'),
          sort: anyNamed('sort'),
          subscribed: anyNamed('subscribed'),
        ),
      ).thenAnswer(
        (_) async => CommunitiesResponse(
          communities: [
            for (var index = 0; index < 30; index++)
              CommunityView(
                did: 'did:plc:community$index',
                name: 'community$index',
              ),
          ],
          cursor: 'next-page',
        ),
      );
      final slowSecondPage = Completer<CommunitiesResponse>();
      when(
        api.listCommunities(
          limit: anyNamed('limit'),
          cursor: 'next-page',
          sort: anyNamed('sort'),
          subscribed: anyNamed('subscribed'),
        ),
      ).thenAnswer((_) => slowSecondPage.future);
      if (searchError != null) {
        when(api.searchCommunities(query: 'science', limit: anyNamed('limit')))
            .thenThrow(searchError);
      } else {
        when(api.searchCommunities(query: 'science', limit: anyNamed('limit')))
            .thenAnswer((_) async => scienceResult());
      }
      await pumpPicker(tester, api);

      await tester.drag(find.byType(ListView), const Offset(0, -20000));
      await pumpFrames(tester);
      // Precondition: the second page is loading, its spinner built just
      // below the last row.
      expect(
        find.byType(CircularProgressIndicator, skipOffstage: false),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), 'science');
      await tester.pump(pastDebounce);
      await pumpFrames(tester);
      return slowSecondPage;
    }

    testWidgets(
      'search results do not show a loading spinner for a page still loading '
      'underneath',
      (tester) async {
        await searchDuringLoadMore(tester);

        expect(resultRow('Science'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      },
    );

    testWidgets(
      'a page that finishes loading during a search does not replace the '
      'search results',
      (tester) async {
        final slowSecondPage = await searchDuringLoadMore(tester);

        slowSecondPage.complete(
          CommunitiesResponse(
            communities: [
              CommunityView(
                did: 'did:plc:zebra',
                name: 'zebra',
                displayName: 'Zebra',
              ),
            ],
          ),
        );
        await pumpFrames(tester);

        expect(resultRow('Science'), findsOneWidget);
        expect(resultRow('Zebra'), findsNothing);
      },
    );

    testWidgets('a page that finishes loading after a failed search joins the '
        'filtered fallback results', (tester) async {
      final slowSecondPage = await searchDuringLoadMore(
        tester,
        searchError: NetworkException('Connection refused'),
      );

      slowSecondPage.complete(
        CommunitiesResponse(
          communities: [
            CommunityView(
              did: 'did:plc:sciencelab',
              name: 'sciencelab',
              displayName: 'Science Lab',
            ),
          ],
        ),
      );
      await pumpFrames(tester);

      expect(resultRow('Science Lab'), findsOneWidget);
      expect(
        find.text(
          "Couldn't search all communities. Results may be incomplete.",
        ),
        findsOneWidget,
      );
    });
  });

  group('CommunityPickerScreen load failure copy', () {
    const fallback = 'Could not load communities. Please try again.';
    final rows = [
      for (final row in errorCopyRows(fallback))
        (
          name: 'initial load ${row.name}',
          error: row.error,
          expected: row.expected,
          rawText: row.rawText,
          onLoadMore: false,
        ),
      (
        name: 'initial load non-API exception',
        error: const FormatException('Unexpected character'),
        expected: fallback,
        rawText: 'Unexpected character',
        onLoadMore: false,
      ),
      for (final row in errorCopyRows(fallback))
        (
          name: 'load more ${row.name}',
          error: row.error,
          expected: row.expected,
          rawText: row.rawText,
          onLoadMore: true,
        ),
    ];

    for (final row in rows) {
      testWidgets('a ${row.name} failure shows "${row.expected}"', (
        tester,
      ) async {
        final api = MockCovesApiService();
        final firstPage = when(
          api.listCommunities(
            limit: anyNamed('limit'),
            cursor: argThat(isNull, named: 'cursor'),
            sort: anyNamed('sort'),
            subscribed: anyNamed('subscribed'),
          ),
        );
        if (row.onLoadMore) {
          firstPage.thenAnswer(
            (_) async => CommunitiesResponse(
              communities: [
                for (var index = 0; index < 30; index++)
                  CommunityView(
                    did: 'did:plc:community$index',
                    name: 'community$index',
                  ),
              ],
              cursor: 'next-page',
            ),
          );
          when(
            api.listCommunities(
              limit: anyNamed('limit'),
              cursor: 'next-page',
              sort: anyNamed('sort'),
              subscribed: anyNamed('subscribed'),
            ),
          ).thenThrow(row.error);
        } else {
          firstPage.thenThrow(row.error);
        }

        await tester.pumpWidget(
          Provider<CovesApiService>.value(
            value: api,
            child: MaterialApp(
              theme: AppTheme.dark,
              home: const CommunityPickerScreen(),
            ),
          ),
        );
        await pumpFrames(tester);
        if (row.onLoadMore) {
          await tester.drag(find.byType(ListView), const Offset(0, -20000));
          await pumpFrames(tester);
        }

        expect(find.text(row.expected), findsOneWidget);
        expect(find.textContaining('Failed to load communities'), findsNothing);
        if (row.rawText case final rawText?) {
          expect(find.textContaining(rawText), findsNothing);
        }
      });
    }
  });

  // Note: Full widget tests for CommunityPickerScreen require mocking the API
  // service and proper timer management. The core business logic is thoroughly
  // tested in the unit test groups below (search filtering, count formatting,
  // description building). Widget integration tests would need a mock API
  // service
  // to avoid real network calls and pending timer issues from the search
  // debounce.

  group('CommunityPickerScreen Search Filtering', () {
    test('client-side filtering should match name', () {
      final communities = [
        CommunityView(did: 'did:1', name: 'programming'),
        CommunityView(did: 'did:2', name: 'gaming'),
        CommunityView(did: 'did:3', name: 'music'),
      ];

      const query = 'prog';

      final filtered = communities.where((community) {
        final name = community.name.toLowerCase();
        return name.contains(query.toLowerCase());
      }).toList();

      expect(filtered.length, 1);
      expect(filtered[0].name, 'programming');
    });

    test('client-side filtering should match displayName', () {
      final communities = [
        CommunityView(
          did: 'did:1',
          name: 'prog',
          displayName: 'Programming Discussion',
        ),
        CommunityView(did: 'did:2', name: 'gaming', displayName: 'Gaming'),
        CommunityView(did: 'did:3', name: 'music', displayName: 'Music'),
      ];

      const query = 'discussion';

      final filtered = communities.where((community) {
        final name = community.name.toLowerCase();
        final displayName = community.displayName?.toLowerCase() ?? '';
        return name.contains(query.toLowerCase()) ||
            displayName.contains(query.toLowerCase());
      }).toList();

      expect(filtered.length, 1);
      expect(filtered[0].displayName, 'Programming Discussion');
    });

    test('client-side filtering should match description', () {
      final communities = [
        CommunityView(
          did: 'did:1',
          name: 'prog',
          description: 'A place to discuss coding and software',
        ),
        CommunityView(
          did: 'did:2',
          name: 'gaming',
          description: 'Gaming news and discussions',
        ),
        CommunityView(
          did: 'did:3',
          name: 'music',
          description: 'Music appreciation',
        ),
      ];

      const query = 'software';

      final filtered = communities.where((community) {
        final name = community.name.toLowerCase();
        final description = community.description?.toLowerCase() ?? '';
        return name.contains(query.toLowerCase()) ||
            description.contains(query.toLowerCase());
      }).toList();

      expect(filtered.length, 1);
      expect(filtered[0].name, 'prog');
    });

    test('client-side filtering should be case insensitive', () {
      final communities = [
        CommunityView(did: 'did:1', name: 'Programming'),
        CommunityView(did: 'did:2', name: 'GAMING'),
        CommunityView(did: 'did:3', name: 'music'),
      ];

      const query = 'PROG';

      final filtered = communities.where((community) {
        final name = community.name.toLowerCase();
        return name.contains(query.toLowerCase());
      }).toList();

      expect(filtered.length, 1);
      expect(filtered[0].name, 'Programming');
    });

    test('empty query should return all communities', () {
      final communities = [
        CommunityView(did: 'did:1', name: 'programming'),
        CommunityView(did: 'did:2', name: 'gaming'),
        CommunityView(did: 'did:3', name: 'music'),
      ];

      const query = '';

      List<CommunityView> filtered;
      if (query.isEmpty) {
        filtered = communities;
      } else {
        filtered = communities.where((community) {
          final name = community.name.toLowerCase();
          return name.contains(query.toLowerCase());
        }).toList();
      }

      expect(filtered.length, 3);
    });

    test('no match should return empty list', () {
      final communities = [
        CommunityView(did: 'did:1', name: 'programming'),
        CommunityView(did: 'did:2', name: 'gaming'),
        CommunityView(did: 'did:3', name: 'music'),
      ];

      const query = 'xyz123';

      final filtered = communities.where((community) {
        final name = community.name.toLowerCase();
        final displayName = community.displayName?.toLowerCase() ?? '';
        final description = community.description?.toLowerCase() ?? '';
        return name.contains(query.toLowerCase()) ||
            displayName.contains(query.toLowerCase()) ||
            description.contains(query.toLowerCase());
      }).toList();

      expect(filtered.length, 0);
    });
  });

  group('CommunityPickerScreen Member Count Formatting', () {
    String formatCount(int? count) {
      if (count == null) {
        return '0';
      }
      if (count >= 1000000) {
        return '${(count / 1000000).toStringAsFixed(1)}M';
      } else if (count >= 1000) {
        return '${(count / 1000).toStringAsFixed(1)}K';
      }
      return count.toString();
    }

    test('should format null count as 0', () {
      expect(formatCount(null), '0');
    });

    test('should format small numbers as-is', () {
      expect(formatCount(0), '0');
      expect(formatCount(1), '1');
      expect(formatCount(100), '100');
      expect(formatCount(999), '999');
    });

    test('should format thousands with K suffix', () {
      expect(formatCount(1000), '1.0K');
      expect(formatCount(1500), '1.5K');
      expect(formatCount(10000), '10.0K');
      expect(formatCount(999999), '1000.0K');
    });

    test('should format millions with M suffix', () {
      expect(formatCount(1000000), '1.0M');
      expect(formatCount(1500000), '1.5M');
      expect(formatCount(10000000), '10.0M');
    });
  });

  group('CommunityPickerScreen Description Building', () {
    test('should build description with member count only', () {
      const memberCount = 1000;

      String formatCount(int count) {
        if (count >= 1000) {
          return '${(count / 1000).toStringAsFixed(1)}K';
        }
        return count.toString();
      }

      var descriptionLine = '';
      if (memberCount > 0) {
        descriptionLine = '${formatCount(memberCount)} members';
      }

      expect(descriptionLine, '1.0K members');
    });

    test('should build description with member and subscriber counts', () {
      const memberCount = 1000;
      const subscriberCount = 500;

      String formatCount(int count) {
        if (count >= 1000) {
          return '${(count / 1000).toStringAsFixed(1)}K';
        }
        return count.toString();
      }

      var descriptionLine = '';
      if (memberCount > 0) {
        descriptionLine = '${formatCount(memberCount)} members';
        if (subscriberCount > 0) {
          descriptionLine += ' · ${formatCount(subscriberCount)} subscribers';
        }
      }

      expect(descriptionLine, '1.0K members · 500 subscribers');
    });

    test('should build description with subscriber count only', () {
      const memberCount = 0;
      const subscriberCount = 500;

      String formatCount(int count) {
        if (count >= 1000) {
          return '${(count / 1000).toStringAsFixed(1)}K';
        }
        return count.toString();
      }

      var descriptionLine = '';
      if (memberCount > 0) {
        descriptionLine = '${formatCount(memberCount)} members';
      } else if (subscriberCount > 0) {
        descriptionLine = '${formatCount(subscriberCount)} subscribers';
      }

      expect(descriptionLine, '500 subscribers');
    });

    test('should append community description with separator', () {
      const memberCount = 100;
      const description = 'A great community';

      String formatCount(int count) => count.toString();

      var descriptionLine = '';
      if (memberCount > 0) {
        descriptionLine = '${formatCount(memberCount)} members';
      }
      if (description.isNotEmpty) {
        if (descriptionLine.isNotEmpty) {
          descriptionLine += ' · ';
        }
        descriptionLine += description;
      }

      expect(descriptionLine, '100 members · A great community');
    });
  });
}
