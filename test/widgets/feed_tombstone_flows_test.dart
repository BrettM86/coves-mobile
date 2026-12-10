// A removal from a feed card or a detail view leaves the post in place as
// its tombstone on every mounted surface; a restore from the feed's
// tombstone card puts the live post back on every surface; a removal whose
// re-read fails drops the row and says the view could not refresh.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_action.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_loader.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/utils/post_detail_route.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/bluesky_import_test_helpers.dart';
import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/post_detail_loader_harness.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const _moderatorDid = 'did:plc:moderator';
const _adminDid = 'did:plc:admin';
const _middleUri = 'at://did:plc:author/social.coves.community.post/mid';

const _firstTitle = 'First neighbour';
const _middleTitle = 'Middle post';
const _lastTitle = 'Last neighbour';
const _restoredTitle = 'Middle post restored';

const _communityCopy = '[Removed by community moderator]';
const _adminCopy = '[Removed by server admin]';
const _refreshFailed = 'Post removed, but the view could not refresh.';

const _instanceRemoval = ModerationView(
  state: ModerationState.removed,
  sources: [
    ModerationSource(
      authorityDid: 'did:web:coves.social',
      scope: ModerationScope(kind: ModerationScopeKind.instance),
    ),
  ],
);

/// Who is signed in, and the moderation tokens the feed's posts carry.
enum _Viewer {
  /// A moderator of the community who is not an instance admin.
  communityModerator,

  /// A Coves instance admin who holds no community role.
  admin,
}

/// [title]'s post in the community feed, carrying the remove token
/// [viewer] holds.
FeedViewPost _feedPost(String rkey, String title, _Viewer viewer) {
  final post = buildFeedTestPost(rkey: rkey, title: title).post;
  return FeedViewPost(
    post: post.copyWith(
      viewer: viewer == _Viewer.admin
          ? ViewerState(moderation: {ModerationCapability.remove})
          : ViewerState(
              communityModeration: {CommunityModerationCapability.remove},
            ),
    ),
  );
}

List<FeedViewPost> _feed(_Viewer viewer) => [
  _feedPost('first', _firstTitle, viewer),
  _feedPost('mid', _middleTitle, viewer),
  _feedPost('last', _lastTitle, viewer),
];

PostGetSuccess _restoredMiddle() =>
    PostGetSuccess(buildFeedTestPost(rkey: 'mid', title: _restoredTitle).post);

const _acceptedCommunityState = CommunityModerationState(
  community: communityFeedTestDid,
  subject: _middleUri,
  kind: CommunityModerationKind.post,
  version: 3,
  postStatus: CommunityPostStatus.accepted,
);

const _removedCommunityState = CommunityModerationState(
  community: communityFeedTestDid,
  subject: _middleUri,
  kind: CommunityModerationKind.post,
  version: 5,
  postStatus: CommunityPostStatus.removed,
);

const _communityRemoved = CommunityMutationResult(
  uri: _middleUri,
  version: 4,
  actionId: 'A1',
  alreadyApplied: false,
);

const _communityRestored = CommunityMutationResult(
  uri: _middleUri,
  version: 6,
  actionId: 'A2',
  alreadyApplied: false,
);

const _clearInstanceState = ModerationSubjectState(
  subject: _middleUri,
  version: 'v7',
  moderation: ModerationView(state: ModerationState.clear),
  recordState: ModerationRecordState.present,
  currentSubject: StrongRef(uri: _middleUri, cid: 'cid-mid'),
);

const _removedInstanceState = ModerationSubjectState(
  subject: _middleUri,
  version: 'v8',
  moderation: ModerationView(state: ModerationState.removed),
  recordState: ModerationRecordState.present,
  currentSubject: StrongRef(uri: _middleUri, cid: 'cid-mid'),
  localRemoval: ModerationActionRef(
    serviceDid: 'did:web:coves.social',
    actionId: 'R1',
  ),
);

const _instanceRemovalApplied = ModerationMutationResult(
  outcome: ModerationMutationOutcome.applied,
  state: _removedInstanceState,
);

const _instanceRestoreApplied = ModerationMutationResult(
  outcome: ModerationMutationOutcome.applied,
  state: ModerationSubjectState(
    subject: _middleUri,
    version: 'v9',
    moderation: ModerationView(state: ModerationState.clear),
    recordState: ModerationRecordState.present,
    currentSubject: StrongRef(uri: _middleUri, cid: 'cid-mid'),
  ),
);

