// Unbanning from the Banned accounts list on the Mod tools screen, and which
// of the ban and unban controls the viewer's actions open.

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
  bans: [
    CommunityBan(
      subject: _alice,
      uri: _aliceBanUri,
      reason: 'spam',
      active: true,
    ),
  ],
);

const CommunityBansPage _aliceEnded = CommunityBansPage(
  bans: [
    CommunityBan(
      subject: _alice,
      uri: _aliceBanUri,
      reason: 'spam',
      active: false,
    ),
  ],
);

const CommunityMutationResult _unbanned = CommunityMutationResult(
  uri: _aliceBanUri,
  version: 5,
  actionId: 'A1',
  alreadyApplied: false,
);

final Map<String, UserProfile> _profiles = {
  _alice: UserProfile(did: _alice, handle: 'alice.test'),
};

/// A moderator with [actions], over a list whose first read gives alice's
/// in-force ban and whose later reads give it ended. [communityRead] and
/// [listBans], when given, answer those reads instead.
Future<ModToolsHarness> _pump(
  WidgetTester tester, {
  Set<CommunityAction> actions = const {
    CommunityAction.banAccount,
    CommunityAction.unbanAccount,
  },
  ModToolsCommunityRead? communityRead,
  ModToolsBansRead? listBans,
}) async {
  var reads = 0;
  final harness = await pumpModToolsScreen(
    tester,
    viewers: {
      modToolsTestModeratorDid: modToolsViewer(
        role: CommunityRole.moderator,
        actions: actions,
      ),
    },
    communityRead: communityRead,
    listBans:
        listBans ?? (_, _) async => reads++ == 0 ? _aliceInForce : _aliceEnded,
    profiles: _profiles,
  );
  await pumpFrames(tester);
  // Control: alice's ban is listed under her handle.
  expect(find.text('@alice.test'), findsOneWidget);
  return harness;
}

/// Stubs alice's moderation state; unbanning her answers [unban] (success
/// by default).
void _stubUnban(
  MockCovesApiService api, {
  Future<CommunityMutationResult> Function()? unban,
}) {
  when(api.getCommunityState(_alice, community: modToolsTestCommunityDid))
      .thenAnswer(
        (_) async => const CommunityModerationState(
          community: modToolsTestCommunityDid,
          subject: _alice,
          kind: CommunityModerationKind.account,
          version: 4,
        ),
      );
  when(
    api.unbanAccount(
      community: anyNamed('community'),
      subject: anyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) => unban == null ? Future.value(_unbanned) : unban());
}

Future<void> _openUnbanDialog(WidgetTester tester) async {
  await tester.tap(modToolsInBanRow('@alice.test', 'Unban'));
  await pumpFrames(tester);
}

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() => provideDummy<CommunityMutationResult>(_unbanned));

  group('B8 unbanning from the Banned accounts list', () {
    testWidgets('confirming Unban unbans alice from the community and her '
        'row shows Ended with no Unban', (tester) async {
      final harness = await _pump(tester);
      _stubUnban(harness.api);

      await _openUnbanDialog(tester);
      expect(find.text('Unban @alice.test?'), findsOneWidget);

      // The dialog is built above the page, so its Unban is the last one.
      await tester.tap(find.text('Unban').last);
      await pumpFrames(tester);
      await pumpFrames(tester);

      verify(
        harness.api.unbanAccount(
          community: modToolsTestCommunityDid,
          subject: _alice,
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).called(1);
      expect(find.text('Unban @alice.test?'), findsNothing);
      expect(modToolsInBanRow('@alice.test', 'Ended'), findsOneWidget);
      expect(find.text('Unban'), findsNothing);
      await _finish(tester);
    });

    testWidgets('Cancel closes the dialog without unbanning', (tester) async {
      final harness = await _pump(tester);
      _stubUnban(harness.api);

      await _openUnbanDialog(tester);
      expect(find.text('Unban @alice.test?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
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
      expect(modToolsInBanRow('@alice.test', 'In force'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('a rate-limited unban shows the unban limit message', (
      tester,
    ) async {
      final harness = await _pump(tester);
      _stubUnban(
        harness.api,
        unban: () async => throw ApiException(
          'Too many requests',
          statusCode: 429,
          errorCode: 'RateLimitExceeded',
        ),
      );

      await _openUnbanDialog(tester);
      await tester.tap(find.text('Unban').last);
      await pumpFrames(tester);
      await pumpFrames(tester);

      expect(
        find.text('You have reached the unban limit for now. Try again later.'),
        findsOneWidget,
      );
      expect(modToolsInBanRow('@alice.test', 'In force'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('a Forbidden unban reads the community again, and Unban goes '
        'once the viewer no longer has unban-account', (tester) async {
      var communityReads = 0;
      final harness = await _pump(
        tester,
        communityRead: (_) async => buildModToolsTestCommunity(
          communityReads++ == 0
              ? modToolsViewer(
                  role: CommunityRole.moderator,
                  actions: {
                    CommunityAction.banAccount,
                    CommunityAction.unbanAccount,
                  },
                )
              : modToolsViewer(
                  role: CommunityRole.moderator,
                  actions: {CommunityAction.banAccount},
                ),
        ),
        // The ban is still in force on every read.
        listBans: (_, _) async => _aliceInForce,
      );
      _stubUnban(
        harness.api,
        unban: () async => throw ApiException(
          'Forbidden',
          statusCode: 403,
          errorCode: 'Forbidden',
        ),
      );
      // Typed text shows whether the section survives the re-read.
      await tester.enterText(
        find.widgetWithText(TextField, 'Ban an account'),
        'bob.test',
      );
      expect(harness.communityReads, hasLength(1));

      await _openUnbanDialog(tester);
      await tester.tap(find.text('Unban').last);
      await pumpFrames(tester);
      await pumpFrames(tester);

      expect(harness.communityReads, hasLength(2));
      expect(modToolsInBanRow('@alice.test', 'In force'), findsOneWidget);
      expect(modToolsInBanRow('@alice.test', 'Unban'), findsNothing);
      expect(
        find.widgetWithText(TextField, 'bob.test'),
        findsOneWidget,
        reason: 'the section is kept, with what was typed in it',
      );
      await _finish(tester);
    });
  });

  group('B9 the viewer actions open their own controls', () {
    final cases =
        <
          ({
            String name,
            Set<CommunityAction> actions,
            bool banField,
            bool unban,
          })
        >[
          (
            name: 'ban-account only',
            actions: {CommunityAction.banAccount},
            banField: true,
            unban: false,
          ),
          (
            name: 'unban-account only',
            actions: {CommunityAction.unbanAccount},
            banField: false,
            unban: true,
          ),
        ];

    for (final row in cases) {
      testWidgets(
        '${row.name}: Ban an account ${row.banField ? 'shown' : 'absent'}, '
        'Unban on the in-force row ${row.unban ? 'shown' : 'absent'}',
        (tester) async {
          await _pump(tester, actions: row.actions);

          // Control: alice's in-force row is listed.
          expect(modToolsInBanRow('@alice.test', 'In force'), findsOneWidget);
          expect(
            find.widgetWithText(TextField, 'Ban an account'),
            row.banField ? findsOneWidget : findsNothing,
          );
          expect(
            modToolsInBanRow('@alice.test', 'Unban'),
            row.unban ? findsOneWidget : findsNothing,
          );
        },
      );
    }
  });
}
