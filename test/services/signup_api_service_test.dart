import 'dart:convert';

import 'package:coves_flutter/models/signup.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/log_redaction.dart';
import 'package:coves_flutter/services/signup_api_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

const _checkPath = '/xrpc/social.coves.actor.checkHandleAvailability';
const _requestCodePath = '/xrpc/social.coves.actor.requestSignupEmailCode';
const _createPath = '/xrpc/social.coves.actor.createAccount';

/// The JSON body a request carried, whether Dio got a Map or a JSON string.
Object? _bodyOf(RequestOptions options) {
  final data = options.data;
  return data is String ? jsonDecode(data) : data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SignupApiService', () {
    late Dio dio;
    late DioAdapter adapter;
    late SignupApiService service;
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
      service = SignupApiService(dio: dio);
    });

    tearDown(() => service.dispose());

    test('B1 checkHandleAvailability GETs the full handle and parses '
        'available, taken and invalid', () async {
      final replies = [
        {'available': true},
        {'available': false, 'reason': 'taken'},
        {
          'available': false,
          'reason': 'invalid',
          'message': 'Handles must start with a letter.',
        },
      ];
      final observed = <Object?>[];
      for (final reply in replies) {
        requests.clear();
        adapter.onGet(
          _checkPath,
          (server) => server.reply(200, reply),
          queryParameters: {'handle': 'alice.coves.social'},
        );

        final result = await service.checkHandleAvailability(
          'alice.coves.social',
        );

        observed.add([
          [
            for (final request in requests)
              [request.method, request.path, request.queryParameters],
          ],
          (result.available, result.reason, result.message),
        ]);
      }

      expect(observed, [
        [
          [
            [
              'GET',
              _checkPath,
              {'handle': 'alice.coves.social'},
            ],
          ],
          (true, null, null),
        ],
        [
          [
            [
              'GET',
              _checkPath,
              {'handle': 'alice.coves.social'},
            ],
          ],
          (false, 'taken', null),
        ],
        [
          [
            [
              'GET',
              _checkPath,
              {'handle': 'alice.coves.social'},
            ],
          ],
          (false, 'invalid', 'Handles must start with a letter.'),
        ],
      ]);
    });

    test('B1 requestSignupEmailCode POSTs exactly email and token and returns '
        'the ticket for codeSent and skipped', () async {
      final observed = <Object?>[];
      for (final (ticket, verification) in [
        ('ticket-sent', 'codeSent'),
        ('ticket-skipped', 'skipped'),
      ]) {
        requests.clear();
        adapter.onPost(
          _requestCodePath,
          (server) => server.reply(200, {
            'signupTicket': ticket,
            'verification': verification,
          }),
          data: Matchers.any,
        );

        final result = await service.requestSignupEmailCode(
          email: 'alice@example.test',
          turnstileToken: 'tok-1',
        );

        observed.add([
          [
            for (final request in requests)
              [request.method, request.path, _bodyOf(request)],
          ],
          (result.value, result.verification),
        ]);
      }

      expect(observed, [
        [
          [
            [
              'POST',
              _requestCodePath,
              {'email': 'alice@example.test', 'turnstileToken': 'tok-1'},
            ],
          ],
          ('ticket-sent', SignupVerification.codeSent),
        ],
        [
          [
            [
              'POST',
              _requestCodePath,
              {'email': 'alice@example.test', 'turnstileToken': 'tok-1'},
            ],
          ],
          ('ticket-skipped', SignupVerification.skipped),
        ],
      ]);
    });

    test('B1 createAccount POSTs the account with emailCode only when given '
        'and returns the created account', () async {
      adapter.onPost(
        _createPath,
        (server) => server.reply(200, {
          'did': 'did:plc:alice',
          'handle': 'alice.coves.social',
        }),
        data: Matchers.any,
      );

      final withCode = await service.createAccount(
        handle: 'alice.coves.social',
        email: 'alice@example.test',
        password: 'correct-horse',
        acceptedTermsVersion: '2026-11-14',
        signupTicket: 'ticket-1',
        emailCode: '123456',
      );
      final withoutCode = await service.createAccount(
        handle: 'alice.coves.social',
        email: 'alice@example.test',
        password: 'correct-horse',
        acceptedTermsVersion: '2026-11-14',
        signupTicket: 'ticket-2',
      );

      expect(
        [
          for (final request in requests)
            [request.method, request.path, _bodyOf(request)],
        ],
        [
          [
            'POST',
            _createPath,
            {
              'handle': 'alice.coves.social',
              'email': 'alice@example.test',
              'password': 'correct-horse',
              'acceptedTermsVersion': '2026-11-14',
              'signupTicket': 'ticket-1',
              'emailCode': '123456',
            },
          ],
          [
            'POST',
            _createPath,
            {
              'handle': 'alice.coves.social',
              'email': 'alice@example.test',
              'password': 'correct-horse',
              'acceptedTermsVersion': '2026-11-14',
              'signupTicket': 'ticket-2',
            },
          ],
        ],
      );
      expect(
        [
          (withCode.did, withCode.handle),
          (withoutCode.did, withoutCode.handle),
        ],
        [
          ('did:plc:alice', 'alice.coves.social'),
          ('did:plc:alice', 'alice.coves.social'),
        ],
      );
    });

    test('B1 error replies throw ApiException with status and XRPC error '
        'code, including a plain-text 429', () async {
      adapter
        ..onPost(
          _createPath,
          (server) => server.reply(400, {
            'error': 'InvalidEmailCode',
            'message': 'The email code is not valid.',
          }),
          data: Matchers.any,
        )
        ..onPost(
          _requestCodePath,
          (server) => server.reply(
            429,
            'Too Many Requests',
            headers: {
              Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
            },
          ),
          data: Matchers.any,
        );

      final observed = <Object?>[];
      for (final call in <Future<Object?> Function()>[
        () => service.createAccount(
          handle: 'alice.coves.social',
          email: 'alice@example.test',
          password: 'correct-horse',
          acceptedTermsVersion: '2026-11-14',
          signupTicket: 'ticket-1',
          emailCode: '000000',
        ),
        () => service.requestSignupEmailCode(
          email: 'alice@example.test',
          turnstileToken: 'tok-1',
        ),
      ]) {
        try {
          await call();
          observed.add('no exception');
        } on ApiException catch (error) {
          observed.add((error.statusCode, error.errorCode));
        }
      }

      expect(observed, [(400, 'InvalidEmailCode'), (429, null)]);
    });

    test('B1 a 200 with a malformed body throws ApiException', () async {
      final cases = <(String, Object?, Future<Object?> Function())>[
        (
          _requestCodePath,
          {'verification': 'codeSent'},
          () => service.requestSignupEmailCode(
            email: 'alice@example.test',
            turnstileToken: 'tok-1',
          ),
        ),
        (
          _requestCodePath,
          {'signupTicket': 7, 'verification': 'codeSent'},
          () => service.requestSignupEmailCode(
            email: 'alice@example.test',
            turnstileToken: 'tok-1',
          ),
        ),
        (
          _requestCodePath,
          {'signupTicket': 'ticket-1', 'verification': 'emailed'},
          () => service.requestSignupEmailCode(
            email: 'alice@example.test',
            turnstileToken: 'tok-1',
          ),
        ),
        (
          _createPath,
          {'did': 'did:plc:alice'},
          () => service.createAccount(
            handle: 'alice.coves.social',
            email: 'alice@example.test',
            password: 'correct-horse',
            acceptedTermsVersion: '2026-11-14',
            signupTicket: 'ticket-1',
            emailCode: '123456',
          ),
        ),
        (
          _checkPath,
          {'available': 'yes'},
          () => service.checkHandleAvailability('alice.coves.social'),
        ),
      ];

      final observed = <String>[];
      for (final (path, body, call) in cases) {
        if (path == _checkPath) {
          adapter.onGet(
            path,
            (server) => server.reply(200, body),
            queryParameters: {'handle': 'alice.coves.social'},
          );
        } else {
          adapter.onPost(
            path,
            (server) => server.reply(200, body),
            data: Matchers.any,
          );
        }
        try {
          await call();
          observed.add('returned');
        } on ApiException {
          observed.add('ApiException');
        }
      }

      expect(observed, [
        'ApiException',
        'ApiException',
        'ApiException',
        'ApiException',
        'ApiException',
      ]);
    });

    group('B1+ debug logs', () {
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

      const markers = [
        'secret-mail@example.test',
        'pw-SECRET-123',
        'TICKET-SECRET',
        '987654',
      ];

      test('B1+ requestSignupEmailCode logs method, path and status without '
          'the email or ticket', () async {
        adapter.onPost(
          _requestCodePath,
          (server) => server.reply(200, {
            'signupTicket': 'TICKET-SECRET',
            'verification': 'codeSent',
          }),
          data: Matchers.any,
        );

        await service.requestSignupEmailCode(
          email: 'secret-mail@example.test',
          turnstileToken: 'tok-1',
        );

        final log = logLines.join('\n');
        expect(
          [
            for (final marker in markers) (marker, log.contains(marker)),
            logLines.any(
              (line) =>
                  line.contains('POST') &&
                  line.contains(_requestCodePath) &&
                  line.contains('200'),
            ),
          ],
          [
            ('secret-mail@example.test', false),
            ('pw-SECRET-123', false),
            ('TICKET-SECRET', false),
            ('987654', false),
            true,
          ],
        );
      });

      test('B1+ createAccount success and error log method, path and status '
          'without the email, password, ticket or code', () async {
        Future<Object?> create() => service.createAccount(
          handle: 'alice.coves.social',
          email: 'secret-mail@example.test',
          password: 'pw-SECRET-123',
          acceptedTermsVersion: '2026-11-14',
          signupTicket: 'TICKET-SECRET',
          emailCode: '987654',
        );

        adapter.onPost(
          _createPath,
          (server) => server.reply(200, {
            'did': 'did:plc:alice',
            'handle': 'alice.coves.social',
          }),
          data: Matchers.any,
        );
        await create();
        adapter.onPost(
          _createPath,
          (server) => server.reply(400, {
            'error': 'InvalidEmailCode',
            'message':
                'Code 987654 for secret-mail@example.test with '
                'TICKET-SECRET and pw-SECRET-123 is not valid.',
          }),
          data: Matchers.any,
        );
        await expectLater(create(), throwsA(isA<ApiException>()));

        final log = logLines.join('\n');
        expect(
          [
            for (final marker in markers) (marker, log.contains(marker)),
            for (final code in ['200', '400'])
              logLines.any(
                (line) =>
                    line.contains('POST') &&
                    line.contains(_createPath) &&
                    line.contains(code),
              ),
          ],
          [
            ('secret-mail@example.test', false),
            ('pw-SECRET-123', false),
            ('TICKET-SECRET', false),
            ('987654', false),
            true,
            true,
          ],
        );
      });
    });
  });

  test('B1 isPrivateSignupPath covers the three sign-up endpoints only', () {
    expect(
      [
        isPrivateSignupPath(_checkPath),
        isPrivateSignupPath('$_checkPath?handle=alice.coves.social'),
        isPrivateSignupPath(_requestCodePath),
        isPrivateSignupPath(_createPath),
        isPrivateSignupPath('/xrpc/social.coves.actor.getProfile'),
      ],
      [true, true, true, true, false],
    );
  });
}
