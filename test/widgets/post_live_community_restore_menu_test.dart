// A live post the community's moderators removed (it carries
// `communityRemoval`) offers "Restore post" in its ⋮ menu to a viewer whose
// `viewer.communityModeration` grants restore under the current session.
// Confirming the community restore sheet restores the post with community
// authority, and the re-read drops the removal notice in place on the feed
// card and on the post detail. An admin who also moderates the community
// gets one row whose sheet asks which authority to act as.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/acting_authority.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/widgets/moderation/community_removal_notice.dart';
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
import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const _moderatorDid = 'did:plc:moderator';

/// The community feed fixture's post, used by the feed and detail tests.
const _feedPostUri = 'at://did:plc:author/social.coves.community.post/mid';
const _feedPostTitle = 'Removed but live';

const _noticeTitle = "Removed by the community's moderators";

const _removal = CommunityRemoval(code: 'spam', reason: 'Please read rule 3');

final Finder _sheet = find.byType(BottomSheet);

/// The sheet's "Restore" confirm button.
Finder get _confirmButton => find.ancestor(
  of: find.descendant(of: _sheet, matching: find.text('Restore')),
  matching: find.bySubtype<ButtonStyleButton>(),
);

/// The menu fixture's post, live but removed by the community, carrying
/// [moderation] and [communityModeration] in its viewer state.
FeedViewPost _removedMenuPost({
  Set<ModerationCapability> moderation = const {},
  required Set<CommunityModerationCapability> communityModeration,
}) => FeedViewPost(
  post: menuPost(MenuViewer.communityModerator).post.copyWith(
    viewer: ViewerState(
      moderation: moderation,
      communityModeration: communityModeration,
    ),
    communityRemoval: _removal,
  ),
);

/// The feed fixture's post, live but removed by the community, with restore
/// granted to the community moderator.
PostView _removedFeedPost() =>
    buildFeedTestPost(rkey: 'mid', title: _feedPostTitle).post.copyWith(
      viewer: ViewerState(
        communityModeration: {CommunityModerationCapability.restore},
      ),
      communityRemoval: _removal,
    );

/// The same post as a re-read answers it after the restore, built fresh so
/// it carries no `communityRemoval`.
PostGetSuccess _restoredFeedPost() =>
    PostGetSuccess(buildFeedTestPost(rkey: 'mid', title: _feedPostTitle).post);

const _removedCommunityState = CommunityModerationState(
  community: communityFeedTestDid,
  subject: _feedPostUri,
  kind: CommunityModerationKind.post,
  version: 5,
  postStatus: CommunityPostStatus.removed,
);

const _communityRestored = CommunityMutationResult(
  uri: _feedPostUri,
  version: 6,
  actionId: 'A2',
  alreadyApplied: false,
);

/// The community record of the feed post is removed at version 5, and
/// restorePost is applied.
void _stubCommunityRestore(MockCovesApiService api) {
  when(api.getCommunityState(_feedPostUri))
      .thenAnswer((_) async => _removedCommunityState);
  when(
    api.restorePost(
      subjectUri: anyNamed('subjectUri'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) async => _communityRestored);
}

/// getCommunityState then restorePost with the state's version and an
/// idempotency key were sent, and no instance restore.
void _verifyCommunityRestoreSent(MockCovesApiService api) {
  final keys = verifyInOrder([
    api.getCommunityState(_feedPostUri),
    api.restorePost(
      subjectUri: _feedPostUri,
      expectedVersion: 5,
      idempotencyKey: captureAnyNamed('idempotencyKey'),
    ),
  ]);
  final key = keys[1].captured.single as String?;
  expect(key, isNotNull);
  expect(key, isNotEmpty);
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

/// Pumps [post]'s feed card under [viewer]'s menu harness, stamped with
/// [sessionStamp] or, by default, the current session.
Future<MenuHarness> _pumpCard(
  WidgetTester tester,
  MenuViewer viewer,
  FeedViewPost post, {
  Object? sessionStamp,
}) async {
  _mockPlatform(tester, const Size(540, 1800));
  final harness = MenuHarness.create(viewer);
  await tester.pumpWidget(
    MultiProvider(
      providers: harness.providers,
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: PostCard(
            post: post,
            sessionStamp: sessionStamp ?? harness.sessionStamp,
          ),
        ),
      ),
    ),
  );
  await pumpFrames(tester);
  return harness;
}

