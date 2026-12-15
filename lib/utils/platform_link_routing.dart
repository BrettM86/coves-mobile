import 'dart:async';

import 'package:coves_flutter/config/oauth_config.dart';
import 'package:coves_flutter/utils/pending_link_destination.dart';
import 'package:coves_flutter/utils/web_link_parser.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../widgets/app_snack_bar.dart';

/// [router] as a [RouterConfig] whose parser resolves links the platform
/// delivers before go_router matches them. go_router decodes path parameters
/// while matching, ahead of `onEnter` and `redirect`, so a link with an
/// escape that is not UTF-8 would otherwise throw there.
///
/// [allowExternalRawRoutes] false is the release behavior.
RouterConfig<RouteMatchList> platformLinkRouterConfig(
  GoRouter router, {
  bool allowExternalRawRoutes = !kReleaseMode,
}) {
  return RouterConfig(
    routeInformationProvider: router.routeInformationProvider,
    routeInformationParser: _PlatformLinkRouteInformationParser(
      router,
      PlatformLinkRouting(allowExternalRawRoutes: allowExternalRawRoutes),
    ),
    routerDelegate: router.routerDelegate,
    backButtonDispatcher: router.backButtonDispatcher,
  );
}

/// Where a platform link waits on its router, when it must, and when the
/// wait is only for a sign-in.
typedef _LinkWait = ({
  PendingLinkDestination destination,
  bool Function() now,
  bool Function() onlyForSignIn,
});

final Expando<_LinkWait> _linkWaits = Expando();

/// The location a cold link that must wait opens: a loading screen, which
/// the router's redirect leaves once the link can open.
const String platformLinkWaitLocation = '/loading';

/// Makes platform links that [router] receives while [mustWait] returns
/// true wait in [destination] instead of opening: the current screen stays
/// (a cold start shows [platformLinkWaitLocation]). A warm link that waits
/// only for a sign-in ([waitsOnlyForSignIn]) is held to open on top of the
/// current screen; any other held link replaces the route stack when it
/// opens. The router follows the held location once links can open.
void waitPlatformLinks(
  GoRouter router,
  PendingLinkDestination destination, {
  required bool Function() mustWait,
  required bool Function() waitsOnlyForSignIn,
}) {
  _linkWaits[router] = (
    destination: destination,
    now: mustWait,
    onlyForSignIn: waitsOnlyForSignIn,
  );
}

/// Resolves a platform link to an app location and hands only that to
/// go_router's parser. A cold start opens the location (or `/feed`); a warm
/// link keeps the current screen and pushes the location on top, so Back
/// returns to the screen the user was on. Either way the provider's value
/// is then reset from the delivered link to the app location.
class _PlatformLinkRouteInformationParser
    extends RouteInformationParser<RouteMatchList> {
  _PlatformLinkRouteInformationParser(this._router, this._links);

  final GoRouter _router;
  final PlatformLinkRouting _links;

  @override
  Future<RouteMatchList> parseRouteInformationWithDependencies(
    RouteInformation routeInformation,
    BuildContext context,
  ) {
    final inner = _router.routeInformationParser;
    final uri = routeInformation.uri;
    if (!_links.handles(uri)) {
      return inner.parseRouteInformationWithDependencies(
        routeInformation,
        context,
      );
    }
    final location = _links.locationFor(uri, _router);
    final current = _router.routerDelegate.currentConfiguration;
    final wait = _linkWaits[_router];
    final mustWait = wait != null && wait.now();
    if (mustWait && location != null) {
      wait.destination.hold(
        location,
        opensOnTop:
            current.isNotEmpty &&
            current.uri.path != platformLinkWaitLocation &&
            wait.onlyForSignIn(),
      );
    }
    if (current.isEmpty) {
      if (location == null) {
        _links.reportUnopenable(context, uri);
      }
      final opens = mustWait && location != null
          ? platformLinkWaitLocation
          : location ?? '/feed';
      return inner
          .parseRouteInformationWithDependencies(
            RouteInformation(
              uri: Uri.parse(opens),
              state: routeInformation.state,
            ),
            context,
          )
          .then((matches) {
            _consumeDelivery(matches);
            return matches;
          });
    }
    _consumeDelivery(current);
    if (mustWait) {
      // A held link opens later; an unopenable one only reports.
      if (location == null) {
        _links.reportUnopenable(context, uri);
      }
      return SynchronousFuture(current);
    }
    // A link that opens now supersedes one still held from a wait that just
    // ended, which would otherwise open over it. An unopenable link opens
    // nothing, so a held link still opens.
    if (location != null) {
      wait?.destination.take();
    }
    // Navigating inside a parse would be discarded by the Router, so the
    // warm navigation runs once this parse has kept the current screen.
    scheduleMicrotask(() {
      if (location == null) {
        _router.go('/feed');
        _links.reportUnopenable(context, uri);
      } else {
        unawaited(_router.push(location));
      }
    });
    return SynchronousFuture(current);
  }

  /// Replaces the delivered link that go_router's provider holds as its
  /// value with [configuration]'s location. go_router decodes the query of
  /// that value when comparing it with the next location, which throws on
  /// an escape that is not UTF-8. A `neglect` report skips the comparison
  /// and doesn't notify, so the Router doesn't parse again.
  void _consumeDelivery(RouteMatchList configuration) {
    final information = restoreRouteInformation(configuration);
    if (information == null) {
      return;
    }
    _router.routeInformationProvider.routerReportsNewRouteInformation(
      information,
      type: RouteInformationReportingType.neglect,
    );
  }

  @override
  RouteInformation? restoreRouteInformation(RouteMatchList configuration) =>
      _router.routeInformationParser.restoreRouteInformation(configuration);
}

