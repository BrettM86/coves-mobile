// Restoring removed comment C from its placeholder with community authority:
// a viewer holding both authorities gets one Restore (and one Remove on a
// live comment) whose sheet asks who to act as, and a restore that leaves
// the other authority's removal in place says so and keeps the placeholder.
import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/services/acting_authority.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/comment_detail_harness.dart';
import '../test_helpers/comment_removal_fixtures.dart';
import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/test_mocks.dart';

const _moderatorDid = 'did:plc:moderator';

const _stillRemovedByAdmin =
    'Restored to the community, but it is still removed by a Coves admin.';
const _stillRemovedByCommunity =
    'Restored, but it is still removed by the community.';

const _removedCommunityState = CommunityModerationState(
  community: removalCommunityDid,
  subject: targetUri,
  kind: CommunityModerationKind.comment,
  version: 3,
  commentRemoved: true,
);

const _communityRestored = CommunityMutationResult(
  uri: targetUri,
  version: 4,
  actionId: 'A2',
  alreadyApplied: false,
);

final Finder _sheet = find.byType(BottomSheet);

final Finder _actingAuthority = find.byType(SegmentedButton<ActingAuthority>);

/// The sheet's confirm button labelled [label].
Finder _confirmButton(String label) => find.ancestor(
  of: find.descendant(of: _sheet, matching: find.text(label)),
  matching: find.bySubtype<ButtonStyleButton>(),
);

/// The sheet's Act-as selection; the control must be shown.
Set<ActingAuthority> _selectedAuthority(WidgetTester tester) {
  expect(
    find.descendant(of: _sheet, matching: find.text('Act as')),
    findsOneWidget,
    reason: 'the Act as control',
  );
  expect(find.descendant(of: _sheet, matching: _actingAuthority), findsOne);
  return tester
      .widget<SegmentedButton<ActingAuthority>>(_actingAuthority)
      .selected;
}

/// C removed by both a Coves admin and the community, as the placeholder
/// carrying [adminRestore] and [communityRestore].
CommentView _removedByBoth({
  required bool adminRestore,
  required bool communityRestore,
}) => serverRemovedTarget(
  restoreToken: adminRestore,
  communityCapabilities: communityRestore
      ? const {CommunityModerationCapability.restore}
      : const {},
  moderation: removedBy(const [instanceRemovalSource, communityRemovalSource]),
);

