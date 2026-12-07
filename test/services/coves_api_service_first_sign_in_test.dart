import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

const _getFirstSignInPath = '/xrpc/social.coves.actor.getFirstSignIn';
const _dismissFirstSignInPath = '/xrpc/social.coves.actor.dismissFirstSignIn';
const _requestEmailPath = '/xrpc/social.coves.actor.requestEmailVerification';
const _confirmEmailPath = '/xrpc/social.coves.actor.confirmEmailVerification';
const _mePath = '/api/me';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CovesApiService first sign-in and email verification', () {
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
        sessionKeyOf: () => (did: 'did:plc:alice', sessionId: 'session-1'),
        dio: dio,
        tokenGetter: () async => 'test-token',
      );
    });

    tearDown(() => service.dispose());

    test('getFirstSignIn GETs its endpoint and returns show', () async {
      final observed = <List<Object>>[];
      for (final show in [true, false]) {
        requests.clear();
        adapter.onGet(
          _getFirstSignInPath,
          (server) => server.reply(200, {'show': show}),
        );

        final result = await service.getFirstSignIn();

        observed.add([
          [for (final request in requests) (request.method, request.path)],
          result,
        ]);
      }

      expect(
        observed,
        equals([
          [
            [('GET', _getFirstSignInPath)],
            true,
          ],
          [
            [('GET', _getFirstSignInPath)],
            false,
          ],
        ]),
      );
    });

    test('getFirstSignIn surfaces 404 AccountNotFound as an ApiException '
        'error code', () async {
      adapter.onGet(
        _getFirstSignInPath,
        (server) => server.reply(404, {
          'error': 'AccountNotFound',
          'message': 'account not found',
        }),
      );

      await expectLater(
        service.getFirstSignIn(),
        throwsA(
          isA<ApiException>().having(
            (error) => error.errorCode,
            'errorCode',
            'AccountNotFound',
          ),
        ),
      );
    });

    test('dismissFirstSignIn and requestEmailVerification POST to their '
        'endpoints with no body', () async {
      adapter
        ..onPost(
          _dismissFirstSignInPath,
          (server) => server.reply(200, <String, Object>{}),
          data: Matchers.any,
        )
        ..onPost(
          _requestEmailPath,
          (server) => server.reply(200, <String, Object>{}),
          data: Matchers.any,
        );

      await service.dismissFirstSignIn();
      await service.requestEmailVerification();

      expect(
        [
          for (final request in requests)
            (request.method, request.path, request.data),
        ],
        [
          ('POST', _dismissFirstSignInPath, null),
          ('POST', _requestEmailPath, null),
        ],
      );
    });

    test('confirmEmailVerification POSTs the code', () async {
      adapter.onPost(
        _confirmEmailPath,
        (server) => server.reply(200, <String, Object>{}),
        data: Matchers.any,
      );

      await service.confirmEmailVerification('123456');

      expect(
        [
          for (final request in requests)
            [request.method, request.path, request.data],
        ],
        equals([
          [
            'POST',
            _confirmEmailPath,
            {'code': '123456'},
          ],
        ]),
      );
    });

    test('confirmEmailVerification surfaces 400 InvalidEmailCode as an '
        'ApiException error code', () async {
      adapter.onPost(
        _confirmEmailPath,
        (server) => server.reply(400, {
          'error': 'InvalidEmailCode',
          'message': 'invalid code',
        }),
        data: Matchers.any,
      );

      await expectLater(
        service.confirmEmailVerification('123456'),
        throwsA(
          isA<ApiException>().having(
            (error) => error.errorCode,
            'errorCode',
            'InvalidEmailCode',
          ),
        ),
      );
    });

    test('getVerifiedMethods GETs /api/me and returns verifiedMethods, or '
        'null when the field is absent', () async {
      final rows = <(Map<String, Object>, List<String>?)>[
        (
          {
            'did': 'did:plc:alice',
            'handle': 'alice.coves.social',
            'verifiedMethods': ['email'],
          },
          ['email'],
        ),
        (
          {
            'did': 'did:plc:alice',
            'handle': 'alice.coves.social',
            'verifiedMethods': <String>[],
          },
          <String>[],
        ),
        ({'did': 'did:plc:alice', 'handle': 'alice.coves.social'}, null),
      ];

      final observed = <List<Object?>>[];
      for (final (body, _) in rows) {
        requests.clear();
        adapter.onGet(_mePath, (server) => server.reply(200, body));

        final result = await service.getVerifiedMethods();

        observed.add([
          [for (final request in requests) (request.method, request.path)],
          result,
        ]);
      }

      expect(
        observed,
        equals([
          [
            [('GET', _mePath)],
            ['email'],
          ],
          [
            [('GET', _mePath)],
            <String>[],
          ],
          [
            [('GET', _mePath)],
            null,
          ],
        ]),
      );
    });
  });
}
