// A community moderator removes a post from the community through the post
// menu, run through the real router: from a cold-loaded detail the
// community tombstone replaces the post in place; from a home feed card the
// tombstone takes the card's place in the feed. Failures keep or close the
// sheet per the error.
import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/main.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/community_guidelines_provider.dart';
import 'package:coves_flutter/providers/eula_provider.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/widgets/feed_page.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/bluesky_import_test_helpers.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/first_sign_in_test_helpers.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const _moderatorDid = 'did:plc:moderator';
const _communityDid = 'did:plc:community';
const _postUri = 'at://did:plc:author/social.coves.community.post/p1';
const _survivorUri =
    'at://did:plc:community/social.coves.community.post/survivor';
const _postTitle = 'Post to moderate';
const _rereadTitle = 'Post as re-read';
const _survivorTitle = 'Post that stays';

final _encodedPostPath = '/post/${Uri.encodeComponent(_postUri)}';

class _AcceptedEulaProvider extends EulaProvider {
  @override
  bool get hasAccepted => true;

  @override
  bool get isLoading => false;
}

class _AcceptedGuidelinesProvider extends CommunityGuidelinesProvider {
  @override
  bool get hasAccepted => true;

  @override
  bool get isLoading => false;
}

/// Post P by someone other than the moderator, granting community remove
/// when [canRemove].
PostView _postView({bool canRemove = true, String title = _postTitle}) =>
    PostView(
      uri: _postUri,
      cid: 'cid-p1',
      rkey: 'p1',
      author: AuthorView(did: 'did:plc:author', handle: 'author.coves.test'),
      community: CommunityRef(did: _communityDid, name: 'testcove'),
      createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
      indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
      record: PostRecord(title: title, content: 'Body of P'),
      stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
      viewer: ViewerState(
        communityModeration: canRemove
            ? {CommunityModerationCapability.remove}
            : const {},
      ),
    );

FeedViewPost _survivor() => FeedViewPost(
  post: PostView(
    uri: _survivorUri,
    cid: 'cid-survivor',
    rkey: 'survivor',
    author: AuthorView(did: 'did:plc:author', handle: 'author.coves.test'),
    community: CommunityRef(did: _communityDid, name: 'testcove'),
    createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
    indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
    record: const PostRecord(title: _survivorTitle, content: 'Body'),
    stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
  ),
);

const _communityRemoved = PostGetCommunityRemoved(
  uri: _postUri,
  code: 'off-topic',
);

const _removed = CommunityMutationResult(
  uri: _postUri,
  version: 4,
  actionId: 'A1',
  alreadyApplied: false,
);

