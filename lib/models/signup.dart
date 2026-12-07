/// Whether the sign-up email code was sent or the backend skipped it.
enum SignupVerification { codeSent, skipped }

/// The ticket a code request returns; createAccount spends it.
class SignupTicket {
  const SignupTicket({required this.value, required this.verification});

  final String value;
  final SignupVerification verification;
}

/// The answer to a handle availability check.
class HandleAvailabilityResult {
  const HandleAvailabilityResult({
    required this.available,
    this.reason,
    this.message,
  });

  final bool available;
  final String? reason;
  final String? message;
}

/// The account createAccount made.
class CreatedAccount {
  const CreatedAccount({required this.did, required this.handle});

  final String did;
  final String handle;
}
