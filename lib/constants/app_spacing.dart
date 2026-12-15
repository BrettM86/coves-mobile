import 'package:flutter/widgets.dart';

/// Shared layout spacing in logical pixels. Apply content insets once,
/// on the screen or on its full-width rows.
abstract final class AppSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;

  static const contentInset = md;
  static const cardVertical = sm;
  static const sheetInset = lg;
  static const sectionGap = xl;
  static const majorSectionGap = xxl;

  static const contentPadding = EdgeInsets.symmetric(horizontal: contentInset);
  static const screenPadding = EdgeInsets.symmetric(
    horizontal: contentInset,
    vertical: md,
  );
  static const listItemPadding = EdgeInsets.symmetric(
    horizontal: contentInset,
    vertical: cardVertical,
  );
  static const sheetBodyPadding = EdgeInsets.fromLTRB(
    sheetInset,
    md,
    sheetInset,
    sheetInset,
  );
}
