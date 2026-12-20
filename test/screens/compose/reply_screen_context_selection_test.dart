import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:coves_flutter/constants/embed_types.dart';
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:coves_flutter/widgets/composer/composer_draft.dart';
import 'package:coves_flutter/widgets/composer/facet_editing_controller.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test_helpers/fake_image_cache_manager.dart';
import '../../widgets/composer/facet_fixture_helpers.dart';
import 'reply_context_text_helpers.dart';
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';
import 'reply_screen_test_harness.dart';

const _postBody = 'Distinctive parent post body for selection';
const _commentBody = 'Distinctive parent comment body for selection';

FeedViewPost _post() => FeedViewPost(
  post: PostView(
    uri: testPostUri,
    cid: testPostCid,
    rkey: '123',
    author: AuthorView(did: 'did:plc:author', handle: 'author.test'),
    community: CommunityRef(did: 'did:plc:community', name: 'test'),
    createdAt: DateTime(2025),
    indexedAt: DateTime(2025),
    record: const PostRecord(content: _postBody),
    stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
  ),
);

ThreadViewComment _comment() => ThreadViewComment(
  comment: CommentView(
    uri: 'at://did:plc:author/comment/1',
    cid: 'cid-comment-1',
    record: const CommentRecord(content: _commentBody),
    createdAt: DateTime(2025),
    indexedAt: DateTime(2025),
    author: AuthorView(did: 'did:plc:author', handle: 'test.user'),
    post: CommentRef(uri: testPostUri, cid: testPostCid),
    stats: const CommentStats(),
  ),
);

void main() {
  _contentOnlySelectionTests();

  testWidgets('long-pressing the reply context preview text offers Copy', (
    tester,
  ) async {
    final cases = <(String, String, ReplyScreen Function(ReplyScreenHarness))>[
      (
        'replying to a post',
        _postBody,
        (harness) => ReplyScreen(
          post: _post(),
          commentsProvider: harness.commentsProvider,
          onSubmit: (content, facets, embed, {required isNsfw}) async {},
        ),
      ),
      (
        'replying to a comment',
        _commentBody,
        (harness) => ReplyScreen(
          comment: _comment(),
          commentsProvider: harness.commentsProvider,
          onSubmit: (content, facets, embed, {required isNsfw}) async {},
        ),
      ),
    ];

    for (final (label, body, buildScreen) in cases) {
      final harness = ReplyScreenHarness();
      await harness.pumpBase(tester);
      unawaited(
        harness.navigatorKey.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => buildScreen(harness)),
        ),
      );
      await tester.pumpAndSettle();

      final bodyText = find.textContaining(body, findRichText: true);
      expect(bodyText, findsOneWidget, reason: '$label: preview shows body');
      expect(
        find.text('Copy'),
        findsNothing,
        reason: '$label: no toolbar before the long-press',
      );

      await tester.longPress(bodyText);
      await tester.pumpAndSettle();

      expect(
        find.text('Copy'),
        findsOneWidget,
        reason:
            '$label: long-pressing the context preview text selects it '
            'and shows a Copy action',
      );

      // Tear down this case's tree before the next case
      await tester.pumpWidget(const SizedBox.shrink());
      harness.dispose();
    }
  });
}

// Content-only copy from the reply context preview: the post title and
// body, or the comment bodies, joined by one newline.

const _removedImage = 'https://cdn.test/removed.jpg';

PostEmbed _blueskyEmbed() => PostEmbed.fromJson({
  r'$type': EmbedTypes.postView,
  'post': {
    'uri': 'at://did:plc:quoted/app.bsky.feed.post/q1',
    'cid': 'bafyquotedcid',
  },
  'resolved': {
    'uri': 'at://did:plc:quoted/app.bsky.feed.post/q1',
    'cid': 'bafyquotedcid',
    'text': 'Quoted bluesky words',
    'createdAt': '2025-01-01T00:00:00Z',
    'author': {'did': 'did:plc:quoted', 'handle': 'quoted.author.test'},
    'replyCount': 0,
    'repostCount': 0,
    'likeCount': 0,
    'hasMedia': false,
    'mediaCount': 0,
    'unavailable': false,
  },
});

PostEmbed _removedImageEmbed() => PostEmbed.fromJson({
  r'$type': 'social.coves.embed.images#view',
  'images': [
    {'thumb': _removedImage, 'fullsize': _removedImage},
  ],
});

/// Fixture D: seven comments, each the only reply of the one before.
ThreadViewComment _deepChain() {
  var thread = ThreadViewComment(
    comment: previewCommentView(
      id: 'depth6',
      body: 'Depth 6 body.',
      handle: 'depth6.commenter.test',
      replyCount: 2,
    ),
    replies: [
      ThreadViewComment(
        comment: previewCommentView(
          id: 'hidden',
          body: 'Hidden deep reply.',
          handle: 'hidden.commenter.test',
        ),
      ),
    ],
  );
  for (var depth = 5; depth >= 0; depth--) {
    thread = ThreadViewComment(
      comment: previewCommentView(
        id: 'depth$depth',
        body: 'Depth $depth body.',
        handle: 'depth$depth.commenter.test',
        replyCount: 1,
      ),
      replies: [thread],
      hasMore: depth == 0,
    );
  }
  return thread;
}

/// The open context menu's item labelled [label], read from the toolbar's
/// items (so an item in the overflow menu is found too).
ContextMenuButtonItem _menuItem(WidgetTester tester, String label) {
  final toolbar = find.byType(AdaptiveTextSelectionToolbar);
  expect(toolbar, findsOneWidget, reason: 'the context menu');
  final context = tester.element(toolbar);
  final items = [
    for (final item
        in tester.widget<AdaptiveTextSelectionToolbar>(toolbar).buttonItems!)
      if (AdaptiveTextSelectionToolbar.getButtonLabel(context, item) == label)
        item,
  ];
  expect(items, hasLength(1), reason: 'context menu item "$label"');
  return items.single;
}

