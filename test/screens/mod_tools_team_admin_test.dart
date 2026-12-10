// The instance admin's "Offer ownership to an account" field in the Team
// section of the Mod tools screen.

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

const String _daveDid = 'did:plc:dave';

final CommunityInvitationResult _daveOffered = CommunityInvitationResult(
  invitation: modToolsTeamInvitation(
    id: 'inv-3',
    subject: _daveDid,
    role: CommunityRole.owner,
  ),
  version: 8,
);

const Set<CommunityAction> _ownerActions = {
  CommunityAction.grantRole,
  CommunityAction.removeRole,
  CommunityAction.transferOwnership,
};

Finder get _offerField =>
    find.widgetWithText(TextField, 'Offer ownership to an account');

Finder get _offerButton => find.ancestor(
  of: find.text('Offer'),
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

/// [signedInDid] with [viewer] ([instanceAdmin] answering getViewerAuthority)
/// over the owner.test + bob.test roster at version 7 and no pending
/// invitations. Offering answers [offer] (dave's Owner invitation by
/// default); inviting answers carol's invitation.
Future<ModToolsHarness> _pump(
  WidgetTester tester, {
  required String signedInDid,
  required CommunityViewerState viewer,
  required bool instanceAdmin,
  Future<CommunityInvitationResult> Function()? offer,
}) async {
  _mockPlatform(tester);
  final harness = await pumpModToolsScreen(
    tester,
    signedInDid: signedInDid,
    viewers: {signedInDid: viewer},
    profiles: modToolsTeamProfiles,
    roster: (_) async => modToolsTeamRoster(),
    invitations: (_) async => [],
    rosterState: () async => modToolsRosterState(7),
    instanceAdmin: instanceAdmin,
  );
  when(
    harness.api.offerOwnership(
      community: anyNamed('community'),
      subject: anyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) => offer == null ? Future.value(_daveOffered) : offer());
  when(
    harness.api.inviteModerator(
      community: anyNamed('community'),
      subject: anyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer(
    (_) async => CommunityInvitationResult(
      invitation: modToolsTeamInvitation(),
      version: 8,
    ),
  );
  await pumpFrames(tester);
  await pumpFrames(tester);
  // Control: the roster is listed.
  expect(modToolsInTeamRow('bob.test', 'Moderator'), findsOneWidget);
  return harness;
}

/// The instance admin who is also the owner.
Future<ModToolsHarness> _pumpAdminOwner(
  WidgetTester tester, {
  Future<CommunityInvitationResult> Function()? offer,
}) => _pump(
  tester,
  signedInDid: modToolsTestOwnerDid,
  viewer: modToolsViewer(role: CommunityRole.owner, actions: _ownerActions),
  instanceAdmin: true,
  offer: offer,
);

/// Types [typed] into the admin offer field and taps Offer, unfocusing the
/// field first.
Future<void> _openOffer(WidgetTester tester, String typed) async {
  expect(_offerField, findsOneWidget);
  await tester.enterText(_offerField, typed);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  await tester.tap(_offerButton);
  await pumpFrames(tester);
}

/// Taps the sheet's "Offer ownership"; the sheet is built above the page,
/// so its button is the last one.
Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(find.text('Offer ownership').last);
  await pumpFrames(tester);
  await pumpFrames(tester);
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

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() => provideDummy<CommunityInvitationResult>(_daveOffered));

  group('B9 the instance admin offers ownership to an account', () {
    testWidgets('an instance admin with transfer-ownership and no role sees '
        '"Offer ownership to an account" and still Offer ownership on '
        "bob's row", (tester) async {
      await _pump(
        tester,
        signedInDid: modToolsTestModeratorDid,
        viewer: modToolsViewer(actions: {CommunityAction.transferOwnership}),
        instanceAdmin: true,
      );

      expect(_offerField, findsOneWidget);
      expect(modToolsInTeamRow('bob.test', 'Offer ownership'), findsOneWidget);
    });

    testWidgets('an owner who is not an instance admin sees no "Offer '
        'ownership to an account" field', (tester) async {
      await _pump(
        tester,
        signedInDid: modToolsTestOwnerDid,
        viewer: modToolsViewer(
          role: CommunityRole.owner,
          actions: _ownerActions,
        ),
        instanceAdmin: false,
      );

      expect(_offerField, findsNothing);
      // Control: the per-row offer is there.
      expect(modToolsInTeamRow('bob.test', 'Offer ownership'), findsOneWidget);
    });

    for (final row in [
      (typed: 'dave.test', subject: 'dave.test'),
      (typed: 'did:plc:dave', subject: 'did:plc:dave'),
    ]) {
      testWidgets('the admin owner types "${row.typed}" and taps Offer: the '
          'offer sheet opens and nothing is sent until confirmed; confirming '
          'offers ownership to ${row.subject}', (tester) async {
        final harness = await _pumpAdminOwner(tester);

        await _openOffer(tester, row.typed);

        expect(find.text('Offer ownership to ${row.subject}?'), findsOneWidget);
        _verifyNoOffer(harness.api);

        await _confirm(tester);

        expect(_offers(harness.api), [(modToolsTestCommunityDid, row.subject)]);
        await _finish(tester);
      });
    }

    testWidgets('an InviteeNotModerator refusal shows "Ownership can only be '
        'offered to a current moderator." and sends no other team request', (
      tester,
    ) async {
      final harness = await _pumpAdminOwner(
        tester,
        offer: () async => throw ApiException(
          'refused',
          statusCode: 400,
          errorCode: 'InviteeNotModerator',
        ),
      );

      await _openOffer(tester, 'dave.test');
      await _confirm(tester);

      expect(
        find.text('Ownership can only be offered to a current moderator.'),
        findsOneWidget,
      );
      expect(_offers(harness.api), [(modToolsTestCommunityDid, 'dave.test')]);
      verifyNever(
        harness.api.inviteModerator(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      );
      await _finish(tester);
    });
  });
}
