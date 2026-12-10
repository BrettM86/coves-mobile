// B5: an instance admin marks a comment NSFW or removes its NSFW label from
// the comment menu. The card re-renders concealed or unconcealed on success,
// also when the comment is a focused-thread anchor outside the provider's
// loaded tree and the reload that follows fails.

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_action.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/comments_provider.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/focused_thread_screen.dart';
import 'package:coves_flutter/screens/home/post_detail_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/streamable_service.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/moderation/moderation_action_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/comment_removal_fixtures.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

const _bannerKey = Key('sensitive-content-banner');

const _nsfwModeration = ModerationView(
  state: ModerationState.clear,
  contentLabels: [
    ContentLabelView(
      value: 'nsfw',
      sources: [
        ModerationSource(
          authorityDid: localRemovalServiceDid,
          scope: ModerationScope(kind: ModerationScopeKind.instance),
        ),
      ],
    ),
  ],
);

/// An applied label change on C whose resulting state is [moderation].
ModerationMutationResult _appliedLabelChange(ModerationView moderation) =>
    ModerationMutationResult(
      outcome: ModerationMutationOutcome.applied,
      state: ModerationSubjectState(
        subject: targetUri,
        version: 'v2',
        moderation: moderation,
        recordState: ModerationRecordState.present,
        currentSubject: const StrongRef(uri: targetUri, cid: targetCid),
      ),
    );

/// C's state while it carries the instance's own nsfw label.
const _labelledState = ModerationSubjectState(
  subject: targetUri,
  version: 'v1',
  moderation: _nsfwModeration,
  recordState: ModerationRecordState.present,
  currentSubject: StrongRef(uri: targetUri, cid: targetCid),
  localLabels: [
    LocalLabel(
      value: 'nsfw',
      action: ModerationActionRef(
        serviceDid: localRemovalServiceDid,
        actionId: 'label-1',
      ),
    ),
  ],
);

Finder _cardOf(String uri) => find.byWidgetPredicate(
  (widget) => widget is CommentCard && widget.comment.uri == uri,
);

Finder _onTarget(Finder matching) =>
    find.descendant(of: _cardOf(targetUri), matching: matching);

final Finder _sheet = find.byWidgetPredicate(
  (widget) => widget is ModerationActionSheet,
);

