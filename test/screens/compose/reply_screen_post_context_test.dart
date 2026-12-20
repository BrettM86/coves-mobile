// The post being replied to in the reply screen's context pane: in Peek an
// author row, the title and the body clamped to 4 lines (or a media label),
// with no PostCard; in Split and Read the full PostCard. The post's reveal
// is owned by the screen, so it holds across Peek, Split and Read.
//
// Geometry: 400x900 at devicePixelRatio 1.0 (pumpReplyPanes' default).
import 'package:cached_network_image/cached_network_image.dart';
import 'package:coves_flutter/models/facet.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/screens/compose/reply/peek_parts.dart';
import 'package:coves_flutter/widgets/bluesky_post_card.dart';
import 'package:coves_flutter/widgets/composer/facet_editing_controller.dart';
import 'package:coves_flutter/widgets/external_link_bar.dart';
import 'package:coves_flutter/widgets/media/native_image_embed.dart';
import 'package:coves_flutter/widgets/media/native_video_embed.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:coves_flutter/widgets/post_card_actions.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../test_helpers/bluesky_title_fixtures.dart';
import '../../test_helpers/mock_url_launcher_platform.dart';
import 'reply_context_text_helpers.dart';
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';
import 'reply_screen_test_harness.dart';

const _showFullPost = CustomSemanticsAction(label: 'Show full post');

/// [finder]'s matches inside the context pane.
Finder _inPane(Finder finder) =>
    find.descendant(of: replyContextPane, matching: finder);

/// Peek shows the post's own Peek: no PostCard, and the author row.
void _expectPostPeek(String what) {
  expect(
    _inPane(find.byType(PostCard)),
    findsNothing,
    reason:
        '$what: Peek '
        'has no PostCard',
  );
  expect(
    _inPane(replyParentAuthorRow),
    findsOneWidget,
    reason: '$what: the Peek author row',
  );
}

/// Any text inside the context pane that contains [text].
Finder _paneTextContaining(String text) =>
    _inPane(find.textContaining(text, findRichText: true));

PostEmbed _imagesEmbed(int count) => PostEmbed.fromJson({
  r'$type': 'social.coves.embed.images#view',
  'images': [
    for (var i = 0; i < count; i++)
      {
        'thumb': 'https://cdn.test/image-$i.jpg',
        'fullsize': 'https://cdn.test/image-$i-full.jpg',
      },
  ],
});

PostEmbed _videoEmbed() => PostEmbed.fromJson({
  r'$type': 'social.coves.embed.video#view',
  'video': 'https://cdn.test/clip.mp4',
  'thumbnail': 'https://cdn.test/clip-thumb.jpg',
});

/// A CachedNetworkImage loading one of the fixtures' media URLs.
final _fixtureMediaImage = find.byWidgetPredicate(
  (widget) =>
      widget is CachedNetworkImage &&
      widget.imageUrl.startsWith('https://cdn.test/'),
);

const _quotedText = 'Quoted bluesky words';

/// The paragraph the one Text [text] matches renders.
RenderParagraph _paragraphOf(WidgetTester tester, Finder text) =>
    tester.renderObject<RenderParagraph>(
      find.descendant(of: text, matching: find.byType(RichText)),
    );

/// The spoiler of [previewTappablePost] shows revealed in the pane.
void _expectSpoilerRevealed(String state) {
  expect(
    _paneTextContaining('Rosebud'),
    findsOneWidget,
    reason: '$state: the spoiler is revealed',
  );
  expect(
    _paneTextContaining('xxxxxxx'),
    findsNothing,
    reason: '$state: no concealed spoiler',
  );
}

