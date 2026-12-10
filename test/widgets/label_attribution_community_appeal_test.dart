// Community NSFW labels in the label sheet: the sheet names the community
// whose moderators applied the label and lets the author appeal it to them.
//
// B1/B2/B3 own eligibility, remote-origin and error-copy matrices; these
// cases prove the sheet and the appeal through a real PostCard.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/widgets/label_attribution.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/label_sheet_surfaces.dart';
import '../test_helpers/test_mocks.dart';

const _authorDid = 'did:plc:author';

const _postUri = 'at://did:plc:author/social.coves.community.post/p1';
const _postCid = 'cid-p1';

const _otherDid = 'did:plc:someoneelse';

const _gamingDid = 'did:plc:gaming';
const _retroDid = 'did:plc:retro';
const _puzzlesDid = 'did:plc:puzzles';

const _communityLine = 'Labeled by community moderators.';
const _instanceLine = 'Labeled by Coves moderation.';
const _aboutLabel = 'About this label';
const _appeal = 'Appeal';
const _sendAppeal = 'Send appeal';
const _reasonFieldKey = Key('appeal-reason-field');
const _bannerKey = Key('sensitive-content-banner');

/// The community a post is shown in.
typedef _ShownCommunity = ({String did, String name, String? origin});

const _ShownCommunity _gaming = (
  did: _gamingDid,
  name: 'gaming',
  origin: 'coves.social',
);

/// Community moderation of each DID in [markedBy] as nsfw label sources,
/// after Coves instance moderation when [instanceToo].
List<ContentLabelView> _nsfwMarkedBy(
  List<String> markedBy, {
  bool instanceToo = false,
}) => [
  ContentLabelView(
    value: 'nsfw',
    sources: [
      if (instanceToo)
        const ModerationSource(
          authorityDid: 'did:web:coves.test',
          scope: ModerationScope(kind: ModerationScopeKind.instance),
        ),
      for (final communityDid in markedBy)
        ModerationSource(
          authorityDid: 'did:plc:mod-of-$communityDid',
          scope: ModerationScope(
            kind: ModerationScopeKind.community,
            communityDid: communityDid,
          ),
        ),
    ],
  ),
];

/// A post by [_authorDid] shown in [community], carrying an nsfw label whose
/// sources are community moderation of each DID in [markedBy] (and Coves
/// instance moderation when [instanceToo]).
FeedViewPost _post({
  required _ShownCommunity community,
  required List<String> markedBy,
  bool instanceToo = false,
}) => FeedViewPost(
  post: PostView(
    uri: _postUri,
    cid: _postCid,
    rkey: 'p1',
    author: AuthorView(did: _authorDid, handle: 'author.coves.test'),
    community: CommunityRef(
      did: community.did,
      name: community.name,
      origin: community.origin,
    ),
    createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
    indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
    record: const PostRecord(title: 'A labelled post', content: 'Body'),
    stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
    moderation: ModerationView(
      state: ModerationState.clear,
      contentLabels: _nsfwMarkedBy(markedBy, instanceToo: instanceToo),
    ),
  ),
);

const _ShownCommunity _gamingOnLemmy = (
  did: _gamingDid,
  name: 'gaming',
  origin: 'lemmy.world',
);

const _gamingExplanation =
    'Moderators of !gaming@coves.social marked this NSFW. It is hidden '
    'behind a warning for anyone who blurs NSFW content.';
const _gamingAppealDescription =
    'If you think this label is wrong, ask the moderators of '
    '!gaming@coves.social to review it.';

/// A comment by [_authorDid] on the post, carrying the gaming community's
/// nsfw label.
CommentView _comment() => CommentView(
  uri: 'at://did:plc:author/social.coves.community.comment/c1',
  cid: 'cid-c1',
  record: const CommentRecord(content: 'Labelled comment body'),
  createdAt: DateTime(2025),
  indexedAt: DateTime(2025),
  author: AuthorView(did: _authorDid, handle: 'author.coves.test'),
  post: CommentRef(uri: _postUri, cid: _postCid),
  stats: const CommentStats(upvotes: 1, score: 1),
  moderation: ModerationView(
    state: ModerationState.clear,
    contentLabels: _nsfwMarkedBy([_gamingDid]),
  ),
);

final Finder _openSheet = find.byType(BottomSheet);

Finder _inSheet(Finder finder) =>
    find.descendant(of: _openSheet, matching: finder);

Finder _appealButtonInSheet() => _inSheet(find.text(_appeal));

