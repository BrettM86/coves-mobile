import 'package:coves_flutter/widgets/turnstile_challenge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
