import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/community_subscription_provider.dart';
import 'package:coves_flutter/screens/home/global_search.dart';
import 'package:coves_flutter/services/comment_change_broadcast.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/widgets/user_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/comment_removal_fixtures.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

void main() {
  const actor = 'did:plc:player?part';
  const community = 'did:plc:games?part';
  const postPath = '/post/:postUri';
  const actorPath = '/profile/:actor';
  const communityPath = '/community/:identifier';

  for (final section in ['Posts', 'Comments']) {
    testWidgets('$section hide previous text after labelling and deletion', (
      tester,
    ) async {
      final api = MockCovesApiService();
      final postChanges = PostChangeBroadcast();
      final commentChanges = CommentChangeBroadcast();
      final post = removalPost().post;
      final isPost = section == 'Posts';
      when(api.searchPosts(q: 'game', sort: 'new'))
          .thenAnswer((_) async => TimelineResponse(feed: [removalPost()]));
      when(api.searchComments(q: 'game')).thenAnswer(
        (_) async => (
          comments: [(comment: liveTarget().comment, post: post)],
          cursor: null,
        ),
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<CovesApiService>.value(value: api),
            Provider.value(value: postChanges),
            Provider.value(value: commentChanges),
            ChangeNotifierProvider<AuthProvider>(
              create: (_) => FakeAuthProvider(),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const GlobalSearchScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(section));
      await tester.enterText(find.byType(TextField), 'game');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      final original = [
        if (isPost) ...[post.title!, post.text] else targetText,
      ];
      for (final text in original) {
        expect(find.text(text), findsOneWidget);
      }

      if (isPost) {
        postChanges.replacePost(
          post.copyWith(
            record: PostRecord(
              title: post.title,
              content: post.text,
              labels: const ['nsfw'],
            ),
          ),
        );
      } else {
        commentChanges.replaceComment(
          fixtureComment(
            uri: targetUri,
            authorDid: targetAuthorDid,
            text: targetText,
            labels: const {
              'values': [
                {'val': 'nsfw'},
              ],
            },
          ),
        );
      }
      await tester.pumpAndSettle();
      expect(
        find.text(isPost ? 'Sensitive post' : 'Sensitive comment'),
        findsOneWidget,
      );
      for (final text in original) {
        expect(find.textContaining(text, findRichText: true), findsNothing);
      }

      if (isPost) {
        postChanges.replacePost(
          PostView(
            uri: post.uri,
            cid: post.cid,
            rkey: post.rkey,
            author: post.author,
            community: post.community,
            createdAt: post.createdAt,
            indexedAt: post.indexedAt,
            stats: post.stats,
            isDeleted: true,
          ),
        );
      } else {
        commentChanges.replaceComment(serverRemovedTarget());
      }
      await tester.pumpAndSettle();
      expect(
        find.text(isPost ? 'Deleted post' : 'Deleted comment'),
        findsOneWidget,
      );
      for (final text in original) {
        expect(find.textContaining(text, findRichText: true), findsNothing);
      }
    });
  }

  const postAuthor = 'did:web:example.com%3A8080';
  const postCommunity = 'did:web:cove.example.com%3A8443';
  const postUri = 'at://$postAuthor/social.coves.community.post/p';
  for (final (section, label, path, identifier) in [
    ('Posts', 'Post P', postPath, postUri),
    ('Posts', '@postauthor.coves.test', actorPath, postAuthor),
    ('Posts', 'avatar', actorPath, postAuthor),
    ('Posts', '!testcove', communityPath, postCommunity),
    ('Comments', targetText, postPath, removalPostUri),
    ('Comments', '@commenter.coves.test', actorPath, targetAuthorDid),
    ('Comments', 'avatar', actorPath, targetAuthorDid),
    ('Comments', '!testcove', communityPath, postCommunity),
    ('People', '@player.test', actorPath, actor),
    ('Communities', 'Games', communityPath, community),
  ]) {
    testWidgets('tapping $label in $section opens its destination', (
      tester,
    ) async {
      final api = MockCovesApiService();
      final auth = FakeAuthProvider();
      final post = removalPost().post.copyWith(
        community: CommunityRef(did: postCommunity, name: 'testcove'),
      );
      final result = FeedViewPost(
        post: post.copyWith(
          uri: postUri,
          author: AuthorView(did: postAuthor, handle: 'postauthor.coves.test'),
        ),
      );
      when(api.searchPosts(q: 'game', sort: 'new'))
          .thenAnswer((_) async => TimelineResponse(feed: [result]));
      when(api.searchComments(q: 'game')).thenAnswer(
        (_) async => (
          comments: [(comment: liveTarget().comment, post: post)],
          cursor: null,
        ),
      );
      when(api.searchActors(q: 'game')).thenAnswer(
        (_) async => (
          actors: [AuthorView(did: actor, handle: 'player.test')],
          cursor: null,
        ),
      );
      when(api.searchCommunities(query: 'game')).thenAnswer(
        (_) async => CommunitiesResponse(
          communities: [
            CommunityView(did: community, name: 'games', displayName: 'Games'),
          ],
        ),
      );

      late GoRouterState destination;
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const GlobalSearchScreen()),
          for (final route in [postPath, actorPath, communityPath])
            GoRoute(
              path: route,
              builder: (_, state) {
                destination = state;
                return const SizedBox();
              },
            ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<CovesApiService>.value(value: api),
            Provider(create: (_) => PostChangeBroadcast()),
            Provider(create: (_) => CommentChangeBroadcast()),
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<CommunitySubscriptionProvider>(
              create: (_) =>
                  FakeSubscriptionProvider(authProvider: auth, apiService: api),
            ),
          ],
          child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(section));
      await tester.enterText(find.byType(TextField), 'game');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(
        label == 'avatar'
            ? find.byType(UserAvatar)
            : find.text(label, findRichText: true).first,
      );
      await tester.pumpAndSettle();

      expect(destination.fullPath, path);
      expect(destination.pathParameters.values.single, identifier);
      expect(destination.uri.queryParameters, {
        if (section == 'Comments' && path == postPath) 'comment': targetUri,
      });
    });
  }
}
