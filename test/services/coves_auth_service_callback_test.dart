import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/sign_in_exchange_harness.dart';

/// Callbacks that carry the matching app state but are not a code: the
/// error and malformed-input handling of `authenticate()`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  tearDown(CovesAuthService.resetInstance);

  group('CovesAuthService.authenticate() callback handling', () {
    test('throws a descriptive Exception on other server errors', () async {
      final h = SignInExchangeHarness();

      final error = await h.authenticateWithUrl(
        (state) => 'social.coves:/callback?state=$state&error=server_error',
      );

      expect(
        error,
        predicate(
          (e) =>
              e is Exception &&
              e is! SignInCancelledException &&
              e.toString().contains('server_error'),
        ),
      );
    });

    test('malformed percent-encoding (code=%ZZ) throws FormatException, '
        'not ArgumentError', () async {
      // Uri.decodeComponent('%ZZ') throws ArgumentError — an Error, not an
      // Exception — which would escape every catch chain and crash the app.
      final h = SignInExchangeHarness();

      final error = await h.authenticateWithUrl(
        (state) => 'social.coves:/callback?state=$state&code=%ZZ',
      );

      expect(error, isA<FormatException>());
    });

    test('truncated UTF-8 percent-encoding throws FormatException with a safe '
        'message that does not echo the raw URL', () async {
      final h = SignInExchangeHarness();

      final error = await h.authenticateWithUrl(
        (state) =>
            'social.coves:/callback?state=$state&code=%E0%A4%A'
            '&did=did:plc:test123',
      );

      expect(error, isA<FormatException>());
      expect(error.toString(), isNot(contains('did:plc')));
    });

    test('totally garbled callback URL throws an Exception, not an '
        'Error', () async {
      final h = SignInExchangeHarness();

      // Unterminated IPv6 host — Uri.parse itself rejects this.
      final error = await h.authenticateWithUrl((_) => 'http://[::garbled');

      expect(error, isA<Exception>());
    });

    test('non-access_denied error mentioning "cancelled" surfaces as a real '
        'error with the formatted description, not a quiet cancel', () async {
      // Server-controlled text containing "cancelled" must never be
      // reclassified as a user cancel.
      final h = SignInExchangeHarness();

      final error = await h.authenticateWithUrl(
        (state) =>
            'social.coves:/callback?state=$state'
            '&error=temporarily_unavailable'
            '&error_description=request+was+cancelled+by+upstream',
      );

      expect(
        error,
        predicate(
          (e) =>
              e is Exception &&
              e is! SignInCancelledException &&
              e.toString().contains(
                'Authorization server error: temporarily_unavailable '
                '(request was cancelled by upstream)',
              ),
        ),
      );
    });

    test('sanitizes error_description: strips control chars, caps '
        'length', () async {
      final h = SignInExchangeHarness();
      final longDescription = 'a' * 500;

      final error = await h.authenticateWithUrl(
        (state) =>
            'social.coves:/callback?state=$state&error=server_error'
            '&error_description='
            '${Uri.encodeComponent('evil\n\r\x01payload $longDescription')}',
      );

      expect(
        error,
        predicate((e) {
          final message = e.toString();
          return e is Exception &&
              e is! SignInCancelledException &&
              // Control characters (incl. newlines) are stripped, so
              // hostile callbacks can't inject lines into Sentry/logs.
              !message.contains('\n') &&
              !message.contains('\r') &&
              !message.contains('\x01') &&
              message.contains('evilpayload') &&
              // Description capped at ~200 chars plus ellipsis.
              message.length < 300 &&
              message.contains('...');
        }),
      );
    });
  });
}
