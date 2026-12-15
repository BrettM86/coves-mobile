import 'package:flutter/material.dart';

import '../models/comment.dart';
import '../models/post.dart';
import '../theme/coves_palette.dart';
import '../utils/image_layout.dart';
import 'app_sheet.dart';
import 'rich_text_renderer.dart';
import 'separated_selection_area.dart';

/// Opens a bottom sheet showing [comment]'s body as selectable text.
///
/// Only the body is shown: no author, timestamp, votes or gallery images.
/// The sheet builds its own renderer, so spoilers start hidden whatever
/// their state in the card.
Future<void> showCommentTextSheet(BuildContext context, CommentView comment) {
  return AppSheet.show<void>(
    context: context,
    // Material's default width cap, plus the height cap
    constraints: BoxConstraints(
      maxWidth: 640,
      maxHeight: MediaQuery.sizeOf(context).height * 0.9,
    ),
    builder: (sheetContext) => _CommentTextSheet(comment: comment),
  );
}

class _CommentTextSheet extends StatelessWidget {
  const _CommentTextSheet({required this.comment});

  final CommentView comment;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Comments only ever carry a plain images embed
    final images = imageLayout(
      comment.parsedEmbed is ImagesPostEmbed ? comment.parsedEmbed : null,
      comment.content,
      comment.contentFacets,
    );

    return AppSheet(
      scrollableBody: true,
      // Keep the selection region outside the scroll view.
      child: SeparatedSelectionArea(
        child: SingleChildScrollView(
          child: RichTextRenderer(
            text: comment.content,
            facets: comment.contentFacets,
            images: images,
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: 14,
              height: 1.4,
            ),
          ),
        ),
      ),
    );
  }
}
