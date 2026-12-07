// A post opened by link (/post/:postUri) can be the only route on the
// stack. In every state the loader can show (loading, fetch error, not
// found, loaded by fetch, loaded from the in-app fast path), its visible
// back control and system Back must then land on the home feed instead of
// doing nothing (or exiting the app); when something is below, back still
// pops to it with its state kept.

import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/post_detail_loader.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/utils/post_detail_route.dart';
import 'package:coves_flutter/widgets/icons/back_icon.dart';
import 'package:coves_flutter/widgets/loading_error_states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

const String postUri = 'at://did:plc:author/social.coves.community.post/p1';
const String postTitle = 'Linked post title';

final String postLocation = '/post/${Uri.encodeComponent(postUri)}';

class _Placeholder extends StatelessWidget {
  const _Placeholder(this.label);
  final String label;
  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: Text(label)));
}

/// The screen below a pushed post, with state of its own that must survive
/// the post being popped.
class _StatefulOrigin extends StatefulWidget {
  const _StatefulOrigin();
  @override
  State<_StatefulOrigin> createState() => _StatefulOriginState();
}

class _StatefulOriginState extends State<_StatefulOrigin> {
  int _taps = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () => setState(() => _taps++),
        child: Text('ORIGIN TAPS $_taps'),
      ),
    ),
  );
}

enum _Back { control, system }

enum _PostState { loading, fetchError, notFound, fetchedLoaded, fastPathLoaded }

PostView _postView() => PostView(
  uri: postUri,
  cid: 'cid-p1',
  rkey: 'p1',
  author: AuthorView(did: 'did:plc:author', handle: 'author.coves.test'),
  community: CommunityRef(did: 'did:plc:community', name: 'testcove'),
  createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
  indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
  record: const PostRecord(title: postTitle, content: 'Linked post body'),
  stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
);

/// Stubs getPost so the loader sits in [state]; comments never answer, so
/// the loaded screen keeps its comments spinner without touching anything.
MockCovesApiService _api(_PostState state) {
  final api = MockCovesApiService();
  when(api.getViewerAuthority())
      .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
  when(api.getPost(any)).thenAnswer((_) {
    switch (state) {
      case _PostState.loading:
        return Completer<PostGetResult>().future;
      case _PostState.fetchError:
        return Future<PostGetResult>.error(
          ApiException('Server unavailable', statusCode: 500),
        );
      case _PostState.notFound:
        return Future.value(const PostGetNotFound(postUri));
      case _PostState.fetchedLoaded:
        return Future.value(PostGetSuccess(_postView()));
      case _PostState.fastPathLoaded:
        throw StateError('The fast path must not fetch the post');
    }
  });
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
  ).thenAnswer((_) => Completer<CommentsResponse>().future);
  return api;
}

/// The loaded post's app-bar leading back control, whichever back widget
/// renders it.
Finder _loadedLeadingBack() => find.descendant(
  of: find.byType(SliverAppBar),
  matching: find.byWidgetPredicate((w) => w is BackButton || w is BackIcon),
);

/// Pumps the /post/:postUri route in [state], either opened by link (sole
/// route) or pushed on top of a stateful `/origin` whose counter was tapped
/// once.
Future<GoRouter> _pumpPostRoute(
  WidgetTester tester, {
  required bool pushedOverOrigin,
  required _PostState state,
}) async {
  tester.view.physicalSize = const Size(540, 960);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final auth = FakeAuthProvider();
  addTearDown(auth.dispose);
  final api = _api(state);
  final extra = state == _PostState.fastPathLoaded
      ? PostDetailRouteExtra(
          post: FeedViewPost(post: _postView()),
          sessionStamp: null,
        )
      : null;

  final router = GoRouter(
    initialLocation: pushedOverOrigin ? '/origin' : postLocation,
    initialExtra: pushedOverOrigin ? null : extra,
    routes: [
      GoRoute(
        path: '/feed',
        builder: (_, _) => const _Placeholder('FEED PLACEHOLDER'),
      ),
      GoRoute(path: '/origin', builder: (_, _) => const _StatefulOrigin()),
      // Mirrors lib/main.dart's /post/:postUri route.
      GoRoute(
        path: '/post/:postUri',
        builder: (context, state) {
          final loadedPost = state.extra as PostDetailRouteExtra?;
          final focusCommentUri = state.uri.queryParameters['comment'];
          if (loadedPost != null) {
            return PostDetailLoader(
              postUri: loadedPost.post.post.uri,
              loadedPost: loadedPost,
              focusCommentUri: focusCommentUri,
            );
          }
          final postUri = state.pathParameters['postUri'];
          if (postUri == null || postUri.isEmpty) {
            return NotFoundError(
              title: 'Post Not Found',
              message:
                  'This post could not be loaded. It may have been '
                  'deleted or the link is invalid.',
              onBackPressed: () => context.go('/feed'),
            );
          }
          return PostDetailLoader(
            postUri: postUri,
            focusCommentUri: focusCommentUri,
          );
        },
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ...profileScreenProviders(
          auth: auth,
          apiService: api,
          commentService: MockCommentService(),
        ),
        Provider<CommentsProviderCache>(
          create: (context) => CommentsProviderCache(
            authProvider: context.read<AuthProvider>(),
            voteProvider: context.read<VoteProvider>(),
            commentService: MockCommentService(),
            apiService: api,
          ),
          dispose: (_, cache) => cache.dispose(),
        ),
      ],
      child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
    ),
  );
  await tester.pump();

  if (pushedOverOrigin) {
    await tester.tap(find.text('ORIGIN TAPS 0'));
    await tester.pump();
    expect(find.text('ORIGIN TAPS 1'), findsOneWidget);
    unawaited(router.push(postLocation, extra: extra));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
  // Let the fetch answer (or fail) land; spinners never settle, so pump a
  // bounded number of frames.
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));

  expect(find.byType(PostDetailLoader), findsOneWidget);
  switch (state) {
    case _PostState.loading:
      expect(find.byType(FullScreenLoading), findsOneWidget);
    case _PostState.fetchError:
      expect(find.text('Failed to load post'), findsOneWidget);
    case _PostState.notFound:
      expect(find.text('Post Not Found'), findsWidgets);
      expect(find.text('Go Back'), findsOneWidget);
    case _PostState.fetchedLoaded:
    case _PostState.fastPathLoaded:
      expect(find.byType(PostDetailScreen), findsOneWidget);
      expect(find.byType(SliverAppBar), findsOneWidget);
      expect(find.text(postTitle), findsOneWidget);
  }
  return router;
}

