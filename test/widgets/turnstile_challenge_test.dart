import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/widgets/turnstile_challenge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../test_helpers/fake_webview_platform.dart';

// The real WebViewTurnstileChallenge against a fake WebView platform: it
// loads the backend's Turnstile page, hands the token posted on the
// 'Turnstile' JavaScript channel to onToken, reports a main-frame load
// failure through onError, and keeps navigation on the page and Cloudflare.

// Host tests resolve EnvironmentConfig.test, whose apiUrl is
// http://127.0.0.1:1.
const _pageUrl = 'http://127.0.0.1:1/m/turnstile.html';

/// Pumps the challenge and returns what it reported.
Future<({List<String> tokens, List<String> errors, List<String> expiries})>
_pumpChallenge(WidgetTester tester) async {
  final tokens = <String>[];
  final errors = <String>[];
  final expiries = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: const WebViewTurnstileChallenge().build(
          onToken: tokens.add,
          onError: () => errors.add('error'),
          onExpired: () => expiries.add('expired'),
        ),
      ),
    ),
  );
  await tester.pump();
  return (tokens: tokens, errors: errors, expiries: expiries);
}

void main() {
  late FakeWebViewPlatform platform;

  setUp(() {
    platform = installFakeWebViewPlatform();
  });

  /// The single controller the challenge created.
  FakeWebViewController onlyController() {
    expect(
      platform.controllers,
      hasLength(1),
      reason: 'the challenge must create one WebView controller',
    );
    return platform.controllers.single;
  }

  /// The navigation delegate the challenge set on its controller.
  FakeNavigationDelegate delegateOf(FakeWebViewController controller) {
    final delegate = controller.navigationDelegate;
    expect(
      delegate,
      isNotNull,
      reason: 'the challenge must set a navigation delegate',
    );
    return delegate!;
  }

  testWidgets('B14 loads the Turnstile page on the API origin with '
      'JavaScript unrestricted and renders the WebView', (tester) async {
    await _pumpChallenge(tester);

    final controller = onlyController();
    expect(controller.loadedRequests.map((request) => request.uri.toString()), [
      _pageUrl,
    ]);
    expect(controller.javaScriptModes, [JavaScriptMode.unrestricted]);
    expect(
      controller.userAgents,
      isEmpty,
      reason: 'Cloudflare asks for the user agent to stay unchanged',
    );
    expect(platform.widgets, isNotEmpty);
  });

  testWidgets('B14 a message on the Turnstile channel is the token', (
    tester,
  ) async {
    final reported = await _pumpChallenge(tester);

    onlyController().postMessage('Turnstile', 'tok-from-page');
    await tester.pump();

    expect(reported.tokens, ['tok-from-page']);
    expect(reported.errors, isEmpty);
  });

  testWidgets('AP1 the page sentinels: "expired" calls onExpired, "error" '
      'calls onError, anything else is a token', (tester) async {
    final reported = await _pumpChallenge(tester);
    final controller = onlyController();

    for (final message in ['expired', 'error', 'tok-after-sentinels']) {
      controller.postMessage('Turnstile', message);
      await tester.pump();
    }

    expect(reported.expiries, ['expired']);
    expect(reported.errors, ['error']);
    expect(reported.tokens, ['tok-after-sentinels']);
  });

  testWidgets('B14 a main-frame HTTP error on the page calls onError', (
    tester,
  ) async {
    final reported = await _pumpChallenge(tester);
    final delegate = delegateOf(onlyController());
    expect(delegate.onHttpError, isNotNull);

    delegate.onHttpError!(
      HttpResponseError(
        request: WebResourceRequest(uri: Uri.parse(_pageUrl)),
        response: WebResourceResponse(
          uri: Uri.parse(_pageUrl),
          statusCode: 503,
        ),
      ),
    );
    await tester.pump();

    expect(reported.errors, ['error']);
    expect(reported.tokens, isEmpty);
  });

  testWidgets('F1 an HTTP error with no request and no response URI (how '
      'iOS reports a main-frame HTTP error) calls onError', (tester) async {
    final reported = await _pumpChallenge(tester);
    final delegate = delegateOf(onlyController());
    expect(delegate.onHttpError, isNotNull);

    delegate.onHttpError!(
      const HttpResponseError(
        response: WebResourceResponse(uri: null, statusCode: 503),
      ),
    );
    await tester.pump();

    expect(reported.errors, ['error']);
  });

  testWidgets('F2 the Turnstile script failing to load calls onError; other '
      'subresource errors and HTTP errors elsewhere on Cloudflare do not', (
    tester,
  ) async {
    final observed = <(String, int)>[];
    final reported = await _pumpChallenge(tester);
    final delegate = delegateOf(onlyController());

    var before = reported.errors.length;
    delegate.onWebResourceError!(
      const WebResourceError(
        errorCode: -2,
        description: 'net::ERR_NAME_NOT_RESOLVED',
        isForMainFrame: false,
        url: 'https://challenges.cloudflare.com/turnstile/v0/api.js',
      ),
    );
    await tester.pump();
    observed.add(('script load error', reported.errors.length - before));

    before = reported.errors.length;
    delegate.onWebResourceError!(
      const WebResourceError(
        errorCode: -2,
        description: 'net::ERR_NAME_NOT_RESOLVED',
        isForMainFrame: false,
        url: 'http://127.0.0.1:1/favicon.ico',
      ),
    );
    await tester.pump();
    observed.add(('other subresource error', reported.errors.length - before));

    before = reported.errors.length;
    delegate.onHttpError!(
      HttpResponseError(
        request: WebResourceRequest(
          uri: Uri.parse(
            'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b',
          ),
        ),
        response: WebResourceResponse(
          uri: Uri.parse(
            'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b',
          ),
          statusCode: 404,
        ),
      ),
    );
    await tester.pump();
    observed.add((
      'HTTP error on another Cloudflare URL',
      reported.errors.length - before,
    ));

    expect(observed, [
      ('script load error', 1),
      ('other subresource error', 0),
      ('HTTP error on another Cloudflare URL', 0),
    ]);
  });

  testWidgets('B14 a main-frame resource error calls onError', (tester) async {
    final reported = await _pumpChallenge(tester);
    final delegate = delegateOf(onlyController());
    expect(delegate.onWebResourceError, isNotNull);

    delegate.onWebResourceError!(
      const WebResourceError(
        errorCode: -2,
        description: 'net::ERR_NAME_NOT_RESOLVED',
        isForMainFrame: true,
        url: _pageUrl,
      ),
    );
    await tester.pump();

    expect(reported.errors, ['error']);
  });

  testWidgets('B14 navigation requests are filtered by '
      'isAllowedTurnstileNavigation', (tester) async {
    await _pumpChallenge(tester);
    final delegate = delegateOf(onlyController());
    expect(delegate.onNavigationRequest, isNotNull);

    final decisions = <String, NavigationDecision>{};
    for (final url in [
      _pageUrl,
      'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b',
      'https://evil.test/phish',
    ]) {
      decisions[url] = await delegate.onNavigationRequest!(
        NavigationRequest(url: url, isMainFrame: true),
      );
    }

    expect(decisions, {
      _pageUrl: NavigationDecision.navigate,
      'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b':
          NavigationDecision.navigate,
      'https://evil.test/phish': NavigationDecision.prevent,
    });
  });
}