Future<void> _selectAllAndCopy(
  WidgetTester tester,
  String prefix,
  String word,
) async {
  await longPressContextWord(tester, prefix, word);
  await tapContextToolbar(tester, 'Select all');
  await tapContextToolbar(tester, 'Copy');
}

/// Global rects of the Material or Cupertino selection handles currently
/// drawn: non-zero opacity, and following a connected leader.
List<Rect> _visibleHandleRects(WidgetTester tester) {
  const painters = {
    '_TextSelectionHandlePainter',
    '_CupertinoTextSelectionHandlePainter',
  };
  final handles = find.byWidgetPredicate(
    (widget) =>
        widget is CustomPaint &&
        painters.contains(widget.painter.runtimeType.toString()),
  );
  final rects = <Rect>[];
  for (final element in handles.evaluate()) {
    var visible = true;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is FadeTransition && widget.opacity.value == 0) {
        visible = false;
        return false;
      }
      if (widget is CompositedTransformFollower &&
          !widget.showWhenUnlinked &&
          widget.link.leader == null) {
        visible = false;
        return false;
      }
      return true;
    });
    if (!visible) {
      continue;
    }
    final box = element.renderObject! as RenderBox;
    rects.add(
      MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      ),
    );
  }
  return rects;
}

/// Pumps until [finder] finds a widget, at most a second.
Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 20; i++) {
    if (finder.evaluate().isNotEmpty) {
      break;
    }
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<List<Rect>> _pumpUntilHandlesVisible(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    if (_visibleHandleRects(tester).length == 2) {
      break;
    }
    await tester.pump(const Duration(milliseconds: 50));
  }
  final rects = _visibleHandleRects(tester);
  expect(rects, hasLength(2), reason: 'visible selection handles');
  return rects;
}

/// The single author handle in the full post card's header (Split or Read).
Finder _headerAuthorHandle() => find.descendant(
  of: find.byType(PostCard),
  matching: find.text('@$previewPostAuthorHandle'),
);

/// Taps the handle: the context enters Split, which shows the full post
/// card.
Future<void> _enterSplit(WidgetTester tester) async {
  await tester.tap(replyPaneHandle);
  await settleContext(tester);
  expect(paneState(tester), 'Split', reason: 'the handle enters Split');
}

/// Taps Hide keyboard: the screen enters Read, which shows the full post
/// card of a post too short for a handle.
Future<void> _enterRead(WidgetTester tester) async {
  await tester.tap(replyHideKeyboard);
  await settleContext(tester);
  expect(replyDraftStrip, findsOneWidget, reason: 'Hide keyboard: Read');
}

void _expectNoSelectionUi(WidgetTester tester) {
  expect(_visibleHandleRects(tester), isEmpty, reason: 'selection handles');
  expect(find.text('Copy'), findsNothing);
  expect(find.text('Select all'), findsNothing);
}

