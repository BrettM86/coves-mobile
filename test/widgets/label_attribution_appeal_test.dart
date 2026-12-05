// B9: under the sensitive-content banner, PostCard, DetailedPostView and
// CommentCard show who labelled the content, each line followed by a circled
// '!' button ('About this label', no 'Learn more' text), which opens a sheet
// that offers 'Appeal' only to an eligible author.
// B10: the appeal sheet closes on success and on the final errors, and stays
// open with the typed reason on the others.
//
// B6/B7 own the attribution and eligibility matrices; these cases prove only
// the wiring on each surface.
import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/block_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/streamable_service.dart';
import 'package:coves_flutter/widgets/comment_card.dart';
import 'package:coves_flutter/widgets/detailed_post_view.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

const _authorDid = 'did:plc:author';
const _otherDid = 'did:plc:someoneelse';

const _postUri = 'at://did:plc:author/social.coves.community.post/p1';
const _postCid = 'cid-p1';
const _commentUri = 'at://did:plc:author/social.coves.community.comment/c1';

const _instanceLine = 'Labeled by Coves moderation.';
const _authorLine = 'Labeled by the author.';
const _learnMore = 'Learn more';
const _aboutLabel = 'About this label';
const _appeal = 'Appeal';
const _sendAppeal = 'Send appeal';
const _reasonFieldKey = Key('appeal-reason-field');
const _bannerKey = Key('sensitive-content-banner');

/// The instance's own nsfw label.
const _instanceNsfw = ModerationView(
  state: ModerationState.clear,
  contentLabels: [
    ContentLabelView(
      value: 'nsfw',
      sources: [
        ModerationSource(
          authorityDid: 'did:web:coves.test',
          scope: ModerationScope(kind: ModerationScopeKind.instance),
        ),
      ],
    ),
  ],
);

FeedViewPost _post() => FeedViewPost(
  post: PostView(
    uri: _postUri,
    cid: _postCid,
    rkey: 'p1',
    author: AuthorView(did: _authorDid, handle: 'author.coves.test'),
    community: CommunityRef(did: 'did:plc:community', name: 'testcove'),
    createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
    indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
    record: const PostRecord(
      title: 'A labelled post',
      content: 'Labelled body',
    ),
    stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
    moderation: _instanceNsfw,
  ),
);

/// A comment the author self-labelled nsfw that also carries the instance
/// label.
CommentView _comment() => CommentView(
  uri: _commentUri,
  cid: 'cid-c1',
  record: const CommentRecord(
    content: 'Labelled comment body',
    labels: {
      r'$type': 'com.atproto.label.defs#selfLabels',
      'values': [
        {'val': 'nsfw'},
      ],
    },
  ),
  createdAt: DateTime(2025),
  indexedAt: DateTime(2025),
  author: AuthorView(did: _authorDid, handle: 'author.coves.test'),
  post: CommentRef(uri: _postUri, cid: _postCid),
  stats: const CommentStats(upvotes: 1, score: 1),
  moderation: _instanceNsfw,
);

final Finder _openSheet = find.byType(BottomSheet);

Finder _appealButtonInSheet() =>
    find.descendant(of: _openSheet, matching: find.text(_appeal));

void _usePhoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Expects [lines] under the banner, each with an 'About this label' icon
/// and no 'Learn more' text, then taps the last icon and expects the
/// explanation sheet to open.
Future<void> _openLabelSheet(WidgetTester tester, List<String> lines) async {
  expect(find.byKey(_bannerKey), findsOneWidget);
  for (final line in lines) {
    expect(find.text(line), findsOneWidget, reason: line);
  }
  expect(find.text(_learnMore), findsNothing);
  final icons = find.byTooltip(_aboutLabel);
  expect(icons, findsNWidgets(lines.length));
  expect(
    find.descendant(of: icons.last, matching: find.byIcon(Icons.error_outline)),
    findsOneWidget,
  );
  await tester.tap(icons.last);
  await tester.pumpAndSettle();
  expect(_openSheet, findsOneWidget, reason: 'the icon opens a sheet');
}

