// The "Mod tools" entry on the community screen: shown to a viewer with a
// role or a community moderation action, and opening the Mod tools screen
// of that community through the app's router.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/screens/community/mod_tools_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const String _viewer = 'did:plc:viewer-a';

CommunityView _community(CommunityViewerState viewer) => CommunityView(
  did: communityFeedTestDid,
  name: communityFeedTestHandle,
  displayName: 'Test Cove',
  viewer: viewer,
);

void main() {
  late MockCovesApiService api;
  late List<String> communityReads;

  setUp(() {
    api = MockCovesApiService();
    communityReads = [];
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    when(
      api.getCommunityFeed(
        community: anyNamed('community'),
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => TimelineResponse(feed: const []));
    when(api.getModerators(community: anyNamed('community')))
        .thenThrow(ApiException('Server error', statusCode: 500));
  });

  void stubViewer(CommunityViewerState viewer) {
    when(api.getCommunity(community: anyNamed('community')))
        .thenAnswer((invocation) async {
          communityReads.add(invocation.namedArguments[#community] as String);
          return _community(viewer);
        });
  }

  group('B5 Mod tools entry', () {
    for (final (name, viewer, signedIn, shown) in [
      (
        'a moderator with no actions',
        CommunityViewerState(role: CommunityRole.moderator),
        true,
        true,
      ),
      (
        'a viewer with no role and the grant-role action',
        CommunityViewerState(communityModeration: {CommunityAction.grantRole}),
        true,
        true,
      ),
      (
        'a viewer with no role and no action',
        CommunityViewerState(subscribed: true),
        true,
        false,
      ),
      (
        'a signed-out reader served the moderator fixture',
        CommunityViewerState(role: CommunityRole.moderator),
        false,
        false,
      ),
    ]) {
      testWidgets('$name ${shown ? 'sees' : 'does not see'} Mod tools', (
        tester,
      ) async {
        stubViewer(viewer);
        await pumpCommunityFeedScreen(
          tester,
          api,
          auth: signedIn
              ? FakeAuthProvider(signedInDid: _viewer)
              : FakeAuthProvider(),
        );
        await pumpFrames(tester);

        expect(find.text('Mod tools'), shown ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('tapping Mod tools opens the Mod tools screen of that '
        'community', (tester) async {
      stubViewer(CommunityViewerState(role: CommunityRole.moderator));
      await pumpCommunityFeedScreen(
        tester,
        api,
        auth: FakeAuthProvider(signedInDid: _viewer),
        productionLocation: '/community/$communityFeedTestDid',
      );
      await pumpFrames(tester);
      final readsBeforeTap = communityReads.length;

      expect(find.text('Mod tools'), findsOneWidget);
      await tester.tap(find.text('Mod tools'));
      await pumpFrames(tester);

      final screen = tester.widget<ModToolsScreen>(find.byType(ModToolsScreen));
      expect(screen.identifier, communityFeedTestDid);
      expect(find.widgetWithText(AppBar, 'Mod tools'), findsOneWidget);
      expect(
        communityReads.skip(readsBeforeTap),
        contains(communityFeedTestDid),
      );
    });
  });
}
