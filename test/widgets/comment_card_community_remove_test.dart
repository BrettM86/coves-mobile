// A community moderator (not an instance admin) removes comment C from the
// post detail thread: C's "Comment options" offers the community Remove,
// whose sheet takes a removal code, and the confirmed removal turns C into
// the community placeholder in place, keeping its replies.
import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/comment_detail_harness.dart';
import '../test_helpers/comment_removal_fixtures.dart';
import '../test_helpers/test_mocks.dart';

const _moderatorDid = 'did:plc:moderator';

const _communityRemoved = CommunityMutationResult(
  uri: 'at://did:plc:community/social.coves.community.removal/r1',
  version: 4,
  actionId: 'A1',
  alreadyApplied: false,
);

final Finder _sheet = find.byType(BottomSheet);

Finder get _confirmButton => find.ancestor(
  of: find.descendant(of: _sheet, matching: find.text('Remove')),
  matching: find.bySubtype<ButtonStyleButton>(),
);

/// C carrying only the community `remove` token.
CommentView _communityRemovableTarget() => fixtureComment(
  uri: targetUri,
  authorDid: targetAuthorDid,
  text: targetText,
  parentUri: rootUri,
  communityCapabilities: const {CommunityModerationCapability.remove},
);

/// C as the server serves it once the community removed C.
CommentView _communityRemovedTarget() => serverRemovedTarget(
  restoreToken: false,
  moderation: removedBy(const [communityRemovalSource]),
);

/// [_communityRemovedTarget] carrying the community `restore` token.
CommentView _communityRestorableTarget() => serverRemovedTarget(
  restoreToken: false,
  communityCapabilities: const {CommunityModerationCapability.restore},
  moderation: removedBy(const [communityRemovalSource]),
);

void main() {
  late MockCovesApiService api;
  late CommentDetailHarness harness;

  setUp(() {
    provideDummy<CommunityMutationResult>(_communityRemoved);
    api = MockCovesApiService();
    // The viewer is not an instance admin.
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
    answerTargetVersionsInOrder(api, [
      _communityRemovableTarget(),
      _communityRemovedTarget(),
    ]);
    when(api.getCommunityState(targetUri)).thenAnswer(
      (_) async => const CommunityModerationState(
        community: removalCommunityDid,
        subject: targetUri,
        kind: CommunityModerationKind.comment,
        version: 3,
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
    ).thenAnswer((_) async => _communityRemoved);
  });

  testWidgets(
    'B4 a community moderator removes comment C: the community placeholder '
    'shows in place with its replies and the removal is confirmed',
    (tester) async {
      try {
        await harness.pump(tester);
        expect(find.text(targetText), findsOneWidget);
        final targetTop = tester.getTopLeft(commentCardOf(targetUri)).dy;

        await tester.tap(
          find.descendant(
            of: commentCardOf(targetUri),
            matching: find.byTooltip('Comment options'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Remove'), findsOneWidget);
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: _sheet, matching: find.text('Spam')),
        );
        await tester.pumpAndSettle();
        await tester.tap(_confirmButton);
        await tester.pumpAndSettle();

        expect(_sheet, findsNothing);
        expect(
          find.descendant(
            of: commentCardOf(targetUri),
            matching: find.text('[Removed by community moderator]'),
          ),
          findsOneWidget,
        );
        expect(find.text(targetText), findsNothing);
        expect(tester.getTopLeft(commentCardOf(targetUri)).dy, targetTop);
        for (final text in [
          'Reply C1',
          'Reply C2',
          'Root comment R',
          'Sibling comment S',
        ]) {
          expect(find.text(text), findsOneWidget, reason: text);
        }
        expect(
          find.text('Comment removed from the community.'),
          findsOneWidget,
        );
      } finally {
        await harness.dispose(tester);
      }
    },
  );

  testWidgets('a community moderator removes comment C: the placeholder offers '
      '"Restore comment" once the served removal carries the community '
      'restore token', (tester) async {
    answerTargetVersionsInOrder(api, [
      _communityRemovableTarget(),
      _communityRestorableTarget(),
    ]);
    try {
      await harness.pump(tester);

      await tester.tap(commentOptionsOf(targetUri));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: _sheet, matching: find.text('Spam')),
      );
      await tester.pumpAndSettle();
      await tester.tap(_confirmButton);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: commentCardOf(targetUri),
          matching: find.text('[Removed by community moderator]'),
        ),
        findsOneWidget,
      );

      await tester.tap(commentOptionsOf(targetUri));
      await tester.pumpAndSettle();
      expect(find.text('Restore comment'), findsOneWidget);
    } finally {
      await harness.dispose(tester);
    }
  });
}
