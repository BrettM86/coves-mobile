import 'dart:async';
import 'dart:convert';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/eula_screen.dart';
import 'package:coves_flutter/screens/home/create_post_screen.dart';
import 'package:coves_flutter/screens/home/focused_thread_screen.dart';
import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/screens/home/profile_screen.dart';
import 'package:coves_flutter/screens/landing_screen.dart';
import 'package:coves_flutter/screens/moderation/modlog_screen.dart';
import 'package:coves_flutter/screens/settings/settings_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/loading_error_states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/link_delivery.dart';
import '../test_helpers/notifications_shell_harness.dart';

// Links the platform hands the app (a cold-start initial route or a warm
// pushRouteInformation) go through the production router: supported web
// links open their screen, everything else lands on /feed with a message.

const _unopenableMessage = "This link can't be opened in the app";

/// Hands [uri] to the app the way the platform does. Cold: the initial
/// route, so call it before the harness builds the router; the harness then
/// mounts on that location. Warm: the app is already mounted. [configure]
/// installs scenario stubs on a new harness before it mounts.
Future<NotificationsRouterHarness> _deliver(
  WidgetTester tester,
  String uri, {
  required LinkDelivery delivery,
  bool signedIn = true,
  bool allowExternalRawRoutes = true,
  NotificationsRouterHarness? mounted,
  void Function(NotificationsRouterHarness harness)? configure,
}) async {
  switch (delivery) {
    case LinkDelivery.cold:
      setColdLink(tester, uri);
      final harness = _harness(
        signedIn: signedIn,
        allowExternalRawRoutes: allowExternalRawRoutes,
      );
      configure?.call(harness);
      await harness.mount(tester, keepInitialLocation: true);
      return harness;
    case LinkDelivery.warm:
      final harness =
          mounted ??
          _harness(
            signedIn: signedIn,
            allowExternalRawRoutes: allowExternalRawRoutes,
          );
      if (mounted == null) {
        configure?.call(harness);
        await harness.mount(tester);
      }
      await deliverWarmLink(tester, uri);
      return harness;
  }
}

NotificationsRouterHarness _harness({
  required bool signedIn,
  required bool allowExternalRawRoutes,
}) {
  final harness = NotificationsRouterHarness(
    signedIn: signedIn,
    allowExternalRawRoutes: allowExternalRawRoutes,
  )..stubSettings();
  stubLinkTargets(harness.shell.api);
  return harness;
}

/// [_deliver] with FlutterErrors recorded instead of failing the test.
Future<(NotificationsRouterHarness, List<FlutterErrorDetails>)>
_deliverRecordingErrors(
  WidgetTester tester,
  String uri, {
  required LinkDelivery delivery,
  bool allowExternalRawRoutes = true,
}) async {
  final errors = <FlutterErrorDetails>[];
  final onError = FlutterError.onError;
  FlutterError.onError = errors.add;
  final NotificationsRouterHarness harness;
  try {
    harness = await _deliver(
      tester,
      uri,
      delivery: delivery,
      allowExternalRawRoutes: allowExternalRawRoutes,
    );
  } finally {
    FlutterError.onError = onError;
  }
  addTearDown(() => harness.dispose(tester));
  return (harness, errors);
}

/// Flutter's default WidgetsBindingObserver.didPushRouteInformation decodes
/// the delivered URI, so on a warm delivery each observer registered ahead
/// of go_router's provider that doesn't override it reports a
/// FormatException, and dispatch carries on to the router. In this harness
/// those are the framework's own View, MediaQuery and Localizations
/// observers: three. A cold start goes through no observer. Any other
/// error, such as go_router or a post-frame callback failing, is a routing
/// error.
void _expectObserverErrorsOnly(
  List<FlutterErrorDetails> errors,
  LinkDelivery delivery,
) {
  for (final error in errors) {
    expect(error.exception, isA<FormatException>());
    expect(error.library, 'widgets library');
    expect(error.stack.toString(), isNot(contains('go_router')));
  }
  expect(errors, hasLength(delivery == LinkDelivery.warm ? 3 : 0));
}

