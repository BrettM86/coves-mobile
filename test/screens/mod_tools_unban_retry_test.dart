// Unban after a failure: an ambiguous failure re-sends the same request on
// the next Unban, and a state conflict reads the list again.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const String _alice = 'did:plc:alice';
const String _aliceBanUri =
    'at://did:plc:community1/social.coves.community.ban/alice';

const CommunityBansPage _aliceInForce = CommunityBansPage(
  bans: [CommunityBan(subject: _alice, uri: _aliceBanUri, active: true)],
);

const CommunityBansPage _aliceEnded = CommunityBansPage(
  bans: [CommunityBan(subject: _alice, uri: _aliceBanUri, active: false)],
);

const CommunityMutationResult _unbanned = CommunityMutationResult(
  uri: _aliceBanUri,
  version: 5,
  actionId: 'A1',
  alreadyApplied: false,
);

Future<ModToolsHarness> _pump(WidgetTester tester) async {
  var reads = 0;
  final harness = await pumpModToolsScreen(
    tester,
    viewers: {
      modToolsTestModeratorDid: modToolsViewer(
        role: CommunityRole.moderator,
        actions: {CommunityAction.unbanAccount},
      ),
    },
    listBans: (_, _) async => reads++ == 0 ? _aliceInForce : _aliceEnded,
    profiles: {_alice: UserProfile(did: _alice, handle: 'alice.test')},
  );
  await pumpFrames(tester);
  expect(modToolsInBanRow('@alice.test', 'In force'), findsOneWidget);
  return harness;
}

void _stubState(MockCovesApiService api) {
  when(api.getCommunityState(_alice, community: modToolsTestCommunityDid))
      .thenAnswer(
        (_) async => const CommunityModerationState(
          community: modToolsTestCommunityDid,
          subject: _alice,
          kind: CommunityModerationKind.account,
          version: 4,
        ),
      );
}

Future<void> _confirmUnban(WidgetTester tester) async {
  await tester.tap(modToolsInBanRow('@alice.test', 'Unban'));
  await pumpFrames(tester);
  await tester.tap(find.text('Unban').last);
  await pumpFrames(tester);
  await pumpFrames(tester);
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() => provideDummy<CommunityMutationResult>(_unbanned));

  testWidgets('after an ambiguous unban failure, Unban re-sends the same '
      'request instead of a new one', (tester) async {
    final harness = await _pump(tester);
    _stubState(harness.api);
    var calls = 0;
    when(
      harness.api.unbanAccount(
        community: anyNamed('community'),
        subject: anyNamed('subject'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) async {
      if (calls++ == 0) {
        throw ServerException('Bad gateway', statusCode: 502);
      }
      return _unbanned;
    });

    await _confirmUnban(tester);
    // Control: the first attempt failed and the ban is still in force.
    expect(modToolsInBanRow('@alice.test', 'In force'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));

    await _confirmUnban(tester);

    final keys = verify(
      harness.api.unbanAccount(
        community: modToolsTestCommunityDid,
        subject: _alice,
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: captureAnyNamed('idempotencyKey'),
      ),
    ).captured;
    expect(keys, hasLength(2));
    expect(keys[1], keys[0], reason: 'the retry keeps the idempotency key');
    verify(
      harness.api.getCommunityState(
        _alice,
        community: modToolsTestCommunityDid,
      ),
    ).called(1);
    expect(modToolsInBanRow('@alice.test', 'Ended'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('a replayed unban after the account was banned again reads '
      'the list instead of ending the newer ban', (tester) async {
    const carol = 'did:plc:carol';
    const carolBan = CommunityBan(
      subject: carol,
      uri: 'at://did:plc:community1/social.coves.community.ban/carol',
      active: true,
    );
    const aliceBannedAgain = CommunityBan(
      subject: _alice,
      uri: 'at://did:plc:community1/social.coves.community.ban/alice2',
      active: true,
    );
    var reads = 0;
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {
        modToolsTestModeratorDid: modToolsViewer(
          role: CommunityRole.moderator,
          actions: {CommunityAction.unbanAccount},
        ),
      },
      // After the first read the original unban has landed and another
      // moderator has banned alice again.
      listBans: (_, _) async => reads++ == 0
          ? CommunityBansPage(bans: [..._aliceInForce.bans, carolBan])
          : CommunityBansPage(
              bans: [..._aliceEnded.bans, aliceBannedAgain, carolBan],
            ),
      profiles: {
        _alice: UserProfile(did: _alice, handle: 'alice.test'),
        carol: UserProfile(did: carol, handle: 'carol.test'),
      },
    );
    await pumpFrames(tester);
    _stubState(harness.api);
    when(
      harness.api.getCommunityState(carol, community: modToolsTestCommunityDid),
    ).thenAnswer(
      (_) async => const CommunityModerationState(
        community: modToolsTestCommunityDid,
        subject: carol,
        kind: CommunityModerationKind.account,
        version: 2,
      ),
    );
    var aliceCalls = 0;
    when(
      harness.api.unbanAccount(
        community: anyNamed('community'),
        subject: _alice,
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) async {
      if (aliceCalls++ == 0) {
        throw ServerException('Bad gateway', statusCode: 502);
      }
      return _unbanned;
    });
    when(
      harness.api.unbanAccount(
        community: anyNamed('community'),
        subject: carol,
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer(
      (_) async => throw ApiException(
        'Forbidden',
        statusCode: 403,
        errorCode: 'Forbidden',
      ),
    );

    // The original unban's answer is lost.
    await _confirmUnban(tester);
    await tester.pump(const Duration(seconds: 5));
    // A refused unban of carol reads the list again: alice's first ban has
    // ended and her newer ban is in force.
    await tester.tap(modToolsInBanRow('@carol.test', 'Unban'));
    await pumpFrames(tester);
    await tester.tap(find.text('Unban').last);
    await pumpFrames(tester);
    await pumpFrames(tester);
    await tester.pump(const Duration(seconds: 5));
    expect(harness.listBansCalls, hasLength(2));
    // Rows: alice's ended ban, alice's newer ban, carol's ban.
    expect(find.text('Ended'), findsOneWidget);
    expect(find.text('In force'), findsNWidgets(2));

    // Unban on alice's newer ban replays the original request, which ended
    // only the first ban.
    await tester.tap(find.text('Unban').first);
    await pumpFrames(tester);
    await tester.tap(find.text('Unban').last);
    await pumpFrames(tester);
    await pumpFrames(tester);

    expect(aliceCalls, 2);
    expect(harness.listBansCalls, hasLength(3));
    expect(find.text('Ended'), findsOneWidget);
    expect(find.text('In force'), findsNWidgets(2));
    expect(find.text('Unban'), findsNWidgets(2));
    await _finish(tester);
  });

  testWidgets('a StateConflict unban reads the bans list again', (
    tester,
  ) async {
    final harness = await _pump(tester);
    _stubState(harness.api);
    when(
      harness.api.unbanAccount(
        community: anyNamed('community'),
        subject: anyNamed('subject'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer(
      (_) async => throw ApiException(
        'Conflict',
        statusCode: 409,
        errorCode: 'StateConflict',
      ),
    );
    expect(harness.listBansCalls, hasLength(1));

    await _confirmUnban(tester);

    expect(harness.listBansCalls, hasLength(2));
    expect(modToolsInBanRow('@alice.test', 'Ended'), findsOneWidget);
    await _finish(tester);
  });
}
