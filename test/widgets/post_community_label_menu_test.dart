// The post menu's community NSFW rows: a community moderator granted
// `label` marks the post NSFW with one tap (no sheet), and the server's
// re-read replaces the post in place on the card and on the post detail.
// A rate-limited tap opens the label sheet with a Retry that resends the
// same request. An admin who also moderates the community gets one row
// whose sheet asks which authority to act as. `retract-label` opens the
// community retract sheet. The rows follow the tokens and the session the
// post was loaded under.
import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/acting_authority.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/post_detail_loader_harness.dart';
import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/post_surface.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const _postUri = 'at://did:plc:alice/social.coves.community.post/p1';

/// The cid of the post as the card shows it.
const _shownCid = 'cid-C1';

const _shownTitle = 'Menu post';
const _rereadTitle = 'Menu post, as the server has it now';

const _markRow = 'Mark NSFW';
const _retractRow = 'Remove NSFW label';

const _labelState = CommunityModerationState(
  community: menuCommunityDid,
  subject: _postUri,
  kind: CommunityModerationKind.post,
  version: 3,
  postStatus: CommunityPostStatus.accepted,
);

CommunityMutationResult _mutation({bool alreadyApplied = false}) =>
    CommunityMutationResult(
      uri: _postUri,
      version: 4,
      actionId: 'A1',
      alreadyApplied: alreadyApplied,
    );

final Finder _sheet = find.byType(BottomSheet);

Finder _inSheet(String text) =>
    find.descendant(of: _sheet, matching: find.text(text));

