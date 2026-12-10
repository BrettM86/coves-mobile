import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/home/post_detail_loader.dart';
import 'package:coves_flutter/services/comments_provider_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import 'fake_providers.dart';
import 'pump_helpers.dart';
import 'test_mocks.dart';

/// The app wiring a signed-in viewer's [PostDetailLoader] reads.
class PostDetailLoaderHarness {
  PostDetailLoaderHarness(this.auth, this.authority);

  final FakeAuthProvider auth;
  final ViewerAuthorityProvider authority;
}

/// Answers every comments request on [api] with no comments.
void stubNoComments(MockCovesApiService api) {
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

/// Answers post.get for [postUri] with [answers] in order; the last answer
/// repeats for every later request.
void answerPostGetsInOrder(
  MockCovesApiService api,
  String postUri,
  List<PostGetResult> answers,
) {
  var postGets = 0;
  when(api.getPost(postUri)).thenAnswer((_) async {
    final answer =
        answers[postGets < answers.length ? postGets : answers.length - 1];
    postGets++;
    return answer;
  });
}

/// Pumps a [PostDetailLoader] for [postUri] signed in as [viewerDid], whose
/// post.get goes through [api] (no fetcher override), and lets the first
/// request finish.
Future<PostDetailLoaderHarness> pumpPostDetailLoader(
  WidgetTester tester, {
  required MockCovesApiService api,
  required String postUri,
  required String viewerDid,
}) async {
  final auth = FakeAuthProvider(signedInDid: viewerDid);
  addTearDown(auth.dispose);
  final authority = ViewerAuthorityProvider(
    apiService: api,
    authProvider: auth,
  );
  addTearDown(authority.dispose);
  final commentService = MockCommentService();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ...profileScreenProviders(
          auth: auth,
          apiService: api,
          commentService: commentService,
          viewerAuthority: authority,
        ),
        Provider<CommentsProviderCache>(
          create: (context) => CommentsProviderCache(
            authProvider: auth,
            voteProvider: context.read<VoteProvider>(),
            commentService: commentService,
            apiService: api,
          ),
          dispose: (_, cache) => cache.dispose(),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        home: PostDetailLoader(postUri: postUri),
      ),
    ),
  );
  await pumpFrames(tester);
  return PostDetailLoaderHarness(auth, authority);
}
