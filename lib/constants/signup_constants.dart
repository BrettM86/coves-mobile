/// Values the native sign-up flow shares with the web client and backend.
abstract final class SignupConstants {
  /// The terms version the backend currently accepts.
  static const termsVersion = '2026-11-14';

  /// The shortest password card 1 accepts.
  static const passwordMinLength = 8;

  /// How long after the last username keystroke availability is checked.
  static const availabilityDebounce = Duration(milliseconds: 400);

  /// The backend page that hosts the Turnstile widget for the app.
  static const turnstilePagePath = '/m/turnstile.html';
}
