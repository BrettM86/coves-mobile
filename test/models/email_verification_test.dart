import 'package:coves_flutter/models/email_verification.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('emailVerificationErrorFor maps server errors to error kinds', () {
    final errors = <Object>[
      ApiException(
        'budget',
        statusCode: 429,
        errorCode: 'EmailBudgetExhausted',
      ),
      ApiException('rate', statusCode: 429, errorCode: 'RateLimitExceeded'),
      ApiException('bare rate limit', statusCode: 429),
      ApiException('invalid', statusCode: 400, errorCode: 'InvalidEmailCode'),
      ApiException('expired', statusCode: 400, errorCode: 'ExpiredEmailCode'),
      ApiException(
        'not hosted',
        statusCode: 403,
        errorCode: 'AccountNotHosted',
      ),
      AuthenticationException('auth', errorCode: 'AuthenticationRequired'),
      AuthenticationException('expired'),
      ServerException(
        'upstream',
        statusCode: 502,
        errorCode: 'UpstreamFailure',
      ),
      StateError('not an api error'),
    ];

    expect(
      [for (final error in errors) emailVerificationErrorFor(error)],
      [
        EmailVerificationError.budgetExhausted,
        EmailVerificationError.rateLimited,
        EmailVerificationError.rateLimited,
        EmailVerificationError.invalidCode,
        EmailVerificationError.expiredCode,
        EmailVerificationError.notHosted,
        EmailVerificationError.signInAgain,
        EmailVerificationError.signInAgain,
        EmailVerificationError.generic,
        EmailVerificationError.generic,
      ],
    );
  });

  test('needsEmailVerification is true only when verifiedMethods is present '
      'and lacks email', () {
    final rows = <List<String>?>[
      null,
      <String>[],
      ['email'],
      ['phone'],
    ];

    expect(
      [for (final methods in rows) needsEmailVerification(methods)],
      [false, true, false, true],
    );
  });
}
