import 'package:flutter/widgets.dart';

/// Standard timings for controls and reading surfaces.
abstract final class AppMotion {
  static const press = Duration(milliseconds: 90);
  static const release = Duration(milliseconds: 150);
  static const selection = Duration(milliseconds: 180);
  static const content = Duration(milliseconds: 200);
  static const expand = Duration(milliseconds: 250);
  static const page = Duration(milliseconds: 300);

  static Duration duration(BuildContext context, Duration timing) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : timing;

  static AnimationStyle sheet(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(duration: expand, reverseDuration: expand);
}
