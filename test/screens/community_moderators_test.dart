// The About tab of a hosted community lists its owner and moderators, owner
// first, each opening its profile; a bridged community says where it is
// moderated instead and never asks for a roster.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const String _ownerDid = 'did:plc:alice';
const String _moderatorDid = 'did:plc:moderator';

void main() {
  late MockCovesApiService api;

  setUp(() {
    api = MockCovesApiService();
    when(
      api.getCommunityFeed(
        community: anyNamed('community'),
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => TimelineResponse(feed: const []));
  });

  void useTallView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> openAboutTab(WidgetTester tester) async {
    await tester.tap(find.text('About'));
    await pumpFrames(tester);
  }

  testWidgets('the About tab lists the owner then the moderator with their '
      'roles, and each row opens its profile', (tester) async {
    useTallView(tester);
    when(api.getCommunity(community: anyNamed('community')))
        .thenAnswer((_) async => buildFeedTestCommunity());
    when(api.getModerators(community: communityFeedTestDid)).thenAnswer(
      (_) async => CommunityRoster(
        owner: CommunityRoleView(
          subject: _ownerDid,
          role: CommunityRole.owner,
          createdAt: DateTime.utc(2026, 1, 1, 12),
        ),
        moderators: [
          CommunityRoleView(
            subject: _moderatorDid,
            role: CommunityRole.moderator,
            createdAt: DateTime.utc(2026, 2, 1, 12),
          ),
        ],
      ),
    );
    when(api.getProfile(actor: _ownerDid)).thenAnswer(
      (_) async => UserProfile(
        did: _ownerDid,
        handle: 'alice.test',
        displayName: 'Alice',
      ),
    );
    when(api.getProfile(actor: _moderatorDid))
        .thenThrow(ApiException('Server error', statusCode: 500));

    final router = await pumpCommunityFeedScreen(
      tester,
      api,
      withProfileRoute: true,
    );
    await pumpFrames(tester);
    await openAboutTab(tester);

    expect(find.text('Moderators'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Owner'), findsOneWidget);
    expect(find.text(_moderatorDid), findsOneWidget);
    expect(find.text('Moderator'), findsOneWidget);
    expect(
      tester.getCenter(find.text('Alice')).dy,
      lessThan(tester.getCenter(find.text(_moderatorDid)).dy),
      reason: 'the owner is listed first',
    );
    expect(
      tester.getCenter(find.text('Owner')).dy,
      lessThan(tester.getCenter(find.text('Moderator')).dy),
    );

    await tester.ensureVisible(find.text('Alice'));
    await tester.tap(find.text('Alice'));
    await pumpFrames(tester);
    expect(find.text(profileRoutePageText('alice.test')), findsOneWidget);

    router!.pop();
    await pumpFrames(tester);

    await tester.ensureVisible(find.text(_moderatorDid));
    await tester.tap(find.text(_moderatorDid));
    await pumpFrames(tester);
    expect(find.text(profileRoutePageText(_moderatorDid)), findsOneWidget);
  });

  testWidgets('a bridged community says where it is moderated and never '
      'reads a roster', (tester) async {
    useTallView(tester);
    when(api.getCommunity(community: anyNamed('community'))).thenAnswer(
      (_) async => CommunityView(
        did: communityFeedTestDid,
        name: communityFeedTestHandle,
        displayName: 'Test Cove',
        originUrl: 'https://lemmy.world/c/rust',
      ),
    );

    await pumpCommunityFeedScreen(tester, api);
    await pumpFrames(tester);
    await openAboutTab(tester);

    expect(find.text('Moderated on lemmy.world'), findsOneWidget);
    expect(find.text('Moderators'), findsNothing);
    verifyNever(api.getModerators(community: anyNamed('community')));
  });
}
