import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../config/environment_config.dart';
import '../constants/signup_constants.dart';

/// Builds a Cloudflare Turnstile widget that reports a token or a load error.
abstract interface class TurnstileChallenge {
  Widget build({
    Key? key,
    required ValueChanged<String> onToken,
    required VoidCallback onError,
  });
}

/// The default [TurnstileChallenge]: the backend's Turnstile page in a
/// WebView.
///
/// The page posts the token on the JavaScript channel `Turnstile`. Following
/// Cloudflare's WebView guidance, JavaScript is unrestricted, DOM storage
/// keeps the platform default (on), the user agent is left unchanged, and
/// navigation is limited by [isAllowedTurnstileNavigation]. A main-frame load
/// error, an HTTP error on the page (it answers 503 without a site key; iOS
/// reports a main-frame HTTP error with no URI), or the Turnstile script
/// failing to load calls `onError`.
class WebViewTurnstileChallenge implements TurnstileChallenge {
  const WebViewTurnstileChallenge();

  @override
  Widget build({
    Key? key,
    required ValueChanged<String> onToken,
    required VoidCallback onError,
  }) => _TurnstileWebView(
    key: key,
    pageUri: turnstilePageUri(EnvironmentConfig.current.apiUrl),
    onToken: onToken,
    onError: onError,
  );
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
  });

  final Uri pageUri;
  final ValueChanged<String> onToken;
  final VoidCallback onError;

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
          if (mounted && message.message.isNotEmpty) {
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
