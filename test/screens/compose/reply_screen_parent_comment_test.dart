// The parent comment in the reply screen's context pane: its images in
// Peek and Split, its author row, a spoiler reveal kept across states, and
// the semantics actions of the handle and the clamped parent.
//
// Geometry: 400x900 at devicePixelRatio 1.0 (pumpReplyPanes' default).
import 'dart:convert';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/facet.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/widgets/media/native_image_embed.dart';
import 'package:coves_flutter/widgets/rich_text_renderer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'reply_context_text_helpers.dart';
import 'reply_panes_test_helpers.dart';
import 'reply_preview_fixtures.dart';

void main() {
  group('images', () {
    testWidgets('Peek shows a count label instead of the images, and only '
        'the label for an image-only comment', (tester) async {
      final cases = <(String, ThreadViewComment, String?, String)>[
        (
          '2 images and short text',
          _imageComment(id: 'two', body: _shortBody, imageCount: 2),
          _shortBody,
          '2 images',
        ),
        (
          'image only',
          _imageComment(id: 'one', body: '', imageCount: 1),
          null,
          '1 image',
        ),
      ];
      for (final (label, comment, body, mediaLabel) in cases) {
        await pumpReplyPanes(tester, comment: comment);

        expect(
          find.descendant(
            of: replyContextPane,
            matching: find.text(mediaLabel),
          ),
          findsOneWidget,
          reason: '$label: the media label in the pane',
        );
        expect(paneState(tester), 'Peek', reason: label);
        if (body != null) {
          expect(
            contextParagraphFinder(body, within: replyContextPane),
            findsOneWidget,
            reason: '$label: the text shows with the label',
          );
        } else {
          expect(
            find.descendant(
              of: replyContextPane,
              matching: find.byType(RichTextRenderer),
            ),
            findsNothing,
            reason: '$label: no body text',
          );
        }
        expect(
          find.descendant(
            of: replyContextPane,
            matching: find.byType(NativeImageGallery),
          ),
          findsNothing,
          reason: '$label: no images in Peek',
        );
        expect(
          replyPaneHandle,
          findsOneWidget,
          reason: '$label: the images are more to show',
        );
      }
    });

    testWidgets('Split renders the images as CommentCard does: placed ones '
        'in the body, the rest in the gallery', (tester) async {
      final cases = <(String, ThreadViewComment, List<String>, List<String>)>[
        (
          '2 images and short text',
          _imageComment(id: 'two', body: _shortBody, imageCount: 2),
          ['https://cdn.test/t1.jpg', 'https://cdn.test/t2.jpg'],
          <String>[],
        ),
        (
          'one placed image, one unplaced',
          _placedImageComment(),
          ['https://cdn.test/t1.jpg'],
          ['rich-text-image-1'],
        ),
      ];
      for (final (label, comment, galleryThumbs, placedKeys) in cases) {
        await pumpReplyPanes(tester, comment: comment);
        await tester.tap(replyPaneHandle);
        await tester.pumpAndSettle();
        expect(paneState(tester), 'Split', reason: label);

        final gallery = find.descendant(
          of: replyContextPane,
          matching: find.byType(NativeImageGallery),
        );
        expect(gallery, findsOneWidget, reason: '$label: gallery in the pane');
        expect(
          find.descendant(
            of: gallery,
            matching: find.byKey(const Key('comment-images-embed')),
          ),
          findsOneWidget,
          reason: '$label: the comment gallery',
        );
        expect(
          tester
              .widget<NativeImageGallery>(gallery)
              .images
              .map((image) => image.thumb)
              .toList(),
          galleryThumbs,
          reason: '$label: the gallery holds the unplaced images',
        );
        final placed = find.descendant(
          of: find.descendant(
            of: replyContextPane,
            matching: find.byType(RichTextRenderer),
          ),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'rich-text-image-',
                ),
          ),
        );
        expect(
          [
            for (final element in placed.evaluate())
              (element.widget.key! as ValueKey<String>).value,
          ],
          placedKeys,
          reason: '$label: images placed in the body',
        );
      }
    });
  });

  group('author row', () {
    testWidgets('shows the display name, or @handle when it is missing or '
        'blank, then the time', (tester) async {
      final cases = <(String, String?, String)>[
        ('display name', 'Ada Lovelace', 'Ada Lovelace'),
        ('no display name', null, '@named.commenter.test'),
        ('blank display name', '   ', '@named.commenter.test'),
      ];
      for (final (label, displayName, shown) in cases) {
        await pumpReplyPanes(
          tester,
          comment: ThreadViewComment(
            comment: previewCommentView(
              id: 'named',
              body: 'Short parent.',
              handle: 'named.commenter.test',
              displayName: displayName,
            ),
          ),
        );

        expect(
          find.descendant(of: replyParentAuthorRow, matching: find.text(shown)),
          findsOneWidget,
          reason: '$label: the name',
        );
        expect(
          find.descendant(
            of: replyParentAuthorRow,
            matching: find.text('· 5h'),
          ),
          findsOneWidget,
          reason: '$label: the time',
        );
      }
    });

    testWidgets('a 200-character name ellipsizes and the time stays whole '
        'inside the row', (tester) async {
      final longName = 'Long name ' * 20;
      await pumpReplyPanes(
        tester,
        comment: ThreadViewComment(
          comment: previewCommentView(
            id: 'longname',
            body: 'Short parent.',
            handle: 'longname.commenter.test',
            displayName: longName,
          ),
        ),
      );

      final row = rectOf(tester, replyParentAuthorRow, 'the author row');
      final nameText = find.descendant(
        of: replyParentAuthorRow,
        matching: find.text(longName),
      );
      expect(nameText, findsOneWidget, reason: 'the name');
      final name = tester.renderObject<RenderParagraph>(
        find.descendant(of: nameText, matching: find.byType(RichText)),
      );
      expect(name.overflow, TextOverflow.ellipsis, reason: 'name ellipsis');
      expect(name.didExceedMaxLines, isTrue, reason: 'the name is cut');

      final timeText = find.descendant(
        of: replyParentAuthorRow,
        matching: find.text('· 5h'),
      );
      expect(timeText, findsOneWidget, reason: 'the time');
      final time = tester.renderObject<RenderParagraph>(
        find.descendant(of: timeText, matching: find.byType(RichText)),
      );
      expect(time.didExceedMaxLines, isFalse, reason: 'the time is not cut');
      expect(
        time.size.width,
        greaterThanOrEqualTo(time.getMaxIntrinsicWidth(double.infinity) - 0.5),
        reason: 'the time has its full width',
      );
      final timeRect = tester.getRect(timeText);
      expect(timeRect.left, greaterThanOrEqualTo(row.left - 0.5));
      expect(timeRect.right, lessThanOrEqualTo(row.right + 0.5));
      expect(timeRect.top, greaterThanOrEqualTo(row.top - 0.5));
      expect(timeRect.bottom, lessThanOrEqualTo(row.bottom + 0.5));
      expect(
        tester.getRect(nameText).right,
        lessThanOrEqualTo(timeRect.left + 0.5),
        reason: 'the name ends before the time',
      );
    });
  });

  testWidgets('a spoiler revealed in Peek stays revealed in Split and back '
      'in Peek', (tester) async {
    void expectRevealed(String when) {
      expect(
        find.descendant(
          of: replyContextPane,
          matching: find.textContaining('Rosebud', findRichText: true),
        ),
        findsOneWidget,
        reason: '$when: the spoiler is revealed',
      );
      expect(
        find.descendant(
          of: replyContextPane,
          matching: find.textContaining('xxxxxxx', findRichText: true),
        ),
        findsNothing,
        reason: '$when: no concealed spoiler',
      );
    }

    await pumpReplyPanes(tester, comment: previewTappableComment());
    await tester.tapAt(
      contextWordRect(tester, 'See example.org', 'xxxxxxx').center,
    );
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Peek');
    expectRevealed('Peek');

    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Split');
    expectRevealed('Split');

    await tester.tap(replyPaneHandle);
    await tester.pumpAndSettle();
    expect(paneState(tester), 'Peek');
    expectRevealed('back in Peek');
  });

  group('semantics', () {
    testWidgets('the handle exposes Expand context in Peek and Collapse '
        'context in Split, and performing them changes the state', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpReplyPanes(tester, comment: previewLongComment());

      final expand = semanticsWithCustomAction(expandContextAction);
      expect(expand, findsOne, reason: 'Peek: Expand context');
      expect(
        expand.evaluate().single,
        isSemantics(label: 'Expand conversation', hasTapAction: true),
      );
      tester.semantics.customAction(expand, expandContextAction);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split');

      final collapse = semanticsWithCustomAction(collapseContextAction);
      expect(collapse, findsOne, reason: 'Split: Collapse context');
      expect(
        collapse.evaluate().single,
        isSemantics(label: 'Collapse conversation', hasTapAction: true),
      );
      tester.semantics.customAction(collapse, collapseContextAction);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Peek');

      // The same nodes must work with a standard screen-reader double tap.
      tester.semantics.tap(expand);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split');
      tester.semantics.tap(collapse);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Peek');
      semantics.dispose();
    });

    testWidgets('the clamped parent exposes Show full comment, not as a '
        'button, its link and spoiler keep their own tap, and the action '
        'enters Split', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpReplyPanes(tester, comment: previewTappableComment());

      final showFull = semanticsWithCustomAction(_showFullComment);
      expect(showFull, findsOne, reason: 'Peek: Show full comment');
      expect(
        showFull.evaluate().single,
        isSemantics(isButton: false),
        reason: 'not a button wrapping the text',
      );
      final link = find.semantics.byLabel('example.org');
      expect(link, findsOne, reason: 'the link keeps its own node');
      expect(
        link.evaluate().single,
        isSemantics(isLink: true, hasTapAction: true),
        reason: 'the link keeps its tap',
      );
      final spoiler = find.semantics.byLabel('Spoiler. Tap to reveal.');
      expect(spoiler, findsOne, reason: 'the spoiler keeps its label');
      expect(
        spoiler.evaluate().single,
        isSemantics(hasTapAction: true),
        reason: 'the spoiler keeps its tap',
      );

      tester.semantics.customAction(showFull, _showFullComment);
      await tester.pumpAndSettle();
      expect(paneState(tester), 'Split');
      expect(
        semanticsWithCustomAction(_showFullComment),
        findsNothing,
        reason: 'Show full comment is Peek only',
      );
      semantics.dispose();
    });
  });
}

