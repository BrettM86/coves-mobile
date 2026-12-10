// The feed card's ⋯ menu offers a community moderator "Ban from community"
// for a post whose `viewer.communityModeration` carries `ban-author` under
// the current session. The row opens the ban sheet for the post's author,
// whose confirm bans the author from the post's community.
import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/semantics_helpers.dart';
import '../test_helpers/test_mocks.dart';

const _banRow = 'Ban from community';
const _accountLine = '@alice.test will be banned from this community.';
const _reasonHelper = 'Shown to the banned account.';

const _banned = CommunityMutationResult(
  uri: 'at://did:plc:gaming/social.coves.community.ban/b1',
  version: 4,
  actionId: 'A1',
  alreadyApplied: false,
);

/// Alice (handle alice.test) posting in !Gaming, carrying [tokens].
FeedViewPost _post(Set<CommunityModerationCapability> tokens) => menuPost(
  MenuViewer.communityModerator,
  authorHandle: 'alice.test',
  communityModeration: tokens,
);

const _banToken = {CommunityModerationCapability.banAuthor};

/// The sheet's "Ban" confirm button.
Finder get _banButton => find.ancestor(
  of: find.text('Ban'),
  matching: find.bySubtype<ButtonStyleButton>(),
);

/// The reason field, found by its helper text.
Finder get _reasonField => find.ancestor(
  of: find.text(_reasonHelper),
  matching: find.byType(TextField),
);

/// Alice's account in !Gaming at version 3, not banned.
void _stubAccountState(MockCovesApiService api) {
  when(api.getCommunityState(menuAuthorDid, community: menuCommunityDid))
      .thenAnswer(
        (_) async => const CommunityModerationState(
          community: menuCommunityDid,
          subject: menuAuthorDid,
          kind: CommunityModerationKind.account,
          version: 3,
        ),
      );
}

void _stubBan(
  MockCovesApiService api,
  Future<CommunityMutationResult> Function() answer,
) {
  when(
    api.banAccount(
      community: anyNamed('community'),
      subject: anyNamed('subject'),
      reason: anyNamed('reason'),
      expiresAt: anyNamed('expiresAt'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) => answer());
}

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

/// Pumps the card for a community moderator over a post carrying [tokens],
/// stamped with [sessionStamp] when given and otherwise with the current
/// session key.
Future<MenuHarness> _pumpCard(
  WidgetTester tester, {
  Set<CommunityModerationCapability> tokens = _banToken,
  Object? sessionStamp,
}) async {
  _mockPlatform(tester);
  final harness = MenuHarness.create(MenuViewer.communityModerator);
  await tester.pumpWidget(
    MultiProvider(
      providers: harness.providers,
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: PostCard(
            post: _post(tokens),
            sessionStamp: sessionStamp ?? harness.sessionStamp,
          ),
        ),
      ),
    ),
  );
  await pumpFrames(tester);
  return harness;
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Post options').first);
  await pumpFrames(tester);
}

/// Pumps the card with the ban token, stubs the account state, and opens
/// the ban sheet from the menu.
Future<MockCovesApiService> _openBanSheet(WidgetTester tester) async {
  final harness = await _pumpCard(tester);
  _stubAccountState(harness.api);
  await _openMenu(tester);
  expect(find.text(_banRow), findsOneWidget);
  await tester.tap(find.text(_banRow));
  await pumpFrames(tester);
  return harness.api;
}

