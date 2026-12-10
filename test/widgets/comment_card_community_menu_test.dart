// The comment menu's community items follow the session the comment was
// loaded under, and an open comment menu closes when the thread scrolls.
import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_action.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/services/acting_authority.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/comment_detail_harness.dart';
import '../test_helpers/comment_removal_fixtures.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/test_mocks.dart';

const _moderatorDid = 'did:plc:moderator';

/// C live, carrying only the community `remove` token.
CommentView _communityRemovableTarget() => fixtureComment(
  uri: targetUri,
  authorDid: targetAuthorDid,
  text: targetText,
  parentUri: rootUri,
  communityCapabilities: const {CommunityModerationCapability.remove},
);

/// C removed by the community, carrying only the community `restore`
/// token.
CommentView _communityRestorableTarget() => serverRemovedTarget(
  restoreToken: false,
  communityCapabilities: const {CommunityModerationCapability.restore},
  moderation: removedBy(const [communityRemovalSource]),
);

/// C removed by the community, carrying the admin [capabilities] and the
/// community [communityCapabilities].
CommentView _removedPlaceholder({
  Set<ModerationCapability> capabilities = const {},
  Set<CommunityModerationCapability> communityCapabilities = const {},
}) => serverRemovedTarget(
  capabilities: capabilities,
  communityCapabilities: communityCapabilities,
  moderation: removedBy(const [communityRemovalSource]),
);

/// A community mutation on C settled at version 4.
const _communityMutation = CommunityMutationResult(
  uri: targetUri,
  version: 4,
  actionId: 'A1',
  alreadyApplied: false,
);

/// C removed and carrying the instance's own nsfw label, as the admin
/// Remove NSFW label sheet reads it.
const _removedLabelledState = ModerationSubjectState(
  subject: targetUri,
  version: 'v1',
  moderation: ModerationView(state: ModerationState.removed),
  recordState: ModerationRecordState.present,
  currentSubject: StrongRef(uri: targetUri, cid: targetCid),
  localLabels: [
    LocalLabel(
      value: 'nsfw',
      action: ModerationActionRef(
        serviceDid: localRemovalServiceDid,
        actionId: 'label-1',
      ),
    ),
  ],
);

final Finder _sheet = find.byType(BottomSheet);

Finder _inSheet(String text) =>
    find.descendant(of: _sheet, matching: find.text(text));

