// Inviting a moderator from the Team section of the Mod tools screen.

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

final CommunityInvitationResult _carolInvited = CommunityInvitationResult(
  invitation: modToolsTeamInvitation(),
  version: 8,
);

Finder get _inviteField => find.widgetWithText(TextField, 'Handle or DID');

Finder get _inviteButton => find.ancestor(
  of: find.text('Invite'),
  matching: find.bySubtype<ButtonStyleButton>(),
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

/// The owner with every team action ([communityRead] answers the community
/// reads instead when given), over the owner.test + bob.test roster at
/// version 7 and no pending invitations; inviting answers [invite] (carol's
/// invitation by default).
Future<ModToolsHarness> _pump(
  WidgetTester tester, {
  ModToolsCommunityRead? communityRead,
  Future<CommunityInvitationResult> Function()? invite,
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
    roster: (_) async => modToolsTeamRoster(),
    invitations: (_) async => [],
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
  await pumpFrames(tester);
  await pumpFrames(tester);
  return harness;
}

Future<void> _invite(WidgetTester tester, String typed) async {
  expect(_inviteField, findsOneWidget);
  await tester.enterText(_inviteField, typed);
  await tester.tap(_inviteButton);
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// Each inviteModerator call: community, subject, expected version, key.
List<(Object?, Object?, Object?, Object?)> _invites(MockCovesApiService api) {
  final captured = verify(
    api.inviteModerator(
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

String _fieldText(WidgetTester tester) => tester
    .widget<EditableText>(
      find.descendant(of: _inviteField, matching: find.byType(EditableText)),
    )
    .controller
    .text;

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() => provideDummy<CommunityInvitationResult>(_carolInvited));

  group('B6 inviting a moderator', () {
    for (final row in [
      (typed: '@carol.test', subject: 'carol.test'),
      (typed: 'did:plc:carol', subject: 'did:plc:carol'),
    ]) {
      testWidgets('typed "${row.typed}" invites ${row.subject} at the roster '
          "version, clears the field and lists carol's pending invitation", (
        tester,
      ) async {
        final harness = await _pump(tester);
        // Control: nothing is pending yet.
        expect(find.text('No pending invitations.'), findsOneWidget);

        await _invite(tester, row.typed);

        final invites = _invites(harness.api);
        expect(invites, hasLength(1));
        expect(invites.single.$1, modToolsTestCommunityDid);
        expect(invites.single.$2, row.subject);
        expect(invites.single.$3, 7);
        expect(
          modToolsInTeamRow(
            'carol.test',
            'Expires December 13, 2026',
            pending: true,
          ),
          findsOneWidget,
        );
        expect(_fieldText(tester), '');
        await _finish(tester);
      });
    }

    for (final row in [
      (
        errorCode: 'InviteeHasRole',
        statusCode: 400,
        message: 'This account already holds a role in this community.',
      ),
      (
        errorCode: 'InviteeBanned',
        statusCode: 400,
        message: 'This account is banned from this community.',
      ),
      (
        errorCode: 'AccountNotFound',
        statusCode: 404,
        message: 'No account has this handle or DID.',
      ),
    ]) {
      testWidgets('a ${row.errorCode} refusal shows "${row.message}" and '
          'lists no invitation', (tester) async {
        await _pump(
          tester,
          invite: () async => throw ApiException(
            'refused',
            statusCode: row.statusCode,
            errorCode: row.errorCode,
          ),
        );

        await _invite(tester, '@carol.test');

        expect(find.text(row.message), findsOneWidget);
        expect(modToolsTeamRow('carol.test', pending: true), findsNothing);
        await _finish(tester);
      });
    }

    testWidgets('Forbidden reads the community again and, when grant-role is '
        'gone and the invite field with it, shows "You are no longer a '
        'moderator of this community." as a SnackBar', (tester) async {
      var communityReads = 0;
      final harness = await _pump(
        tester,
        communityRead: (_) async => buildModToolsTestCommunity(
          modToolsViewer(
            role: CommunityRole.owner,
            actions: {
              CommunityAction.removeRole,
              if (communityReads++ == 0) CommunityAction.grantRole,
            },
          ),
        ),
        invite: () async => throw ApiException(
          'forbidden',
          statusCode: 403,
          errorCode: 'Forbidden',
        ),
      );

      await _invite(tester, '@carol.test');

      expect(harness.communityReads, hasLength(2));
      expect(_inviteField, findsNothing);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(
            'You are no longer a moderator of this community.',
          ),
        ),
        findsOneWidget,
      );
      await _finish(tester);
    });

    testWidgets('ModerationUnavailable shows its message and Retry, and Retry '
        'sends the same invitation with the same idempotency key', (
      tester,
    ) async {
      var calls = 0;
      final harness = await _pump(
        tester,
        invite: () async {
          if (calls++ == 0) {
            throw ServerException(
              'down',
              statusCode: 503,
              errorCode: 'ModerationUnavailable',
            );
          }
          return _carolInvited;
        },
      );

      await _invite(tester, '@carol.test');

      expect(
        find.text('Moderation is temporarily unavailable. Try again.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Retry'));
      await pumpFrames(tester);
      await pumpFrames(tester);

      final invites = _invites(harness.api);
      expect(invites, hasLength(2));
      expect(invites[1], invites[0]);
      expect(invites[0].$2, 'carol.test');
      expect(
        modToolsInTeamRow(
          'carol.test',
          'Expires December 13, 2026',
          pending: true,
        ),
        findsOneWidget,
      );
      await _finish(tester);
    });
  });
}
