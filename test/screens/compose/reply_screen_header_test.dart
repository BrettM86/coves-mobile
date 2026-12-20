import 'dart:async';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/theme/coves_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test_helpers/fake_image_cache_manager.dart';
import '../../test_helpers/semantics_helpers.dart';
import '../../widgets/composer/formatting_toolbar_test_helpers.dart';
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';
import 'reply_screen_test_harness.dart';

/// The header pill's filled box.
final _pill = find.byKey(const ValueKey('replyPill'));

/// The pill's fill color.
Color? _pillFill(WidgetTester tester) =>
    (tester.widget<Container>(_pill).decoration! as BoxDecoration).color;

/// The color the pill's [text] renders in.
Color? _pillTextColor(WidgetTester tester, String text) => tester
    .widget<RichText>(
      find.descendant(
        of: find.descendant(of: _pill, matching: find.text(text)),
        matching: find.byType(RichText),
      ),
    )
    .text
    .style
    ?.color;

/// The pill's semantics node, found only inside the AppBar.
Finder _headerNode(String label) =>
    find.descendant(of: find.byType(AppBar), matching: button(label));

void main() {
  late ReplyScreenHarness harness;

  setUp(() => harness = ReplyScreenHarness());
  tearDown(() => harness.dispose());

  group('ReplyScreen header', () {
    testWidgets('B1 is a 52 tall AppBar holding Cancel, NSFW and the Reply '
        'pill, which turns from the disabled to the enabled colors once '
        'the draft has text', (tester) async {
      await harness.openRecordingReply(tester);

      final appBar = find.byType(AppBar);
      expect(tester.getSize(appBar).height, 52);
      final headerTexts = [
        for (final text in tester.widgetList<Text>(
          find.descendant(of: appBar, matching: find.byType(Text)),
        ))
          text.data ?? text.textSpan!.toPlainText(),
      ];
      expect(headerTexts, unorderedEquals(['Cancel', 'NSFW', 'Reply']));
      expect(find.descendant(of: appBar, matching: _pill), findsOneWidget);

      final palette = tester.element(_pill).palette;
      expect(_pillFill(tester), palette.recessed);
      expect(_pillTextColor(tester, 'Reply'), palette.textSecondary);

      await tester.enterText(find.byType(EditableText), 'Hello');
      await tester.pump();

      expect(_pillFill(tester), palette.primary);
      expect(_pillTextColor(tester, 'Reply'), palette.onPrimary);
    });

    toolbarTest('at 2x text on a narrow phone the reply and edit headers '
        'keep all actions visible and usable', (tester) async {
      for (final editing in [false, true]) {
        final parent = previewLongComment();
        await pumpReplyPanes(
          tester,
          comment: editing ? null : parent,
          editing: editing ? parent.comment : null,
          size: const Size(320, 568),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        final header = tester.getRect(find.byType(AppBar));
        if (editing) {
          // Transform both corners: a FittedBox can shrink the painted title
          // without changing the paragraph's layout size.
          final title = tester.renderObject<RenderBox>(
            find.text('Edit comment'),
          );
          final painted = Rect.fromPoints(
            title.localToGlobal(Offset.zero),
            title.localToGlobal(title.size.bottomRight(Offset.zero)),
          );
          expect(painted.width, greaterThan(100), reason: '$painted');
          expect(painted.height, greaterThanOrEqualTo(18), reason: '$painted');
          expect(painted.intersect(header), painted);
        }
        final actions = [find.text('Cancel'), replyNsfwToggle, _pill];
        var left = header.left;
        for (final action in actions) {
          final rect = tester.getRect(action);
          expect(rect.left, greaterThanOrEqualTo(left));
          expect(rect.right, lessThanOrEqualTo(header.right));
          expect(rect.top, greaterThanOrEqualTo(header.top));
          expect(rect.bottom, lessThanOrEqualTo(header.bottom));
          left = rect.right;
        }
        expect(find.text(editing ? 'Save' : 'Reply'), findsOneWidget);
        await tester.tap(find.text('NSFW'));
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      }
    });

    testWidgets('B2 tapping Reply submits once and shows a spinner on the '
        'primary fill until the send ends; a second tap meanwhile does '
        'nothing', (tester) async {
      final send = Completer<void>();
      final submissions = <String>[];
      await harness.pumpBase(tester);
      await harness.pushReply(
        tester,
        comment: createComment('at://did:plc:author/comment/1'),
        onSubmit: (content, facets, embed, {required isNsfw}) {
          submissions.add(content);
          return send.future;
        },
      );
      await tester.enterText(find.byType(EditableText), 'In flight');
      await tester.pump();

      await tester.tap(find.text('Reply'));
      await tester.pump();
      await tester.pump();

      expect(submissions, ['In flight']);
      expect(find.text('Reply'), findsNothing);
      expect(find.text('Cancel'), findsNothing);
      expect(find.text('Close'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
      expect(find.bySemanticsLabel('Add image'), findsNothing);
      final palette = tester.element(_pill).palette;
      final spinner = find.descendant(
        of: _pill,
        matching: find.byType(CircularProgressIndicator),
      );
      expect(spinner, findsOneWidget);
      expect(
        tester.widget<CircularProgressIndicator>(spinner).valueColor?.value,
        palette.onPrimary,
      );
      expect(_pillFill(tester), palette.primary);

      await tester.tap(_pill, warnIfMissed: false);
      await tester.pump();
      await tester.pump();
      expect(submissions, ['In flight'], reason: 'the second tap is ignored');

      send.complete();
      await tester.pumpAndSettle();
      expect(submissions, hasLength(1));
    });

    toolbarTest('B3 the pill is a Send comment button in the AppBar, '
        'disabled while empty, and a screen reader submits through its '
        'semantics tap', (tester) async {
      final submissions = await harness.openRecordingReply(tester);

      expect(_headerNode('Send comment'), findsOneWidget);
      expect(
        tester.getSemantics(_headerNode('Send comment')),
        isSemantics(
          label: 'Send comment',
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
        ),
      );

      await tester.enterText(find.byType(EditableText), 'Sent by TalkBack');
      await tester.pump();
      expect(
        tester.getSemantics(_headerNode('Send comment')),
        isSemantics(
          label: 'Send comment',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
        ),
      );

      activateBySemantics(tester, _headerNode('Send comment'));
      await tester.pumpAndSettle();

      expect(submissions, hasLength(1));
      expect(submissions.single.$1, 'Sent by TalkBack');
    });

    toolbarTest('B3 edit mode: the pill is a Save comment button in the '
        'AppBar, disabled once the text is cleared, and a screen reader '
        'saves through its semantics tap', (tester) async {
      final submissions = <String>[];
      await harness.pumpBase(tester);
      await harness.pushEdit(
        tester,
        comment: CommentView(
          uri: 'at://did:plc:testuser/social.coves.community.comment/e2',
          cid: 'cid-e2',
          record: const CommentRecord(content: 'Stored text'),
          createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
          indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
          author: AuthorView(
            did: 'did:plc:testuser',
            handle: 'testuser.coves.test',
          ),
          post: CommentRef(uri: testPostUri, cid: testPostCid),
          stats: const CommentStats(score: 1, upvotes: 1),
        ),
        onSubmit: (content, facets) async => submissions.add(content),
      );

      expect(_headerNode('Save comment'), findsOneWidget);

      await tester.enterText(find.byType(EditableText), '');
      await tester.pump();
      expect(
        tester.getSemantics(_headerNode('Save comment')),
        isSemantics(
          label: 'Save comment',
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
        ),
      );

      await tester.enterText(find.byType(EditableText), 'Edited text');
      await tester.pump();
      expect(
        tester.getSemantics(_headerNode('Save comment')),
        isSemantics(
          label: 'Save comment',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
        ),
      );

      activateBySemantics(tester, _headerNode('Save comment'));
      await tester.pumpAndSettle();

      expect(submissions, ['Edited text']);
    });
  });

  toolbarTest('B5 the reply route is named for the author being replied '
      'to: display name, else @handle; a post reply names the post '
      'author', (tester) async {
    final rows =
        <
          String,
          ({FeedViewPost? post, ThreadViewComment? comment, String label})
        >{
          'a comment whose author has a display name': (
            post: null,
            comment: createComment('at://did:plc:author/comment/1'),
            label: 'Reply to Test User',
          ),
          'a comment whose author has no display name': (
            post: null,
            comment: previewCommentChain(),
            label: 'Reply to @first.commenter.test',
          ),
          'a post': (
            post: previewPost(),
            comment: null,
            label: 'Reply to @preview.author.test',
          ),
        };

    for (final MapEntry(key: row, value: fixture) in rows.entries) {
      final rowHarness = ReplyScreenHarness();
      addTearDown(rowHarness.dispose);
      await rowHarness.pumpBase(tester, cacheManager: FakeImageCacheManager());
      await rowHarness.pushReply(
        tester,
        post: fixture.post,
        comment: fixture.comment,
      );

      final routeName = find.bySemanticsLabel(fixture.label);
      expect(routeName, findsOneWidget, reason: row);
      expect(
        tester.getSemantics(routeName),
        isSemantics(label: fixture.label, namesRoute: true, scopesRoute: true),
        reason: row,
      );
    }
  });

  toolbarTest('B5 an edit keeps its route named by the Edit comment title, '
      'with no Reply label', (tester) async {
    await harness.pumpBase(tester);
    await harness.pushEdit(
      tester,
      comment: CommentView(
        uri: 'at://did:plc:testuser/social.coves.community.comment/e5',
        cid: 'cid-e5',
        record: const CommentRecord(content: 'Stored text'),
        createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
        indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
        author: AuthorView(
          did: 'did:plc:testuser',
          handle: 'testuser.coves.test',
          displayName: 'Test User',
        ),
        post: CommentRef(uri: testPostUri, cid: testPostCid),
        stats: const CommentStats(score: 1, upvotes: 1),
      ),
      onSubmit: (content, facets) async {},
    );

    expect(find.bySemanticsLabel(RegExp('^Reply')), findsNothing);
    final title = find.bySemanticsLabel('Edit comment');
    expect(title, findsOneWidget);
    expect(
      tester.getSemantics(title),
      isSemantics(label: 'Edit comment', namesRoute: true),
    );
  });
}
