// The feed card's ⋯ menu offers a community moderator "Remove" for a post
// whose `viewer.communityModeration` grants it under the current session,
// opening the community removal sheet. An instance admin who also moderates
// the community sees one "Remove post" whose sheet asks which authority to
// act as: Community (when the viewer holds a role in the post's community)
// or Coves admin.
import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/services/acting_authority.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const _postUri = 'at://did:plc:alice/social.coves.community.post/p1';

/// The community removal codes, in the web's order.
const _codeLabels = [
  'Breaks a community rule',
  'Spam',
  'Off topic',
  'Illegal content',
  'Harassment',
  'Doxing',
  'Moderator discretion',
];

/// The admin remove sheet's reasons.
const _adminReasonLabels = [
  'Spam',
  'Harassment',
  'Doxing',
  'Illegal content',
  'Rule violation',
  'Moderator discretion',
];

const _communityRemoved = CommunityMutationResult(
  uri: _postUri,
  version: 4,
  actionId: 'A1',
  alreadyApplied: false,
);

final Finder _sheet = find.byType(BottomSheet);

/// The sheet's Act-as control, which must be on screen.
SegmentedButton<ActingAuthority> _actingAuthority(WidgetTester tester) {
  final control = find.byType(SegmentedButton<ActingAuthority>);
  expect(control, findsOneWidget, reason: 'the Act as control');
  return tester.widget<SegmentedButton<ActingAuthority>>(control);
}

/// The admin holds a moderator role in !Gaming, the post's community.
void _answerRolesInGaming(MockCovesApiService api) {
  when(api.getActorRoles(menuAdminDid)).thenAnswer(
    (_) async => [
      ActorRoleView(
        community: menuCommunityDid,
        role: 'moderator',
        createdAt: DateTime.utc(2025),
      ),
    ],
  );
}

