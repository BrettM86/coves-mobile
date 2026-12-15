import 'package:coves_flutter/constants/app_colors.dart';
import 'package:coves_flutter/main.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/community_guidelines_provider.dart';
import 'package:coves_flutter/providers/display_preferences_provider.dart';
import 'package:coves_flutter/providers/eula_provider.dart';
import 'package:coves_flutter/providers/multi_feed_provider.dart';
import 'package:coves_flutter/providers/sign_in_progress_tracker.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:coves_flutter/utils/pending_link_destination.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers/fake_providers.dart' show unchangingSessionKey;

// Fakes mirror test/widget_test.dart: the gates report accepted so the router
// doesn't redirect to /eula before MaterialApp settles.
class FakeAuthProvider extends AuthProvider {
  @override
  bool get isAuthenticated => false;

  @override
  bool get isLoading => false;
}

class FakeEulaProvider extends EulaProvider {
  @override
  bool get hasAccepted => true;

  @override
  bool get isLoading => false;
}

class FakeGuidelinesProvider extends CommunityGuidelinesProvider {
  @override
  bool get hasAccepted => true;

  @override
  bool get isLoading => false;
}

void main() {
  // `testWidgets`, never a plain `test`: AppTheme.dark pulls fonts through
  // google_fonts, whose loader only stays inert inside the fake-async zone.
  testWidgets('CovesApp themes its MaterialApp from the palette', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    SharedPreferences.setMockInitialValues({});
    final authProvider = FakeAuthProvider();
    final display = DisplayPreferencesProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
          ChangeNotifierProvider<EulaProvider>(
            create: (_) => FakeEulaProvider(),
          ),
          ChangeNotifierProvider<CommunityGuidelinesProvider>(
            create: (_) => FakeGuidelinesProvider(),
          ),
          Provider<PendingLinkDestination>(
            create: (_) => PendingLinkDestination(),
          ),
          ChangeNotifierProvider<SignInProgressTracker>(
            create: (_) => SignInProgressTracker(),
          ),
          Provider<CovesApiService>(
            create: (_) => CovesApiService(
              sessionKeyOf: () => null,
              tokenGetter: () async => null,
            ),
            dispose: (_, service) => service.dispose(),
          ),
          ChangeNotifierProvider(
            create: (context) => MultiFeedProvider(
              authProvider,
              apiService: context.read<CovesApiService>(),
              postChangeBroadcast: PostChangeBroadcast(),
              sessionKeyOf: unchangingSessionKey,
            ),
          ),
          ChangeNotifierProvider<DisplayPreferencesProvider>.value(
            value: display,
          ),
        ],
        child: const CovesApp(),
      ),
    );

    await tester.pumpAndSettle();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final theme = app.theme;
    expect(theme, isNotNull, reason: 'CovesApp must supply a theme');

    // Asserted on observable roles rather than on identity with
    // `AppTheme.dark`, so the contract is "the running app is themed from the
    // palette" rather than "one particular object was passed".
    //
    // These roles discriminate: seeding from the same coral does NOT
    // reproduce the palette. `ColorScheme.fromSeed(seedColor:
    // AppColors.primary, brightness: Brightness.dark)` yields a desaturated
    // tonal derivative for `primary`, and a warm near-black for the derived
    // scaffold background - neither matches the token it was seeded from.
    expect(theme!.colorScheme.brightness, Brightness.light);
    expect(theme.colorScheme.primary, AppColors.coastalPoppyLight);
    expect(theme.scaffoldBackgroundColor, AppColors.entryPaper);

    expect(app.darkTheme?.colorScheme.brightness, Brightness.dark);
    expect(app.darkTheme?.colorScheme.primary, AppColors.coral);
    expect(app.darkTheme?.scaffoldBackgroundColor, AppColors.background);
    expect(app.themeMode, ThemeMode.system);
    final dark = SystemChrome.latestStyle!;
    expect(dark.systemNavigationBarColor, AppColors.background);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);

    // A new mode reaches MaterialApp without replacing the router, which
    // would drop the navigation stack (Settings, where the mode is chosen).
    final routerConfig = app.routerConfig;
    await display.setThemeMode(ThemeMode.light);
    await tester.pumpAndSettle();
    final rebuilt = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(rebuilt.themeMode, ThemeMode.light);
    expect(rebuilt.routerConfig, same(routerConfig));
    final light = SystemChrome.latestStyle!;
    expect(light.systemNavigationBarColor, AppColors.entryPaper);
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);
  });
}
