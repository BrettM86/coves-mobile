// The Mod tools screen across an account switch: the previous account's
// sections and open dialog go at once, and the new account sees only what
// its own community read allows.

import 'dart:async';

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/mod_tools_report_fixtures.dart';
import '../test_helpers/pump_helpers.dart';

const String _accountB = 'did:plc:moderator-b';
const String _alice = 'did:plc:alice';
const String _dave = 'did:plc:dave';

const CommunityMutationResult _unbanned = CommunityMutationResult(
  uri: 'at://did:plc:community1/social.coves.community.ban/alice',
  version: 5,
  alreadyApplied: false,
);

final Map<String, UserProfile> _profiles = {
  _alice: UserProfile(did: _alice, handle: 'alice.test'),
  _dave: UserProfile(did: _dave, handle: 'dave.test'),
};

final CommunityViewerState _viewerA = modToolsViewer(
  role: CommunityRole.moderator,
  actions: {CommunityAction.banAccount, CommunityAction.unbanAccount},
);

/// Loaded as account A, whose bans list holds alice's in-force ban; account
/// B's community read answers from [bRead] and its bans list holds dave's
/// in-force ban.
Future<ModToolsHarness> _pumpAsA(
  WidgetTester tester, {
  required Completer<CommunityView> bRead,
}) async {
  final harness = await pumpModToolsScreen(
    tester,
    communityRead: (account) => account == _accountB
        ? bRead.future
        : Future.value(buildModToolsTestCommunity(_viewerA)),
    listBans: (account, _) async => CommunityBansPage(
      bans: [
        CommunityBan(
          subject: account == _accountB ? _dave : _alice,
          uri: 'at://did:plc:community1/social.coves.community.ban/1',
          active: true,
        ),
      ],
    ),
    profiles: _profiles,
  );
  await pumpFrames(tester);
  // Control: A sees its own sections.
  expect(find.text('Banned accounts'), findsOneWidget);
  expect(find.text('@alice.test'), findsOneWidget);
  return harness;
}