/// Where the router sends links the platform delivers: a cold-start initial
/// route or a warm `pushRouteInformation`, both of which carry a URI scheme
/// (in-app navigation never does).
///
/// Supported web links open their screen; everything else lands on `/feed`.
/// An unsupported page on the configured web origin then opens in the
/// browser; any other link shows a message. The OAuth callback keeps its own
/// redirect.
class PlatformLinkRouting {
  PlatformLinkRouting({required this.allowExternalRawRoutes});

  /// Whether a custom-scheme link naming an app route (for example
  /// `social.coves:/settings`) opens that route. Debug builds only.
  final bool allowExternalRawRoutes;

  final WebLinkParser _parser = WebLinkParser.current();

  static const String _unopenableMessage =
      "This link can't be opened in the app";

  /// Android's native browser launch (MainActivity). url_launcher's intent
  /// can resolve back to the app's own https claim and loop.
  static const MethodChannel _browserChannel = MethodChannel(
    'social.coves/browser',
  );

  /// Whether [uri] is a platform-delivered link this class routes.
  bool handles(Uri uri) => uri.hasScheme && !_isOAuthCallback(uri);

  /// The app location [uri] opens, or null when it can't be opened.
  String? locationFor(Uri uri, GoRouter router) {
    switch (_parser.parse(uri)) {
      case final WebLinkDestination destination:
        return destination.location;
      case UnsupportedWebLink():
      case MalformedWebLink():
        return _rawRouteLocation(uri, router);
    }
  }

  /// Reports [uri] to Sentry by its path template only, then opens an
  /// unsupported page on the configured web origin in the browser, or tells
  /// the user any other link can't be opened.
  void reportUnopenable(BuildContext context, Uri uri) {
    unawaited(
      Sentry.captureMessage(
        'Platform link cannot be opened: ${WebLinkParser.pathTemplate(uri)}',
        level: SentryLevel.warning,
      ),
    );
    final result = _parser.parse(uri);
    if (result is UnsupportedWebLink && result.webUrl != null) {
      unawaited(_openInBrowser(result.webUrl!));
      return;
    }
    // After the next frame, so the screen the router lands on has
    // registered its Scaffold with the messenger.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        appSnackBar(_unopenableMessage, kind: SnackBarKind.error),
      );
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Opens [url] once by a launch that cannot resolve back to the app. A
  /// failed launch is not retried: the user stays where the link landed.
  static Future<void> _openInBrowser(Uri url) async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        await _browserChannel.invokeMethod<bool>('openInBrowser', {
          'url': url.toString(),
        });
      } else {
        // SFSafariViewController doesn't hand universal links to the app.
        await launchUrl(url, mode: LaunchMode.inAppBrowserView);
      }
    } on PlatformException {
      // No browser, or the launch failed.
    } on MissingPluginException {
      // No native handler on this platform.
    }
  }

  String? _rawRouteLocation(Uri uri, GoRouter router) {
    if (!allowExternalRawRoutes ||
        uri.scheme != OAuthConfig.customScheme ||
        uri.hasAuthority) {
      return null;
    }
    final location = Uri(
      path: uri.path,
      query: uri.hasQuery ? uri.query : null,
    );
    try {
      // go_router decodes the query when it compares locations.
      location.queryParametersAll;
      if (router.configuration.findMatch(location).isError) {
        return null;
      }
    } on FormatException {
      // A path parameter or query whose escape is not UTF-8.
      return null;
    }
    return location.toString();
  }

  /// Mirrors `isSignInCallback` in the Android OAuthCallbackActivity: any
  /// other `/callback` form, such as `social.coves://x/callback`, is a
  /// content link.
  static bool _isOAuthCallback(Uri uri) =>
      uri.scheme == OAuthConfig.customScheme &&
      !uri.hasAuthority &&
      uri.path == '/callback';
}
