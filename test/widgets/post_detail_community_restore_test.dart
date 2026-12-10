// Restoring a removed post from its detail tombstone: a community moderator
// restores it to the community, an admin who also moderates the community
// picks who to act as, and an instance restore waits out a community record
// that lags behind.
import 'dart:async';

import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_action.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/screens/home/post_detail_loader.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/acting_authority.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/post_detail_loader_harness.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const _moderatorDid = 'did:plc:moderator';
const _adminDid = 'did:plc:admin';
const _communityDid = 'did:plc:community';
const _postUri = 'at://did:plc:author/social.coves.community.post/p1';
const _postTitle = 'Restored thread';

const _stillRemovedByAdmin =
    'Restored to the community, but it is still removed by a Coves admin.';
const _stillRemovedByCommunity =
    'Restored, but it is still removed by the community.';

PostGetSuccess _restoredPost() => PostGetSuccess(
  PostView(
    uri: _postUri,
    cid: 'cid-p1',
    rkey: 'p1',
    author: AuthorView(did: 'did:plc:author', handle: 'author.coves.test'),
    community: CommunityRef(did: _communityDid, name: 'testcove'),
    createdAt: DateTime.parse('2026-01-01T12:00:00Z'),
    indexedAt: DateTime.parse('2026-01-01T12:00:00Z'),
    record: const PostRecord(title: _postTitle, content: 'Body of P'),
    stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
  ),
);

const _communityRemovedTombstone = PostGetCommunityRemoved(
  uri: _postUri,
  code: 'off-topic',
  viewerCommunityModeration: {CommunityModerationCapability.restore},
);

/// The community-removed answer a re-read gives while the community record
/// still lags (no restore offered to anyone).
const _communityRemoved = PostGetCommunityRemoved(
  uri: _postUri,
  code: 'off-topic',
);

const _instanceRemoval = ModerationView(
  state: ModerationState.removed,
  sources: [
    ModerationSource(
      authorityDid: 'did:web:coves.social',
      scope: ModerationScope(kind: ModerationScopeKind.instance),
    ),
  ],
);

/// A tombstone removed by a Coves admin in community C, with the given
/// restore grants.
PostGetModerated _moderatedTombstone({
  Set<ModerationCapability> viewerModeration = const {},
  Set<CommunityModerationCapability> viewerCommunityModeration = const {},
}) => PostGetModerated(
  uri: _postUri,
  moderation: _instanceRemoval,
  community: CommunityRef(did: _communityDid, name: 'testcove'),
  viewerModeration: viewerModeration,
  viewerCommunityModeration: viewerCommunityModeration,
);

/// What a re-read answers when a Coves admin still removes the post.
PostGetModerated _stillModerated() => _moderatedTombstone();

const _removedCommunityState = CommunityModerationState(
  community: _communityDid,
  subject: _postUri,
  kind: CommunityModerationKind.post,
  version: 5,
  postStatus: CommunityPostStatus.removed,
);

const _communityRestored = CommunityMutationResult(
  uri: _postUri,
  version: 6,
  actionId: 'A2',
  alreadyApplied: false,
);

const _removedInstanceState = ModerationSubjectState(
  subject: _postUri,
  version: 'v7',
  moderation: ModerationView(state: ModerationState.removed),
  recordState: ModerationRecordState.present,
  currentSubject: StrongRef(uri: _postUri, cid: 'cid-p1'),
  localRemoval: ModerationActionRef(
    serviceDid: 'did:web:coves.social',
    actionId: 'R1',
  ),
);

const _instanceRestored = ModerationMutationResult(
  outcome: ModerationMutationOutcome.applied,
  state: ModerationSubjectState(
    subject: _postUri,
    version: 'v8',
    moderation: ModerationView(state: ModerationState.clear),
    recordState: ModerationRecordState.present,
    currentSubject: StrongRef(uri: _postUri, cid: 'cid-p1'),
  ),
);

