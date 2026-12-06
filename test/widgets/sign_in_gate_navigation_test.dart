// Every sign-in gate a signed-out viewer can hit: choosing "Sign In" in the
// SignInDialog opens the /login route, and choosing "Cancel" leaves the
// viewer on the surface they were on (with the surface's snackbar, where it
// shows one). Either way nothing is written for the signed-out viewer.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/comments_provider.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:coves_flutter/screens/home/create_post_screen.dart';
import 'package:coves_flutter/screens/home/focused_thread_screen.dart';
import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_loader.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/profile_cache.dart';
import 'package:coves_flutter/utils/post_detail_route.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/community_hero_card.dart';
import 'package:coves_flutter/widgets/community_list_tile.dart';
import 'package:coves_flutter/widgets/icons/animated_heart_icon.dart';
import 'package:coves_flutter/widgets/post_action_bar.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:coves_flutter/widgets/report_dialog.dart';
import 'package:coves_flutter/widgets/sign_in_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/bluesky_import_test_helpers.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/first_sign_in_test_helpers.dart';
import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/sign_in_flow_fakes.dart';

const _loginMarker = 'LOGIN ROUTE';

/// Where the gate is reached from.
enum _Surface {
  /// The feed card (PostCard) on the root route.
  feedCard,

  /// The post detail screen, pushed over the root route through the
  /// production hand-over, with one comment loaded; its app bar ⋮ hosts
  /// PostOptionsMenu.
  postDetail,

  /// A CommentCard on the root route.
  commentCard,

  /// The focused thread screen for the comment, on the root route.
  focusedThread,

  /// A CommunityListTile with its Join button, on the root route.
  communityListTile,

  /// A CommunityHeroCard with its Join button, on the root route.
  communityHeroCard,

  /// The community screen for !Gaming, on the root route.
  communityScreen,

  /// The main shell on its Home tab, on the root route.
  shell,
}

/// Starts the gated action on the surface, leaving the SignInDialog up.
typedef _Trigger = Future<void> Function(WidgetTester tester);

typedef _GateRow = ({
  String name,
  _Surface surface,
  _Trigger trigger,
  String dialogMessage,

  /// The snackbar the surface shows when the viewer cancels, or null when
  /// the surface shows none.
  String? cancelSnackbar,

  /// Fails if the gated action wrote anything for the signed-out viewer.
  void Function(MenuHarness harness) expectNoWrite,
});

Future<void> _tapUpvote(WidgetTester tester) async {
  await tester.tap(find.byType(AnimatedHeartIcon));
  await pumpFrames(tester);
}

/// The widget carrying the accessibility [label], under [scope].
Finder _semanticsLabelled(Finder scope, String label) => find.descendant(
  of: scope,
  matching: find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == label,
  ),
);

Future<void> _tapDetailUpvote(WidgetTester tester) async {
  final upvote = _semanticsLabelled(find.byType(PostActionBar), 'Upvote post');
  expect(upvote, findsOneWidget);
  await tester.tap(upvote);
  await pumpFrames(tester);
}

Future<void> _tapDetailComment(WidgetTester tester) async {
  final comment = _semanticsLabelled(find.byType(PostActionBar), 'Comment');
  expect(comment, findsOneWidget);
  await tester.tap(comment);
  await pumpFrames(tester);
}

/// Taps the comment's body on [screen], which opens a reply to it.
_Trigger _tapCommentOn(Type screen) => (tester) async {
  final body = find.descendant(
    of: find.byType(screen),
    matching: find.text(_commentText),
  );
  expect(body, findsOneWidget);
  await tester.tap(body);
  await pumpFrames(tester);
};

/// Taps the Join button on [surface].
_Trigger _tapJoinOn(Type surface) => (tester) async {
  final join = find.descendant(
    of: find.byType(surface),
    matching: find.text('Join'),
  );
  expect(join, findsOneWidget);
  await tester.tap(join);
  await pumpFrames(tester);
};

Future<void> _tapCreateTab(WidgetTester tester) async {
  final create = _semanticsLabelled(find.byType(MainShellScreen), 'Create');
  expect(create, findsOneWidget);
  await tester.tap(create);
  await pumpFrames(tester);
}