/// The router's current path; unlike `router.state` it does not throw on
/// the error page.
String _path(NotificationsRouterHarness harness) =>
    harness.router.routerDelegate.currentConfiguration.uri.path;

void _expectUnopenableOnFeed(NotificationsRouterHarness harness) {
  expect(find.byType(LandingScreen), findsNothing);
  expect(find.byType(MainShellScreen), findsOneWidget);
  expect(_path(harness), '/feed');
  expect(find.text(_unopenableMessage), findsOneWidget);
}

// Post and comment link fixtures: alice.coves.social owns post 3kpost,
// bob.coves.social wrote comment 3kcomment on it.
const _postTitle = 'Tide pool field notes';
const _authorNotFoundMessage = "This link's author could not be found";

PostView _linkedPost(String uri, {int commentCount = 0}) => PostView(
  uri: uri,
  cid: 'cid-3kpost',
  rkey: '3kpost',
  author: AuthorView(did: 'did:plc:alicecoves', handle: 'alice.coves.social'),
  community: CommunityRef(did: 'did:plc:gaming', name: 'gaming'),
  createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
  indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
  record: const PostRecord(title: _postTitle, content: 'Body'),
  stats: PostStats(
    upvotes: 0,
    downvotes: 0,
    score: 0,
    commentCount: commentCount,
  ),
);

ThreadViewComment _bobComment(
  String rkey, {
  CommentRef? parent,
  int replyCount = 0,
}) => ThreadViewComment(
  comment: CommentView(
    uri: 'at://did:plc:bobcoves/social.coves.community.comment/$rkey',
    cid: 'cid-$rkey',
    record: CommentRecord(content: 'Comment $rkey'),
    createdAt: DateTime.parse('2025-01-02T12:00:00Z'),
    indexedAt: DateTime.parse('2025-01-02T12:00:00Z'),
    author: AuthorView(did: 'did:plc:bobcoves', handle: 'bob.coves.social'),
    parent: parent,
    post: CommentRef(
      uri: 'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
      cid: 'cid-3kpost',
    ),
    stats: CommentStats(replyCount: replyCount),
  ),
);

void _stubAlice(NotificationsRouterHarness harness) {
  when(harness.shell.api.resolveHandle(handle: 'alice.coves.social'))
      .thenAnswer((_) async => 'did:plc:alicecoves');
}

/// getPosts's answer for [uris]: found for [existing], not found otherwise.
List<PostGetResult> _postsAnswer(
  List<String> uris, {
  required String? existing,
  int commentCount = 0,
}) => uris
    .map<PostGetResult>(
      (uri) => uri == existing
          ? PostGetSuccess(_linkedPost(uri, commentCount: commentCount))
          : PostGetNotFound(uri),
    )
    .toList();

