import 'package:flutter/widgets.dart';

/// Builds a Cloudflare Turnstile widget that reports a token or a load error.
abstract interface class TurnstileChallenge {
  Widget build({
    Key? key,
    required ValueChanged<String> onToken,
    required VoidCallback onError,
  });
}

/// The Turnstile page on the backend at [apiUrl].
Uri turnstilePageUri(String apiUrl) => throw UnimplementedError();

/// Whether the Turnstile WebView may navigate to [url].
bool isAllowedTurnstileNavigation(String url, {required Uri pageUri}) =>
    throw UnimplementedError();
