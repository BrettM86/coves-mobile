import 'package:flutter/material.dart';

/// Application color constants
///
/// Coves design system - warm beach-inspired palette adapted for dark mode.
/// Uses coral and teal as primary accents with warm undertones.
class AppColors {
  // Private constructor to prevent instantiation
  AppColors._();

  // ═══════════════════════════════════════════════════════════════════════════
  // COASTAL PALETTE PRIMITIVES (LIGHT: COASTAL PAPER / DARK: COASTAL NIGHT)
  // ═══════════════════════════════════════════════════════════════════════════
  //
  // Shared with the coastal woodblock print entry screens (`design/coastal-entry`)
  // and extended for dense feed & comment surfaces. Prefer reading semantic
  // roles through `context.palette` (`CovesPalette`) in widgets so screens
  // automatically adapt between light and dark themes.

  // Light — Coastal Paper
  static const entryPaper = Color(0xFFFBF4E3);
  static const entryField = Color(0xFFFFFCF4);
  static const coastalSand = Color(0xFFF1E8D2);
  static const entryInk = Color(0xFF0A2E2C);
  static const entryMuted = Color(0xFF45605A);
  static const coastalInkMeta = Color(0xFF5D746D);
  static const coastalHairlineLight = Color(0xFFE4DEC9);
  static const entryRule = Color(0xFFC1C4AE);
  static const coastalPoppyLight = Color(0xFFC43E12);
  static const coastalTealLight = Color(0xFF1D6F6A);
  static const coastalVoteLikedLight = Color(0xFFE5352B);
  static const coastalVoteLikedTextLight = Color(0xFFC62822);
  static const entryError = Color(0xFF9E261D);
  static const coastalWarningLight = Color(0xFFA66A14);
  static const coastalSuccessLight = Color(0xFF1E8E4E);
  static const coastalHighlightLight = Color(0xFFF4E7CF);

  // Dark — Coastal Night with Harbor Grey surfaces
  static const entryNight = Color(0xFF141618);
  static const entryNightField = Color(0xFF242A2C);
  static const coastalNightDeep = Color(0xFF101315);
  static const entryMoonlight = Color(0xFFEAE6D9);
  static const entryNightMuted = Color(0xFFBDC8C9);
  static const coastalNightMeta = Color(0xFF869A9B);
  static const coastalHairlineDark = Color(0xFF30383B);
  static const entryNightRule = Color(0xFF59676B);
  static const entrySeaGlass = Color(0xFF9CD9CC);
  static const coastalPoppyDark = Color(0xFFF06A35);
  static const coastalMoonlitGold = Color(0xFFEBC163);
  static const coastalVoteLikedDark = Color(0xFFFF4D42);
  static const coastalSuccessDark = Color(0xFF34C77B);
  static const coastalHighlightDark = entryNightField;

  // ═══════════════════════════════════════════════════════════════════════════
  // BACKGROUNDS (Dark-mode static defaults; prefer `context.palette`)
  // ═══════════════════════════════════════════════════════════════════════════

  /// Primary background - Harbor Grey page and feed
  static const background = entryNight;

  /// Secondary background - elevated surfaces, cards
  static const backgroundSecondary = entryNightField;

  /// Tertiary background - input fields, subtle elevation
  static const backgroundTertiary = Color(0xFF1A1F21);

  // ═══════════════════════════════════════════════════════════════════════════
  // BRAND COLORS
  // ═══════════════════════════════════════════════════════════════════════════

  /// Primary coral / poppy - energized warm orange (main warm accent)
  static const coral = coastalPoppyDark;

  /// Coral light - hover/glow states
  static const coralLight = Color(0xFFF59B6B);

  /// Coral dark - pressed states
  static const coralDark = coastalPoppyLight;

  /// Teal / sea glass - secondary brand color (ocean-inspired)
  static const teal = entrySeaGlass;

  /// Teal dark - secondary pressed states
  static const tealDark = Color(0xFF63B5B1);

  /// Legacy primary (alias to coral for compatibility)
  static const primary = coral;

  // ═══════════════════════════════════════════════════════════════════════════
  // TEXT COLORS
  // ═══════════════════════════════════════════════════════════════════════════

  /// Primary text - warm moonlight cream
  static const textPrimary = entryMoonlight;

  /// Secondary text - cool grey
  static const textSecondary = entryNightMuted;

  /// Muted text - subtle hints, placeholders
  static const textMuted = coastalNightMeta;

  /// Placeholder text inside form fields - hint text on compose surfaces.
  static const textPlaceholder = coastalNightMeta;

  /// Link text - sea glass accent
  static const textLink = teal;

  /// Metadata text - timestamps, kind labels and other small secondary copy.
  ///
  /// Passes >5:1 contrast on [background], so it is safe for text a reader
  /// needs.
  static const textMeta = coastalNightMeta;

  // ═══════════════════════════════════════════════════════════════════════════
  // UI ELEMENTS
  // ═══════════════════════════════════════════════════════════════════════════

  /// Border color - structural borders (inputs, link cards, buttons)
  static const border = entryNightRule;

  /// Border warm - soft hairline divider for repeating feed & comment rows
  static const borderWarm = coastalHairlineDark;

  /// Border focused - poppy accent
  static const borderFocused = coral;

  /// Border on input fields and dividers across the compose surfaces
  /// (create-post form, community picker).
  static const inputBorder = entryNightRule;

  /// Divider separating the tablet navigation rail from the page body.
  static const navDivider = coastalHairlineDark;

  /// Surface of an inset box quoting other content, such as a moderation log
  /// row's subject.
  static const insetSurface = coastalNightDeep;

