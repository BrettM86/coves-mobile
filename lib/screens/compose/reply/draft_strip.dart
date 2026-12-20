import 'package:flutter/material.dart';

import '../../../theme/coves_palette.dart';
import '../../../widgets/composer/facet_editing_controller.dart';
import '../../../widgets/post_action_bar.dart';

/// The editor collapsed in Read: "Your reply", "Keep writing", the draft's
/// first 2 lines and its image count, or "Write a reply" for an empty
/// draft. The whole strip is one button that resumes writing.
class DraftStrip extends StatelessWidget {
  const DraftStrip({
    required this.controller,
    required this.imageCount,
    required this.uploadFailed,
    required this.bodyStyle,
    required this.onTap,
    super.key,
  });

  final FacetEditingController controller;
  final int imageCount;
  final bool uploadFailed;

  /// The editor's body style; every preview line keeps its height.
  final TextStyle bodyStyle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final labelStyle = TextStyle(
      color: palette.textSecondary,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    final hasText = controller.text.trim().isNotEmpty;
    final isEmpty = !hasText && imageCount == 0;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.canvas,
              border: Border(top: BorderSide(color: palette.hairline)),
            ),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              // Start at toolbar height, then reveal as much draft as fits.
              builder: (context, progress, child) => ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimension,
                ),
                child: ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: progress,
                    child: Opacity(opacity: progress, child: child),
                  ),
                ),
              ),
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isEmpty)
                      const CommentPill('Write a reply')
                    else
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        children: [
                          Text('Your reply', style: labelStyle),
                          Text(
                            uploadFailed
                                ? 'Upload failed · Show details'
                                : 'Keep writing',
                            style: labelStyle.copyWith(
                              color: uploadFailed
                                  ? palette.error
                                  : palette.primary,
                            ),
                          ),
                        ],
                      ),
                    if (hasText) ...[
                      const SizedBox(height: 4),
                      RichText(
                        key: const ValueKey('replyDraftStripPreview'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textScaler: MediaQuery.textScalerOf(context),
                        text: _atBodySize(
                          controller.buildTextSpan(
                            context: context,
                            style: bodyStyle,
                            withComposing: false,
                          ),
                        ),
                      ),
                    ],
                    if (imageCount > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        imageCount == 1 ? '1 image' : '$imageCount images',
                        style: labelStyle.copyWith(fontWeight: FontWeight.w400),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// [span] with every sized run (a heading) at the body size and line
  /// height, so 2 lines stay 2 body lines; weights and inline formats stay.
  InlineSpan _atBodySize(InlineSpan span) {
    if (span is! TextSpan) {
      return span;
    }
    final style = span.style;
    return TextSpan(
      text: span.text,
      style: style?.fontSize == null
          ? style
          : style!.copyWith(
              fontSize: bodyStyle.fontSize,
              height: bodyStyle.height,
            ),
      children: span.children?.map(_atBodySize).toList(),
    );
  }
}
