import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/community_subscription_provider.dart';
import 'package:coves_flutter/providers/saves_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/saved_screen.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/services/viewer_state_hydrator.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../providers/saves_provider_test.dart'
    show SavesHarness, savedSubject, unavailable;
import '../test_helpers/fake_providers.dart';
import '../test_helpers/sign_in_exchange_harness.dart';

final _preview = PostView.fromJson({
  'uri': savedSubject,
  'cid': 'cid',
  'rkey': 'one',
  'author': {'did': 'did:plc:author', 'handle': 'author.test'},
  'community': {'did': 'did:plc:community', 'name': 'forum'},
  'record': {'title': 'Cached title'},
  'createdAt': '2026-01-01T00:00:00Z',
  'indexedAt': '2026-01-01T00:00:00Z',
  'stats': {'upvotes': 1, 'downvotes': 0, 'score': 1, 'commentCount': 0},
  'viewer': {
    'saved': false,
    'vote': 'up',
    'voteUri': 'at://did:plc:alice/social.coves.feed.vote/one',
  },
});

SavesHarness _library({bool Function()? indexed}) => SavesHarness((request) {
  if (request.method == 'POST') {
    return jsonAnswer(200, {'subject': savedSubject, 'saveVersion': 'v1'});
  }
  return jsonAnswer(200, {
    'syncState': 'ready',
    'items': [if (indexed?.call() ?? false) unavailable(savedSubject, 'v1')],
  });
});

Future<void> _open(
  WidgetTester tester,
  SavesHarness h, {
  SavesProvider? saves,
  PostChangeBroadcast? posts,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: MultiProvider(
          providers: [
            ...postCardProviders(
              auth: h.auth,
              apiService: h.api,
              postChangeBroadcast: posts,
            ),
            ChangeNotifierProvider.value(value: saves ?? h.saves),
            Provider(
              create: (context) => ViewerStateHydrator(
                authProvider: h.auth,
                voteProvider: context.read<VoteProvider>(),
                subscriptionProvider: context
                    .read<CommunitySubscriptionProvider>(),
              ),
            ),
          ],
          child: const CustomScrollView(slivers: [SavedScreen.profileSliver()]),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester, SavesProvider saves) async {
  final result = saves.toggle(savedSubject, saved: false, post: _preview);
  await tester.pumpAndSettle();
  expect(await result, isTrue);
}

void main() {
  testWidgets('mounted Saved quietly reconciles a save made elsewhere', (
    tester,
  ) async {
    var indexed = false;
    final h = _library(indexed: () => indexed);
    await _open(tester, h);
    expect(find.textContaining('No saves yet'), findsOneWidget);
    await _save(tester, h.saves);
    expect(find.byType(PostCard), findsOneWidget);
    indexed = true;
    for (
      var i = 0;
      i < 10 && find.byType(PostCard).evaluate().isNotEmpty;
      i++
    ) {
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.textContaining('Updating saves'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Retry'), findsNothing);
    }
    expect(find.text('Item unavailable'), findsOneWidget);
    expect(find.byType(PostCard), findsNothing);
    expect(h.backend.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  testWidgets('a cached preview never seeds vote state', (tester) async {
    final h = _library();
    await _save(tester, h.saves);
    await _open(tester, h);
    expect(find.byType(PostCard), findsOneWidget);
    final votes = tester.element(find.byType(SavedScreen)).read<VoteProvider>();
    expect(votes.isLiked(savedSubject), isFalse);
  });

  testWidgets('removal before Saved opens suppresses the unindexed preview', (
    tester,
  ) async {
    final h = _library();
    final posts = PostChangeBroadcast();
    final saves = SavesProvider(
      apiService: h.api,
      authProvider: h.auth,
      postChangeBroadcast: posts,
    );
    addTearDown(saves.dispose);
    await _save(tester, saves);
    posts.removePost(savedSubject);
    await _open(tester, h, saves: saves, posts: posts);
    expect(find.byType(PostCard), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(PostCard), findsNothing);
  });

  testWidgets('same-account session replacement reloads mounted Saved', (
    tester,
  ) async {
    var indexed = false;
    final h = _library(indexed: () => indexed);
    await _open(tester, h);
    expect(find.textContaining('No saves yet'), findsOneWidget);
    indexed = true;
    h.auth.sessionId = 'second';
    h.auth.notifyWithoutChange();
    await tester.pumpAndSettle();
    expect(find.text('Item unavailable'), findsOneWidget);
    expect(h.backend.requests, hasLength(2));
  });
}
