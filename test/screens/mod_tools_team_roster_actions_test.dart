// Offering ownership to and removing a moderator from the Team section of
// the Mod tools screen, through their confirmation sheets.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

final CommunityInvitationResult _bobOffered = CommunityInvitationResult(
  invitation: modToolsTeamInvitation(
    id: 'inv-2',
    subject: modToolsTestBobDid,
    role: CommunityRole.owner,
  ),
  version: 8,
);

const RosterMutationResult _bobRemoved = RosterMutationResult(
  community: modToolsTestCommunityDid,
  subject: modToolsTestBobDid,
  version: 8,
);

const String _offerTitle = 'Offer ownership to bob.test?';
const String _removeTitle = 'Remove bob.test as a moderator?';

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

/// The owner with every team action ([communityRead] answers the community
/// reads instead when given), over no pending invitations ([invitations]
/// answers instead when given) and the owner.test + bob.test roster
/// ([roster] answers instead when given), its roster state at version 7
/// ([rosterState] when given). Offering answers bob's offer and removing
/// answers [remove] (success by default).
Future<ModToolsHarness> _pump(
  WidgetTester tester, {
  ModToolsCommunityRead? communityRead,
  ModToolsRosterRead? roster,
  ModToolsInvitationsRead? invitations,
  ModToolsRosterStateRead? rosterState,
  Future<RosterMutationResult> Function()? remove,
}) async {
  _mockPlatform(tester);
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
    communityRead: communityRead,
    profiles: modToolsTeamProfiles,
    roster: roster ?? (_) async => modToolsTeamRoster(),
    invitations: invitations ?? (_) async => [],
    rosterState: rosterState ?? () async => modToolsRosterState(7),
  );
  when(
    harness.api.offerOwnership(
      community: anyNamed('community'),
      subject: anyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) async => _bobOffered);
  when(
    harness.api.removeModerator(
      community: anyNamed('community'),
      subject: anyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) => remove == null ? Future.value(_bobRemoved) : remove());
  await pumpFrames(tester);
  await pumpFrames(tester);
  // Control: bob's row is listed.
  expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
  return harness;
}