const _showFullComment = CustomSemanticsAction(label: 'Show full comment');

const _shortBody = 'Two photos from the pools.';

/// A comment with [body] and [imageCount] unplaced images, thumbs
/// https://cdn.test/t1.jpg onward.
ThreadViewComment _imageComment({
  required String id,
  required String body,
  required int imageCount,
  List<RichTextFacet>? facets,
}) => ThreadViewComment(
  comment: previewCommentView(
    id: id,
    body: body,
    handle: '$id.commenter.test',
    facets: facets,
    embed: ImagesPostEmbed(
      type: 'social.coves.embed.images#view',
      images: [
        for (var i = 1; i <= imageCount; i++)
          EmbedImage(
            thumb: 'https://cdn.test/t$i.jpg',
            fullsize: 'https://cdn.test/f$i.jpg',
          ),
      ],
      data: const {},
    ),
  ),
);

/// Two images: the second (index 1) placed in the body by an image facet
/// over the "image" marker, the first unplaced.
ThreadViewComment _placedImageComment() {
  const body = 'Look at this\n\n[image]\n\nNice';
  return _imageComment(
    id: 'placed',
    body: body,
    imageCount: 2,
    facets: [
      RichTextFacet(
        index: ByteSlice(
          byteStart: utf8.encode('Look at this\n\n').length,
          byteEnd: utf8.encode('Look at this\n\n[image]').length,
        ),
        features: const [ImageFacetFeature(index: 1)],
      ),
    ],
  );
}
