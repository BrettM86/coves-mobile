import 'package:coves_flutter/models/coves_session.dart';
import 'package:coves_flutter/services/coves_auth_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tests for sensitive data redaction in CovesAuthService
///
/// Verifies that sensitive parameters (tokens) are properly redacted
/// from debug logs while preserving useful debugging information.
///
/// Exercises the real production helper
/// [CovesAuthService.redactSensitiveParams] so regressions in the
/// production regex are caught here.
void main() {
  // Reset singleton state around each test
  setUp(CovesAuthService.resetInstance);

  tearDown(CovesAuthService.resetInstance);

  group('redactSensitiveParams', () {
    test('should redact token parameter from callback URL', () {
      const testUrl =
          'social.coves:/callback?token=sealed_token_abc123&did=did:plc:test123&session_id=sess-456&handle=alice.bsky.social';

      final redacted = CovesAuthService.redactSensitiveParams(testUrl);

      expect(
        redacted,
        'social.coves:/callback?token=[REDACTED]&did=did:plc:test123&session_id=sess-456&handle=alice.bsky.social',
      );
    });

    test('preserves DID, handle, and session_id parameters', () {
      const testUrl =
          'social.coves:/callback?token=sealed_token_abc123&did=did:plc:test123&session_id=sess-456&handle=alice.bsky.social';

      final redacted = CovesAuthService.redactSensitiveParams(testUrl);

      expect(redacted, contains('did=did:plc:test123'));
      expect(redacted, contains('session_id=sess-456'));
      expect(redacted, contains('handle=alice.bsky.social'));
      expect(redacted, isNot(contains('sealed_token_abc123')));
    });

    test('should handle token as first parameter', () {
      const testUrl =
          'social.coves:/callback?token=first_token&did=did:plc:test';

      final redacted = CovesAuthService.redactSensitiveParams(testUrl);

      expect(
        redacted,
        'social.coves:/callback?token=[REDACTED]&did=did:plc:test',
      );
    });

    test('should handle token as last parameter', () {
      const testUrl =
          'social.coves:/callback?did=did:plc:test&token=last_token';

      final redacted = CovesAuthService.redactSensitiveParams(testUrl);

      expect(
        redacted,
        'social.coves:/callback?did=did:plc:test&token=[REDACTED]',
      );
    });

    test('should handle token as only parameter', () {
      const testUrl = 'social.coves:/callback?token=only_token';

      final redacted = CovesAuthService.redactSensitiveParams(testUrl);

      expect(redacted, 'social.coves:/callback?token=[REDACTED]');
    });

    test('should handle URL-encoded token values', () {
      const testUrl =
          'social.coves:/callback?token=encoded%2Btoken%3D123&did=did:plc:test';

      final redacted = CovesAuthService.redactSensitiveParams(testUrl);

      expect(
        redacted,
        'social.coves:/callback?token=[REDACTED]&did=did:plc:test',
      );
      expect(redacted, isNot(contains('encoded%2Btoken%3D123')));
    });

    test('should handle long token values', () {
      const longToken =
          'very_long_sealed_token_with_many_characters_1234567890abcdef';
      const testUrl =
          'social.coves:/callback?token=$longToken&did=did:plc:test';

      final redacted = CovesAuthService.redactSensitiveParams(testUrl);

      expect(
        redacted,
        'social.coves:/callback?token=[REDACTED]&did=did:plc:test',
      );
      expect(redacted, isNot(contains(longToken)));
    });

    test('should handle URL without token parameter', () {
      const testUrl =
          'social.coves:/callback?did=did:plc:test&handle=alice.bsky.social';

      final redacted = CovesAuthService.redactSensitiveParams(testUrl);

      // Should remain unchanged if no token present
      expect(redacted, testUrl);
    });

    test('should handle malformed URLs gracefully', () {
      const testUrl = 'social.coves:/callback?token=';

      final redacted = CovesAuthService.redactSensitiveParams(testUrl);

      // Empty token value - regex won't match, URL stays the same
      expect(redacted, testUrl);
    });
  });

  // B10
  group('redactSensitiveParams redacts code and state at a parameter '
      'boundary', () {
    final rows = <(String, String, String)>[
      (
        'code first, state last',
        'social.coves:/callback?code=abc123&did=did:plc:test&state=xyz789',
        'social.coves:/callback?code=[REDACTED]&did=did:plc:test&state=[REDACTED]',
      ),
      (
        'state first, code last',
        'social.coves:/callback?state=xyz789&did=did:plc:test&code=abc123',
        'social.coves:/callback?state=[REDACTED]&did=did:plc:test&code=[REDACTED]',
      ),
      (
        'code and state in the middle',
        'social.coves:/callback?did=did:plc:test&code=abc123&state=xyz789&handle=alice.test',
        'social.coves:/callback?did=did:plc:test&code=[REDACTED]&state=[REDACTED]&handle=alice.test',
      ),
      (
        'only code and state',
        'social.coves:/callback?code=abc123&state=xyz789',
        'social.coves:/callback?code=[REDACTED]&state=[REDACTED]',
      ),
      (
        'barcode and postcode left intact',
        'https://example.test/search?barcode=x&postcode=y',
        'https://example.test/search?barcode=x&postcode=y',
      ),
      (
        'app_state left intact, state redacted',
        'social.coves:/callback?app_state=keep&state=secret',
        'social.coves:/callback?app_state=keep&state=[REDACTED]',
      ),
    ];
    for (final (name, url, expected) in rows) {
      test(name, () {
        expect(CovesAuthService.redactSensitiveParams(url), expected);
      });
    }
  });

  group('CovesSession.toString()', () {
    test('should not expose token in toString output', () {
      const session = CovesSession(
        token: 'secret_token_123',
        did: 'did:plc:test',
        sessionId: 'sess-456',
        handle: 'alice.bsky.social',
      );

      // Convert session to string (as would happen in debug logs)
      final sessionString = session.toString();

      // The session's toString() should NOT contain the token
      // It should only contain DID, handle, and sessionId
      expect(sessionString, isNot(contains('secret_token_123')));
      expect(sessionString, contains('did:plc:test'));
      expect(sessionString, contains('sess-456'));
      expect(sessionString, contains('alice.bsky.social'));
    });
  });
}