/// Taps the community line's 'About this label' button and expects the
/// label sheet to open.
Future<void> _openCommunityLabelSheet(WidgetTester tester) async {
  expect(find.byKey(_bannerKey), findsOneWidget);
  expect(find.text(_communityLine), findsOneWidget);
  await tester.tap(find.bySemanticsLabel('$_aboutLabel: $_communityLine'));
  await tester.pumpAndSettle();
  expect(_openSheet, findsOneWidget, reason: 'the icon opens a sheet');
}

void main() {
  late MockCovesApiService api;

  setUp(() {
    api = MockCovesApiService();
    clearCommunityLabelSourceCache();
  });

  Future<void> pumpPostCard(
    WidgetTester tester, {
    required String viewer,
    required FeedViewPost post,
  }) async {
    useLabelSheetPhoneSurface(tester);
    final auth = FakeAuthProvider(signedInDid: viewer);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: SingleChildScrollView(
              child: PostCard(post: post, sessionStamp: null),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: postCardProviders(auth: auth, apiService: api),
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
    await tester.pump();
  }

  /// Answers getCommunity for [did] with the community [name] at [origin].
  void answerCommunity(String did, String name, String origin) {
    when(api.getCommunity(community: did)).thenAnswer(
      (_) async => CommunityView(did: did, name: name, origin: origin),
    );
  }

  testWidgets('B5 the author appeals a local community NSFW label to the '
      "shown community's moderators", (tester) async {
    const typedReason = 'It is a game screenshot, not explicit content.';
    when(
      api.appealCommunityContentLabel(
        subject: anyNamed('subject'),
        reason: anyNamed('reason'),
      ),
    ).thenAnswer(
      (_) async => CommunityLabelAppealResult(
        appealId: 'appeal-1',
        createdAt: DateTime.utc(2026, 12),
      ),
    );

    await pumpPostCard(
      tester,
      viewer: _authorDid,
      post: _post(community: _gaming, markedBy: [_gamingDid]),
    );
    await _openCommunityLabelSheet(tester);

    expect(
      _inSheet(
        find.text(
          'Moderators of !gaming@coves.social marked this NSFW. It is '
          'hidden behind a warning for anyone who blurs NSFW content.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      _inSheet(
        find.text(
          'If you think this label is wrong, ask the moderators of '
          '!gaming@coves.social to review it.',
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(_appealButtonInSheet());
    await tester.pumpAndSettle();
    expect(find.text('Appeal NSFW label'), findsOneWidget);
    await tester.enterText(find.byKey(_reasonFieldKey), typedReason);
    await tester.tap(find.text(_sendAppeal));
    await tester.pumpAndSettle();

    final captured = verify(
      api.appealCommunityContentLabel(
        subject: captureAnyNamed('subject'),
        reason: captureAnyNamed('reason'),
      ),
    ).captured;
    final subject = captured[0] as StrongRef;
    expect(
      (uri: subject.uri, cid: subject.cid),
      (uri: _postUri, cid: _postCid),
    );
    expect(captured[1], typedReason);
    verifyNever(
      api.createLabelAppeal(
        subject: anyNamed('subject'),
        reason: anyNamed('reason'),
      ),
    );
    verifyNever(api.getCommunity(community: anyNamed('community')));
    expect(find.byKey(_reasonFieldKey), findsNothing);
    expect(
      find.text(
        "Appeal sent to the community's moderators. They will review the "
        'label.',
      ),
      findsOneWidget,
    );
  });

  group('B6 a community mark from another community than the shown one', () {
    testWidgets('the sheet names the marking community once it resolves, '
        'and offers Appeal', (tester) async {
      answerCommunity(_retroDid, 'retro', 'coves.social');

      await pumpPostCard(
        tester,
        viewer: _authorDid,
        post: _post(community: _gaming, markedBy: [_retroDid]),
      );
      await _openCommunityLabelSheet(tester);

      expect(
        _inSheet(
          find.text(
            'Moderators of !retro@coves.social marked this NSFW. It is '
            'hidden behind a warning for anyone who blurs NSFW content.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        _inSheet(
          find.text(
            'If you think this label is wrong, ask the moderators of '
            '!retro@coves.social to review it.',
          ),
        ),
        findsOneWidget,
      );
      expect(_appealButtonInSheet(), findsOneWidget);
      verify(api.getCommunity(community: _retroDid)).called(1);
    });

    testWidgets('a failed lookup leaves the unnamed copy and still offers '
        'Appeal', (tester) async {
      when(api.getCommunity(community: _retroDid)).thenAnswer(
        (_) async => throw ApiException('Not found', statusCode: 404),
      );

      await pumpPostCard(
        tester,
        viewer: _authorDid,
        post: _post(community: _gaming, markedBy: [_retroDid]),
      );
      await _openCommunityLabelSheet(tester);

      expect(
        _inSheet(
          find.text(
            "This community's moderators marked this NSFW. It is hidden "
            'behind a warning for anyone who blurs NSFW content.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        _inSheet(
          find.text(
            'If you think this label is wrong, ask this community\'s '
            'moderators to review it.',
          ),
        ),
        findsOneWidget,
      );
      expect(_appealButtonInSheet(), findsOneWidget);
    });

    testWidgets('each marking community is looked up once, however often '
        'its sheet opens', (tester) async {
      answerCommunity(_retroDid, 'retro', 'coves.social');
      answerCommunity(_puzzlesDid, 'puzzles', 'coves.social');

      await pumpPostCard(
        tester,
        viewer: _authorDid,
        post: _post(community: _gaming, markedBy: [_retroDid]),
      );
      await _openCommunityLabelSheet(tester);
      // The sheet is not dismissible by barrier or drag; its Close button
      // is the way out.
      await tester.tap(_inSheet(find.byTooltip('Close')));
      await tester.pumpAndSettle();
      expect(_openSheet, findsNothing);
      await _openCommunityLabelSheet(tester);

      expect(
        _inSheet(find.textContaining('!retro@coves.social')),
        findsWidgets,
      );
      verify(api.getCommunity(community: _retroDid)).called(1);

      await pumpPostCard(
        tester,
        viewer: _authorDid,
        post: _post(community: _gaming, markedBy: [_puzzlesDid]),
      );
      await _openCommunityLabelSheet(tester);

      expect(
        _inSheet(
          find.text(
            'Moderators of !puzzles@coves.social marked this NSFW. It is '
            'hidden behind a warning for anyone who blurs NSFW content.',
          ),
        ),
        findsOneWidget,
      );
      verify(api.getCommunity(community: _puzzlesDid)).called(1);
      verifyNever(api.getCommunity(community: _retroDid));
    });

    testWidgets('a marking community that resolves to another instance gets '
        'the home-instance line and no Appeal', (tester) async {
      answerCommunity(_retroDid, 'retro', 'lemmy.world');

      await pumpPostCard(
        tester,
        viewer: _authorDid,
        post: _post(community: _gaming, markedBy: [_retroDid]),
      );
      await _openCommunityLabelSheet(tester);

      expect(
        _inSheet(
          find.text(
            '!retro@lemmy.world is moderated on its home instance, '
            'lemmy.world. Its moderators there decide appeals of this label.',
          ),
        ),
        findsOneWidget,
      );
      expect(_appealButtonInSheet(), findsNothing);
    });
  });

  testWidgets('B7 a mark by a community whose home is another instance gets '
      'the home-instance line and no Appeal for the author', (tester) async {
    await pumpPostCard(
      tester,
      viewer: _authorDid,
      post: _post(community: _gamingOnLemmy, markedBy: [_gamingDid]),
    );
    await _openCommunityLabelSheet(tester);

    expect(
      _inSheet(
        find.text(
          '!gaming@lemmy.world is moderated on its home instance, '
          'lemmy.world. Its moderators there decide appeals of this label.',
        ),
      ),
      findsOneWidget,
    );
    expect(_appealButtonInSheet(), findsNothing);
  });

  group('B8 who may appeal', () {
    testWidgets('another viewer sees the named community copy and no '
        'Appeal', (tester) async {
      await pumpPostCard(
        tester,
        viewer: _otherDid,
        post: _post(community: _gaming, markedBy: [_gamingDid]),
      );
      await _openCommunityLabelSheet(tester);

      expect(_inSheet(find.text(_gamingExplanation)), findsOneWidget);
      expect(_appealButtonInSheet(), findsNothing);
    });

    testWidgets('with both instance and community marks, the instance '
        "line's Appeal still goes to Coves moderation", (tester) async {
      when(
        api.createLabelAppeal(
          subject: anyNamed('subject'),
          reason: anyNamed('reason'),
        ),
      ).thenAnswer((_) async {});

      await pumpPostCard(
        tester,
        viewer: _authorDid,
        post: _post(
          community: _gaming,
          markedBy: [_gamingDid],
          instanceToo: true,
        ),
      );
      expect(find.text(_communityLine), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('$_aboutLabel: $_instanceLine'));
      await tester.pumpAndSettle();

      expect(
        _inSheet(
          find.text(
            'Coves moderation marked this NSFW. Only a Coves admin can '
            'remove the label.',
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(_appealButtonInSheet());
      await tester.pumpAndSettle();
      await tester.tap(find.text(_sendAppeal));
      await tester.pumpAndSettle();

      final captured = verify(
        api.createLabelAppeal(
          subject: captureAnyNamed('subject'),
          reason: anyNamed('reason'),
        ),
      ).captured;
      final subject = captured.single as StrongRef;
      expect(
        (uri: subject.uri, cid: subject.cid),
        (uri: _postUri, cid: _postCid),
      );
      verifyNever(
        api.appealCommunityContentLabel(
          subject: anyNamed('subject'),
          reason: anyNamed('reason'),
        ),
      );
      expect(find.text('Appeal sent'), findsOneWidget);
    });
  });

  group('B9 other surfaces', () {
    testWidgets("CommentCard names the parent post's community without a "
        'lookup', (tester) async {
      await pumpLabelSheetCommentCard(
        tester,
        api: api,
        viewer: _authorDid,
        comment: _comment(),
        parentPost: _post(community: _gaming, markedBy: const []).post,
      );
      await _openCommunityLabelSheet(tester);

      expect(_inSheet(find.text(_gamingExplanation)), findsOneWidget);
      verifyNever(api.getCommunity(community: anyNamed('community')));
    });

    testWidgets('DetailedPostView shows the author the named copy and '
        'Appeal', (tester) async {
      await pumpLabelSheetDetailedPostView(
        tester,
        api: api,
        viewer: _authorDid,
        post: _post(community: _gaming, markedBy: [_gamingDid]),
      );
      await _openCommunityLabelSheet(tester);

      expect(_inSheet(find.text(_gamingExplanation)), findsOneWidget);
      expect(_inSheet(find.text(_gamingAppealDescription)), findsOneWidget);
      expect(_appealButtonInSheet(), findsOneWidget);
    });
  });

  group('community appeal errors', () {
    const typedReason = 'It is a game screenshot, not explicit content.';

    /// Opens the community appeal sheet from the post card, types
    /// [typedReason] and sends it; the send fails with [errorCode].
    Future<void> sendFailingAppeal(
      WidgetTester tester,
      String errorCode,
    ) async {
      when(
        api.appealCommunityContentLabel(
          subject: anyNamed('subject'),
          reason: anyNamed('reason'),
        ),
      ).thenAnswer(
        (_) async => throw ApiException(
          errorCode,
          statusCode: 400,
          errorCode: errorCode,
        ),
      );
      await pumpPostCard(
        tester,
        viewer: _authorDid,
        post: _post(community: _gaming, markedBy: [_gamingDid]),
      );
      await _openCommunityLabelSheet(tester);
      expect(_appealButtonInSheet(), findsOneWidget);
      await tester.tap(_appealButtonInSheet());
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_reasonFieldKey), typedReason);
      await tester.tap(find.text(_sendAppeal));
      await tester.pumpAndSettle();
    }

    const finalErrors = [
      (
        errorCode: 'NotAppealable',
        message: 'Appeals of this label are not available here.',
      ),
      (
        errorCode: 'NotSubjectAuthor',
        message: 'Only the author can appeal this label.',
      ),
    ];
    for (final row in finalErrors) {
      testWidgets('B10 ${row.errorCode} closes the sheet and says '
          '"${row.message}"', (tester) async {
        await sendFailingAppeal(tester, row.errorCode);

        expect(find.byKey(_reasonFieldKey), findsNothing);
        expect(find.text(row.message), findsOneWidget);
      });
    }

    testWidgets('B11 SubjectChanged keeps the sheet open with the typed '
        'reason, its message and Send appeal enabled', (tester) async {
      await sendFailingAppeal(tester, 'SubjectChanged');

      expect(find.byKey(_reasonFieldKey), findsOneWidget);
      final field = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(_reasonFieldKey),
          matching: find.byType(EditableText),
        ),
      );
      expect(field.controller.text, typedReason);
      expect(
        find.text('This changed after it was labeled. Reload and try again.'),
        findsOneWidget,
      );
      final send = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text(_sendAppeal),
          matching: find.byType(FilledButton),
        ),
      );
      expect(send.onPressed, isNotNull);
    });
  });
}