/// Pumps the community feed listing [_removedFeedPost] signed in as the
/// community moderator, under the app's shared [PostChangeBroadcast].
Future<MockCovesApiService> _pumpFeed(WidgetTester tester) async {
  _mockPlatform(tester, const Size(1080, 2400));
  final api = MockCovesApiService();
  when(api.getViewerAuthority())
      .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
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
  ).thenAnswer(
    (_) async =>
        TimelineResponse(feed: [FeedViewPost(post: _removedFeedPost())]),
  );
  _stubCommunityRestore(api);
  when(api.getPost(_feedPostUri)).thenAnswer((_) async => _restoredFeedPost());

  final auth = FakeAuthProvider(
    signedInDid: _moderatorDid,
    signedInHandle: 'moderator.coves.test',
  );
  addTearDown(auth.dispose);
  final authority = ViewerAuthorityProvider(
    apiService: api,
    authProvider: auth,
  );
  addTearDown(authority.dispose);
  final commentService = MockCommentService();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ...profileScreenProviders(
          auth: auth,
          apiService: api,
          commentService: commentService,
          postChangeBroadcast: PostChangeBroadcast(),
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
        home: const CommunityFeedScreen(identifier: communityFeedTestDid),
      ),
    ),
  );
  await pumpFrames(tester);
  await pumpFrames(tester);
  return api;
}

Future<void> _openCardMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Post options').first);
  await pumpFrames(tester);
}