/// A signed-in viewer's API: [admin] decides the instance authority; the
/// community state of P is removed at version 5, restorePost and
/// restoreContent are applied, and comments are empty.
MockCovesApiService _api({required bool admin}) {
  final api = MockCovesApiService();
  when(api.getViewerAuthority())
      .thenAnswer((_) async => ViewerAuthority(instanceAdmin: admin));
  stubNoComments(api);
  when(api.getCommunityState(_postUri))
      .thenAnswer((_) async => _removedCommunityState);
  when(
    api.restorePost(
      subjectUri: anyNamed('subjectUri'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) async => _communityRestored);
  when(api.getModerationSubjectState(any))
      .thenAnswer((_) async => _removedInstanceState);
  when(
    api.restoreContent(
      actionId: anyNamed('actionId'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
      reason: anyNamed('reason'),
      reviewedSubject: anyNamed('reviewedSubject'),
      privateNote: anyNamed('privateNote'),
    ),
  ).thenAnswer((_) async => _instanceRestored);
  return api;
}

List<ActorRoleView> _rolesInCommunity() => [
  ActorRoleView(
    community: _communityDid,
    role: 'moderator',
    createdAt: DateTime.parse('2026-01-01T12:00:00Z'),
  ),
];

final Finder _sheet = find.byType(BottomSheet);

final Finder _detail = find.byType(PostDetailScreen);

final Finder _actingAuthority = find.byType(SegmentedButton<ActingAuthority>);

/// The sheet's "Restore" confirm button.
Finder get _confirmButton => find.ancestor(
  of: find.descendant(of: _sheet, matching: find.text('Restore')),
  matching: find.bySubtype<ButtonStyleButton>(),
);

/// The sheet's Act-as selection; the control must be shown.
Set<ActingAuthority> _selectedAuthority(WidgetTester tester) {
  expect(
    find.descendant(of: _sheet, matching: _actingAuthority),
    findsOneWidget,
  );
  return tester
      .widget<SegmentedButton<ActingAuthority>>(_actingAuthority)
      .selected;
}

void _verifyCommunityRestoreSent(MockCovesApiService api) {
  verifyInOrder([
    api.getCommunityState(_postUri),
    api.restorePost(
      subjectUri: _postUri,
      expectedVersion: 5,
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ]);
}

void _verifyNoInstanceRestore(MockCovesApiService api) {
  verifyNever(
    api.restoreContent(
      actionId: anyNamed('actionId'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
      reason: anyNamed('reason'),
      reviewedSubject: anyNamed('reviewedSubject'),
      privateNote: anyNamed('privateNote'),
    ),
  );
}

/// restoreContent was sent once and restorePost never.
void _verifyInstanceRestoreOnly(MockCovesApiService api) {
  verify(
    api.restoreContent(
      actionId: anyNamed('actionId'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
      reason: anyNamed('reason'),
      reviewedSubject: anyNamed('reviewedSubject'),
      privateNote: anyNamed('privateNote'),
    ),
  ).called(1);
  verifyNever(
    api.restorePost(
      subjectUri: anyNamed('subjectUri'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  );
}

/// Taps the tombstone's only "Restore post" and waits for the sheet.
Future<void> _openRestoreSheet(WidgetTester tester) async {
  expect(find.text('Restore post'), findsOneWidget);
  await tester.tap(find.text('Restore post'));
  await pumpFrames(tester);
  expect(_sheet, findsOneWidget);
}

/// Presses Restore and lets the requests and the re-read land.
Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(_confirmButton);
  await tester.pump();
  await tester.pump();
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// Records every post change the app's [PostChangeBroadcast] sends.
List<PostChange> _recordPostChanges(WidgetTester tester) {
  final broadcast = tester
      .element(find.byType(PostDetailLoader))
      .read<PostChangeBroadcast>();
  final changes = <PostChange>[];
  broadcast.addPostChangeListener(changes.add);
  addTearDown(() => broadcast.removePostChangeListener(changes.add));
  return changes;
}

/// Expects exactly one change: the restored post replacing P.
void _expectRestoredPostPublished(List<PostChange> changes) {
  expect(changes, hasLength(1));
  final change = changes.single;
  expect(change, isA<PostReplaced>());
  expect((change as PostReplaced).post.uri, _postUri);
}

/// Answers post.get for P with [first], then holds every later request on
/// the returned completer.
Completer<PostGetResult> _holdRereads(
  MockCovesApiService api,
  PostGetResult first,
) {
  final reread = Completer<PostGetResult>();
  var postGets = 0;
  when(api.getPost(_postUri)).thenAnswer((_) {
    postGets++;
    return postGets == 1 ? Future.value(first) : reread.future;
  });
  return reread;
}

/// Leaves the detail screen for another page while a re-read is in flight.
Future<void> _leaveDetail(WidgetTester tester) async {
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Elsewhere')),
        ),
      );
  await pumpFrames(tester);
  expect(find.byType(PostDetailLoader), findsNothing);
}

/// Unmounts the tree and runs out the snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() {
    provideDummy<PostGetResult>(const PostGetNotFound(_postUri));
    provideDummy<CommunityModerationState>(_removedCommunityState);
    provideDummy<CommunityMutationResult>(_communityRestored);
    provideDummy<ModerationSubjectState>(_removedInstanceState);
    provideDummy<ModerationMutationResult>(_instanceRestored);
  });

  group('B6 a community moderator restores a community-removed post', () {
    testWidgets('the sheet asks for nothing and the post replaces the '
        'tombstone', (tester) async {
      final api = _api(admin: false);
      answerPostGetsInOrder(api, _postUri, [
        _communityRemovedTombstone,
        _restoredPost(),
      ]);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _moderatorDid,
      );
      expect(find.text('Post Removed'), findsWidgets);
      final changes = _recordPostChanges(tester);

      await _openRestoreSheet(tester);

      expect(
        find.descendant(
          of: _sheet,
          matching: find.text('Restore to community'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _sheet,
          matching: find.text('This post will be restored to the community.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _sheet, matching: find.byType(TextField)),
        findsNothing,
      );
      expect(
        find.descendant(of: _sheet, matching: find.text('No reason')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: _sheet,
          matching: find.byWidgetPredicate(
            (widget) => widget is Radio || widget is RadioListTile,
          ),
        ),
        findsNothing,
      );

      await _confirm(tester);

      _verifyCommunityRestoreSent(api);
      expect(find.text('Restore to community'), findsNothing);
      expect(find.text('Post Removed'), findsNothing);
      expect(
        find.descendant(of: _detail, matching: find.text(_postTitle)),
        findsOneWidget,
      );
      expect(find.text('Post restored to the community.'), findsOneWidget);
      _expectRestoredPostPublished(changes);
      await _finish(tester);
    });

    testWidgets('a re-read the community still removes says the post is '
        'still unavailable', (tester) async {
      final api = _api(admin: false);
      answerPostGetsInOrder(api, _postUri, [
        _communityRemovedTombstone,
        _communityRemoved,
      ]);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _moderatorDid,
      );

      await _openRestoreSheet(tester);
      await _confirm(tester);

      _verifyCommunityRestoreSent(api);
      expect(find.text('Post Removed'), findsWidgets);
      expect(
        find.text('Post restored, but it is still unavailable.'),
        findsOneWidget,
      );
      expect(find.text('Post restored to the community.'), findsNothing);
      await _finish(tester);
    });

    testWidgets('leaving the screen before the re-read lands still confirms '
        'the restore', (tester) async {
      final api = _api(admin: false);
      final reread = _holdRereads(api, _communityRemovedTombstone);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _moderatorDid,
      );

      final changes = _recordPostChanges(tester);
      await _openRestoreSheet(tester);
      await _confirm(tester);
      _verifyCommunityRestoreSent(api);
      await _leaveDetail(tester);

      reread.complete(_restoredPost());
      await pumpFrames(tester);

      expect(find.text('Post restored to the community.'), findsOneWidget);
      _expectRestoredPostPublished(changes);
      await _finish(tester);
    });

    testWidgets('a re-read a Coves admin still removes says so', (
      tester,
    ) async {
      final api = _api(admin: false);
      answerPostGetsInOrder(api, _postUri, [
        _communityRemovedTombstone,
        _stillModerated(),
      ]);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _moderatorDid,
      );

      await _openRestoreSheet(tester);
      await _confirm(tester);

      _verifyCommunityRestoreSent(api);
      expect(find.text('Post Removed'), findsWidgets);
      expect(find.text(_stillRemovedByAdmin), findsOneWidget);
      await _finish(tester);
    });
  });

  group('B7 ACCEPTANCE restoring an admin-removed post with community '
      'authority', () {
    testWidgets('a community moderator restores it to the community', (
      tester,
    ) async {
      final api = _api(admin: false);
      answerPostGetsInOrder(api, _postUri, [
        _moderatedTombstone(
          viewerCommunityModeration: {CommunityModerationCapability.restore},
        ),
        _restoredPost(),
      ]);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _moderatorDid,
      );

      await _openRestoreSheet(tester);
      await _confirm(tester);

      _verifyCommunityRestoreSent(api);
      _verifyNoInstanceRestore(api);
      expect(find.text('Post Removed'), findsNothing);
      expect(
        find.descendant(of: _detail, matching: find.text(_postTitle)),
        findsOneWidget,
      );
      await _finish(tester);
    });

    testWidgets('an admin who moderates the community gets one Restore post '
        'that acts as Community by default', (tester) async {
      final api = _api(admin: true);
      when(api.getActorRoles(_adminDid))
          .thenAnswer((_) async => _rolesInCommunity());
      answerPostGetsInOrder(api, _postUri, [
        _moderatedTombstone(
          viewerModeration: {ModerationCapability.restore},
          viewerCommunityModeration: {CommunityModerationCapability.restore},
        ),
        _restoredPost(),
      ]);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _adminDid,
      );

      await _openRestoreSheet(tester);

      expect(
        find.descendant(of: _sheet, matching: find.text('Act as')),
        findsOneWidget,
      );
      expect(_selectedAuthority(tester), {ActingAuthority.community});

      await _confirm(tester);

      _verifyCommunityRestoreSent(api);
      _verifyNoInstanceRestore(api);
      expect(find.text('Post Removed'), findsNothing);
      expect(
        find.descendant(of: _detail, matching: find.text(_postTitle)),
        findsOneWidget,
      );
      await _finish(tester);
    });
  });

  group('B8 an instance restore waits out a lagging community record', () {
    /// Restores P with Coves admin authority, then pumps the catch-up
    /// delays one by one, checking the community message stays away while
    /// follow-ups are pending.
    Future<void> restoreAndCatchUp(WidgetTester tester) async {
      await _openRestoreSheet(tester);
      expect(_actingAuthority, findsNothing);
      await tester.tap(
        find.descendant(of: _sheet, matching: find.text('Rule violation')),
      );
      await pumpFrames(tester);
      await tester.tap(_confirmButton);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text(_stillRemovedByCommunity), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(_stillRemovedByCommunity), findsNothing);
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text(_stillRemovedByCommunity), findsNothing);
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
    }

    Future<MockCovesApiService> pumpInstanceRestore(
      WidgetTester tester,
      List<PostGetResult> rereads,
    ) async {
      final api = _api(admin: true);
      answerPostGetsInOrder(api, _postUri, [
        _moderatedTombstone(viewerModeration: {ModerationCapability.restore}),
        ...rereads,
      ]);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _adminDid,
      );
      return api;
    }

    testWidgets('a record that clears on the third follow-up shows the post '
        'without the community message', (tester) async {
      final api = await pumpInstanceRestore(tester, [
        _communityRemoved,
        _communityRemoved,
        _communityRemoved,
        _restoredPost(),
      ]);

      final changes = _recordPostChanges(tester);

      await restoreAndCatchUp(tester);
      _verifyInstanceRestoreOnly(api);

      _expectRestoredPostPublished(changes);
      expect(find.text(_stillRemovedByCommunity), findsNothing);
      expect(find.text('Post Removed'), findsNothing);
      expect(
        find.descendant(of: _detail, matching: find.text(_postTitle)),
        findsOneWidget,
      );
      await _finish(tester);
    });

    testWidgets('a record that never clears says the community still '
        'removes it', (tester) async {
      final api = await pumpInstanceRestore(tester, [_communityRemoved]);

      await restoreAndCatchUp(tester);
      _verifyInstanceRestoreOnly(api);

      expect(find.text(_stillRemovedByCommunity), findsOneWidget);
      expect(find.text('Restore post'), findsNothing);
      await _finish(tester);
    });

    testWidgets('a re-read that fails says the view could not refresh', (
      tester,
    ) async {
      final api = _api(admin: true);
      var postGets = 0;
      when(api.getPost(_postUri)).thenAnswer((_) async {
        postGets++;
        if (postGets == 1) {
          return _moderatedTombstone(
            viewerModeration: {ModerationCapability.restore},
          );
        }
        throw ApiException('server error', statusCode: 500);
      });
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _adminDid,
      );

      await restoreAndCatchUp(tester);
      _verifyInstanceRestoreOnly(api);

      expect(
        find.text('Post restored, but the view could not refresh.'),
        findsOneWidget,
      );
      expect(find.text('Post restored'), findsNothing);
      await _finish(tester);
    });

    testWidgets('a follow-up re-read that fails says the view could not '
        'refresh, not that the community still removes it', (tester) async {
      final api = _api(admin: true);
      var postGets = 0;
      when(api.getPost(_postUri)).thenAnswer((_) async {
        postGets++;
        if (postGets == 1) {
          return _moderatedTombstone(
            viewerModeration: {ModerationCapability.restore},
          );
        }
        if (postGets == 2) {
          return _communityRemoved;
        }
        throw ApiException('server error', statusCode: 500);
      });
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _adminDid,
      );

      await restoreAndCatchUp(tester);
      _verifyInstanceRestoreOnly(api);

      expect(postGets, 3);
      expect(find.text(_stillRemovedByCommunity), findsNothing);
      expect(
        find.text('Post restored, but the view could not refresh.'),
        findsOneWidget,
      );
      await _finish(tester);
    });

    testWidgets('leaving the screen before the re-read lands still confirms '
        'the restore', (tester) async {
      final api = _api(admin: true);
      final reread = _holdRereads(
        api,
        _moderatedTombstone(viewerModeration: {ModerationCapability.restore}),
      );
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _adminDid,
      );

      final changes = _recordPostChanges(tester);
      await _openRestoreSheet(tester);
      await tester.tap(
        find.descendant(of: _sheet, matching: find.text('Rule violation')),
      );
      await pumpFrames(tester);
      await _confirm(tester);
      _verifyInstanceRestoreOnly(api);
      await _leaveDetail(tester);

      reread.complete(_restoredPost());
      await pumpFrames(tester);

      expect(find.text('Post restored'), findsOneWidget);
      _expectRestoredPostPublished(changes);
      await _finish(tester);
    });
  });

  group('B10 the Act-as default on Restore post', () {
    PostGetModerated bothAuthorities() => _moderatedTombstone(
      viewerModeration: {ModerationCapability.restore},
      viewerCommunityModeration: {CommunityModerationCapability.restore},
    );

    testWidgets('confirm waits for the role lookup, then Community is '
        'selected', (tester) async {
      final roles = Completer<List<ActorRoleView>>();
      final api = _api(admin: true);
      when(api.getActorRoles(_adminDid)).thenAnswer((_) => roles.future);
      answerPostGetsInOrder(api, _postUri, [bothAuthorities()]);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _adminDid,
      );

      await _openRestoreSheet(tester);

      expect(_selectedAuthority(tester), <ActingAuthority>{});
      expect(
        tester.widget<ButtonStyleButton>(_confirmButton).onPressed,
        isNull,
      );

      roles.complete(_rolesInCommunity());
      await pumpFrames(tester);

      expect(_selectedAuthority(tester), {ActingAuthority.community});
      expect(
        tester.widget<ButtonStyleButton>(_confirmButton).onPressed,
        isNotNull,
      );
      await _finish(tester);
    });

    testWidgets('a failed role lookup selects Coves admin', (tester) async {
      final api = _api(admin: true);
      when(api.getActorRoles(_adminDid))
          .thenAnswer((_) => Future.error(Exception('lookup failed')));
      answerPostGetsInOrder(api, _postUri, [bothAuthorities()]);
      await pumpPostDetailLoader(
        tester,
        api: api,
        postUri: _postUri,
        viewerDid: _adminDid,
      );

      await _openRestoreSheet(tester);

      expect(_selectedAuthority(tester), {ActingAuthority.admin});
      expect(find.text('Restore to community'), findsNothing);
      await tester.tap(
        find.descendant(of: _sheet, matching: find.text('Rule violation')),
      );
      await pumpFrames(tester);
      await _confirm(tester);

      _verifyInstanceRestoreOnly(api);
      await _finish(tester);
    });
  });
}
