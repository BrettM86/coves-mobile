// The comment menu's community "Mark NSFW" and "Remove NSFW label" on the
// post detail thread: a community moderator granted `label` marks comment C
// with one tap, one granted `retract-label` removes the community's label
// through its sheet, an edit of C since it was shown is answered by
// re-reading the thread before anything more is labelled, and a viewer who
// is also an instance admin picks the authority in Act as, defaulting to the
// community of C's parent post.
import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/services/acting_authority.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/comment_detail_harness.dart';
import '../test_helpers/comment_removal_fixtures.dart';
import '../test_helpers/test_mocks.dart';

const _moderatorDid = 'did:plc:moderator';

/// C's cid and content as the card first shows it, and after its author
/// edited it on the server.
const _shownCid = 'cid-comment-C1';
const _shownText = 'Comment C as first shown';
const _editedCid = 'cid-comment-C2';
const _editedText = 'Comment C, edited after it was opened';

const _rereadFailedMessage =
    'This item was edited, and its current version could not be loaded. '
    'Close and try again.';

const _labelled = CommunityMutationResult(
  uri: targetUri,
  version: 4,
  actionId: 'A1',
  alreadyApplied: false,
);

/// C at [cid] with [text], carrying only the community `label` token.
CommentView _labellableTarget(String cid, String text) => fixtureComment(
  uri: targetUri,
  authorDid: targetAuthorDid,
  text: text,
  parentUri: rootUri,
  cid: cid,
  communityCapabilities: const {CommunityModerationCapability.label},
);

/// C's content as the thread re-read after a label change serves it.
const _rereadText = 'Comment C as re-read after the label change';

/// C at [_shownCid] with [_shownText] carrying the community
/// [communityCapabilities] and the admin [capabilities].
CommentView _shownTarget({
  Set<CommunityModerationCapability> communityCapabilities = const {},
  Set<ModerationCapability> capabilities = const {},
}) => fixtureComment(
  uri: targetUri,
  authorDid: targetAuthorDid,
  text: _shownText,
  parentUri: rootUri,
  cid: _shownCid,
  capabilities: capabilities,
  communityCapabilities: communityCapabilities,
);

/// C as the thread re-read after a label change serves it.
CommentView _rereadTarget() => fixtureComment(
  uri: targetUri,
  authorDid: targetAuthorDid,
  text: _rereadText,
  parentUri: rootUri,
  cid: _shownCid,
);

final Finder _sheet = find.byType(BottomSheet);

/// The sheet's button labelled [label].
Finder _sheetButton(String label) => find.ancestor(
  of: find.descendant(of: _sheet, matching: find.text(label)),
  matching: find.bySubtype<ButtonStyleButton>(),
);

Finder _inSheet(String text) =>
    find.descendant(of: _sheet, matching: find.text(text));

Finder _onTarget(String text) =>
    find.descendant(of: commentCardOf(targetUri), matching: find.text(text));

/// Every labelCommunityContent not yet verified, each as [subject, cid,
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