/// Presses Restore and lets the requests and the re-read land.
Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(_confirmButton);
  await tester.pump();
  await tester.pump();
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() {
    provideDummy<PostGetResult>(const PostGetNotFound(_feedPostUri));
    provideDummy<CommunityModerationState>(_removedCommunityState);
    provideDummy<CommunityMutationResult>(_communityRestored);
  });

  testWidgets('B1 a community moderator granted restore sees Restore post in '
      "a live removed post's feed card menu", (tester) async {
    await _pumpCard(
      tester,
      MenuViewer.communityModerator,
      _removedMenuPost(
        communityModeration: {CommunityModerationCapability.restore},
      ),
    );
    expect(find.text(_noticeTitle), findsOneWidget);

    await _openCardMenu(tester);

    final rows = openMenuRows(tester);
    expect(
      rows.where((row) => row == 'Restore post'),
      hasLength(1),
      reason: '$rows',
    );
    await _finish(tester);
  });

  testWidgets('B2 a community moderator granted only remove gets no Restore '
      'post', (tester) async {
    await _pumpCard(
      tester,
      MenuViewer.communityModerator,
      _removedMenuPost(
        communityModeration: {CommunityModerationCapability.remove},
      ),
    );
    await _openCardMenu(tester);

    final rows = openMenuRows(tester);
    // Control: the menu is open and shows the community moderator's Remove
    // row.
    expect(rows, contains('Remove'));
    expect(rows, isNot(contains('Restore post')), reason: '$rows');
    await _finish(tester);
  });

  testWidgets('B2b Restore post is offered only on a post stamped with the '
      'current session', (tester) async {
    await _pumpCard(
      tester,
      MenuViewer.communityModerator,
      _removedMenuPost(
        communityModeration: {CommunityModerationCapability.restore},
      ),
      sessionStamp: Object(),
    );
    await _openCardMenu(tester);

    final rows = openMenuRows(tester);
    // Control: the menu is open.
    expect(rows, contains('Report post'));
    expect(rows, isNot(contains('Restore post')), reason: '$rows');
    await _finish(tester);
  });

  testWidgets('B3 ACCEPTANCE restoring from the feed card menu restores with '
      'community authority and drops the notice from the live card', (
    tester,
  ) async {
    final api = await _pumpFeed(tester);
    final feed = find.byType(CommunityFeedScreen);
    expect(
      find.descendant(of: feed, matching: find.text(_noticeTitle)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: feed, matching: find.text(_feedPostTitle)),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(of: feed, matching: find.byTooltip('Post options')),
    );
    await pumpFrames(tester);
    final restoreRow = find.text('Restore post');
    expect(restoreRow, findsOneWidget);
    await tester.tap(restoreRow);
    await pumpFrames(tester);
    expect(
      find.descendant(of: _sheet, matching: find.text('Restore to community')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _sheet, matching: find.text('Act as')),
      findsNothing,
    );
    await _confirm(tester);

    _verifyCommunityRestoreSent(api);
    expect(_sheet, findsNothing);
    expect(find.text(_noticeTitle), findsNothing);
    expect(find.byType(CommunityRemovalNotice), findsNothing);
    final card = find.descendant(
      of: feed,
      matching: find.byWidgetPredicate(
        (widget) => widget is PostCard && widget.post.post.uri == _feedPostUri,
      ),
    );
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text(_feedPostTitle)),
      findsOneWidget,
    );
    expect(find.text('[Removed by community moderator]'), findsNothing);
    await _finish(tester);
  });

  testWidgets('B4 restoring from the post detail menu drops the notice from '
      'the live detail in place', (tester) async {
    _mockPlatform(tester, const Size(1080, 2400));
    final api = MockCovesApiService();
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    stubNoComments(api);
    _stubCommunityRestore(api);
    answerPostGetsInOrder(api, _feedPostUri, [
      PostGetSuccess(_removedFeedPost()),
      _restoredFeedPost(),
    ]);
    await pumpPostDetailLoader(
      tester,
      api: api,
      postUri: _feedPostUri,
      viewerDid: _moderatorDid,
    );
    final detail = find.byType(PostDetailScreen);
    expect(
      find.descendant(of: detail, matching: find.text(_noticeTitle)),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(of: detail, matching: find.byTooltip('More options')),
    );
    await pumpFrames(tester);
    final restoreRow = find.text('Restore post');
    expect(restoreRow, findsOneWidget);
    await tester.tap(restoreRow);
    await pumpFrames(tester);
    expect(
      find.descendant(of: _sheet, matching: find.text('Restore to community')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _sheet, matching: find.text('Act as')),
      findsNothing,
    );
    await _confirm(tester);

    _verifyCommunityRestoreSent(api);
    expect(_sheet, findsNothing);
    expect(find.text(_noticeTitle), findsNothing);
    expect(detail, findsOneWidget);
    expect(
      find.descendant(of: detail, matching: find.text(_feedPostTitle)),
      findsOneWidget,
    );
    expect(find.text('Post Removed'), findsNothing);
    await _finish(tester);
  });

  testWidgets('B5 an admin who also moderates the community gets one Restore '
      'post whose sheet acts as Community by default', (tester) async {
    final harness = await _pumpCard(
      tester,
      MenuViewer.adminAndCommunityModerator,
      _removedMenuPost(
        moderation: {ModerationCapability.restore},
        communityModeration: {CommunityModerationCapability.restore},
      ),
    );
    when(harness.api.getActorRoles(menuAdminDid)).thenAnswer(
      (_) async => [
        ActorRoleView(
          community: menuCommunityDid,
          role: 'moderator',
          createdAt: DateTime.utc(2025),
        ),
      ],
    );
    await _openCardMenu(tester);

    final rows = openMenuRows(tester);
    expect(
      rows.where((row) => row == 'Restore post'),
      hasLength(1),
      reason: '$rows',
    );

    await tester.tap(find.text('Restore post'));
    await pumpFrames(tester);

    expect(_sheet, findsOneWidget);
    expect(
      find.descendant(of: _sheet, matching: find.text('Act as')),
      findsOneWidget,
    );
    final control = find.descendant(
      of: _sheet,
      matching: find.byType(SegmentedButton<ActingAuthority>),
    );
    expect(control, findsOneWidget);
    expect(tester.widget<SegmentedButton<ActingAuthority>>(control).selected, {
      ActingAuthority.community,
    });
    await _finish(tester);
  });
}
