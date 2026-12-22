// Acceptance test for comment editing: from post detail, the author's own
// comment opens in the edit screen, saves through CommentService, and the
// card shows the saved text while reads still serve the old text. The edit
// screen's NSFW switch reaches the saved record's self-labels.

import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:coves_flutter/screens/home/focused_thread_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comment_service.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/streamable_service.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/post_action_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/comment_removal_fixtures.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

const _viewerDid = 'did:plc:viewer';
const _ownUri = 'at://did:plc:viewer/social.coves.community.comment/own';
const _oldText = 'My comment before the edit';
const _newText = 'My comment after the edit';
const _nsfwAndSpoiler = <String, dynamic>{
  r'$type': 'com.atproto.label.defs#selfLabels',
  'values': [
    {'val': 'nsfw'},
    {'val': 'spoiler'},
  ],
};

Finder _cardOf(String uri) => find.byWidgetPredicate(
  (widget) => widget is CommentCard && widget.comment.uri == uri,
);

void main() {
  late MockCovesApiService api;
  late MockCommentService commentService;
  late FakeAuthProvider auth;
  late ViewerAuthorityProvider authority;
  late VoteProvider votes;
  late BlockProvider blocks;
  late CommentsProviderCache cache;
  late List<(String, String)> updates;

  setUp(() {
    api = MockCovesApiService();
    commentService = MockCommentService();
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    auth = FakeAuthProvider(
      signedInDid: _viewerDid,
      signedInHandle: 'viewer.coves.test',
    );
    authority = ViewerAuthorityProvider(apiService: api, authProvider: auth);
    votes = FakeVoteProvider(auth);
    blocks = BlockProvider(apiService: api, authProvider: auth);
    cache = CommentsProviderCache(
      authProvider: auth,
      voteProvider: votes,
      commentService: commentService,
      apiService: api,
      sessionKeyOf: () => authority.sessionKey,
    );
    // Reads keep serving the old text: the edit has not reached the
    // AppView yet.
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
    ).thenAnswer(
      (_) async => CommentsResponse(
        post: null,
        comments: [
          ThreadViewComment(
            comment: fixtureComment(
              uri: _ownUri,
              authorDid: _viewerDid,
              text: _oldText,
            ),
          ),
          liveSibling(),
        ],
      ),
    );
    updates = [];
    when(
      commentService.updateComment(
        uri: anyNamed('uri'),
        content: anyNamed('content'),
        facets: anyNamed('facets'),
        record: anyNamed('record'),
      ),
    ).thenAnswer((invocation) async {
      final uri = invocation.namedArguments[#uri] as String;
      updates.add((uri, invocation.namedArguments[#content] as String));
      return UpdateCommentResponse(uri: uri, cid: 'cid-new');
    });
  });

  // Unmount and dispose inside the test body: the provider's periodic
  // time-update timer must be cancelled before the binding checks for
  // pending timers, which happens before tearDowns run.
  void editTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        cache.dispose();
        blocks.dispose();
        votes.dispose();
        authority.dispose();
        auth.dispose();
      }
    });
  }

  /// Pumps [home] (post detail when null) under the app's providers.
  Future<void> pumpPostDetail(WidgetTester tester, {Widget? home}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (methodCall) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PostChangeBroadcast>.value(value: PostChangeBroadcast()),
          Provider<CovesApiService>.value(value: api),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<ViewerAuthorityProvider>.value(
            value: authority,
          ),
          ChangeNotifierProvider<VoteProvider>.value(value: votes),
          ChangeNotifierProvider<BlockProvider>.value(value: blocks),
          Provider<CommentsProviderCache>.value(value: cache),
          Provider<StreamableService>.value(value: StreamableService()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home:
              home ?? PostDetailScreen(sessionStamp: null, post: removalPost()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Opens the own comment's menu, picks Edit comment, replaces the text
  /// with [_newText] and taps Save.
  Future<void> editOwnComment(WidgetTester tester) async {
    expect(
      find.descendant(of: _cardOf(_ownUri), matching: find.text(_oldText)),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: _cardOf(_ownUri),
        matching: find.byTooltip('Comment options'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Edit comment'), findsOneWidget);
    await tester.tap(find.text('Edit comment'));
    await tester.pumpAndSettle();

    final field = find.descendant(
      of: find.byType(ReplyScreen),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, _newText);
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  editTest('editing the own comment from post detail saves it through '
      'CommentService and the card shows the new text', (tester) async {
    await pumpPostDetail(tester);

    await editOwnComment(tester);

    expect(updates, [(_ownUri, _newText)]);
    expect(find.byType(ReplyScreen), findsNothing);
    expect(
      find.descendant(of: _cardOf(_ownUri), matching: find.text(_newText)),
      findsOneWidget,
    );
    expect(find.text(_oldText), findsNothing);
  });

  editTest('a failed save from post detail shows an error snackbar', (
    tester,
  ) async {
    when(
      commentService.updateComment(
        uri: anyNamed('uri'),
        content: anyNamed('content'),
        facets: anyNamed('facets'),
        record: anyNamed('record'),
      ),
    ).thenAnswer(
      (_) async => throw ApiException('Comment changed', statusCode: 409),
    );
    await pumpPostDetail(tester);

    await editOwnComment(tester);

    expect(find.byType(SnackBar), findsOneWidget);
  });

  editTest('B4 saving an edit from post detail with the NSFW switch off '
      'sends the record without the nsfw self-label', (tester) async {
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
    ).thenAnswer(
      (_) async => CommentsResponse(
        post: null,
        comments: [
          ThreadViewComment(
            comment: fixtureComment(
              uri: _ownUri,
              authorDid: _viewerDid,
              text: _oldText,
              labels: _nsfwAndSpoiler,
            ),
          ),
        ],
      ),
    );
    await pumpPostDetail(tester);
    await tester.tap(
      find.descendant(
        of: _cardOf(_ownUri),
        matching: find.byTooltip('Comment options'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit comment'));
    await tester.pumpAndSettle();

    await tester
        .widget<ReplyScreen>(find.byType(ReplyScreen))
        .onSubmit(_newText, const [], null, isNsfw: false);
    await tester.pumpAndSettle();

    final record =
        verify(
              commentService.updateComment(
                uri: _ownUri,
                content: anyNamed('content'),
                facets: anyNamed('facets'),
                record: captureAnyNamed('record'),
              ),
            ).captured.single
            as CommentRecord;
    expect(record.labels, {
      r'$type': 'com.atproto.label.defs#selfLabels',
      'values': [
        {'val': 'spoiler'},
      ],
    });
  });

  editTest('T3 saving an edit from a focused thread with the NSFW switch off '
      'sends the record without the nsfw self-label', (tester) async {
    final ownThread = ThreadViewComment(
      comment: fixtureComment(
        uri: _ownUri,
        authorDid: _viewerDid,
        text: _oldText,
        labels: _nsfwAndSpoiler,
      ),
    );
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
    ).thenAnswer(
      (_) async => CommentsResponse(post: null, comments: [ownThread]),
    );
    final provider = cache.acquireProvider(
      postUri: removalPostUri,
      postCid: removalPostCid,
    );
    await provider.loadComments(refresh: true);
    await pumpPostDetail(
      tester,
      home: FocusedThreadScreen(
        thread: ownThread,
        ancestors: const [],
        commentsProvider: provider,
        parentPost: removalPost().post,
      ),
    );
    await tester.tap(
      find.descendant(
        of: _cardOf(_ownUri),
        matching: find.byTooltip('Comment options'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit comment'));
    await tester.pumpAndSettle();

    await tester
        .widget<ReplyScreen>(find.byType(ReplyScreen))
        .onSubmit(_newText, const [], null, isNsfw: false);
    await tester.pumpAndSettle();

    final record =
        verify(
              commentService.updateComment(
                uri: _ownUri,
                content: anyNamed('content'),
                facets: anyNamed('facets'),
                record: captureAnyNamed('record'),
              ),
            ).captured.single
            as CommentRecord;
    expect(record.labels, {
      r'$type': 'com.atproto.label.defs#selfLabels',
      'values': [
        {'val': 'spoiler'},
      ],
    });
  });

  // Closing the composer does not stop its send, so the send can reach the
  // thread's submit handler after the thread itself has been left.
  for (final focused in [false, true]) {
    for (final action in ['reply', 'edit', if (!focused) 'comment']) {
      final from = focused ? 'a focused thread' : 'post detail';
      editTest('a pending $action still goes out after leaving $from', (
        tester,
      ) async {
        when(
          commentService.createComment(
            rootUri: anyNamed('rootUri'),
            rootCid: anyNamed('rootCid'),
            parentUri: anyNamed('parentUri'),
            parentCid: anyNamed('parentCid'),
            content: anyNamed('content'),
            contentFacets: anyNamed('contentFacets'),
            embed: anyNamed('embed'),
            selfLabels: anyNamed('selfLabels'),
          ),
        ).thenAnswer(
          (_) async => const CreateCommentResponse(
            uri: 'at://did:plc:viewer/social.coves.community.comment/new',
            cid: 'cid-new',
          ),
        );
        final provider = cache.acquireProvider(
          postUri: removalPostUri,
          postCid: removalPostCid,
        );
        await provider.loadComments(refresh: true);
        await pumpPostDetail(tester, home: const Scaffold());
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => focused
                  ? FocusedThreadScreen(
                      thread: provider.comments.first,
                      ancestors: const [],
                      commentsProvider: provider,
                      parentPost: removalPost().post,
                    )
                  : PostDetailScreen(sessionStamp: null, post: removalPost()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        switch (action) {
          case 'reply':
            await tester.tap(
              find.descendant(
                of: _cardOf(_ownUri),
                matching: find.text(_oldText),
              ),
            );
          case 'comment':
            await tester.tap(find.byType(CommentPill));
          case 'edit':
            await tester.tap(
              find.descendant(
                of: _cardOf(_ownUri),
                matching: find.byTooltip('Comment options'),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('Edit comment'));
        }
        await tester.pumpAndSettle();
        final submit = tester
            .widget<ReplyScreen>(find.byType(ReplyScreen))
            .onSubmit;

        navigator.popUntil((route) => route.isFirst);
        await tester.pumpAndSettle();
        // Not awaited: posting a comment waits on timers that only a pump
        // advances.
        unawaited(submit(_newText, const [], null, isNsfw: false));
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();

        if (action == 'edit') {
          expect(updates, [(_ownUri, _newText)]);
        } else {
          verify(
            commentService.createComment(
              rootUri: anyNamed('rootUri'),
              rootCid: anyNamed('rootCid'),
              parentUri: anyNamed('parentUri'),
              parentCid: anyNamed('parentCid'),
              content: _newText,
              contentFacets: anyNamed('contentFacets'),
              embed: anyNamed('embed'),
              selfLabels: anyNamed('selfLabels'),
            ),
          ).called(1);
        }
      });
    }
  }
}
