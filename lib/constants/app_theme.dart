import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/coves_palette.dart';
import '../widgets/icons/back_icon.dart';
import 'app_colors.dart';
import 'app_typography.dart';

/// Application theme
///
/// Single source of truth for the light (Coastal Paper) and dark (Coastal
/// Night) [ThemeData] configurations, wiring `CovesPalette`, `AppColors`, and
/// `AppTypography` into Material 3.
class AppTheme {
  // Private constructor to prevent instantiation
  AppTheme._();

  /// The Android navigation bar style for dark mode (also kept for callers
  /// such as the zoomed image viewer that restore dark chrome).
  static const SystemUiOverlayStyle navigationBarStyle = SystemUiOverlayStyle(
    systemNavigationBarColor: AppColors.entryNight,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: true,
  );

  /// The Android navigation bar alone for [brightness], leaving the status
  /// bar as is.
  static SystemUiOverlayStyle navigationBarStyleFor(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return navigationBarStyle;
    }
    return SystemUiOverlayStyle(
      systemNavigationBarColor: CovesPalette.light.canvas,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarContrastEnforced: true,
    );
  }

  /// System bar styling matching [brightness] (status + Android nav bar).
  static SystemUiOverlayStyle systemUiOverlayStyleFor(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final palette = isDark ? CovesPalette.dark : CovesPalette.light;
    return (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
        .copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: palette.canvas,
          systemNavigationBarIconBrightness: isDark
              ? Brightness.light
              : Brightness.dark,
          systemNavigationBarContrastEnforced: true,
        );
  }

  static const ColorScheme _lightColorScheme = ColorScheme(
    brightness: Brightness.light,
    primary: AppColors.coastalPoppyLight,
    onPrimary: AppColors.entryPaper,
    secondary: AppColors.coastalTealLight,
    onSecondary: AppColors.entryPaper,
    error: AppColors.entryError,
    onError: AppColors.entryPaper,
    surface: AppColors.entryField,
    onSurface: AppColors.entryInk,
    outline: AppColors.entryRule,
    outlineVariant: AppColors.coastalHairlineLight,
    onSurfaceVariant: AppColors.entryMuted,
  );

  /// Dark color roles, mapped by hand onto the Coastal Night palette.
  ///
  /// Deliberately NOT `ColorScheme.fromSeed`: seeding derives a tonal palette
  /// whose colors are desaturated relatives of the seed and match nothing in
  /// the palette.
  static const ColorScheme _darkColorScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: AppColors.coral,
    onPrimary: AppColors.entryNight,
    secondary: AppColors.teal,
    onSecondary: AppColors.entryNight,
    error: AppColors.error,
    onError: AppColors.entryNight,
    surface: AppColors.backgroundSecondary,
    onSurface: AppColors.textPrimary,
    outline: AppColors.border,
    outlineVariant: AppColors.borderWarm,
    onSurfaceVariant: AppColors.textSecondary,
  );

  /// Setting IconButton.color directly recreates a Material press overlay.
  static ButtonStyle iconButtonStyle([Color? color]) => IconButton.styleFrom(
    foregroundColor: color,
    highlightColor: Colors.transparent,
  );

  static ThemeData _buildTheme({
    required Brightness brightness,
    required ColorScheme colorScheme,
    required CovesPalette palette,
  }) {
    final controlOverlay = WidgetStateProperty.resolveWith<Color?>(
      (states) =>
          states.contains(WidgetState.pressed) ? Colors.transparent : null,
    );
    return ThemeData(
      useMaterial3: true,
      // Keep cards and bare actions still. Buttons supply their own pressed
      // tint, and keyboard focus and pointer hover keep their normal colors.
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      iconButtonTheme: IconButtonThemeData(style: iconButtonStyle()),
      radioTheme: RadioThemeData(overlayColor: controlOverlay),
      switchTheme: SwitchThemeData(overlayColor: controlOverlay),
      brightness: brightness,
      colorScheme: colorScheme,
      extensions: <ThemeExtension<dynamic>>[palette],
      // Named twice on purpose so both `textTheme` and derived ThemeData
      // styles (`primaryTextTheme`, etc.) follow `AppTypography.fontFamily`.
      // ignore: avoid_redundant_argument_values
      fontFamily: AppTypography.fontFamily,
      textTheme: AppTypography.textThemeFor(brightness, palette.textPrimary),
      // Pinning iconTheme to the palette's warm ink keeps icons at the same
      // temperature as body text rather than plain white/black.
      iconTheme: IconThemeData(color: palette.textPrimary),
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (context) => const BackIcon(),
      ),
      scaffoldBackgroundColor: palette.canvas,
      dividerColor: palette.hairline,
      dividerTheme: DividerThemeData(color: palette.hairline, thickness: 1),
      appBarTheme: AppBarTheme(
        // Transparent sliver bars otherwise infer white icons in both themes.
        systemOverlayStyle: systemUiOverlayStyleFor(brightness),
        backgroundColor: palette.canvas,
        foregroundColor: palette.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        // Inherit the palette ink. Passing a color here makes AppBar
        // regenerate a pressed overlay over the entire icon button.
        iconTheme: const IconThemeData(),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(palette.surface),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(3),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: palette.hairline),
            ),
          ),
        ),
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: MenuItemButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          textStyle: const TextStyle(fontSize: 15),
          foregroundColor: palette.textPrimary,
          iconSize: 20,
        ),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titleTextStyle: AppTypography.overlayTitle.copyWith(
          color: palette.textPrimary,
        ),
        contentTextStyle: TextStyle(
          fontSize: 16,
          height: 1.4,
          color: palette.textSecondary,
        ),
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surface,
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.all(16),
        elevation: 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: palette.hairline),
        ),
        contentTextStyle: TextStyle(
          color: palette.textPrimary,
          fontSize: 14,
          height: 20 / 14,
          fontWeight: FontWeight.w500,
        ),
        // Pinned: the default reads the unpinned inversePrimary, which
        // resolves to onPrimary and vanishes on this surface.
        actionTextColor: palette.primary,
        closeIconColor: palette.textSecondary,
      ),
    );
  }

  /// The app's light theme (Coastal Paper).
  static ThemeData get light => _buildTheme(
    brightness: Brightness.light,
    colorScheme: _lightColorScheme,
    palette: CovesPalette.light,
  );

  /// The app's dark theme (Coastal Night).
  static ThemeData get dark => _buildTheme(
    brightness: Brightness.dark,
    colorScheme: _darkColorScheme,
    palette: CovesPalette.dark,
  );
}
