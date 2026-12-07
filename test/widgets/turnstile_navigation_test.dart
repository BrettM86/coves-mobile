import 'package:coves_flutter/widgets/turnstile_challenge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/fake_web_auth_platform.dart';

void main() {
  group('Turnstile browser fallback', () {
    test('AP2 turnstileRedirectUri points the browser page at the app '
        'callback with the state', () {
      final uri = turnstileRedirectUri(
        'http://localhost:8080',
        state: 'abcdefghijklmnop',
      );

      expect(
        (uri.scheme, uri.host, uri.port, uri.path),
        ('http', 'localhost', 8080, '/m/turnstile-redirect'),
      );
      expect(uri.queryParameters, {
        'redirect_uri': 'social.coves:/callback',
        'state': 'abcdefghijklmnop',
      });
      expect(
        uri.toString(),
        'http://localhost:8080/m/turnstile-redirect'
        '?redirect_uri=social.coves%3A%2Fcallback&state=abcdefghijklmnop',
      );
    });

    test('AP2 turnstileTokenFromCallback returns the token only for the '
        'matching state and a non-empty token', () {
      const state = 'abcdefghijklmnop';
      final callbacks = [
        'social.coves:/callback?turnstileToken=tok-browser&state=$state',
        'social.coves:/callback?turnstileToken=tok-browser&state=ponmlkjihgfedcba',
        'social.coves:/callback?state=$state',
        'social.coves:/callback?turnstileToken=&state=$state',
        'social.coves:/callback?turnstileToken=tok-browser',
      ];

      expect(
        [
          for (final callback in callbacks)
            turnstileTokenFromCallback(callback, state: state),
        ],
        ['tok-browser', null, null, null, null],
      );
    });

    test('AF2 turnstileTokenFromCallback returns null, without throwing, for '
        'malformed percent-encoding and for an empty expected state', () {
      expect(
        [
          turnstileTokenFromCallback(
            'social.coves:/callback?turnstileToken=tok-browser&state=%E0%A4%A',
            state: 's',
          ),
          turnstileTokenFromCallback(
            'social.coves:/callback?turnstileToken=tok-browser&state=',
            state: '',
          ),
          turnstileTokenFromCallback(
            'social.coves:/callback?turnstileToken=tok-browser',
            state: '',
          ),
        ],
        [null, null, null],
      );
    });
  });

  group('WebViewTurnstileChallenge.solveInBrowser', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    late FakeWebAuthPlatform platform;

    setUp(() {
      platform = installFakeWebAuthPlatform();
    });

    /// Starts a browser solve and returns it with the state it sent.
    Future<({Future<String?> result, String state})> startSolve() async {
      final result = const WebViewTurnstileChallenge().solveInBrowser();
      await pumpEventQueue();
      expect(platform.requests, hasLength(1));
      final state = Uri.parse(platform.requests.single.url)
          .queryParameters['state'];
      expect(state, isNotNull);
      return (result: result, state: state!);
    }

    test('AP2 opens the redirect page with the app callback and a fresh '
        'state, and returns the token from the matching callback', () async {
      final solve = await startSolve();
      final request = platform.requests.single;
      final uri = Uri.parse(request.url);

      expect(
        (
          uri.path,
          uri.queryParameters['redirect_uri'],
          RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(solve.state),
          request.callbackUrlScheme,
        ),
        (
          '/m/turnstile-redirect',
          'social.coves:/callback',
          true,
          'social.coves',
        ),
      );

      platform.complete(
        'social.coves:/callback?turnstileToken=tok&state=${solve.state}',
      );

      expect(await solve.result, 'tok');
    });

    test('AP2 a callback with a different state throws instead of returning '
        'a token', () async {
      final solve = await startSolve();

      platform.complete(
        'social.coves:/callback?turnstileToken=tok&state='
        'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await expectLater(solve.result, throwsA(anything));
    });

    test('AP2 closing the browser (CANCELED) returns null', () async {
      final solve = await startSolve();

      platform.fail(PlatformException(code: 'CANCELED'));

      expect(await solve.result, isNull);
    });

    test('AF5 opens the browser with the sign-in session options '
        '(ephemeral)', () async {
      final solve = await startSolve();

      expect(platform.requests.single.options['preferEphemeral'], isTrue);

      platform.fail(PlatformException(code: 'CANCELED'));
      await solve.result;
    });

    test('AF5 a browser failure other than CANCELED is rethrown', () async {
      final solve = await startSolve();

      platform.fail(PlatformException(code: 'FAILED'));

      await expectLater(
        solve.result,
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'FAILED',
          ),
        ),
      );
    });
  });

  group('Turnstile navigation filter', () {
    test('B7 turnstilePageUri appends the page path to the API URL', () {
      expect(
        turnstilePageUri('http://localhost:8080').toString(),
        'http://localhost:8080/m/turnstile.html',
      );
    });

    test('B7 allows the page, Cloudflare challenges over https and about '
        'pages, and refuses everything else', () {
      final pageUri = Uri.parse('http://localhost:8080/m/turnstile.html');
      final urls = [
        'http://localhost:8080/m/turnstile.html',
        'https://challenges.cloudflare.com/turnstile/v0/api.js',
        'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b/0',
        'about:blank',
        'about:srcdoc',
        'https://evil.test/m/turnstile.html',
        'http://challenges.cloudflare.com/turnstile/v0/api.js',
        'https://challenges.cloudflare.com.evil.test/turnstile/v0/api.js',
        'http://localhost:9090/m/turnstile.html',
        'http://localhost:8080/m/other.html',
      ];

      expect(
        [
          for (final url in urls)
            (url, isAllowedTurnstileNavigation(url, pageUri: pageUri)),
        ],
        [
          ('http://localhost:8080/m/turnstile.html', true),
          ('https://challenges.cloudflare.com/turnstile/v0/api.js', true),
          (
            'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b/0',
            true,
          ),
          ('about:blank', true),
          ('about:srcdoc', true),
          ('https://evil.test/m/turnstile.html', false),
          ('http://challenges.cloudflare.com/turnstile/v0/api.js', false),
          (
            'https://challenges.cloudflare.com.evil.test/turnstile/v0/api.js',
            false,
          ),
          ('http://localhost:9090/m/turnstile.html', false),
          ('http://localhost:8080/m/other.html', false),
        ],
      );
    });
  });
}