/// getPosts answers each requested URI: found when it is [existing]'s,
/// otherwise not found. [commentCount] is the found post's comment count.
void _stubPosts(
  NotificationsRouterHarness harness, {
  required String? existing,
  int commentCount = 0,
}) {
  when(harness.shell.api.getPosts(uris: anyNamed('uris'))).thenAnswer(
    (call) async => _postsAnswer(
      call.namedArguments[#uris] as List<String>,
      existing: existing,
      commentCount: commentCount,
    ),
  );
}

/// The thread's top-level page is [thread]; a subtree lookup by rkey
/// answers the matching entry in [subtrees].
void _stubComments(
  NotificationsRouterHarness harness, {
  required List<ThreadViewComment> thread,
  Map<String, ThreadViewComment> subtrees = const {},
}) {
  when(
    harness.shell.api.getComments(
      postUri: anyNamed('postUri'),
      sort: anyNamed('sort'),
      timeframe: anyNamed('timeframe'),
      depth: anyNamed('depth'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
      parentRkey: anyNamed('parentRkey'),
    ),
  ).thenAnswer((call) async {
    final parent = call.namedArguments[#parentRkey] as String?;
    final cursor = call.namedArguments[#cursor] as String?;
    if (parent != null) {
      return CommentsResponse(post: null, comments: [?subtrees[parent]]);
    }
    return CommentsResponse(
      post: null,
      comments: cursor == null ? thread : const [],
    );
  });
}

void _expectPostShown(WidgetTester tester, String uri) {
  expect(find.byType(PostDetailScreen), findsOneWidget);
  expect(
    tester
        .widget<PostDetailScreen>(find.byType(PostDetailScreen))
        .post
        .post
        .uri,
    uri,
  );
  expect(
    find.descendant(
      of: find.byType(PostDetailScreen),
      matching: find.text(_postTitle),
    ),
    findsWidgets,
  );
}

/// getPosts was sent once, asking for both the postv2 and the legacy post
/// at-URI.
void _expectPostsRequestedOnce(NotificationsRouterHarness harness) {
  final requested = verify(
    harness.shell.api.getPosts(uris: captureAnyNamed('uris')),
  ).captured;
  expect(requested, hasLength(1));
  expect(
    requested.single,
    unorderedEquals([
      'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
      'at://did:plc:alicecoves/social.coves.community.post/3kpost',
    ]),
  );
}

String? _focusCommentUri(WidgetTester tester) => tester
    .widget<PostDetailScreen>(find.byType(PostDetailScreen))
    .focusCommentUri;

void main() {
  group('supported web links on cold start', () {
    testWidgets('https://coves.social/c/gaming opens the community', (
      tester,
    ) async {
      final harness = await _deliver(
        tester,
        'https://coves.social/c/gaming',
        delivery: LinkDelivery.cold,
      );
      addTearDown(() => harness.dispose(tester));

      expect(find.byType(CommunityFeedScreen), findsOneWidget);
      expect(
        tester
            .widget<CommunityFeedScreen>(find.byType(CommunityFeedScreen))
            .identifier,
        'gaming',
      );
    });

    testWidgets('social.coves:/u/alice.coves.social opens the profile', (
      tester,
    ) async {
      final harness = await _deliver(
        tester,
        'social.coves:/u/alice.coves.social',
        delivery: LinkDelivery.cold,
      );
      addTearDown(() => harness.dispose(tester));

      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(
        tester.widget<ProfileScreen>(find.byType(ProfileScreen)).actor,
        'alice.coves.social',
      );
    });
  });

  group('raw app routes from the platform on the release router', () {
    const rows = [
      (path: '/settings', delivery: LinkDelivery.cold, screen: SettingsScreen),
      (path: '/modlog', delivery: LinkDelivery.warm, screen: ModlogScreen),
      (path: '/eula', delivery: LinkDelivery.cold, screen: EulaScreen),
      (path: '/login', delivery: LinkDelivery.warm, screen: LoginScreen),
    ];
    for (final row in rows) {
      testWidgets(
        'social.coves:${row.path} (${row.delivery.name}) lands on /feed '
        'with the message',
        (tester) async {
          final harness = await _deliver(
            tester,
            'social.coves:${row.path}',
            delivery: row.delivery,
            allowExternalRawRoutes: false,
          );
          addTearDown(() => harness.dispose(tester));

          expect(find.byType(row.screen, skipOffstage: false), findsNothing);
          _expectUnopenableOnFeed(harness);
        },
      );
    }

    testWidgets('the debug router still opens social.coves:/settings', (
      tester,
    ) async {
      final harness = await _deliver(
        tester,
        'social.coves:/settings',
        delivery: LinkDelivery.warm,
      );
      addTearDown(() => harness.dispose(tester));

      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('in-app navigation to /settings still works', (tester) async {
      final harness = _harness(signedIn: true, allowExternalRawRoutes: false);
      await harness.mount(tester);
      addTearDown(() => harness.dispose(tester));

      await harness.openSettings(tester);
    });
  });

  group('unopenable web links report a path template to Sentry', () {
    const rows = [
      (
        description: 'malformed segment',
        uri: 'social.coves:/c/a%2Fb',
        delivery: LinkDelivery.cold,
      ),
      (
        description: 'unsupported community subpage',
        uri: 'social.coves:/c/secretname/settings',
        delivery: LinkDelivery.warm,
      ),
    ];
    for (final row in rows) {
      testWidgets('${row.description}: ${row.uri} (${row.delivery.name})', (
        tester,
      ) async {
        final captured = await recordSentryEvents(tester);
        final harness = await _deliver(tester, row.uri, delivery: row.delivery);
        addTearDown(() => harness.dispose(tester));

        _expectUnopenableOnFeed(harness);
        expect(captured, hasLength(1));
        final event = captured.single;
        expect(event.message, isNotNull);
        expect(event.message!.formatted, contains('/c/*'));
        final serialized = jsonEncode(event.toJson());
        for (final raw in ['secretname', 'a/b', 'a%2Fb']) {
          expect(serialized, isNot(contains(raw)));
        }
      });
    }
  });

  // go_router decodes path parameters while matching, before onEnter or a
  // redirect runs, and an escape that is not UTF-8 throws there.
  group('links with an escape that is not UTF-8 land on /feed', () {
    const rows = [
      (uri: 'social.coves:/profile/%FF', template: '/profile/*'),
      (uri: 'https://coves.social/profile/%FF', template: '/profile/*'),
      (uri: 'social.coves:/c/%FF', template: '/c/*'),
    ];
    for (final row in rows) {
      for (final delivery in LinkDelivery.values) {
        testWidgets('${row.uri} (${delivery.name})', (tester) async {
          final captured = await recordSentryEvents(tester);
          final (harness, errors) = await _deliverRecordingErrors(
            tester,
            row.uri,
            delivery: delivery,
          );

          _expectObserverErrorsOnly(errors, delivery);
          _expectUnopenableOnFeed(harness);
          expect(captured, hasLength(1));
          expect(captured.single.message!.formatted, contains(row.template));
        });
      }
    }
  });

  // go_router keeps the delivered URI as its current value and decodes its
  // query when comparing it with the next location, so a query escape that
  // is not UTF-8 would throw on the navigation after the link.
  group('links with a query escape that is not UTF-8', () {
    for (final delivery in LinkDelivery.values) {
      testWidgets('https://coves.social/profile/alice.coves.social?x=%FF '
          '(${delivery.name}) opens the profile', (tester) async {
        final captured = await recordSentryEvents(tester);
        final (harness, errors) = await _deliverRecordingErrors(
          tester,
          'https://coves.social/profile/alice.coves.social?x=%FF',
          delivery: delivery,
        );

        _expectObserverErrorsOnly(errors, delivery);
        expect(find.byType(ProfileScreen), findsOneWidget);
        expect(
          tester.widget<ProfileScreen>(find.byType(ProfileScreen)).actor,
          'alice.coves.social',
        );
        // A warm link stacks on the current screen.
        expect(harness.router.canPop(), delivery == LinkDelivery.warm);
        expect(captured, isEmpty);
      });

      for (final allowExternalRawRoutes in [true, false]) {
        testWidgets('social.coves:/feed?x=%FF (${delivery.name}, '
            '${allowExternalRawRoutes ? 'debug' : 'release'} router) lands on '
            '/feed with the message', (tester) async {
          final captured = await recordSentryEvents(tester);
          final (harness, errors) = await _deliverRecordingErrors(
            tester,
            'social.coves:/feed?x=%FF',
            delivery: delivery,
            allowExternalRawRoutes: allowExternalRawRoutes,
          );

          _expectObserverErrorsOnly(errors, delivery);
          _expectUnopenableOnFeed(harness);
          expect(captured, hasLength(1));
          expect(
            captured.single.message!.formatted,
            'Platform link cannot be opened: /*',
          );
        });
      }
    }
  });

  testWidgets('a warm community link stacks on the current screen', (
    tester,
  ) async {
    final harness = _harness(signedIn: false, allowExternalRawRoutes: true);
    await harness.mount(tester);
    addTearDown(() => harness.dispose(tester));

    unawaited(harness.router.push('/login'));
    await holdRouterFrames(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(LoginScreen),
        matching: find.byType(EditableText),
      ),
      'bob.example',
    );
    await tester.pump();

    await _deliver(
      tester,
      'https://coves.social/c/gaming',
      delivery: LinkDelivery.warm,
      mounted: harness,
    );

    expect(find.byType(CommunityFeedScreen), findsOneWidget);
    expect(
      tester
          .widget<CommunityFeedScreen>(find.byType(CommunityFeedScreen))
          .identifier,
      'gaming',
    );
    expect(harness.router.canPop(), isTrue);

    harness.router.pop();
    await holdRouterFrames(tester);

    expect(harness.router.state.uri.path, '/login');
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(LoginScreen),
        matching: find.text('bob.example'),
      ),
      findsOneWidget,
    );
  });

  group('the OAuth callback keeps its existing route', () {
    const rows = [
      (signedIn: false, path: '/login', screen: LoginScreen),
      (signedIn: true, path: '/feed', screen: MainShellScreen),
    ];
    for (final row in rows) {
      testWidgets(
        'social.coves:/callback signed ${row.signedIn ? 'in' : 'out'} '
        'lands on ${row.path}',
        (tester) async {
          final captured = await recordSentryEvents(tester);
          final harness = await _deliver(
            tester,
            'social.coves:/callback?code=x&state=y',
            delivery: LinkDelivery.cold,
            signedIn: row.signedIn,
          );
          addTearDown(() => harness.dispose(tester));

          expect(_path(harness), row.path);
          expect(find.byType(row.screen), findsOneWidget);
          expect(find.text(_unopenableMessage), findsNothing);
          expect(captured, isEmpty);
        },
      );
    }
  });

  // Only the exact sign-in callback (no authority) keeps the /callback
  // redirect, as on Android; any other /callback form is a content link.
  group('social.coves://x/callback is a content link', () {
    for (final signedIn in [false, true]) {
      testWidgets('cold, signed ${signedIn ? 'in' : 'out'}: lands on /feed '
          'with the message, never /login', (tester) async {
        final harness = await _deliver(
          tester,
          'social.coves://x/callback',
          delivery: LinkDelivery.cold,
          signedIn: signedIn,
        );
        addTearDown(() => harness.dispose(tester));

        expect(find.byType(LoginScreen, skipOffstage: false), findsNothing);
        _expectUnopenableOnFeed(harness);
      });
    }

    testWidgets('warm over the Create tab: lands on /feed with the message '
        'and the composer keeps its draft', (tester) async {
      const draft = 'A post the link must not discard';
      final harness = _harness(signedIn: true, allowExternalRawRoutes: true);
      await harness.mount(tester);
      addTearDown(() => harness.dispose(tester));
      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.label == 'Create',
        ),
      );
      await holdRouterFrames(tester);
      final field = find
          .descendant(
            of: find.byType(CreatePostScreen),
            matching: find.byType(EditableText),
          )
          .first;
      await tester.enterText(field, draft);
      await tester.pump();

      await _deliver(
        tester,
        'social.coves://x/callback',
        delivery: LinkDelivery.warm,
        mounted: harness,
      );

      expect(find.byType(LoginScreen, skipOffstage: false), findsNothing);
      _expectUnopenableOnFeed(harness);
      expect(find.byType(CreatePostScreen), findsOneWidget);
      expect(tester.widget<EditableText>(field).controller.text, draft);
    });
  });

  group('post links open the post', () {
    const rows = [
      (
        uri: 'https://coves.social/c/gaming/post/alice.coves.social/3kpost',
        existing:
            'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
      ),
      (
        uri:
            'https://coves.social/c/other@coves.social/post/'
            'alice.coves.social/3kpost',
        existing:
            'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
      ),
      (
        uri: 'social.coves:/c/gaming/post/alice.coves.social/3kpost',
        existing: 'at://did:plc:alicecoves/social.coves.community.post/3kpost',
      ),
      (
        uri:
            'social.coves:/c/other@coves.social/post/'
            'alice.coves.social/3kpost',
        existing: 'at://did:plc:alicecoves/social.coves.community.post/3kpost',
      ),
    ];
    for (final row in rows) {
      testWidgets('${row.uri} with ${row.existing} existing', (tester) async {
        final harness = await _deliver(
          tester,
          row.uri,
          delivery: LinkDelivery.cold,
          configure: (harness) {
            _stubAlice(harness);
            _stubPosts(harness, existing: row.existing);
          },
        );
        addTearDown(() => harness.dispose(tester));

        _expectPostShown(tester, row.existing);
        verify(harness.shell.api.resolveHandle(handle: 'alice.coves.social'))
            .called(1);
        _expectPostsRequestedOnce(harness);
      });
    }

    testWidgets('a DID owner opens the post without resolving a handle', (
      tester,
    ) async {
      final harness = await _deliver(
        tester,
        'https://coves.social/c/gaming/post/did:plc:alicecoves/3kpost',
        delivery: LinkDelivery.cold,
        configure: (harness) => _stubPosts(
          harness,
          existing:
              'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
        ),
      );
      addTearDown(() => harness.dispose(tester));

      _expectPostShown(
        tester,
        'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
      );
      verifyNever(harness.shell.api.resolveHandle(handle: anyNamed('handle')));
      _expectPostsRequestedOnce(harness);
    });

    testWidgets('a warm post link stacks on the feed', (tester) async {
      final harness = await _deliver(
        tester,
        'https://coves.social/c/gaming/post/alice.coves.social/3kpost',
        delivery: LinkDelivery.warm,
        configure: (harness) {
          _stubAlice(harness);
          _stubPosts(
            harness,
            existing:
                'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
          );
        },
      );
      addTearDown(() => harness.dispose(tester));

      _expectPostShown(
        tester,
        'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
      );
      expect(harness.router.canPop(), isTrue);
    });

    testWidgets('neither post at-URI existing shows Post Not Found', (
      tester,
    ) async {
      final harness = await _deliver(
        tester,
        'https://coves.social/c/gaming/post/alice.coves.social/3kpost',
        delivery: LinkDelivery.cold,
        configure: (harness) {
          _stubAlice(harness);
          _stubPosts(harness, existing: null);
        },
      );
      addTearDown(() => harness.dispose(tester));

      // The existing state renders its title in both the app bar and the
      // body (see post_route_test.dart).
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Post Not Found'),
        ),
        findsOneWidget,
      );
      expect(find.byType(PostDetailScreen), findsNothing);
      _expectPostsRequestedOnce(harness);
    });

    testWidgets('a DID owner and getPosts 400 shows Post Not Found', (
      tester,
    ) async {
      final harness = await _deliver(
        tester,
        'https://coves.social/c/gaming/post/did:plc:alicecoves/3kpost',
        delivery: LinkDelivery.cold,
        configure: (harness) {
          when(harness.shell.api.getPosts(uris: anyNamed('uris')))
              .thenThrow(ApiException('Invalid request', statusCode: 400));
        },
      );
      addTearDown(() => harness.dispose(tester));

      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Post Not Found'),
        ),
        findsOneWidget,
      );
      expect(find.byType(PostDetailScreen), findsNothing);
      expect(find.text('Retry'), findsNothing);
    });
  });

  group('a post link whose author handle does not resolve', () {
    for (final statusCode in [400, 404]) {
      testWidgets('resolveHandle $statusCode shows the author state with a '
          'way to /feed', (tester) async {
        final harness = await _deliver(
          tester,
          'https://coves.social/c/gaming/post/alice.coves.social/3kpost',
          delivery: LinkDelivery.cold,
          configure: (harness) {
            when(
              harness.shell.api.resolveHandle(handle: 'alice.coves.social'),
            ).thenThrow(
              ApiException('Unable to resolve handle', statusCode: statusCode),
            );
            _stubPosts(harness, existing: null);
          },
        );
        addTearDown(() => harness.dispose(tester));

        expect(find.text(_authorNotFoundMessage), findsOneWidget);
        expect(find.byType(PostDetailScreen), findsNothing);
        expect(harness.router.canPop(), isFalse);

        await tester.tap(find.text('Go Back'));
        await holdRouterFrames(tester);

        expect(harness.router.state.uri.path, '/feed');
        expect(find.byType(MainShellScreen), findsOneWidget);
      });
    }
  });

  group('a post link that fails to load offers Retry', () {
    final rows = [
      (
        description: 'resolveHandle 503',
        failResolve: true,
        error: ApiException('Service unavailable', statusCode: 503),
      ),
      (
        description: 'resolveHandle network error',
        failResolve: true,
        error: NetworkException('Connection refused'),
      ),
      (
        description: 'getPosts 500',
        failResolve: false,
        error: ApiException('Internal error', statusCode: 500),
      ),
      (
        description: 'getPosts network error',
        failResolve: false,
        error: NetworkException('Connection refused'),
      ),
    ];
    for (final row in rows) {
      testWidgets('${row.description} then success: Retry resolves again and '
          'shows the post', (tester) async {
        final harness = await _deliver(
          tester,
          'https://coves.social/c/gaming/post/alice.coves.social/3kpost',
          delivery: LinkDelivery.cold,
          configure: (harness) {
            final api = harness.shell.api;
            var resolves = 0;
            when(api.resolveHandle(handle: 'alice.coves.social'))
                .thenAnswer((_) async {
                  resolves++;
                  if (row.failResolve && resolves == 1) {
                    throw row.error;
                  }
                  return 'did:plc:alicecoves';
                });
            var fetches = 0;
            when(api.getPosts(uris: anyNamed('uris'))).thenAnswer((call) async {
              fetches++;
              if (!row.failResolve && fetches == 1) {
                throw row.error;
              }
              return _postsAnswer(
                call.namedArguments[#uris] as List<String>,
                existing: 'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
              );
            });
          },
        );
        addTearDown(() => harness.dispose(tester));

        expect(find.text('Retry'), findsOneWidget);
        expect(find.byType(PostDetailScreen), findsNothing);

        await tester.tap(find.text('Retry'));
        await holdRouterFrames(tester);

        _expectPostShown(
          tester,
          'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
        );
        verify(harness.shell.api.resolveHandle(handle: 'alice.coves.social'))
            .called(2);
      });
    }
  });

  for (final delivery in LinkDelivery.values) {
    testWidgets('post #comment- fragment highlights another author’s hidden '
        'reply inline (${delivery.name})', (tester) async {
      const postUri =
          'at://did:plc:alicecoves/social.coves.community.postv2/3kpost';
      final parent = _bobComment('parent', replyCount: 1);
      final reply = _bobComment(
        '3kcomment',
        parent: CommentRef(uri: parent.comment.uri, cid: parent.comment.cid),
      );
      final harness = await _deliver(
        tester,
        'https://coves.social/c/gaming/post/alice.coves.social/3kpost'
        '#comment-3kcomment',
        delivery: delivery,
        configure: (harness) {
          _stubAlice(harness);
          _stubPosts(harness, existing: postUri, commentCount: 2);
          _stubComments(
            harness,
            thread: [parent.copyWith(hasMore: true)],
            subtrees: {
              '3kcomment': reply,
              'parent': parent.copyWith(replies: [reply]),
            },
          );
        },
      );
      addTearDown(() => harness.dispose(tester));
      await holdRouterFrames(tester);

      _expectPostShown(tester, postUri);
      expect(find.byType(FocusedThreadScreen), findsNothing);
      expect(find.text('Comment parent').hitTestable(), findsOneWidget);
      expect(find.text('Comment 3kcomment').hitTestable(), findsOneWidget);
      final highlighted = tester
          .widgetList<CommentCard>(find.byType(CommentCard))
          .where((card) => card.isHighlighted);
      expect(highlighted.single.comment.uri, reply.comment.uri);
    });
  }

  group('comment links open the post focused on the comment', () {
    const commentUri =
        'at://did:plc:bobcoves/social.coves.community.comment/3kcomment';
    const rows = [
      (
        description: 'handle commenter',
        uri:
            'https://coves.social/c/gaming/post/alice.coves.social/3kpost/'
            'comment/bob.coves.social/3kcomment',
        resolved: ['alice.coves.social', 'bob.coves.social'],
      ),
      (
        description: 'DID commenter',
        uri:
            'https://coves.social/c/gaming/post/alice.coves.social/3kpost/'
            'comment/did:plc:bobcoves/3kcomment',
        resolved: ['alice.coves.social'],
      ),
    ];
    for (final row in rows) {
      testWidgets('${row.description}: ${row.uri}', (tester) async {
        final harness = await _deliver(
          tester,
          row.uri,
          delivery: LinkDelivery.cold,
          configure: (harness) {
            _stubAlice(harness);
            when(harness.shell.api.resolveHandle(handle: 'bob.coves.social'))
                .thenAnswer((_) async => 'did:plc:bobcoves');
            _stubPosts(
              harness,
              existing: 'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
              commentCount: 1,
            );
            _stubComments(harness, thread: [_bobComment('3kcomment')]);
          },
        );
        addTearDown(() => harness.dispose(tester));

        _expectPostShown(
          tester,
          'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
        );
        expect(_focusCommentUri(tester), commentUri);
        expect(
          verify(
            harness.shell.api.resolveHandle(handle: captureAnyNamed('handle')),
          ).captured,
          unorderedEquals(row.resolved),
        );
        _expectPostsRequestedOnce(harness);
      });
    }

    final commenterErrors = [
      (
        description: '400',
        error: ApiException('Unable to resolve handle', statusCode: 400),
      ),
      (
        description: '404',
        error: ApiException('Unable to resolve handle', statusCode: 404),
      ),
      (
        description: '503',
        error: ApiException('Service unavailable', statusCode: 503),
      ),
      (
        description: 'network error',
        error: NetworkException('Connection refused'),
      ),
    ];
    for (final row in commenterErrors) {
      testWidgets('commenter resolveHandle ${row.description} opens the post '
          'without focus', (tester) async {
        final harness = await _deliver(
          tester,
          'https://coves.social/c/gaming/post/alice.coves.social/3kpost/'
          'comment/bob.coves.social/3kcomment',
          delivery: LinkDelivery.cold,
          configure: (harness) {
            _stubAlice(harness);
            when(harness.shell.api.resolveHandle(handle: 'bob.coves.social'))
                .thenThrow(row.error);
            _stubPosts(
              harness,
              existing: 'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
            );
          },
        );
        addTearDown(() => harness.dispose(tester));

        _expectPostShown(
          tester,
          'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
        );
        expect(_focusCommentUri(tester), isNull);
        expect(find.text(_authorNotFoundMessage), findsNothing);
        expect(find.text('Retry'), findsNothing);
      });
    }

    testWidgets('a comment missing from the thread and its subtree opens the '
        'post at the top', (tester) async {
      final harness = await _deliver(
        tester,
        'https://coves.social/c/gaming/post/alice.coves.social/3kpost/'
        'comment/bob.coves.social/3kcomment',
        delivery: LinkDelivery.cold,
        configure: (harness) {
          _stubAlice(harness);
          when(harness.shell.api.resolveHandle(handle: 'bob.coves.social'))
              .thenAnswer((_) async => 'did:plc:bobcoves');
          _stubPosts(
            harness,
            existing:
                'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
            commentCount: 40,
          );
          _stubComments(
            harness,
            thread: [for (var i = 0; i < 40; i++) _bobComment('filler$i')],
          );
        },
      );
      addTearDown(() => harness.dispose(tester));
      // Let the focus attempt page through the thread and give up.
      await holdRouterFrames(tester);

      _expectPostShown(
        tester,
        'at://did:plc:alicecoves/social.coves.community.postv2/3kpost',
      );
      expect(_focusCommentUri(tester), commentUri);
      expect(find.byType(FullScreenError), findsNothing);
      expect(find.byType(NotFoundError), findsNothing);
      final position = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(PostDetailScreen),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      expect(position.pixels, 0);
    });
  });
}
