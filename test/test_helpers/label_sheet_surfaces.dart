// Pumps DetailedPostView and CommentCard on a phone-sized surface with the
// providers their label attribution lines and label sheet read.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/streamable_service.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/detailed_post_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import 'fake_providers.dart';
import 'test_mocks.dart';

/// A 400x1200 logical-pixel surface, reset after the test.
void useLabelSheetPhoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Pumps [post] in a DetailedPostView signed in as [viewer].
Future<void> pumpLabelSheetDetailedPostView(
  WidgetTester tester, {
  required CovesApiService api,
  required String viewer,
  required FeedViewPost post,
}) async {
  useLabelSheetPhoneSurface(tester);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<StreamableService>.value(value: StreamableService()),
        Provider<CovesApiService>.value(value: api),
        ChangeNotifierProvider<AuthProvider>.value(
          value: FakeAuthProvider(signedInDid: viewer),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SingleChildScrollView(child: DetailedPostView(post: post)),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Pumps [comment] in a CommentCard, under [parentPost] when given, signed
/// in as [viewer].
Future<void> pumpLabelSheetCommentCard(
  WidgetTester tester, {
  required CovesApiService api,
  required String viewer,
  required CommentView comment,
  PostView? parentPost,
}) async {
  useLabelSheetPhoneSurface(tester);
  final auth = FakeAuthProvider(signedInDid: viewer);
  final votes = MockVoteProvider();
  when(votes.isLiked(any)).thenReturn(false);
  when(votes.getVoteState(any)).thenReturn(null);
  when(votes.isPending(any)).thenReturn(false);
  when(votes.getAdjustedScore(any, any))
      .thenAnswer((invocation) => invocation.positionalArguments[1] as int);
  final blocks = BlockProvider(apiService: api, authProvider: auth);
  addTearDown(blocks.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<CovesApiService>.value(value: api),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<VoteProvider>.value(value: votes),
        ChangeNotifierProvider<BlockProvider>.value(value: blocks),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SingleChildScrollView(
            child: CommentCard(
              comment: comment,
              parentPost: parentPost,
              sessionStamp: null,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}
