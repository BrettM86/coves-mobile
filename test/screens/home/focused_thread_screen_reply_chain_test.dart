// Chunk 09, Batch 1: the reply screen FocusedThreadScreen opens carries the
// ancestor chain of the comment being replied to (root first, excluding the
// parent), built from the screen's ancestor rows as rendered.
//
// The thread: post P; A → B → C (the anchor) → D → F. The screen is opened
// on C with ancestors [A, B].
//
// Batch 2 (B5, B6a-c) builds deep straight threads with [_straightChain]
// and reaches nested focused screens through the continue-thread control,
// from FocusedThreadScreen and from PostDetailScreen.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/comments_provider.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:coves_flutter/screens/home/focused_thread_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/streamable_service.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/comment_removal_fixtures.dart';
import '../../test_helpers/fake_providers.dart';
import '../../test_helpers/test_mocks.dart';
import '../compose/reply_panes_test_helpers.dart';

const _aUri = 'at://did:plc:alice/social.coves.community.comment/a';
const _bUri = 'at://did:plc:bob/social.coves.community.comment/b';
const _cUri = 'at://did:plc:carol/social.coves.community.comment/c';
const _dUri = 'at://did:plc:dave/social.coves.community.comment/d';
const _fUri = 'at://did:plc:fran/social.coves.community.comment/f';

const _aText = 'Comment A';
const _bText = 'Comment B';
const _cText = 'Comment C';
const _dText = 'Comment D';
const _fText = 'Comment F';
const _editedAText = 'Comment A, edited on the server';
const _editedBText = 'Comment B, edited on the server';

const _removedCopy = '[Removed by server admin]';

ThreadViewComment _node(
  String uri,
  String text, {
  String? parentUri,
  List<ThreadViewComment>? replies,
  Set<ModerationCapability> capabilities = const {},
}) {
  return ThreadViewComment(
    comment: fixtureComment(
      uri: uri,
      authorDid: 'did:plc:${uri.split('/').last}author',
      text: text,
      parentUri: parentUri,
      capabilities: capabilities,
    ),
    replies: replies,
  );
}

ThreadViewComment _a({String text = _aText}) => _node(_aUri, text);
ThreadViewComment _b({String text = _bText}) =>
    _node(_bUri, text, parentUri: _aUri);

/// C with D and D's reply F loaded. [removable] gives C the remove token.
ThreadViewComment _c({bool removable = false}) => _node(
  _cUri,
  _cText,
  parentUri: _bUri,
  capabilities: removable ? const {ModerationCapability.remove} : const {},
  replies: [
    _node(
      _dUri,
      _dText,
      parentUri: _cUri,
      replies: [_node(_fUri, _fText, parentUri: _dUri)],
    ),
  ],
);

Finder _cardOf(String uri) => find.byWidgetPredicate(
  (widget) => widget is CommentCard && widget.comment.uri == uri,
);

Finder _textOnCard(String uri, String text) =>
    find.descendant(of: _cardOf(uri), matching: find.text(text));

Finder get _removeButton => find.ancestor(
  of: find.text('Remove'),
  matching: find.bySubtype<ButtonStyleButton>(),
);

final _replyScreen = find.byType(ReplyScreen);

/// The URI of the comment named [name] in the deep threads below.
String _uri(String name) =>
    'at://did:plc:$name/social.coves.community.comment/$name';

/// A straight chain of comments named [names], each the only reply of the
/// one before it; the first is a reply of [parentUri]. URIs come from
/// [_uri] unless [uris] names them.
ThreadViewComment _straightChain(
  List<String> names, {
  String? parentUri,
  Map<String, String> uris = const {},
}) {
  String uriOf(String name) => uris[name] ?? _uri(name);
  ThreadViewComment? child;
  for (var index = names.length - 1; index >= 0; index--) {
    final name = names[index];
    child = _node(
      uriOf(name),
      'Comment $name',
      parentUri: index == 0 ? parentUri : uriOf(names[index - 1]),
      replies: child == null ? null : [child],
    );
  }
  return child!;
}

