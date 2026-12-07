// Hands links to the app the way the platform does, and stubs the API for
// the screens the supported links open.

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'notifications_shell_harness.dart';
import 'test_mocks.dart';

enum LinkDelivery { cold, warm }

/// Makes [uri] the platform's initial route, as a cold start on a link
/// does. Call it before the router is built; mount the router on its
/// initial location (`keepInitialLocation`).
void setColdLink(WidgetTester tester, String uri) {
  tester.platformDispatcher.defaultRouteNameTestValue = uri;
  addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
}

/// Delivers [uri] to the mounted app as a warm link (the platform's
/// pushRouteInformation), then pumps the router's frames. [afterEachPump]
/// runs once the message is handled and after every frame.
Future<void> deliverWarmLink(
  WidgetTester tester,
  String uri, {
  void Function()? afterEachPump,
}) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    SystemChannels.navigation.codec.encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': uri, 'state': null}),
    ),
    (_) {},
  );
  afterEachPump?.call();
  await holdRouterFrames(tester, afterEachPump: afterEachPump);
}

/// [screen] is open exactly once; after [router] navigates to /feed it is
/// gone and does not come back.
Future<void> expectOpenedOnce(
  WidgetTester tester,
  GoRouter router,
  Type screen,
) async {
  final built = find.byType(screen, skipOffstage: false);
  expect(built, findsOneWidget);
  expect(find.byType(screen), findsOneWidget);

  router.go('/feed');
  await holdRouterFrames(tester);
  expect(router.state.uri.path, '/feed');
  expect(built, findsNothing);
  await holdRouterFrames(tester);
  expect(router.state.uri.path, '/feed');
  expect(built, findsNothing);
}

/// Stubs what the linked screens load: community `gaming`, profile
/// `alice.coves.social`, and empty feeds, author posts and comments.
void stubLinkTargets(MockCovesApiService api) {
  when(api.getCommunity(community: anyNamed('community'))).thenAnswer(
    (_) async => CommunityView(did: 'did:plc:gaming', name: 'gaming'),
  );
  when(
    api.getCommunityFeed(
      community: anyNamed('community'),
      sort: anyNamed('sort'),
      timeframe: anyNamed('timeframe'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
    ),
  ).thenAnswer((_) async => TimelineResponse(feed: const []));
  when(api.getProfile(actor: 'alice.coves.social')).thenAnswer(
    (_) async =>
        UserProfile(did: 'did:plc:alicecoves', handle: 'alice.coves.social'),
  );
  when(
    api.getAuthorPosts(
      actor: anyNamed('actor'),
      filter: anyNamed('filter'),
      community: anyNamed('community'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
    ),
  ).thenAnswer((_) async => TimelineResponse(feed: const []));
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
  ).thenAnswer((_) async => CommentsResponse(post: null, comments: const []));
}

/// Records every Sentry event the app sends, dropping it before transport.
Future<List<SentryEvent>> recordSentryEvents(WidgetTester tester) async {
  final captured = <SentryEvent>[];
  await tester.runAsync(
    () => Sentry.init(
      (options) => options
        ..dsn = 'https://public@example.invalid/1'
        ..beforeSend = (event, hint) {
          captured.add(event);
          return null;
        },
    ),
  );
  addTearDown(() => tester.runAsync(Sentry.close));
  return captured;
}