Future<void> _tapVisibleBackControl(
  WidgetTester tester,
  _PostState state,
) async {
  switch (state) {
    case _PostState.loading:
    case _PostState.fetchError:
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(BackButton),
        ),
      );
    case _PostState.notFound:
      await tester.tap(find.text('Go Back'));
    case _PostState.fetchedLoaded:
    case _PostState.fastPathLoaded:
      expect(
        _loadedLeadingBack(),
        findsWidgets,
        reason: 'the loaded post shows a leading back control in its app bar',
      );
      await tester.tap(_loadedLeadingBack().first);
  }
}

void main() {
  setUpAll(() {
    provideDummy<PostGetResult>(const PostGetNotFound(postUri));
  });

  for (final state in _PostState.values) {
    for (final back in _Back.values) {
      for (final pushed in [false, true]) {
        final where = pushed ? 'pushed over /origin' : 'sole route';
        final expectedPath = pushed ? '/origin' : '/feed';
        final expectedText = pushed ? 'ORIGIN TAPS 1' : 'FEED PLACEHOLDER';
        testWidgets('post back navigation: ${state.name}, $where, ${back.name} '
            '-> $expectedPath', (tester) async {
          final router = await _pumpPostRoute(
            tester,
            pushedOverOrigin: pushed,
            state: state,
          );

          if (back == _Back.control) {
            await _tapVisibleBackControl(tester, state);
          } else {
            await tester.binding.handlePopRoute();
          }
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));

          expect(
            router.routerDelegate.currentConfiguration.uri.path,
            expectedPath,
          );
          expect(find.text(expectedText), findsOneWidget);
          // The post left the stack: not merely covered by a pushed route,
          // which would bring it back on the next Back.
          expect(
            find.byType(PostDetailLoader, skipOffstage: false),
            findsNothing,
          );
          expect(router.canPop(), isFalse);
        });
      }
    }
  }

  testWidgets(
    'sole-route loaded post: after a dialog closes the leading back control '
    'is still shown and system Back still goes to /feed, even if the post '
    'rebuilt while the dialog was open',
    (tester) async {
      final router = await _pumpPostRoute(
        tester,
        pushedOverOrigin: false,
        state: _PostState.fetchedLoaded,
      );

      final loaderElement =
          tester.element(find.byType(PostDetailLoader)) as StatefulElement;
      final screenElement =
          tester.element(find.byType(PostDetailScreen)) as StatefulElement;
      unawaited(
        showDialog<void>(
          context: screenElement,
          builder: (_) => const AlertDialog(content: Text('DIALOG')),
        ),
      );
      // Spinners never settle, so pump past the route animation.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('DIALOG'), findsOneWidget);

      // Rebuild the loader and the post screen while the dialog sits above
      // them, as a provider notification would.
      loaderElement.markNeedsBuild();
      screenElement.markNeedsBuild();
      await tester.pump();

      // Close the dialog through its own context so this test does not
      // rebuild the post itself.
      Navigator.of(tester.element(find.text('DIALOG'))).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('DIALOG'), findsNothing);

      expect(_loadedLeadingBack(), findsWidgets);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(router.routerDelegate.currentConfiguration.uri.path, '/feed');
      expect(find.text('FEED PLACEHOLDER'), findsOneWidget);
      expect(find.byType(PostDetailLoader, skipOffstage: false), findsNothing);
    },
  );
}