void main() {
  setUp(() => provideDummy<CommunityMutationResult>(_unbanned));

  group('B10 switching accounts on the Mod tools screen', () {
    testWidgets("hides A's sections while B's community read is pending", (
      tester,
    ) async {
      final bRead = Completer<CommunityView>();
      final harness = await _pumpAsA(tester, bRead: bRead);

      harness.auth.setSignedInDid(_accountB);
      await pumpFrames(tester);

      expect(find.text('Banned accounts'), findsNothing);
      expect(find.widgetWithText(TextField, 'Ban an account'), findsNothing);
      expect(find.text('Unban'), findsNothing);
      expect(find.text('@alice.test'), findsNothing);
    });

    testWidgets('B with no role and no action sees Not found', (tester) async {
      final bRead = Completer<CommunityView>();
      final harness = await _pumpAsA(tester, bRead: bRead);

      harness.auth.setSignedInDid(_accountB);
      await pumpFrames(tester);
      bRead.complete(buildModToolsTestCommunity(modToolsViewer()));
      await pumpFrames(tester);

      expect(find.text('Not found'), findsOneWidget);
      expect(find.text('Banned accounts'), findsNothing);
      expect(find.text('@alice.test'), findsNothing);
    });

    testWidgets('B with unban-account only sees its own list with Unban and '
        'no Ban an account', (tester) async {
      final bRead = Completer<CommunityView>();
      final harness = await _pumpAsA(tester, bRead: bRead);

      harness.auth.setSignedInDid(_accountB);
      await pumpFrames(tester);
      bRead.complete(
        buildModToolsTestCommunity(
          modToolsViewer(actions: {CommunityAction.unbanAccount}),
        ),
      );
      await pumpFrames(tester);
      await pumpFrames(tester);

      expect(find.text('@dave.test'), findsOneWidget);
      expect(modToolsInBanRow('@dave.test', 'Unban'), findsOneWidget);
      expect(find.text('@alice.test'), findsNothing);
      expect(find.widgetWithText(TextField, 'Ban an account'), findsNothing);
    });

    testWidgets("A's open Unban dialog closes on the switch and nothing is "
        'unbanned', (tester) async {
      final bRead = Completer<CommunityView>();
      final harness = await _pumpAsA(tester, bRead: bRead);
      when(
        harness.api.unbanAccount(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer((_) async => _unbanned);

      await tester.tap(modToolsInBanRow('@alice.test', 'Unban'));
      await pumpFrames(tester);
      expect(find.text('Unban @alice.test?'), findsOneWidget);

      harness.auth.setSignedInDid(_accountB);
      await pumpFrames(tester);

      expect(find.text('Unban @alice.test?'), findsNothing);
      verifyNever(
        harness.api.unbanAccount(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      );
    });

    testWidgets("hides A's Team roster and pending invitation while B's "
        'community read is pending', (tester) async {
      // A tall view, so every part of the Team section is built.
      tester.view.physicalSize = const Size(540, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bRead = Completer<CommunityView>();
      final harness = await pumpModToolsScreen(
        tester,
        signedInDid: modToolsTestOwnerDid,
        communityRead: (account) => account == _accountB
            ? bRead.future
            : Future.value(
                buildModToolsTestCommunity(
                  modToolsViewer(
                    role: CommunityRole.owner,
                    actions: {
                      CommunityAction.grantRole,
                      CommunityAction.removeRole,
                      CommunityAction.transferOwnership,
                    },
                  ),
                ),
              ),
        profiles: modToolsTeamProfiles,
        roster: (_) async => modToolsTeamRoster(),
        invitations: (_) async => [modToolsTeamInvitation()],
      );
      await pumpFrames(tester);
      await pumpFrames(tester);
      // Control: A sees its roster row and pending invitation.
      expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
      expect(
        modToolsInTeamRow('carol.test', 'Moderator', pending: true),
        findsOneWidget,
      );

      harness.auth.setSignedInDid(_accountB);
      await pumpFrames(tester);

      expect(find.text('Team'), findsNothing);
      expect(find.text('bob.test'), findsNothing);
      expect(find.text('carol.test'), findsNothing);
      expect(find.text('Pending invitations'), findsNothing);
    });

    testWidgets("11-B9 hides A's report entries while B's community read is "
        "pending, then reads B's reports and shows B's entry", (tester) async {
      // A tall view, so the Reports section is built.
      tester.view.physicalSize = const Size(540, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bRead = Completer<CommunityView>();
      final moderator = modToolsViewer(role: CommunityRole.moderator);
      final harness = await pumpModToolsScreen(
        tester,
        communityRead: (account) => account == _accountB
            ? bRead.future
            : Future.value(buildModToolsTestCommunity(moderator)),
        reports: (account, _) async => CommunityReportsPage(
          reports: [
            if (account == _accountB)
              reportUnknownReasonEntry()
            else
              reportPostEntry(),
          ],
        ),
      );
      await pumpFrames(tester);
      await pumpFrames(tester);
      // Control: A sees its own report entry.
      expect(modToolsReportEntry(reportPostTitle), findsOneWidget);

      harness.auth.setSignedInDid(_accountB);
      await pumpFrames(tester);

      expect(find.text(reportPostTitle), findsNothing);
      expect(find.text(reportUnknownReasonPostTitle), findsNothing);

      bRead.complete(buildModToolsTestCommunity(moderator));
      await pumpFrames(tester);
      await pumpFrames(tester);

      expect(
        [
          for (final call in harness.listReportsCalls)
            (call.account, call.community, call.cursor),
        ],
        [
          (modToolsTestModeratorDid, modToolsTestCommunityDid, null),
          (_accountB, modToolsTestCommunityDid, null),
        ],
      );
      expect(modToolsReportEntry(reportUnknownReasonPostTitle), findsOneWidget);
      expect(find.text(reportPostTitle), findsNothing);
    });

    testWidgets("A's open Remove sheet closes on the switch and nothing is "
        'removed', (tester) async {
      // A tall view, so every part of the Team section is built.
      tester.view.physicalSize = const Size(540, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bRead = Completer<CommunityView>();
      final harness = await pumpModToolsScreen(
        tester,
        signedInDid: modToolsTestOwnerDid,
        communityRead: (account) => account == _accountB
            ? bRead.future
            : Future.value(
                buildModToolsTestCommunity(
                  modToolsViewer(
                    role: CommunityRole.owner,
                    actions: {CommunityAction.removeRole},
                  ),
                ),
              ),
        profiles: modToolsTeamProfiles,
        roster: (_) async => modToolsTeamRoster(),
        invitations: (_) async => [],
      );
      await pumpFrames(tester);
      await pumpFrames(tester);
      await tester.tap(modToolsInTeamRow('bob.test', 'Remove'));
      await pumpFrames(tester);
      // Control: A's Remove sheet is open.
      expect(find.text('Remove bob.test as a moderator?'), findsOneWidget);

      harness.auth.setSignedInDid(_accountB);
      await pumpFrames(tester);

      expect(find.text('Remove bob.test as a moderator?'), findsNothing);
      verifyNever(
        harness.api.removeModerator(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      );
    });
  });
}