/// A signed-in community moderator's API (not an instance admin): the home
/// feeds list P and the survivor, comments are empty, and the community
/// state of P is accepted at version 3. post.get and removePost are left to
/// each test.
MockCovesApiService _moderatorApi() {
  final api = MockCovesApiService();
  stubNoFirstSignIn(api);
  final page = TimelineResponse(
    feed: [
      FeedViewPost(post: _postView()),
      _survivor(),
    ],
  );
  when(api.getViewerAuthority())
      .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
  stubNoBlueskyProfileImport(api);
  when(api.getUnreadCount()).thenAnswer((_) async => 0);
  when(api.getProfile(actor: anyNamed('actor'))).thenAnswer(
    (_) async => UserProfile(did: _moderatorDid, handle: 'moderator.test'),
  );
  when(api.getCommunity(community: anyNamed('community'))).thenAnswer(
    (_) async =>
        CommunityView(did: _communityDid, name: 'testcove', displayName: 'TC'),
  );
  when(
    api.getDiscover(
      sort: anyNamed('sort'),
      timeframe: anyNamed('timeframe'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
    ),
  ).thenAnswer((_) async => page);
  when(
    api.getTimeline(
      sort: anyNamed('sort'),
      timeframe: anyNamed('timeframe'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
    ),
  ).thenAnswer((_) async => page);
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
  when(api.getCommunityState(_postUri)).thenAnswer(
    (_) async => const CommunityModerationState(
      community: _communityDid,
      subject: _postUri,
      kind: CommunityModerationKind.post,
      version: 3,
      postStatus: CommunityPostStatus.accepted,
    ),
  );
  return api;
}

/// Answers every removePost with [answer].
void _answerRemovePost(
  MockCovesApiService api,
  Future<CommunityMutationResult> Function() answer,
) {
  when(
    api.removePost(
      subjectUri: anyNamed('subjectUri'),
      code: anyNamed('code'),
      reason: anyNamed('reason'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) => answer());
}

/// Answers post.get with [first], then with [later] on every re-read.
void _answerPostGets(
  MockCovesApiService api, {
  required PostGetResult first,
  required Future<PostGetResult> Function() later,
}) {
  var postGets = 0;
  when(api.getPost(_postUri)).thenAnswer((_) async {
    postGets++;
    return postGets == 1 ? first : later();
  });
}

/// Pumps the app as main.dart wires it, signed in as the moderator, on a
/// phone-sized view, through the real router. With [initialLocation] the
/// router starts there; otherwise it lands on the home feed.
Future<ViewerAuthorityProvider> _pumpApp(
  WidgetTester tester, {
  required MockCovesApiService api,
  String? initialLocation,
}) async {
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
  final router = createRouter(
    auth,
    _AcceptedEulaProvider(),
    _AcceptedGuidelinesProvider(),
  );
  addTearDown(router.dispose);
  if (initialLocation != null) {
    router.go(initialLocation);
  }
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
      child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
    ),
  );
  await pumpFrames(tester);
  return authority;
}

/// Pumps the app on P's cold-loaded detail.
Future<ViewerAuthorityProvider> _pumpDetail(
  WidgetTester tester,
  MockCovesApiService api,
) async {
  final authority = await _pumpApp(
    tester,
    api: api,
    initialLocation: _encodedPostPath,
  );
  expect(_detail, findsOneWidget);
  return authority;
}

Finder _home(FeedType type) => find.byWidgetPredicate(
  (widget) => widget is FeedPage && widget.feedType == type,
  skipOffstage: false,
);

/// The card for [uri] on the Discover home feed, onstage or not.
Finder _homeCard(String uri) => find.descendant(
  of: _home(FeedType.discover),
  matching: find.byWidgetPredicate(
    (widget) => widget is PostCard && widget.post.post.uri == uri,
    skipOffstage: false,
  ),
  skipOffstage: false,
);

final Finder _detail = find.byType(PostDetailScreen, skipOffstage: false);

final Finder _sheet = find.byType(BottomSheet);

/// The sheet's "Remove" confirm button.
Finder get _confirmButton => find.ancestor(
  of: find.descendant(of: _sheet, matching: find.text('Remove')),
  matching: find.bySubtype<ButtonStyleButton>(),
);

const _sheetTitle = 'Remove from community';
const _tooLong = 'Message is too long (maximum 1,000 characters).';

Future<void> _openDetailMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('More options'));
  await pumpFrames(tester);
}

/// Picks Remove in the open menu and waits for the community sheet.
Future<void> _openCommunitySheet(WidgetTester tester) async {
  // The menu is open.
  expect(find.text('Report post'), findsOneWidget);
  expect(find.text('Remove'), findsOneWidget);
  await tester.tap(find.text('Remove'));
  await pumpFrames(tester);
  expect(find.text(_sheetTitle), findsOneWidget);
}

Future<void> _chooseCode(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(of: _sheet, matching: find.text(label)));
  await pumpFrames(tester);
}

/// Presses Remove in the sheet and lets the requests and the re-read land.
Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(_confirmButton);
  await tester.pump();
  await tester.pump();
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// Opens the detail menu's community sheet, picks [code] and confirms.
Future<void> _removeFromDetail(
  WidgetTester tester, {
  String code = 'Spam',
}) async {
  await _openDetailMenu(tester);
  await _openCommunitySheet(tester);
  await _chooseCode(tester, code);
  await _confirm(tester);
}