/// The community record of the post at version 3, and removePost applied.
void _stubCommunityRemoval(MockCovesApiService api) {
  when(api.getCommunityState(_postUri)).thenAnswer(
    (_) async => const CommunityModerationState(
      community: menuCommunityDid,
      subject: _postUri,
      kind: CommunityModerationKind.post,
      version: 3,
      postStatus: CommunityPostStatus.accepted,
    ),
  );
  when(
    api.removePost(
      subjectUri: anyNamed('subjectUri'),
      code: anyNamed('code'),
      reason: anyNamed('reason'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) async => _communityRemoved);
  provideDummy<PostGetResult>(const PostGetCommunityRemoved(uri: _postUri));
  when(api.getPost(_postUri))
      .thenAnswer((_) async => const PostGetCommunityRemoved(uri: _postUri));
}

/// The instance moderation state of the post at v7, and removeContent
/// applied.
void _stubAdminRemoval(MockCovesApiService api) {
  when(api.getModerationSubjectState(_postUri)).thenAnswer(
    (_) async => const ModerationSubjectState(
      subject: _postUri,
      version: 'v7',
      moderation: ModerationView(state: ModerationState.clear),
      recordState: ModerationRecordState.present,
      currentSubject: StrongRef(uri: _postUri, cid: 'cid-p1'),
    ),
  );
  when(
    api.removeContent(
      subject: anyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
      reason: anyNamed('reason'),
      privateNote: anyNamed('privateNote'),
    ),
  ).thenAnswer(
    (_) async => const ModerationMutationResult(
      outcome: ModerationMutationOutcome.applied,
      state: ModerationSubjectState(
        subject: _postUri,
        version: 'v8',
        moderation: ModerationView(state: ModerationState.removed),
        recordState: ModerationRecordState.present,
        currentSubject: StrongRef(uri: _postUri, cid: 'cid-p1'),
      ),
    ),
  );
}

/// The sheet's "Remove" confirm button.
Finder get _confirmButton => find.ancestor(
  of: find.descendant(of: _sheet, matching: find.text('Remove')),
  matching: find.bySubtype<ButtonStyleButton>(),
);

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

/// Pumps the card for [viewer], stamped with [sessionStamp] when given and
/// otherwise with the harness's current session key.
Future<MenuHarness> _pumpCard(
  WidgetTester tester,
  MenuViewer viewer, {
  Object? sessionStamp,
}) async {
  _mockPlatform(tester);
  final harness = MenuHarness.create(viewer);
  await tester.pumpWidget(
    MultiProvider(
      providers: harness.providers,
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: PostCard(
            post: menuPost(viewer),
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

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  testWidgets('B11 a community moderator sees one Remove row that opens the '
      'community removal sheet', (tester) async {
    await _pumpCard(tester, MenuViewer.communityModerator);
    await _openMenu(tester);

    final rows = openMenuRows(tester);
    expect(rows.where((row) => row == 'Remove'), hasLength(1), reason: '$rows');
    expect(rows, isNot(contains('Remove post')));

    await tester.tap(find.text('Remove'));
    await pumpFrames(tester);

    expect(find.text('Remove from community'), findsOneWidget);
    expect(
      find.text('This post will be removed from the community.'),
      findsOneWidget,
    );
    final positioned = <(double, String)>[];
    for (final label in _codeLabels) {
      final found = find.descendant(of: _sheet, matching: find.text(label));
      expect(found, findsOneWidget, reason: label);
      positioned.add((tester.getTopLeft(found).dy, label));
    }
    positioned.sort((a, b) => a.$1.compareTo(b.$1));
    expect([for (final (_, label) in positioned) label], _codeLabels);
    expect(find.textContaining('Act as'), findsNothing);
    expect(find.text('Message to the author (optional)'), findsOneWidget);
    expect(find.text('The author sees this message.'), findsOneWidget);

    expect(tester.widget<ButtonStyleButton>(_confirmButton).onPressed, isNull);
    await tester.tap(find.descendant(of: _sheet, matching: find.text('Spam')));
    await pumpFrames(tester);
    expect(
      tester.widget<ButtonStyleButton>(_confirmButton).onPressed,
      isNotNull,
    );
    await _finish(tester);
  });

  testWidgets('B11 Remove is offered only on a post stamped with the current '
      'session', (tester) async {
    final harness = await _pumpCard(tester, MenuViewer.communityModerator);
    await _openMenu(tester);
    // Control: the same post under the current session offers Remove.
    expect(find.text('Remove'), findsOneWidget);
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
              post: menuPost(MenuViewer.communityModerator),
              sessionStamp: Object(),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
    await _openMenu(tester);

    expect(find.text('Report post'), findsOneWidget);
    expect(find.text('Remove'), findsNothing);
    expect(find.text('Remove post'), findsNothing);
  });

  group('B9 an admin who also moderates the community', () {
    setUp(() => provideDummy<CommunityMutationResult>(_communityRemoved));

    testWidgets('B9a gets one Remove post that defaults to Act as Community '
        'and removes with community authority', (tester) async {
      final harness = await _pumpCard(
        tester,
        MenuViewer.adminAndCommunityModerator,
      );
      final api = harness.api;
      _answerRolesInGaming(api);
      _stubCommunityRemoval(api);
      _stubAdminRemoval(api);
      await _openMenu(tester);

      final rows = openMenuRows(tester);
      expect(
        rows.where((row) => row == 'Remove post'),
        hasLength(1),
        reason: '$rows',
      );
      expect(rows, isNot(contains('Remove')));

      await tester.tap(find.text('Remove post'));
      await pumpFrames(tester);

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(
        find.descendant(of: _sheet, matching: find.text('Act as')),
        findsOneWidget,
      );
      expect(_actingAuthority(tester).selected, {ActingAuthority.community});
      for (final label in _codeLabels) {
        expect(
          find.descendant(of: _sheet, matching: find.text(label)),
          findsOneWidget,
          reason: label,
        );
      }

      await tester.tap(
        find.descendant(of: _sheet, matching: find.text('Off topic')),
      );
      await pumpFrames(tester);
      await tester.tap(_confirmButton);
      await pumpFrames(tester);
      await pumpFrames(tester);

      verify(
        api.removePost(
          subjectUri: _postUri,
          code: anyNamed('code'),
          reason: anyNamed('reason'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).called(1);
      verifyNever(
        api.removeContent(
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
          reason: anyNamed('reason'),
          privateNote: anyNamed('privateNote'),
        ),
      );
      await _finish(tester);
    });

    testWidgets('B9b switching Act as to Coves admin shows the admin reasons '
        'and removes with instance authority', (tester) async {
      final harness = await _pumpCard(
        tester,
        MenuViewer.adminAndCommunityModerator,
      );
      final api = harness.api;
      _answerRolesInGaming(api);
      _stubCommunityRemoval(api);
      _stubAdminRemoval(api);
      await _openMenu(tester);
      await tester.tap(find.text('Remove post'));
      await pumpFrames(tester);

      final adminSegment = find.descendant(
        of: find.byType(SegmentedButton<ActingAuthority>),
        matching: find.text('Coves admin'),
      );
      expect(adminSegment, findsOneWidget, reason: 'the Coves admin segment');
      await tester.tap(adminSegment);
      await pumpFrames(tester);

      expect(_actingAuthority(tester).selected, {ActingAuthority.admin});
      for (final label in _adminReasonLabels) {
        expect(
          find.descendant(of: _sheet, matching: find.text(label)),
          findsOneWidget,
          reason: label,
        );
      }
      expect(
        find.descendant(of: _sheet, matching: find.text('Off topic')),
        findsNothing,
      );

      await tester.tap(
        find.descendant(of: _sheet, matching: find.text('Rule violation')),
      );
      await pumpFrames(tester);
      await tester.tap(_confirmButton);
      await pumpFrames(tester);
      await pumpFrames(tester);

      verify(
        api.removeContent(
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
          reason: anyNamed('reason'),
          privateNote: anyNamed('privateNote'),
        ),
      ).called(1);
      verifyNever(
        api.removePost(
          subjectUri: anyNamed('subjectUri'),
          code: anyNamed('code'),
          reason: anyNamed('reason'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      );
      await _finish(tester);
    });

    testWidgets('B10 while the role lookup is pending nothing is selected and '
        'confirm is disabled', (tester) async {
      final harness = await _pumpCard(
        tester,
        MenuViewer.adminAndCommunityModerator,
      );
      final api = harness.api;
      final roles = Completer<List<ActorRoleView>>();
      when(api.getActorRoles(menuAdminDid)).thenAnswer((_) => roles.future);
      await _openMenu(tester);
      await tester.tap(find.text('Remove post'));
      await pumpFrames(tester);

      expect(_actingAuthority(tester).selected, <ActingAuthority>{});
      expect(_confirmButton, findsOneWidget);
      expect(
        tester.widget<ButtonStyleButton>(_confirmButton).onPressed,
        isNull,
      );

      // A picked reason alone would enable confirm; the pending lookup
      // must still hold it disabled.
      await tester.tap(
        find.descendant(of: _sheet, matching: find.text('Off topic')),
      );
      await pumpFrames(tester);

      expect(_actingAuthority(tester).selected, <ActingAuthority>{});
      expect(
        tester.widget<ButtonStyleButton>(_confirmButton).onPressed,
        isNull,
        reason: 'confirm stays disabled until the role lookup settles',
      );

      roles.complete(const []);
      await _finish(tester);
    });

    testWidgets('B10 a failed role lookup selects Coves admin', (tester) async {
      final harness = await _pumpCard(
        tester,
        MenuViewer.adminAndCommunityModerator,
      );
      final api = harness.api;
      when(api.getActorRoles(menuAdminDid))
          .thenAnswer((_) async => throw ApiException('Unavailable'));
      await _openMenu(tester);
      await tester.tap(find.text('Remove post'));
      await pumpFrames(tester);

      expect(_actingAuthority(tester).selected, {ActingAuthority.admin});
      await _finish(tester);
    });
  });

  testWidgets('DoD 16 an open post menu closes when the feed scrolls', (
    tester,
  ) async {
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
                  post: menuPost(MenuViewer.communityModerator),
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
    expect(find.text('Report post'), findsOneWidget);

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

    // The card is still mounted, so only the scroll can have closed the menu.
    expect(feedController.offset, 40);
    expect(find.byTooltip('Post options'), findsOneWidget);
    expect(find.text('Report post'), findsNothing);
    expect(openMenuRows(tester), isEmpty);
  });
}