void main() {
  late MockCovesApiService api;
  late FakeAuthProvider auth;
  late ViewerAuthorityProvider authority;
  late VoteProvider votes;
  late BlockProvider blocks;
  late CommentsProviderCache cache;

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
    when(api.getModerationSubjectState(targetUri))
        .thenAnswer((_) async => targetClearState());
  });

  /// Answers every getComments call with [answer] for its parentRkey (null
  /// for the top-level thread).
  void answerThreadRequests(
    Future<CommentsResponse> Function(String? parentRkey) answer,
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
      (invocation) => answer(invocation.namedArguments[#parentRkey] as String?),
    );
  }

  void answerLabel(ModerationMutationResult result, {void Function()? then}) {
    when(
      api.labelContent(
        subject: anyNamed('subject'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
        reason: anyNamed('reason'),
        privateNote: anyNamed('privateNote'),
      ),
    ).thenAnswer((_) async {
      then?.call();
      return result;
    });
  }

  // Unmount and dispose inside the test body: a loaded provider's periodic
  // time-update timer must be cancelled before the binding checks for
  // pending timers, which happens before tearDowns run.
  void labelTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
        cache.dispose();
        blocks.dispose();
        votes.dispose();
        authority.dispose();
        auth.dispose();
      }
    });
  }

  Future<void> pumpApp(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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

  /// Opens C's menu, picks [item] and confirms its sheet; [title], when
  /// given, is the sheet title expected before confirming.
  Future<void> confirmTargetItem(
    WidgetTester tester,
    String item, {
    String? title,
  }) async {
    await tester.tap(_onTarget(find.byTooltip('Comment options')));
    await tester.pumpAndSettle();
    expect(find.text('Report comment'), findsOneWidget, reason: 'menu open');
    expect(find.text(item), findsOneWidget, reason: 'the $item item');
    await tester.tap(find.text(item));
    await tester.pumpAndSettle();
    expect(_sheet, findsOneWidget);
    if (title != null) {
      expect(
        find.descendant(of: _sheet, matching: find.text(title)),
        findsOneWidget,
        reason: 'the $item sheet title',
      );
    }
    await tester.tap(
      find.descendant(of: _sheet, matching: find.bySubtype<FilledButton>()),
    );
    await tester.pumpAndSettle();
  }

  labelTest('B5 the comment menu offers Mark NSFW for the label token and '
      'Remove NSFW label for the retract-label token', (tester) async {
    final rows = <String, Set<ModerationCapability>>{
      'label token': const {ModerationCapability.label},
      'retract-label token': const {ModerationCapability.retractLabel},
      'no tokens': const {},
    };
    // The card's surface: a loaded provider, so the card carries its stamp.
    answerThreadRequests(
      (_) async => CommentsResponse(post: null, comments: const []),
    );
    final provider = cache.acquireProvider(
      postUri: removalPostUri,
      postCid: removalPostCid,
    );
    await provider.loadComments(refresh: true);

    final observed = <String, Set<String>>{};
    for (final row in rows.entries) {
      await pumpApp(
        tester,
        ChangeNotifierProvider<CommentsProvider>.value(
          value: provider,
          child: Scaffold(
            body: CommentCard(
              comment: fixtureComment(
                uri: targetUri,
                authorDid: targetAuthorDid,
                text: targetText,
                capabilities: row.value,
              ),
              sessionStamp: provider.sessionStamp,
              reloadAfterModeration: () async => true,
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Comment options'));
      await tester.pumpAndSettle();
      expect(find.text('Report comment'), findsOneWidget, reason: row.key);
      observed[row.key] = {
        for (final label in ['Mark NSFW', 'Remove NSFW label'])
          if (find.text(label).evaluate().isNotEmpty) label,
      };
      await tester.pumpWidget(const SizedBox.shrink());
    }

    expect(observed, {
      'label token': {'Mark NSFW'},
      'retract-label token': {'Remove NSFW label'},
      'no tokens': <String>{},
    });
  });

  labelTest('B5 Mark NSFW from post detail labels the comment strongRef, '
      'conceals the comment and says Comment marked NSFW.', (tester) async {
    var labelled = false;
    answerThreadRequests(
      (_) async => CommentsResponse(
        post: null,
        comments: liveThreads(
          target: liveTarget(
            capabilities: labelled
                ? const {ModerationCapability.retractLabel}
                : const {ModerationCapability.label},
            moderation: labelled ? _nsfwModeration : null,
          ),
        ),
      ),
    );
    answerLabel(
      _appliedLabelChange(_nsfwModeration),
      then: () => labelled = true,
    );
    await pumpApp(
      tester,
      PostDetailScreen(sessionStamp: null, post: removalPost()),
    );
    expect(_onTarget(find.text(targetText)), findsOneWidget);

    await confirmTargetItem(tester, 'Mark NSFW', title: 'Mark comment NSFW');

    final subject =
        verify(
              api.labelContent(
                subject: captureAnyNamed('subject'),
                expectedVersion: anyNamed('expectedVersion'),
                idempotencyKey: anyNamed('idempotencyKey'),
                reason: anyNamed('reason'),
                privateNote: anyNamed('privateNote'),
              ),
            ).captured.single
            as StrongRef;
    expect(
      (uri: subject.uri, cid: subject.cid),
      (uri: targetUri, cid: targetCid),
    );
    expect(_sheet, findsNothing);
    expect(_onTarget(find.byKey(_bannerKey)), findsOneWidget);
    expect(_onTarget(find.text(targetText)), findsNothing);
    expect(find.text('Comment marked NSFW.'), findsOneWidget);
  });

  labelTest('B5 Remove NSFW label from post detail retracts the label, '
      'unconceals the comment and says Comment NSFW label retracted.', (
    tester,
  ) async {
    var retracted = false;
    answerThreadRequests(
      (_) async => CommentsResponse(
        post: null,
        comments: liveThreads(
          target: liveTarget(
            capabilities: retracted
                ? const {ModerationCapability.label}
                : const {ModerationCapability.retractLabel},
            moderation: retracted ? null : _nsfwModeration,
          ),
        ),
      ),
    );
    when(api.getModerationSubjectState(targetUri))
        .thenAnswer((_) async => _labelledState);
    when(
      api.retractContentLabel(
        actionId: anyNamed('actionId'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
        reason: anyNamed('reason'),
        reviewedSubject: anyNamed('reviewedSubject'),
        privateNote: anyNamed('privateNote'),
      ),
    ).thenAnswer((_) async {
      retracted = true;
      return _appliedLabelChange(
        const ModerationView(state: ModerationState.clear),
      );
    });
    await pumpApp(
      tester,
      PostDetailScreen(sessionStamp: null, post: removalPost()),
    );

    await confirmTargetItem(
      tester,
      'Remove NSFW label',
      title: 'Remove comment NSFW label',
    );

    expect(_sheet, findsNothing);
    expect(_onTarget(find.byKey(_bannerKey)), findsNothing);
    expect(_onTarget(find.text(targetText)), findsOneWidget);
    expect(find.text('Comment NSFW label retracted.'), findsOneWidget);
  });

  labelTest('B5 Mark NSFW on a focused-thread anchor outside the loaded tree '
      'conceals the anchor even when the reload after it fails, and F6 says '
      'the refresh failed', (tester) async {
    var readsFail = false;
    // The loaded tree holds only S; C is served only as its own subtree.
    answerThreadRequests((parentRkey) async {
      if (readsFail) {
        throw ApiException('Network unavailable');
      }
      return CommentsResponse(
        post: null,
        comments: parentRkey == 'c'
            ? [
                liveTarget(capabilities: const {ModerationCapability.label}),
              ]
            : [liveSibling()],
      );
    });
    answerLabel(
      _appliedLabelChange(_nsfwModeration),
      then: () => readsFail = true,
    );
    final provider = cache.acquireProvider(
      postUri: removalPostUri,
      postCid: removalPostCid,
    );
    await provider.loadComments(refresh: true);
    await pumpApp(
      tester,
      FocusedThreadScreen(
        thread: liveTarget(capabilities: const {ModerationCapability.label}),
        ancestors: const [],
        commentsProvider: provider,
        parentPost: removalPost().post,
      ),
    );
    expect(_onTarget(find.text(targetText)), findsOneWidget);

    await confirmTargetItem(tester, 'Mark NSFW');

    expect(_sheet, findsNothing);
    expect(_onTarget(find.byKey(_bannerKey)), findsOneWidget);
    expect(_onTarget(find.text(targetText)), findsNothing);
    // F6: the failed reload is reported, and the applied state stays. The
    // report may queue behind the 'Comment marked NSFW.' snackbar, so frames
    // are pumped until it shows or the queue would have drained.
    final refreshFailed = find.text("Couldn't refresh this comment.");
    for (var second = 0; second < 10; second++) {
      if (refreshFailed.evaluate().isNotEmpty) {
        break;
      }
      await tester.pump(const Duration(seconds: 1));
    }
    expect(refreshFailed, findsOneWidget);
    expect(_onTarget(find.byKey(_bannerKey)), findsOneWidget);
  });
}
