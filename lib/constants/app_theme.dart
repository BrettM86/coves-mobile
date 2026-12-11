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

  static ThemeData _buildTheme({
    required Brightness brightness,
    required ColorScheme colorScheme,
    required CovesPalette palette,
  }) {
    return ThemeData(
      useMaterial3: true,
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
        backgroundColor: palette.canvas,
        foregroundColor: palette.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: palette.textPrimary),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surface,
        contentTextStyle: TextStyle(color: palette.textPrimary),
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