/// Each offerOwnership call: community, subject.
List<(Object?, Object?)> _offers(MockCovesApiService api) {
  final captured = verify(
    api.offerOwnership(
      community: captureAnyNamed('community'),
      subject: captureAnyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).captured;
  return [
    for (var i = 0; i + 1 < captured.length; i += 2)
      (captured[i], captured[i + 1]),
  ];
}

void _verifyNoOffer(MockCovesApiService api) => verifyNever(
  api.offerOwnership(
    community: anyNamed('community'),
    subject: anyNamed('subject'),
    expectedVersion: anyNamed('expectedVersion'),
    idempotencyKey: anyNamed('idempotencyKey'),
  ),
);

/// Each removeModerator call: community, subject, expected version, key.
List<(Object?, Object?, Object?, Object?)> _removals(MockCovesApiService api) {
  final captured = verify(
    api.removeModerator(
      community: captureAnyNamed('community'),
      subject: captureAnyNamed('subject'),
      expectedVersion: captureAnyNamed('expectedVersion'),
      idempotencyKey: captureAnyNamed('idempotencyKey'),
    ),
  ).captured;
  return [
    for (var i = 0; i + 3 < captured.length; i += 4)
      (captured[i], captured[i + 1], captured[i + 2], captured[i + 3]),
  ];
}

void _verifyNoRemoval(MockCovesApiService api) => verifyNever(
  api.removeModerator(
    community: anyNamed('community'),
    subject: anyNamed('subject'),
    expectedVersion: anyNamed('expectedVersion'),
    idempotencyKey: anyNamed('idempotencyKey'),
  ),
);

Future<void> _openSheet(WidgetTester tester, String button) async {
  await tester.tap(modToolsInTeamRow('bob.test', button));
  await pumpFrames(tester);
}

/// Taps the sheet's confirm button [label]; the sheet is built above the
/// page, so its button is the last one.
Future<void> _confirm(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  await pumpFrames(tester);
  await pumpFrames(tester);
}

Future<void> _openRemoveAndConfirm(WidgetTester tester) async {
  await _openSheet(tester, 'Remove');
  expect(find.text(_removeTitle), findsOneWidget);
  await _confirm(tester, 'Remove');
}

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() {
    provideDummy<CommunityInvitationResult>(_bobOffered);
    provideDummy<RosterMutationResult>(_bobRemoved);
  });

  group('B7 offering ownership to a moderator', () {
    testWidgets("Offer ownership on bob's row opens the offer sheet and sends "
        'nothing until confirmed; confirming offers ownership to bob, lists '
        'his Owner invitation and leaves the roster as it was', (tester) async {
      final harness = await _pump(tester);

      await _openSheet(tester, 'Offer ownership');

      expect(find.text(_offerTitle), findsOneWidget);
      expect(
        find.text(
          'Ownership transfers to bob.test when they accept. '
          'The current owner then becomes a moderator.',
        ),
        findsOneWidget,
      );
      _verifyNoOffer(harness.api);

      await _confirm(tester, 'Offer ownership');

      expect(_offers(harness.api), [
        (modToolsTestCommunityDid, modToolsTestBobDid),
      ]);
      expect(
        modToolsInTeamRow('bob.test', 'Owner', pending: true),
        findsOneWidget,
      );
      expect(
        modToolsInTeamRow(
          'bob.test',
          'Expires December 13, 2026',
          pending: true,
        ),
        findsOneWidget,
      );
      expect(modToolsInTeamRow('owner.test', 'Owner'), findsOneWidget);
      expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets("bob's Owner invitation replaces his pending Moderator "
        'invitation, leaving one pending row for him', (tester) async {
      await _pump(
        tester,
        invitations: (_) async => [
          modToolsTeamInvitation(id: 'inv-0', subject: modToolsTestBobDid),
        ],
      );
      // Control: bob's Moderator invitation is pending.
      expect(
        modToolsInTeamRow('bob.test', 'Moderator', pending: true),
        findsOneWidget,
      );

      await _openSheet(tester, 'Offer ownership');
      await _confirm(tester, 'Offer ownership');

      expect(modToolsTeamRow('bob.test', pending: true), findsOneWidget);
      expect(
        modToolsInTeamRow('bob.test', 'Owner', pending: true),
        findsOneWidget,
      );
      await _finish(tester);
    });
  });

  group('B8 removing a moderator', () {
    testWidgets("Remove on bob's row opens the remove sheet and sends nothing "
        'until confirmed; confirming sends exactly one removal of bob and '
        'his row leaves the roster', (tester) async {
      var rosterReads = 0;
      final harness = await _pump(
        tester,
        roster: (_) async => modToolsTeamRoster(withBob: rosterReads++ == 0),
      );

      await _openSheet(tester, 'Remove');

      expect(find.text(_removeTitle), findsOneWidget);
      _verifyNoRemoval(harness.api);

      await _confirm(tester, 'Remove');

      final removals = _removals(harness.api);
      expect(removals, hasLength(1));
      expect(removals.single.$1, modToolsTestCommunityDid);
      expect(removals.single.$2, modToolsTestBobDid);
      expect(removals.single.$3, 7);
      expect(modToolsTeamRow('bob.test'), findsNothing);
      // Control: the owner's row stays.
      expect(modToolsInTeamRow('owner.test', 'Owner'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('ModerationUnavailable shows its message and Retry in the '
        'sheet, and Retry sends the same removal with the same idempotency '
        'key', (tester) async {
      var calls = 0;
      final harness = await _pump(
        tester,
        remove: () async {
          if (calls++ == 0) {
            throw ServerException(
              'down',
              statusCode: 503,
              errorCode: 'ModerationUnavailable',
            );
          }
          return _bobRemoved;
        },
      );

      await _openRemoveAndConfirm(tester);

      expect(
        find.text('Moderation is temporarily unavailable. Try again.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Try again'));
      await pumpFrames(tester);
      await pumpFrames(tester);

      final removals = _removals(harness.api);
      expect(removals, hasLength(2));
      expect(removals[1], removals[0]);
      expect(removals[0].$2, modToolsTestBobDid);
      await _finish(tester);
    });

    testWidgets('StateConflict shows "Someone else acted on this first. '
        'Confirm again.", reads the roster again, and confirming again sends '
        'the newly read version with a new key', (tester) async {
      var stateReads = 0;
      var calls = 0;
      final harness = await _pump(
        tester,
        rosterState: () async => modToolsRosterState(stateReads++ == 0 ? 7 : 9),
        remove: () async {
          if (calls++ == 0) {
            throw ApiException(
              'conflict',
              statusCode: 409,
              errorCode: 'StateConflict',
            );
          }
          return _bobRemoved;
        },
      );
      final rosterReadsBefore = harness.moderatorsReads.length;

      await _openRemoveAndConfirm(tester);

      expect(
        find.text('Someone else acted on this first. Confirm again.'),
        findsOneWidget,
      );
      expect(
        harness.moderatorsReads.length,
        greaterThan(rosterReadsBefore),
        reason: 'the roster is read again',
      );

      await _confirm(tester, 'Remove');

      final removals = _removals(harness.api);
      expect(removals, hasLength(2));
      expect(removals[0].$3, 7);
      expect(removals[1].$2, modToolsTestBobDid);
      expect(removals[1].$3, 9);
      expect(removals[1].$4, isNot(removals[0].$4));
      await _finish(tester);
    });

    final bobAsOwner = CommunityRoster(
      owner: CommunityRoleView(
        subject: modToolsTestBobDid,
        role: CommunityRole.owner,
        createdAt: DateTime.utc(2026, 11, 1, 12),
      ),
      moderators: [],
    );
    for (final row in [
      (
        errorCode: 'CannotRemoveOwner',
        statusCode: 400,
        message: "bob.test is the community's owner and cannot be removed.",
        rosterAfter: bobAsOwner,
        rowAfter: 'Owner',
      ),
      (
        errorCode: 'RoleNotFound',
        statusCode: 404,
        message: 'bob.test is no longer a moderator of this community.',
        rosterAfter: modToolsTeamRoster(withBob: false),
        rowAfter: null,
      ),
    ]) {
      testWidgets('${row.errorCode} shows "${row.message}" and reads the '
          'roster again', (tester) async {
        var rosterReads = 0;
        await _pump(
          tester,
          roster: (_) async =>
              rosterReads++ == 0 ? modToolsTeamRoster() : row.rosterAfter,
          remove: () async => throw ApiException(
            'refused',
            statusCode: row.statusCode,
            errorCode: row.errorCode,
          ),
        );

        await _openRemoveAndConfirm(tester);

        expect(find.text(row.message), findsOneWidget);
        final rowAfter = row.rowAfter;
        if (rowAfter == null) {
          expect(modToolsTeamRow('bob.test'), findsNothing);
        } else {
          expect(modToolsInTeamRow('bob.test', rowAfter), findsOneWidget);
          expect(modToolsInTeamRow('bob.test', 'Moderator'), findsNothing);
        }
        await _finish(tester);
      });
    }

    testWidgets('Forbidden shows "You are no longer a moderator of this '
        'community." and reads the community again', (tester) async {
      final harness = await _pump(
        tester,
        remove: () async => throw ApiException(
          'forbidden',
          statusCode: 403,
          errorCode: 'Forbidden',
        ),
      );
      expect(harness.communityReads, hasLength(1));

      await _openRemoveAndConfirm(tester);

      expect(
        find.text('You are no longer a moderator of this community.'),
        findsOneWidget,
      );
      expect(harness.communityReads, hasLength(2));
      await _finish(tester);
    });

    testWidgets('when the community read again after a Forbidden now grants '
        'grant-role, the invite field appears and the pending invitations '
        'are read and listed', (tester) async {
      var communityReads = 0;
      final harness = await _pump(
        tester,
        communityRead: (_) async => buildModToolsTestCommunity(
          modToolsViewer(
            actions: {
              CommunityAction.removeRole,
              if (communityReads++ > 0) CommunityAction.grantRole,
            },
          ),
        ),
        remove: () async => throw ApiException(
          'forbidden',
          statusCode: 403,
          errorCode: 'Forbidden',
        ),
      );
      // Control: no invite field and no invitations read yet.
      expect(find.text('Pending invitations'), findsNothing);
      expect(harness.invitationsReads, isEmpty);

      await _openRemoveAndConfirm(tester);
      await pumpFrames(tester);

      expect(harness.communityReads, hasLength(2));
      expect(find.text('Pending invitations'), findsOneWidget);
      expect(harness.invitationsReads, hasLength(1));
      expect(find.text('No pending invitations.'), findsOneWidget);
      await _finish(tester);
    });
  });
}
