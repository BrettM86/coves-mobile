// The Team section after a failed or racing request: Invite while Retry is
// up, an invite sent before the pending list loaded, and a roster read that
// lands after a removal.

import 'dart:async';

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/pump_helpers.dart';

final CommunityInvitationResult _carolInvited = CommunityInvitationResult(
  invitation: modToolsTeamInvitation(),
  version: 8,
);

const RosterMutationResult _bobRemoved = RosterMutationResult(
  community: modToolsTestCommunityDid,
  subject: modToolsTestBobDid,
  version: 8,
);

Finder get _inviteField => find.widgetWithText(TextField, 'Handle or DID');

Finder get _inviteButton => find.ancestor(
  of: find.text('Invite'),
  matching: find.bySubtype<ButtonStyleButton>(),
);

Finder get _carolPending =>
    modToolsInTeamRow('carol.test', 'Expires December 13, 2026', pending: true);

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

/// The owner with every team action over the owner.test + bob.test roster
/// ([roster] answers instead when given) at version 7, with no pending
/// invitations ([invitations] answers instead when given). Inviting answers
/// [invite] (carol's invitation by default); removing answers [remove] (bob
/// removed by default).
Future<ModToolsHarness> _pump(
  WidgetTester tester, {
  ModToolsRosterRead? roster,
  ModToolsInvitationsRead? invitations,
  Future<CommunityInvitationResult> Function()? invite,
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
    profiles: modToolsTeamProfiles,
    roster: roster ?? (_) async => modToolsTeamRoster(),
    invitations: invitations ?? (_) async => [],
    rosterState: () async => modToolsRosterState(7),
  );
  when(
    harness.api.inviteModerator(
      community: anyNamed('community'),
      subject: anyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) => invite == null ? Future.value(_carolInvited) : invite());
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
  return harness;
}

Future<void> _invite(WidgetTester tester, String typed) async {
  await tester.enterText(_inviteField, typed);
  await tester.tap(_inviteButton);
  await pumpFrames(tester);
  await pumpFrames(tester);
}

int _inviteCalls(ModToolsHarness harness) => verify(
  harness.api.inviteModerator(
    community: anyNamed('community'),
    subject: anyNamed('subject'),
    expectedVersion: anyNamed('expectedVersion'),
    idempotencyKey: anyNamed('idempotencyKey'),
  ),
).callCount;

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() {
    provideDummy<CommunityInvitationResult>(_carolInvited);
    provideDummy<RosterMutationResult>(_bobRemoved);
  });

  testWidgets('while Retry is up after an ambiguous invite failure, Invite and '
      'the keyboard action send no new invitation', (tester) async {
    final harness = await _pump(
      tester,
      invite: () async => throw ServerException('down', statusCode: 502),
    );

    await _invite(tester, '@carol.test');
    // Control: the failure offers Retry.
    expect(find.text('Retry'), findsOneWidget);
    expect(_inviteCalls(harness), 1);

    await tester.tap(_inviteButton);
    await tester.showKeyboard(_inviteField);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpFrames(tester);
    await pumpFrames(tester);

    verifyNever(
      harness.api.inviteModerator(
        community: anyNamed('community'),
        subject: anyNamed('subject'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    );
    expect(find.text('Retry'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('an invitation sent before the pending list loaded stays listed '
      'when that older read lands', (tester) async {
    final firstRead = Completer<List<InvitationView>>();
    var reads = 0;
    await _pump(
      tester,
      invitations: (_) => reads++ == 0
          ? firstRead.future
          : Future.value([modToolsTeamInvitation()]),
    );

    await _invite(tester, '@carol.test');
    firstRead.complete([]);
    await pumpFrames(tester);
    await pumpFrames(tester);

    expect(_carolPending, findsOneWidget);
    expect(find.text('No pending invitations.'), findsNothing);
    await _finish(tester);
  });

  testWidgets('an invitation sent after the pending list failed to load '
      'reads the list again', (tester) async {
    var reads = 0;
    await _pump(
      tester,
      invitations: (_) async {
        if (reads++ == 0) {
          throw ServerException('down', statusCode: 500);
        }
        return [modToolsTeamInvitation()];
      },
    );
    // Control: the first read failed.
    expect(find.text('Pending invitations could not load.'), findsOneWidget);

    await _invite(tester, '@carol.test');

    expect(find.text('Pending invitations could not load.'), findsNothing);
    expect(_carolPending, findsOneWidget);
    await _finish(tester);
  });

  testWidgets('a roster read out when bob was removed does not bring him '
      'back', (tester) async {
    final lateRead = Completer<CommunityRoster>();
    var rosterReads = 0;
    var removals = 0;
    await _pump(
      tester,
      roster: (_) => rosterReads++ == 0
          ? Future.value(modToolsTeamRoster())
          : lateRead.future,
      remove: () async {
        if (removals++ == 0) {
          throw ApiException(
            'conflict',
            statusCode: 409,
            errorCode: 'StateConflict',
          );
        }
        return _bobRemoved;
      },
    );
    expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);

    await tester.tap(modToolsInTeamRow('bob.test', 'Remove'));
    await pumpFrames(tester);
    await tester.tap(find.text('Remove').last);
    await pumpFrames(tester);
    await pumpFrames(tester);
    // Control: the conflict sent a roster read that is still out.
    expect(rosterReads, 2);
    await tester.tap(find.text('Remove').last);
    await pumpFrames(tester);
    await pumpFrames(tester);
    expect(modToolsTeamRow('bob.test'), findsNothing);

    lateRead.complete(modToolsTeamRoster());
    await pumpFrames(tester);
    await pumpFrames(tester);

    expect(modToolsTeamRow('bob.test'), findsNothing);
    await _finish(tester);
  });
}