void main() {
  for (final state in ['Peek', 'Split', 'Read']) {
    testWidgets('$state matches DetailedPostView title and body typography', (
      tester,
    ) async {
      await pumpReplyPanes(
        tester,
        post: previewPost(text: previewLongText),
        inset: 300,
      );
      if (state == 'Split') {
        await tester.tap(replyPaneHandle);
        await tester.pumpAndSettle();
      }
      if (state == 'Read') {
        await hideReplyKeyboard(tester);
        expect(replyDraftStrip, findsOneWidget);
      } else {
        expect(paneState(tester), state);
      }

      TextStyle styleOf(String prefix) => contextParagraph(
        tester,
        prefix,
        within: replyContextPane,
      ).text.style!;
      final title = styleOf(previewPostTitle);
      final body = styleOf('Long sentence 1 ');
      expect(
        (
          title: (title.fontSize, title.fontWeight, title.height),
          body: (body.fontSize, body.height),
        ),
        (title: (15.0, FontWeight.w600, 1.35), body: (13.5, 1.5)),
      );
    });
  }

  testWidgets(
    'Peek shows the post as an author row, the title and the body clamped '
    'to 4 lines with the fade and Show full post; a tap on the body enters '
    'Split, which shows the full PostCard down to the last sentence',
    (tester) async {
      await pumpReplyPanes(tester, post: previewPost(text: previewLongText));

      expect(paneState(tester), 'Peek', reason: 'opens in Peek');
      _expectPostPeek('Peek');
      expect(
        find.descendant(
          of: replyParentAuthorRow,
          matching: find.text('@preview.author.test'),
        ),
        findsOneWidget,
        reason: 'the author handle, no display name',
      );
      expect(
        find.descendant(of: replyParentAuthorRow, matching: find.text('· 5h')),
        findsOneWidget,
        reason: 'the time',
      );
      expect(
        _inPane(find.text('Preview post title')),
        findsOneWidget,
        reason: 'the title',
      );
      final body = contextParagraph(
        tester,
        'Long sentence 1 ',
        within: replyContextPane,
      );
      expect(body.didExceedMaxLines, isTrue, reason: 'the body is clamped');
      // Each line lays out at 20 px in the FlutterTest font.
      expect(body.size.height, closeTo(80.0, 0.5), reason: '4 lines tall');
      expect(replyContextFade, findsOneWidget, reason: 'the fade');
      expect(replyPaneHandle, findsOneWidget, reason: 'the handle');
      expect(
        semanticsWithCustomAction(_showFullPost),
        findsOne,
        reason: 'Show full post',
      );

      await tester.tapAt(
        contextWordRect(tester, 'Long sentence 1 ', 'sentence 2 ').center,
      );
      await tester.pumpAndSettle();

      expect(paneState(tester), 'Split', reason: 'the tap enters Split');
      expect(_inPane(find.byType(PostCard)), findsOneWidget, reason: 'card');
      expect(
        _inPane(find.byType(PostCardActions)),
        findsNothing,
        reason: 'no actions',
      );
      expect(
        contextParagraph(
          tester,
          'Long sentence 1 ',
          within: replyContextPane,
        ).didExceedMaxLines,
        isFalse,
        reason: 'Split shows the whole body',
      );
      final position = contextScrollPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      final pane = rectOf(tester, replyContextPane, 'the context pane');
      final last = contextWordRect(
        tester,
        'Long sentence 1 ',
        'Long sentence 40 keeps the parent going.',
      );
      expect(
        last.top >= pane.top - 0.5 && last.bottom <= pane.bottom + 0.5,
        isTrue,
        reason: 'the last sentence $last lies inside the pane $pane',
      );
    },
  );

  testWidgets('Peek hides a title that repeats the shown Bluesky post, and '
      'keeps it while the post is concealed', (tester) async {
    final cases = <(String, FeedViewPost, bool)>[
      (
        '(a) title repeats the Bluesky post',
        previewPost(
          title: _quotedText,
          embed: blueskyQuoteEmbed(text: _quotedText),
        ),
        false,
      ),
      (
        '(b) a title of its own',
        previewPost(
          title: 'Worth reading before the vote',
          embed: blueskyQuoteEmbed(text: _quotedText),
        ),
        true,
      ),
      (
        '(c) title repeats the Bluesky post, concealed',
        previewPost(
          title: _quotedText,
          embed: blueskyQuoteEmbed(text: _quotedText),
          sensitive: true,
        ),
        true,
      ),
    ];
    for (final (label, post, titleShown) in cases) {
      await pumpReplyPanes(tester, post: post);
      expect(paneState(tester), 'Peek', reason: '$label: Peek');
      _expectPostPeek(label);
      expect(
        _inPane(find.text(post.post.title!)),
        titleShown ? findsOneWidget : findsNothing,
        reason: '$label: the title',
      );
    }
  });

  testWidgets('a post with no title and no text shows one media label in '
      'Peek, with the handle and no media', (tester) async {
    const labels = ['Image', '3 images', 'Video', 'Link', 'Bluesky post'];
    final cases = <(String, PostEmbed, List<Finder>)>[
      (
        'Image',
        _imagesEmbed(1),
        [
          find.byType(NativeImageThumb),
          find.byType(NativeImageGallery),
          _fixtureMediaImage,
        ],
      ),
      (
        '3 images',
        _imagesEmbed(3),
        [
          find.byType(NativeImageThumb),
          find.byType(NativeImageGallery),
          _fixtureMediaImage,
        ],
      ),
      ('Video', _videoEmbed(), [find.byType(NativeVideoEmbed)]),
      (
        'Link',
        previewLinkEmbed(),
        [
          find.byType(ExternalLinkBar),
          find.text('example.org'),
          _fixtureMediaImage,
        ],
      ),
      (
        'Bluesky post',
        blueskyQuoteEmbed(text: _quotedText),
        [
          find.byType(BlueskyPostCard),
          find.textContaining(_quotedText, findRichText: true),
        ],
      ),
    ];
    for (final (label, embed, media) in cases) {
      // Media that loads forever would keep pumpAndSettle waiting
      await pumpReplyPanes(
        tester,
        post: previewPost(title: null, text: '', embed: embed),
        settle: false,
      );
      await settleContext(tester);

      for (final shown in labels) {
        expect(
          _inPane(find.text(shown)),
          shown == label ? findsOneWidget : findsNothing,
          reason: '$label: label "$shown"',
        );
      }
      expect(replyPaneHandle, findsOneWidget, reason: '$label: the handle');
      for (final widget in media) {
        expect(_inPane(widget), findsNothing, reason: '$label: $widget');
      }
    }
  });

  testWidgets('a post whose body is only placed images shows no Peek body: '
      'the media label without a title, the title alone with one', (
    tester,
  ) async {
    const text = '[image 1]\n\n[image 2]';
    RichTextFacet place(String span, int index) {
      final start = text.indexOf(span);
      return RichTextFacet(
        index: ByteSlice(byteStart: start, byteEnd: start + span.length),
        features: [ImageFacetFeature(index: index)],
      );
    }

    final facets = [place('[image 1]', 0), place('[image 2]', 1)];
    for (final title in [null, 'Placed images title']) {
      final what = title == null ? 'no title' : 'with a title';
      // Media that loads forever would keep pumpAndSettle waiting
      await pumpReplyPanes(
        tester,
        post: previewPost(
          title: title,
          text: text,
          facets: facets,
          embed: _imagesEmbed(2),
        ),
        settle: false,
      );
      await settleContext(tester);

      _expectPostPeek(what);
      expect(
        _inPane(find.byType(PeekText)),
        findsNothing,
        reason: '$what: no empty Peek body',
      );
      expect(
        _inPane(find.text('2 images')),
        title == null ? findsOneWidget : findsNothing,
        reason: '$what: the media label only without a title',
      );
      if (title != null) {
        expect(
          _inPane(find.text(title)),
          findsOneWidget,
          reason: '$what: the title',
        );
      }
    }
  });

  testWidgets('a short text-only post fits in Peek: 4-line body limit, no '
      'fade, no handle, no Show full post', (tester) async {
    await pumpReplyPanes(tester, post: previewPost());

    expect(paneState(tester), isNot('Split'), reason: 'not Split');
    _expectPostPeek('short post');
    final body = contextParagraph(
      tester,
      previewPostText,
      within: replyContextPane,
    );
    expect(body.maxLines, 4, reason: 'the Peek body limit');
    expect(body.didExceedMaxLines, isFalse, reason: 'the body fits');
    expect(replyContextFade, findsNothing, reason: 'no fade');
    expect(replyPaneHandle, findsNothing, reason: 'no handle');
    expect(
      semanticsWithCustomAction(_showFullPost),
      findsNothing,
      reason: 'no Show full post',
    );
  });

  testWidgets(
    'a concealed post shows its title and the Show banner in Peek and none '
    'of its body, not even to Copy or Quote in reply; Show in Split reveals '
    'it in Peek, Read and Split alike',
    (tester) async {
      await pumpReplyPanes(
        tester,
        post: previewPost(text: previewLongText, sensitive: true),
        inset: 300,
      );
      final copied = captureClipboard(tester);

      expect(paneState(tester), 'Peek', reason: 'opens in Peek');
      expect(
        _inPane(find.byKey(const Key('sensitive-content-banner'))),
        findsOneWidget,
        reason: 'Peek: the banner',
      );
      expect(_inPane(find.text('Show')), findsOneWidget, reason: 'Peek: Show');
      expect(
        _inPane(find.text('Preview post title')),
        findsOneWidget,
        reason: 'Peek: the title',
      );
      expect(
        _paneTextContaining('Long sentence'),
        findsNothing,
        reason: 'Peek: no body text',
      );
      expect(replyPaneHandle, findsOneWidget, reason: 'Peek: the handle');
      _expectPostPeek('concealed Peek');

      await longPressContextWord(tester, 'Preview post title', 'title');
      await tapContextToolbar(tester, 'Select all');
      await tapContextToolbar(tester, 'Copy');
      expect(copied, hasLength(1), reason: 'one copy');
      expect(copied.single, contains('Preview post title'), reason: 'copied');
      expect(
        copied.single,
        isNot(contains('Long sentence')),
        reason: 'Copy takes no body text',
      );

      await longPressContextWord(tester, 'Preview post title', 'title');
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
      await tapContextToolbar(tester, 'Select all');
      await tapContextToolbar(tester, 'Quote in reply');
      final editor = fieldController(tester).text;
      expect(editor, contains('Preview post title'), reason: 'quoted');
      expect(
        editor,
        isNot(contains('Long sentence')),
        reason: 'Quote in reply takes no body text',
      );
      await tester.pumpAndSettle();

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split', reason: 'Split');
      final banner = _inPane(find.byKey(const Key('sensitive-content-banner')));
      await tester.ensureVisible(banner);
      await tester.pumpAndSettle();
      await tester.tap(banner);
      await tester.pumpAndSettle();

      void expectBodyShown(String state) {
        expect(
          contextParagraphFinder('Long sentence 1 ', within: replyContextPane),
          findsOneWidget,
          reason: '$state: the body shows',
        );
      }

      expectBodyShown('Split after Show');
      expect(
        find.descendant(
          of: _inPane(find.byType(PostCard)),
          matching: contextParagraphFinder('Long sentence 1 '),
        ),
        findsOneWidget,
        reason: 'Split: the body is in the PostCard',
      );

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Peek', reason: 'back to Peek');
      expectBodyShown('Peek');
      expect(
        contextParagraph(
          tester,
          'Long sentence 1 ',
          within: replyContextPane,
        ).didExceedMaxLines,
        isTrue,
        reason: 'Peek: the revealed body is clamped',
      );
      expect(_inPane(find.text('Hide')), findsOneWidget, reason: 'Peek: Hide');

      await hideReplyKeyboard(tester);
      expect(replyDraftStrip, findsOneWidget, reason: 'Read');
      expectBodyShown('Read');

      await tester.tap(replyDraftStrip);
      await tester.pump();
      await stepKeyboardInset(tester, 300);
      await tester.pumpAndSettle();
      expect(replyDraftStrip, findsNothing, reason: 'Read left');
      expect(paneState(tester), 'Peek', reason: 'resumed to Peek');
      expectBodyShown('resumed Peek');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split', reason: 'Split again');
      expectBodyShown('Split again');
    },
  );

  testWidgets('Show on the Peek banner reveals the clamped body in Peek; Hide '
      'in Split conceals it again in Split and back in Peek', (tester) async {
    await pumpReplyPanes(
      tester,
      post: previewPost(text: previewLongText, sensitive: true),
      inset: 300,
    );
    final banner = _inPane(find.byKey(const Key('sensitive-content-banner')));
    final body = contextParagraphFinder(
      'Long sentence 1 ',
      within: replyContextPane,
    );

    expect(paneState(tester), 'Peek', reason: 'opens in Peek');
    expect(body, findsNothing, reason: 'concealed Peek: no body');
    await tester.tap(_inPane(find.text('Show')));
    await tester.pumpAndSettle();

    expect(paneState(tester), 'Peek', reason: 'Show stays in Peek');
    _expectPostPeek('revealed Peek');
    expect(body, findsOneWidget, reason: 'revealed Peek: the body shows');
    expect(
      contextParagraph(
        tester,
        'Long sentence 1 ',
        within: replyContextPane,
      ).didExceedMaxLines,
      isTrue,
      reason: 'revealed Peek: the body is clamped',
    );
    expect(_inPane(find.text('Hide')), findsOneWidget, reason: 'Peek: Hide');

    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Split', reason: 'Split');
    expect(body, findsOneWidget, reason: 'Split: the revealed body shows');
    await tester.ensureVisible(banner);
    await tester.pumpAndSettle();
    await tester.tap(_inPane(find.text('Hide')));
    await tester.pumpAndSettle();
    expect(body, findsNothing, reason: 'Split after Hide: no body');

    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Peek', reason: 'back to Peek');
    expect(_inPane(find.text('Show')), findsOneWidget, reason: 'Peek: Show');
    expect(body, findsNothing, reason: 'concealed Peek again: no body');
    expect(replyPaneHandle, findsOneWidget, reason: 'Peek: the handle');
  });

  testWidgets(
    'a tap on a link, mention or spoiler in the clamped post body runs its '
    'own action and stays in Peek; the revealed spoiler stays revealed in '
    'Split, Read, Split again and back in Peek',
    (tester) async {
      final launcher = MockUrlLauncherPlatform();
      final previousLauncher = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = launcher;
      addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);

      Future<ReplyScreenHarness> openPeek(String label) async {
        final harness = await pumpReplyPanes(
          tester,
          post: previewTappablePost(),
          mentionRoutes: true,
          inset: 300,
        );
        expect(paneState(tester), 'Peek', reason: '$label: opens in Peek');
        expect(
          contextParagraph(
            tester,
            'See example.org',
            within: replyContextPane,
          ).didExceedMaxLines,
          isTrue,
          reason: '$label: the body is clamped',
        );
        return harness;
      }

      Future<void> tapBodyWord(String word) async {
        await tester.tapAt(
          contextWordRect(tester, 'See example.org', word).center,
        );
        await tester.pumpAndSettle();
      }

      await openPeek('link');
      await tapBodyWord('example.org');
      expect(launcher.launchedUrls, [
        'https://example.org/story',
      ], reason: 'the link launches');
      expect(paneState(tester), 'Peek', reason: 'link: stays in Peek');

      final harness = await openPeek('mention');
      await tapBodyWord('@alice.test');
      expect(
        find.text('profile:did:plc:alice'),
        findsOneWidget,
        reason: 'the mention opens the profile',
      );
      harness.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Peek', reason: 'mention: stays in Peek');

      await openPeek('spoiler');
      await tapBodyWord('xxxxxxx');
      expect(paneState(tester), 'Peek', reason: 'spoiler: stays in Peek');
      _expectSpoilerRevealed('Peek');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split', reason: 'Split');
      _expectSpoilerRevealed('Split');

      await hideReplyKeyboard(tester);
      expect(replyDraftStrip, findsOneWidget, reason: 'Read');
      _expectSpoilerRevealed('Read');

      await tester.tap(replyDraftStrip);
      await tester.pump();
      await stepKeyboardInset(tester, 300);
      await tester.pumpAndSettle();
      expect(replyDraftStrip, findsNothing, reason: 'Read left');
      expect(paneState(tester), 'Split', reason: 'resumed to Split');
      _expectSpoilerRevealed('resumed Split');

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Peek', reason: 'back to Peek');
      _expectSpoilerRevealed('back in Peek');
    },
  );

  testWidgets('the post author shows by display name, else @handle, in the '
      'Peek author row and only in the Split and Read card header', (
    tester,
  ) async {
    final cases = <(String, String?, String, int)>[
      // (label, displayName, name shown, handles per mode)
      ('(a) a display name', 'Rosalind Tidewater', 'Rosalind Tidewater', 0),
      ('(b) no display name', null, '@preview.author.test', 1),
      ('(c) a blank display name', '  ', '@preview.author.test', 1),
    ];
    for (final (label, displayName, shown, handles) in cases) {
      await pumpReplyPanes(
        tester,
        post: previewPost(text: previewLongText, displayName: displayName),
      );
      expect(paneState(tester), 'Peek', reason: '$label: Peek');
      expect(
        find.descendant(of: replyParentAuthorRow, matching: find.text(shown)),
        findsOneWidget,
        reason: '$label: the Peek author row names "$shown"',
      );
      expect(
        _inPane(find.text('@preview.author.test')),
        findsNWidgets(handles),
        reason: '$label: handles in Peek',
      );

      await tester.tap(replyPaneHandle);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split', reason: '$label: Split');
      for (final mode in ['Split', 'Read']) {
        if (mode == 'Read') {
          await hideReplyKeyboard(tester);
          expect(replyDraftStrip, findsOneWidget);
        }
        final card = _inPane(find.byType(PostCard));
        final title = contextParagraphFinder(previewPostTitle, within: card);
        for (final text in [shown, '5h', 'tidepools']) {
          final item = find.descendant(
            of: card,
            matching: find.text(text, findRichText: true),
          );
          expect(
            item,
            findsOneWidget,
            reason: '$label: $mode shows "$text" once',
          );
          expect(
            tester.getBottomLeft(item).dy,
            lessThanOrEqualTo(tester.getTopLeft(title).dy),
            reason: '$label: "$text" in the $mode header',
          );
        }
        expect(
          _inPane(find.text('@preview.author.test')),
          findsNWidgets(handles),
          reason: '$label: handles in $mode',
        );
      }
    }
  });

  testWidgets('a 200-character display name ellipsizes on one line in the '
      'Peek author row and the Split header, and the times stay '
      'whole inside the pane', (tester) async {
    final longName = 'Tidewater ' * 20;
    await pumpReplyPanes(
      tester,
      post: previewPost(text: previewLongText, displayName: longName),
    );
    expect(paneState(tester), 'Peek', reason: 'Peek');
    final peekName = find.descendant(
      of: replyParentAuthorRow,
      matching: find.text(longName),
    );
    expect(peekName, findsOneWidget, reason: 'Peek: the name');
    final peekParagraph = _paragraphOf(tester, peekName);
    expect(peekParagraph.maxLines, 1, reason: 'Peek: one line');
    expect(
      peekParagraph.didExceedMaxLines,
      isTrue,
      reason: 'Peek: the name is ellipsized',
    );
    final peekTime = rectOf(
      tester,
      find.descendant(of: replyParentAuthorRow, matching: find.text('· 5h')),
      'Peek: the time',
    );
    expect(
      peekTime.left >= -0.5 && peekTime.right <= 400.5,
      isTrue,
      reason: 'Peek: the time $peekTime lies inside the 400 width',
    );

    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Split', reason: 'Split');
    final card = _inPane(find.byType(PostCard));
    final splitName = find.descendant(of: card, matching: find.text(longName));
    expect(splitName, findsOneWidget, reason: 'Split: header only');
    final paragraph = _paragraphOf(tester, splitName);
    expect(paragraph.maxLines, 1, reason: 'Split name: one line');
    expect(
      paragraph.didExceedMaxLines,
      isTrue,
      reason: 'Split name: ellipsized',
    );
    final pane = rectOf(tester, replyContextPane, 'the context pane');
    final time = rectOf(
      tester,
      find.descendant(of: card, matching: find.text('5h')),
      'Split: header time',
    );
    expect(
      time.left >= pane.left - 0.5 && time.right <= pane.right + 0.5,
      isTrue,
      reason: 'Split time $time lies inside the pane $pane',
    );
    expect(tester.takeException(), isNull, reason: 'no layout overflow');
  });

  testWidgets('in Split, Select all over a post whose spoiler was revealed '
      'by a tap quotes the title and the body, without the spoiler, as one '
      'quote block', (tester) async {
    await pumpReplyPanes(tester, post: previewSpoilerPost());
    expect(
      contextParagraph(
        tester,
        'Nobody guessed',
        within: replyContextPane,
      ).didExceedMaxLines,
      isTrue,
      reason: 'Peek clamps the 5-line body',
    );

    await tester.tapAt(
      contextWordRect(tester, 'Nobody guessed', 'xxxxxxx').center,
    );
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Peek', reason: 'the spoiler tap stays in Peek');
    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Split', reason: 'Split');
    expect(
      contextParagraph(
        tester,
        'Nobody guessed',
        within: _inPane(find.byType(PostCard)),
      ).text.toPlainText(includeSemanticsLabels: false),
      'Nobody guessed\nRosebud\nwas the sled\nby the fire\nlate at night',
      reason: 'Split: the card shows the spoiler revealed',
    );

    final controller = fieldController(tester);
    await longPressContextWord(tester, 'Preview post title', 'title');
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
    await tapContextToolbar(tester, 'Select all');
    await tapContextToolbar(tester, 'Quote in reply');

    expect(
      controller.text,
      'Preview post title\nNobody guessed\nwas the sled\nby the fire\n'
      'late at night\n',
    );
    expect(controller.blockRanges, const [
      BlockRange(BlockFormat.blockquote, 0, 72),
    ]);
  });
}
