import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/threading_colors.dart';

/// Semantic color roles for the Coves Coastal design system.
///
/// Attached to both `AppTheme.light` and `AppTheme.dark` as a
/// [ThemeExtension]. Widgets read colors via `context.palette` (or
/// `CovesPalette.of(context)`) rather than static `AppColors.*` constants so
/// screens adapt cleanly between Coastal Paper (light) and Coastal Night
/// (dark) and animate smoothly on theme switches.
///
/// All raw hex literals live in `lib/constants/` (`AppColors` and
/// `threading_colors.dart`); this file maps them onto semantic roles.
@immutable
class CovesPalette extends ThemeExtension<CovesPalette> {
  const CovesPalette({
    required this.canvas,
    required this.surface,
    required this.recessed,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMeta,
    required this.textMuted,
    required this.hairline,
    required this.border,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.community,
    required this.link,
    required this.voteLiked,
    required this.voteLikedText,
    required this.downvote,
    required this.error,
    required this.warning,
    required this.success,
    required this.highlightSurface,
    required this.threadingColors,
  });

  /// Page scaffold background (`#FBF4E3` light / `#141618` dark).
  final Color canvas;

  /// Raised containers: cards, inputs, sheets, dialogs, popovers.
  final Color surface;

  /// Recessed wells: comment composer pill, collapsed chips, inset quotes.
  final Color recessed;

  /// High-emphasis primary ink.
  final Color textPrimary;

  /// Secondary body text and subtitles.
  final Color textSecondary;

  /// Timestamps, counts, and small metadata (>= 4.5:1 on [canvas]).
  final Color textMeta;

  /// Subtle hints, disabled chrome, and placeholders.
  final Color textMuted;

  /// Stationary tint while a list row is pressed.
  Color get pressedRow => textMuted.withValues(alpha: 0.05);

  /// Soft hairline divider between repeating feed posts and comment rows.
  final Color hairline;

  /// Structural border for inputs, link preview cards, and outlined buttons.
  final Color border;

  /// Primary brand emphasis (deep ink in light, luminous sea glass in dark).
  final Color primary;

  /// Foreground ink drawn on top of [primary] and saturated semantic fills
  /// ([accent], [error], [success]).
  final Color onPrimary;

  /// Warm California Poppy accent (active tabs, active nav, unread dot,
  /// mentions).
  final Color accent;

  /// Community handle accent (Cove Teal in light, Moonlit Gold in dark).
  final Color community;

  /// Inline hyperlink accent.
  final Color link;

  /// Upvoted / liked heart color (Vermilion sweet spot).
  final Color voteLiked;

  /// Upvoted / liked score text color (deepened in light mode for WCAG AA
  /// contrast on the recessed vote pill while keeping [voteLiked] bright for
  /// the heart icon).
  final Color voteLikedText;

  /// Downvote / secondary vote state color.
  final Color downvote;

  /// Destructive / validation error color.
  final Color error;

  /// Warning / NSFW / spoiler ochre.
  final Color warning;

  /// Positive / success state.
  final Color success;

  /// Subtle tint for a highlighted / linked comment.
  final Color highlightSurface;

  /// 6-step depth indicator colors for nested comment threads.
  final List<Color> threadingColors;

  /// Light mode — Coastal Paper.
  static const CovesPalette light = CovesPalette(
    canvas: AppColors.entryPaper,
    surface: AppColors.entryField,
    recessed: AppColors.coastalSand,
    textPrimary: AppColors.entryInk,
    textSecondary: AppColors.entryMuted,
    textMeta: AppColors.coastalInkMeta,
    textMuted: AppColors.coastalInkMeta,
    hairline: AppColors.coastalHairlineLight,
    border: AppColors.entryRule,
    primary: AppColors.entryInk,
    onPrimary: AppColors.entryPaper,
    accent: AppColors.coastalPoppyLight,
    community: AppColors.coastalTealLight,
    link: AppColors.coastalTealLight,
    voteLiked: AppColors.coastalVoteLikedLight,
    voteLikedText: AppColors.coastalVoteLikedTextLight,
    downvote: AppColors.coastalTealLight,
    error: AppColors.entryError,
    warning: AppColors.coastalWarningLight,
    success: AppColors.coastalSuccessLight,
    highlightSurface: AppColors.coastalHighlightLight,
    threadingColors: kThreadingColorsLight,
  );