/// The viewer holds a moderator role in C's community.
void _answerRolesInCommunity(MockCovesApiService api, String viewerDid) {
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

/// An API for a viewer who is an instance admin when [admin]: the
/// community record of C is removed at version 3 and restoreComment is
/// applied; the instance state of C is removed and restoreContent is
/// applied.
MockCovesApiService _api({required bool admin}) {
  final api = MockCovesApiService();
  when(api.getViewerAuthority())
      .thenAnswer((_) async => ViewerAuthority(instanceAdmin: admin));
  when(api.getCommunityState(targetUri))
      .thenAnswer((_) async => _removedCommunityState);
  when(
    api.restoreComment(
      subjectUri: anyNamed('subjectUri'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) async => _communityRestored);
  when(api.getModerationSubjectState(targetUri))
      .thenAnswer((_) async => targetRemovedState());
  when(
    api.restoreContent(
      actionId: anyNamed('actionId'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
      reason: anyNamed('reason'),
      reviewedSubject: anyNamed('reviewedSubject'),
      privateNote: anyNamed('privateNote'),
    ),
  ).thenAnswer(
    (_) async => ModerationMutationResult.fromJson(restoreContentJson()),
  );
  return api;
}

/// Opens C's "Comment options" and returns the menu rows starting with
/// [verb] ("Remove" or "Restore").
Future<List<String>> _openTargetMenuRows(
  WidgetTester tester,
  String verb,
) async {
  expect(commentOptionsOf(targetUri), findsOneWidget);
  await tester.tap(commentOptionsOf(targetUri));
  await tester.pumpAndSettle();
  return [
    for (final row in openMenuRows(tester))
      if (row.startsWith(verb)) row,
  ];
}

const _restoredToCommunity = 'Comment restored to the community.';

const _restoredToCommunityNotRefreshed =
    "Comment restored to the community, but couldn't load the latest "
    'version. Try again.';

/// The thread as the server's first page serves it once C fell off that
/// page: [R, S], R's replies not loaded.
List<ThreadViewComment> _threadsWithoutTarget() => [
  ThreadViewComment(comment: liveRoot().comment),
  liveSibling(),
];

/// Counts the reads of C's own subtree answered by
/// [_answerThreadsAndSubtree].
class _SubtreeReads {
  int count = 0;
}

/// Answers getComments: the whole-thread loads serve [threads] in turn (the
/// last repeats; a null entry fails with an ApiException), and each read of
/// C's own subtree (parent rkey `c`) serves the next of [subtrees] (the
/// last repeats).
_SubtreeReads _answerThreadsAndSubtree(
  MockCovesApiService api, {
  required List<List<ThreadViewComment>?> threads,
  required List<CommentView> subtrees,
}) {
  final reads = _SubtreeReads();
  var threadLoads = 0;
  when(
    api.getComments(
      postUri: anyNamed('postUri'),
      sort: anyNamed('sort'),
      timeframe: anyNamed('timeframe'),
      depth: anyNamed('depth'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
      parentRkey: anyNamed('parentRkey'),
    ),
  ).thenAnswer((invocation) async {
    if (invocation.namedArguments[#parentRkey] == 'c') {
      final target =
          subtrees[reads.count < subtrees.length
              ? reads.count
              : subtrees.length - 1];
      reads.count++;
      return CommentsResponse(post: null, comments: [targetThreadOf(target)]);
    }
    final served =
        threads[threadLoads < threads.length
            ? threadLoads
            : threads.length - 1];
    threadLoads++;
    if (served == null) {
      throw ApiException('Comments are unavailable', statusCode: 503);
    }
    return CommentsResponse(post: null, comments: served);
  });
  return reads;
}

/// Restores C from its placeholder through the single Restore item of its
/// "Comment options", picking a reason first when [asAdmin], and lets the
/// restore, the reload and every catch-up follow-up land.
Future<void> _restoreFromPlaceholder(
  WidgetTester tester, {
  required bool asAdmin,
}) async {
  final items = await _openTargetMenuRows(tester, 'Restore');
  expect(items, hasLength(1), reason: '$items');
  await tester.tap(find.text(items.single));
  await tester.pumpAndSettle();
  expect(_sheet, findsOneWidget);
  expect(find.text('Act as'), findsNothing);
  if (asAdmin) {
    await tester.tap(
      find.descendant(of: _sheet, matching: find.text('Rule violation')),
    );
    await tester.pumpAndSettle();
  }
  await tester.tap(_confirmButton('Restore'));
  await tester.pump();
  await tester.pump();
  await tester.pump();
  for (final delay in const [300, 700, 1500]) {
    await tester.pump(Duration(milliseconds: delay));
    await tester.pump();
  }
  await tester.pumpAndSettle();
  expect(_sheet, findsNothing);
}

void main() {
  setUp(() {
    provideDummy<CommunityModerationState>(_removedCommunityState);
    provideDummy<CommunityMutationResult>(_communityRestored);
    provideDummy<ModerationSubjectState>(targetRemovedState());
    provideDummy<ModerationMutationResult>(
      ModerationMutationResult.fromJson(restoreContentJson()),
    );
  });

  group('B5 an admin who also holds community authority gets one merged '
      'item with Act as', () {
    for (final row in [
      (
        name: 'placeholder Restore, viewer moderates the community',
        verb: 'Restore',
        target: _removedByBoth(adminRestore: true, communityRestore: true),
        moderatesCommunity: true,
        expectedDefault: {ActingAuthority.community},
      ),
      (
        name: 'placeholder Restore, viewer does not moderate the community',
        verb: 'Restore',
        target: _removedByBoth(adminRestore: true, communityRestore: true),
        moderatesCommunity: false,
        expectedDefault: {ActingAuthority.admin},
      ),
      (
        name: 'comment Remove, viewer moderates the community',
        verb: 'Remove',
        target: fixtureComment(
          uri: targetUri,
          authorDid: targetAuthorDid,
          text: targetText,
          parentUri: rootUri,
          capabilities: const {ModerationCapability.remove},
          communityCapabilities: const {CommunityModerationCapability.remove},
        ),
        moderatesCommunity: true,
        expectedDefault: {ActingAuthority.community},
      ),
    ]) {
      testWidgets('B5 ${row.name}', (tester) async {
        final api = _api(admin: true);
        if (row.moderatesCommunity) {
          _answerRolesInCommunity(api, adminDid);
        } else {
          when(api.getActorRoles(adminDid)).thenAnswer((_) async => const []);
        }
        answerTargetVersionsInOrder(api, [row.target]);
        final harness = CommentDetailHarness(api: api, viewerDid: adminDid);
        try {
          await harness.pump(tester);

          final items = await _openTargetMenuRows(tester, row.verb);
          expect(items, hasLength(1), reason: '$items');

          await tester.tap(find.text(items.single));
          await tester.pumpAndSettle();

          expect(_sheet, findsOneWidget);
          expect(_selectedAuthority(tester), row.expectedDefault);
        } finally {
          await harness.dispose(tester);
        }
      });
    }
  });

  group('B6 a restore from the placeholder that leaves the other '
      "authority's removal", () {
    for (final row in [
      (
        name:
            '(a) as Community while a Coves admin removal remains, viewer '
            'also admin',
        admin: true,
        viewerDid: adminDid,
        actAs: ActingAuthority.community as ActingAuthority?,
        initial: _removedByBoth(adminRestore: true, communityRestore: true),
        rereads: [
          serverRemovedTarget(
            moderation: removedBy(const [instanceRemovalSource]),
          ),
        ],
        message: _stillRemovedByAdmin as String?,
        placeholder: '[Removed by server admin]' as String?,
      ),
      (
        name:
            '(a2) as Community while a Coves admin removal remains, viewer '
            'community moderator only',
        admin: false,
        viewerDid: _moderatorDid,
        actAs: null,
        initial: _removedByBoth(adminRestore: false, communityRestore: true),
        rereads: [
          serverRemovedTarget(
            restoreToken: false,
            moderation: removedBy(const [instanceRemovalSource]),
          ),
        ],
        message: _stillRemovedByAdmin,
        placeholder: '[Removed by server admin]',
      ),
      (
        name:
            '(b) as Coves admin while every re-read is still removed by the '
            'community, viewer also community moderator',
        admin: true,
        viewerDid: adminDid,
        actAs: ActingAuthority.admin,
        initial: _removedByBoth(adminRestore: true, communityRestore: true),
        rereads: [
          serverRemovedTarget(
            restoreToken: false,
            communityCapabilities: const {
              CommunityModerationCapability.restore,
            },
            moderation: removedBy(const [communityRemovalSource]),
          ),
        ],
        message: _stillRemovedByCommunity,
        placeholder: '[Removed by community moderator]',
      ),
      (
        name:
            '(b2) as Coves admin while every re-read is still removed by the '
            'community, viewer admin only',
        admin: true,
        viewerDid: adminDid,
        actAs: null,
        initial: _removedByBoth(adminRestore: true, communityRestore: false),
        rereads: [
          serverRemovedTarget(
            restoreToken: false,
            moderation: removedBy(const [communityRemovalSource]),
          ),
        ],
        message: _stillRemovedByCommunity,
        placeholder: '[Removed by community moderator]',
      ),
      (
        name:
            '(c) as Coves admin, the community record clears on the 300 ms '
            'follow-up',
        admin: true,
        viewerDid: adminDid,
        actAs: ActingAuthority.admin,
        initial: _removedByBoth(adminRestore: true, communityRestore: true),
        rereads: [
          serverRemovedTarget(
            restoreToken: false,
            moderation: removedBy(const [communityRemovalSource]),
          ),
          liveTarget().comment,
        ],
        message: null,
        placeholder: null,
      ),
    ]) {
      testWidgets('B6 ${row.name}', (tester) async {
        final api = _api(admin: row.admin);
        _answerRolesInCommunity(api, row.viewerDid);
        answerTargetVersionsInOrder(api, [row.initial, ...row.rereads]);
        final harness = CommentDetailHarness(
          api: api,
          viewerDid: row.viewerDid,
        );
        try {
          await harness.pump(tester);
          expect(
            find.descendant(
              of: commentCardOf(targetUri),
              matching: find.text('[Removed by server admin]'),
            ),
            findsOneWidget,
          );

          final items = await _openTargetMenuRows(tester, 'Restore');
          expect(items, hasLength(1), reason: '$items');
          await tester.tap(find.text(items.single));
          await tester.pumpAndSettle();
          expect(_sheet, findsOneWidget);

          final actAs = row.actAs;
          if (actAs != null) {
            expect(_selectedAuthority(tester), isNotEmpty);
            await tester.tap(
              find.descendant(
                of: _actingAuthority,
                matching: find.text(
                  actAs == ActingAuthority.community
                      ? 'Community'
                      : 'Coves admin',
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(_selectedAuthority(tester), {actAs});
          } else {
            expect(find.text('Act as'), findsNothing);
          }
          final asAdmin = row.admin && row.actAs != ActingAuthority.community;
          if (asAdmin) {
            await tester.tap(
              find.descendant(
                of: _sheet,
                matching: find.text('Rule violation'),
              ),
            );
            await tester.pumpAndSettle();
          }

          await tester.tap(_confirmButton('Restore'));
          // Let the restore, the re-read and each catch-up follow-up land
          // on the fake clock, checking no message shows early.
          await tester.pump();
          await tester.pump();
          await tester.pump();
          for (final delay in const [300, 700, 1500]) {
            if (row.message != _stillRemovedByAdmin) {
              expect(find.text(_stillRemovedByCommunity), findsNothing);
            }
            await tester.pump(Duration(milliseconds: delay));
            await tester.pump();
          }
          await tester.pumpAndSettle();

          expect(_sheet, findsNothing);
          final message = row.message;
          final placeholder = row.placeholder;
          if (message != null && placeholder != null) {
            expect(find.text(message), findsOneWidget);
            expect(
              find.descendant(
                of: commentCardOf(targetUri),
                matching: find.text(placeholder),
              ),
              findsOneWidget,
            );
            expect(find.text(targetText), findsNothing);
          } else {
            expect(
              find.descendant(
                of: commentCardOf(targetUri),
                matching: find.text(targetText),
              ),
              findsOneWidget,
            );
            expect(find.text('[Removed by server admin]'), findsNothing);
            expect(find.text('[Removed by community moderator]'), findsNothing);
            expect(find.text(_stillRemovedByCommunity), findsNothing);
            expect(find.text(_stillRemovedByAdmin), findsNothing);
          }
          expect(find.text(reply1Text), findsOneWidget);
          expect(find.text(reply2Text), findsOneWidget);
        } finally {
          await harness.dispose(tester);
        }
      });
    }
  });

  group('B6 a restore whose reload no longer holds C on its first page '
      'reads C itself back', () {
    for (final row in [
      (
        name:
            'as Community while a Coves admin removal remains says it is '
            'still removed by a Coves admin',
        admin: false,
        viewerDid: _moderatorDid,
        initial: _removedByBoth(adminRestore: false, communityRestore: true),
        subtrees: [
          serverRemovedTarget(
            restoreToken: false,
            moderation: removedBy(const [instanceRemovalSource]),
          ),
        ],
        message: _stillRemovedByAdmin,
        absent: _restoredToCommunity,
        subtreeReads: 1,
      ),
      (
        name:
            'as Coves admin while every re-read is still removed by the '
            'community says so',
        admin: true,
        viewerDid: adminDid,
        initial: _removedByBoth(adminRestore: true, communityRestore: false),
        subtrees: [
          serverRemovedTarget(
            restoreToken: false,
            moderation: removedBy(const [communityRemovalSource]),
          ),
        ],
        message: _stillRemovedByCommunity,
        absent: 'Comment restored',
        subtreeReads: 4,
      ),
      (
        name:
            'as Coves admin, the community record clears on the 300 ms '
            'follow-up',
        admin: true,
        viewerDid: adminDid,
        initial: _removedByBoth(adminRestore: true, communityRestore: false),
        subtrees: [
          serverRemovedTarget(
            restoreToken: false,
            moderation: removedBy(const [communityRemovalSource]),
          ),
          liveTarget().comment,
        ],
        message: 'Comment restored',
        absent: _stillRemovedByCommunity,
        subtreeReads: 2,
      ),
    ]) {
      testWidgets('B6 off the first page, ${row.name}', (tester) async {
        final api = _api(admin: row.admin);
        _answerRolesInCommunity(api, row.viewerDid);
        final reads = _answerThreadsAndSubtree(
          api,
          threads: [threadsWithTarget(row.initial), _threadsWithoutTarget()],
          subtrees: row.subtrees,
        );
        final harness = CommentDetailHarness(
          api: api,
          viewerDid: row.viewerDid,
        );
        try {
          await harness.pump(tester);

          await _restoreFromPlaceholder(tester, asAdmin: row.admin);

          expect(find.text(row.message), findsOneWidget);
          expect(find.text(row.absent), findsNothing);
          expect(reads.count, row.subtreeReads);
        } finally {
          await harness.dispose(tester);
        }
      });
    }
  });

  group('B6 a community moderator restores a comment they removed in this '
      'session', () {
    for (final row in [
      (
        name:
            'while a Coves admin removal remains keeps the removal and says '
            'so',
        reload: threadsWithTarget(
          serverRemovedTarget(
            restoreToken: false,
            moderation: removedBy(const [instanceRemovalSource]),
          ),
        ) as List<ThreadViewComment>?,
        message: _stillRemovedByAdmin,
        placeholder: '[Removed by server admin]' as String?,
        removalKept: true,
      ),
      (
        name: 'whose reload fails keeps the removal and says so',
        reload: null,
        message: _restoredToCommunityNotRefreshed,
        placeholder: '[Removed by community moderator]',
        removalKept: true,
      ),
      (
        name: 'removed only by the community shows the comment again',
        reload: threadsWithTarget(liveTarget().comment),
        message: _restoredToCommunity,
        placeholder: null,
        removalKept: false,
      ),
    ]) {
      testWidgets('B6 in session, ${row.name}', (tester) async {
        final api = _api(admin: false);
        _answerRolesInCommunity(api, _moderatorDid);
        var removed = false;
        when(api.getCommunityState(targetUri)).thenAnswer(
          (_) async => removed
              ? _removedCommunityState
              : const CommunityModerationState(
                  community: removalCommunityDid,
                  subject: targetUri,
                  kind: CommunityModerationKind.comment,
                  version: 2,
                  commentRemoved: false,
                ),
        );
        when(
          api.removeComment(
            subjectUri: anyNamed('subjectUri'),
            code: anyNamed('code'),
            reason: anyNamed('reason'),
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
          ),
        ).thenAnswer((_) async {
          removed = true;
          return const CommunityMutationResult(
            uri: 'at://did:plc:community/social.coves.community.removal/r1',
            version: 3,
            actionId: 'A1',
            alreadyApplied: false,
          );
        });
        _answerThreadsAndSubtree(
          api,
          threads: [
            threadsWithTarget(
              fixtureComment(
                uri: targetUri,
                authorDid: targetAuthorDid,
                text: targetText,
                parentUri: rootUri,
                communityCapabilities: const {
                  CommunityModerationCapability.remove,
                },
              ),
            ),
            row.reload,
          ],
          // The read-back after the removal serves the community's
          // placeholder offering restore.
          subtrees: [
            serverRemovedTarget(
              restoreToken: false,
              communityCapabilities: const {
                CommunityModerationCapability.restore,
              },
              moderation: removedBy(const [communityRemovalSource]),
            ),
          ],
        );
        final harness = CommentDetailHarness(
          api: api,
          viewerDid: _moderatorDid,
        );
        try {
          await harness.pump(tester);

          final removeItems = await _openTargetMenuRows(tester, 'Remove');
          expect(removeItems, hasLength(1), reason: '$removeItems');
          await tester.tap(find.text(removeItems.single));
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(of: _sheet, matching: find.text('Spam')),
          );
          await tester.pumpAndSettle();
          await tester.tap(_confirmButton('Remove'));
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: commentCardOf(targetUri),
              matching: find.text('[Removed by community moderator]'),
            ),
            findsOneWidget,
          );

          await _restoreFromPlaceholder(tester, asAdmin: false);

          expect(find.text(row.message), findsOneWidget);
          final placeholder = row.placeholder;
          if (placeholder != null) {
            expect(
              find.descendant(
                of: commentCardOf(targetUri),
                matching: find.text(placeholder),
              ),
              findsOneWidget,
            );
            expect(find.text(targetText), findsNothing);
          } else {
            expect(
              find.descendant(
                of: commentCardOf(targetUri),
                matching: find.text(targetText),
              ),
              findsOneWidget,
            );
          }
          // A snapshot taken before the removal (a focused thread's
          // ancestor row) is still masked only while the removal is kept.
          final provider = harness.cache.peekProvider(removalPostUri)!;
          expect(
            provider.applyRemovalOverlay(liveTarget()).comment.isDeleted,
            row.removalKept,
          );
        } finally {
          await harness.dispose(tester);
        }
      });
    }
  });
}