/// The FocusedThreadScreen anchored at [anchorUri].
Finder _focusedScreen(String anchorUri) => find.byWidgetPredicate(
  (widget) =>
      widget is FocusedThreadScreen && widget.thread.comment.uri == anchorUri,
);

/// The reply screen's chain as (uri, text) pairs, root first.
List<(String, String?)> _chain(WidgetTester tester) => [
  for (final ancestor in tester.widget<ReplyScreen>(_replyScreen).ancestors)
    (ancestor.comment.uri, ancestor.comment.record?.content),
];

List<String> _chainUris(WidgetTester tester) => [
  for (final ancestor in tester.widget<ReplyScreen>(_replyScreen).ancestors)
    ancestor.comment.uri,
];

void main() {
  late MockCovesApiService api;
  late FakeAuthProvider auth;
  late ViewerAuthorityProvider authority;
  late VoteProvider votes;
  late BlockProvider blocks;
  late CommentsProviderCache cache;
  // Disposed inside the test body (see [chainTest]), in this order.
  late List<void Function()> bodyDisposals;

  setUp(() {
    api = MockCovesApiService();
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: true));
    auth = FakeAuthProvider(
      signedInDid: adminDid,
      signedInHandle: 'admin.coves.test',
    );
    authority = ViewerAuthorityProvider(apiService: api, authProvider: auth);
    votes = FakeVoteProvider(auth);
    blocks = BlockProvider(apiService: api, authProvider: auth);
    cache = CommentsProviderCache(
      authProvider: auth,
      voteProvider: votes,
      commentService: MockCommentService(),
      apiService: api,
      sessionKeyOf: () => authority.sessionKey,
    );
    bodyDisposals = [];
  });

  CommentsResponse page(List<ThreadViewComment> comments) =>
      CommentsResponse(post: null, comments: comments);

  /// Answers every getComments call by its parentRkey (null for the
  /// top-level thread).
  void answerThreadRequests(
    List<ThreadViewComment> Function(String? parentRkey) answer,
  ) {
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
      (invocation) async =>
          page(answer(invocation.namedArguments[#parentRkey] as String?)),
    );
  }

  // Unmount and dispose inside the test body: a loaded provider's periodic
  // time-update timer must be cancelled before the binding checks for
  // pending timers, which happens before tearDowns run.
  void chainTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      // The card awaits a haptic before calling onTap; answer the platform
      // channel so that await completes under the test binding.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (methodCall) async => null,
      );
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        for (final dispose in bodyDisposals) {
          dispose();
        }
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      }
    });
  }

  /// Post P's provider from the cache with its first page loaded.
  Future<CommentsProvider> loadedProvider() async {
    final provider = cache.acquireProvider(
      postUri: removalPostUri,
      postCid: removalPostCid,
    );
    await provider.loadComments(refresh: true);
    return provider;
  }

  /// Pumps [home] under the app's providers at a fixed 1080x2400 viewport.
  Future<void> pumpHome(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bodyDisposals.add(() {
      cache.dispose();
      blocks.dispose();
      votes.dispose();
      authority.dispose();
      auth.dispose();
    });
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
        child: MaterialApp(theme: AppTheme.dark, home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Pumps FocusedThreadScreen on [thread] below [ancestors] at a fixed
  /// 1080x2400 viewport.
  Future<void> pumpFocusedThread(
    WidgetTester tester, {
    required CommentsProvider provider,
    required ThreadViewComment thread,
    required List<ThreadViewComment> ancestors,
  }) => pumpHome(
    tester,
    FocusedThreadScreen(
      thread: thread,
      ancestors: ancestors,
      commentsProvider: provider,
      parentPost: removalPost().post,
    ),
  );

  /// Taps the card of [uri] on the focused screen and checks the reply
  /// screen opened on that comment.
  /// [within] scopes the card to one screen.
  Future<void> replyTo(
    WidgetTester tester,
    String uri, {
    Finder? within,
  }) async {
    final card = within == null
        ? _cardOf(uri)
        : find.descendant(of: within, matching: _cardOf(uri));
    expect(card, findsOneWidget, reason: 'the card of $uri');
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getBottomLeft(card) + const Offset(30, -4));
    await tester.pumpAndSettle();
    expect(_replyScreen, findsOneWidget, reason: 'the reply screen opened');
    expect(
      tester.widget<ReplyScreen>(_replyScreen).comment?.comment.uri,
      uri,
      reason: 'the reply screen replies to $uri',
    );
  }

  Future<void> closeReplyScreen(WidgetTester tester) async {
    Navigator.of(tester.element(_replyScreen)).pop();
    await tester.pumpAndSettle();
    expect(_replyScreen, findsNothing, reason: 'the reply screen closed');
  }

  chainTest('B1 a reply under the anchor carries the chain from the root '
      'through the anchor to its own parent', (tester) async {
    answerThreadRequests(
      (parentRkey) => parentRkey == null ? [liveSibling()] : const [],
    );
    final provider = await loadedProvider();
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: _c(),
      ancestors: [_a(), _b()],
    );

    final rows = [
      (target: _dUri, expected: [_aUri, _bUri, _cUri]),
      (target: _fUri, expected: [_aUri, _bUri, _cUri, _dUri]),
    ];
    for (final row in rows) {
      await replyTo(tester, row.target);
      expect(
        _chainUris(tester),
        row.expected,
        reason: 'replying to ${row.target}',
      );
      await closeReplyScreen(tester);
    }
  });

  chainTest('B2 a reply to the anchor or to an ancestor row carries the '
      'rows above it', (tester) async {
    answerThreadRequests(
      (parentRkey) => parentRkey == null ? [liveSibling()] : const [],
    );
    final provider = await loadedProvider();
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: _c(),
      ancestors: [_a(), _b()],
    );

    final rows = [
      (target: _cUri, expected: [_aUri, _bUri]),
      (target: _bUri, expected: [_aUri]),
    ];
    for (final row in rows) {
      await replyTo(tester, row.target);
      expect(
        _chainUris(tester),
        row.expected,
        reason: 'replying to ${row.target}',
      );
      await closeReplyScreen(tester);
    }
  });

  chainTest('B3 an ancestor outside the loaded tree that a moderator removed '
      'after the screen opened reaches the reply screen tombstoned', (
    tester,
  ) async {
    // The provider's loaded tree holds only S: A is not in it.
    answerThreadRequests(
      (parentRkey) => parentRkey == null ? [liveSibling()] : const [],
    );
    final provider = await loadedProvider();
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: _c(),
      ancestors: [_a(), _b()],
    );
    expect(_textOnCard(_aUri, _aText), findsOneWidget);

    provider.markCommentRemoved(
      commentUri: _aUri,
      state: ModerationSubjectState.fromJson({
        'subject': _aUri,
        'version': 'v2',
        'moderation': {'state': 'removed'},
        'recordState': 'present',
        'currentSubject': {'uri': _aUri, 'cid': 'cid-a'},
        'localRemoval': {
          'serviceDid': localRemovalServiceDid,
          'actionId': 'removal-a',
        },
      }),
    );
    await tester.pumpAndSettle();
    expect(
      _textOnCard(_aUri, _removedCopy),
      findsOneWidget,
      reason: "control: A's row on the focused screen shows the removal",
    );

    await replyTo(tester, _dUri);
    expect(_chainUris(tester), [_aUri, _bUri, _cUri]);
    expect(
      tester
          .widget<ReplyScreen>(_replyScreen)
          .ancestors
          .first
          .comment
          .isTombstoned,
      isTrue,
      reason: "A reaches the reply screen as the removal's placeholder",
    );

    await tapEarlier(tester, '3 earlier');
    expect(
      find.descendant(
        of: replyAncestorRow(_aUri),
        matching: find.text(_removedCopy),
      ),
      findsOneWidget,
      reason: "A's row shows the removal copy",
    );
    expect(
      find.descendant(of: _replyScreen, matching: find.text(_aText)),
      findsNothing,
      reason: "A's removed text is not shown",
    );
  });

  chainTest("B4a an ancestor live in the provider's loaded tree reaches the "
      'reply screen with its live text', (tester) async {
    // The loaded tree holds A → B (edited since the snapshot) → C → D → F.
    answerThreadRequests(
      (parentRkey) => parentRkey == null
          ? [
              _node(
                _aUri,
                _aText,
                replies: [
                  _node(_bUri, _editedBText, parentUri: _aUri, replies: [_c()]),
                ],
              ),
            ]
          : const [],
    );
    final provider = await loadedProvider();
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: _c(),
      ancestors: [_a(), _b()],
    );
    expect(
      _textOnCard(_bUri, _editedBText),
      findsOneWidget,
      reason: "control: B's row on the focused screen shows the live text",
    );

    await replyTo(tester, _dUri);
    expect(_chain(tester), [
      (_aUri, _aText),
      (_bUri, _editedBText),
      (_cUri, _cText),
    ]);
  });

  chainTest('B4b an ancestor outside the loaded tree whose snapshot the '
      "screen's refresh replaced reaches the reply screen with the refreshed "
      'text', (tester) async {
    // The provider's loaded tree holds only S: A is not in it. A's own
    // fetch serves A edited; the others serve nothing, keeping snapshots.
    answerThreadRequests(
      (parentRkey) => switch (parentRkey) {
        null => [liveSibling()],
        'a' => [_a(text: _editedAText)],
        _ => const [],
      },
    );
    // Removing C finds it changed: the screen reloads the thread and its
    // own snapshots.
    when(api.getModerationSubjectState(_cUri)).thenAnswer(
      (_) async => const ModerationSubjectState(
        subject: _cUri,
        version: 'v1',
        moderation: ModerationView(state: ModerationState.clear),
        recordState: ModerationRecordState.present,
        currentSubject: StrongRef(uri: _cUri, cid: 'cid-c'),
      ),
    );
    when(
      api.removeContent(
        subject: anyNamed('subject'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
        reason: anyNamed('reason'),
        privateNote: anyNamed('privateNote'),
      ),
    ).thenThrow(
      ApiException('Edited', statusCode: 400, errorCode: 'ContentChanged'),
    );
    final provider = await loadedProvider();
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: _c(removable: true),
      ancestors: [_a(), _b()],
    );
    expect(_textOnCard(_aUri, _aText), findsOneWidget);

    final options = find.descendant(
      of: _cardOf(_cUri),
      matching: find.byTooltip('Comment options'),
    );
    await tester.ensureVisible(options);
    await tester.pumpAndSettle();
    await tester.tap(options);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove comment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spam'));
    await tester.pumpAndSettle();
    await tester.tap(_removeButton);
    await tester.pumpAndSettle();
    expect(
      _textOnCard(_aUri, _editedAText),
      findsOneWidget,
      reason: "control: the screen's refresh replaced A's snapshot",
    );

    await replyTo(tester, _dUri);
    expect(_chain(tester), [
      (_aUri, _editedAText),
      (_bUri, _bText),
      (_cUri, _cText),
    ]);
  });

  /// Taps the continue-thread control on [within] and checks a focused
  /// screen opened on [anchorUri].
  Future<void> continueThread(
    WidgetTester tester, {
    required Finder within,
    required String anchorUri,
  }) async {
    final control = find.descendant(
      of: within,
      matching: find.text('Read 2 more replies'),
    );
    expect(control, findsOneWidget, reason: 'the continue control');
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(
      _focusedScreen(anchorUri),
      findsOneWidget,
      reason: 'a focused screen opened on $anchorUri',
    );
  }

  /// Scrolls [screen]'s list to the top.
  Future<void> scrollToTop(WidgetTester tester, Finder screen) async {
    tester
        .state<ScrollableState>(
          find.descendant(of: screen, matching: find.byType(Scrollable)).first,
        )
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
  }

  /// The URIs of the comment cards [screen] renders, top to bottom.
  List<String> renderedCards(WidgetTester tester, Finder screen) => [
    for (final card in tester.widgetList<CommentCard>(
      find.descendant(of: screen, matching: find.byType(CommentCard)),
    ))
      card.comment.uri,
  ];

  /// Opens the reply screen on [target] within [screen], checks its chain
  /// is [expected], and closes it. The
  /// list starts from the top, where a lazily built row is in view.
  Future<void> expectChain(
    WidgetTester tester, {
    required Finder screen,
    required String target,
    required List<String> expected,
  }) async {
    await scrollToTop(tester, screen);
    await replyTo(tester, target, within: screen);
    expect(_chainUris(tester), expected, reason: 'replying to $target');
    await closeReplyScreen(tester);
  }

  chainTest('B5 nested Read more: a nested screen renders only its own rows '
      'and its replies carry every comment above them', (tester) async {
    answerThreadRequests(
      (parentRkey) => parentRkey == null ? [liveSibling()] : const [],
    );
    final provider = await loadedProvider();
    // C → d1 … d5 → e → h1 … h5 → g → k. In S1 (anchor C) e sits at the
    // continue depth; in S2 (anchor e) g does.
    final c = _straightChain(
      [
        'c',
        'd1',
        'd2',
        'd3',
        'd4',
        'd5',
        'e',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'g',
        'k',
      ],
      parentUri: _bUri,
      uris: const {'c': _cUri},
    );
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: c,
      ancestors: [_a(), _b()],
    );

    await continueThread(
      tester,
      within: _focusedScreen(_cUri),
      anchorUri: _uri('e'),
    );
    final s2 = _focusedScreen(_uri('e'));
    await scrollToTop(tester, s2);
    expect(
      renderedCards(tester, s2).takeWhile((uri) => uri != _uri('e')).toList(),
      [
        _cUri,
        ...['d1', 'd2', 'd3', 'd4', 'd5'].map(_uri),
      ],
      reason: "S2's rows are the chain from C to e's parent",
    );
    expect(find.descendant(of: s2, matching: _cardOf(_aUri)), findsNothing);
    expect(find.descendant(of: s2, matching: _cardOf(_bUri)), findsNothing);

    final s2Rows = [
      (
        target: _uri('h1'),
        expected: [
          _aUri,
          _bUri,
          _cUri,
          ...['d1', 'd2', 'd3', 'd4', 'd5', 'e'].map(_uri),
        ],
      ),
      (
        target: _uri('e'),
        expected: [
          _aUri,
          _bUri,
          _cUri,
          ...['d1', 'd2', 'd3', 'd4', 'd5'].map(_uri),
        ],
      ),
      (target: _cUri, expected: [_aUri, _bUri]),
    ];
    for (final row in s2Rows) {
      await expectChain(
        tester,
        screen: s2,
        target: row.target,
        expected: row.expected,
      );
    }

    await continueThread(tester, within: s2, anchorUri: _uri('g'));
    await expectChain(
      tester,
      screen: _focusedScreen(_uri('g')),
      target: _uri('k'),
      expected: [
        _aUri,
        _bUri,
        _cUri,
        ...[
          'd1',
          'd2',
          'd3',
          'd4',
          'd5',
          'e',
          'h1',
          'h2',
          'h3',
          'h4',
          'h5',
          'g',
        ].map(_uri),
      ],
    );
  });

  /// A confirmed local removal of [uri].
  ModerationSubjectState removedState(String uri) =>
      ModerationSubjectState.fromJson({
        'subject': uri,
        'version': 'v2',
        'moderation': {'state': 'removed'},
        'recordState': 'present',
        'currentSubject': {'uri': uri, 'cid': 'cid-${uri.split('/').last}'},
        'localRemoval': {
          'serviceDid': localRemovalServiceDid,
          'actionId': 'removal-${uri.split('/').last}',
        },
      });

  /// C → d1 … d5 → e → h1: in a screen anchored at C, e sits at the
  /// continue depth. [removable] gives C the remove token.
  ThreadViewComment nestedC({bool removable = false}) => _node(
    _cUri,
    _cText,
    parentUri: _bUri,
    capabilities: removable ? const {ModerationCapability.remove} : const {},
    replies: [
      _straightChain([
        'd1',
        'd2',
        'd3',
        'd4',
        'd5',
        'e',
        'h1',
      ], parentUri: _cUri),
    ],
  );

  final nestedReplyChain = [
    _aUri,
    _bUri,
    _cUri,
    ...['d1', 'd2', 'd3', 'd4', 'd5', 'e'].map(_uri),
  ];

  chainTest('account switch drops stale rows from both nested prefixes and '
      'screen rows but keeps the new account’s loaded copies', (tester) async {
    final c = nestedC();
    final e = c.findByUri(_uri('e'))!;
    answerThreadRequests(
      (key) => switch (key) {
        'c' => [c],
        'e' => [e],
        _ => [liveSibling()],
      },
    );
    final provider = await loadedProvider();
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: c,
      ancestors: [_a(), _b()],
    );
    await continueThread(
      tester,
      within: _focusedScreen(_cUri),
      anchorUri: _uri('e'),
    );
    provider.markCommentRemoved(commentUri: _aUri, state: removedState(_aUri));
    await tester.pumpAndSettle();
    auth.setSignedInDid('did:plc:second');
    await tester.pumpAndSettle();
    final s2 = _focusedScreen(_uri('e'));
    await replyTo(tester, _uri('h1'), within: s2);
    expect(_chainUris(tester), [_uri('e')]);
    await closeReplyScreen(tester);

    answerThreadRequests(
      (key) => switch (key) {
        null => [_b(text: 'Fresh B'), _node(_uri('d3'), 'Fresh D3')],
        'e' => [e],
        _ => const [],
      },
    );
    await loadedProvider();
    await tester.pumpAndSettle();
    await scrollToTop(tester, s2);
    await replyTo(tester, _uri('d3'), within: s2);
    expect(_chain(tester), [(_bUri, 'Fresh B')]);
    await closeReplyScreen(tester);
    await replyTo(tester, _uri('e'), within: s2);
    expect(_chain(tester), [(_bUri, 'Fresh B'), (_uri('d3'), 'Fresh D3')]);
  });

  chainTest('B7a a nested screen hands its replies the rows above it as the '
      'opening screen resolved them: restored snapshot and removal', (
    tester,
  ) async {
    // The provider's loaded tree holds only S: A and B are not in it. A's
    // own fetch serves A edited; the others serve nothing.
    answerThreadRequests(
      (parentRkey) => switch (parentRkey) {
        null => [liveSibling()],
        'a' => [_a(text: _editedAText)],
        _ => const [],
      },
    );
    // Removing C finds it changed: S1 reloads the thread and its snapshots.
    when(api.getModerationSubjectState(_cUri)).thenAnswer(
      (_) async => const ModerationSubjectState(
        subject: _cUri,
        version: 'v1',
        moderation: ModerationView(state: ModerationState.clear),
        recordState: ModerationRecordState.present,
        currentSubject: StrongRef(uri: _cUri, cid: 'cid-c'),
      ),
    );
    when(
      api.removeContent(
        subject: anyNamed('subject'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
        reason: anyNamed('reason'),
        privateNote: anyNamed('privateNote'),
      ),
    ).thenThrow(
      ApiException('Edited', statusCode: 400, errorCode: 'ContentChanged'),
    );
    final provider = await loadedProvider();
    // A was removed before S1 fetched its newly restored server snapshot.
    provider.markCommentRemoved(commentUri: _aUri, state: removedState(_aUri));
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: nestedC(removable: true),
      ancestors: [_a(), _b()],
    );
    final s1 = _focusedScreen(_cUri);

    final options = find.descendant(
      of: _cardOf(_cUri),
      matching: find.byTooltip('Comment options'),
    );
    await tester.ensureVisible(options);
    await tester.pumpAndSettle();
    await tester.tap(options);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove comment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spam'));
    await tester.pumpAndSettle();
    await tester.tap(_removeButton);
    await tester.pumpAndSettle();
    provider.markCommentRemoved(commentUri: _bUri, state: removedState(_bUri));
    await tester.pumpAndSettle();
    await scrollToTop(tester, s1);
    expect(
      _textOnCard(_aUri, _editedAText),
      findsOneWidget,
      reason: "control: S1's refresh replaced A's snapshot",
    );
    expect(
      _textOnCard(_bUri, _removedCopy),
      findsOneWidget,
      reason: "control: B's row on S1 shows the removal",
    );

    await continueThread(tester, within: s1, anchorUri: _uri('e'));
    final s2 = _focusedScreen(_uri('e'));
    await scrollToTop(tester, s2);
    await replyTo(tester, _uri('h1'), within: s2);
    expect(_chainUris(tester), nestedReplyChain);
    final ancestors = tester.widget<ReplyScreen>(_replyScreen).ancestors;
    expect(
      ancestors[0].comment.record?.content,
      _editedAText,
      reason: "A reaches the nested reply with S1's refreshed text",
    );
    expect(
      ancestors[1].comment.isTombstoned,
      isTrue,
      reason: 'B reaches the nested reply as the removal placeholder',
    );
    await tapEarlier(tester, '9 earlier');
    expect(
      find.descendant(of: _replyScreen, matching: find.text(_bText)),
      findsNothing,
      reason: "B's removed text is not shown",
    );
  });

  chainTest('B7b a removal of a row above a nested screen, made after it '
      'opened, reaches its replies tombstoned', (tester) async {
    answerThreadRequests(
      (parentRkey) => parentRkey == null ? [liveSibling()] : const [],
    );
    final provider = await loadedProvider();
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: nestedC(),
      ancestors: [_a(), _b()],
    );
    await continueThread(
      tester,
      within: _focusedScreen(_cUri),
      anchorUri: _uri('e'),
    );
    final s2 = _focusedScreen(_uri('e'));

    provider.markCommentRemoved(commentUri: _aUri, state: removedState(_aUri));
    await tester.pumpAndSettle();

    await scrollToTop(tester, s2);
    await replyTo(tester, _uri('h1'), within: s2);
    expect(_chainUris(tester), nestedReplyChain);
    expect(
      tester
          .widget<ReplyScreen>(_replyScreen)
          .ancestors
          .first
          .comment
          .isTombstoned,
      isTrue,
      reason: "A reaches the nested reply as the removal's placeholder",
    );
    await tapEarlier(tester, '9 earlier');
    expect(
      find.descendant(of: _replyScreen, matching: find.text(_aText)),
      findsNothing,
      reason: "A's removed text is not shown",
    );
  });

  chainTest('B7c a nested reply keeps the live edit seen at Read more even '
      'after the edited row leaves the loaded tree', (tester) async {
    answerThreadRequests(
      (key) => key == null ? [_a(text: _editedAText)] : const [],
    );
    final provider = await loadedProvider();
    await pumpFocusedThread(
      tester,
      provider: provider,
      thread: nestedC(),
      ancestors: [_a(), _b()],
    );
    final s1 = _focusedScreen(_cUri);
    await scrollToTop(tester, s1);
    expect(_textOnCard(_aUri, _editedAText), findsOneWidget);
    await continueThread(tester, within: s1, anchorUri: _uri('e'));

    // The nested screen must now rely on the copy handed off at Read more.
    answerThreadRequests((key) => key == null ? [liveSibling()] : const []);
    await provider.loadComments(refresh: true);
    await tester.pumpAndSettle();
    expect(provider.comments.single.findByUri(_aUri), isNull);

    await replyTo(tester, _uri('h1'), within: _focusedScreen(_uri('e')));
    expect(_chain(tester).first, (_aUri, _editedAText));
  });

  /// Pumps PostDetailScreen on post P, its first page holding [root].
  /// A subtree fetch of [subtree]'s comment answers with it; any other
  /// subtree fetch answers with nothing.
  Future<void> pumpPostDetail(
    WidgetTester tester, {
    required ThreadViewComment root,
    ThreadViewComment? subtree,
    String? focusCommentUri,
  }) async {
    answerThreadRequests((parentRkey) {
      if (parentRkey == null) {
        return [root];
      }
      if (subtree != null &&
          parentRkey == subtree.comment.uri.split('/').last) {
        return [subtree];
      }
      return const [];
    });
    await pumpHome(
      tester,
      PostDetailScreen(
        post: removalPost(),
        sessionStamp: null,
        focusCommentUri: focusCommentUri,
      ),
    );
  }

  // r0 → p1 … p5 → x → y1 … y5 → z → w. On the post screen x sits at the
  // continue depth; in the focused screen on x, z does.
  ThreadViewComment postThread() => _straightChain([
    'r0',
    'p1',
    'p2',
    'p3',
    'p4',
    'p5',
    'x',
    'y1',
    'y2',
    'y3',
    'y4',
    'y5',
    'z',
    'w',
  ]);

  chainTest('B6a a focused screen opened from the post screen carries the '
      'post-thread comments above its anchor', (tester) async {
    await pumpPostDetail(tester, root: postThread());

    await continueThread(
      tester,
      within: find.byType(PostDetailScreen),
      anchorUri: _uri('x'),
    );
    await expectChain(
      tester,
      screen: _focusedScreen(_uri('x')),
      target: _uri('y2'),
      expected: [
        'r0',
        'p1',
        'p2',
        'p3',
        'p4',
        'p5',
        'x',
        'y1',
      ].map(_uri).toList(),
    );
  });

  chainTest('B6b a focused screen nested in one opened from the post screen '
      'carries every comment above its anchor', (tester) async {
    await pumpPostDetail(tester, root: postThread());

    await continueThread(
      tester,
      within: find.byType(PostDetailScreen),
      anchorUri: _uri('x'),
    );
    await continueThread(
      tester,
      within: _focusedScreen(_uri('x')),
      anchorUri: _uri('z'),
    );
    await expectChain(
      tester,
      screen: _focusedScreen(_uri('z')),
      target: _uri('w'),
      expected: [
        'r0',
        'p1',
        'p2',
        'p3',
        'p4',
        'p5',
        'x',
        'y1',
        'y2',
        'y3',
        'y4',
        'y5',
        'z',
      ].map(_uri).toList(),
    );
  });

  chainTest('B6c a reply to the anchor of a deep-link focused screen carries '
      'no chain', (tester) async {
    // t sits below the post screen's depth cutoff, so focusing it opens a
    // focused screen on its fetched subtree with no ancestors.
    final target = _straightChain(['t', 'u'], parentUri: _uri('q6'));
    await pumpPostDetail(
      tester,
      root: _straightChain([
        'q0',
        'q1',
        'q2',
        'q3',
        'q4',
        'q5',
        'q6',
        't',
        'u',
      ]),
      subtree: target,
      focusCommentUri: _uri('t'),
    );
    final focused = _focusedScreen(_uri('t'));
    expect(focused, findsOneWidget, reason: 'the focus opened t focused');
    expect(
      tester.widget<FocusedThreadScreen>(focused).ancestors,
      isEmpty,
      reason: 'control: the deep-link focused screen has no ancestors',
    );

    await replyTo(tester, _uri('t'), within: focused);
    expect(_chainUris(tester), isEmpty);
    expect(find.byKey(const ValueKey('replyEarlierToggle')), findsNothing);
  });
}