/// Unmounts the tree and runs out the snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() {
    provideDummy<PostGetResult>(const PostGetNotFound(_postUri));
    provideDummy<CommunityModerationState>(
      const CommunityModerationState(
        community: _communityDid,
        subject: _postUri,
        kind: CommunityModerationKind.post,
        version: 0,
      ),
    );
    provideDummy<CommunityMutationResult>(_removed);
  });

  testWidgets('B12 ACCEPTANCE removing as Off topic from detail shows the '
      'community tombstone in place', (tester) async {
    final api = _moderatorApi();
    _answerRemovePost(api, () async => _removed);
    _answerPostGets(
      api,
      first: PostGetSuccess(_postView()),
      later: () async => _communityRemoved,
    );
    await _pumpDetail(tester, api);

    await _removeFromDetail(tester, code: 'Off topic');

    expect(
      verify(
        api.removePost(
          subjectUri: anyNamed('subjectUri'),
          code: captureAnyNamed('code'),
          reason: anyNamed('reason'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).captured,
      [CommunityRemovalCode.offTopic],
    );
    expect(find.text(_sheetTitle), findsNothing);
    expect(find.text('Post Removed'), findsWidgets);
    expect(
      find.textContaining('[Removed by community moderator]'),
      findsWidgets,
    );
    expect(find.text(_postTitle), findsNothing);
    expect(find.text('Post removed from the community.'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('B12 a removal the server had already applied says so', (
    tester,
  ) async {
    final api = _moderatorApi();
    _answerRemovePost(
      api,
      () async => const CommunityMutationResult(
        uri: _postUri,
        version: 3,
        alreadyApplied: true,
      ),
    );
    _answerPostGets(
      api,
      first: PostGetSuccess(_postView()),
      later: () async => _communityRemoved,
    );
    await _pumpDetail(tester, api);

    await _removeFromDetail(tester);

    expect(find.text(_sheetTitle), findsNothing);
    expect(
      find.text('This post was already removed from the community.'),
      findsOneWidget,
    );
    expect(find.text('Post removed from the community.'), findsNothing);
    expect(find.text('Post Removed'), findsWidgets);
    await _finish(tester);
  });

  testWidgets('B12 a removal whose detail re-read fails says the view could '
      'not refresh', (tester) async {
    final api = _moderatorApi();
    _answerRemovePost(api, () async => _removed);
    _answerPostGets(
      api,
      first: PostGetSuccess(_postView()),
      later: () => Future.error(ApiException('Server error', statusCode: 500)),
    );
    await _pumpDetail(tester, api);

    await _removeFromDetail(tester);

    expect(find.text(_sheetTitle), findsNothing);
    expect(
      find.text('Post removed, but the view could not refresh.'),
      findsOneWidget,
    );
    expect(find.text('Post removed from the community.'), findsNothing);
    await _finish(tester);
  });

  testWidgets('B12 removing from a home feed card leaves the community '
      'tombstone in its place', (tester) async {
    final api = _moderatorApi();
    _answerRemovePost(api, () async => _removed);
    when(api.getPost(_postUri)).thenAnswer((_) async => _communityRemoved);
    await _pumpApp(tester, api: api);
    expect(_homeCard(_postUri), findsOneWidget);
    expect(_homeCard(_survivorUri), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: _homeCard(_postUri),
        matching: find.byTooltip('Post options'),
      ),
    );
    await pumpFrames(tester);
    await _openCommunitySheet(tester);
    await _chooseCode(tester, 'Spam');
    await _confirm(tester);

    expect(find.text(_sheetTitle), findsNothing);
    final home = _home(FeedType.discover);
    expect(
      find.descendant(
        of: home,
        matching: find.text('[Removed by community moderator]'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: home, matching: find.text(_postTitle)),
      findsNothing,
    );
    expect(_homeCard(_survivorUri), findsOneWidget);
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: home,
              matching: find.text('[Removed by community moderator]'),
            ),
          )
          .dy,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(of: home, matching: find.text(_survivorTitle)),
            )
            .dy,
      ),
    );
    expect(find.text('Post removed from the community.'), findsOneWidget);
    await _finish(tester);
  });

  group('B13 message length in the sheet', () {
    for (final row in <({String name, String message, bool tooLong})>[
      (
        name: '1,001 characters is too long',
        message: 'a' * 1001,
        tooLong: true,
      ),
      (
        name: 'one character over 10,000 bytes is too long',
        message: 'a${'́' * 5000}',
        tooLong: true,
      ),
      (
        name: '1,000 characters padded with spaces is allowed',
        message: ' ${'a' * 1000} ',
        tooLong: false,
      ),
    ]) {
      testWidgets('B13 ${row.name}', (tester) async {
        final api = _moderatorApi();
        _answerPostGets(
          api,
          first: PostGetSuccess(_postView()),
          later: () async => _communityRemoved,
        );
        await _pumpDetail(tester, api);
        await _openDetailMenu(tester);
        await _openCommunitySheet(tester);
        await _chooseCode(tester, 'Spam');

        await tester.enterText(
          find.descendant(of: _sheet, matching: find.byType(TextField)),
          row.message,
        );
        await pumpFrames(tester);

        expect(
          find.text(_tooLong),
          row.tooLong ? findsOneWidget : findsNothing,
        );
        final onPressed = tester
            .widget<ButtonStyleButton>(_confirmButton)
            .onPressed;
        expect(onPressed, row.tooLong ? isNull : isNotNull);
        verifyNever(
          api.removePost(
            subjectUri: anyNamed('subjectUri'),
            code: anyNamed('code'),
            reason: anyNamed('reason'),
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
          ),
        );
        await _finish(tester);
      });
    }
  });

  group('B14 failures from the detail', () {
    for (final row
        in <
          ({
            String name,
            void Function(MockCovesApiService api) fail,
            String message,
            bool closesSheet,
          })
        >[
          (
            name: 'removePost StateConflict',
            fail: (api) => _answerRemovePost(
              api,
              () => Future.error(
                ApiException(
                  'Conflict',
                  statusCode: 409,
                  errorCode: 'StateConflict',
                ),
              ),
            ),
            message: 'Someone else acted on this first. Confirm again.',
            closesSheet: false,
          ),
          (
            name: 'removePost RateLimitExceeded',
            fail: (api) => _answerRemovePost(
              api,
              () => Future.error(
                ApiException(
                  'slow down',
                  statusCode: 429,
                  errorCode: 'RateLimitExceeded',
                ),
              ),
            ),
            message:
                'You have reached the removal limit for now. Try again later.',
            closesSheet: false,
          ),
          (
            name: 'removePost PostNotFound',
            fail: (api) => _answerRemovePost(
              api,
              () => Future.error(
                ApiException(
                  'gone',
                  statusCode: 404,
                  errorCode: 'PostNotFound',
                ),
              ),
            ),
            message: 'This post no longer exists.',
            // A deleted post leaves nothing to retry: the sheet closes on
            // the re-read.
            closesSheet: true,
          ),
          (
            name: 'removePost Forbidden',
            fail: (api) => _answerRemovePost(
              api,
              () => Future.error(
                ApiException(
                  'forbidden',
                  statusCode: 403,
                  errorCode: 'Forbidden',
                ),
              ),
            ),
            message: 'You are no longer a moderator of this community.',
            closesSheet: true,
          ),
          (
            name: 'getCommunityState Forbidden',
            fail: (api) {
              when(api.getCommunityState(_postUri)).thenAnswer(
                (_) => Future.error(
                  ApiException(
                    'forbidden',
                    statusCode: 403,
                    errorCode: 'Forbidden',
                  ),
                ),
              );
              _answerRemovePost(
                api,
                () async => throw StateError('removePost must not be sent'),
              );
            },
            message: 'You are no longer a moderator of this community.',
            closesSheet: true,
          ),
        ]) {
      testWidgets('B14 ${row.name}', (tester) async {
        final api = _moderatorApi();
        row.fail(api);
        // The re-read answers P without community tools.
        _answerPostGets(
          api,
          first: PostGetSuccess(_postView()),
          later: () async =>
              PostGetSuccess(_postView(canRemove: false, title: _rereadTitle)),
        );
        final authority = await _pumpDetail(tester, api);

        await _removeFromDetail(tester);

        if (!row.closesSheet) {
          expect(find.text(_sheetTitle), findsOneWidget);
          expect(
            find.descendant(of: _sheet, matching: find.text(row.message)),
            findsOneWidget,
          );
          await _finish(tester);
          return;
        }
        expect(find.text(_sheetTitle), findsNothing);
        expect(find.text(row.message), findsOneWidget);
        expect(authority.isRevoked, isFalse);
        expect(
          find.descendant(of: _detail, matching: find.text(_rereadTitle)),
          findsOneWidget,
        );
        await _openDetailMenu(tester);
        expect(find.text('Report post'), findsOneWidget);
        expect(find.text('Remove'), findsNothing);
        await _finish(tester);
      });
    }
  });

  testWidgets('B14 removePost Forbidden whose re-read fails still drops '
      'Remove from the menu', (tester) async {
    final api = _moderatorApi();
    _answerRemovePost(
      api,
      () => Future.error(
        ApiException('forbidden', statusCode: 403, errorCode: 'Forbidden'),
      ),
    );
    _answerPostGets(
      api,
      first: PostGetSuccess(_postView()),
      later: () => Future.error(ApiException('Server error', statusCode: 500)),
    );
    final authority = await _pumpDetail(tester, api);

    await _removeFromDetail(tester);

    expect(find.text(_sheetTitle), findsNothing);
    expect(
      find.text('You are no longer a moderator of this community.'),
      findsOneWidget,
    );
    expect(authority.isRevoked, isFalse);
    // The shown post stays, without its community tools.
    expect(
      find.descendant(of: _detail, matching: find.text(_postTitle)),
      findsOneWidget,
    );
    await _openDetailMenu(tester);
    expect(find.text('Report post'), findsOneWidget);
    expect(find.text('Remove'), findsNothing);
    await _finish(tester);
  });

  testWidgets('B12 a removal whose detail re-read is cut short by leaving '
      'the detail does not say the view could not refresh', (tester) async {
    final api = _moderatorApi();
    _answerRemovePost(api, () async => _removed);
    final reread = Completer<PostGetResult>();
    _answerPostGets(
      api,
      first: PostGetSuccess(_postView()),
      later: () => reread.future,
    );
    await _pumpDetail(tester, api);

    await _removeFromDetail(tester);
    expect(find.text(_sheetTitle), findsNothing);

    // The re-read is still out: leave the detail for the feed.
    GoRouter.of(tester.element(_detail)).go('/feed');
    await pumpFrames(tester);
    expect(_detail, findsNothing);
    reread.complete(_communityRemoved);
    await pumpFrames(tester);

    expect(
      find.text('Post removed, but the view could not refresh.'),
      findsNothing,
    );
    expect(find.text('Post removed from the community.'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('B14 removePost ModerationUnavailable keeps the sheet locked '
      'and Try again re-sends the same submission', (tester) async {
    final api = _moderatorApi();
    var removes = 0;
    _answerRemovePost(api, () async {
      removes++;
      if (removes == 1) {
        throw ApiException(
          'unavailable',
          statusCode: 503,
          errorCode: 'ModerationUnavailable',
        );
      }
      return _removed;
    });
    _answerPostGets(
      api,
      first: PostGetSuccess(_postView()),
      later: () async => _communityRemoved,
    );
    await _pumpDetail(tester, api);

    await _removeFromDetail(tester);

    expect(find.text(_sheetTitle), findsOneWidget);
    expect(
      find.descendant(
        of: _sheet,
        matching: find.text(
          'Moderation is temporarily unavailable. Try again.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _sheet, matching: find.text('Try again')),
      findsOneWidget,
    );
    final radios = tester.widgetList<RadioListTile<CommunityRemovalCode>>(
      find.descendant(
        of: _sheet,
        matching: find.byType(RadioListTile<CommunityRemovalCode>),
      ),
    );
    expect(radios, isNotEmpty);
    expect(radios.every((radio) => radio.enabled == false), isTrue);

    await tester.tap(
      find.descendant(of: _sheet, matching: find.text('Try again')),
    );
    await tester.pump();
    await tester.pump();
    await pumpFrames(tester);
    await pumpFrames(tester);

    final keys = verify(
      api.removePost(
        subjectUri: anyNamed('subjectUri'),
        code: anyNamed('code'),
        reason: anyNamed('reason'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: captureAnyNamed('idempotencyKey'),
      ),
    ).captured;
    expect(keys, hasLength(2));
    expect(keys[1], keys[0]);
    verify(api.getCommunityState(_postUri)).called(1);
    expect(find.text(_sheetTitle), findsNothing);
    expect(find.text('Post removed from the community.'), findsOneWidget);
    await _finish(tester);
  });
}