/// [viewer]'s API: the community feed lists the three posts, comments are
/// empty. Mutations and post.get are left to each test.
MockCovesApiService _api(_Viewer viewer) {
  final api = MockCovesApiService();
  when(api.getViewerAuthority()).thenAnswer(
    (_) async => ViewerAuthority(instanceAdmin: viewer == _Viewer.admin),
  );
  stubNoBlueskyProfileImport(api);
  stubNoComments(api);
  when(api.getCommunity(community: anyNamed('community')))
      .thenAnswer((_) async => buildFeedTestCommunity());
  when(
    api.getCommunityFeed(
      community: anyNamed('community'),
      sort: anyNamed('sort'),
      timeframe: anyNamed('timeframe'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
    ),
  ).thenAnswer((_) async => TimelineResponse(feed: _feed(viewer)));
  return api;
}

/// The community record of the middle post: accepted at version 3 for the
/// first read, removed at version 5 for every later one; removePost and
/// restorePost are applied.
void _stubCommunityModeration(MockCovesApiService api) {
  var reads = 0;
  when(api.getCommunityState(_middleUri)).thenAnswer(
    (_) async =>
        ++reads == 1 ? _acceptedCommunityState : _removedCommunityState,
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
  when(
    api.restorePost(
      subjectUri: anyNamed('subjectUri'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) async => _communityRestored);
}

/// The instance state of the middle post: clear at v7 for the first read,
/// removed at v8 (local removal R1) for every later one; removeContent and
/// restoreContent are applied.
void _stubInstanceModeration(MockCovesApiService api) {
  var reads = 0;
  when(api.getModerationSubjectState(_middleUri)).thenAnswer(
    (_) async => ++reads == 1 ? _clearInstanceState : _removedInstanceState,
  );
  when(
    api.removeContent(
      subject: anyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
      reason: anyNamed('reason'),
      privateNote: anyNamed('privateNote'),
    ),
  ).thenAnswer((_) async => _instanceRemovalApplied);
  when(
    api.restoreContent(
      actionId: anyNamed('actionId'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
      reason: anyNamed('reason'),
      reviewedSubject: anyNamed('reviewedSubject'),
      privateNote: anyNamed('privateNote'),
    ),
  ).thenAnswer((_) async => _instanceRestoreApplied);
}

/// What [_pumpSurfaces] mounted.
class _Surfaces {
  _Surfaces(this.authority, this.broadcast);

  final ViewerAuthorityProvider authority;
  final PostChangeBroadcast broadcast;
}

/// Pumps the community feed signed in as [viewerDid] under one
/// [PostChangeBroadcast]. With [detailPost] a [PostDetailLoader] for the
/// middle post sits beside the feed, opened with that post handed over the
/// way a feed card opens it.
Future<_Surfaces> _pumpSurfaces(
  WidgetTester tester, {
  required MockCovesApiService api,
  required String viewerDid,
  FeedViewPost? detailPost,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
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
  final auth = FakeAuthProvider(
    signedInDid: viewerDid,
    signedInHandle: 'viewer.coves.test',
  );
  addTearDown(auth.dispose);
  final authority = ViewerAuthorityProvider(
    apiService: api,
    authProvider: auth,
  );
  addTearDown(authority.dispose);
  final broadcast = PostChangeBroadcast();
  final commentService = MockCommentService();
  const feed = CommunityFeedScreen(identifier: communityFeedTestDid);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ...profileScreenProviders(
          auth: auth,
          apiService: api,
          commentService: commentService,
          postChangeBroadcast: broadcast,
          viewerAuthority: authority,
        ),
        Provider<CommentsProviderCache>(
          create: (context) => CommentsProviderCache(
            authProvider: auth,
            voteProvider: context.read<VoteProvider>(),
            commentService: commentService,
            apiService: api,
            sessionKeyOf: () => authority.sessionKey,
          ),
          dispose: (_, cache) => cache.dispose(),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        home: detailPost == null
            ? feed
            : Row(
                children: [
                  const Expanded(child: feed),
                  Expanded(
                    child: PostDetailLoader(
                      postUri: _middleUri,
                      loadedPost: PostDetailRouteExtra(
                        post: detailPost,
                        sessionStamp: authority.sessionKey,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    ),
  );
  await pumpFrames(tester);
  await pumpFrames(tester);
  return _Surfaces(authority, broadcast);
}

final Finder _feedScreen = find.byType(CommunityFeedScreen);

final Finder _detailLoader = find.byType(PostDetailLoader);

final Finder _sheet = find.byType(BottomSheet);

Finder _inFeed(Finder finder) =>
    find.descendant(of: _feedScreen, matching: finder);

Finder _inDetail(Finder finder) =>
    find.descendant(of: _detailLoader, matching: finder);

/// The feed's card for the post at [uri].
Finder _feedCard(String uri) => _inFeed(
  find.byWidgetPredicate(
    (widget) => widget is PostCard && widget.post.post.uri == uri,
  ),
);

double _top(WidgetTester tester, Finder finder) => tester.getTopLeft(finder).dy;

/// [text] is shown in the feed once, between the two neighbours' titles.
void _expectBetweenNeighbours(WidgetTester tester, String text) {
  final shown = _inFeed(find.text(text));
  expect(shown, findsOneWidget, reason: text);
  expect(_inFeed(find.text(_firstTitle)), findsOneWidget);
  expect(_inFeed(find.text(_lastTitle)), findsOneWidget);
  expect(
    _top(tester, _inFeed(find.text(_firstTitle))),
    lessThan(_top(tester, shown)),
  );
  expect(
    _top(tester, shown),
    lessThan(_top(tester, _inFeed(find.text(_lastTitle)))),
  );
}

/// The open sheet's confirm button labelled [label].
Finder _confirmButton(String label) => find.ancestor(
  of: find.descendant(of: _sheet, matching: find.text(label)),
  matching: find.bySubtype<ButtonStyleButton>(),
);

/// Presses [label] in the open sheet and lets the requests and the
/// re-read land.
Future<void> _confirm(WidgetTester tester, String label) async {
  await tester.tap(_confirmButton(label));
  await tester.pump();
  await tester.pump();
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// Removes the middle post through its feed card's menu as [viewer]: the
/// admin's Remove post with Spam, or the community moderator's Remove with
/// Spam.
Future<void> _removeFromFeedCard(WidgetTester tester, _Viewer viewer) async {
  await tester.tap(
    find.descendant(
      of: _feedCard(_middleUri),
      matching: find.byTooltip('Post options'),
    ),
  );
  await pumpFrames(tester);
  await tester.tap(
    find.text(viewer == _Viewer.admin ? 'Remove post' : 'Remove'),
  );
  await pumpFrames(tester);
  expect(_sheet, findsOneWidget);
  await tester.tap(find.descendant(of: _sheet, matching: find.text('Spam')));
  await pumpFrames(tester);
  await _confirm(tester, 'Remove');
}

/// Unmounts the tree and runs out the snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() {
    provideDummy<PostGetResult>(const PostGetNotFound(_middleUri));
    provideDummy<CommunityModerationState>(_acceptedCommunityState);
    provideDummy<CommunityMutationResult>(_communityRemoved);
    provideDummy<ModerationSubjectState>(_clearInstanceState);
    provideDummy<ModerationMutationResult>(_instanceRemovalApplied);
  });

  testWidgets('B4 ACCEPTANCE a community removal from the detail leaves the '
      'tombstone in place on the detail and the feed, and Restore on the '
      "feed's tombstone card puts the live post back on both", (tester) async {
    final api = _api(_Viewer.communityModerator);
    _stubCommunityModeration(api);
    answerPostGetsInOrder(api, _middleUri, [
      const PostGetCommunityRemoved(
        uri: _middleUri,
        code: 'spam',
        viewerCommunityModeration: {CommunityModerationCapability.restore},
      ),
      _restoredMiddle(),
    ]);
    await _pumpSurfaces(
      tester,
      api: api,
      viewerDid: _moderatorDid,
      detailPost: _feedPost('mid', _middleTitle, _Viewer.communityModerator),
    );
    _expectBetweenNeighbours(tester, _middleTitle);
    expect(
      find.descendant(
        of: find.byType(PostDetailScreen),
        matching: find.text(_middleTitle),
      ),
      findsOneWidget,
    );

    // Remove from the community through the detail's menu.
    await tester.tap(_inDetail(find.byTooltip('More options')));
    await pumpFrames(tester);
    await tester.tap(find.text('Remove'));
    await pumpFrames(tester);
    expect(find.text('Remove from community'), findsOneWidget);
    await tester.tap(find.descendant(of: _sheet, matching: find.text('Spam')));
    await pumpFrames(tester);
    await _confirm(tester, 'Remove');

    expect(_sheet, findsNothing);
    expect(_inDetail(find.text(_communityCopy)), findsOneWidget);
    expect(find.byType(PostDetailScreen), findsNothing);
    expect(_inFeed(find.text(_middleTitle)), findsNothing);
    _expectBetweenNeighbours(tester, _communityCopy);

    // Restore from the feed's tombstone card while the detail still shows
    // the tombstone.
    final feedRestore = _inFeed(find.text('Restore post'));
    expect(feedRestore, findsOneWidget);
    await tester.tap(feedRestore);
    await pumpFrames(tester);
    expect(
      find.descendant(of: _sheet, matching: find.text('Restore to community')),
      findsOneWidget,
    );
    await _confirm(tester, 'Restore');

    verifyInOrder([
      api.getCommunityState(_middleUri),
      api.removePost(
        subjectUri: _middleUri,
        code: anyNamed('code'),
        reason: anyNamed('reason'),
        expectedVersion: 3,
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
      api.getCommunityState(_middleUri),
      api.restorePost(
        subjectUri: _middleUri,
        expectedVersion: 5,
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ]);
    expect(_sheet, findsNothing);
    expect(find.text(_communityCopy), findsNothing);
    _expectBetweenNeighbours(tester, _restoredTitle);
    expect(
      find.descendant(
        of: find.byType(PostDetailScreen),
        matching: find.text(_restoredTitle),
      ),
      findsOneWidget,
    );
    await _finish(tester);
  });

  testWidgets('B5 an instance removal from a feed card leaves the server '
      'admin tombstone at the post position', (tester) async {
    final api = _api(_Viewer.admin);
    _stubInstanceModeration(api);
    when(api.getPost(_middleUri)).thenAnswer(
      (_) async => const PostGetModerated(
        uri: _middleUri,
        moderation: _instanceRemoval,
        viewerModeration: {ModerationCapability.restore},
      ),
    );
    await _pumpSurfaces(tester, api: api, viewerDid: _adminDid);
    _expectBetweenNeighbours(tester, _middleTitle);

    await _removeFromFeedCard(tester, _Viewer.admin);

    expect(_sheet, findsNothing);
    expect(_inFeed(find.text(_middleTitle)), findsNothing);
    _expectBetweenNeighbours(tester, _adminCopy);
    await _finish(tester);
  });

  group('B6 a removal from a feed card whose re-read fails', () {
    for (final viewer in _Viewer.values) {
      testWidgets('B6 ${viewer.name} removal drops the row and says the view '
          'could not refresh', (tester) async {
        final api = _api(viewer);
        _stubCommunityModeration(api);
        _stubInstanceModeration(api);
        when(api.getPost(_middleUri)).thenAnswer(
          (_) => Future.error(ApiException('Server error', statusCode: 500)),
        );
        await _pumpSurfaces(
          tester,
          api: api,
          viewerDid: viewer == _Viewer.admin ? _adminDid : _moderatorDid,
        );
        _expectBetweenNeighbours(tester, _middleTitle);

        await _removeFromFeedCard(tester, viewer);

        expect(_sheet, findsNothing);
        expect(_inFeed(find.text(_middleTitle)), findsNothing);
        expect(_inFeed(find.text(_adminCopy)), findsNothing);
        expect(_inFeed(find.text(_communityCopy)), findsNothing);
        expect(_inFeed(find.text(_firstTitle)), findsOneWidget);
        expect(_inFeed(find.text(_lastTitle)), findsOneWidget);
        expect(find.text(_refreshFailed), findsOneWidget);
        await _finish(tester);
      });
    }
  });

  group('B7 Restore post on a feed tombstone card', () {
    for (final row
        in <({String name, PostGetModerated tombstone, bool restores})>[
          (
            name:
                'granted restore for the signed-in admin restores the live '
                'post in place',
            tombstone: const PostGetModerated(
              uri: _middleUri,
              moderation: _instanceRemoval,
              viewerModeration: {ModerationCapability.restore},
            ),
            restores: true,
          ),
          (
            name: 'granting nothing is not offered',
            tombstone: const PostGetModerated(
              uri: _middleUri,
              moderation: _instanceRemoval,
            ),
            restores: false,
          ),
        ]) {
      testWidgets('B7 ${row.name}', (tester) async {
        final api = _api(_Viewer.admin);
        _stubInstanceModeration(api);
        when(api.getModerationSubjectState(_middleUri))
            .thenAnswer((_) async => _removedInstanceState);
        when(api.getPost(_middleUri))
            .thenAnswer((_) async => _restoredMiddle());
        final surfaces = await _pumpSurfaces(
          tester,
          api: api,
          viewerDid: _adminDid,
        );
        expect(surfaces.authority.status, ViewerAuthorityStatus.instanceAdmin);
        surfaces.broadcast.withholdPost(row.tombstone);
        await pumpFrames(tester);
        _expectBetweenNeighbours(tester, _adminCopy);

        if (!row.restores) {
          expect(_inFeed(find.text('Restore post')), findsNothing);
          await _finish(tester);
          return;
        }

        await tester.tap(_inFeed(find.text('Restore post')));
        await pumpFrames(tester);
        expect(_sheet, findsOneWidget);
        await tester.tap(
          find.descendant(of: _sheet, matching: find.text('Rule violation')),
        );
        await pumpFrames(tester);
        await tester.tap(
          find.descendant(of: _sheet, matching: find.bySubtype<FilledButton>()),
        );
        await tester.pump();
        await tester.pump();
        await pumpFrames(tester);
        await pumpFrames(tester);

        verify(
          api.restoreContent(
            actionId: 'R1',
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
            reason: anyNamed('reason'),
            reviewedSubject: anyNamed('reviewedSubject'),
            privateNote: anyNamed('privateNote'),
          ),
        ).called(1);
        expect(_sheet, findsNothing);
        expect(_inFeed(find.text(_adminCopy)), findsNothing);
        _expectBetweenNeighbours(tester, _restoredTitle);
        await _finish(tester);
      });
    }
  });

  testWidgets('B8 an admin restore from a feed tombstone card that answers '
      'restoredButDeleted and re-reads not found drops the row', (
    tester,
  ) async {
    final api = _api(_Viewer.admin);
    _stubInstanceModeration(api);
    when(api.getModerationSubjectState(_middleUri))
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
    ).thenAnswer(
      (_) async => const ModerationMutationResult(
        outcome: ModerationMutationOutcome.applied,
        state: ModerationSubjectState(
          subject: _middleUri,
          version: 'v9',
          moderation: ModerationView(state: ModerationState.clear),
          recordState: ModerationRecordState.deleted,
          currentSubject: StrongRef(uri: _middleUri, cid: 'cid-mid'),
        ),
      ),
    );
    when(api.getPost(_middleUri))
        .thenAnswer((_) async => const PostGetNotFound(_middleUri));
    final surfaces = await _pumpSurfaces(
      tester,
      api: api,
      viewerDid: _adminDid,
    );
    surfaces.broadcast.withholdPost(
      const PostGetModerated(
        uri: _middleUri,
        moderation: _instanceRemoval,
        viewerModeration: {ModerationCapability.restore},
      ),
    );
    await pumpFrames(tester);
    _expectBetweenNeighbours(tester, _adminCopy);

    await tester.tap(_inFeed(find.text('Restore post')));
    await pumpFrames(tester);
    await tester.tap(
      find.descendant(of: _sheet, matching: find.text('Rule violation')),
    );
    await pumpFrames(tester);
    await tester.tap(
      find.descendant(of: _sheet, matching: find.bySubtype<FilledButton>()),
    );
    await tester.pump();
    await tester.pump();
    await pumpFrames(tester);
    await pumpFrames(tester);

    expect(
      find.text('Restored, but the author deleted it, so it stays hidden.'),
      findsOneWidget,
    );
    expect(_inFeed(find.text(_adminCopy)), findsNothing);
    expect(_inFeed(find.text('Restore post')), findsNothing);
    expect(_inFeed(find.text(_middleTitle)), findsNothing);
    expect(_inFeed(find.text(_firstTitle)), findsOneWidget);
    expect(_inFeed(find.text(_lastTitle)), findsOneWidget);
    await _finish(tester);
  });
}