/// The sheet's button labelled [label].
Finder _sheetButton(String label) => find.ancestor(
  of: _inSheet(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);

/// The menu fixture's post at [_shownCid], carrying exactly [moderation]
/// and [communityModeration] as its viewer tokens.
PostView _shownPost({
  Set<ModerationCapability> moderation = const {},
  Set<CommunityModerationCapability> communityModeration = const {},
}) => menuPost(
  MenuViewer.communityModerator,
  moderation: moderation,
  communityModeration: communityModeration,
).post.copyWith(cid: _shownCid);

/// The post as the server's re-read answers it: a new title, so a test can
/// see the re-read replace what is shown.
PostGetSuccess _reread(Set<CommunityModerationCapability> tokens) =>
    PostGetSuccess(
      _shownPost(communityModeration: tokens).copyWith(
        record: const PostRecord(title: _rereadTitle, content: 'Body'),
      ),
    );

void _mockPlatform(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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

/// The viewer holds a moderator role in !Gaming, the post's community.
void _answerRolesInGaming(MockCovesApiService api) {
  when(api.getActorRoles(any)).thenAnswer(
    (_) async => [
      ActorRoleView(
        community: menuCommunityDid,
        role: 'moderator',
        createdAt: DateTime.utc(2025),
      ),
    ],
  );
}

void _stubCommunityState(MockCovesApiService api) {
  when(api.getCommunityState(_postUri, community: anyNamed('community')))
      .thenAnswer((_) async => _labelState);
}

/// Answers labelCommunityContent with [answers] in order; the last answer
/// repeats.
void _answerCommunityLabel(
  MockCovesApiService api,
  List<Future<CommunityMutationResult> Function()> answers,
) {
  var sent = 0;
  when(
    api.labelCommunityContent(
      subject: anyNamed('subject'),
      cid: anyNamed('cid'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) {
    final answer = answers[sent < answers.length ? sent : answers.length - 1];
    sent++;
    return answer();
  });
}

/// Every labelCommunityContent sent, each as [subject, cid,
/// expectedVersion, idempotencyKey].
List<List<Object?>> _sentCommunityLabels(MockCovesApiService api) {
  final captured = verify(
    api.labelCommunityContent(
      subject: captureAnyNamed('subject'),
      cid: captureAnyNamed('cid'),
      expectedVersion: captureAnyNamed('expectedVersion'),
      idempotencyKey: captureAnyNamed('idempotencyKey'),
    ),
  ).captured;
  return [
    for (var i = 0; i < captured.length; i += 4) captured.sublist(i, i + 4),
  ];
}

void _verifyNoCommunityLabel(MockCovesApiService api) => verifyNever(
  api.labelCommunityContent(
    subject: anyNamed('subject'),
    cid: anyNamed('cid'),
    expectedVersion: anyNamed('expectedVersion'),
    idempotencyKey: anyNamed('idempotencyKey'),
  ),
);

void _verifyNoAdminLabel(MockCovesApiService api) => verifyNever(
  api.labelContent(
    subject: anyNamed('subject'),
    expectedVersion: anyNamed('expectedVersion'),
    idempotencyKey: anyNamed('idempotencyKey'),
    reason: anyNamed('reason'),
    privateNote: anyNamed('privateNote'),
  ),
);

/// The instance moderation state of the post at v7, and the admin label
/// applied.
void _stubAdminLabel(MockCovesApiService api) {
  const state = ModerationSubjectState(
    subject: _postUri,
    version: 'v7',
    moderation: ModerationView(state: ModerationState.clear),
    recordState: ModerationRecordState.present,
    currentSubject: StrongRef(uri: _postUri, cid: _shownCid),
  );
  when(api.getModerationSubjectState(_postUri)).thenAnswer((_) async => state);
  when(
    api.labelContent(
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
        moderation: ModerationView(
          state: ModerationState.clear,
          contentLabels: [ContentLabelView(value: 'nsfw')],
        ),
        recordState: ModerationRecordState.present,
        currentSubject: StrongRef(uri: _postUri, cid: _shownCid),
      ),
    ),
  );
}

/// Pumps a feed surface showing [post] for [viewer], which applies every
/// published replacement of the post in place. The card is stamped with
/// [sessionStamp] or, by default, the current session.
Future<MenuHarness> _pumpSurface(
  WidgetTester tester,
  MenuViewer viewer,
  PostView post, {
  Object? sessionStamp,
  Key? key,
}) async {
  _mockPlatform(tester, const Size(540, 1800));
  final harness = MenuHarness.create(viewer);
  _answerRolesInGaming(harness.api);
  await tester.pumpWidget(
    MultiProvider(
      providers: harness.providers,
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: PostSurface(
            key: key,
            initialPost: post,
            broadcast: harness.broadcast,
            sessionStamp: sessionStamp ?? harness.sessionStamp,
          ),
        ),
      ),
    ),
  );
  await pumpFrames(tester);
  return harness;
}

Future<void> _openCardMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Post options').first);
  await pumpFrames(tester);
}

/// Opens the card menu and taps its one [row].
Future<void> _tapCardRow(WidgetTester tester, String row) async {
  await _openCardMenu(tester);
  final rows = openMenuRows(tester);
  expect(rows.where((label) => label == row), hasLength(1), reason: '$rows');
  await tester.tap(find.text(row));
  await _settle(tester);
}