void main() {
  late MockCovesApiService api;

  setUp(() {
    api = MockCovesApiService();
  });

  Future<void> pumpPostCard(
    WidgetTester tester, {
    required String viewer,
  }) async {
    _usePhoneSurface(tester);
    final auth = FakeAuthProvider(signedInDid: viewer);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: SingleChildScrollView(
              child: PostCard(post: _post(), sessionStamp: null),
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

  group('B9 attribution and the label sheet', () {
    testWidgets('each About this label button names its own line, and its '
        'semantics tap opens the sheet', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPostCard(tester, viewer: _authorDid);

      final button = find.bySemanticsLabel('About this label: $_instanceLine');
      expect(button, findsOneWidget);
      expect(find.bySemanticsLabel('About this label'), findsNothing);

      tester.semantics.tap(
        find.semantics.byLabel('About this label: $_instanceLine'),
      );
      await tester.pumpAndSettle();
      expect(_openSheet, findsOneWidget);
      semantics.dispose();
    });

    testWidgets('PostCard: tapping the line text also opens the label sheet', (
      tester,
    ) async {
      await pumpPostCard(tester, viewer: _authorDid);

      await tester.tap(find.text(_instanceLine));
      await tester.pumpAndSettle();

      expect(_openSheet, findsOneWidget);
      expect(_appealButtonInSheet(), findsOneWidget);
    });

    testWidgets('PostCard: the author sees Appeal in the label sheet', (
      tester,
    ) async {
      await pumpPostCard(tester, viewer: _authorDid);

      await _openLabelSheet(tester, [_instanceLine]);

      expect(_appealButtonInSheet(), findsOneWidget);
    });

    testWidgets('PostCard: another viewer sees no Appeal in the label '
        'sheet', (tester) async {
      await pumpPostCard(tester, viewer: _otherDid);

      await _openLabelSheet(tester, [_instanceLine]);

      expect(_appealButtonInSheet(), findsNothing);
    });

    testWidgets('DetailedPostView: the author sees Appeal in the label '
        'sheet', (tester) async {
      _usePhoneSurface(tester);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<StreamableService>.value(value: StreamableService()),
            Provider<CovesApiService>.value(value: api),
            ChangeNotifierProvider<AuthProvider>.value(
              value: FakeAuthProvider(signedInDid: _authorDid),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: SingleChildScrollView(
                child: DetailedPostView(post: _post()),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await _openLabelSheet(tester, [_instanceLine]);

      expect(_appealButtonInSheet(), findsOneWidget);
    });

    testWidgets('CommentCard: author and instance lines show, and the author '
        'sees Appeal in the label sheet', (tester) async {
      _usePhoneSurface(tester);
      final auth = FakeAuthProvider(signedInDid: _authorDid);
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
                child: CommentCard(comment: _comment(), sessionStamp: null),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await _openLabelSheet(tester, [_authorLine, _instanceLine]);

      expect(_appealButtonInSheet(), findsOneWidget);
    });
  });

  group('B10 appeal sheet', () {
    const typedReason = 'It is a museum sculpture, not explicit content.';

    void answerAppeal(Future<void> Function() answer) {
      when(
        api.createLabelAppeal(
          subject: anyNamed('subject'),
          reason: anyNamed('reason'),
        ),
      ).thenAnswer((_) => answer());
    }

    /// Opens the appeal sheet from the post card's label sheet, types
    /// [typedReason] and sends it.
    Future<void> sendAppeal(WidgetTester tester) async {
      await pumpPostCard(tester, viewer: _authorDid);
      await _openLabelSheet(tester, [_instanceLine]);
      await tester.tap(_appealButtonInSheet());
      await tester.pumpAndSettle();
      expect(find.byKey(_reasonFieldKey), findsOneWidget);
      await tester.enterText(find.byKey(_reasonFieldKey), typedReason);
      await tester.tap(find.text(_sendAppeal));
      await tester.pumpAndSettle();
    }

    String fieldText(WidgetTester tester) => tester
        .widget<EditableText>(
          find.descendant(
            of: find.byKey(_reasonFieldKey),
            matching: find.byType(EditableText),
            matchRoot: true,
          ),
        )
        .controller
        .text;

    testWidgets('success sends the typed reason for the post, closes the '
        "sheet and says 'Appeal sent'", (tester) async {
      answerAppeal(() async {});

      await sendAppeal(tester);

      final captured = verify(
        api.createLabelAppeal(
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
      expect(find.byKey(_reasonFieldKey), findsNothing);
      expect(find.text('Appeal sent'), findsOneWidget);
    });

    testWidgets('F3 while a send is in flight the sheet survives a barrier '
        "tap and a drag down, then closes on success with 'Appeal sent' "
        'and leaves the post underneath', (tester) async {
      final pending = Completer<void>();
      answerAppeal(() => pending.future);
      await pumpPostCard(tester, viewer: _authorDid);
      await _openLabelSheet(tester, [_instanceLine]);
      await tester.tap(_appealButtonInSheet());
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_reasonFieldKey), typedReason);
      await tester.tap(find.text(_sendAppeal));
      await tester.pump();

      // The barrier, above the sheet.
      await tester.tapAt(const Offset(200, 20));
      await tester.pump(const Duration(seconds: 1));
      await tester.drag(_openSheet, const Offset(0, 800));
      await tester.pump(const Duration(seconds: 1));

      expect(
        find.byKey(_reasonFieldKey),
        findsOneWidget,
        reason: 'the sheet stays while the send is in flight',
      );

      pending.complete();
      await tester.pumpAndSettle();

      expect(find.byKey(_reasonFieldKey), findsNothing);
      expect(find.text('Appeal sent'), findsOneWidget);
      expect(find.byType(PostCard), findsOneWidget);
    });

    testWidgets('T6 the reason field keeps at most 2000 characters', (
      tester,
    ) async {
      await pumpPostCard(tester, viewer: _authorDid);
      await _openLabelSheet(tester, [_instanceLine]);
      await tester.tap(_appealButtonInSheet());
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(_reasonFieldKey), 'a' * 2001);
      await tester.pump();

      expect(fieldText(tester).length, 2000);
    });

    testWidgets('SubjectChanged keeps the sheet open with the typed reason '
        'and shows its message', (tester) async {
      answerAppeal(
        () async => throw ApiException(
          'Subject changed',
          statusCode: 400,
          errorCode: 'SubjectChanged',
        ),
      );

      await sendAppeal(tester);

      expect(find.byKey(_reasonFieldKey), findsOneWidget);
      expect(fieldText(tester), typedReason);
      expect(
        find.text('This changed after it was labeled. Reload and try again.'),
        findsWidgets,
      );
    });

    testWidgets('AppealAlreadyOpen closes the sheet and shows its message', (
      tester,
    ) async {
      answerAppeal(
        () async => throw ApiException(
          'Appeal already open',
          statusCode: 400,
          errorCode: 'AppealAlreadyOpen',
        ),
      );

      await sendAppeal(tester);

      expect(find.byKey(_reasonFieldKey), findsNothing);
      expect(
        find.text('You already have an open appeal for this.'),
        findsOneWidget,
      );
    });
  });
}
