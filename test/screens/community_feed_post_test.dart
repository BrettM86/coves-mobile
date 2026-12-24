import 'dart:async';

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/compose/community_picker_screen.dart';
import 'package:coves_flutter/screens/home/create_post_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/widgets/sign_in_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/create_post_harness.dart' as compose;
import '../test_helpers/fake_providers.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

void main() {
  late MockCovesApiService api;
  late List<String> feedReads;
  Completer<CreatePostResponse>? pendingCreate;
  const created = CreatePostResponse(
    uri: 'at://did:plc:testuser/social.coves.community.post/created',
    cid: 'created-cid',
  );

  setUp(() {
    api = MockCovesApiService();
    feedReads = [];
    pendingCreate = null;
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
    ).thenAnswer((invocation) async {
      feedReads.add(invocation.namedArguments[#community] as String);
      return TimelineResponse(feed: const []);
    });
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    when(
      api.createPost(
        community: communityFeedTestDid,
        title: 'Morning light',
        content: anyNamed('content'),
        facets: anyNamed('facets'),
        embed: anyNamed('embed'),
        langs: anyNamed('langs'),
        labels: anyNamed('labels'),
      ),
    ).thenAnswer((_) => pendingCreate?.future ?? Future.value(created));
  });

  Future<void> openComposer(WidgetTester tester) async {
    final auth = FakeAuthProvider(
      signedInDid: 'did:plc:testuser',
      signedInHandle: 'viewer.test',
    );
    addTearDown(auth.dispose);
    await pumpCommunityFeedScreen(
      tester,
      api,
      auth: auth,
      withProfileRoute: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('Test Cove'), findsOneWidget);
    expect(find.byTooltip('Create post').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Create post'));
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'Morning light',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Post'));
  }

  testWidgets('publishing replaces the community composer with the post '
      'and leaves the main tab draft intact', (tester) async {
    final auth = compose.FakeAuthProvider();
    addTearDown(auth.dispose);
    await compose.pumpWithPostDetailProviders(tester, auth: auth, api: api);
    final title = find.widgetWithText(TextField, 'Title');
    await tester.enterText(title, 'Unrelated draft');
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    final result = navigator.push(
      CreatePostScreen.routeForCommunity(buildFeedTestCommunity()),
    );
    await tester.pumpAndSettle();
    await submit(tester);
    await tester.pumpAndSettle();
    expect(find.byType(PostDetailScreen), findsOneWidget);
    expect(find.byType(CreatePostScreen, skipOffstage: false), findsOneWidget);
    expect((await result)?.communityDid, communityFeedTestDid);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Unrelated draft'), findsOneWidget);
  });

  testWidgets('the community feed refreshes only after detail closes', (
    tester,
  ) async {
    await openComposer(tester);
    expect(feedReads, [communityFeedTestDid]);
    await submit(tester);
    await tester.pumpAndSettle();
    expect(find.byType(PostDetailScreen), findsOneWidget);
    expect(feedReads, [communityFeedTestDid]);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(CommunityFeedScreen), findsOneWidget);
    expect(feedReads, [communityFeedTestDid, communityFeedTestDid]);
  });

  testWidgets('pending creation blocks back, Close and community selection', (
    tester,
  ) async {
    final create = Completer<CreatePostResponse>();
    pendingCreate = create;
    await openComposer(tester);
    await submit(tester);
    await pumpFrames(tester);
    expect(find.byType(CreatePostScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await pumpFrames(tester);
    expect(find.byType(CreatePostScreen), findsOneWidget);
    expect(find.text('Discard'), findsNothing);
    await tester.tap(find.byTooltip('Close'), warnIfMissed: false);
    await pumpFrames(tester);
    expect(find.byType(CreatePostScreen), findsOneWidget);
    expect(find.text('Discard'), findsNothing);
    await tester.tap(find.text('Test Cove'), warnIfMissed: false);
    await pumpFrames(tester);
    expect(find.byType(CommunityPickerScreen), findsNothing);
    create.complete(created);
    await tester.pumpAndSettle();
    expect(find.byType(PostDetailScreen), findsOneWidget);
  });

  testWidgets('publishing under a dialog leaves it open above the feed', (
    tester,
  ) async {
    final create = Completer<CreatePostResponse>();
    pendingCreate = create;
    await openComposer(tester);
    await submit(tester);
    await pumpFrames(tester);
    final answer = showDialog<bool>(
      context: tester.element(find.byType(CreatePostScreen)),
      builder: (context) => AlertDialog(
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Dismiss'),
          ),
        ],
      ),
    );
    await pumpFrames(tester);
    create.complete(created);
    await tester.pumpAndSettle();

    expect(find.text('Dismiss').hitTestable(), findsOneWidget);
    expect(find.byType(PostDetailScreen, skipOffstage: false), findsNothing);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
    expect(find.byType(CreatePostScreen, skipOffstage: false), findsNothing);
    expect(find.byTooltip('Create post').hitTestable(), findsOneWidget);
    expect(feedReads, [communityFeedTestDid, communityFeedTestDid]);
    verify(
      api.createPost(
        community: anyNamed('community'),
        title: anyNamed('title'),
        content: anyNamed('content'),
        facets: anyNamed('facets'),
        embed: anyNamed('embed'),
        langs: anyNamed('langs'),
        labels: anyNamed('labels'),
      ),
    ).called(1);
  });

  testWidgets('a guest tapping Create post is asked to sign in, not shown '
      'the composer', (tester) async {
    await pumpCommunityFeedScreen(tester, api);
    await tester.pumpAndSettle();
    expect(find.text('Test Cove'), findsOneWidget);
    expect(find.byTooltip('Create post').hitTestable(), findsOneWidget);

    await tester.tap(find.byTooltip('Create post'));
    await tester.pumpAndSettle();

    expect(find.byType(SignInDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SignInDialog),
        matching: find.text('You need to sign in to create posts.'),
      ),
      findsOneWidget,
    );
    expect(find.byType(CreatePostScreen, skipOffstage: false), findsNothing);

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(SignInDialog), findsNothing);
    expect(find.byType(CommunityFeedScreen), findsOneWidget);
    expect(find.byTooltip('Create post').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the preselected community draft needs confirmation on back '
      'and Close', (tester) async {
    await openComposer(tester);

    final composer = find.byType(CreatePostScreen);
    expect(composer, findsOneWidget);
    expect(find.byType(SignInDialog), findsNothing);
    expect(
      find.descendant(of: composer, matching: find.text('Test Cove')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: composer, matching: find.text('Select a community')),
      findsNothing,
    );

    // A title alone makes the form valid only if the community was really
    // selected, rather than merely displayed as a label.
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'A post');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Post'))
          .onPressed,
      isNotNull,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('A post'), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();

    expect(feedReads, [communityFeedTestDid]);
    expect(find.byType(CreatePostScreen, skipOffstage: false), findsNothing);
    expect(find.byType(CommunityFeedScreen), findsOneWidget);
    expect(find.text('Test Cove'), findsOneWidget);
    expect(find.byTooltip('Create post').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
