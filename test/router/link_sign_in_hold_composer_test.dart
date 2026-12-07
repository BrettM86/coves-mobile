import 'dart:async';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/comments_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:coves_flutter/screens/community/community_feed_screen.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:coves_flutter/screens/eula_screen.dart';
import 'package:coves_flutter/screens/home/create_post_screen.dart';
import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:coves_flutter/widgets/sign_in_again_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../test_helpers/link_delivery.dart';
import '../test_helpers/notifications_shell_harness.dart';
import '../test_helpers/sign_in_flow_fakes.dart';

// A warm link held only for a sign-in opens on top of the screen the user
// was on, as a warm link that did not wait does: a composer under the
// sign-in-again dialog keeps its draft and Back returns to it, and a link
// held during the login screen's sign-in opens over whatever that sign-in
// leaves. A gate that appears during the sign-in still holds the link
// until it is passed. Runs through the production router and its
// platform-link wrapper.

const _communityLink = 'https://coves.social/c/gaming';
const _postUri = 'at://did:plc:writer/social.coves.community.post/3kpost';
const _draft = 'A reply the link must not discard';

final _dialog = find.byKey(const Key('sign-in-again-dialog'));

/// Whether [screen] is built at all, on or off stage.
Finder _built(Type screen) => find.byType(screen, skipOffstage: false);

void _expectNotBuilt(Type screen) => expect(_built(screen), findsNothing);

/// The production router over [auth] (and [eula] when given), with the
/// linked screens stubbed.
NotificationsRouterHarness _harness(
  WidgetTester tester,
  AuthProvider auth, {
  SettableEulaProvider? eula,
}) {
  final harness = NotificationsRouterHarness(auth: auth, eula: eula)
    ..stubSettings();
  stubLinkTargets(harness.shell.api);
  addTearDown(() => harness.dispose(tester));
  return harness;
}

/// The text of the first text field inside [screen].
String _fieldText(WidgetTester tester, Type screen) => tester
    .widget<EditableText>(
      find
          .descendant(
            of: find.byType(screen, skipOffstage: false),
            matching: find.byType(EditableText, skipOffstage: false),
          )
          .first,
    )
    .controller
    .text;

/// Types [text] into the first text field inside [screen].
Future<void> _typeInto(WidgetTester tester, Type screen, String text) async {
  await tester.enterText(
    find
        .descendant(
          of: find.byType(screen),
          matching: find.byType(EditableText),
        )
        .first,
    text,
  );
  await tester.pump();
  expect(_fieldText(tester, screen), text);
}

/// Opens the sign-in-again dialog over [screen] and taps Sign in; its
/// reauthentication then waits on the test.
Future<void> _tapSignInAgainOver(
  WidgetTester tester,
  Type screen,
  GatedReauthenticationAuthProvider auth,
) async {
  unawaited(
    showSignInAgainDialog(
      tester.element(find.byType(screen)),
      authProvider: auth,
    ),
  );
  await holdRouterFrames(tester);
  expect(_dialog, findsOneWidget);
  await tester.tap(
    find.descendant(of: _dialog, matching: find.text('Sign in')),
  );
  await tester.pump();
  expect(auth.reauthenticateCalls, 1);
}

/// Delivers [link] warm and checks at every step that the community screen
/// is not built.
Future<void> _deliverHeld(WidgetTester tester, String link) => deliverWarmLink(
  tester,
  link,
  afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
);

/// The linked community is on top; system Back closes it and shows
/// [composer] again with [draft] still in its first field.
Future<void> _expectOnTopThenBackTo(
  WidgetTester tester,
  NotificationsRouterHarness harness,
  Type composer,
  String draft,
) async {
  expect(find.byType(CommunityFeedScreen), findsOneWidget);
  expect(harness.router.state.uri.path, '/community/gaming');
  expect(_fieldText(tester, composer), draft);

  await tester.binding.handlePopRoute();
  await holdRouterFrames(tester);

  _expectNotBuilt(CommunityFeedScreen);
  expect(find.byType(composer), findsOneWidget);
  expect(_fieldText(tester, composer), draft);
}