_Trigger _pickMenuEntry(String menuTooltip, String entry) => (tester) async {
  await tester.tap(find.byTooltip(menuTooltip));
  await pumpFrames(tester);
  expect(find.text(entry), findsOneWidget);
  await tester.tap(find.text(entry));
  await pumpFrames(tester);
};

void _noVote(MenuHarness harness) =>
    expect(harness.votes.toggledSubjects, isEmpty);

void _noSubscribe(MenuHarness harness) {
  verifyNever(
    harness.api.subscribeToCommunity(community: anyNamed('community')),
  );
  verifyNever(
    harness.api.unsubscribeFromCommunity(community: anyNamed('community')),
  );
}

void _noReport(MenuHarness harness) => verifyNever(
  harness.api.submitReport(
    targetUri: anyNamed('targetUri'),
    reason: anyNamed('reason'),
    explanation: anyNamed('explanation'),
  ),
);

void _noBlockUser(MenuHarness harness) =>
    verifyNever(harness.api.blockUser(actor: anyNamed('actor')));

void _noBlockCommunity(MenuHarness harness) =>
    verifyNever(harness.api.blockCommunity(community: anyNamed('community')));

/// A guest's comment or reply can only be sent from the composer, so the
/// composer must never open.
void _noComposerWrite(MenuHarness harness) =>
    expect(find.byType(ReplyScreen, skipOffstage: false), findsNothing);

final List<_GateRow> _rows = [
  (
    name: 'post card upvote',
    surface: _Surface.feedCard,
    trigger: _tapUpvote,
    dialogMessage: 'You need to sign in to vote on posts.',
    cancelSnackbar: null,
    expectNoWrite: _noVote,
  ),
  (
    name: 'card menu Subscribe',
    surface: _Surface.feedCard,
    trigger: _pickMenuEntry('Post options', 'Subscribe to !Gaming'),
    dialogMessage: 'You need to sign in to subscribe to communities.',
    cancelSnackbar: 'Sign in required to subscribe',
    expectNoWrite: _noSubscribe,
  ),
  (
    name: 'card menu Report post',
    surface: _Surface.feedCard,
    trigger: _pickMenuEntry('Post options', 'Report post'),
    dialogMessage: 'You need to sign in to report content.',
    cancelSnackbar: 'Sign in required to report content',
    expectNoWrite: _noReport,
  ),
  (
    name: 'detail menu Report post',
    surface: _Surface.postDetail,
    trigger: _pickMenuEntry('More options', 'Report post'),
    dialogMessage: 'You need to sign in to report content.',
    cancelSnackbar: 'Sign in required to report content',
    expectNoWrite: _noReport,
  ),
  (
    name: 'card menu Block user',
    surface: _Surface.feedCard,
    trigger: _pickMenuEntry('Post options', 'Block @alice.coves.social'),
    dialogMessage: 'You need to sign in to block users.',
    cancelSnackbar: 'Sign in required to block users',
    expectNoWrite: _noBlockUser,
  ),
  (
    name: 'card menu Block community',
    surface: _Surface.feedCard,
    trigger: _pickMenuEntry('Post options', 'Block !Gaming'),
    dialogMessage: 'You need to sign in to block communities.',
    cancelSnackbar: 'Sign in required to block communities',
    expectNoWrite: _noBlockCommunity,
  ),
  (
    name: 'comment upvote',
    surface: _Surface.commentCard,
    trigger: _tapUpvote,
    dialogMessage: 'You need to sign in to vote on comments.',
    cancelSnackbar: null,
    expectNoWrite: _noVote,
  ),
  (
    name: 'post detail upvote',
    surface: _Surface.postDetail,
    trigger: _tapDetailUpvote,
    dialogMessage: 'You need to sign in to vote on posts.',
    cancelSnackbar: null,
    expectNoWrite: _noVote,
  ),
  (
    name: 'post detail Comment',
    surface: _Surface.postDetail,
    trigger: _tapDetailComment,
    dialogMessage: 'You need to sign in to comment.',
    cancelSnackbar: null,
    expectNoWrite: _noComposerWrite,
  ),
  (
    name: 'post detail Reply to a comment',
    surface: _Surface.postDetail,
    trigger: _tapCommentOn(PostDetailScreen),
    dialogMessage: 'You need to sign in to reply.',
    cancelSnackbar: null,
    expectNoWrite: _noComposerWrite,
  ),
  (
    name: 'focused thread Reply',
    surface: _Surface.focusedThread,
    trigger: _tapCommentOn(FocusedThreadScreen),
    dialogMessage: 'You need to sign in to reply.',
    cancelSnackbar: null,
    expectNoWrite: _noComposerWrite,
  ),
  (
    name: 'community list tile Join',
    surface: _Surface.communityListTile,
    trigger: _tapJoinOn(CommunityListTile),
    dialogMessage: 'You need to sign in to subscribe to communities.',
    cancelSnackbar: null,
    expectNoWrite: _noSubscribe,
  ),
  (
    name: 'community hero card Join',
    surface: _Surface.communityHeroCard,
    trigger: _tapJoinOn(CommunityHeroCard),
    dialogMessage: 'You need to sign in to subscribe to communities.',
    cancelSnackbar: null,
    expectNoWrite: _noSubscribe,
  ),
  (
    name: 'community screen Subscribe',
    surface: _Surface.communityScreen,
    trigger: _tapJoinOn(CommunityFeedScreen),
    dialogMessage: 'You need to sign in to subscribe to communities.',
    cancelSnackbar: null,
    expectNoWrite: _noSubscribe,
  ),
  (
    name: 'comment menu Report comment',
    surface: _Surface.commentCard,
    trigger: _pickMenuEntry('Comment options', 'Report comment'),
    dialogMessage: 'You need to sign in to report content.',
    cancelSnackbar: 'Sign in required to report content',
    expectNoWrite: _noReport,
  ),
  (
    name: 'comment menu Block user',
    surface: _Surface.commentCard,
    trigger: _pickMenuEntry('Comment options', 'Block @bob.coves.social'),
    dialogMessage: 'You need to sign in to block users.',
    cancelSnackbar: 'Sign in required to block users',
    expectNoWrite: _noBlockUser,
  ),
  (
    name: 'Create tab',
    surface: _Surface.shell,
    trigger: _tapCreateTab,
    dialogMessage: 'You need to sign in to create posts.',
    cancelSnackbar: null,
    // The composer is never built, so nothing can be submitted from it.
    expectNoWrite: (_) => expect(
      find.byType(CreatePostScreen, skipOffstage: false),
      findsNothing,
    ),
  ),
];