  /// Dark mode — Coastal Night.
  static const CovesPalette dark = CovesPalette(
    canvas: AppColors.entryNight,
    surface: AppColors.entryNightField,
    recessed: AppColors.coastalNightDeep,
    textPrimary: AppColors.entryMoonlight,
    textSecondary: AppColors.entryNightMuted,
    textMeta: AppColors.coastalNightMeta,
    textMuted: AppColors.textMuted,
    hairline: AppColors.coastalHairlineDark,
    border: AppColors.entryNightRule,
    primary: AppColors.entrySeaGlass,
    onPrimary: AppColors.entryNight,
    accent: AppColors.coastalPoppyDark,
    community: AppColors.coastalMoonlitGold,
    link: AppColors.entrySeaGlass,
    voteLiked: AppColors.coastalVoteLikedDark,
    voteLikedText: AppColors.coastalVoteLikedDark,
    downvote: AppColors.entrySeaGlass,
    error: AppColors.error,
    warning: AppColors.nsfwLabel,
    success: AppColors.coastalSuccessDark,
    highlightSurface: AppColors.coastalHighlightDark,
    threadingColors: kThreadingColorsDark,
  );

  /// Resolves the active [CovesPalette] from [context], falling back to
  /// [light] or [dark] by theme brightness if a test pumps a bare
  /// [MaterialApp].
  static CovesPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<CovesPalette>() ??
        (theme.brightness == Brightness.light ? light : dark);
  }

  @override
  CovesPalette copyWith({
    Color? canvas,
    Color? surface,
    Color? recessed,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMeta,
    Color? textMuted,
    Color? hairline,
    Color? border,
    Color? primary,
    Color? onPrimary,
    Color? accent,
    Color? community,
    Color? link,
    Color? voteLiked,
    Color? voteLikedText,
    Color? downvote,
    Color? error,
    Color? warning,
    Color? success,
    Color? highlightSurface,
    List<Color>? threadingColors,
  }) {
    return CovesPalette(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      recessed: recessed ?? this.recessed,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMeta: textMeta ?? this.textMeta,
      textMuted: textMuted ?? this.textMuted,
      hairline: hairline ?? this.hairline,
      border: border ?? this.border,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      accent: accent ?? this.accent,
      community: community ?? this.community,
      link: link ?? this.link,
      voteLiked: voteLiked ?? this.voteLiked,
      voteLikedText: voteLikedText ?? this.voteLikedText,
      downvote: downvote ?? this.downvote,
      error: error ?? this.error,
      warning: warning ?? this.warning,
      success: success ?? this.success,
      highlightSurface: highlightSurface ?? this.highlightSurface,
      threadingColors: threadingColors ?? this.threadingColors,
    );
  }

  @override
  CovesPalette lerp(ThemeExtension<CovesPalette>? other, double t) {
    if (other is! CovesPalette) {
      return this;
    }
    return CovesPalette(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      recessed: Color.lerp(recessed, other.recessed, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMeta: Color.lerp(textMeta, other.textMeta, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      border: Color.lerp(border, other.border, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      community: Color.lerp(community, other.community, t)!,
      link: Color.lerp(link, other.link, t)!,
      voteLiked: Color.lerp(voteLiked, other.voteLiked, t)!,
      voteLikedText: Color.lerp(voteLikedText, other.voteLikedText, t)!,
      downvote: Color.lerp(downvote, other.downvote, t)!,
      error: Color.lerp(error, other.error, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      success: Color.lerp(success, other.success, t)!,
      highlightSurface: Color.lerp(
        highlightSurface,
        other.highlightSurface,
        t,
      )!,
      // Lists of different lengths switch at the midpoint rather than
      // truncate, which would shift depth colors mid-animation.
      threadingColors: threadingColors.length == other.threadingColors.length
          ? List.unmodifiable([
              for (var i = 0; i < threadingColors.length; i++)
                Color.lerp(threadingColors[i], other.threadingColors[i], t)!,
            ])
          : (t < 0.5 ? threadingColors : other.threadingColors),
    );
  }
}

/// Convenience accessor for reading [CovesPalette] from any widget's context.
extension CovesPaletteContext on BuildContext {
  CovesPalette get palette => CovesPalette.of(this);
}
