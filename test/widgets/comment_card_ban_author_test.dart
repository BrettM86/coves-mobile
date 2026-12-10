// A community moderator bans comment C's author from the post detail
// thread: C's "Comment options" offers "Ban from community" when C carries
// the community `ban-author` token, and the confirmed ban (default 7 days)
// bans C's author from the parent post's community.
import 'dart:async';

import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/comment_detail_harness.dart';
import '../test_helpers/comment_removal_fixtures.dart';
import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/test_mocks.dart';

const _moderatorDid = 'did:plc:moderator';
const _banRow = 'Ban from community';

const _banned = CommunityMutationResult(
  uri: 'at://did:plc:community/social.coves.community.ban/b1',
  version: 4,
  actionId: 'A1',
  alreadyApplied: false,
);

/// C carrying the community [tokens].
CommentView _target(Set<CommunityModerationCapability> tokens) =>
    fixtureComment(
      uri: targetUri,
      authorDid: targetAuthorDid,
      text: targetText,
      parentUri: rootUri,
      communityCapabilities: tokens,
    );

/// The sheet's "Ban" confirm button.
Finder get _banButton => find.ancestor(
  of: find.text('Ban'),
  matching: find.bySubtype<ButtonStyleButton>(),
);

void main() {
  late MockCovesApiService api;
  late CommentDetailHarness harness;

  setUp(() {
    provideDummy<CommunityMutationResult>(_banned);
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
    when(api.getCommunityState(targetAuthorDid, community: removalCommunityDid))
        .thenAnswer(
          (_) async => const CommunityModerationState(
            community: removalCommunityDid,
            subject: targetAuthorDid,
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
    harness = CommentDetailHarness(api: api, viewerDid: _moderatorDid);
  });

  testWidgets('B7 a comment carrying ban-author offers Ban from community, '
      'whose default ban bans the author from the parent post community', (
    tester,
  ) async {
    answerTargetVersionsInOrder(api, [
      _target(const {CommunityModerationCapability.banAuthor}),
    ]);
    try {
      await harness.pump(tester);

      await tester.tap(commentOptionsOf(targetUri));
      await tester.pumpAndSettle();
      expect(find.text(_banRow), findsOneWidget);
      await tester.tap(find.text(_banRow));
      await tester.pumpAndSettle();
      await tester.tap(_banButton);
      await tester.pumpAndSettle();

      final captured = verify(
        api.banAccount(
          community: removalCommunityDid,
          subject: targetAuthorDid,
          reason: anyNamed('reason'),
          expiresAt: captureAnyNamed('expiresAt'),
          expectedVersion: 3,
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).captured;
      expect(captured.single, isNotNull, reason: 'the default 7 days expires');
    } finally {
      await harness.dispose(tester);
    }
  });

  testWidgets('B7 a comment without ban-author does not offer Ban from '
      'community', (tester) async {
    answerTargetVersionsInOrder(api, [
      _target(const {CommunityModerationCapability.remove}),
    ]);
    try {
      await harness.pump(tester);

      await tester.tap(commentOptionsOf(targetUri));
      await tester.pumpAndSettle();
      // Control: the menu is open with the community Remove.
      expect(find.text('Remove'), findsOneWidget);
      expect(find.text(_banRow), findsNothing);
    } finally {
      await harness.dispose(tester);
    }
  });

  testWidgets('B7 the Ban from community row closes with the menu when the '
      'thread scrolls', (tester) async {
    answerTargetVersionsInOrder(api, [
      _target(const {CommunityModerationCapability.banAuthor}),
    ]);
    try {
      await harness.pump(tester, size: const Size(1080, 900));

      await tester.tap(commentOptionsOf(targetUri));
      await tester.pumpAndSettle();
      expect(find.text(_banRow), findsOneWidget);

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
      expect(find.text(_banRow), findsNothing);
      expect(openMenuRows(tester), isEmpty);
    } finally {
      await harness.dispose(tester);
    }
  });
}
