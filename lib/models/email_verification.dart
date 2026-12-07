import '../services/api_exceptions.dart';

/// What went wrong with an email verification call, as shown to the user.
enum EmailVerificationError {
  budgetExhausted,
  rateLimited,
  invalidCode,
  expiredCode,
  notHosted,
  signInAgain,
  generic,
}

/// Maps a failed request or confirm call to an [EmailVerificationError].
EmailVerificationError emailVerificationErrorFor(Object error) {
  if (error is AuthenticationException) {
    return EmailVerificationError.signInAgain;
  }
  if (error is! ApiException) {
    return EmailVerificationError.generic;
  }
  switch (error.errorCode) {
    case 'EmailBudgetExhausted':
      return EmailVerificationError.budgetExhausted;
    case 'RateLimitExceeded':
      return EmailVerificationError.rateLimited;
    case 'InvalidEmailCode':
      return EmailVerificationError.invalidCode;
    case 'ExpiredEmailCode':
      return EmailVerificationError.expiredCode;
    case 'AccountNotHosted':
      return EmailVerificationError.notHosted;
    case 'AuthenticationRequired':
      return EmailVerificationError.signInAgain;
  }
  if (error.statusCode == 429) {
    return EmailVerificationError.rateLimited;
  }
  return EmailVerificationError.generic;
}

/// Whether the viewer is Coves-hosted ([verifiedMethods] present) and has
/// not verified their email.
bool needsEmailVerification(List<String>? verifiedMethods) =>
    verifiedMethods != null && !verifiedMethods.contains('email');
