import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../config/environment_config.dart';
import '../config/oauth_config.dart';
import '../constants/signup_constants.dart';

/// The page's message on the `Turnstile` channel when the token expired.
const _expiredMessage = 'expired';

/// The page's message on the `Turnstile` channel when the widget failed.
const _errorMessage = 'error';

/// Builds a Cloudflare Turnstile widget that reports a token, its expiry or
/// a load error, and runs the challenge in the browser as a fallback.
abstract interface class TurnstileChallenge {
  Widget build({
    Key? key,
    required ValueChanged<String> onToken,
    required VoidCallback onError,
    required VoidCallback onExpired,
  });

  /// Runs the challenge in the in-app browser and returns the token, or
  /// null when the user closes the browser.
  Future<String?> solveInBrowser();
}

/// The default [TurnstileChallenge]: the backend's Turnstile page in a
/// WebView.
///
/// The page posts the token on the JavaScript channel `Turnstile`, or the
/// sentinel `expired` (calls `onExpired`) or `error` (calls `onError`).
/// Following Cloudflare's WebView guidance, JavaScript is unrestricted, DOM
/// storage keeps the platform default (on), the user agent is left
/// unchanged, and navigation is limited by [isAllowedTurnstileNavigation]. A
/// main-frame load error, an HTTP error on the page (it answers 503 without
/// a site key; iOS reports a main-frame HTTP error with no URI), or the
/// Turnstile script failing to load calls `onError`.
class WebViewTurnstileChallenge implements TurnstileChallenge {
  const WebViewTurnstileChallenge();

  /// Opens the backend's Turnstile redirect page with the same browser
  /// options as sign-in. Returns null when the user closes the browser and
  /// throws when the callback has no token for this solve's state.
  @override
  Future<String?> solveInBrowser() async {
    final state = _randomState();
    final String callbackUrl;
    try {
      callbackUrl = await FlutterWebAuth2.authenticate(
        url: turnstileRedirectUri(
          EnvironmentConfig.current.apiUrl,
          state: state,
        ).toString(),
        callbackUrlScheme: OAuthConfig.callbackScheme,
        options: OAuthConfig.browserSessionOptions,
      );
    } on PlatformException catch (error) {
      if (error.code == 'CANCELED') {
        return null;
      }
      rethrow;
    }
    final token = turnstileTokenFromCallback(callbackUrl, state: state);
    if (token == null) {
      throw const FormatException(
        'The Turnstile callback had no token for this state',
      );
    }
    return token;
  }

  @override
  Widget build({
    Key? key,
    required ValueChanged<String> onToken,
    required VoidCallback onError,
    required VoidCallback onExpired,
  }) => _TurnstileWebView(
    key: key,
    pageUri: turnstilePageUri(EnvironmentConfig.current.apiUrl),
    onToken: onToken,
    onError: onError,
    onExpired: onExpired,
  );
}

/// 32 random bytes, base64url without padding: ties a browser callback to
/// the solve that opened it.
String _randomState() {
  final random = Random.secure();
  final bytes = List<int>.generate(32, (_) => random.nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}

/// The backend's browser Turnstile page at [apiUrl], returning to the app's
/// callback URL with [state].
Uri turnstileRedirectUri(String apiUrl, {required String state}) =>
    Uri.parse('$apiUrl${SignupConstants.turnstileRedirectPath}').replace(
      queryParameters: {
        'redirect_uri': OAuthConfig.redirectUri,
        'state': state,
      },
    );

/// The token in [callbackUrl] when its state is exactly [state] and the
/// token is non-empty; null otherwise, including for an empty [state] and
/// a callback whose query cannot be decoded.
String? turnstileTokenFromCallback(
  String callbackUrl, {
  required String state,
}) {
  if (state.isEmpty) {
    return null;
  }
  final Map<String, String> parameters;
  try {
    final uri = Uri.tryParse(callbackUrl);
    if (uri == null) {
      return null;
    }
    // Uri.queryParameters throws a FormatException or an ArgumentError (an
    // Error) on malformed percent-encoding; a callback is untrusted input.
    parameters = uri.queryParameters;
  } on FormatException {
    return null;
    // ignore: avoid_catching_errors
  } on ArgumentError {
    return null;
  }
  if (parameters['state'] != state) {
    return null;
  }
  final token = parameters['turnstileToken'];
  return token == null || token.isEmpty ? null : token;
}

/// The Turnstile page on the backend at [apiUrl].
Uri turnstilePageUri(String apiUrl) =>
    Uri.parse('$apiUrl${SignupConstants.turnstilePagePath}');

/// Whether the Turnstile WebView may navigate to [url]: the page itself,
/// Cloudflare's challenge host over https, and the about: pages the widget
/// uses for its frames.
bool isAllowedTurnstileNavigation(String url, {required Uri pageUri}) {
  if (url == 'about:blank' || url == 'about:srcdoc') {
    return true;
  }
  final uri = Uri.tryParse(url);
  if (uri == null) {
    return false;
  }
  if (_isPage(uri, pageUri)) {
    return true;
  }
  return uri.scheme == 'https' &&
      uri.host == SignupConstants.turnstileChallengeHost;
}

/// Whether [url] is the Turnstile script; without it the widget never shows.
bool _isTurnstileScript(String? url) {
  final uri = url == null ? null : Uri.tryParse(url);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host == SignupConstants.turnstileChallengeHost &&
      uri.path == SignupConstants.turnstileScriptPath;
}

bool _isPage(Uri uri, Uri pageUri) =>
    uri.scheme == pageUri.scheme &&
    uri.host == pageUri.host &&
    uri.port == pageUri.port &&
    uri.path == pageUri.path;

/// The rendered height of the Turnstile widget (its normal size is 65 px
/// tall), with room for the page's margin.
const double _turnstileHeight = 80;

class _TurnstileWebView extends StatefulWidget {
  const _TurnstileWebView({
    super.key,
    required this.pageUri,
    required this.onToken,
    required this.onError,
    required this.onExpired,
  });

  final Uri pageUri;
  final ValueChanged<String> onToken;
  final VoidCallback onError;
  final VoidCallback onExpired;

  @override
  State<_TurnstileWebView> createState() => _TurnstileWebViewState();
}

class _TurnstileWebViewState extends State<_TurnstileWebView> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..addJavaScriptChannel(
        'Turnstile',
        onMessageReceived: (message) {
          if (!mounted || message.message.isEmpty) {
            return;
          }
          switch (message.message) {
            case _expiredMessage:
              widget.onExpired();
            case _errorMessage:
              widget.onError();
            default:
              widget.onToken(message.message);
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) =>
              isAllowedTurnstileNavigation(request.url, pageUri: widget.pageUri)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onHttpError: (error) {
            final uri = error.request?.uri ?? error.response?.uri;
            if (uri == null ||
                _isPage(uri, widget.pageUri) ||
                _isTurnstileScript(uri.toString())) {
              _reportError();
            }
          },
          onWebResourceError: (error) {
            if ((error.isForMainFrame ?? false) ||
                _isTurnstileScript(error.url)) {
              _reportError();
            }
          },
        ),
      )
      ..loadRequest(widget.pageUri);
  }

  void _reportError() {
    if (mounted) {
      widget.onError();
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _turnstileHeight,
    child: WebViewWidget(controller: _controller),
  );
}