/// The sheet's button labelled [label].
Finder _sheetButton(String label) => find.ancestor(
  of: _inSheet(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);

/// Pumps [comment]'s card for the community moderator, stamped with the
/// current session or another one and with or without its parent post,
/// and lists the rows its open menu shows; empty when the card has no
/// "Comment options" trigger.
Future<List<String>> _openMenuRows(
  WidgetTester tester,
  MockCovesApiService api,
  CommentView comment, {
  required String name,
  required bool currentSession,
  bool hasParentPost = true,
}) async {
  final auth = FakeAuthProvider(
    signedInDid: _moderatorDid,
    signedInHandle: 'moderator.coves.test',
  );
  final authority = ViewerAuthorityProvider(
    apiService: api,
    authProvider: auth,
  );
  final blocks = BlockProvider(apiService: api, authProvider: auth);
  await tester.pump();
  final currentSessionKey = authority.sessionKey;
  expect(currentSessionKey, isNotNull, reason: name);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
        Provider<CovesApiService>.value(value: api),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<ViewerAuthorityProvider>.value(value: authority),
        ChangeNotifierProvider<VoteProvider>(
          create: (_) => FakeVoteProvider(auth),
        ),
        ChangeNotifierProvider<BlockProvider>.value(value: blocks),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: CommentCard(
            key: ValueKey(name),
            comment: comment,
            // Another session's stamp: any key other than the current one.
            sessionStamp: currentSession ? currentSessionKey : Object(),
            parentPost: hasParentPost ? removalPost().post : null,
            reloadAfterModeration: () async => true,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  var menu = const <String>[];
  final trigger = find.byTooltip('Comment options');
  if (trigger.evaluate().isNotEmpty) {
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    menu = openMenuRows(tester);
  }

  await tester.pumpWidget(const SizedBox.shrink());
  blocks.dispose();
  authority.dispose();
  auth.dispose();
  return menu;
}

void main() {
  late MockCovesApiService api;

  setUp(() {
    api = MockCovesApiService();
    // The viewer is a community moderator, not an instance admin.
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    when(api.getActorRoles(any)).thenAnswer((_) async => const []);
  });

  testWidgets('B7 community Remove and Restore are offered only on a comment '
      'loaded under the current session with a parent post', (tester) async {
    final rows = [
      (
        name: 'comment, current session',
        comment: _communityRemovableTarget(),
        verb: 'Remove',
        currentSession: true,
        hasParentPost: true,
      ),
      (
        name: 'comment, another session',
        comment: _communityRemovableTarget(),
        verb: 'Remove',
        currentSession: false,
        hasParentPost: true,
      ),
      (
        name: 'placeholder, current session',
        comment: _communityRestorableTarget(),
        verb: 'Restore',
        currentSession: true,
        hasParentPost: true,
      ),
      (
        name: 'placeholder, another session',
        comment: _communityRestorableTarget(),
        verb: 'Restore',
        currentSession: false,
        hasParentPost: true,
      ),
      // With no parent post the card knows no community to moderate in.
      (
        name: 'comment, no parent post',
        comment: _communityRemovableTarget(),
        verb: 'Remove',
        currentSession: true,
        hasParentPost: false,
      ),
      (
        name: 'placeholder, no parent post',
        comment: _communityRestorableTarget(),
        verb: 'Restore',
        currentSession: true,
        hasParentPost: false,
      ),
    ];

    // The number of menu items starting with the row's verb; 0 when the
    // card has no "Comment options" trigger.
    final observed = <String, int>{};
    for (final row in rows) {
      final menu = await _openMenuRows(
        tester,
        api,
        row.comment,
        name: row.name,
        currentSession: row.currentSession,
        hasParentPost: row.hasParentPost,
      );
      observed[row.name] = menu
          .where((label) => label.startsWith(row.verb))
          .length;
    }

    expect(observed, {
      'comment, current session': 1,
      'comment, another session': 0,
      'placeholder, current session': 1,
      'placeholder, another session': 0,
      'comment, no parent post': 0,
      'placeholder, no parent post': 0,
    });
  });

  testWidgets('B10 the community label rows follow the tokens and the '
      'session the comment was loaded under', (tester) async {
    CommentView target(Set<CommunityModerationCapability> tokens) =>
        fixtureComment(
          uri: targetUri,
          authorDid: targetAuthorDid,
          text: targetText,
          parentUri: rootUri,
          communityCapabilities: tokens,
        );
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
      final menu = await _openMenuRows(
        tester,
        api,
        target(row.tokens),
        name: row.name,
        currentSession: row.currentSession,
      );
      expect(menu, contains('Copy link'), reason: row.name);
      observed[row.name] = [
        for (final label in menu)
          if (label == 'Mark NSFW' || label == 'Remove NSFW label') label,
      ];
    }

    expect(observed, {
      'label, current session': ['Mark NSFW'],
      'retract-label, current session': ['Remove NSFW label'],
      'neither token, current session': <String>[],
      'label, another session': <String>[],
      'retract-label, another session': <String>[],
    });
  });

  group('B13 Remove NSFW label on a removed placeholder', () {
    setUp(() {
      provideDummy<CommunityMutationResult>(_communityMutation);
      when(api.getCommunityState(targetUri, community: anyNamed('community')))
          .thenAnswer(
            (_) async => const CommunityModerationState(
              community: removalCommunityDid,
              subject: targetUri,
              kind: CommunityModerationKind.comment,
              version: 3,
              commentRemoved: true,
            ),
          );
      when(
        api.retractCommunityContentLabel(
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer((_) async => _communityMutation);
      when(api.getModerationSubjectState(targetUri))
          .thenAnswer((_) async => _removedLabelledState);
      when(
        api.retractContentLabel(
          actionId: anyNamed('actionId'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
          reason: anyNamed('reason'),
          reviewedSubject: anyNamed('reviewedSubject'),
          privateNote: anyNamed('privateNote'),
        ),
      ).thenAnswer(
        (_) async => const ModerationMutationResult(
          outcome: ModerationMutationOutcome.applied,
          state: ModerationSubjectState(
            subject: targetUri,
            version: 'v2',
            moderation: ModerationView(state: ModerationState.removed),
            recordState: ModerationRecordState.present,
            currentSubject: StrongRef(uri: targetUri, cid: targetCid),
          ),
        ),
      );
    });

    /// Makes [viewerDid] a moderator of the parent post's community.
    void moderateCommunity(String viewerDid) {
      when(api.getActorRoles(viewerDid)).thenAnswer(
        (_) async => [
          ActorRoleView(
            community: removalCommunityDid,
            role: 'moderator',
            createdAt: DateTime.utc(2025),
          ),
        ],
      );
    }

    /// Opens the placeholder's menu, checks it holds Restore comment and
    /// Remove NSFW label, and taps Remove NSFW label.
    Future<void> tapRemoveLabel(WidgetTester tester) async {
      await tester.tap(commentOptionsOf(targetUri));
      await tester.pumpAndSettle();
      expect(openMenuRows(tester), ['Restore comment', 'Remove NSFW label']);
      await tester.tap(find.text('Remove NSFW label'));
      await tester.pumpAndSettle();
    }

    testWidgets('a community moderator holding {restore, retract-label} '
        "removes the community's label through its sheet", (tester) async {
      moderateCommunity(_moderatorDid);
      answerTargetVersionsInOrder(api, [
        _removedPlaceholder(
          communityCapabilities: const {
            CommunityModerationCapability.restore,
            CommunityModerationCapability.retractLabel,
          },
        ),
        // The re-read after the retraction: still removed, no label left
        // to retract.
        _removedPlaceholder(
          communityCapabilities: const {CommunityModerationCapability.restore},
        ),
      ]);
      final harness = CommentDetailHarness(api: api, viewerDid: _moderatorDid);
      try {
        await harness.pump(tester);

        await tapRemoveLabel(tester);

        expect(_inSheet('Act as'), findsNothing);
        await tester.tap(_sheetButton('Remove label'));
        await tester.pumpAndSettle();

        expect(
          find.text("The comment's NSFW label was removed."),
          findsOneWidget,
        );
        expect(
          find.text('Someone else already removed this comment.'),
          findsNothing,
        );
        await tester.tap(commentOptionsOf(targetUri));
        await tester.pumpAndSettle();
        expect(openMenuRows(tester), ['Restore comment']);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();

        final captured = verify(
          api.retractCommunityContentLabel(
            subject: captureAnyNamed('subject'),
            expectedVersion: captureAnyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
          ),
        ).captured;
        expect(captured, [targetUri, 3]);
        verifyNever(
          api.retractContentLabel(
            actionId: anyNamed('actionId'),
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
            reason: anyNamed('reason'),
            reviewedSubject: anyNamed('reviewedSubject'),
            privateNote: anyNamed('privateNote'),
          ),
        );
      } finally {
        await harness.dispose(tester);
      }
    });

    testWidgets('an instance admin holding {restore, retract-label} retracts '
        "the instance's label through the admin sheet", (tester) async {
      when(api.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: true));
      answerTargetVersionsInOrder(api, [
        _removedPlaceholder(
          capabilities: const {
            ModerationCapability.restore,
            ModerationCapability.retractLabel,
          },
        ),
        // The re-read after the retraction: still removed, no label left
        // to retract.
        _removedPlaceholder(capabilities: const {ModerationCapability.restore}),
      ]);
      final harness = CommentDetailHarness(api: api, viewerDid: adminDid);
      try {
        await harness.pump(tester);

        await tapRemoveLabel(tester);

        expect(_inSheet('Remove comment NSFW label'), findsOneWidget);
        expect(_inSheet('Act as'), findsNothing);
        await tester.tap(_sheetButton('Remove NSFW label'));
        await tester.pumpAndSettle();

        expect(find.text('Comment NSFW label retracted.'), findsOneWidget);
        expect(
          find.text('Someone else already removed this comment.'),
          findsNothing,
        );
        await tester.tap(commentOptionsOf(targetUri));
        await tester.pumpAndSettle();
        expect(openMenuRows(tester), ['Restore comment']);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();

        final actionId = verify(
          api.retractContentLabel(
            actionId: captureAnyNamed('actionId'),
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
            reason: anyNamed('reason'),
            reviewedSubject: anyNamed('reviewedSubject'),
            privateNote: anyNamed('privateNote'),
          ),
        ).captured.single;
        expect(actionId, 'label-1');
        verifyNever(
          api.retractCommunityContentLabel(
            subject: anyNamed('subject'),
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
          ),
        );
      } finally {
        await harness.dispose(tester);
      }
    });

    // The placeholder menu offers only Remove NSFW label among the label
    // changes, so it is the one admin label change reachable here.
    testWidgets('an admin Remove NSFW label from the placeholder that meets a '
        'StateConflict on the removed comment keeps the sheet open to '
        'confirm again', (tester) async {
      when(api.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: true));
      when(
        api.retractContentLabel(
          actionId: anyNamed('actionId'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
          reason: anyNamed('reason'),
          reviewedSubject: anyNamed('reviewedSubject'),
          privateNote: anyNamed('privateNote'),
        ),
      ).thenThrow(
        ApiException('Conflict', statusCode: 400, errorCode: 'StateConflict'),
      );
      answerTargetVersionsInOrder(api, [
        _removedPlaceholder(
          capabilities: const {
            ModerationCapability.restore,
            ModerationCapability.retractLabel,
          },
        ),
      ]);
      final harness = CommentDetailHarness(api: api, viewerDid: adminDid);
      try {
        await harness.pump(tester);

        await tapRemoveLabel(tester);
        await tester.tap(_sheetButton('Remove NSFW label'));
        await tester.pumpAndSettle();

        expect(
          _inSheet('Someone else acted on this first. Confirm again.'),
          findsOneWidget,
        );
        expect(
          find.text('Someone else already removed this comment.'),
          findsNothing,
        );
      } finally {
        await harness.dispose(tester);
      }
    });

    testWidgets('an admin who also moderates the community gets one row whose '
        'sheet offers Act as, defaulting to Community', (tester) async {
      when(api.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: true));
      moderateCommunity(adminDid);
      answerTargetVersionsInOrder(api, [
        _removedPlaceholder(
          capabilities: const {
            ModerationCapability.restore,
            ModerationCapability.retractLabel,
          },
          communityCapabilities: const {
            CommunityModerationCapability.restore,
            CommunityModerationCapability.retractLabel,
          },
        ),
      ]);
      final harness = CommentDetailHarness(api: api, viewerDid: adminDid);
      try {
        await harness.pump(tester);

        await tapRemoveLabel(tester);

        expect(_inSheet('Act as'), findsOneWidget);
        expect(
          tester
              .widget<SegmentedButton<ActingAuthority>>(
                find.descendant(
                  of: _sheet,
                  matching: find.byType(SegmentedButton<ActingAuthority>),
                ),
              )
              .selected,
          {ActingAuthority.community},
        );
      } finally {
        await harness.dispose(tester);
      }
    });
  });

  testWidgets('B8 an open comment menu closes when the thread scrolls', (
    tester,
  ) async {
    answerTargetVersionsInOrder(api, [_communityRemovableTarget()]);
    final harness = CommentDetailHarness(api: api, viewerDid: _moderatorDid);
    try {
      await harness.pump(tester, size: const Size(1080, 900));

      await tester.tap(commentOptionsOf(targetUri));
      await tester.pumpAndSettle();
      expect(find.text('Copy link'), findsOneWidget);

      // Scroll the thread with no pointer event, so only the scroll (not an
      // outside tap) can close the menu.
      final thread = tester.state<ScrollableState>(
        find
            .ancestor(
              of: commentCardOf(targetUri),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(thread.position.maxScrollExtent, greaterThanOrEqualTo(40));
      unawaited(
        thread.position.animateTo(
          40,
          duration: const Duration(milliseconds: 300),
          curve: Curves.linear,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      // The card is still mounted, so only the scroll can have closed the
      // menu.
      expect(thread.position.pixels, 40);
      expect(commentOptionsOf(targetUri), findsOneWidget);
      expect(find.text('Copy link'), findsNothing);
      expect(openMenuRows(tester), isEmpty);
    } finally {
      await harness.dispose(tester);
    }
  });
}
