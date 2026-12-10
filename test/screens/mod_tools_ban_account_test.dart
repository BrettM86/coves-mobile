// "Ban an account" on the Mod tools screen: a typed handle or DID opens the
// community ban sheet for that account, and a confirmed ban shows in the
// Banned accounts list.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const String _alice = 'did:plc:alice';
const String _carol = 'did:plc:carol';

const CommunityMutationResult _banned = CommunityMutationResult(
  uri: 'at://did:plc:community1/social.coves.community.ban/b1',
  version: 4,
  actionId: 'A1',
  alreadyApplied: false,
);

/// The ban sheet's "Ban" confirm button.
Finder get _banButton => find.ancestor(
  of: find.text('Ban'),
  matching: find.bySubtype<ButtonStyleButton>(),
);

Finder get _banField => find.widgetWithText(TextField, 'Ban an account');

/// Whether the "Ban an account" field holds keyboard focus.
bool _banFieldFocused(WidgetTester tester) => tester
    .widget<EditableText>(
      find.descendant(of: _banField, matching: find.byType(EditableText)),
    )
    .focusNode
    .hasFocus;

void _mockPlatform(WidgetTester tester) {
  tester.view.physicalSize = const Size(540, 1800);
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

/// A moderator with ban and unban; the first bans read is empty and later
/// reads give [subject]'s in-force ban.
Future<ModToolsHarness> _pump(
  WidgetTester tester, {
  String subject = _alice,
}) async {
  _mockPlatform(tester);
  var reads = 0;
  final harness = await pumpModToolsScreen(
    tester,
    viewers: {
      modToolsTestModeratorDid: modToolsViewer(
        role: CommunityRole.moderator,
        actions: {CommunityAction.banAccount, CommunityAction.unbanAccount},
      ),
    },
    listBans: (_, _) async => reads++ == 0
        ? const CommunityBansPage(bans: [])
        : CommunityBansPage(
            bans: [
              CommunityBan(
                subject: subject,
                uri: 'at://did:plc:community1/social.coves.community.ban/b1',
                active: true,
              ),
            ],
          ),
    profiles: {_alice: UserProfile(did: _alice, handle: 'alice.test')},
  );
  await pumpFrames(tester);
  return harness;
}

/// [subject] in the test community at version 3, not banned; banning
/// succeeds.
void _stubBan(MockCovesApiService api, String subject) {
  when(api.getCommunityState(subject, community: modToolsTestCommunityDid))
      .thenAnswer(
        (_) async => CommunityModerationState(
          community: modToolsTestCommunityDid,
          subject: subject,
          kind: CommunityModerationKind.account,
          version: 3,
        ),
      );
  when(
    api.banAccount(
      community: anyNamed('community'),
      subject: anyNamed('subject'),
      reason: anyNamed('reason'),
      expiresAt: anyNamed('expiresAt'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) async => _banned);
}

Future<void> _find(WidgetTester tester, String typed) async {
  expect(_banField, findsOneWidget);
  await tester.enterText(_banField, typed);
  await tester.tap(find.text('Find account'));
  await pumpFrames(tester);
}

Future<void> _confirmBan(WidgetTester tester) async {
  await tester.tap(_banButton);
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// The subjects banAccount was sent, each with its community.
List<(Object?, Object?)> _bannedSubjects(MockCovesApiService api) {
  final captured = verify(
    api.banAccount(
      community: captureAnyNamed('community'),
      subject: captureAnyNamed('subject'),
      reason: anyNamed('reason'),
      expiresAt: anyNamed('expiresAt'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).captured;
  return [
    for (var i = 0; i + 1 < captured.length; i += 2)
      (captured[i], captured[i + 1]),
  ];
}

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() => provideDummy<CommunityMutationResult>(_banned));

  group('B11 Ban an account', () {
    testWidgets('a handle resolves to its DID, the sheet bans it and the '
        'list shows the new ban', (tester) async {
      final harness = await _pump(tester);
      when(harness.api.resolveHandle(handle: 'alice.test'))
          .thenAnswer((_) async => _alice);
      _stubBan(harness.api, _alice);

      await _find(tester, '@alice.test');

      verify(harness.api.resolveHandle(handle: 'alice.test')).called(1);
      expect(
        find.text('@alice.test will be banned from this community.'),
        findsOneWidget,
      );

      final readsBefore = harness.listBansCalls.length;
      await _confirmBan(tester);

      expect(_bannedSubjects(harness.api), [
        (modToolsTestCommunityDid, _alice),
      ]);
      expect(
        harness.listBansCursors.skip(readsBefore),
        contains(null),
        reason: 'the first page is read again after the ban',
      );
      expect(modToolsInBanRow('@alice.test', 'In force'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('closing the sheet without banning keeps the typed account '
        'and does not read the list again', (tester) async {
      final harness = await _pump(tester);
      when(harness.api.resolveHandle(handle: 'alice.test'))
          .thenAnswer((_) async => _alice);
      _stubBan(harness.api, _alice);

      await _find(tester, '@alice.test');
      // Control: the sheet is open.
      expect(
        find.text('@alice.test will be banned from this community.'),
        findsOneWidget,
      );
      final readsBefore = harness.listBansCalls.length;

      await tester.tap(find.byIcon(Icons.close));
      await pumpFrames(tester);

      expect(
        find.text('@alice.test will be banned from this community.'),
        findsNothing,
      );
      expect(find.widgetWithText(TextField, '@alice.test'), findsOneWidget);
      expect(harness.listBansCalls, hasLength(readsBefore));
      verifyNever(
        harness.api.banAccount(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          reason: anyNamed('reason'),
          expiresAt: anyNamed('expiresAt'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      );
      await _finish(tester);
    });

    for (final confirm in [true, false]) {
      testWidgets('the field does not take focus back after the sheet '
          '${confirm ? 'bans' : 'closes without banning'}', (tester) async {
        final harness = await _pump(tester);
        when(harness.api.resolveHandle(handle: 'alice.test'))
            .thenAnswer((_) async => _alice);
        _stubBan(harness.api, _alice);

        expect(_banField, findsOneWidget);
        await tester.enterText(_banField, '@alice.test');
        // Control: typing focused the field, and tapping Find account
        // leaves it focused.
        expect(_banFieldFocused(tester), isTrue);
        await tester.tap(find.text('Find account'));
        await pumpFrames(tester);
        // Control: the sheet is open.
        expect(
          find.text('@alice.test will be banned from this community.'),
          findsOneWidget,
        );

        if (confirm) {
          await _confirmBan(tester);
        } else {
          await tester.tap(find.byIcon(Icons.close));
          await pumpFrames(tester);
        }
        expect(
          find.text('@alice.test will be banned from this community.'),
          findsNothing,
        );

        expect(_banFieldFocused(tester), isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        await _finish(tester);
      });
    }

    testWidgets('an unresolvable handle shows No account found and no sheet', (
      tester,
    ) async {
      final harness = await _pump(tester);
      when(harness.api.resolveHandle(handle: 'nobody.test')).thenAnswer(
        (_) async =>
            throw ApiException('Unable to resolve handle', statusCode: 400),
      );

      await _find(tester, 'nobody.test');

      expect(find.text('No account found for nobody.test.'), findsOneWidget);
      expect(_banButton, findsNothing);
      expect(
        find.textContaining('will be banned from this community.'),
        findsNothing,
      );
      await _finish(tester);
    });

    testWidgets('a DID is used as typed, without resolving a handle', (
      tester,
    ) async {
      final harness = await _pump(tester, subject: _carol);
      _stubBan(harness.api, _carol);

      await _find(tester, _carol);

      verifyNever(harness.api.resolveHandle(handle: anyNamed('handle')));
      // carol has no profile, so the sheet names her by her DID.
      expect(
        find.text('did:plc:carol will be banned from this community.'),
        findsOneWidget,
      );

      await _confirmBan(tester);

      expect(_bannedSubjects(harness.api), [
        (modToolsTestCommunityDid, _carol),
      ]);
      await _finish(tester);
    });
  });
}
