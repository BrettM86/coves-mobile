import 'dart:async';
import 'dart:convert';

import 'package:coves_flutter/constants/app_colors.dart';
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/sign_in_progress_tracker.dart';
import 'package:coves_flutter/screens/saved_screen.dart';
import 'package:coves_flutter/theme/coves_palette.dart';
import 'package:coves_flutter/utils/app_route_observer.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/icons/share_icon.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../providers/saves_provider_test.dart'
    show SavesHarness, savedSubject, unavailable;
import '../test_helpers/fake_providers.dart';
import '../test_helpers/sign_in_exchange_harness.dart';
import '../test_helpers/sign_in_flow_fakes.dart';

const _reply = 'at://did:plc:alice/social.coves.community.comment/reply';
const _common = {
  'createdAt': '2026-01-01T00:00:00Z',
  'indexedAt': '2026-01-01T00:00:00Z',
  'viewer': {'saved': true, 'saveVersion': 'v1'},
};
const _post = {
  ..._common,
  'uri': savedSubject,
  'cid': 'root-cid',
  'rkey': 'one',
  'author': {'did': 'did:plc:author', 'handle': 'author.test'},
  'community': {'did': 'did:plc:community', 'name': 'forum'},
  'record': {'title': 'Saved title', 'content': 'Post body'},
  'stats': {'upvotes': 1, 'downvotes': 0, 'score': 1, 'commentCount': 1},
};

SavesHarness _library({String? reason}) => SavesHarness(
  (_) => jsonAnswer(200, {
    'syncState': 'ready',
    'reason': ?reason,
    'items': [
      {
        ...unavailable(savedSubject, 'v1'),
        'view': {
          r'$type': 'social.coves.actor.getSaved#savedPost',
          'post': _post,
        },
      },
      {
        ...unavailable(_reply, 'reply-version'),
        'view': {
          r'$type': 'social.coves.actor.getSaved#savedComment',
          'root': _post,
          'comment': {
            ..._common,
            'viewer': {'saved': true, 'saveVersion': 'reply-version'},
            'uri': _reply,
            'cid': 'reply-cid',
            'author': {'did': 'did:plc:alice', 'handle': 'alice.test'},
            'post': {'uri': savedSubject, 'cid': 'root-cid'},
            'record': {'content': 'My reply'},
            'stats': {'score': 1},
          },
        },
      },
    ],
  }),
);

