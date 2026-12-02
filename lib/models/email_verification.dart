// STUB
enum EmailVerificationError {
  budgetExhausted,
  rateLimited,
  invalidCode,
  expiredCode,
  notHosted,
  signInAgain,
  generic,
}

// STUB
EmailVerificationError emailVerificationErrorFor(Object error) =>
    EmailVerificationError.generic;

// STUB
bool needsEmailVerification(List<String>? verifiedMethods) => false;