const _commentText = 'A comment';

final CommentView _comment = CommentView(
  uri: 'at://did:plc:bob/social.coves.community.comment/c1',
  cid: 'cid-c1',
  record: const CommentRecord(content: _commentText),
  createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
  indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
  author: AuthorView(did: 'did:plc:bob', handle: 'bob.coves.social'),
  post: CommentRef(
    uri: 'at://did:plc:alice/social.coves.community.post/p1',
    cid: 'cid-p1',
  ),
  stats: const CommentStats(),
);

final CommunityView _community = CommunityView(
  did: menuCommunityDid,
  name: 'Gaming',
  displayName: 'Gaming',
);

/// The focused thread for [_comment], holding the post's comments provider
/// from the cache for as long as it is mounted, as the post screen does.
class _FocusedThreadFixture extends StatefulWidget {
  const _FocusedThreadFixture({required this.parentPost});

  final PostView parentPost;

  @override
  State<_FocusedThreadFixture> createState() => _FocusedThreadFixtureState();
}

class _FocusedThreadFixtureState extends State<_FocusedThreadFixture> {
  late final CommentsProviderCache _cache;
  late final CommentsProvider _provider;

  @override
  void initState() {
    super.initState();
    _cache = context.read<CommentsProviderCache>();
    _provider = _cache.acquireProvider(
      postUri: widget.parentPost.uri,
      postCid: widget.parentPost.cid,
    );
  }

  @override
  void dispose() {
    _cache.releaseProvider(widget.parentPost.uri);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusedThreadScreen(
      thread: ThreadViewComment(comment: _comment),
      ancestors: const [],
      commentsProvider: _provider,
      parentPost: widget.parentPost,
    );
  }
}