  /// Border of an [insetSurface] box.
  static const insetBorder = coastalHairlineDark;

  /// Loading indicator
  static const loadingIndicator = entryNightRule;

  /// Gallery page-dot pill: a translucent dark grey that reads against both
  /// the page background and an image.
  static const mediaPill = Color(0xE6262626);

  /// Community name - moonlit gold in dark mode
  static const communityName = coastalMoonlitGold;

  // ═══════════════════════════════════════════════════════════════════════════
  // SEMANTIC COLORS
  // ═══════════════════════════════════════════════════════════════════════════

  /// Success green
  static const success = coastalSuccessDark;

  /// Warning orange (uses coral)
  static const warning = coralDark;

  /// Error red
  static const error = Color(0xFFEC7558);

  /// NSFW label amber - marking or unmarking content as NSFW.
  static const nsfwLabel = Color(0xFFE8B84A);

  /// The liked / upvoted vote state - the filled heart on a post or comment.
  ///
  /// Vermilion scarlet: vibrant and unmistakably red without clipping into
  /// neon magenta against the coastal palette.
  static const voteLiked = coastalVoteLikedDark;

  // ═══════════════════════════════════════════════════════════════════════════
  // BLUESKY
  // ═══════════════════════════════════════════════════════════════════════════

  // The Bluesky profile card in the import dialog copies the Bluesky app's
  // "dim" theme whatever the app theme is.

  /// Bluesky profile card surface (Bluesky dim background).
  static const blueskyCardBackground = Color(0xFF151D28);

  /// Bluesky profile card outline and its empty banner and avatar.
  static const blueskyCardBorder = Color(0xFF2C3A4E);

  /// Secondary text on the Bluesky profile card, such as the handle.
  static const blueskyCardMutedText = Color(0xFFABB8C9);

  /// Bluesky profile card placeholders and hover surface (Bluesky dim).
  static const blueskyCardHover = Color(0xFF1C2939);

  // ═══════════════════════════════════════════════════════════════════════════
  // BLUESKY IMPORT: COVES TARGET CARD
  // ═══════════════════════════════════════════════════════════════════════════

  // The hollow Coves card the Bluesky card is dragged onto, and the colours
  // the Bluesky card blends into on its way there. The dark shades follow
  // the web client's custom Coastal zinc scale, including its green tints.

  /// Coves card surface, light theme (slate-50).
  static const covesImportSurfaceLight = Color(0xFFF8FAFC);

  /// Coves card dashed outline at rest, light theme (slate-300).
  static const covesImportOutlineLight = Color(0xFFCBD5E1);

  /// Coves card ink, and its outline while the card is over it, light theme
  /// (slate-900).
  static const covesImportInkLight = Color(0xFF0F172A);

  /// Coves card muted text, light theme (slate-600).
  static const covesImportMutedLight = Color(0xFF475569);

  /// Coves card placeholders, light theme (slate-200).
  static const covesImportPlaceholderLight = Color(0xFFE2E8F0);

  /// Coves card surface, dark theme (zinc-900).
  static const covesImportSurfaceDark = entryNightField;

  /// Coves card dashed outline at rest, dark theme (zinc-700).
  static const covesImportOutlineDark = entryNightRule;

  /// Coves card ink, and its outline while the card is over it, dark theme
  /// (zinc-100).
  static const covesImportInkDark = entryMoonlight;

  /// Coves card muted text, dark theme (zinc-400).
  static const covesImportMutedDark = Color(0xFF8EAAA0);

  /// Coves card placeholders, dark theme (zinc-800).
  static const covesImportPlaceholderDark = Color(0xFF335550);

  /// Seat burst capsule outline (rose-500).
  static const seatBurstRose = Color(0xFFF43F5E);

  /// Seat burst dash fill (teal-500).
  static const seatBurstTeal = Color(0xFF14B8A6);

  /// Seat burst diamond outline (amber-500).
  static const seatBurstAmber = Color(0xFFF59E0B);

  // ═══════════════════════════════════════════════════════════════════════════
  // AVATAR FALLBACKS
  // ═══════════════════════════════════════════════════════════════════════════

  /// Palette used to tint an avatar that has no image, picked by name hash.
  ///
  /// Deliberately one list rather than six individually named tokens: the
  /// entries carry no role on their own - only "some stable color for this
  /// name" - so naming them individually could only name their hue, which
  /// this palette does not do.
  ///
  /// Treat this list as frozen. `DisplayUtils.getFallbackColor` indexes it by
  /// `name.hashCode.abs() % length`, so BOTH the order and the length are
  /// load-bearing: appending is not the safe operation it looks like, because
  /// it changes the modulus and repartitions every existing name onto a
  /// different color. Reordering, inserting, removing and appending are all
  /// equally destructive - any edit repaints the avatar of every account that
  /// has no image.
  // Pre-coastal coral and teal: white initials stay readable on them, and
  // existing fallback avatars keep their color.
  static const avatarFallbacks = [
    Color(0xFFFF8040),
    Color(0xFF63B5B1),
    Color(0xFF9B59B6),
    Color(0xFF3498DB),
    Color(0xFF27AE60),
    Color(0xFFE74C3C),
  ];

  // ═══════════════════════════════════════════════════════════════════════════
  // DECORATIVE
  // ═══════════════════════════════════════════════════════════════════════════

  /// Floating bubble gradient start
  static const bubbleGradientStart = Color(0x26F08C59); // coral @ ~15%

  /// Floating bubble gradient end
  static const bubbleGradientEnd = Color(0x2663B5B1); // teal @ ~15%

  /// Ocean gradient overlay
  static const oceanGradient = Color(0x4063B5B1); // teal @ ~25%
}