void _contentOnlySelectionTests() {
  /// Mounts the reply screen over [post] or [comment] on a 400x[height]
  /// phone with a fixed clock, and returns the clipboard capture.
  Future<List<String>> openReply(
    WidgetTester tester, {
    FeedViewPost? post,
    ThreadViewComment? comment,
    FakeImageCacheManager? cacheManager,
    double height = 900,
    ComposerDraft? draft,
  }) async {
    tester.view.physicalSize = Size(400, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    final harness = ReplyScreenHarness();
    addTearDown(harness.dispose);
    harness.commentsProvider.currentTimeNotifier.value = previewCurrentTime;
    await harness.pumpBase(
      tester,
      cacheManager: cacheManager ?? FakeImageCacheManager(),
    );
    final copied = captureClipboard(tester);
    if (draft != null) {
      harness.commentsProvider.saveDraft(
        draft,
        parentUri: comment?.comment.uri,
      );
    }
    unawaited(
      harness.navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => ReplyScreen(
            post: post,
            comment: comment,
            commentsProvider: harness.commentsProvider,
            onSubmit: (content, facets, embed, {required isNsfw}) async {},
          ),
        ),
      ),
    );
    await settleContext(tester);
    // A nested SelectionContainer registers with its SelectionArea in a
    // post-frame flush; pump one more frame before the first gesture.
    await tester.pump();
    return copied;
  }

  void testReply(
    String description,
    Future<void> Function(WidgetTester) body, {
    TargetPlatform platform = TargetPlatform.android,
  }) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    }, variant: TargetPlatformVariant.only(platform));
  }

  final postRows =
      <
        String,
        ({
          FeedViewPost post,
          FakeImageCacheManager? cacheManager,
          Future<void> Function(WidgetTester tester) enter,
          Future<void> Function(WidgetTester tester) prepare,
        })
      >{
        '(a) plain post, in Read': (
          post: previewPost(),
          cacheManager: null,
          enter: _enterRead,
          prepare: (tester) async {},
        ),
        '(b) external link embed, in Split': (
          post: previewPost(embed: previewLinkEmbed()),
          cacheManager: null,
          enter: _enterSplit,
          prepare: (tester) async {
            expect(find.text('example.org'), findsOneWidget);
            expect(
              find.descendant(
                of: find.byType(PostCard),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is CachedNetworkImage &&
                      widget.imageUrl == previewLinkThumb,
                ),
              ),
              findsOneWidget,
              reason: 'the link thumbnail renders',
            );
          },
        ),
        '(c) Bluesky embed, in Split': (
          post: previewPost(embed: _blueskyEmbed()),
          cacheManager: null,
          enter: _enterSplit,
          prepare: (tester) async {
            expect(
              find.textContaining('Quoted bluesky words', findRichText: true),
              findsWidgets,
            );
            expect(
              find.textContaining('quoted.author.test', findRichText: true),
              findsWidgets,
            );
          },
        ),
        '(d) self-labelled sensitive, revealed in Split': (
          post: previewPost(sensitive: true),
          cacheManager: null,
          enter: _enterSplit,
          prepare: (tester) async {
            final banner = find.byKey(const Key('sensitive-content-banner'));
            await tester.ensureVisible(banner);
            await settleContext(tester);
            await tester.tap(banner);
            await settleContext(tester);
            expect(
              find.text(previewPostText, findRichText: true),
              findsWidgets,
            );
          },
        ),
        '(e) image that fails as removed, in Split': (
          post: previewPost(embed: _removedImageEmbed()),
          cacheManager: FakeImageCacheManager(
            errors: {
              _removedImage: const HttpExceptionWithStatus(404, 'not found'),
            },
          ),
          enter: _enterSplit,
          prepare: (tester) async {
            await _pumpUntilFound(tester, find.text('Image removed'));
            expect(find.text('Image removed'), findsOneWidget);
          },
        ),
      };

  for (final MapEntry(key: row, value: fixture) in postRows.entries) {
    testReply('B1 $row: Select all + Copy in the post preview copies only '
        'the title and the body', (tester) async {
      final copied = await openReply(
        tester,
        post: fixture.post,
        cacheManager: fixture.cacheManager,
      );
      await fixture.enter(tester);
      await fixture.prepare(tester);
      // The excluded parts are on screen, so their absence from the
      // clipboard means the region excluded them.
      expect(_headerAuthorHandle(), findsOneWidget);
      expect(find.text('5h'), findsOneWidget);
      expect(find.text('tidepools'), findsOneWidget);

      await _selectAllAndCopy(tester, previewPostText, 'body');

      expect(copied, ['Preview post title\nPreview post body text.']);
    });
  }

  // The parent's replies never render, so Copy can only take the parent's
  // body. Fixture C's deleted-reply variant is dropped: with no replies
  // rendered it is the same case as C.
  final parentRows =
      <
        String,
        ({
          ThreadViewComment thread,
          String handle,
          String body,
          List<String> hidden,
          bool split,
          FakeImageCacheManager? cacheManager,
        })
      >{
        'C, a parent with one reply': (
          thread: previewCommentChain(),
          handle: '@first.commenter.test',
          body: 'First comment body.',
          hidden: ['Nested reply body.'],
          split: false,
          cacheManager: null,
        ),
        'D, a deep chain with more replies': (
          thread: _deepChain(),
          handle: '@depth0.commenter.test',
          body: 'Depth 0 body.',
          hidden: ['Depth 1 body.', 'Depth 6 body.', 'more replies'],
          split: false,
          cacheManager: null,
        ),
        'C with a gallery image that fails as removed, in Split': (
          thread: previewCommentChain(firstEmbed: _removedImageEmbed()),
          handle: '@first.commenter.test',
          body: 'First comment body.',
          hidden: ['Nested reply body.'],
          split: true,
          cacheManager: FakeImageCacheManager(
            errors: {
              _removedImage: const HttpExceptionWithStatus(404, 'not found'),
            },
          ),
        ),
      };

  for (final MapEntry(key: row, value: fixture) in parentRows.entries) {
    testReply('B8 $row: no reply renders in the context pane, and Select all '
        '+ Copy copies only the parent body', (tester) async {
      final copied = await openReply(
        tester,
        comment: fixture.thread,
        cacheManager: fixture.cacheManager,
      );
      for (final text in fixture.hidden) {
        expect(
          find.textContaining(text, findRichText: true),
          findsNothing,
          reason: 'reply content "$text"',
        );
      }
      if (fixture.split) {
        await tester.tap(replyPaneHandle);
        await settleContext(tester);
        expect(paneState(tester), 'Split');
        final removed = find.descendant(
          of: replyContextPane,
          matching: find.text('Image removed'),
        );
        await _pumpUntilFound(tester, removed);
        expect(removed, findsOneWidget, reason: 'the removed image in Split');
      }
      // The author row is on screen, so its absence from the clipboard
      // means the selection excluded it.
      for (final text in [fixture.handle, '· 5h']) {
        expect(
          find.descendant(of: replyParentAuthorRow, matching: find.text(text)),
          findsOneWidget,
          reason: 'author row "$text"',
        );
      }

      await _selectAllAndCopy(tester, fixture.body, 'body');

      expect(copied, [fixture.body]);
    });
  }

  testReply('B10 long-pressing the parent author name starts no selection', (
    tester,
  ) async {
    await openReply(tester, comment: previewCommentChain());
    final name = find.descendant(
      of: replyParentAuthorRow,
      matching: find.text('@first.commenter.test'),
    );
    expect(name, findsOneWidget, reason: 'the author name in the author row');

    await tester.longPress(name);
    await settleContext(tester);

    _expectNoSelectionUi(tester);
  });

  testReply('B4 long-pressing the author handle in the post card header '
      '(Read) starts no selection', (tester) async {
    await openReply(tester, post: previewPost());
    await _enterRead(tester);
    final handle = _headerAuthorHandle();
    expect(handle, findsOneWidget);
    await tester.ensureVisible(handle);
    await settleContext(tester);

    await tester.longPress(handle);
    await settleContext(tester);

    _expectNoSelectionUi(tester);
  });

  testReply('B6 the post card header (Read) keeps the author handle '
      'semantics node with its label and tap action', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await openReply(tester, post: previewPost());
      await _enterRead(tester);

      final handle = _headerAuthorHandle();
      expect(handle, findsOneWidget);
      final node = tester.getSemantics(
        find.descendant(of: handle, matching: find.byType(RichText)),
      );
      final data = node.getSemanticsData();
      expect(data.label, '@preview.author.test');
      expect(data.hasAction(SemanticsAction.tap), isTrue);
    } finally {
      semantics.dispose();
    }
  });

  group('chunk 1: selection keeps editor focus', () {
    /// Opens the reply screen and checks the editor took focus on open.
    Future<List<String>> openFocused(
      WidgetTester tester, {
      FeedViewPost? post,
      ThreadViewComment? comment,
    }) async {
      final copied = await openReply(tester, post: post, comment: comment);
      _expectEditorFocused(tester, 'when the reply screen opens');
      return copied;
    }

    /// Long-presses "body" in the post preview and checks the given state:
    /// "body" selected while the editor stays focused.
    Future<void> selectBodyWord(WidgetTester tester) async {
      await longPressContextWord(tester, previewPostText, 'body');
      expect(contextSelectedText(tester, previewPostText), 'body');
      _expectEditorFocused(tester, 'after long-pressing "body"');
      // A following tap must not read as a double tap.
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
    }

    final parentRows =
        <
          String,
          ({FeedViewPost? post, ThreadViewComment? comment, String prefix})
        >{
          'replying to a post': (
            post: previewPost(),
            comment: null,
            prefix: previewPostText,
          ),
          'replying to a comment': (
            post: null,
            comment: previewCommentChain(),
            prefix: 'First comment body.',
          ),
        };

    for (final MapEntry(key: row, value: fixture) in parentRows.entries) {
      testReply('B1 $row: long-pressing a word in the parent selects it and '
          'the editor keeps focus and the keyboard', (tester) async {
        await openFocused(tester, post: fixture.post, comment: fixture.comment);

        await longPressContextWord(tester, fixture.prefix, 'body');

        expect(contextSelectedText(tester, fixture.prefix), 'body');
        _expectEditorFocused(tester, 'after the long-press');
      });
    }

    testReply('B2 dragging the end handle along the text extends the '
        'selection and the editor keeps focus', (tester) async {
      await openFocused(tester, post: previewPost());
      await selectBodyWord(tester);

      final text = contextWordRect(tester, previewPostText, 'text');
      final handles = await _pumpUntilHandlesVisible(tester);
      // The end handle is the one further right; its anchor is its top-left
      // corner, on the current end selection point.
      final endHandle = handles.reduce((a, b) => a.left >= b.left ? a : b);
      final target = Offset(text.right, text.bottom);
      await tester.dragFrom(endHandle.center, target - endHandle.topLeft);
      await settleContext(tester);

      expect(contextSelectedText(tester, previewPostText), 'body text');
      _expectEditorFocused(tester, 'after dragging the end handle');
    });

    testReply('B3 Copy in the context menu copies the selected word and the '
        'editor keeps focus', (tester) async {
      final copied = await openFocused(tester, post: previewPost());
      await selectBodyWord(tester);

      await tapContextToolbar(tester, 'Copy');

      expect(copied, ['body']);
      _expectEditorFocused(tester, 'after Copy');
    });

    testReply('B3 Select all selects the whole region and the editor keeps '
        'focus', (tester) async {
      final copied = await openFocused(tester, post: previewPost());
      await selectBodyWord(tester);

      await tapContextToolbar(tester, 'Select all');
      _expectEditorFocused(tester, 'right after Select all');
      await tapContextToolbar(tester, 'Copy');

      expect(copied, ['Preview post title\nPreview post body text.']);
      _expectEditorFocused(tester, 'after Select all and Copy');
    });

    testReply('B4 tapping inside the region off the selection collapses it '
        'and the editor keeps focus', (tester) async {
      await openFocused(tester, post: previewPost());
      await selectBodyWord(tester);

      await tester.tapAt(
        contextWordRect(tester, previewPostText, 'Preview').center,
      );
      await settleContext(tester);

      expect(contextSelectedText(tester, previewPostText), '');
      expect(contextSelectedText(tester, previewPostTitle), '');
      _expectNoSelectionUi(tester);
      _expectEditorFocused(tester, 'after tapping off the selection');
    });

    final editorRows =
        <
          String,
          ({
            String? draft,
            Future<void> Function(WidgetTester tester) act,
            String selectedAfter,
          })
        >{
          '(a) tapping in the editor clears the selection': (
            draft: null,
            act: (tester) async {
              await tester.tap(find.byType(EditableText));
              await settleContext(tester);
            },
            selectedAfter: '',
          ),
          '(b) typing one more character clears the selection': (
            draft: 'draft',
            act: (tester) async {
              tester.testTextInput.enterText('draftx');
              await settleContext(tester);
              expect(_editor(tester).controller.text, 'draftx');
            },
            selectedAfter: '',
          ),
          '(c) moving only the caret keeps the selection': (
            draft: 'draft',
            act: (tester) async {
              _editor(tester)
                  .controller
                  .selection = const TextSelection.collapsed(
                offset: 2,
              );
              await settleContext(tester);
            },
            selectedAfter: 'body',
          ),
        };

    for (final MapEntry(key: row, value: fixture) in editorRows.entries) {
      testReply('B5 $row', (tester) async {
        await openFocused(tester, post: previewPost());
        if (fixture.draft case final String draft) {
          tester.testTextInput.enterText(draft);
          await settleContext(tester);
          expect(_editor(tester).controller.text, draft);
        }
        await selectBodyWord(tester);

        await fixture.act(tester);

        expect(
          contextSelectedText(tester, previewPostText),
          fixture.selectedAfter,
        );
        _expectEditorFocused(tester, 'after $row');
      });
    }

    final outsideRows = <String, Offset Function(WidgetTester tester)>{
      '(a) the header': (tester) => tester.getCenter(find.byType(AppBar)),
      '(b) the bottom bar blank area': (tester) {
        // The reply bar's divider between Add image and the formatting row.
        final divider = find.byKey(const ValueKey('replyBarImageDivider'));
        expect(divider, findsOneWidget, reason: 'the reply bar divider');
        return tester.getCenter(divider);
      },
    };

    for (final MapEntry(key: row, value: point) in outsideRows.entries) {
      testReply('B6 tapping $row clears the selection and the editor keeps '
          'focus', (tester) async {
        await openFocused(tester, post: previewPost());
        await selectBodyWord(tester);

        await tester.tapAt(point(tester));
        await settleContext(tester);

        expect(contextSelectedText(tester, previewPostText), '');
        _expectEditorFocused(tester, 'after tapping $row');
      });
    }
  });

  group('chunk 2: Quote in reply', () {
    final quoteRows =
        <
          String,
          ({
            FeedViewPost? post,
            ThreadViewComment? comment,
            String prefix,
            String word,
            String expectedText,
            List<BlockRange> expectedBlocks,
            int expectedCaret,
          })
        >{
          'a comment parent word': (
            post: null,
            comment: previewCommentChain(),
            prefix: 'First comment body.',
            word: 'comment',
            expectedText: 'hello\ncomment\n\nworld',
            expectedBlocks: const [BlockRange(BlockFormat.blockquote, 6, 13)],
            expectedCaret: 14,
          ),
          'a post title word': (
            post: previewPost(),
            comment: null,
            prefix: previewPostTitle,
            word: 'title',
            expectedText: 'hello\ntitle\n\nworld',
            expectedBlocks: const [BlockRange(BlockFormat.blockquote, 6, 11)],
            expectedCaret: 12,
          ),
        };

    for (final MapEntry(key: row, value: fixture) in quoteRows.entries) {
      testReply('B11 $row: Quote in reply from the context menu quotes it at '
          'the editor caret, clears the selection, keeps focus and does not '
          'scroll', (tester) async {
        await openReply(tester, post: fixture.post, comment: fixture.comment);
        _expectEditorFocused(tester, 'when the reply screen opens');
        final controller = fieldController(tester);
        edit(controller, 'helloworld', 5);
        await settleContext(tester);

        await longPressContextWord(tester, fixture.prefix, fixture.word);
        expect(contextSelectedText(tester, fixture.prefix), fixture.word);
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
        expect(find.text('Copy'), findsOneWidget, reason: 'toolbar "Copy"');
        expect(
          find.text('Select all'),
          findsOneWidget,
          reason: 'toolbar "Select all"',
        );
        final offsetBefore = contextScrollPosition(tester).pixels;

        await tapContextToolbar(tester, 'Quote in reply');

        expect(controller.text, fixture.expectedText);
        expect(controller.blockRanges, fixture.expectedBlocks);
        expect(
          controller.selection,
          TextSelection.collapsed(offset: fixture.expectedCaret),
        );
        _expectNoSelectionUi(tester);
        _expectEditorFocused(tester, 'after Quote in reply');
        expect(
          contextScrollPosition(tester).pixels,
          offsetBefore,
          reason: 'the context does not scroll on the quote',
        );
      });
    }

    testReply('B18 in Split with the context scrolled, Quote in reply from '
        'the Read state after Hide keyboard refocuses the editor in Split and '
        'the reopening keyboard does not scroll the context', (tester) async {
      await openReply(tester, comment: previewLongComment());
      final controller = fieldController(tester);
      edit(controller, 'helloworld', 5);
      await settleContext(tester);
      expect(paneState(tester), 'Peek');
      await tester.tap(replyPaneHandle);
      await settleContext(tester);
      expect(paneState(tester), 'Split');

      // Scroll "20" (in "Long sentence 20") to the middle of the pane.
      final pane = rectOf(tester, replyContextPane, 'the context pane');
      final twenty = contextWordRect(tester, 'Long sentence 1 ', '20');
      final position = contextScrollPosition(tester);
      position.jumpTo(position.pixels + twenty.center.dy - pane.center.dy);
      await settleContext(tester);

      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.label == 'Hide keyboard',
        ),
      );
      await settleContext(tester);
      expect(
        tester
            .widget<EditableText>(
              find.byType(EditableText, skipOffstage: false),
            )
            .focusNode
            .hasFocus,
        isFalse,
        reason: 'Hide keyboard unfocuses the editor',
      );
      expect(replyDraftStrip, findsOneWidget, reason: 'Hide keyboard: Read');
      final midOffset = contextScrollPosition(tester);
      expect(midOffset.pixels, greaterThan(0), reason: 'scrolled down');
      expect(
        midOffset.pixels,
        lessThan(midOffset.maxScrollExtent),
        reason: 'the context could scroll further down',
      );

      await tester.longPressAt(
        contextWordRect(tester, 'Long sentence 1 ', '20').center,
      );
      await settleContext(tester);
      expect(contextSelectedText(tester, 'Long sentence 1 '), '20');
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      final offsetBefore = contextScrollPosition(tester).pixels;

      await tapContextToolbar(tester, 'Quote in reply');

      _expectEditorFocused(tester, 'after Quote in reply');
      expect(controller.text, 'hello\n20\n\nworld');
      expect(replyDraftStrip, findsNothing, reason: 'Quote in reply: no Read');
      expect(paneState(tester), 'Split', reason: 'Read returns to Split');
      // The keyboard comes back up for the refocused editor.
      for (final inset in [100.0, 200.0, 300.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump();
        expect(
          contextScrollPosition(tester).pixels,
          offsetBefore,
          reason: 'the context does not scroll at inset $inset',
        );
      }
      await settleContext(tester);
      expect(
        contextScrollPosition(tester).pixels,
        offsetBefore,
        reason: 'the context does not scroll once the keyboard is up',
      );
      expect(controller.text, 'hello\n20\n\nworld');
    });

    final spoilerRows = <String, ({bool reveal, String copied})>{
      'concealed': (
        reveal: false,
        copied: 'Nobody guessed\nxxxxxxx\nwas the sled',
      ),
      'revealed': (
        reveal: true,
        copied: 'Nobody guessed\nRosebud\nwas the sled',
      ),
    };

    /// Taps the concealed spoiler in [previewSpoilerComment] to reveal it.
    Future<void> revealSpoiler(WidgetTester tester) async {
      await tester.ensureVisible(contextParagraphFinder('Nobody guessed'));
      await settleContext(tester);
      await tester.tapAt(
        contextWordRect(tester, 'Nobody guessed', 'xxxxxxx').center,
      );
      await settleContext(tester);
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      expect(
        contextParagraph(
          tester,
          'Nobody guessed',
        ).text.toPlainText(includeSemanticsLabels: false),
        previewSpoilerCommentBody,
        reason: 'the spoiler is revealed',
      );
    }

    for (final MapEntry(key: row, value: fixture) in spoilerRows.entries) {
      testReply('B12 spoiler $row: Select all + Quote in reply quotes the '
          'words around the spoiler without it (Copy guard: Copy keeps the '
          'shown text)', (tester) async {
        final copied = await openReply(
          tester,
          comment: previewSpoilerComment(),
        );
        final controller = fieldController(tester);
        if (fixture.reveal) {
          await revealSpoiler(tester);
        }

        // Guard: Copy follows the app-wide rule, the text as shown.
        await _selectAllAndCopy(tester, 'Nobody guessed', 'Nobody');
        expect(copied, [fixture.copied]);

        await longPressContextWord(tester, 'Nobody guessed', 'Nobody');
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
        await tapContextToolbar(tester, 'Select all');
        await tapContextToolbar(tester, 'Quote in reply');

        expect(controller.text, 'Nobody guessed\nwas the sled\n');
        expect(controller.blockRanges, const [
          BlockRange(BlockFormat.blockquote, 0, 27),
        ]);
        expect(controller.selection, const TextSelection.collapsed(offset: 28));
        expect(controller.text, isNot(contains('Rosebud')));
        expect(controller.text, isNot(contains('x')));
      });

      testReply('B12 spoiler $row: Quote in reply on a selection of only the '
          'spoiler changes nothing in the editor', (tester) async {
        await openReply(tester, comment: previewSpoilerComment());
        final controller = fieldController(tester);
        edit(controller, 'helloworld', 5);
        await settleContext(tester);
        if (fixture.reveal) {
          await revealSpoiler(tester);
        }
        final word = fixture.reveal ? 'Rosebud' : 'xxxxxxx';

        await longPressContextWord(tester, 'Nobody guessed', word);
        expect(contextSelectedText(tester, 'Nobody guessed'), word);
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
        expect(
          _menuItem(tester, 'Quote in reply').onPressed,
          isNull,
          reason: 'nothing quotable is selected',
        );
        await tapContextToolbar(tester, 'Quote in reply');

        expect(controller.text, 'helloworld');
        expect(controller.blockRanges, isEmpty);
        expect(controller.inlineRanges, isEmpty);
        expect(controller.featureRanges, isEmpty);
        expect(controller.selection, const TextSelection.collapsed(offset: 5));
      });
    }

    // 200 one-letter words, each bold: 'a a a ... a' (399 characters).
    final boldFiller = List.filled(200, 'a').join(' ');
    final boldFillerRanges = [
      for (var i = 0; i < 200; i++)
        InlineRange(InlineFormat.bold, 2 * i, 2 * i + 1),
    ];

    testReply('B14 with no formatting budget left, Quote in reply on an empty '
        'plain line is shown disabled and tapping it changes nothing', (
      tester,
    ) async {
      final comment = previewCommentChain();
      await openReply(
        tester,
        comment: comment,
        draft: ComposerDraft(
          text: '$boldFiller\n',
          inlineRanges: boldFillerRanges,
        ),
      );
      final controller = fieldController(tester);
      caretAt(controller, 400);
      await settleContext(tester);
      expect(controller.formattingBudget.remaining, 0);

      await longPressContextWord(tester, 'First comment body.', 'comment');
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

      expect(_menuItem(tester, 'Quote in reply').onPressed, isNull);
      await tapContextToolbar(tester, 'Quote in reply');

      expect(controller.text, '$boldFiller\n');
      expect(controller.inlineRanges, boldFillerRanges);
      expect(controller.blockRanges, isEmpty);
      expect(controller.selection, const TextSelection.collapsed(offset: 400));
    });

    testReply('B14 a budget used up while the menu is open: tapping Quote in '
        'reply changes nothing and keeps the context selection', (
      tester,
    ) async {
      // 199 bold words over 200 words: one facet left.
      await openReply(
        tester,
        comment: previewCommentChain(),
        draft: ComposerDraft(
          text: '$boldFiller\n',
          inlineRanges: boldFillerRanges.sublist(0, 199),
        ),
      );
      final controller = fieldController(tester);
      caretAt(controller, 400);
      await settleContext(tester);
      expect(controller.formattingBudget.remaining, 1);

      await longPressContextWord(tester, 'First comment body.', 'comment');
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      expect(_menuItem(tester, 'Quote in reply').onPressed, isNotNull);

      // The last word turns bold while the menu stays open: no facet left.
      select(controller, 398, 399);
      controller.toggleInline(InlineFormat.bold);
      caretAt(controller, 400);
      await tester.pump();
      expect(controller.formattingBudget.remaining, 0);

      await tapContextToolbar(tester, 'Quote in reply');

      expect(controller.text, '$boldFiller\n');
      expect(controller.inlineRanges, boldFillerRanges);
      expect(controller.blockRanges, isEmpty);
      expect(controller.selection, const TextSelection.collapsed(offset: 400));
      expect(
        contextSelectedText(tester, 'First comment body.'),
        'comment',
        reason: 'the context selection stays when nothing was quoted',
      );
    });

    testReply('B14 with no formatting budget left, Quote in reply with the '
        'caret in an editor quote is enabled and quotes into it', (
      tester,
    ) async {
      // 199 bold words and one quote: 200 facets.
      final filler = List.filled(199, 'a').join(' ');
      final fillerRanges = boldFillerRanges.sublist(0, 199);
      await openReply(
        tester,
        comment: previewCommentChain(),
        draft: ComposerDraft(
          text: '$filler\nquoted',
          inlineRanges: fillerRanges,
          blockRanges: const [BlockRange(BlockFormat.blockquote, 398, 404)],
        ),
      );
      final controller = fieldController(tester);
      caretAt(controller, 390);
      await settleContext(tester);
      expect(controller.formattingBudget.remaining, 0);

      await longPressContextWord(tester, 'First comment body.', 'comment');
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      expect(_menuItem(tester, 'Quote in reply').onPressed, isNull);

      caretAt(controller, 400);
      await tester.pump();
      expect(_menuItem(tester, 'Quote in reply').onPressed, isNotNull);
      await tapContextToolbar(tester, 'Quote in reply');

      expect(controller.text, '$filler\nquoted\ncomment\n');
      expect(controller.inlineRanges, fillerRanges);
      expect(controller.blockRanges, const [
        BlockRange(BlockFormat.blockquote, 398, 412),
      ]);
      expect(controller.selection, const TextSelection.collapsed(offset: 413));
    });
  });

  group('chunk 5: context selection across the panes', () {
    final clearRows =
        <
          String,
          ({
            String start,
            Future<void> Function(WidgetTester tester) act,
            String end,
          })
        >{
          '(a) dragging the handle from Peek to Split': (
            start: 'Peek',
            act: (tester) => tester.timedDrag(
              replyPaneHandle,
              const Offset(0, 300),
              const Duration(seconds: 2),
            ),
            end: 'Split',
          ),
          '(b) tapping the handle in Split': (
            start: 'Split',
            act: (tester) => tester.tap(replyPaneHandle),
            end: 'Peek',
          ),
          '(c) tapping the handle in Peek': (
            start: 'Peek',
            act: (tester) => tester.tap(replyPaneHandle),
            end: 'Split',
          ),
          '(d) tapping the parent author row': (
            start: 'Peek',
            act: (tester) => tester.tap(replyParentAuthorRow),
            end: 'Peek',
          ),
        };

    for (final MapEntry(key: row, value: fixture) in clearRows.entries) {
      testReply('B10 $row clears the context selection and the editor keeps '
          'focus', (tester) async {
        await openReply(tester, comment: previewLongComment());
        expect(paneState(tester), 'Peek', reason: 'opens in Peek');
        if (fixture.start == 'Split') {
          await tester.tap(replyPaneHandle);
          await settleContext(tester);
          expect(paneState(tester), 'Split', reason: 'setup');
        }
        await longPressContextWord(tester, 'Long sentence 1 ', 'sentence');
        expect(contextSelectedText(tester, 'Long sentence 1 '), 'sentence');
        expect(find.text('Copy'), findsOneWidget, reason: 'toolbar "Copy"');
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

        await fixture.act(tester);
        await settleContext(tester);

        expect(paneState(tester), fixture.end, reason: row);
        expect(contextSelectedText(tester, 'Long sentence 1 '), '');
        _expectNoSelectionUi(tester);
        _expectEditorFocused(tester, 'after $row');
      });
    }

    testReply('B17 Select all with the parent start scrolled above the pane '
        'keeps the selection and shows no handle outside the pane', (
      tester,
    ) async {
      await openReply(tester, comment: previewLongComment());
      expect(paneState(tester), 'Peek');
      await tester.tap(replyPaneHandle);
      await settleContext(tester);
      expect(paneState(tester), 'Split');
      final position = contextScrollPosition(tester);
      position.jumpTo(position.maxScrollExtent / 2);
      await settleContext(tester);
      final pane = rectOf(tester, replyContextPane, 'the context pane');

      await tester.longPressAt(pane.center);
      await settleContext(tester);
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      await tapContextToolbar(tester, 'Select all');

      expect(
        contextSelectedText(tester, 'Long sentence 1 '),
        previewLongText,
        reason: 'the whole parent stays selected',
      );
      expect(_menuItem(tester, 'Copy').onPressed, isNotNull);
      expect(
        contextWordRect(tester, 'Long sentence 1 ', 'Long').top,
        lessThan(pane.top),
        reason: 'the selection starts above the pane',
      );
      for (final handle in _visibleHandleRects(tester)) {
        expect(
          handle.left >= pane.left &&
              handle.right <= pane.right &&
              handle.top >= pane.top &&
              handle.bottom <= pane.bottom,
          isTrue,
          reason: 'selection handle $handle inside the pane $pane',
        );
      }
    });

    testReply('B17 scrolling a word selected near the pane top out of the '
        'pane keeps the selection and shows no handle outside the pane', (
      tester,
    ) async {
      await openReply(tester, comment: previewLongComment());
      await tester.tap(replyPaneHandle);
      await settleContext(tester);
      expect(paneState(tester), 'Split');
      final pane = rectOf(tester, replyContextPane, 'the context pane');
      await longPressContextWord(tester, 'Long sentence 1 ', 'sentence');
      expect(contextSelectedText(tester, 'Long sentence 1 '), 'sentence');
      await _pumpUntilHandlesVisible(tester);

      contextScrollPosition(tester).jumpTo(200);
      await tester.pump();

      expect(
        contextWordRect(tester, 'Long sentence 1 ', 'sentence').bottom,
        lessThan(pane.top),
        reason: 'setup: the word is scrolled above the pane',
      );
      void expectNoHandleOutsidePane(String when) {
        expect(contextSelectedText(tester, 'Long sentence 1 '), 'sentence');
        for (final handle in _visibleHandleRects(tester)) {
          expect(
            handle.top >= pane.top && handle.bottom <= pane.bottom,
            isTrue,
            reason: '$when: selection handle $handle inside the pane $pane',
          );
        }
      }

      // The first frame after the scroll already hides them
      expectNoHandleOutsidePane('the frame after the scroll');
      await settleContext(tester);
      expectNoHandleOutsidePane('settled');
    });

    final edgeRows =
        <
          String,
          ({
            TargetPlatform platform,
            double Function(Rect viewport, double lineHeight) lineTop,
          })
        >{
          // The Cupertino start handle paints its knob above the line.
          '(iOS) on the first visible line, half under the pane top': (
            platform: TargetPlatform.iOS,
            lineTop: (viewport, lineHeight) => viewport.top - lineHeight / 2,
          ),
          // Material handles hang below the line.
          '(Android) on the last visible line': (
            platform: TargetPlatform.android,
            lineTop: (viewport, lineHeight) => viewport.bottom - lineHeight - 4,
          ),
        };

    for (final MapEntry(key: row, value: fixture) in edgeRows.entries) {
      testReply('B17 a word selected $row shows no handle outside the pane', (
        tester,
      ) async {
        await openReply(tester, comment: previewLongComment());
        await tester.tap(replyPaneHandle);
        await settleContext(tester);
        expect(paneState(tester), 'Split');
        final pane = rectOf(tester, replyContextPane, 'the context pane');
        final viewport = tester.getRect(
          find
              .descendant(
                of: replyContextPane,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final word = contextWordRect(tester, 'Long sentence 1 ', 'sentence 20');
        final position = contextScrollPosition(tester);
        position.jumpTo(
          position.pixels + word.top - fixture.lineTop(viewport, word.height),
        );
        await settleContext(tester);
        final shifted = contextWordRect(
          tester,
          'Long sentence 1 ',
          'sentence 20',
        );
        expect(
          shifted.top,
          moreOrLessEquals(fixture.lineTop(viewport, word.height)),
          reason: 'setup: the line sits at the pane edge',
        );

        await tester.longPressAt(Offset(shifted.left + 8, shifted.bottom - 2));
        await settleContext(tester);

        expect(
          contextSelectedText(tester, 'Long sentence 1 '),
          'sentence',
          reason: 'the pressed word is selected',
        );
        for (final handle in _visibleHandleRects(tester)) {
          expect(
            handle.top >= pane.top && handle.bottom <= pane.bottom,
            isTrue,
            reason: 'selection handle $handle inside the pane $pane',
          );
        }
      }, platform: fixture.platform);
    }

    testReply('B17 the keyboard opening over a selected word hides its '
        'handles without a scroll, shrinking it shows them again, and '
        'closing it enters Read and clears the selection', (tester) async {
      await openReply(tester, comment: previewLongComment());
      await tester.tap(replyPaneHandle);
      await settleContext(tester);
      expect(paneState(tester), 'Split');
      final word = contextWordRect(tester, 'Long sentence 1 ', 'sentence 20');
      final position = contextScrollPosition(tester);
      // The word's line 350 below the pane top: inside the 450.6 Split pane
      // with the keyboard closed, below the 270.6 one with it open;
      // at inset 50 the pane is 420.6, past the word again.
      position.jumpTo(position.pixels + word.top - (52 + 350));
      await settleContext(tester);
      final pixels = position.pixels;
      final shifted = contextWordRect(
        tester,
        'Long sentence 1 ',
        'sentence 20',
      );
      expect(shifted.top, moreOrLessEquals(402), reason: 'setup');
      await tester.longPressAt(Offset(shifted.left + 8, shifted.center.dy));
      await settleContext(tester);
      expect(contextSelectedText(tester, 'Long sentence 1 '), 'sentence');
      await _pumpUntilHandlesVisible(tester);

      await stepKeyboardInset(tester, 300);
      await settleContext(tester);

      expect(position.pixels, pixels, reason: 'the pane did not scroll');
      expect(
        rectOf(tester, replyContextPane, 'the context pane').bottom,
        lessThan(402),
        reason: 'setup: the word is below the shrunk pane',
      );
      expect(contextSelectedText(tester, 'Long sentence 1 '), 'sentence');
      expect(
        _visibleHandleRects(tester),
        isEmpty,
        reason: 'handles of a word below the shrunk pane',
      );

      // 50 keeps the keyboard up while the pane grows past the word again
      await stepKeyboardInset(tester, 50);
      await settleContext(tester);

      expect(position.pixels, pixels, reason: 'the pane did not scroll');
      expect(replyDraftStrip, findsNothing, reason: 'keyboard still up');
      expect(contextSelectedText(tester, 'Long sentence 1 '), 'sentence');
      await _pumpUntilHandlesVisible(tester);

      await stepKeyboardInset(tester, 0);
      await settleContext(tester);

      expect(replyDraftStrip, findsOneWidget, reason: 'keyboard closed: Read');
      expect(contextSelectedText(tester, 'Long sentence 1 '), '');
      _expectNoSelectionUi(tester);
    });
  });
}

/// The reply editor's [EditableText].
EditableText _editor(WidgetTester tester) {
  final editor = find.byType(EditableText);
  expect(editor, findsOneWidget, reason: 'the reply editor');
  return tester.widget<EditableText>(editor);
}

/// The editor holds primary focus and the keyboard is shown.
void _expectEditorFocused(WidgetTester tester, String when) {
  final focusNode = _editor(tester).focusNode;
  expect(focusNode.hasFocus, isTrue, reason: 'editor focused $when');
  expect(
    FocusManager.instance.primaryFocus,
    same(focusNode),
    reason: 'editor is the primary focus $when',
  );
  expect(
    tester.testTextInput.isVisible,
    isTrue,
    reason: 'keyboard shown $when',
  );
}