/// The surface's own widget, which must stay the current route's content
/// after a Cancel.
Finder _surfaceFinder(_Surface surface) => switch (surface) {
  _Surface.feedCard => find.byType(PostCard),
  _Surface.postDetail => find.byType(PostDetailLoader),
  _Surface.commentCard => find.byType(CommentCard),
  _Surface.focusedThread => find.byType(FocusedThreadScreen),
  _Surface.communityListTile => find.byType(CommunityListTile),
  _Surface.communityHeroCard => find.byType(CommunityHeroCard),
  _Surface.communityScreen => find.byType(CommunityFeedScreen),
  _Surface.shell => find.byType(MainShellScreen),
};

/// The shell's tab IndexedStack (the first one under MainShellScreen).
int _shellTabIndex(WidgetTester tester) {
  final stack = tester.widget<IndexedStack>(
    find
        .descendant(
          of: find.byType(MainShellScreen),
          matching: find.byType(IndexedStack),
        )
        .first,
  );
  return stack.index!;
}

/// Pumps [surface] for a signed-out viewer under a GoRouter whose /login
/// route renders [_loginMarker].
Future<MenuHarness> _pumpSignedOut(
  WidgetTester tester,
  _Surface surface,
) async {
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
  final harness = MenuHarness.create(MenuViewer.signedOut);
  // Every thread request is answered with the one comment: the post's
  // thread, and the focused thread's subtree rooted at it.
  when(
    harness.api.getComments(
      postUri: anyNamed('postUri'),
      sort: anyNamed('sort'),
      timeframe: anyNamed('timeframe'),
      depth: anyNamed('depth'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
      parentRkey: anyNamed('parentRkey'),
    ),
  ).thenAnswer(
    (_) async => CommentsResponse(
      post: null,
      comments: [ThreadViewComment(comment: _comment)],
    ),
  );
  when(
    harness.api.getCommunityFeed(
      community: anyNamed('community'),
      sort: anyNamed('sort'),
      timeframe: anyNamed('timeframe'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
    ),
  ).thenAnswer((_) async => TimelineResponse(feed: const []));
  // Answered, so a subscribe sent for a guest is caught by the row's
  // no-write check rather than failing on a missing stub.
  when(harness.api.subscribeToCommunity(community: anyNamed('community')))
      .thenAnswer((_) async => 'at://did:plc:viewer/subscription/1');
  when(harness.api.getUnreadCount()).thenAnswer((_) async => 0);
  stubNoBlueskyProfileImport(harness.api);
  final post = menuPost(MenuViewer.signedOut);
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => switch (surface) {
          _Surface.focusedThread => _FocusedThreadFixture(
            parentPost: post.post,
          ),
          _Surface.communityScreen => CommunityFeedScreen(
            identifier: menuCommunityDid,
            community: _community,
          ),
          _Surface.shell => const MainShellScreen(),
          _ => Scaffold(
            body: switch (surface) {
              _Surface.feedCard => PostCard(
                post: post,
                sessionStamp: harness.sessionStamp,
              ),
              _Surface.postDetail => TextButton(
                onPressed: () => pushPostDetail(
                  context,
                  post: post,
                  sessionStamp: harness.sessionStamp,
                ),
                child: const Text('Open post'),
              ),
              _Surface.commentCard => CommentCard(
                comment: _comment,
                sessionStamp: null,
              ),
              _Surface.communityListTile => CommunityListTile(
                community: _community,
                showJoinButton: true,
              ),
              _Surface.communityHeroCard => CommunityHeroCard(
                community: _community,
                onTap: () {},
                showJoinButton: true,
              ),
              _ => throw StateError('unhandled surface $surface'),
            },
          ),
        },
      ),
      GoRoute(
        path: '/post/:postUri',
        builder: (_, state) {
          final loadedPost = state.extra! as PostDetailRouteExtra;
          return PostDetailLoader(
            postUri: loadedPost.post.post.uri,
            loadedPost: loadedPost,
          );
        },
      ),
      GoRoute(
        path: '/login',
        builder: (_, _) => const Scaffold(body: Text(_loginMarker)),
      ),
    ],
  );
  addTearDown(router.dispose);
  // Unmounted before the router and the harness's providers are disposed.
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ...harness.providers,
        // App-level dependencies of the community screen and the shell.
        ChangeNotifierProvider<MultiFeedProvider>(
          create: (_) =>
              IdleFeedProvider(harness.auth, apiService: harness.api),
        ),
        unreadNotificationCountRegistration(
          auth: harness.auth,
          apiService: harness.api,
        ),
        Provider<ProfileCache>(
          create: (_) => ProfileCache(harness.auth),
          dispose: (_, cache) => cache.dispose(),
        ),
        blueskyImportOfferRegistration(
          auth: harness.auth,
          apiService: harness.api,
        ),
        // The shell reads it in initState.
        firstSignInRegistration(auth: harness.auth, apiService: harness.api),
      ],
      child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
    ),
  );
  await pumpFrames(tester);
  if (surface == _Surface.postDetail) {
    await tester.tap(find.text('Open post'));
    await pumpFrames(tester);
    expect(find.byType(PostDetailLoader), findsOneWidget);
  }
  return harness;
}