/// Mounts signed in at /feed and pushes a ReplyScreen with [_draft] typed.
Future<void> _openReplyWithDraft(
  WidgetTester tester,
  NotificationsRouterHarness harness,
) async {
  await harness.mount(tester);
  final shell = tester.element(find.byType(MainShellScreen));
  final comments = CommentsProvider(
    harness.auth,
    postUri: _postUri,
    postCid: 'post-cid',
    apiService: harness.shell.api,
    voteProvider: shell.read<VoteProvider>(),
  );
  addTearDown(comments.dispose);
  unawaited(
    Navigator.of(shell).push(
      MaterialPageRoute<void>(
        builder: (_) => ReplyScreen(
          comment: ThreadViewComment(
            comment: CommentView(
              uri: 'at://did:plc:writer/social.coves.community.comment/3kc',
              cid: 'comment-cid',
              record: const CommentRecord(content: 'Parent comment'),
              createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
              indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
              author: AuthorView(did: '', handle: 'writer.test'),
              post: CommentRef(uri: _postUri, cid: 'post-cid'),
              stats: const CommentStats(score: 1, upvotes: 1),
            ),
          ),
          commentsProvider: comments,
          onSubmit: (content, facets, embed, {required isNsfw}) async {},
        ),
      ),
    ),
  );
  await holdRouterFrames(tester);
  expect(find.byType(ReplyScreen), findsOneWidget);
  await _typeInto(tester, ReplyScreen, _draft);
}

/// Mounts signed in at /feed, switches to the Create tab and types
/// [_draft] into its first field.
Future<void> _openCreatePostWithDraft(
  WidgetTester tester,
  NotificationsRouterHarness harness,
) async {
  await harness.mount(tester);
  await tester.tap(
    find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == 'Create',
    ),
  );
  await holdRouterFrames(tester);
  expect(find.byType(CreatePostScreen), findsOneWidget);
  await _typeInto(tester, CreatePostScreen, _draft);
}

