/// Paths of pages on the web client, relative to
/// `EnvironmentConfig.current.webUrl`.
abstract final class WebClientPaths {
  /// Account sign-up. With `mobile=1` and a `redirect_uri`, the page signs
  /// the new account in to the app through that redirect.
  static const signUp = '/signup';

  /// Account deletion, for a signed-in user.
  static const deleteAccount = '/delete-account';
}