/// Opens [row]'s gate and checks the dialog it shows.
Future<MenuHarness> _openGate(WidgetTester tester, _GateRow row) async {
  final harness = await _pumpSignedOut(tester, row.surface);
  await row.trigger(tester);
  expect(find.byType(SignInDialog), findsOneWidget);
  expect(
    find.descendant(
      of: find.byType(SignInDialog),
      matching: find.text(row.dialogMessage),
    ),
    findsOneWidget,
  );
  return harness;
}

/// Fails unless [row]'s surface is still what the viewer sees: its route is
/// current, and no composer, report form or other tab took its place.
void _expectStayedOnSurface(WidgetTester tester, _GateRow row) {
  final surface = _surfaceFinder(row.surface);
  expect(surface, findsOneWidget);
  expect(ModalRoute.of(tester.element(surface))?.isCurrent, isTrue);
  expect(find.byType(ReplyScreen), findsNothing);
  expect(find.byType(ReportDialog), findsNothing);
  if (row.surface == _Surface.shell) {
    expect(_shellTabIndex(tester), 0);
    expect(find.byType(CreatePostScreen, skipOffstage: false), findsNothing);
  }
}

/// Unmounts the tree, stops the comments' timestamp timer and runs out any
/// snackbar timer.
Future<void> _finish(WidgetTester tester, MenuHarness? harness) async {
  await tester.pumpWidget(const SizedBox.shrink());
  harness?.commentsCache
      .peekProvider(menuPost(MenuViewer.signedOut).post.uri)
      ?.stopTimeUpdates();
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  group('Sign In in the sign-in dialog opens /login', () {
    for (final row in _rows) {
      testWidgets(row.name, (tester) async {
        MenuHarness? harness;
        try {
          harness = await _openGate(tester, row);

          await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
          await pumpFrames(tester);

          expect(find.byType(SignInDialog), findsNothing);
          expect(find.text(_loginMarker), findsOneWidget);
          row.expectNoWrite(harness);
        } finally {
          await _finish(tester, harness);
        }
      });
    }
  });

  group('Cancel in the sign-in dialog stays put', () {
    for (final row in _rows) {
      testWidgets(row.name, (tester) async {
        MenuHarness? harness;
        try {
          harness = await _openGate(tester, row);

          await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
          await pumpFrames(tester);

          expect(find.byType(SignInDialog), findsNothing);
          expect(find.text(_loginMarker), findsNothing);
          if (row.cancelSnackbar != null) {
            expect(find.text(row.cancelSnackbar!), findsOneWidget);
          }
          _expectStayedOnSurface(tester, row);
          row.expectNoWrite(harness);
        } finally {
          await _finish(tester, harness);
        }
      });
    }

    // A barrier tap (or Android back) closes the dialog with no answer;
    // that counts as Cancel, not Sign In.
    testWidgets('dismissing without a button counts as Cancel', (tester) async {
      final row = _rows.firstWhere((row) => row.cancelSnackbar != null);
      MenuHarness? harness;
      try {
        harness = await _openGate(tester, row);

        await tester.tapAt(const Offset(10, 10));
        await pumpFrames(tester);

        expect(find.byType(SignInDialog), findsNothing);
        expect(find.text(row.cancelSnackbar!), findsOneWidget);
        expect(find.text(_loginMarker), findsNothing);
      } finally {
        await _finish(tester, harness);
      }
    });
  });
}
