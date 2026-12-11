import 'package:flutter/material.dart';

/// Color palettes for comment threading depth indicators.
///
/// These colors cycle through as threads get deeper, providing visual
/// distinction between nesting levels. Tuned separately for Coastal Paper
/// (light) and Coastal Night (dark) so every bar stays legible on its canvas.
const List<Color> kThreadingColorsLight = [
  Color(0xFFD44718), // California Poppy
  Color(0xFF1D6F6A), // Cove Teal
  Color(0xFFC48324), // Cliff Ochre
  Color(0xFF527A64), // Cypress Sage
  Color(0xFF4B6B8A), // Pacific Slate
  Color(0xFF9E5242), // Terracotta
];

const List<Color> kThreadingColorsDark = [
  Color(0xFFF06A35), // Night Poppy
  Color(0xFF7BC5BA), // Sea Glass
  Color(0xFFE8B84A), // Moonlit Ochre
  Color(0xFF74B48C), // Kelp Green
  Color(0xFF7CA8CC), // Tidepool Blue
  Color(0xFFD98873), // Warm Clay
];

/// Default threading colors (dark mode alias for callers without a
/// BuildContext).
const List<Color> kThreadingColors = kThreadingColorsDark;
