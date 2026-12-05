import 'dart:async';

import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/profile_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../../test_helpers/test_mocks.dart';
import 'create_post_test_harness.dart';

/// How the signed-in user's own profile is available when Post is tapped
enum _ProfileSource { cached, fetched, slowFetch, hungFetch, fetchFails }

const _signedInDid = 'did:plc:testuser';

/// Selects the community, types a title and taps Post, then pumps until
/// createPost has returned. Bounded pumps: the Post spinner keeps animating
/// under post detail, so pumpAndSettle would never return.
Future<void> _submitPost(
  WidgetTester tester, {
  required FakeAuthProvider auth,
  required MockCovesApiService api,
  required ProfileCache profileCache,
}) async {
  await pumpCreatePostWithPostDetailProviders(
    tester,
    auth: auth,
    api: api,
    profileCache: profileCache,
  );
  await selectCommunity(tester);
  await tester.enterText(
    find.widgetWithText(TextField, 'Title'),
    'Hello world',
  );
  await tester.pump();

  await tester.tap(find.widgetWithText(TextButton, 'Post'));
  await tester.pump();
  await tester.pump();
}

/// The author of the optimistic post shown in the opened post detail
AuthorView _openedPostAuthor(WidgetTester tester) {
  expect(find.byType(PostDetailScreen), findsOneWidget);
  return tester
      .widget<PostDetailScreen>(find.byType(PostDetailScreen))
      .post
      .post
      .author;
}

void main() {
  final rows =
      <
        ({
          String name,
          _ProfileSource source,
          bool openedBy1900ms,
          String? avatar,
          String? displayName,
        })
      >[
        (
          name: 'cached profile',
          source: _ProfileSource.cached,
          openedBy1900ms: true,
          avatar: 'https://cdn.example/avatar.jpg',
          displayName: 'Cached Name',
        ),
        (
          name: 'uncached profile is fetched',
          source: _ProfileSource.fetched,
          openedBy1900ms: true,
          avatar: 'https://cdn.example/fetched-avatar.jpg',
          displayName: 'Fetched Name',
        ),
        (
          name: 'profile fetch finishes 500ms after createPost',
          source: _ProfileSource.slowFetch,
          openedBy1900ms: true,
          avatar: 'https://cdn.example/slow-avatar.jpg',
          displayName: 'Slow Name',
        ),
        (
          name: 'profile fetch never finishes, so the post opens after 2s',
          source: _ProfileSource.hungFetch,
          openedBy1900ms: false,
          avatar: null,
          displayName: null,
        ),
        (
          name: 'profile fetch fails',
          source: _ProfileSource.fetchFails,
          openedBy1900ms: true,
          avatar: null,
          displayName: null,
        ),
      ];

  for (final row in rows) {
    testWidgets('the optimistic post opened after submit carries the '
        "signed-in user's avatar and display name: ${row.name}", (
      tester,
    ) async {
      final auth = FakeAuthProvider();
      final api = MockCovesApiService();
      stubOneCommunity(api);
      stubCreatePostSucceeds(api);
      final profileCache = ProfileCache(auth);
      addTearDown(profileCache.dispose);

      switch (row.source) {
        case _ProfileSource.cached:
          profileCache.put(
            UserProfile(
              did: _signedInDid,
              handle: 'testuser.coves.social',
              displayName: 'Cached Name',
              avatar: 'https://cdn.example/avatar.jpg',
            ),
          );
          when(api.getProfile(actor: anyNamed('actor')))
              .thenAnswer((_) async => throw ApiException('not expected'));
        case _ProfileSource.fetched:
          when(api.getProfile(actor: _signedInDid)).thenAnswer(
            (_) async => UserProfile(
              did: _signedInDid,
              handle: 'testuser.coves.social',
              displayName: 'Fetched Name',
              avatar: 'https://cdn.example/fetched-avatar.jpg',
            ),
          );
        case _ProfileSource.slowFetch:
          // createPost answers at once; the profile arrives 500ms later
          when(api.getProfile(actor: _signedInDid)).thenAnswer(
            (_) => Future.delayed(
              const Duration(milliseconds: 500),
              () => UserProfile(
                did: _signedInDid,
                handle: 'testuser.coves.social',
                displayName: 'Slow Name',
                avatar: 'https://cdn.example/slow-avatar.jpg',
              ),
            ),
          );
        case _ProfileSource.hungFetch:
          when(api.getProfile(actor: anyNamed('actor')))
              .thenAnswer((_) => Completer<UserProfile>().future);
        case _ProfileSource.fetchFails:
          when(
            api.getProfile(actor: anyNamed('actor')),
          ).thenAnswer((_) async => throw ApiException('profile unavailable'));
      }

      await _submitPost(
        tester,
        auth: auth,
        api: api,
        profileCache: profileCache,
      );

      await tester.pump(const Duration(milliseconds: 1900));
      await tester.pump();
      expect(
        find.byType(PostDetailScreen),
        row.openedBy1900ms ? findsOneWidget : findsNothing,
      );

      // Past the 2s profile wait
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump();

      final author = _openedPostAuthor(tester);
      expect(author.did, 'did:plc:testuser');
      expect(author.handle, 'testuser.coves.social');
      expect(author.avatar, row.avatar);
      expect(author.displayName, row.displayName);
      if (row.source == _ProfileSource.cached) {
        verifyNever(api.getProfile(actor: anyNamed('actor')));
      }
    });
  }

  testWidgets('an account switch during the profile wait leaves the '
      'optimistic post attributed to the submitting account', (tester) async {
    final auth = FakeAuthProvider();
    final api = MockCovesApiService();
    stubOneCommunity(api);
    stubCreatePostSucceeds(api);
    final profileCache = ProfileCache(auth);
    addTearDown(profileCache.dispose);
    // Still pending when createPost returns
    when(api.getProfile(actor: anyNamed('actor')))
        .thenAnswer((_) => Completer<UserProfile>().future);

    await _submitPost(tester, auth: auth, api: api, profileCache: profileCache);
    expect(find.byType(PostDetailScreen), findsNothing);

    auth.setAuthenticated(
      value: true,
      did: 'did:plc:otheruser',
      handle: 'other.test',
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();

    final author = _openedPostAuthor(tester);
    expect(author.did, 'did:plc:testuser');
    expect(author.handle, 'testuser.coves.social');
  });
}
