// Resigning from the Team section of the Mod tools screen: the owner is told
// to transfer ownership first, and a moderator who resigns lands back on the
// community screen without the role.

import 'dart:async';

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/community/mod_tools_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const RosterMutationResult _resigned = RosterMutationResult(
  community: modToolsTestCommunityDid,
  subject: modToolsTestBobDid,
  version: 8,
);

void _mockPlatform(WidgetTester tester) {
  tester.view.physicalSize = const Size(540, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (_) async => null,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

void _verifyNoResignation(MockCovesApiService api) => verifyNever(
  api.resignModerator(
    community: anyNamed('community'),
    expectedVersion: anyNamed('expectedVersion'),
    idempotencyKey: anyNamed('idempotencyKey'),
  ),
);

/// Taps Resign, checks the sheet is open and nothing is sent, then taps the
/// sheet's "Resign" (the last one: the sheet is built above the page).
Future<void> _resignAndConfirm(
  WidgetTester tester,
  MockCovesApiService api,
) async {
  expect(find.text('Resign'), findsOneWidget);
  await tester.tap(find.text('Resign'));
  await pumpFrames(tester);

  expect(find.text('Resign as a moderator?'), findsOneWidget);
  _verifyNoResignation(api);

  await tester.tap(find.text('Resign').last);
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

/// bob.test, a moderator of the community, signed in on a mocked API whose
/// reads follow whether he has resigned yet.
class _ModeratorCommunity {
  _ModeratorCommunity() {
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
    when(api.getCommunity(community: anyNamed('community')))
        .thenAnswer((invocation) {
          communityReads.add(invocation.namedArguments[#community] as String);
          final held = heldRead;
          if (held != null) {
            heldRead = null;
            return held.future;
          }
          return Future.value(
            CommunityView(
              did: communityFeedTestDid,
              name: communityFeedTestHandle,
              displayName: 'Test Cove',
              viewer: resigned
                  ? CommunityViewerState()
                  : CommunityViewerState(role: CommunityRole.moderator),
            ),
          );
        });
    when(api.getModerators(community: anyNamed('community'))).thenAnswer((_) {
      final held = heldRoster;
      if (held != null) {
        heldRoster = null;
        return held.future;
      }
      return Future.value(roster(withBob: !resigned));
    });
    when(api.getProfile(actor: anyNamed('actor')))
        .thenAnswer((invocation) async {
          final actor = invocation.namedArguments[#actor] as String;
          final profile = modToolsTeamProfiles[actor];
          return profile ?? UserProfile(did: actor);
        });
    when(api.listInvitations(community: anyNamed('community')))
        .thenAnswer((_) async => []);
    when(
      api.listBans(
        community: anyNamed('community'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => const CommunityBansPage(bans: []));
    when(
      api.getCommunityState(
        communityFeedTestDid,
        community: communityFeedTestDid,
      ),
    ).thenAnswer(
      (_) async => const CommunityModerationState(
        community: communityFeedTestDid,
        subject: communityFeedTestDid,
        kind: CommunityModerationKind.roster,
        version: 7,
        roster: CommunityRosterState(
          owner: modToolsTestOwnerDid,
          moderators: [modToolsTestBobDid],
        ),
      ),
    );
    when(
      api.resignModerator(
        community: anyNamed('community'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) async {
      resigned = true;
      return const RosterMutationResult(
        community: communityFeedTestDid,
        subject: modToolsTestBobDid,
        version: 8,
      );
    });
  }

  final MockCovesApiService api = MockCovesApiService();
  bool resigned = false;
  final List<String> communityReads = [];

  /// When set, the next community read waits on it instead of answering.
  Completer<CommunityView>? heldRead;

  /// When set, the next roster read waits on it instead of answering.
  Completer<CommunityRoster>? heldRoster;

  /// The owner, then bob.test when [withBob].
  CommunityRoster roster({required bool withBob}) {
    final since = DateTime.utc(2026, 11, 1, 12);
    return CommunityRoster(
      owner: CommunityRoleView(
        subject: modToolsTestOwnerDid,
        role: CommunityRole.owner,
        createdAt: since,
      ),
      moderators: [
        if (withBob)
          CommunityRoleView(
            subject: modToolsTestBobDid,
            role: CommunityRole.moderator,
            createdAt: since,
          ),
      ],
    );
  }

  CommunityView get moderatorView => CommunityView(
    did: communityFeedTestDid,
    name: communityFeedTestHandle,
    displayName: 'Test Cove',
    viewer: CommunityViewerState(role: CommunityRole.moderator),
  );
}

void main() {
  setUp(() => provideDummy<RosterMutationResult>(_resigned));

  group('B10 resigning', () {
    testWidgets('the owner taps Resign: the sheet opens and nothing is sent '
        'until confirmed; an OwnerMustTransfer refusal shows "You are the '
        'owner. Transfer ownership before you resign." and reads the roster '
        'again', (tester) async {
      _mockPlatform(tester);
      var rosterReads = 0;
      final harness = await pumpModToolsScreen(
        tester,
        signedInDid: modToolsTestOwnerDid,
        viewers: {
          modToolsTestOwnerDid: modToolsViewer(
            role: CommunityRole.owner,
            actions: {
              CommunityAction.grantRole,
              CommunityAction.removeRole,
              CommunityAction.transferOwnership,
            },
          ),
        },
        profiles: modToolsTeamProfiles,
        // The read after the refusal no longer lists bob.
        roster: (_) async => modToolsTeamRoster(withBob: rosterReads++ == 0),
        invitations: (_) async => [],
        rosterState: () async => modToolsRosterState(7),
      );
      when(
        harness.api.resignModerator(
          community: anyNamed('community'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer(
        (_) async => throw ApiException(
          'refused',
          statusCode: 400,
          errorCode: 'OwnerMustTransfer',
        ),
      );
      await pumpFrames(tester);
      await pumpFrames(tester);
      expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);

      await _resignAndConfirm(tester, harness.api);

      expect(
        find.text('You are the owner. Transfer ownership before you resign.'),
        findsOneWidget,
      );
      expect(harness.moderatorsReads, hasLength(2));
      expect(modToolsInTeamRow('bob.test', 'Moderator'), findsNothing);
      await _finish(tester);
    });

    testWidgets('a moderator who resigns lands on the community screen, '
        'which reads the community again and shows no Moderator badge, no '
        'Mod tools and no bob.test in the About roster', (tester) async {
      _mockPlatform(tester);
      final community = _ModeratorCommunity();
      final api = community.api;

      await pumpCommunityFeedScreen(
        tester,
        api,
        auth: FakeAuthProvider(signedInDid: modToolsTestBobDid),
        productionLocation: '/community/$communityFeedTestDid',
      );
      await pumpFrames(tester);
      await tester.tap(find.text('About'));
      await pumpFrames(tester);
      // Control: the About roster lists bob.test, and the moderator's
      // community screen offers Mod tools.
      expect(find.textContaining('bob.test'), findsOneWidget);
      expect(find.text('Mod tools'), findsOneWidget);
      await tester.tap(find.text('Mod tools'));
      await pumpFrames(tester);
      await pumpFrames(tester);
      expect(find.byType(ModToolsScreen), findsOneWidget);
      final readsBeforeResign = community.communityReads.length;

      await _resignAndConfirm(tester, api);
      await pumpFrames(tester);

      expect(find.byType(ModToolsScreen), findsNothing);
      expect(find.byType(CommunityFeedScreen), findsOneWidget);
      expect(
        community.communityReads.skip(readsBeforeResign),
        contains(communityFeedTestDid),
      );
      expect(find.textContaining('owner.test'), findsOneWidget);
      expect(find.textContaining('bob.test'), findsNothing);
      expect(find.text('Moderator'), findsNothing);
      expect(find.text('Mod tools'), findsNothing);
      await _finish(tester);
    });

    testWidgets('a resignation landing while a community read is in flight '
        'still re-reads the community on return', (tester) async {
      _mockPlatform(tester);
      final community = _ModeratorCommunity();
      final api = community.api;

      await pumpCommunityFeedScreen(
        tester,
        api,
        auth: FakeAuthProvider(signedInDid: modToolsTestBobDid),
        productionLocation: '/community/$communityFeedTestDid',
      );
      await pumpFrames(tester);
      await tester.tap(find.text('Mod tools'));
      await pumpFrames(tester);
      await pumpFrames(tester);
      expect(find.byType(ModToolsScreen), findsOneWidget);

      // A refresh of the covered community screen, sent before the
      // resignation, is still in flight when Mod tools returns.
      final refreshRead = community.heldRead = Completer<CommunityView>();
      unawaited(
        tester
            .widget<RefreshIndicator>(
              find.byType(RefreshIndicator, skipOffstage: false),
            )
            .onRefresh(),
      );
      await pumpFrames(tester);
      expect(community.heldRead, isNull, reason: 'the refresh read was sent');

      await _resignAndConfirm(tester, api);
      await pumpFrames(tester);
      expect(find.byType(CommunityFeedScreen), findsOneWidget);

      refreshRead.complete(community.moderatorView);
      await pumpFrames(tester);
      await pumpFrames(tester);

      expect(find.text('Moderator'), findsNothing);
      expect(find.text('Mod tools'), findsNothing);
      await _finish(tester);
    });

    testWidgets('a roster read sent before Mod tools that answers after '
        'the read sent on return does not restore bob.test to the About '
        'roster', (tester) async {
      _mockPlatform(tester);
      final community = _ModeratorCommunity();
      final api = community.api;
      // The community screen's first roster read is still in flight when
      // Mod tools returns.
      final firstRosterRead = community.heldRoster =
          Completer<CommunityRoster>();

      await pumpCommunityFeedScreen(
        tester,
        api,
        auth: FakeAuthProvider(signedInDid: modToolsTestBobDid),
        productionLocation: '/community/$communityFeedTestDid',
      );
      await pumpFrames(tester);
      expect(community.heldRoster, isNull, reason: 'the roster read was sent');
      await tester.tap(find.text('Mod tools'));
      await pumpFrames(tester);
      await pumpFrames(tester);
      expect(find.byType(ModToolsScreen), findsOneWidget);

      await _resignAndConfirm(tester, api);
      await pumpFrames(tester);
      expect(find.byType(CommunityFeedScreen), findsOneWidget);
      await tester.tap(find.text('About'));
      await pumpFrames(tester);
      // Control: the read sent on return lists no bob.test.
      expect(find.textContaining('owner.test'), findsOneWidget);
      expect(find.textContaining('bob.test'), findsNothing);

      firstRosterRead.complete(community.roster(withBob: true));
      await pumpFrames(tester);
      await pumpFrames(tester);

      expect(find.textContaining('owner.test'), findsOneWidget);
      expect(find.textContaining('bob.test'), findsNothing);
      await _finish(tester);
    });

    testWidgets('a moderator who resigns from a deep-linked Mod tools, with '
        'no page below, lands on the community screen', (tester) async {
      _mockPlatform(tester);
      final community = _ModeratorCommunity();
      final api = community.api;

      await pumpCommunityFeedScreen(
        tester,
        api,
        auth: FakeAuthProvider(signedInDid: modToolsTestBobDid),
        productionLocation: '/community/$communityFeedTestDid/mod-tools',
      );
      await pumpFrames(tester);
      await pumpFrames(tester);
      expect(find.byType(ModToolsScreen), findsOneWidget);
      expect(
        find.byType(CommunityFeedScreen, skipOffstage: false),
        findsNothing,
      );

      await _resignAndConfirm(tester, api);
      await pumpFrames(tester);

      expect(find.byType(ModToolsScreen), findsNothing);
      expect(find.byType(CommunityFeedScreen), findsOneWidget);
      expect(find.text('Moderator'), findsNothing);
      await _finish(tester);
    });
  });
}
