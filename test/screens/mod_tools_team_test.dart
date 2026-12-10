// The Team section of the Mod tools screen: which parts the viewer's role and
// community actions open, and what shows when its reads fail.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/pump_helpers.dart';

Finder get _inviteField => find.widgetWithText(TextField, 'Handle or DID');

/// A tall view, so every part of the section is built.
void _tallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(540, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// [signedInDid] with [viewer] over the owner.test + bob.test roster and
/// carol.test's pending moderator invitation, unless [roster] or
/// [invitations] answer those reads instead.
Future<ModToolsHarness> _pump(
  WidgetTester tester, {
  required String signedInDid,
  required CommunityViewerState viewer,
  ModToolsRosterRead? roster,
  ModToolsInvitationsRead? invitations,
}) async {
  _tallView(tester);
  final harness = await pumpModToolsScreen(
    tester,
    signedInDid: signedInDid,
    viewers: {signedInDid: viewer},
    profiles: modToolsTeamProfiles,
    roster: roster ?? (_) async => modToolsTeamRoster(),
    invitations: invitations ?? (_) async => [modToolsTeamInvitation()],
  );
  await pumpFrames(tester);
  await pumpFrames(tester);
  return harness;
}

const Set<CommunityAction> _ownerActions = {
  CommunityAction.grantRole,
  CommunityAction.removeRole,
  CommunityAction.transferOwnership,
};

void main() {
  group('B5 the Team section by role and actions', () {
    testWidgets('an owner with grant-role, remove-role and transfer-ownership '
        'sees the invite field, the pending invitation, and Remove and Offer '
        "ownership on the moderator's row only", (tester) async {
      await _pump(
        tester,
        signedInDid: modToolsTestOwnerDid,
        viewer: modToolsViewer(
          role: CommunityRole.owner,
          actions: _ownerActions,
        ),
      );

      expect(find.text('Team'), findsOneWidget);
      expect(_inviteField, findsOneWidget);
      expect(find.text('Pending invitations'), findsOneWidget);
      expect(
        modToolsInTeamRow('carol.test', 'Moderator', pending: true),
        findsOneWidget,
      );
      expect(
        modToolsInTeamRow(
          'carol.test',
          'Expires December 13, 2026',
          pending: true,
        ),
        findsOneWidget,
      );
      expect(modToolsInTeamRow('owner.test', 'Owner'), findsOneWidget);
      expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
      expect(modToolsInTeamRow('bob.test', 'Remove'), findsOneWidget);
      expect(modToolsInTeamRow('bob.test', 'Offer ownership'), findsOneWidget);
      expect(modToolsInTeamRow('owner.test', 'Remove'), findsNothing);
      expect(modToolsInTeamRow('owner.test', 'Offer ownership'), findsNothing);
    });

    testWidgets('a moderator with no team actions sees Resign and none of '
        'the invite field, Pending invitations, Remove or Offer ownership', (
      tester,
    ) async {
      await _pump(
        tester,
        signedInDid: modToolsTestBobDid,
        viewer: modToolsViewer(role: CommunityRole.moderator),
      );

      expect(find.text('Team'), findsOneWidget);
      // Control: the roster is listed.
      expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
      expect(find.text('Resign'), findsOneWidget);
      expect(_inviteField, findsNothing);
      expect(find.text('Pending invitations'), findsNothing);
      expect(find.text('Remove'), findsNothing);
      expect(find.text('Offer ownership'), findsNothing);
    });

    final cases =
        <
          ({
            String name,
            CommunityAction action,
            bool invite,
            bool remove,
            bool offer,
          })
        >[
          (
            name: 'grant-role only',
            action: CommunityAction.grantRole,
            invite: true,
            remove: false,
            offer: false,
          ),
          (
            name: 'remove-role only',
            action: CommunityAction.removeRole,
            invite: false,
            remove: true,
            offer: false,
          ),
          (
            name: 'transfer-ownership only',
            action: CommunityAction.transferOwnership,
            invite: false,
            remove: false,
            offer: true,
          ),
        ];

    for (final row in cases) {
      testWidgets('${row.name}: invite field and Pending invitations '
          '${row.invite ? 'shown' : 'absent'}, Remove '
          '${row.remove ? 'shown' : 'absent'}, Offer ownership '
          '${row.offer ? 'shown' : 'absent'}', (tester) async {
        await _pump(
          tester,
          signedInDid: modToolsTestModeratorDid,
          viewer: modToolsViewer(actions: {row.action}),
        );

        // Control: the roster is listed.
        expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
        expect(_inviteField, row.invite ? findsOneWidget : findsNothing);
        expect(
          find.text('Pending invitations'),
          row.invite ? findsOneWidget : findsNothing,
        );
        expect(
          modToolsInTeamRow('bob.test', 'Remove'),
          row.remove ? findsOneWidget : findsNothing,
        );
        expect(
          modToolsInTeamRow('bob.test', 'Offer ownership'),
          row.offer ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('a roster that cannot be read shows "The team could not '
        'load."', (tester) async {
      await _pump(
        tester,
        signedInDid: modToolsTestOwnerDid,
        viewer: modToolsViewer(
          role: CommunityRole.owner,
          actions: _ownerActions,
        ),
        roster: (_) async =>
            throw ApiException('Server error', statusCode: 500),
      );

      expect(find.text('The team could not load.'), findsOneWidget);
    });

    testWidgets('pending invitations that cannot be read show "Pending '
        'invitations could not load."', (tester) async {
      await _pump(
        tester,
        signedInDid: modToolsTestOwnerDid,
        viewer: modToolsViewer(
          role: CommunityRole.owner,
          actions: _ownerActions,
        ),
        invitations: (_) async =>
            throw ApiException('Server error', statusCode: 500),
      );

      expect(find.text('Pending invitations could not load.'), findsOneWidget);
      // Control: the roster still loads.
      expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
    });

    testWidgets('Retry after a failed roster read reads it again and lists '
        'the team', (tester) async {
      var rosterReads = 0;
      final harness = await _pump(
        tester,
        signedInDid: modToolsTestOwnerDid,
        viewer: modToolsViewer(
          role: CommunityRole.owner,
          actions: _ownerActions,
        ),
        roster: (_) async {
          if (rosterReads++ == 0) {
            throw ApiException('Server error', statusCode: 500);
          }
          return modToolsTeamRoster();
        },
      );
      expect(find.text('The team could not load.'), findsOneWidget);

      await tester.tap(
        find.ancestor(
          of: find.text('Retry'),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      );
      await pumpFrames(tester);

      expect(harness.moderatorsReads, hasLength(2));
      expect(find.text('The team could not load.'), findsNothing);
      expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
    });

    testWidgets('Retry after a failed pending invitations read reads them '
        'again and lists them', (tester) async {
      var invitationReads = 0;
      final harness = await _pump(
        tester,
        signedInDid: modToolsTestOwnerDid,
        viewer: modToolsViewer(
          role: CommunityRole.owner,
          actions: _ownerActions,
        ),
        invitations: (_) async {
          if (invitationReads++ == 0) {
            throw ApiException('Server error', statusCode: 500);
          }
          return [modToolsTeamInvitation()];
        },
      );
      expect(find.text('Pending invitations could not load.'), findsOneWidget);

      await tester.tap(
        find.ancestor(
          of: find.text('Retry'),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      );
      await pumpFrames(tester);

      expect(harness.invitationsReads, hasLength(2));
      expect(find.text('Pending invitations could not load.'), findsNothing);
      expect(
        modToolsInTeamRow('carol.test', 'Moderator', pending: true),
        findsOneWidget,
      );
    });

    testWidgets('a Forbidden pending invitations read reads the community '
        'again', (tester) async {
      final harness = await _pump(
        tester,
        signedInDid: modToolsTestOwnerDid,
        viewer: modToolsViewer(
          role: CommunityRole.owner,
          actions: _ownerActions,
        ),
        invitations: (_) async => throw ApiException(
          'forbidden',
          statusCode: 403,
          errorCode: 'Forbidden',
        ),
      );

      expect(find.text('Pending invitations could not load.'), findsOneWidget);
      expect(harness.communityReads, hasLength(2));
    });
  });

  group('B11 a community without an owner', () {
    testWidgets('a roster with no owner shows "This community has no owner. '
        'An instance admin must assign one."', (tester) async {
      await _pump(
        tester,
        signedInDid: modToolsTestBobDid,
        viewer: modToolsViewer(role: CommunityRole.moderator),
        roster: (_) async => modToolsTeamRoster(withOwner: false),
      );

      // Control: the roster is listed.
      expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
      expect(
        find.text(
          'This community has no owner. An instance admin must assign one.',
        ),
        findsOneWidget,
      );
    });
  });
}
