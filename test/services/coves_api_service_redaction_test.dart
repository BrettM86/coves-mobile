import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/log_redaction.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

/// Tests for bearer token redaction in CovesApiService debug logs.
///
/// kDebugMode is true under `flutter test`, so the LogInterceptor added in
/// the CovesApiService constructor is active. debugPrint is swapped for a
/// capturing closure so every log line a real mocked request produces can
/// be asserted on (restored in tearDown).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Contains '!' — a character outside the old regex charset — to pin the
  // greedy non-whitespace match (the old pattern leaked the token tail).
  const token = 'abc!def.secret~token';
  const originSession = (
    did: 'did:plc:pc4syntheticoriginmarker',
    sessionId: 'pc4-origin-session-7f19-marker',
  );

  group('CovesApiService - bearer token redaction', () {
    late Dio dio;
    late DioAdapter dioAdapter;
    late CovesApiService apiService;
    late List<String> logLines;
    late DebugPrintCallback originalDebugPrint;

    setUp(() {
      logLines = <String>[];
      originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        logLines.add(message ?? '');
      };

      dio = Dio(BaseOptions(baseUrl: 'https://api.test.coves.social'));
      dioAdapter = DioAdapter(dio: dio);
      apiService = CovesApiService(
        sessionKeyOf: () => originSession,
        dio: dio,
        tokenGetter: () async => token,
      );
    });

    tearDown(() {
      debugPrint = originalDebugPrint;
      apiService.dispose();
    });

    test('redacts the Authorization header in request logs', () async {
      RequestOptions? completedRequest;
      dio.interceptors.add(
        InterceptorsWrapper(
          onResponse: (response, handler) {
            completedRequest = response.requestOptions;
            handler.next(response);
          },
        ),
      );
      dioAdapter.onGet(
        '/xrpc/social.coves.community.list',
        (server) => server.reply(200, {'communities': [], 'cursor': null}),
        queryParameters: {'limit': 50, 'sort': 'popular'},
      );

      await apiService.listCommunities();

      final output = logLines.join('\n');
      expect(output, contains('Bearer [REDACTED]'));
      expect(output, isNot(contains(token)));
      expect(
        completedRequest?.extra.containsKey('coves.authOriginSession'),
        isTrue,
      );
      expect(completedRequest?.extra['coves.authOriginSession'], originSession);
      expect(output, isNot(contains(originSession.did)));
      expect(output, isNot(contains(originSession.sessionId)));
    });

    test('redacts bearer tokens echoed in error response data', () async {
      dioAdapter.onGet(
        '/xrpc/social.coves.community.list',
        (server) => server.reply(500, {
          'error': 'InternalServerError',
          'message': 'debug echo: Bearer $token from upstream',
        }),
        queryParameters: {'limit': 50, 'sort': 'popular'},
      );

      await expectLater(
        apiService.listCommunities(),
        throwsA(isA<ServerException>()),
      );

      final output = logLines.join('\n');
      // The onError '   Data:' debugPrint and the LogInterceptor both log
      // the response body — neither may leak the raw token.
      expect(output, contains('Data:'));
      expect(output, contains('Bearer [REDACTED]'));
      expect(output, isNot(contains(token)));
    });
  });

  group('CovesApiService - community.get viewer fields', () {
    late Dio dio;
    late DioAdapter dioAdapter;
    late CovesApiService apiService;
    late List<String> logLines;
    late DebugPrintCallback originalDebugPrint;

    setUp(() {
      logLines = <String>[];
      originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        logLines.add(message ?? '');
      };
      dio = Dio(BaseOptions(baseUrl: 'https://api.test.coves.social'));
      dioAdapter = DioAdapter(dio: dio);
      apiService = CovesApiService(
        sessionKeyOf: () => null,
        dio: dio,
        tokenGetter: () async => token,
      );
    });

    tearDown(() {
      debugPrint = originalDebugPrint;
      apiService.dispose();
    });

    test('keeps viewer.banReason and viewer.invitation out of the debug '
        'log', () async {
      dioAdapter.onGet(
        '/xrpc/social.coves.community.get',
        (server) => server.reply(200, {
          'did': 'did:plc:community1',
          'name': 'modarea',
          'viewer': {
            'banned': true,
            'banReason': 'BAN-REASON-MARKER',
            'invitation': {
              'id': 'INVITATION-ID-MARKER',
              'inviter': 'did:plc:INVITER-MARKER',
            },
          },
        }),
        queryParameters: {'community': 'did:plc:community1'},
      );

      await apiService.getCommunity(community: 'did:plc:community1');

      final output = logLines.join('\n');
      expect(output, contains('/xrpc/social.coves.community.get'));
      for (final marker in [
        'BAN-REASON-MARKER',
        'INVITATION-ID-MARKER',
        'INVITER-MARKER',
      ]) {
        expect(output, isNot(contains(marker)), reason: marker);
      }
    });
  });

  group('redactBearerTokens', () {
    test('greedily redacts tokens with chars outside the old charset', () {
      expect(
        redactBearerTokens('Authorization: Bearer $token'),
        'Authorization: Bearer [REDACTED]',
      );
    });

    test('is case-insensitive', () {
      expect(
        redactBearerTokens('authorization: bearer $token'),
        'authorization: Bearer [REDACTED]',
      );
    });

    test('handles tab whitespace between scheme and token', () {
      expect(
        redactBearerTokens('Bearer\t$token trailing'),
        'Bearer [REDACTED] trailing',
      );
    });

    test('redacts every occurrence in a line', () {
      expect(
        redactBearerTokens('Bearer aaa!x and BEARER bbb!y'),
        'Bearer [REDACTED] and Bearer [REDACTED]',
      );
    });

    test('redacts token-like JSON fields without a Bearer prefix', () {
      expect(
        redactBearerTokens('{"access_token": "abc!def.123", "ok": 1}'),
        '{"access_token": [REDACTED], "ok": 1}',
      );
    });

    test('redacts token-like fields in Map.toString() output', () {
      expect(
        redactBearerTokens('{sealed_token: abc.def~x, accessJwt: eyJx.y.z}'),
        '{sealed_token: [REDACTED], accessJwt: [REDACTED]}',
      );
    });

    test('leaves non-credential fields untouched', () {
      expect(
        redactBearerTokens('{cursor: abc123, limit: 50}'),
        '{cursor: abc123, limit: 50}',
      );
    });
  });

  group('isPrivateModerationPath', () {
    for (final row in [
      (path: '/xrpc/social.coves.admin.submitReport', private: true),
      (path: '/xrpc/social.coves.admin.submitReport?x=1', private: true),
      (path: '/xrpc/social.coves.admin.listReports', private: true),
      (path: '/xrpc/social.coves.administration.x', private: false),
      (path: '/xrpc/social.coves.feed.getTimeline', private: false),
      (path: '/xrpc/social.coves.moderation.listActions', private: false),
      // Every private community route, one row each.
      for (final procedure in const [
        'removePost',
        'restorePost',
        'removeComment',
        'restoreComment',
        'banAccount',
        'unbanAccount',
        'listBans',
        'listReports',
        'dismissReports',
        'listViewerInvitations',
        'acceptInvitation',
        'declineInvitation',
        'inviteModerator',
        'offerOwnership',
        'removeModerator',
        'resignModerator',
        'listInvitations',
        'labelContent',
        'retractContentLabel',
        'denyAppeal',
        'appealContentLabel',
        // Its authenticated response carries viewer.banReason and
        // viewer.invitation.
        'get',
      ])
        (path: '/xrpc/social.coves.community.$procedure', private: true),
      (path: '/xrpc/social.coves.community.get?community=x', private: true),
      (path: '/xrpc/social.coves.community.getModerators', private: false),
      (path: '/xrpc/social.coves.community.list', private: false),
      (
        path: '/xrpc/social.coves.moderation.getCommunityState?subject=x',
        private: true,
      ),
      (path: '/xrpc/com.atproto.moderation.createReport', private: true),
      (path: '/xrpc/com.atproto.moderation.createReport?x=1', private: true),
    ]) {
      test('${row.path} -> ${row.private}', () {
        expect(isPrivateModerationPath(row.path), row.private);
      });
    }
  });
}
