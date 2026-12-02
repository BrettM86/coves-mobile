import 'dart:async';

import 'package:coves_flutter/models/notification_preferences.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../test_helpers/mock_url_launcher_platform.dart';
import '../test_helpers/settings_screen_harness.dart';

// Signed-in Settings has a "Delete account" row that opens the web client's
// delete-account page in the external browser, whatever state the
// notification preferences are in. Signed out, there is no row.

void main() {
  late MockUrlLauncherPlatform launcher;

  setUp(() {
    final previous = UrlLauncherPlatform.instance;
    launcher = MockUrlLauncherPlatform();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previous);
  });

  for (final (state, stubLoad) in <(String, void Function(SettingsHarness))>[
    (
      'loaded',
      (harness) => when(harness.api.getNotificationPreferences()).thenAnswer(
        (_) async => const NotificationPreferences(
          postReply: true,
          commentReply: true,
          mention: true,
          upvote: true,
        ),
      ),
    ),
    (
      'loading',
      (harness) =>
          when(harness.api.getNotificationPreferences())
              .thenAnswer((_) => Completer<NotificationPreferences>().future),
    ),
    (
      'failed to load',
      (harness) => when(harness.api.getNotificationPreferences())
          .thenAnswer((_) async => throw ServerException('Server unavailable')),
    ),
  ]) {
    testWidgets('given signed in with notification preferences $state, when '
        'Delete account is tapped, then the delete-account page opens', (
      tester,
    ) async {
      final harness = SettingsHarness();
      stubLoad(harness);
      try {
        await harness.pump(tester);
        await tester.pump(const Duration(milliseconds: 100));

        final deleteAccount = find.text('Delete account');
        expect(deleteAccount, findsOneWidget);
        await tester.ensureVisible(deleteAccount);
        await tester.tap(deleteAccount);
        await tester.pump();

        expect(launcher.launchedUrls, ['https://coves.social/delete-account']);
      } finally {
        await harness.dispose(tester);
      }
    });
  }

  testWidgets('given signed out, Settings shows no Delete account row', (
    tester,
  ) async {
    final harness = SettingsHarness(signedInDid: null);
    try {
      await harness.pump(tester);
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Delete account'), findsNothing);
    } finally {
      await harness.dispose(tester);
    }
  });
}