void main() {
  late MockCovesApiService api;
  late CommentDetailHarness harness;

  setUp(() {
    provideDummy<CommunityMutationResult>(_labelled);
    api = MockCovesApiService();
    // The viewer is a community moderator, not an instance admin.
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    when(api.getActorRoles(_moderatorDid)).thenAnswer(
      (_) async => [
        ActorRoleView(
          community: removalCommunityDid,
          role: 'moderator',
          createdAt: DateTime.utc(2025),
        ),
      ],
    );
    harness = CommentDetailHarness(api: api, viewerDid: _moderatorDid);
    when(api.getCommunityState(targetUri, community: anyNamed('community')))
        .thenAnswer(
          (_) async => const CommunityModerationState(
            community: removalCommunityDid,
            subject: targetUri,
            kind: CommunityModerationKind.comment,
            version: 3,
            commentRemoved: false,
          ),
        );
    var sent = 0;
    when(
      api.labelCommunityContent(
        subject: anyNamed('subject'),
        cid: anyNamed('cid'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) async {
      if (sent++ == 0) {
        throw ApiException(
          'Edited',
          statusCode: 400,
          errorCode: 'ContentChanged',
        );
      }
      return _labelled;
    });
  });

  Future<void> tapMarkNsfw(WidgetTester tester) async {
    await tester.tap(commentOptionsOf(targetUri));
    await tester.pumpAndSettle();
    final mark = find.text('Mark NSFW');
    expect(mark, findsOneWidget, reason: 'the community Mark NSFW row');
    await tester.tap(mark);
    await tester.pumpAndSettle();
  }

  testWidgets('B12 a ContentChanged answer whose thread re-read fails labels '
      'nothing until a re-read shows the current comment', (tester) async {
    answerTargetReadsInOrder(api, [
      () async => _labellableTarget(_shownCid, _shownText),
      () async => throw ApiException('Unavailable', statusCode: 503),
      () async => _labellableTarget(_editedCid, _editedText),
    ]);
    try {
      await harness.pump(tester);
      expect(_onTarget(_shownText), findsOneWidget);

      await tapMarkNsfw(tester);

      expect(find.text(_rereadFailedMessage), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(_onTarget(_shownText), findsOneWidget);
      expect(_onTarget(_editedText), findsNothing);
      expect(_sentCommunityLabels(api), [
        [targetUri, _shownCid, 3, isNotEmpty],
      ]);

      await tapMarkNsfw(tester);

      verifyNever(
        api.labelCommunityContent(
          subject: anyNamed('subject'),
          cid: anyNamed('cid'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      );
      expect(_onTarget(_editedText), findsOneWidget);
      expect(_onTarget(_shownText), findsNothing);

      await tapMarkNsfw(tester);

      expect(_sentCommunityLabels(api), [
        [targetUri, _editedCid, 3, isNotEmpty],
      ]);
    } finally {
      await harness.dispose(tester);
    }
  });

  /// Opens C's menu and taps its single [row].
  Future<void> tapTargetRow(WidgetTester tester, String row) async {
    await tester.tap(commentOptionsOf(targetUri));
    await tester.pumpAndSettle();
    expect(find.text(row), findsOneWidget, reason: 'one $row row');
    await tester.tap(find.text(row));
    await tester.pumpAndSettle();
  }

  testWidgets('B13 a community moderator marks a comment NSFW with one tap: '
      "labelContent carries C's uri and cid, C is re-read in place and the "
      'snackbar says the community marked it', (tester) async {
    answerTargetVersionsInOrder(api, [
      _shownTarget(
        communityCapabilities: const {CommunityModerationCapability.label},
      ),
      _rereadTarget(),
    ]);
    when(
      api.labelCommunityContent(
        subject: anyNamed('subject'),
        cid: anyNamed('cid'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) async => _labelled);
    try {
      await harness.pump(tester);
      expect(_onTarget(_shownText), findsOneWidget);

      await tapTargetRow(tester, 'Mark NSFW');

      expect(_sheet, findsNothing, reason: 'one tap, no sheet');
      expect(_sentCommunityLabels(api), [
        [targetUri, _shownCid, 3, isNotEmpty],
      ]);
      expect(
        find.text('Comment marked NSFW by the community.'),
        findsOneWidget,
      );
      expect(_onTarget(_rereadText), findsOneWidget);
      expect(_onTarget(_shownText), findsNothing);
    } finally {
      await harness.dispose(tester);
    }
  });

  testWidgets("B13 a community moderator removes the community's NSFW label "
      'from a comment through its sheet, and C is re-read in place', (
    tester,
  ) async {
    answerTargetVersionsInOrder(api, [
      _shownTarget(
        communityCapabilities: const {
          CommunityModerationCapability.retractLabel,
        },
      ),
      _rereadTarget(),
    ]);
    when(
      api.retractCommunityContentLabel(
        subject: anyNamed('subject'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) async => _labelled);
    try {
      await harness.pump(tester);
      expect(_onTarget(_shownText), findsOneWidget);

      await tapTargetRow(tester, 'Remove NSFW label');

      expect(_sheet, findsOneWidget);
      expect(_inSheet('Remove NSFW label'), findsOneWidget);
      expect(
        _inSheet(
          "The community's NSFW label will be removed from this comment.",
        ),
        findsOneWidget,
      );
      await tester.tap(_sheetButton('Remove label'));
      await tester.pumpAndSettle();

      final captured = verify(
        api.retractCommunityContentLabel(
          subject: captureAnyNamed('subject'),
          expectedVersion: captureAnyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).captured;
      expect(captured, [targetUri, 3]);
      expect(_sheet, findsNothing);
      expect(
        find.text("The comment's NSFW label was removed."),
        findsOneWidget,
      );
      expect(_onTarget(_rereadText), findsOneWidget);
      expect(_onTarget(_shownText), findsNothing);
    } finally {
      await harness.dispose(tester);
    }
  });

  testWidgets('B13 an admin who moderates the community of the parent post '
      'gets one Mark NSFW row on a comment; Act as defaults to Community and '
      'confirming sends the community label, not the admin one', (
    tester,
  ) async {
    // The comment author (did:plc:commenter), the post author
    // (did:plc:postauthor) and the community (removalCommunityDid) are
    // distinct; the viewer holds a role only in the parent post's
    // community, so a Community default proves that community is used.
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: true));
    when(api.getActorRoles(adminDid)).thenAnswer(
      (_) async => [
        ActorRoleView(
          community: removalCommunityDid,
          role: 'moderator',
          createdAt: DateTime.utc(2025),
        ),
      ],
    );
    answerTargetVersionsInOrder(api, [
      _shownTarget(
        capabilities: const {ModerationCapability.label},
        communityCapabilities: const {CommunityModerationCapability.label},
      ),
      _rereadTarget(),
    ]);
    when(
      api.labelCommunityContent(
        subject: anyNamed('subject'),
        cid: anyNamed('cid'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) async => _labelled);
    // The harness from setUp belongs to the community moderator; this
    // viewer is the admin.
    await harness.dispose(tester);
    final adminHarness = CommentDetailHarness(api: api, viewerDid: adminDid);
    try {
      await adminHarness.pump(tester);

      await tapTargetRow(tester, 'Mark NSFW');

      expect(_sheet, findsOneWidget);
      expect(_inSheet('Act as'), findsOneWidget, reason: 'the Act as control');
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
      expect(
        _inSheet('The community will mark this comment NSFW.'),
        findsOneWidget,
      );
      await tester.tap(_sheetButton('Mark NSFW'));
      await tester.pumpAndSettle();

      expect(_sentCommunityLabels(api), [
        [targetUri, _shownCid, 3, isNotEmpty],
      ]);
      verifyNever(
        api.labelContent(
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
          reason: anyNamed('reason'),
          privateNote: anyNamed('privateNote'),
        ),
      );
      expect(_sheet, findsNothing);
      expect(
        find.text('Comment marked NSFW by the community.'),
        findsOneWidget,
      );
    } finally {
      await adminHarness.dispose(tester);
    }
  });
}