void main() {
  group('a link held during the sign-in-again dialog over a reply opens on '
      'top of the reply, which keeps its draft', () {
    for (final result in ReauthenticationResult.values) {
      testWidgets(result.name, (tester) async {
        final auth = GatedReauthenticationAuthProvider(
          signedInDid: 'did:plc:alice',
        );
        final harness = _harness(tester, auth);
        await _openReplyWithDraft(tester, harness);
        await _tapSignInAgainOver(tester, ReplyScreen, auth);
        await _deliverHeld(tester, _communityLink);

        auth.finishReauthentication(result);
        await holdRouterFrames(
          tester,
          afterEachPump: () {
            if (_dialog.evaluate().isNotEmpty) {
              _expectNotBuilt(CommunityFeedScreen);
            }
          },
        );
        if (_dialog.evaluate().isNotEmpty) {
          // A failed or different-account sign-in keeps the dialog open.
          _expectNotBuilt(CommunityFeedScreen);
          await tester.tap(
            find.descendant(of: _dialog, matching: find.text('Cancel')),
          );
          await holdRouterFrames(tester);
        }

        expect(_dialog, findsNothing);
        expect(harness.signInTracker.isInProgress, isFalse);
        await _expectOnTopThenBackTo(tester, harness, ReplyScreen, _draft);
        expect(harness.pendingDestination.take(), isNull);
      });
    }
  });

  testWidgets('a link held during the sign-in-again dialog over the Create '
      'tab opens on top of it, which keeps its draft', (tester) async {
    final auth = GatedReauthenticationAuthProvider(
      signedInDid: 'did:plc:alice',
    );
    final harness = _harness(tester, auth);
    await _openCreatePostWithDraft(tester, harness);
    await _tapSignInAgainOver(tester, CreatePostScreen, auth);
    await _deliverHeld(tester, _communityLink);

    auth.finishReauthentication(ReauthenticationResult.success);
    await holdRouterFrames(tester);

    expect(_dialog, findsNothing);
    await _expectOnTopThenBackTo(tester, harness, CreatePostScreen, _draft);
    expect(harness.pendingDestination.take(), isNull);
  });

  group('a link to the screen under a pushed login screen, held during its '
      'sign-in, becomes the current route when the sign-in does not sign '
      'in', () {
    final rows = [
      (name: 'cancelled', error: const SignInCancelledException() as Object),
      (name: 'failed', error: Exception('boom') as Object),
    ];
    for (final row in rows) {
      testWidgets(row.name, (tester) async {
        final auth = GatedSignInAuthProvider();
        final harness = _harness(tester, auth);
        await harness.mount(tester);
        harness.router.go('/community/gaming');
        await holdRouterFrames(tester);
        unawaited(harness.router.push('/login'));
        await holdRouterFrames(tester);
        expect(find.byType(LoginScreen), findsOneWidget);

        final login = find.byType(LoginScreen);
        await tester.enterText(
          find.descendant(of: login, matching: find.byType(TextFormField)),
          'alice.test',
        );
        await tester.tap(
          find.descendant(of: login, matching: find.text('Sign in')),
        );
        await tester.pump();
        expect(auth.isAwaitingOAuth, isTrue);
        await deliverWarmLink(tester, _communityLink);
        expect(find.byType(LoginScreen), findsOneWidget);

        auth.failOAuth(row.error);
        await holdRouterFrames(tester);

        expect(auth.isAuthenticated, isFalse);
        expect(find.byType(LoginScreen), findsNothing);
        expect(find.byType(CommunityFeedScreen), findsOneWidget);
        expect(harness.router.state.uri.path, '/community/gaming');
        expect(harness.pendingDestination.take(), isNull);
      });
    }
  });

  testWidgets('a link held during a login screen sign-in over /feed opens '
      'on top of /feed after a successful sign-in, and Back returns to '
      '/feed', (tester) async {
    final auth = GatedSignInAuthProvider();
    final harness = _harness(tester, auth);
    await harness.mount(tester);
    unawaited(harness.router.push('/login'));
    await holdRouterFrames(tester);
    final login = find.byType(LoginScreen);
    await tester.enterText(
      find.descendant(of: login, matching: find.byType(TextFormField)),
      'alice.test',
    );
    await tester.tap(
      find.descendant(of: login, matching: find.text('Sign in')),
    );
    await tester.pump();
    await _deliverHeld(tester, _communityLink);

    auth.completeOAuth('did:plc:alice');
    await holdRouterFrames(tester);

    _expectNotBuilt(LoginScreen);
    expect(find.byType(CommunityFeedScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await holdRouterFrames(tester);

    _expectNotBuilt(CommunityFeedScreen);
    _expectNotBuilt(LoginScreen);
    expect(find.byType(MainShellScreen), findsOneWidget);
    expect(harness.router.state.uri.path, '/feed');
  });

  testWidgets('a link held only for a sign-in still waits behind the EULA '
      'when it becomes required, then opens once after acceptance', (
    tester,
  ) async {
    final auth = GatedReauthenticationAuthProvider(
      signedInDid: 'did:plc:alice',
    );
    final eula = SettableEulaProvider(hasAccepted: true);
    final harness = _harness(tester, auth, eula: eula);
    await _openReplyWithDraft(tester, harness);
    await _tapSignInAgainOver(tester, ReplyScreen, auth);
    await _deliverHeld(tester, _communityLink);

    eula.finishLoading(hasAccepted: false);
    await holdRouterFrames(
      tester,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );
    expect(find.byType(EulaScreen), findsOneWidget);

    auth.finishReauthentication(ReauthenticationResult.success);
    await holdRouterFrames(
      tester,
      afterEachPump: () => _expectNotBuilt(CommunityFeedScreen),
    );
    expect(find.byType(EulaScreen), findsOneWidget);
    expect(harness.signInTracker.isInProgress, isFalse);

    await eula.acceptEula();
    await holdRouterFrames(tester);

    await expectOpenedOnce(tester, harness.router, CommunityFeedScreen);
  });
}