/// Lets a sent request, the re-read after it and the snackbar land.
Future<void> _settle(WidgetTester tester) async {
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

/// The cid and title of the post after its author edited it on the server.
const _editedCid = 'cid-C2';
const _editedTitle = 'Menu post, edited after it was opened';

const _contentChangedMessage =
    'This item was edited after you opened it. Review the current version, '
    'then confirm again.';
const _rereadFailedMessage =
    'This item was edited, and its current version could not be loaded. '
    'Close and try again.';

/// The community's answer for a post edited since it was shown.
ApiException _contentChanged() =>
    ApiException('Edited', statusCode: 400, errorCode: 'ContentChanged');

/// The edited post at [_editedCid] as the server's re-read answers it,
/// still carrying `label` (and [moderation]).
PostGetSuccess _editedReread({
  Set<ModerationCapability> moderation = const {},
}) => PostGetSuccess(
  _shownPost(
    moderation: moderation,
    communityModeration: {CommunityModerationCapability.label},
  ).copyWith(
    cid: _editedCid,
    record: const PostRecord(title: _editedTitle, content: 'Body'),
  ),
);

/// Answers getPost with [reads] in turn; the last one repeats.
void _answerPostReads(
  MockCovesApiService api,
  List<Future<PostGetResult> Function()> reads,
) {
  var calls = 0;
  when(api.getPost(_postUri)).thenAnswer((_) {
    final read = reads[calls < reads.length ? calls : reads.length - 1];
    calls++;
    return read();
  });
}

/// Answers getCommunityState for the post at [versions] in turn; the last
/// one repeats.
void _answerCommunityStateVersions(
  MockCovesApiService api,
  List<int> versions,
) {
  var calls = 0;
  when(api.getCommunityState(_postUri, community: anyNamed('community')))
      .thenAnswer((_) async {
        final version =
            versions[calls < versions.length ? calls : versions.length - 1];
        calls++;
        return CommunityModerationState(
          community: menuCommunityDid,
          subject: _postUri,
          kind: CommunityModerationKind.post,
          version: version,
          postStatus: CommunityPostStatus.accepted,
        );
      });
}

/// Closes the sheet if one is still open, as the system back gesture does.
Future<void> _closeSheetIfOpen(WidgetTester tester) async {
  if (_sheet.evaluate().isNotEmpty) {
    await tester.binding.handlePopRoute();
    await pumpFrames(tester);
  }
}

/// From the card with no sheet open: taps the one "Mark NSFW" row, keeps
/// Community in the Act-as sheet, confirms, and closes the sheet if it
/// stays open.
Future<void> _confirmCommunityMark(WidgetTester tester) async {
  await _closeSheetIfOpen(tester);
  await _tapCardRow(tester, _markRow);
  final control = find.descendant(
    of: _sheet,
    matching: find.byType(SegmentedButton<ActingAuthority>),
  );
  expect(control, findsOneWidget, reason: 'the Act-as sheet is open');
  await tester.tap(
    find.descendant(of: control, matching: find.text('Community')),
  );
  await pumpFrames(tester);
  await tester.tap(_sheetButton('Mark NSFW'));
  await _settle(tester);
}

void main() {
  setUp(() {
    provideDummy<PostGetResult>(const PostGetNotFound(_postUri));
    provideDummy<CommunityModerationState>(_labelState);
    provideDummy<CommunityMutationResult>(_mutation());
  });

  group('B6 a community moderator granted label marks the post NSFW with '
      'one tap', () {
    final rows = [
      (
        name: 'applied',
        alreadyApplied: false,
        rereadFails: false,
        message: 'Post marked NSFW by the community.',
        replaced: true,
      ),
      (
        name: 'already applied',
        alreadyApplied: true,
        rereadFails: false,
        message: 'This post was already marked NSFW by the community.',
        replaced: true,
      ),
      (
        name: 're-read fails',
        alreadyApplied: false,
        rereadFails: true,
        message: 'Post marked NSFW, but the view could not refresh.',
        replaced: false,
      ),
    ];
    for (final row in rows) {
      testWidgets('on the feed card: ${row.name}', (tester) async {
        final harness = await _pumpSurface(
          tester,
          MenuViewer.communityModerator,
          _shownPost(
            communityModeration: {CommunityModerationCapability.label},
          ),
        );
        final api = harness.api;
        _stubCommunityState(api);
        _answerCommunityLabel(api, [
          () async => _mutation(alreadyApplied: row.alreadyApplied),
        ]);
        if (row.rereadFails) {
          when(api.getPost(_postUri))
              .thenAnswer((_) async => throw ApiException('Unavailable'));
        } else {
          when(api.getPost(_postUri)).thenAnswer(
            (_) async => _reread({CommunityModerationCapability.retractLabel}),
          );
        }
        expect(find.text(_shownTitle), findsOneWidget);

        await _tapCardRow(tester, _markRow);

        expect(_sheet, findsNothing, reason: 'one tap opens no sheet');
        expect(_sentCommunityLabels(api), [
          [_postUri, _shownCid, 3, isNotEmpty],
        ]);
        expect(find.text(row.message), findsOneWidget);
        expect(
          find.text(_rereadTitle),
          row.replaced ? findsOneWidget : findsNothing,
        );
        expect(
          find.text(_shownTitle),
          row.replaced ? findsNothing : findsOneWidget,
        );
        await _finish(tester);
      });
    }

    testWidgets('on the post detail: the re-read replaces the detail post', (
      tester,
    ) async {
      _mockPlatform(tester, const Size(1080, 2400));
      final api = MockCovesApiService();
      when(api.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
      _answerRolesInGaming(api);
      stubNoComments(api);
      _stubCommunityState(api);
      _answerCommunityLabel(api, [() async => _mutation()]);
      answerPostGetsInOrder(api, _postUri, [
        PostGetSuccess(
          _shownPost(
            communityModeration: {CommunityModerationCapability.label},
          ),
        ),
        _reread({CommunityModerationCapability.retractLabel}),
      ]);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: menuModeratorDid,
      );
      final detail = find.byType(PostDetailScreen);
      expect(
        find.descendant(of: detail, matching: find.text(_shownTitle)),
        findsOneWidget,
      );
      expect(find.text(_rereadTitle), findsNothing);

      await tester.tap(
        find.descendant(of: detail, matching: find.byTooltip('More options')),
      );
      await pumpFrames(tester);
      final rows = openMenuRows(tester);
      expect(
        rows.where((label) => label == _markRow),
        hasLength(1),
        reason: '$rows',
      );
      await tester.tap(find.text(_markRow));
      await _settle(tester);

      expect(_sheet, findsNothing, reason: 'one tap opens no sheet');
      expect(_sentCommunityLabels(api), [
        [_postUri, _shownCid, 3, isNotEmpty],
      ]);
      expect(
        find.descendant(of: detail, matching: find.text(_rereadTitle)),
        findsOneWidget,
      );
      expect(find.text('Post marked NSFW by the community.'), findsOneWidget);
      await _finish(tester);
    });
  });

  testWidgets('B7 a rate-limited tap opens the label sheet whose Retry '
      'resends the same request and settles', (tester) async {
    final harness = await _pumpSurface(
      tester,
      MenuViewer.communityModerator,
      _shownPost(communityModeration: {CommunityModerationCapability.label}),
    );
    final api = harness.api;
    _stubCommunityState(api);
    _answerCommunityLabel(api, [
      () => Future.error(
        ApiException(
          'slow down',
          statusCode: 429,
          errorCode: 'RateLimitExceeded',
        ),
      ),
      () async => _mutation(),
    ]);
    when(api.getPost(_postUri)).thenAnswer(
      (_) async => _reread({CommunityModerationCapability.retractLabel}),
    );

    await _tapCardRow(tester, _markRow);

    expect(_sheet, findsOneWidget, reason: 'the label sheet opens');
    expect(_inSheet('Mark NSFW'), findsWidgets);
    expect(_inSheet('The community will mark this post NSFW.'), findsOneWidget);
    expect(
      _inSheet(
        'You have reached the NSFW label limit for now. Try again later.',
      ),
      findsOneWidget,
    );
    expect(_sheetButton('Retry'), findsOneWidget);

    await tester.tap(_sheetButton('Retry'));
    await _settle(tester);

    final sent = _sentCommunityLabels(api);
    expect(sent, hasLength(2), reason: '$sent');
    expect(sent[0], [_postUri, _shownCid, 3, isNotEmpty]);
    expect(sent[1], sent[0], reason: 'Retry resends the same key and cid');
    expect(_sheet, findsNothing);
    expect(find.text('Post marked NSFW by the community.'), findsOneWidget);
    await _finish(tester);
  });

  group('B8 an admin who also moderates the community and may label as '
      'both', () {
    Future<MenuHarness> pumpDualLabel(WidgetTester tester) async {
      final harness = await _pumpSurface(
        tester,
        MenuViewer.adminAndCommunityModerator,
        _shownPost(
          moderation: {ModerationCapability.label},
          communityModeration: {CommunityModerationCapability.label},
        ),
      );
      final api = harness.api;
      _stubCommunityState(api);
      _answerCommunityLabel(api, [() async => _mutation()]);
      _stubAdminLabel(api);
      when(api.getPost(_postUri)).thenAnswer(
        (_) async => _reread({CommunityModerationCapability.retractLabel}),
      );
      return harness;
    }

    Finder actingAuthorityControl() => find.descendant(
      of: _sheet,
      matching: find.byType(SegmentedButton<ActingAuthority>),
    );

    testWidgets('gets one Mark NSFW whose sheet acts as Community by default '
        'and labels with community authority', (tester) async {
      final api = (await pumpDualLabel(tester)).api;

      await _tapCardRow(tester, _markRow);

      expect(_sheet, findsOneWidget);
      expect(_inSheet('Act as'), findsOneWidget);
      expect(actingAuthorityControl(), findsOneWidget);
      expect(
        tester
            .widget<SegmentedButton<ActingAuthority>>(actingAuthorityControl())
            .selected,
        {ActingAuthority.community},
      );
      expect(
        _inSheet('The community will mark this post NSFW.'),
        findsOneWidget,
      );
      _verifyNoCommunityLabel(api);

      await tester.tap(_sheetButton('Mark NSFW'));
      await _settle(tester);

      expect(_sentCommunityLabels(api), [
        [_postUri, _shownCid, 3, isNotEmpty],
      ]);
      _verifyNoAdminLabel(api);
      await _finish(tester);
    });

    testWidgets('acting as Coves admin shows the admin label sheet and labels '
        'with instance authority', (tester) async {
      final api = (await pumpDualLabel(tester)).api;

      await _tapCardRow(tester, _markRow);

      final adminSegment = find.descendant(
        of: actingAuthorityControl(),
        matching: find.text('Coves admin'),
      );
      expect(adminSegment, findsOneWidget, reason: 'the Coves admin segment');
      await tester.tap(adminSegment);
      await pumpFrames(tester);

      expect(_inSheet('Mark post NSFW'), findsOneWidget);
      await tester.tap(_sheetButton('Mark NSFW'));
      await _settle(tester);

      final subject =
          verify(
                api.labelContent(
                  subject: captureAnyNamed('subject'),
                  expectedVersion: anyNamed('expectedVersion'),
                  idempotencyKey: anyNamed('idempotencyKey'),
                  reason: anyNamed('reason'),
                  privateNote: anyNamed('privateNote'),
                ),
              ).captured.single
              as StrongRef;
      expect(
        (uri: subject.uri, cid: subject.cid),
        (uri: _postUri, cid: _shownCid),
      );
      _verifyNoCommunityLabel(api);
      await _finish(tester);
    });
  });

  group('B9 Remove NSFW label with community authority', () {
    void stubRetraction(MockCovesApiService api) {
      _stubCommunityState(api);
      when(
        api.retractCommunityContentLabel(
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer((_) async => _mutation());
      when(
        api.getPost(_postUri),
      ).thenAnswer((_) async => _reread({CommunityModerationCapability.label}));
    }

    List<Object?> sentRetraction(MockCovesApiService api) => verify(
      api.retractCommunityContentLabel(
        subject: captureAnyNamed('subject'),
        expectedVersion: captureAnyNamed('expectedVersion'),
        idempotencyKey: captureAnyNamed('idempotencyKey'),
      ),
    ).captured;

    void expectRetractSheet() {
      expect(_inSheet('Remove NSFW label'), findsOneWidget);
      expect(
        _inSheet("The community's NSFW label will be removed from this post."),
        findsOneWidget,
      );
      expect(_sheetButton('Remove label'), findsOneWidget);
    }

    testWidgets('a community moderator confirms the retract sheet and the '
        're-read replaces the card', (tester) async {
      final harness = await _pumpSurface(
        tester,
        MenuViewer.communityModerator,
        _shownPost(
          communityModeration: {CommunityModerationCapability.retractLabel},
        ),
      );
      final api = harness.api;
      stubRetraction(api);

      await _tapCardRow(tester, _retractRow);

      expect(_sheet, findsOneWidget);
      expect(_inSheet('Act as'), findsNothing);
      expectRetractSheet();

      await tester.tap(_sheetButton('Remove label'));
      await _settle(tester);

      expect(sentRetraction(api), [_postUri, 3, isNotEmpty]);
      expect(_sheet, findsNothing);
      expect(find.text(_rereadTitle), findsOneWidget);
      expect(find.text(_shownTitle), findsNothing);
      expect(find.text("The post's NSFW label was removed."), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('an admin who also moderates the community gets one row whose '
        'sheet acts as Community and opens the retract sheet', (tester) async {
      final harness = await _pumpSurface(
        tester,
        MenuViewer.adminAndCommunityModerator,
        _shownPost(
          moderation: {ModerationCapability.retractLabel},
          communityModeration: {CommunityModerationCapability.retractLabel},
        ),
      );
      final api = harness.api;
      stubRetraction(api);

      await _tapCardRow(tester, _retractRow);

      expect(_sheet, findsOneWidget);
      expect(_inSheet('Act as'), findsOneWidget);
      final control = find.descendant(
        of: _sheet,
        matching: find.byType(SegmentedButton<ActingAuthority>),
      );
      expect(control, findsOneWidget);
      expect(
        tester.widget<SegmentedButton<ActingAuthority>>(control).selected,
        {ActingAuthority.community},
      );
      expectRetractSheet();

      await tester.tap(_sheetButton('Remove label'));
      await _settle(tester);

      expect(sentRetraction(api), [_postUri, 3, isNotEmpty]);
      await _finish(tester);
    });
  });

  testWidgets('B10 the community label rows follow the tokens and the session '
      'the post was loaded under', (tester) async {
    final rows = [
      (
        name: 'label, current session',
        tokens: {CommunityModerationCapability.label},
        currentSession: true,
      ),
      (
        name: 'retract-label, current session',
        tokens: {CommunityModerationCapability.retractLabel},
        currentSession: true,
      ),
      (
        name: 'neither token, current session',
        tokens: {CommunityModerationCapability.remove},
        currentSession: true,
      ),
      (
        name: 'label, another session',
        tokens: {CommunityModerationCapability.label},
        currentSession: false,
      ),
      (
        name: 'retract-label, another session',
        tokens: {CommunityModerationCapability.retractLabel},
        currentSession: false,
      ),
    ];

    // The community label rows each open menu shows, after a check that
    // the menu really is open.
    final observed = <String, List<String>>{};
    for (final row in rows) {
      await _pumpSurface(
        tester,
        MenuViewer.communityModerator,
        _shownPost(communityModeration: row.tokens),
        sessionStamp: row.currentSession ? null : Object(),
        key: ValueKey(row.name),
      );
      await _openCardMenu(tester);
      final menu = openMenuRows(tester);
      expect(menu, contains('Report post'), reason: row.name);
      observed[row.name] = [
        for (final label in menu)
          if (label == _markRow || label == _retractRow) label,
      ];
      await _finish(tester);
    }

    expect(observed, {
      'label, current session': [_markRow],
      'retract-label, current session': [_retractRow],
      'neither token, current session': <String>[],
      'label, another session': <String>[],
      'retract-label, another session': <String>[],
    });
  });

  group('B11 a ContentChanged answer shows the current version and the next '
      'confirmation labels it', () {
    testWidgets('one tap: the card shows the re-read post and the next tap '
        'sends its cid at a fresh state version with a new key', (
      tester,
    ) async {
      final harness = await _pumpSurface(
        tester,
        MenuViewer.communityModerator,
        _shownPost(communityModeration: {CommunityModerationCapability.label}),
      );
      final api = harness.api;
      _answerCommunityStateVersions(api, [3, 4]);
      _answerCommunityLabel(api, [
        () => Future.error(_contentChanged()),
        () async => _mutation(),
      ]);
      _answerPostReads(api, [() async => _editedReread()]);
      expect(find.text(_shownTitle), findsOneWidget);

      await _tapCardRow(tester, _markRow);

      expect(find.text(_editedTitle), findsOneWidget);
      expect(find.text(_shownTitle), findsNothing);
      expect(find.text(_contentChangedMessage), findsOneWidget);
      final first = _sentCommunityLabels(api);
      expect(first, [
        [_postUri, _shownCid, 3, isNotEmpty],
      ]);
      final firstKey = first.single[3];

      await _tapCardRow(tester, _markRow);

      // verify() consumed the first send: this capture holds only the
      // second.
      final second = _sentCommunityLabels(api);
      expect(second, [
        [_postUri, _editedCid, 4, isNotEmpty],
      ]);
      expect(second.single[3], isNot(firstKey));
      await _finish(tester);
    });

    testWidgets('Act-as Community: the sheet closes on the re-read post and '
        'the next confirmation sends its cid', (tester) async {
      final harness = await _pumpSurface(
        tester,
        MenuViewer.adminAndCommunityModerator,
        _shownPost(
          moderation: {ModerationCapability.label},
          communityModeration: {CommunityModerationCapability.label},
        ),
      );
      final api = harness.api;
      _stubAdminLabel(api);
      _answerCommunityStateVersions(api, [3, 4]);
      _answerCommunityLabel(api, [
        () => Future.error(_contentChanged()),
        () async => _mutation(),
      ]);
      _answerPostReads(api, [
        () async => _editedReread(moderation: {ModerationCapability.label}),
      ]);

      await _confirmCommunityMark(tester);

      expect(_sheet, findsNothing);
      expect(find.text(_editedTitle), findsOneWidget);
      expect(find.text(_shownTitle), findsNothing);
      expect(_sentCommunityLabels(api), [
        [_postUri, _shownCid, 3, isNotEmpty],
      ]);

      await _confirmCommunityMark(tester);

      expect(_sentCommunityLabels(api), [
        [_postUri, _editedCid, 4, isNotEmpty],
      ]);
      _verifyNoAdminLabel(api);
      await _finish(tester);
    });
  });

  group('B12 a ContentChanged answer whose re-read fails labels nothing '
      'until a re-read shows the current version', () {
    testWidgets('one tap', (tester) async {
      final harness = await _pumpSurface(
        tester,
        MenuViewer.communityModerator,
        _shownPost(communityModeration: {CommunityModerationCapability.label}),
      );
      final api = harness.api;
      _stubCommunityState(api);
      _answerCommunityLabel(api, [
        () => Future.error(_contentChanged()),
        () async => _mutation(),
      ]);
      _answerPostReads(api, [
        () async => throw ApiException('Unavailable', statusCode: 503),
        () async => _editedReread(),
      ]);

      await _tapCardRow(tester, _markRow);

      expect(find.text(_rereadFailedMessage), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.text(_shownTitle), findsOneWidget);
      expect(find.text(_editedTitle), findsNothing);
      expect(_sentCommunityLabels(api), [
        [_postUri, _shownCid, 3, isNotEmpty],
      ]);

      await _tapCardRow(tester, _markRow);

      _verifyNoCommunityLabel(api);
      expect(find.text(_editedTitle), findsOneWidget);
      expect(find.text(_shownTitle), findsNothing);

      await _tapCardRow(tester, _markRow);

      expect(_sentCommunityLabels(api), [
        [_postUri, _editedCid, 3, isNotEmpty],
      ]);
      await _finish(tester);
    });

    testWidgets('Act-as Community', (tester) async {
      final harness = await _pumpSurface(
        tester,
        MenuViewer.adminAndCommunityModerator,
        _shownPost(
          moderation: {ModerationCapability.label},
          communityModeration: {CommunityModerationCapability.label},
        ),
      );
      final api = harness.api;
      _stubAdminLabel(api);
      _stubCommunityState(api);
      _answerCommunityLabel(api, [
        () => Future.error(_contentChanged()),
        () async => _mutation(),
      ]);
      _answerPostReads(api, [
        () async => throw ApiException('Unavailable', statusCode: 503),
        () async => _editedReread(moderation: {ModerationCapability.label}),
      ]);

      await _confirmCommunityMark(tester);

      expect(find.text(_rereadFailedMessage), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.text(_shownTitle), findsOneWidget);
      expect(_sentCommunityLabels(api), [
        [_postUri, _shownCid, 3, isNotEmpty],
      ]);

      await _confirmCommunityMark(tester);

      _verifyNoCommunityLabel(api);
      expect(find.text(_editedTitle), findsOneWidget);
      expect(find.text(_shownTitle), findsNothing);

      await _confirmCommunityMark(tester);

      expect(_sentCommunityLabels(api), [
        [_postUri, _editedCid, 3, isNotEmpty],
      ]);
      _verifyNoAdminLabel(api);
      await _finish(tester);
    });
  });

  group('B13 a one-tap mark still in flight takes no second tap', () {
    testWidgets('a second tap before the first answer sends nothing more', (
      tester,
    ) async {
      final harness = await _pumpSurface(
        tester,
        MenuViewer.communityModerator,
        _shownPost(communityModeration: {CommunityModerationCapability.label}),
      );
      final api = harness.api;
      _stubCommunityState(api);
      final answer = Completer<CommunityMutationResult>();
      _answerCommunityLabel(api, [() => answer.future]);
      _answerPostReads(api, [
        () async => _reread({CommunityModerationCapability.label}),
      ]);

      await _tapCardRow(tester, _markRow);
      await _tapCardRow(tester, _markRow);

      expect(_sentCommunityLabels(api), [
        [_postUri, _shownCid, 3, isNotEmpty],
      ]);

      answer.complete(_mutation());
      await _settle(tester);

      _verifyNoCommunityLabel(api);
      expect(find.text(_rereadTitle), findsOneWidget);
      expect(find.text('Post marked NSFW by the community.'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('a tap while the ContentChanged re-read is out sends nothing', (
      tester,
    ) async {
      final harness = await _pumpSurface(
        tester,
        MenuViewer.communityModerator,
        _shownPost(communityModeration: {CommunityModerationCapability.label}),
      );
      final api = harness.api;
      _stubCommunityState(api);
      _answerCommunityLabel(api, [
        () => Future.error(_contentChanged()),
        () async => _mutation(),
      ]);
      final read = Completer<PostGetResult>();
      _answerPostReads(api, [() => read.future]);

      await _tapCardRow(tester, _markRow);

      expect(_sentCommunityLabels(api), [
        [_postUri, _shownCid, 3, isNotEmpty],
      ]);

      await _tapCardRow(tester, _markRow);

      _verifyNoCommunityLabel(api);

      read.complete(_editedReread());
      await _settle(tester);

      _verifyNoCommunityLabel(api);
      expect(find.text(_editedTitle), findsOneWidget);
      expect(find.text(_contentChangedMessage), findsOneWidget);
      await _finish(tester);
    });
  });
}