Future<void> _confirmBan(WidgetTester tester) async {
  await tester.tap(_banButton);
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() => provideDummy<CommunityMutationResult>(_banned));

  group('B4 the Ban from community row', () {
    testWidgets('is offered on a post carrying ban-author under the current '
        'session', (tester) async {
      await _pumpCard(tester);
      await _openMenu(tester);

      expect(
        openMenuRows(tester).where((row) => row == _banRow),
        hasLength(1),
        reason: '${openMenuRows(tester)}',
      );
    });

    testWidgets('is absent on a post without ban-author', (tester) async {
      await _pumpCard(
        tester,
        tokens: const {CommunityModerationCapability.remove},
      );
      await _openMenu(tester);

      // Control: the menu is open with the community Remove.
      expect(find.text('Remove'), findsOneWidget);
      expect(find.text(_banRow), findsNothing);
    });

    testWidgets('is absent on a post stamped with another session', (
      tester,
    ) async {
      final harness = await _pumpCard(tester);
      await _openMenu(tester);
      // Control: the same post under the current session offers the row.
      expect(find.text(_banRow), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await pumpFrames(tester);

      await tester.pumpWidget(
        MultiProvider(
          providers: harness.providers,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: PostCard(
                key: const ValueKey('other session'),
                post: _post(_banToken),
                sessionStamp: Object(),
              ),
            ),
          ),
        ),
      );
      await pumpFrames(tester);
      await _openMenu(tester);

      expect(find.text('Report post'), findsOneWidget);
      expect(find.text(_banRow), findsNothing);
    });

    testWidgets("is absent on the viewer's own post carrying ban-author", (
      tester,
    ) async {
      _mockPlatform(tester);
      final harness = MenuHarness.create(MenuViewer.postAuthor);
      await tester.pumpWidget(
        MultiProvider(
          providers: harness.providers,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: PostCard(
                post: menuPost(
                  MenuViewer.postAuthor,
                  authorHandle: 'alice.test',
                  communityModeration: _banToken,
                ),
                sessionStamp: harness.sessionStamp,
              ),
            ),
          ),
        ),
      );
      await pumpFrames(tester);
      await _openMenu(tester);

      // Control: the menu is open with the author's own Delete post.
      expect(find.text('Delete post'), findsOneWidget);
      expect(find.text(_banRow), findsNothing);
    });

    testWidgets('closes with the menu when the feed scrolls', (tester) async {
      _mockPlatform(tester);
      final harness = MenuHarness.create(MenuViewer.communityModerator);
      final feedController = ScrollController();
      addTearDown(feedController.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: harness.providers,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: ListView(
                controller: feedController,
                children: [
                  PostCard(
                    post: _post(_banToken),
                    sessionStamp: harness.sessionStamp,
                  ),
                  const SizedBox(height: 3000),
                ],
              ),
            ),
          ),
        ),
      );
      await pumpFrames(tester);
      await _openMenu(tester);
      expect(find.text(_banRow), findsOneWidget);

      // Scroll the feed with no pointer event, so only the scroll (not an
      // outside tap) can close the menu.
      unawaited(
        feedController.animateTo(
          40,
          duration: const Duration(milliseconds: 300),
          curve: Curves.linear,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await pumpFrames(tester);

      // The card is still mounted, so only the scroll can have closed the
      // menu.
      expect(feedController.offset, 40);
      expect(find.byTooltip('Post options'), findsOneWidget);
      expect(find.text(_banRow), findsNothing);
      expect(openMenuRows(tester), isEmpty);
    });
  });

  testWidgets('B5 the row opens the ban sheet for the author; a permanent ban '
      'with no reason bans the author from the post community', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = await _openBanSheet(tester);
    _stubBan(api, () async => _banned);

    expect(find.text(_accountLine), findsOneWidget);
    // The duration control may be radios or choice chips; either reports
    // its choice through the checked or selected semantics flag.
    expect(find.text('7 days'), findsOneWidget);
    expect(find.text('Permanent'), findsOneWidget);
    expect(isSemanticsChosen(tester, find.text('7 days')), isTrue);
    expect(isSemanticsChosen(tester, find.text('Permanent')), isFalse);
    expect(_reasonField, findsOneWidget);
    expect(tester.widget<TextField>(_reasonField).controller?.text ?? '', '');
    expect(_banButton, findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(_banButton).onPressed, isNotNull);

    await tester.tap(find.text('Permanent'));
    await pumpFrames(tester);
    expect(isSemanticsChosen(tester, find.text('Permanent')), isTrue);
    expect(isSemanticsChosen(tester, find.text('7 days')), isFalse);
    await _confirmBan(tester);

    verify(
      api.banAccount(
        community: menuCommunityDid,
        subject: menuAuthorDid,
        // reason and expiresAt are left out, so the match requires both
        // to be null: no reason and a permanent ban.
        expectedVersion: 3,
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).called(1);
    await _finish(tester);
    semantics.dispose();
  });

  testWidgets('B5b a 2000-character reason and 30 days are sent as entered', (
    tester,
  ) async {
    final api = await _openBanSheet(tester);
    _stubBan(api, () async => _banned);
    final reason = 'a' * 2000;

    await tester.enterText(_reasonField, reason);
    await tester.tap(find.text('30 days'));
    await pumpFrames(tester);
    final start = DateTime.now().toUtc();
    await _confirmBan(tester);
    final end = DateTime.now().toUtc();

    final captured = verify(
      api.banAccount(
        community: menuCommunityDid,
        subject: menuAuthorDid,
        reason: captureAnyNamed('reason'),
        expiresAt: captureAnyNamed('expiresAt'),
        expectedVersion: 3,
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).captured;
    expect(captured[0], reason);
    final expiresAt = DateTime.parse(captured[1] as String);
    expect(expiresAt.isUtc, isTrue, reason: '${captured[1]}');
    expect(
      expiresAt.isBefore(start.add(const Duration(days: 30, seconds: -1))),
      isFalse,
      reason: '${captured[1]} before $start + 30 days - 1 s',
    );
    expect(
      expiresAt.isAfter(end.add(const Duration(days: 30))),
      isFalse,
      reason: '${captured[1]} after $end + 30 days',
    );
    await _finish(tester);
  });

  group('B6 the ban sheet', () {
    testWidgets('stays open with the role message when the account holds a '
        'role', (tester) async {
      final api = await _openBanSheet(tester);
      _stubBan(
        api,
        () async => throw ApiException(
          'No',
          statusCode: 400,
          errorCode: 'SubjectHoldsRole',
        ),
      );

      await _confirmBan(tester);

      expect(find.text(_accountLine), findsOneWidget);
      expect(
        find.text(
          '@alice.test holds a role in this community. '
          'Remove their role before banning them.',
        ),
        findsOneWidget,
      );
      // Nothing in the sheet resolves the role, so the sheet offers only
      // Close: Ban is gone and the inputs are locked.
      expect(_banButton, findsNothing);
      expect(find.text('Try again'), findsNothing);
      expect(find.byTooltip('Close'), findsOneWidget);
      final chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
      expect(chips, isNotEmpty);
      for (final chip in chips) {
        expect(chip.onSelected, isNull, reason: '${chip.label}');
      }
      expect(tester.widget<TextField>(_reasonField).enabled, isFalse);
      await _finish(tester);
    });

    testWidgets('Try again after an ambiguous failure resends the same ban '
        'without re-reading state', (tester) async {
      final api = await _openBanSheet(tester);
      var calls = 0;
      _stubBan(api, () async {
        calls++;
        if (calls == 1) {
          throw ApiException(
            'Unavailable',
            statusCode: 503,
            errorCode: 'ModerationUnavailable',
          );
        }
        return _banned;
      });

      await tester.tap(find.text('30 days'));
      await pumpFrames(tester);
      await _confirmBan(tester);
      expect(find.text('Try again'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await pumpFrames(tester);
      await pumpFrames(tester);

      final captured = verify(
        api.banAccount(
          community: menuCommunityDid,
          subject: menuAuthorDid,
          reason: anyNamed('reason'),
          expiresAt: captureAnyNamed('expiresAt'),
          expectedVersion: 3,
          idempotencyKey: captureAnyNamed('idempotencyKey'),
        ),
      ).captured;
      expect(captured, hasLength(4));
      expect(captured[0], isNotNull);
      expect(captured[2], captured[0], reason: 'expiresAt');
      expect(captured[1], isNotNull);
      expect(captured[3], captured[1], reason: 'idempotencyKey');
      verify(api.getCommunityState(menuAuthorDid, community: menuCommunityDid))
          .called(1);
      expect(
        find.text('Banned @alice.test from the community.'),
        findsOneWidget,
      );
      await _finish(tester);
    });

    testWidgets('a reason over 2,000 characters disables Ban and sends '
        'nothing', (tester) async {
      final api = await _openBanSheet(tester);
      _stubBan(api, () async => _banned);

      await tester.enterText(_reasonField, 'a' * 2001);
      await pumpFrames(tester);

      expect(
        find.text('Reason is too long (maximum 2,000 characters).'),
        findsOneWidget,
      );
      expect(tester.widget<ButtonStyleButton>(_banButton).onPressed, isNull);
      await tester.tap(_banButton, warnIfMissed: false);
      await pumpFrames(tester);
      verifyNever(
        api.banAccount(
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

    final successRows = [
      (
        alreadyApplied: false,
        message: 'Banned @alice.test from the community.',
      ),
      (
        alreadyApplied: true,
        message: '@alice.test was already banned from the community.',
      ),
    ];
    for (final row in successRows) {
      testWidgets('closes on success (alreadyApplied ${row.alreadyApplied}) '
          'and says so', (tester) async {
        final api = await _openBanSheet(tester);
        _stubBan(
          api,
          () async => CommunityMutationResult(
            uri: _banned.uri,
            version: 4,
            actionId: 'A1',
            alreadyApplied: row.alreadyApplied,
          ),
        );

        await _confirmBan(tester);

        expect(find.text(_accountLine), findsNothing);
        expect(find.text(row.message), findsOneWidget);
        await _finish(tester);
      });
    }
  });
}