Future<void> _pump(
  WidgetTester tester,
  SavesHarness h, {
  Widget child = const CustomScrollView(slivers: [SavedScreen.profileSliver()]),
  AuthProvider? auth,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      navigatorObservers: [appRouteObserver],
      home: Scaffold(
        body: MultiProvider(
          providers: [
            ...postCardProviders(auth: auth ?? h.auth, apiService: h.api),
            ChangeNotifierProvider(create: (_) => SignInProgressTracker()),
            ChangeNotifierProvider.value(value: h.saves),
          ],
          child: child,
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _phone(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Finder _inlineAction(WidgetTester tester, Type card, String label) {
  Finder inCard(Finder finder) =>
      find.descendant(of: find.byType(card), matching: finder);
  final action = inCard(find.bySemanticsLabel(label));
  expect(action, findsOneWidget);
  expect(
    tester.getSemantics(action),
    isSemantics(isButton: true, hasTapAction: true),
  );
  final post = card == PostCard;
  final targets = [
    inCard(find.byTooltip(post ? 'Post options' : 'Comment options')),
    inCard(find.bySemanticsLabel(post ? 'Share post' : 'Share comment')),
    action,
  ];
  final bookmark = inCard(
    find.byIcon(label == 'Save' ? Icons.bookmark_border : Icons.bookmark),
  );
  final glyphs = [
    inCard(find.byIcon(Icons.more_horiz)),
    inCard(find.byType(ShareIcon)),
    bookmark,
  ];
  double previousRight = 0;
  for (final (index, target) in targets.indexed) {
    final rect = tester.getRect(target);
    expect(rect.width, greaterThanOrEqualTo(48));
    expect(rect.height, greaterThanOrEqualTo(48));
    expect(rect.left, greaterThanOrEqualTo(previousRight));
    expect(rect.right, lessThanOrEqualTo(390));
    expect(rect.contains(tester.getCenter(glyphs[index])), isTrue);
    previousRight = rect.right;
  }
  final [more, share, save] = glyphs.map(tester.getRect).toList();
  expect(save.center.dy, closeTo(share.center.dy, 2));
  expect(share.left - more.right, closeTo(18, 0.01));
  expect(save.left - share.right, closeTo(18, 0.01));
  return bookmark;
}

void main() {
  final livePost = PostView.fromJson({
    ..._post,
    'viewer': {'saved': false},
  });
  Widget liveCard() =>
      PostCard(post: FeedViewPost(post: livePost), sessionStamp: null);
  final liveReply = CommentView(
    uri: 'at://did:plc:bob/social.coves.community.comment/reply',
    cid: 'reply-cid',
    author: AuthorView(did: 'did:plc:bob', handle: 'bob.test'),
    record: const CommentRecord(content: 'A useful reply'),
    createdAt: DateTime.utc(2026),
    indexedAt: DateTime.utc(2026),
    post: CommentRef(uri: savedSubject, cid: 'root-cid'),
    stats: const CommentStats(score: 1),
    viewer: CommentViewerState.fromJson({'saved': false}),
  );

  testWidgets(
    'threaded comment menu save leaves a header bookmark until unsaved',
    (tester) async {
      final h = SavesHarness(
        (_) => jsonAnswer(200, {
          'subject': liveReply.uri,
          'saveVersion': 'reply-version',
        }),
      );
      await _pump(
        tester,
        h,
        child: CommentCard(
          parentPost: livePost,
          sessionStamp: null,
          comment: liveReply,
        ),
      );
      final bookmark = find.descendant(
        of: find.byType(CommentCard),
        matching: find.byIcon(Icons.bookmark),
      );
      expect(bookmark, findsNothing);
      await tester.tap(find.byTooltip('Comment options'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MenuItemButton, 'Save'), findsNothing);
      expect(h.saves.stateFor(liveReply.uri).saved, isTrue);
      expect(bookmark, findsOneWidget);
      expect(tester.getSize(bookmark).height, lessThan(21));
      expect(
        find.ancestor(of: bookmark, matching: find.byType(IconButton)),
        findsNothing,
      );
      expect(
        tester.getRect(bookmark).bottom,
        lessThanOrEqualTo(
          tester
              .getRect(
                find.textContaining('A useful reply', findRichText: true),
              )
              .top,
        ),
      );
      await tester.tap(find.byTooltip('Comment options'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Unsave'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MenuItemButton, 'Unsave'), findsNothing);
      expect(h.saves.stateFor(liveReply.uri).saved, isFalse);
      expect(bookmark, findsNothing);
    },
  );

  testWidgets(
    'live save feedback waits for acknowledgement and unsave has light impact',
    (tester) async {
      final impacts = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            impacts.add(call.arguments);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final acknowledged = Completer<void>();
      final h = SavesHarness(
        (_) => jsonAnswer(200, {'subject': savedSubject, 'saveVersion': 'v1'}),
      );
      h.dio.interceptors.add(
        InterceptorsWrapper(
          onResponse: (response, handler) async {
            await acknowledged.future;
            handler.next(response);
          },
        ),
      );
      await _pump(tester, h, child: liveCard());
      final outlineSize = tester
          .getRect(find.byIcon(Icons.bookmark_border))
          .size;
      await tester.tap(find.byTooltip('Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.getRect(find.byIcon(Icons.bookmark)).height,
        lessThan(outlineSize.height),
      );
      expect(h.saves.stateFor(savedSubject).busy, isTrue);
      expect(find.byType(SnackBar), findsNothing);
      acknowledged.complete();
      await tester.pumpAndSettle();
      expect(h.saves.stateFor(savedSubject).saveVersion, 'v1');
      expect(impacts, ['HapticFeedbackType.lightImpact']);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.bookmark)).color,
        AppColors.coastalMoonlitGold,
      );
      expect(find.text('Saved'), findsOneWidget);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.check_circle_outline)).color,
        CovesPalette.dark.success,
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Unsave'));
      await tester.pump();
      expect(
        tester.getRect(find.byIcon(Icons.bookmark_border)).size,
        outlineSize,
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.getRect(find.byIcon(Icons.bookmark_border)).size,
        outlineSize,
      );
      await tester.pumpAndSettle();
      expect(h.saves.stateFor(savedSubject).saved, isFalse);
      expect(impacts, [
        'HapticFeedbackType.lightImpact',
        'HapticFeedbackType.lightImpact',
      ]);
      expect(find.text('Saved'), findsNothing);
    },
  );

  for (final state in ['failed', 'ready', 'syncing']) {
    testWidgets(
      state == 'syncing'
          ? 'uncertain save offers pull-to-refresh when polling stops'
          : 'no success for ${state == 'ready' ? 'uncertain' : 'failed'} save',
      (tester) async {
        final h = SavesHarness((request) {
          if (request.method == 'GET') {
            return jsonAnswer(200, {
              'syncState': state,
              'items': [if (state == 'ready') unavailable(savedSubject, 'v1')],
            });
          }
          if (state != 'failed') {
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.receiveTimeout,
            );
          }
          return jsonAnswer(400, {'error': 'InvalidRequest'});
        });
        await _pump(tester, h, child: liveCard());
        await tester.tap(find.byTooltip('Save'));
        await tester.pumpAndSettle();
        if (state == 'ready') {
          expect(h.saves.stateFor(savedSubject).saved, isTrue);
        }
        expect(find.text('Saved'), findsNothing);
        expect(find.byIcon(Icons.check_circle_outline), findsNothing);
        if (state == 'syncing') {
          await _pump(tester, h, settle: false);
          expect(find.text('Pull down to refresh'), findsOneWidget);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          expect(find.byType(LinearProgressIndicator), findsNothing);
          expect(find.textContaining('No saves yet'), findsNothing);
        }
      },
    );
  }

  for (final card in [PostCard, CommentCard]) {
    testWidgets(
      'phone $card puts Unsave after Share and removes the observed save',
      (tester) async {
        await _phone(tester);
        final h = _library();
        await _pump(tester, h);
        final unsave = _inlineAction(tester, card, 'Unsave');
        final expected = card == PostCard
            ? {'subject': savedSubject, 'saveVersion': 'v1'}
            : {'subject': _reply, 'saveVersion': 'reply-version'};
        h.backend.answer = (_) => jsonAnswer(200, expected);
        await tester.tap(unsave);
        await tester.pumpAndSettle();
        final deletion = h.backend.requests.singleWhere(
          (r) => r.method == 'POST',
        );
        expect(deletion.path, '/xrpc/social.coves.feed.bookmark.delete');
        expect(jsonDecode(deletion.body), expected);
      },
    );
  }

  testWidgets('wide saved post keeps votes at the trailing edge', (
    tester,
  ) async {
    await _pump(tester, _library());
    final card = tester.getRect(find.byType(PostCard));
    final vote = tester.getRect(find.byTooltip('Downvote post'));
    expect(card.right - vote.right, inInclusiveRange(0, 32));
  });

  testWidgets('own saved comment omits unsupported edit and delete actions', (
    tester,
  ) async {
    await _pump(tester, _library());
    await tester.tap(find.byTooltip('Comment options'));
    await tester.pumpAndSettle();
    expect(find.text('Copy link'), findsOneWidget);
    expect(find.text('Edit comment'), findsNothing);
    expect(find.text('Delete comment'), findsNothing);
  });

  testWidgets('returning to Saved replaces stale cards with unavailable rows', (
    tester,
  ) async {
    final h = _library();
    await _pump(tester, h);
    expect(find.byType(PostCard), findsOneWidget);
    expect(find.byType(CommentCard), findsOneWidget);
    final navigator = Navigator.of(tester.element(find.byType(SavedScreen)))
      ..push<void>(MaterialPageRoute(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    h.backend.answer = (_) => jsonAnswer(200, {
      'syncState': 'ready',
      'items': [unavailable(savedSubject, 'v1'), unavailable(_reply, 'v1')],
    });
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Item unavailable'), findsNWidgets(2));
    expect(find.byType(PostCard), findsNothing);
    expect(find.byType(CommentCard), findsNothing);
  });

  final empty = find.textContaining('No saves yet');
  final syncing = find.textContaining('Syncing saves');

  final warning = find.text('Some saves couldn’t be imported.');
  late final dismiss = find.bySemanticsLabel('Dismiss');

  Future<void> expectImportWarning(WidgetTester tester, SavesHarness h) async {
    expect(warning, findsOneWidget);
    expect(dismiss, findsOneWidget);
    expect(
      tester.getSemantics(dismiss),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Refresh'), findsNothing);
    expect(syncing, findsNothing);
    await tester.pump(const Duration(minutes: 2));
    expect(h.backend.requests, hasLength(1));
  }

  testWidgets(
    'ready invalid-records keeps saved cards usable and dismisses per session',
    (tester) async {
      final h = _library(reason: 'invalid-records');
      await _pump(tester, h);
      await expectImportWarning(tester, h);
      expect(find.byType(PostCard), findsOneWidget);
      await tester.tap(find.byTooltip('Comment options'));
      await tester.pumpAndSettle();
      expect(find.text('Copy link'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(dismiss);
      await tester.pumpAndSettle();
      expect(warning, findsNothing);
      expect(dismiss, findsNothing);
      expect(h.backend.requests, hasLength(1));

      await _pump(tester, h, child: const SizedBox.shrink());
      await _pump(tester, h);
      expect(find.byType(CommentCard), findsOneWidget);
      expect(warning, findsNothing);
      expect(dismiss, findsNothing);

      h.auth.sessionId = 'second';
      h.auth.notifyWithoutChange();
      await tester.pumpAndSettle();
      expect(warning, findsOneWidget);
      expect(dismiss, findsOneWidget);
    },
  );

  testWidgets(
    'ready invalid-records without valid rows is not an empty library',
    (tester) async {
      final h = SavesHarness(
        (_) => jsonAnswer(200, {
          'syncState': 'ready',
          'reason': 'invalid-records',
          'items': [],
        }),
      );
      await _pump(tester, h);
      expect(empty, findsNothing);
      await expectImportWarning(tester, h);
      await tester.tap(dismiss);
      await tester.pumpAndSettle();
      expect(warning, findsNothing);
      expect(dismiss, findsNothing);
      expect(empty, findsNothing);
    },
  );

  testWidgets('confirmed unsave stays hidden until Saved quietly catches up', (
    tester,
  ) async {
    const removed = {'subject': savedSubject, 'saveVersion': 'v1'};
    var reads = 0;
    var indexed = false;
    final h = SavesHarness((request) {
      if (request.method == 'POST') {
        return jsonAnswer(200, removed);
      }
      reads++;
      return jsonAnswer(200, {
        'syncState': 'ready',
        'items': [if (!indexed) unavailable(savedSubject, 'v1')],
      });
    });
    final row = find.text('Item unavailable');
    void expectQuietRemoval() {
      expect(row, findsNothing);
      expect(find.bySemanticsLabel('Unsave'), findsNothing);
      expect(syncing, findsNothing);
      expect(find.textContaining('Updating saves'), findsNothing);
      expect(find.textContaining('taking longer'), findsNothing);
      expect(find.text('Retry'), findsNothing);
    }

    await _pump(tester, h);
    expect(row, findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Unsave'));
    await tester.pumpAndSettle();
    expect(h.saves.stateFor(savedSubject).saved, isFalse);
    expectQuietRemoval();

    final screen = tester.state<SavedScreenState>(find.byType(SavedScreen));
    final refresh = screen.refresh();
    await tester.pump(const Duration(milliseconds: 100));
    expect(reads, 2);
    await refresh;
    await tester.pump();
    expectQuietRemoval();
    indexed = true;
    for (var i = 0; i < 30 && reads == 2; i++) {
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expectQuietRemoval();
    }
    expect(reads, 3, reason: 'Saved should retry after a stale ready page');
    expect(empty, findsOneWidget);
    await tester.pump(const Duration(minutes: 2));
    expect(reads, 3);
    final deletion = h.backend.requests.singleWhere((r) => r.method == 'POST');
    expect(deletion.path, '/xrpc/social.coves.feed.bookmark.delete');
    expect(jsonDecode(deletion.body), removed);
  });

  testWidgets('empty Comments, paged Posts and unavailable Unsave', (
    tester,
  ) async {
    final h = SavesHarness((r) {
      if (r.method == 'POST') {
        return jsonAnswer(200, {
          'subject': savedSubject,
          'saveVersion': 'first',
        });
      }
      final query = r.uri.queryParameters;
      final posts = query['filter'] == 'posts';
      final next = posts && query['cursor'] == 'page-two';
      return jsonAnswer(200, {
        'syncState': 'ready',
        'items': [
          if (next)
            unavailable('$savedSubject-two', 'second')
          else if (query['filter'] != 'comments')
            unavailable(savedSubject, 'first'),
        ],
        if (posts && !next) 'cursor': 'page-two',
      });
    });
    await _pump(tester, h);
    final row = find.text('Item unavailable');
    final screen = tester.state<SavedScreenState>(find.byType(SavedScreen));
    expect(row, findsOneWidget);
    screen.selectFilter('comments');
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(empty, findsNothing);
    screen.selectFilter('posts');
    await tester.pumpAndSettle();
    if (row.evaluate().length == 1) {
      final more = find.text('Load more');
      if (more.evaluate().isNotEmpty) {
        await tester.tap(more);
      } else {
        await tester.drag(row, const Offset(0, -400));
      }
      await tester.pumpAndSettle();
    }
    expect(row, findsNWidgets(2));
    await tester.tap(find.bySemanticsLabel('Unsave').first);
    await tester.pumpAndSettle();
    final deletion = h.backend.requests.singleWhere((r) => r.method == 'POST');
    expect(deletion.path, '/xrpc/social.coves.feed.bookmark.delete');
    expect(jsonDecode(deletion.body), {
      'subject': savedSubject,
      'saveVersion': 'first',
    });
    expect(row, findsOneWidget);
  });

  testWidgets(
    'ConsentRequired reloads Saved after Sign in again without writing',
    (tester) async {
      final h = SavesHarness(
        (_) => jsonAnswer(403, {'error': 'ConsentRequired'}),
      );
      final auth = GatedReauthenticationAuthProvider(signedInDid: h.auth.did!);
      addTearDown(auth.dispose);
      await _pump(tester, h, auth: auth);
      final signIn = find.bySemanticsLabel('Sign in again');
      expect(auth.reauthenticateCalls, 0);
      await tester.tap(signIn);
      await tester.pump();
      expect(auth.reauthenticateCalls, 1);
      expect(h.backend.requests, hasLength(1));
      h.backend.answer = (_) => jsonAnswer(200, {
        'syncState': 'ready',
        'items': [unavailable(savedSubject, 'v1')],
      });
      // AuthProvider installs the new same-account session and notifies
      // listeners before completing reauthenticate().
      h.auth.sessionId = 'second';
      h.auth.notifyWithoutChange();
      auth.finishReauthentication(ReauthenticationResult.success);
      await tester.pumpAndSettle();
      expect(signIn, findsNothing);
      expect(find.text('Item unavailable'), findsOneWidget);
      expect(h.backend.requests.map((r) => '${r.method} ${r.path}'), [
        'GET /xrpc/social.coves.actor.getSaved',
        'GET /xrpc/social.coves.actor.getSaved',
      ]);
    },
  );

  for (final (status, error) in [
    (403, 'ConsentRequired'),
    (400, 'UnsupportedProvider'),
  ]) {
    testWidgets('$error never starts incremental authorization', (
      tester,
    ) async {
      final h = SavesHarness((_) => jsonAnswer(status, {'error': error}));
      await _pump(tester, h);
      expect(empty, findsNothing);
      expect(find.byType(Dialog), findsNothing);
      final signIn = find.bySemanticsLabel('Sign in again');
      if (error == 'ConsentRequired') {
        expect(
          find.descendant(of: find.byType(SavedScreen), matching: signIn),
          findsOneWidget,
        );
        expect(
          tester.getSemantics(signIn),
          isSemantics(isButton: true, hasTapAction: true),
        );
      } else {
        expect(signIn, findsNothing);
        expect(find.textContaining('support private saves'), findsOneWidget);
      }
      expect(
        h.backend.requests.where((r) => r.path.startsWith('/oauth/authorize')),
        isEmpty,
      );
    });
  }

  for (final (card, initialState) in [
    (PostCard, 'ready'),
    (CommentCard, 'ready'),
    (PostCard, 'syncing'),
  ]) {
    testWidgets('Live $card saves its own subject ($initialState)', (
      tester,
    ) async {
      await _phone(tester);
      final parent = PostView.fromJson({
        ..._post,
        'viewer': {'saved': false},
      });
      const uri = 'at://did:plc:bob/social.coves.community.comment/reply';
      final subject = card == PostCard ? savedSubject : uri;
      final h = SavesHarness(
        (_) => jsonAnswer(200, {
          'subject': subject,
          'saveVersion': 'reply-version',
        }),
      );
      await _pump(
        tester,
        h,
        child: Column(
          children: [
            PostCard(post: FeedViewPost(post: parent), sessionStamp: null),
            CommentCard(
              parentPost: parent,
              showThreadLine: false,
              sessionStamp: null,
              comment: liveReply,
            ),
          ],
        ),
      );
      final save = _inlineAction(tester, card, 'Save');
      await tester.tap(save);
      await tester.pumpAndSettle();
      final creation = h.backend.requests.singleWhere(
        (r) => r.method == 'POST',
      );
      expect(creation.path, '/xrpc/social.coves.feed.bookmark.create');
      expect(jsonDecode(creation.body), {'subject': subject});
      expect(h.saves.stateFor(subject).saved, isTrue);

      var reads = 0;
      var indexed = false;
      h.backend.answer = (request) {
        expect(request.method, 'GET');
        expect(request.path, '/xrpc/social.coves.actor.getSaved');
        reads++;
        final delayed = card == CommentCard && reads == 2;
        return jsonAnswer(200, {
          'syncState': !indexed
              ? initialState
              : delayed
              ? 'delayed'
              : 'ready',
          'items': [
            if (indexed && !delayed)
              {
                ...unavailable(subject, 'reply-version'),
                if (card == PostCard)
                  'view': {
                    r'$type': 'social.coves.actor.getSaved#savedPost',
                    'post': {
                      ..._post,
                      'viewer': {'saved': true, 'saveVersion': 'reply-version'},
                      'record': {'title': 'Edited title'},
                    },
                  },
              },
          ],
        });
      };
      await _pump(tester, h, settle: false);
      final original = find.textContaining(
        card == PostCard ? 'Saved title' : 'A useful reply',
        findRichText: true,
      );
      void expectQuietSave() {
        expect(find.byType(card), findsOneWidget);
        expect(original, findsOneWidget);
        expect(find.bySemanticsLabel('Unsave'), findsOneWidget);
        expect(empty, findsNothing);
        expect(syncing, findsNothing);
        expect(find.text('Pull down to refresh'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.textContaining('Updating saves'), findsNothing);
        expect(find.textContaining('taking longer'), findsNothing);
        expect(find.text('Retry'), findsNothing);
        expect(find.text('Refresh'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
      }

      expect(reads, 1);
      expectQuietSave();
      if (initialState == 'syncing') {
        for (final seconds in [1, 2, 4]) {
          await tester.pump(Duration(seconds: seconds));
          await tester.pump(const Duration(milliseconds: 100));
          expectQuietSave();
        }
        expect(reads, 4);
        await tester.pump(const Duration(minutes: 2));
        expect(reads, 4);
        expectQuietSave();
        return;
      }
      indexed = true;
      final expectedReads = card == PostCard ? 2 : 3;
      for (var i = 0; i < 30 && reads < expectedReads; i++) {
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        if (reads < expectedReads) {
          expectQuietSave();
        }
      }
      expect(reads, expectedReads);
      expect(original, findsNothing);
      expect(
        find.byType(card),
        card == PostCard ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining(
          card == PostCard ? 'Edited title' : 'Item unavailable',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Unsave'), findsOneWidget);
      await tester.pump(const Duration(minutes: 2));
      expect(reads, expectedReads);
      expect(h.backend.requests.where((r) => r.method == 'POST'), hasLength(1));
    });
  }
}
