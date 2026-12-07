import 'dart:convert';

import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/screens/landing_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../test_helpers/link_delivery.dart';
import '../test_helpers/mock_url_launcher_platform.dart';
import '../test_helpers/notifications_shell_harness.dart';

// A claimed but unsupported https path (Android cannot exclude
// /c/<x>/settings from the App Links claim below API 35; iOS `*` matches
// deeper paths) routes to /feed, then opens the page in the browser by a
// launch that cannot resolve back to the app.
//
// Contract with the native side:
// - Android: MethodChannel `social.coves/browser`, method `openInBrowser`,
//   arguments `{'url': <url>}`. The Kotlin handler starts an ACTION_VIEW
//   intent targeted at a browser package other than the app. url_launcher
//   is never used for the fallback on Android: its intent can resolve back
//   to the app's own https claim.
// - iOS: the existing url_launcher.
//
// The URL is rebuilt from the configured web origin (the test environment's
// `https://coves.social`) and the validated path; the incoming query and
// fragment are dropped.

const _browserChannel = MethodChannel('social.coves/browser');
const _unopenableMessage = "This link can't be opened in the app";

/// Records calls on the Android browser channel; [fail] makes every call
/// throw [PlatformException] as a failed native launch does.
class _BrowserChannelFake {
  _BrowserChannelFake(WidgetTester tester, {this.fail = false}) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _browserChannel,
      (call) async {
        calls.add(call);
        if (fail) {
          throw PlatformException(code: 'no_browser');
        }
        return true;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _browserChannel,
        null,
      ),
    );
  }

  final bool fail;
  final calls = <MethodCall>[];
}

MockUrlLauncherPlatform _installUrlLauncher() {
  final previous = UrlLauncherPlatform.instance;
  final launcher = MockUrlLauncherPlatform();
  UrlLauncherPlatform.instance = launcher;
  addTearDown(() => UrlLauncherPlatform.instance = previous);
  return launcher;
}

/// Delivers [uri] cold (the initial route) or warm (pushRouteInformation)
/// to the release router; both pump the router's frames, which lets the
/// fallback's async launch run.
Future<NotificationsRouterHarness> _deliver(
  WidgetTester tester,
  String uri,
  LinkDelivery delivery,
) async {
  // The router reads the initial route when the harness builds it.
  if (delivery == LinkDelivery.cold) {
    setColdLink(tester, uri);
  }
  final harness = NotificationsRouterHarness(allowExternalRawRoutes: false)
    ..stubSettings();
  stubLinkTargets(harness.shell.api);
  addTearDown(() => harness.dispose(tester));
  switch (delivery) {
    case LinkDelivery.cold:
      await harness.mount(tester, keepInitialLocation: true);
    case LinkDelivery.warm:
      await harness.mount(tester);
      await deliverWarmLink(tester, uri);
  }
  return harness;
}

String _path(NotificationsRouterHarness harness) =>
    harness.router.routerDelegate.currentConfiguration.uri.path;

void _expectOnFeed(NotificationsRouterHarness harness) {
  expect(find.byType(LandingScreen), findsNothing);
  expect(find.byType(MainShellScreen), findsOneWidget);
  expect(_path(harness), '/feed');
}

void main() {
  group('Android: an unsupported claimed https path', () {
    const rows = [
      (
        uri: 'https://coves.social/c/x/settings',
        opens: 'https://coves.social/c/x/settings',
      ),
      (
        uri: 'https://coves.social/profile/settings?tab=blocks#top',
        opens: 'https://coves.social/profile/settings',
      ),
      (
        uri: 'https://coves.social/u/alice.coves.social/rss?utm_source=x',
        opens: 'https://coves.social/u/alice.coves.social/rss',
      ),
    ];
    for (final row in rows) {
      for (final delivery in LinkDelivery.values) {
        testWidgets('${row.uri} (${delivery.name}) lands on /feed and asks the '
            'browser channel once for ${row.opens}', (tester) async {
          final channel = _BrowserChannelFake(tester);
          final urlLauncher = _installUrlLauncher();

          final harness = await _deliver(tester, row.uri, delivery);

          _expectOnFeed(harness);
          expect(channel.calls, hasLength(1));
          expect(channel.calls.single.method, 'openInBrowser');
          expect(channel.calls.single.arguments, {'url': row.opens});
          expect(urlLauncher.launchedUrls, isEmpty);
          expect(find.text(_unopenableMessage), findsNothing);
        }, variant: TargetPlatformVariant.only(TargetPlatform.android));
      }
    }

    testWidgets(
      'a failed browser launch leaves the user on /feed and is not retried',
      (tester) async {
        final channel = _BrowserChannelFake(tester, fail: true);
        final urlLauncher = _installUrlLauncher();

        final harness = await _deliver(
          tester,
          'https://coves.social/c/x/settings',
          LinkDelivery.warm,
        );
        await holdRouterFrames(tester);
        await tester.pump(const Duration(seconds: 5));

        expect(tester.takeException(), isNull);
        _expectOnFeed(harness);
        expect(channel.calls, hasLength(1));
        expect(channel.calls.single.method, 'openInBrowser');
        // url_launcher's Android intent can resolve back to the app.
        expect(urlLauncher.launchedUrls, isEmpty);
        expect(find.text(_unopenableMessage), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'reports one Sentry event by its path template, not the raw segments',
      (tester) async {
        _BrowserChannelFake(tester);
        _installUrlLauncher();
        final captured = await recordSentryEvents(tester);

        await _deliver(
          tester,
          'https://coves.social/c/secretname/settings',
          LinkDelivery.warm,
        );

        expect(captured, hasLength(1));
        expect(captured.single.message!.formatted, contains('/c/*'));
        final serialized = jsonEncode(captured.single.toJson());
        for (final raw in ['secretname', 'settings']) {
          expect(serialized, isNot(contains(raw)));
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  });

  testWidgets(
    'iOS: an unsupported claimed https path lands on /feed and launches '
    'the rebuilt URL once through url_launcher',
    (tester) async {
      final channel = _BrowserChannelFake(tester);
      final urlLauncher = _installUrlLauncher();

      final harness = await _deliver(
        tester,
        'https://coves.social/c/x/settings?ref=share',
        LinkDelivery.cold,
      );

      _expectOnFeed(harness);
      expect(urlLauncher.launchedUrls, ['https://coves.social/c/x/settings']);
      // SFSafariViewController doesn't hand universal links to the app.
      expect(urlLauncher.lastLaunchMode, PreferredLaunchMode.inAppBrowserView);
      expect(channel.calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  // Guards for the branch this chunk changes: only a validated, supported
  // origin path is ever handed to a browser.
  group('links that never open the browser', () {
    const rows = [
      (
        description: 'unsupported custom-scheme link keeps the message',
        uri: 'social.coves:/c/secretname/settings',
      ),
      (
        description: 'malformed https segment',
        uri: 'https://coves.social/c/a%2Fb/settings',
      ),
    ];
    for (final row in rows) {
      for (final delivery in LinkDelivery.values) {
        testWidgets('${row.description}: ${row.uri} (${delivery.name})', (
          tester,
        ) async {
          final channel = _BrowserChannelFake(tester);
          final urlLauncher = _installUrlLauncher();

          final harness = await _deliver(tester, row.uri, delivery);

          _expectOnFeed(harness);
          expect(find.text(_unopenableMessage), findsOneWidget);
          expect(channel.calls, isEmpty);
          expect(urlLauncher.launchedUrls, isEmpty);
        }, variant: TargetPlatformVariant.only(TargetPlatform.android));
      }
    }
  });
}
