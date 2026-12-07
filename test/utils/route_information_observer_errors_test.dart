import 'package:coves_flutter/utils/route_information_observer_errors.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The context WidgetsBinding gives each observer failure it reports while
/// dispatching a pushed route.
const _dispatchContext =
    'while dispatching notifications for '
    'WidgetsBindingObserver.didPushRouteInformation';

FlutterErrorDetails _details({
  required Object exception,
  String library = 'widgets library',
  String? context = _dispatchContext,
}) {
  return FlutterErrorDetails(
    exception: exception,
    stack: StackTrace.empty,
    library: library,
    context: context == null ? null : ErrorDescription(context),
  );
}

/// Observes the binding without overriding [didPushRouteInformation], so the
/// SDK's default implementation decodes the pushed link.
class _DefaultObserver with WidgetsBindingObserver {}

void main() {
  group('dropRouteInformationObserverDecodeErrors', () {
    late List<FlutterErrorDetails> forwarded;
    late FlutterExceptionHandler handler;

    setUp(() {
      forwarded = [];
      handler = dropRouteInformationObserverDecodeErrors(forwarded.add);
    });

    test(
      'drops a FormatException reported while dispatching a pushed route',
      () {
        handler(_details(exception: const FormatException('Invalid UTF-8')));

        expect(forwarded, isEmpty);
      },
    );

    test('forwards a FormatException with a different context', () {
      final details = _details(
        exception: const FormatException('Invalid UTF-8'),
        context:
            'while dispatching notifications for '
            'WidgetsBindingObserver.didChangeAppLifecycleState',
      );

      handler(details);

      expect(forwarded, [same(details)]);
    });

    test('forwards a FormatException with no context', () {
      final details = _details(
        exception: const FormatException('Invalid UTF-8'),
        context: null,
      );

      handler(details);

      expect(forwarded, [same(details)]);
    });

    test('forwards a FormatException from a different library', () {
      final details = _details(
        exception: const FormatException('Invalid UTF-8'),
        library: 'services library',
      );

      handler(details);

      expect(forwarded, [same(details)]);
    });

    test('forwards a non-FormatException from the route dispatch', () {
      final details = _details(exception: StateError('observer failed'));

      handler(details);

      expect(forwarded, [same(details)]);
    });

    test('does nothing when there is no previous handler', () {
      final withoutPrevious = dropRouteInformationObserverDecodeErrors(null);

      withoutPrevious(_details(exception: StateError('observer failed')));
      withoutPrevious(
        _details(exception: const FormatException('Invalid UTF-8')),
      );
    });
  });

  group('a warm platform link with an invalid UTF-8 escape', () {
    Future<void> pushRouteInformation(
      WidgetTester tester,
      String location,
    ) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec.encodeMethodCall(
          MethodCall('pushRouteInformation', <String, Object?>{
            'location': location,
            'state': null,
          }),
        ),
        (_) {},
      );
    }

    Future<List<FlutterErrorDetails>> reportsFor(
      WidgetTester tester,
      String location, {
      required bool filtered,
    }) async {
      final reported = <FlutterErrorDetails>[];
      final observer = _DefaultObserver();
      final originalOnError = FlutterError.onError;
      FlutterError.onError = filtered
          ? dropRouteInformationObserverDecodeErrors(reported.add)
          : reported.add;
      tester.binding.addObserver(observer);
      try {
        await pushRouteInformation(tester, location);
      } finally {
        tester.binding.removeObserver(observer);
        FlutterError.onError = originalOnError;
      }
      return reported;
    }

    for (final location in [
      'social.coves:/profile/%FF',
      'social.coves:/profile?x=%FF',
    ]) {
      testWidgets('reaches FlutterError.onError unfiltered ($location)', (
        tester,
      ) async {
        final reported = await reportsFor(tester, location, filtered: false);

        // The test binding has default observers of its own, so the added
        // observer's report may not be the only one.
        expect(reported, isNotEmpty);
        for (final details in reported) {
          expect(details.exception, isA<FormatException>());
        }
      });

      testWidgets('is dropped by the filter ($location)', (tester) async {
        final reported = await reportsFor(tester, location, filtered: true);

        expect(reported, isEmpty);
      });
    }
  });
}
