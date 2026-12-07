import 'package:cached_network_image/cached_network_image.dart';
import 'package:coves_flutter/widgets/sensitive_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Images of [url] drawn outside a sensitive placeholder.
int unblurredThumbnailCount(String url) {
  bool isThumbnail(Widget widget) =>
      (widget is CachedNetworkImage && widget.imageUrl == url) ||
      (widget is Image &&
          ((widget.image is NetworkImage &&
                  (widget.image as NetworkImage).url == url) ||
              (widget.image is CachedNetworkImageProvider &&
                  (widget.image as CachedNetworkImageProvider).url == url)));
  final all = find.byWidgetPredicate(isThumbnail).evaluate().length;
  final inPlaceholder = find
      .descendant(
        of: find.byType(SensitiveImagePlaceholder),
        matching: find.byWidgetPredicate(isThumbnail),
      )
      .evaluate()
      .length;
  return all - inPlaceholder;
}
