import 'dart:async';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'reply_context_text_helpers.dart';
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';
import 'reply_screen_test_harness.dart' show ReplyScreenHarness;

const _moderation = ModerationView(
  state: ModerationState.clear,
  contentLabels: [ContentLabelView(value: 'nsfw')],
);

ThreadViewComment _sensitive(String id, String body, {bool self = false}) {
  final view = previewCommentView(id: id, body: body, handle: '$id.test');
  return ThreadViewComment(
    comment: self
        ? view.withEditedRecord(
            record: view.record!.withNsfwSelfLabel(enabled: true),
            cid: view.cid,
          )
        : view.withAppliedModeration(_moderation),
  );
}

void main() {
  final banner = find.byKey(const Key('sensitive-content-banner'));
  testWidgets('parent and ancestor labels name the remote home instance', (
    tester,
  ) async {
    const did = 'did:plc:gaming';
    const moderation = ModerationView(
      state: ModerationState.clear,
      contentLabels: [
        ContentLabelView(
          value: 'nsfw',
          sources: [
            ModerationSource(
              authorityDid: 'did:plc:moderator',
              scope: ModerationScope(
                kind: ModerationScopeKind.community,
                communityDid: did,
              ),
            ),
          ],
        ),
      ],
    );
    ThreadViewComment marked(String id) => ThreadViewComment(
      comment: previewCommentView(
        id: id,
        body: id,
        handle: '$id.test',
      ).withAppliedModeration(moderation),
    );

    final harness = ReplyScreenHarness();
    addTearDown(harness.dispose);
    await harness.pumpBase(tester);
    final ancestor = marked('ancestor');
    unawaited(
      harness.navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => ReplyScreen(
            comment: marked('parent'),
            ancestors: [ancestor],
            community: CommunityRef(
              did: did,
              name: 'gaming',
              origin: 'lemmy.world',
            ),
            commentsProvider: harness.commentsProvider,
            onSubmit: (content, facets, embed, {required isNsfw}) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapEarlier(tester, '1 earlier');
    final row = replyAncestorRow(ancestor.comment.uri);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();

    final labels = find.text('Labeled by community moderators.');
    expect(labels, findsNWidgets(2));
    for (final label in [labels.first, labels.last]) {
      await tester.ensureVisible(label);
      await tester.tap(label);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          '!gaming@lemmy.world is moderated on its home instance, lemmy.world.',
        ),
        findsOneWidget,
      );
      harness.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
    }
  });

  for (final self in [true, false]) {
    testWidgets('${self ? 'self-labelled' : 'moderated'} parent stays hidden '
        'until revealed and keeps its reveal across modes', (tester) async {
      const secret = 'Private parent';
      await pumpReplyPanes(
        tester,
        comment: _sensitive('parent', '$secret $previewLongText', self: self),
        inset: 300,
        ancestors: previewAncestorChain(1),
      );
      expect(contextParagraphFinder(secret), findsNothing);
      await tapEarlier(tester, '1 earlier');
      expect(paneState(tester), 'Split');
      expect(contextParagraphFinder(secret), findsNothing);
      await tester.ensureVisible(banner);
      await tester.tap(banner);
      await tester.pumpAndSettle();
      expect(contextParagraphFinder(secret), findsOneWidget);

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Peek');
      expect(contextParagraphFinder(secret), findsOneWidget);
      await hideReplyKeyboard(tester);
      expect(replyDraftStrip, findsOneWidget);
      expect(contextParagraphFinder(secret), findsOneWidget);
      await tester.tap(banner);
      await tester.pumpAndSettle();
      expect(contextParagraphFinder(secret), findsNothing);
    });
  }

  testWidgets('collapsed and expanded ancestors protect hidden text from '
      'selection and keep independent reveals in Read', (tester) async {
    final first = _sensitive('first', 'First secret', self: true);
    final second = _sensitive('second', 'Second secret');
    await pumpReplyPanes(
      tester,
      comment: ThreadViewComment(
        comment: previewCommentView(
          id: 'parent',
          body: 'Public parent.',
          handle: 'parent.test',
        ),
      ),
      ancestors: [first, second],
      inset: 300,
    );
    final copied = captureClipboard(tester);
    await tapEarlier(tester, '2 earlier');
    for (final ancestor in [first, second]) {
      final row = replyAncestorRow(ancestor.comment.uri);
      final body = contextParagraphFinder(ancestor.comment.record!.content);
      expect(body, findsNothing, reason: 'collapsed');
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(body, findsNothing, reason: 'expanded');
      expect(find.descendant(of: row, matching: banner), findsOneWidget);
    }

    await hideReplyKeyboard(tester);
    await longPressContextWord(tester, 'Public parent.', 'Public');
    await tapContextToolbar(tester, 'Select all');
    await tapContextToolbar(tester, 'Copy');
    expect(copied, ['Public parent.']);

    final reveal = find.descendant(
      of: replyAncestorRow(first.comment.uri),
      matching: banner,
    );
    await tester.ensureVisible(reveal);
    await tester.tap(reveal);
    await tester.pumpAndSettle();
    expect(contextParagraphFinder('First secret'), findsOneWidget);
    expect(contextParagraphFinder('Second secret'), findsNothing);
    await tester.tap(replyDraftStrip);
    await tester.pump();
    await stepKeyboardInset(tester, 300);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Split');
    expect(contextParagraphFinder('First secret'), findsOneWidget);
    expect(contextParagraphFinder('Second secret'), findsNothing);
  });

  for (final post in [false, true]) {
    testWidgets('tapping a media-only ${post ? 'post' : 'comment'} label '
        'expands Peek', (tester) async {
      final embed = ImagesPostEmbed(
        type: 'social.coves.embed.images#view',
        images: [
          const EmbedImage(thumb: previewLinkThumb, fullsize: previewLinkThumb),
        ],
        data: const {},
      );
      await pumpReplyPanes(
        tester,
        post: post ? previewPost(text: '', title: null, embed: embed) : null,
        comment: post
            ? null
            : ThreadViewComment(
                comment: previewCommentView(
                  id: 'photo',
                  body: '',
                  handle: 'photo.test',
                  embed: embed,
                ),
              ),
      );
      expect(paneState(tester), 'Peek');
      await tester.tap(find.text(post ? 'Image' : '1 image'));
      await settleContext(tester);
      expect(paneState(tester), 'Split');
    });
  }
}
