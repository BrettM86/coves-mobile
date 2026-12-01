import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/seen_reporter.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Dio dio;
  late DioAdapter adapter;
  late CovesApiService service;
  late List<RequestOptions> requests;

  setUp(() {
    dio = Dio(BaseOptions(baseUrl: 'https://api.test.coves.social'));
    requests = [];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.next(options);
        },
      ),
    );
    adapter = DioAdapter(dio: dio);
    service = CovesApiService(
      sessionKeyOf: () => null,
      dio: dio,
      tokenGetter: () async => null,
    );
  });

  tearDown(() => service.dispose());

  group('sendInteractions', () {
    test('B10 posts the feed and interactions as JSON', () async {
      adapter.onPost(
        '/xrpc/social.coves.feed.sendInteractions',
        (server) => server.reply(200, {}),
        data: Matchers.any,
      );

      await service.sendInteractions(
        feed:
            'at://did:web:dev.example/social.coves.feed.generator/discover-hot',
        interactions: [
          SeenInteraction(
            item: 'at://did:plc:author/social.coves.community.post/a',
            event: 'social.coves.feed.defs#interactionSeen',
            feedContext: 'ctx-a',
            reqId: 'req-1',
          ),
          SeenInteraction(
            item: 'at://did:plc:author/social.coves.community.post/b',
            event: 'social.coves.feed.defs#clickthroughItem',
          ),
        ],
      );

      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(requests.single.path, '/xrpc/social.coves.feed.sendInteractions');
      expect(requests.single.data, {
        'feed':
            'at://did:web:dev.example/social.coves.feed.generator/discover-hot',
        'interactions': [
          {
            'item': 'at://did:plc:author/social.coves.community.post/a',
            'event': 'social.coves.feed.defs#interactionSeen',
            'feedContext': 'ctx-a',
            'reqId': 'req-1',
          },
          {
            'item': 'at://did:plc:author/social.coves.community.post/b',
            'event': 'social.coves.feed.defs#clickthroughItem',
          },
        ],
      });
    });
  });

  group('describeFeedGeneratorUris', () {
    test('B10 GETs describeFeedGenerator and returns the feed uris', () async {
      adapter.onGet(
        '/xrpc/social.coves.feed.describeFeedGenerator',
        (server) => server.reply(200, {
          'did': 'did:web:dev.example',
          'feeds': [
            {
              'uri': 'at://did:web:dev.example/social.coves.feed.generator/discover-hot',
            },
            {'uri': 'at://did:web:dev.example/social.coves.feed.generator/hot'},
          ],
        }),
      );

      final uris = await service.describeFeedGeneratorUris();

      expect(uris, [
        'at://did:web:dev.example/social.coves.feed.generator/discover-hot',
        'at://did:web:dev.example/social.coves.feed.generator/hot',
      ]);
      expect(requests.single.method, 'GET');
      expect(
        requests.single.path,
        '/xrpc/social.coves.feed.describeFeedGenerator',
      );
    });

    test('F4 feeds that is not a list throws', () async {
      adapter.onGet(
        '/xrpc/social.coves.feed.describeFeedGenerator',
        (server) =>
            server.reply(200, {'did': 'did:web:dev.example', 'feeds': 'oops'}),
      );

      await expectLater(service.describeFeedGeneratorUris(), throwsA(anything));
    });

    test('F4 skips entries that are not maps or not at:// uris', () async {
      adapter.onGet(
        '/xrpc/social.coves.feed.describeFeedGenerator',
        (server) => server.reply(200, {
          'did': 'did:web:dev.example',
          'feeds': [
            'at://did:web:dev.example/social.coves.feed.generator/bare',
            {'uri': 'https://dev.example/social.coves.feed.generator/web'},
            {'uri': 'at://did:web:dev.example/social.coves.feed.generator/hot'},
          ],
        }),
      );

      final uris = await service.describeFeedGeneratorUris();

      expect(uris, [
        'at://did:web:dev.example/social.coves.feed.generator/hot',
      ]);
    });
  });

  group('sendInteractions debug log redaction', () {
    late List<String> logLines;
    late DebugPrintCallback originalDebugPrint;

    setUp(() {
      logLines = [];
      originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        logLines.add(message ?? '');
      };
    });

    tearDown(() => debugPrint = originalDebugPrint);

    for (final (name, status, markers) in [
      ('success', 200, ['SEND-REQUEST-MARKER', 'SEND-RESPONSE-MARKER']),
      ('error', 400, ['SEND-ERROR-REQUEST-MARKER', 'SEND-ERROR-MARKER']),
    ]) {
      test('B15 $name logs method, path and status without bodies', () async {
        const path = '/xrpc/social.coves.feed.sendInteractions';
        adapter.onPost(
          path,
          (server) => server.reply(status, {'privateValue': markers.last}),
          data: Matchers.any,
        );

        try {
          await dio.post(
            path,
            data: {
              'feed':
                  'at://did:web:dev.example/social.coves.feed.generator/hot',
              'interactions': [
                {'item': markers.first, 'event': 'x'},
              ],
            },
          );
        } on DioException {
          // The 400 case is expected to throw; only the log matters here.
        }

        final output = logLines.join('\n');
        for (final marker in markers) {
          expect(output, isNot(contains(marker)), reason: marker);
        }
        expect(output, contains('POST'));
        expect(output, contains(path));
        expect(output, contains('$status'));
      });
    }

    test('F1 a failed sendInteractions logs method, path and status without '
        'the response body or message', () async {
      const path = '/xrpc/social.coves.feed.sendInteractions';
      adapter.onPost(
        path,
        (server) => server.reply(400, {
          'error': 'F1-ERROR-NAME-MARKER',
          'message': 'F1-ERROR-MESSAGE-MARKER',
        }),
        data: Matchers.any,
      );

      await expectLater(
        service.sendInteractions(
          feed: 'at://did:web:dev.example/social.coves.feed.generator/hot',
          interactions: [
            SeenInteraction(
              item: 'at://did:plc:author/social.coves.community.post/a',
              event: 'social.coves.feed.defs#interactionSeen',
              feedContext: 'F1-FEED-CONTEXT-MARKER',
            ),
          ],
        ),
        throwsA(anything),
      );

      final output = logLines.join('\n');
      for (final marker in [
        'F1-ERROR-NAME-MARKER',
        'F1-ERROR-MESSAGE-MARKER',
        'F1-FEED-CONTEXT-MARKER',
      ]) {
        expect(output, isNot(contains(marker)), reason: marker);
      }
      expect(output, contains('POST'));
      expect(output, contains(path));
      expect(output, contains('400'));
    });
  });
}
