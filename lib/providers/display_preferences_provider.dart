import 'package:flutter/material.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device-local display settings, saved with shared_preferences.
class DisplayPreferencesProvider with ChangeNotifier {
  static const String showSoftwareLogosKey = 'show_software_logos';
  static const String themeModeKey = 'theme_mode';

  bool _showSoftwareLogos = true;
  // Dark until every screen has a light-mode palette; users can still pick
  // System or Light in Settings.
  ThemeMode _themeMode = ThemeMode.dark;

  /// Whether Lemmy and PieFed logos show next to bridged communities.
  bool get showSoftwareLogos => _showSoftwareLogos;

  /// Active app appearance mode (system, light, or dark).
  ThemeMode get themeMode => _themeMode;

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    // A value of another type (never written by this app) keeps the default
    // instead of failing startup.
    final stored = prefs.get(showSoftwareLogosKey);
    _showSoftwareLogos = stored is! bool || stored;

    final storedTheme = prefs.get(themeModeKey);
    _themeMode = _parseThemeMode(storedTheme);
    notifyListeners();
  }

  static ThemeMode _parseThemeMode(Object? raw) {
    return switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
  }

  static String _serializeThemeMode(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
  }

  /// Updates the app theme mode at once; a failed save keeps it for this run.
  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode) {
      return;
    }
    _themeMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setString(
        themeModeKey,
        _serializeThemeMode(mode),
      );
      if (!saved) {
        await Sentry.captureMessage(
          'theme_mode save returned false',
          level: SentryLevel.warning,
          withScope: (scope) {
            scope.setTag('phase', 'display_preferences_save');
          },
        );
      }
    } on Exception catch (error, stackTrace) {
      await Sentry.captureException(
        error,
        stackTrace: stackTrace,
        withScope: (scope) {
          scope.setTag('phase', 'display_preferences_save');
        },
      );
    }
  }

  /// Applies [value] at once; a failed save keeps it for this run only.
  // Positional so it tears off as a Switch's onChanged.
  // ignore: avoid_positional_boolean_parameters
  Future<void> setShowSoftwareLogos(bool value) async {
    if (value == _showSoftwareLogos) {
      return;
    }
    _showSoftwareLogos = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setBool(showSoftwareLogosKey, value);
      if (!saved) {
        await Sentry.captureMessage(
          'show_software_logos save returned false',
          level: SentryLevel.warning,
          withScope: (scope) {
            scope.setTag('phase', 'display_preferences_save');
          },
        );
      }
    } on Exception catch (error, stackTrace) {
      await Sentry.captureException(
        error,
        stackTrace: stackTrace,
        withScope: (scope) {
          scope.setTag('phase', 'display_preferences_save');
        },
      );
    }
  }
}
