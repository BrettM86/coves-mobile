import 'dart:async';

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/community_moderation_flow.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/moderation_errors.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

const _postUri = 'at://did:plc:author/social.coves.community.post/p1';
const _statePath = '/xrpc/social.coves.moderation.getCommunityState';
const _removePath = '/xrpc/social.coves.community.removePost';
const _restorePath = '/xrpc/social.coves.community.restorePost';
const _commentUri = 'at://did:plc:commenter/social.coves.community.comment/c1';
const _removeCommentPath = '/xrpc/social.coves.community.removeComment';
const _restoreCommentPath = '/xrpc/social.coves.community.restoreComment';
const _banPath = '/xrpc/social.coves.community.banAccount';
const _unbanPath = '/xrpc/social.coves.community.unbanAccount';
const _retractPath = '/xrpc/social.coves.community.retractContentLabel';
const _denyPath = '/xrpc/social.coves.community.denyAppeal';
const _labelPath = '/xrpc/social.coves.community.labelContent';

Map<String, Object> _state(int version) => {
  'community': 'did:plc:community',
  'subject': _postUri,
  'kind': 'post',
  'version': version,
  'post': {'status': 'accepted'},
};

Map<String, Object> _removed(int version) => {
  'uri': 'at://did:plc:community/social.coves.community.removal/r1',
  'version': version,
  'actionId': 'action-1',
  'alreadyApplied': false,
};

DioException _lostRemoval() => DioException(
  requestOptions: RequestOptions(path: _removePath, method: 'POST'),
  type: DioExceptionType.connectionError,
  message: 'Connection closed after send',
);

Map<String, Object> _restored(int version) => {
  'uri': 'at://did:plc:community/social.coves.community.restore/r1',
  'version': version,
  'actionId': 'action-2',
  'alreadyApplied': false,
};

DioException _lostRestore() => DioException(
  requestOptions: RequestOptions(path: _restorePath, method: 'POST'),
  type: DioExceptionType.connectionError,
  message: 'Connection closed after send',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('community moderation flow', () {
    late Dio dio;
    late DioAdapter adapter;
    late CovesApiService api;
    late CommunityModerationFlow flow;
    late List<RequestOptions> requests;
    late ViewerAuthorityProvider authority;

    List<RequestOptions> requestsTo(String path) =>
        requests.where((request) => request.path == path).toList();

    void answerState(int version) => adapter.onGet(
      _statePath,
      (server) => server.reply(200, _state(version)),
      queryParameters: {'subject': _postUri},
    );

    void answerRemoval(int status, Map<String, Object> body) => adapter.onPost(
      _removePath,
      (server) => server.reply(status, body),
      data: Matchers.any,
    );

    void loseRemoval() => adapter.onPost(
      _removePath,
      (server) => server.throws(503, _lostRemoval()),
      data: Matchers.any,
    );

    void answerRestore(int status, Map<String, Object> body) => adapter.onPost(
      _restorePath,
      (server) => server.reply(status, body),
      data: Matchers.any,
    );

    void loseRestore() => adapter.onPost(
      _restorePath,
      (server) => server.throws(503, _lostRestore()),
      data: Matchers.any,
    );

    setUp(() {
      // The flow belongs to one signed-in moderator session for its life.
      final auth = FakeAuthProvider(signedInDid: 'did:plc:moderator');
      final authorityApi = MockCovesApiService();
      when(authorityApi.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
      authority = ViewerAuthorityProvider(
        apiService: authorityApi,
        authProvider: auth,
      );
      addTearDown(() {
        authority.dispose();
        auth.dispose();
      });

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
      api = CovesApiService(
        sessionKeyOf: () => null,
        dio: dio,
        tokenGetter: () async => null,
      );
      var nextKey = 0;
      flow = CommunityModerationFlow(
        api,
        authority: authority,
        idempotencyKeyGenerator: () => 'key-${++nextKey}',
      );
    });

    tearDown(() => api.dispose());

    test('B4 reads the community state, then removes the post at that '
        'version with the code and trimmed message', () async {
      answerState(3);
      answerRemoval(200, _removed(4));

      final result = await flow.submitPostRemoval(
        postUri: _postUri,
        code: CommunityRemovalCode.offTopic,
        message: '  Please post this in the help thread.  ',
      );

      expect(requests.map((request) => request.path), [
        _statePath,
        _removePath,
      ]);
      expect(requests.first.method, 'GET');
      expect(requests.first.queryParameters, {'subject': _postUri});
      expect(requests.last.method, 'POST');
      expect(requests.last.data, {
        'subject': 'at://did:plc:author/social.coves.community.post/p1',
        'code': 'off-topic',
        'reason': 'Please post this in the help thread.',
        'expectedVersion': 3,
        'idempotencyKey': 'key-1',
      });
      expect(result, isA<CommunityFlowSucceeded>());
      expect((result as CommunityFlowSucceeded).result.version, 4);
    });

    for (final message in [null, '', '   \n ']) {
      test(
        'B4 an absent or blank message sends no reason key '
        '(${message == null ? 'null' : '${message.length} blank chars'})',
        () async {
          answerState(3);
          answerRemoval(200, _removed(4));

          await flow.submitPostRemoval(
            postUri: _postUri,
            code: CommunityRemovalCode.spam,
            message: message,
          );

          // Map equality fails on any extra key, `reason` included.
          expect(requestsTo(_removePath).map((request) => request.data), [
            {
              'subject': 'at://did:plc:author/social.coves.community.post/p1',
              'code': 'spam',
              'expectedVersion': 3,
              'idempotencyKey': 'key-1',
            },
          ]);
        },
      );
    }

    test('B4 two submissions use different idempotency keys', () async {
      answerState(3);
      answerRemoval(200, _removed(4));

      await flow.submitPostRemoval(
        postUri: _postUri,
        code: CommunityRemovalCode.spam,
      );
      await flow.submitPostRemoval(
        postUri: _postUri,
        code: CommunityRemovalCode.spam,
      );

      expect(
        requestsTo(_removePath)
            .map((request) => request.data['idempotencyKey']),
        ['key-1', 'key-2'],
      );
    });

    // Limits: at most 1000 graphemes and at most 10000 UTF-8 bytes, checked
    // after trimming. U+0301 is 2 bytes and joins the preceding grapheme.
    final limitRows = <({String name, String message, String? sentReason})>[
      (
        name: '1000 graphemes is sent',
        message: 'a' * 1000,
        sentReason: 'a' * 1000,
      ),
      (
        name: '1001 graphemes is too long',
        message: 'a' * 1001,
        sentReason: null,
      ),
      (
        name: 'one grapheme of 10001 bytes is too long',
        message: 'a${'́' * 5000}',
        sentReason: null,
      ),
      (
        name: 'one grapheme of 9999 bytes is sent',
        message: 'a${'́' * 4999}',
        sentReason: 'a${'́' * 4999}',
      ),
      (
        name: 'two graphemes of exactly 10000 bytes is sent',
        message: 'aa${'́' * 4999}',
        sentReason: 'aa${'́' * 4999}',
      ),
      (
        name: '1000 graphemes padded with spaces is sent trimmed',
        message: ' ${'a' * 1000} ',
        sentReason: 'a' * 1000,
      ),
    ];

    for (final row in limitRows) {
      test('B5 message limit: ${row.name}', () async {
        answerState(3);
        answerRemoval(200, _removed(4));

        final result = await flow.submitPostRemoval(
          postUri: _postUri,
          code: CommunityRemovalCode.spam,
          message: row.message,
        );

        if (row.sentReason == null) {
          expect(result, isA<CommunityFlowMessageTooLong>());
          expect(requests, isEmpty);
        } else {
          expect(result, isA<CommunityFlowSucceeded>());
          expect(requestsTo(_removePath).single.data['reason'], row.sentReason);
        }
      });
    }

    final failureRows =
        <
          ({
            String name,
            void Function() arrange,
            ModerationErrorCode code,
            bool retained,
          })
        >[
          (
            name: '503 ModerationUnavailable',
            arrange: () => answerRemoval(503, {
              'error': 'ModerationUnavailable',
              'message': 'Down',
            }),
            code: ModerationErrorCode.moderationUnavailable,
            retained: true,
          ),
          (
            name: 'lost response',
            arrange: loseRemoval,
            code: ModerationErrorCode.network,
            retained: true,
          ),
          (
            name: '400 IdempotencyConflict',
            arrange: () => answerRemoval(400, {
              'error': 'IdempotencyConflict',
              'message': 'Different request',
            }),
            code: ModerationErrorCode.idempotencyConflict,
            retained: false,
          ),
        ];

    for (final row in failureRows) {
      test('B6 removal failure ${row.name} '
          '(retained: ${row.retained})', () async {
        answerState(3);
        row.arrange();

        final failed = await flow.submitPostRemoval(
          postUri: _postUri,
          code: CommunityRemovalCode.harassment,
          message: 'Be kind.',
        );

        expect(failed, isA<CommunityFlowMutationFailed>());
        final error = (failed as CommunityFlowMutationFailed).error;
        expect(error.code, row.code);
        expect(error.authority, ModerationAuthorityKind.community);
        final firstBody = requestsTo(_removePath).single.data;
        expect(firstBody, {
          'subject': 'at://did:plc:author/social.coves.community.post/p1',
          'code': 'harassment',
          'reason': 'Be kind.',
          'expectedVersion': 3,
          'idempotencyKey': 'key-1',
        });

        if (row.retained) {
          expect(flow.retainedSubmission?.idempotencyKey, 'key-1');
          expect(flow.retainedSubmission?.expectedVersion, 3);
          answerRemoval(200, _removed(4));

          final replayed = await flow.retry();

          expect(replayed, isA<CommunityFlowSucceeded>());
          expect(requestsTo(_statePath), hasLength(1));
          final posts = requestsTo(_removePath);
          expect(posts, hasLength(2));
          expect(posts.last.data, {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'code': 'harassment',
            'reason': 'Be kind.',
            'expectedVersion': 3,
            'idempotencyKey': 'key-1',
          });
          expect(flow.retainedSubmission, isNull);
        } else {
          expect(flow.retainedSubmission, isNull);
          expect(await flow.retry(), isNull);
          expect(requestsTo(_removePath), hasLength(1));

          answerState(5);
          answerRemoval(200, _removed(6));
          final next = await flow.submitPostRemoval(
            postUri: _postUri,
            code: CommunityRemovalCode.harassment,
          );

          expect(next, isA<CommunityFlowSucceeded>());
          final posts = requestsTo(_removePath);
          expect(posts, hasLength(2));
          expect(posts.last.data['idempotencyKey'], 'key-2');
          expect(posts.last.data['expectedVersion'], 5);
        }
      });
    }

    test(
      'B6 StateConflict re-reads the state and carries its version',
      () async {
        answerState(3);
        answerRemoval(409, {'error': 'StateConflict', 'message': 'Changed'});
        // The state changes between the preflight read and the re-read.
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (options.path == _removePath) {
                answerState(4);
              }
              handler.next(options);
            },
          ),
        );

        final failed = await flow.submitPostRemoval(
          postUri: _postUri,
          code: CommunityRemovalCode.spam,
        );

        expect(failed, isA<CommunityFlowMutationFailed>());
        final mutationFailed = failed as CommunityFlowMutationFailed;
        expect(mutationFailed.error.code, ModerationErrorCode.stateConflict);
        expect(mutationFailed.currentState?.version, 4);
        expect(requests.map((request) => request.path), [
          _statePath,
          _removePath,
          _statePath,
        ]);
        expect(flow.retainedSubmission, isNull);
      },
    );

    test('B6 preflight Forbidden fails as a community-authority forbidden '
        'and sends no removal', () async {
      adapter.onGet(
        _statePath,
        (server) => server.reply(403, {
          'error': 'Forbidden',
          'message': 'Not a moderator',
        }),
        queryParameters: {'subject': _postUri},
      );
      answerRemoval(200, _removed(4));

      final failed = await flow.submitPostRemoval(
        postUri: _postUri,
        code: CommunityRemovalCode.spam,
      );

      expect(failed, isA<CommunityFlowPreflightFailed>());
      final error = (failed as CommunityFlowPreflightFailed).error;
      expect(error.code, ModerationErrorCode.forbidden);
      expect(error.authority, ModerationAuthorityKind.community);
      expect(requests.map((request) => request.path), [_statePath]);
      expect(flow.retainedSubmission, isNull);
    });

    test('B4 restore reads the community state, then restores the post at '
        'that version with only subject, version and key', () async {
      answerState(3);
      answerRestore(200, _restored(4));

      final result = await flow.submitPostRestore(postUri: _postUri);

      expect(requests.map((request) => request.path), [
        _statePath,
        _restorePath,
      ]);
      expect(requests.first.method, 'GET');
      expect(requests.first.queryParameters, {'subject': _postUri});
      expect(requests.last.method, 'POST');
      // Map equality fails on any extra key: no reason, code or message.
      expect(requests.last.data, {
        'subject': 'at://did:plc:author/social.coves.community.post/p1',
        'expectedVersion': 3,
        'idempotencyKey': 'key-1',
      });
      expect(result, isA<CommunityFlowSucceeded>());
      expect((result as CommunityFlowSucceeded).result.version, 4);
    });

    group('comment subjects', () {
      void answerCommentState(int version) => adapter.onGet(
        _statePath,
        (server) => server.reply(200, {
          'community': 'did:plc:community',
          'subject': _commentUri,
          'kind': 'comment',
          'version': version,
          'comment': {'removed': false},
        }),
        queryParameters: {'subject': _commentUri},
      );

      test('B3 reads the comment community state, then removes the comment '
          'at that version with the code and trimmed message', () async {
        answerCommentState(3);
        adapter.onPost(
          _removeCommentPath,
          (server) => server.reply(200, _removed(4)),
          data: Matchers.any,
        );

        final result = await flow.submitCommentRemoval(
          commentUri: _commentUri,
          code: CommunityRemovalCode.offTopic,
          message: '  Keep replies on topic.  ',
        );

        expect(requests.map((request) => request.path), [
          _statePath,
          _removeCommentPath,
        ]);
        expect(requests.first.method, 'GET');
        expect(requests.first.queryParameters, {'subject': _commentUri});
        expect(requests.last.method, 'POST');
        expect(requests.last.data, {
          'subject': 'at://did:plc:commenter/social.coves.community.comment/c1',
          'code': 'off-topic',
          'reason': 'Keep replies on topic.',
          'expectedVersion': 3,
          'idempotencyKey': 'key-1',
        });
        expect(result, isA<CommunityFlowSucceeded>());
        expect((result as CommunityFlowSucceeded).result.version, 4);
      });

      test('B3 restore reads the comment community state, then restores the '
          'comment at that version', () async {
        answerCommentState(5);
        adapter.onPost(
          _restoreCommentPath,
          (server) => server.reply(200, _restored(6)),
          data: Matchers.any,
        );

        final result = await flow.submitCommentRestore(commentUri: _commentUri);

        expect(requests.map((request) => request.path), [
          _statePath,
          _restoreCommentPath,
        ]);
        expect(requests.first.queryParameters, {'subject': _commentUri});
        expect(requests.last.method, 'POST');
        expect(requests.last.data, {
          'subject': 'at://did:plc:commenter/social.coves.community.comment/c1',
          'expectedVersion': 5,
          'idempotencyKey': 'key-1',
        });
        expect(result, isA<CommunityFlowSucceeded>());
        expect((result as CommunityFlowSucceeded).result.version, 6);
      });

      test('B3 a message over the limit returns MessageTooLong and sends '
          'no request', () async {
        answerCommentState(3);
        adapter.onPost(
          _removeCommentPath,
          (server) => server.reply(200, _removed(4)),
          data: Matchers.any,
        );

        final result = await flow.submitCommentRemoval(
          commentUri: _commentUri,
          code: CommunityRemovalCode.spam,
          message: 'a' * 1001,
        );

        expect(result, isA<CommunityFlowMessageTooLong>());
        expect(requests, isEmpty);
      });

      test('B4 removal lost response then retry re-sends the same body and '
          'key to removeComment', () async {
        answerCommentState(3);
        adapter.onPost(
          _removeCommentPath,
          (server) => server.throws(
            503,
            DioException(
              requestOptions: RequestOptions(
                path: _removeCommentPath,
                method: 'POST',
              ),
              type: DioExceptionType.connectionError,
              message: 'Connection closed after send',
            ),
          ),
          data: Matchers.any,
        );

        final failed = await flow.submitCommentRemoval(
          commentUri: _commentUri,
          code: CommunityRemovalCode.offTopic,
          message: 'Keep replies on topic.',
        );

        expect(failed, isA<CommunityFlowMutationFailed>());
        expect(
          (failed as CommunityFlowMutationFailed).error.code,
          ModerationErrorCode.network,
        );
        expect(flow.retainedSubmission?.idempotencyKey, 'key-1');
        adapter.onPost(
          _removeCommentPath,
          (server) => server.reply(200, _removed(4)),
          data: Matchers.any,
        );

        final replayed = await flow.retry();

        expect(replayed, isA<CommunityFlowSucceeded>());
        expect(requestsTo(_statePath), hasLength(1));
        expect(requestsTo(_removeCommentPath).map((request) => request.data), [
          {
            'subject':
                'at://did:plc:commenter/social.coves.community.comment/c1',
            'code': 'off-topic',
            'reason': 'Keep replies on topic.',
            'expectedVersion': 3,
            'idempotencyKey': 'key-1',
          },
          {
            'subject':
                'at://did:plc:commenter/social.coves.community.comment/c1',
            'code': 'off-topic',
            'reason': 'Keep replies on topic.',
            'expectedVersion': 3,
            'idempotencyKey': 'key-1',
          },
        ]);
        expect(requestsTo(_removePath), isEmpty);
        expect(flow.retainedSubmission, isNull);
      });
    });

    final ambiguousRestoreRows = <({String name, void Function() arrange})>[
      (
        name: '503 ModerationUnavailable',
        arrange: () => answerRestore(503, {
          'error': 'ModerationUnavailable',
          'message': 'Down',
        }),
      ),
      (name: 'lost response', arrange: loseRestore),
    ];

    for (final row in ambiguousRestoreRows) {
      test('B4 restore failure ${row.name} then retry re-sends the same '
          'body and key', () async {
        answerState(3);
        row.arrange();

        final failed = await flow.submitPostRestore(postUri: _postUri);

        expect(failed, isA<CommunityFlowMutationFailed>());
        expect(
          (failed as CommunityFlowMutationFailed).error.authority,
          ModerationAuthorityKind.community,
        );
        answerRestore(200, _restored(4));

        final replayed = await flow.retry();

        expect(replayed, isA<CommunityFlowSucceeded>());
        expect(requestsTo(_statePath), hasLength(1));
        expect(requestsTo(_restorePath).map((request) => request.data), [
          {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'expectedVersion': 3,
            'idempotencyKey': 'key-1',
          },
          {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'expectedVersion': 3,
            'idempotencyKey': 'key-1',
          },
        ]);
        expect(requestsTo(_removePath), isEmpty);
      });
    }

    group('ban', () {
      // Fractional seconds on the clock prove the expiry drops them.
      late DateTime now;
      late CommunityModerationFlow banFlow;

      setUp(() {
        now = DateTime.utc(2026, 12, 5, 10, 0, 5, 678);
        var nextKey = 0;
        banFlow = CommunityModerationFlow(
          api,
          authority: authority,
          idempotencyKeyGenerator: () => 'key-${++nextKey}',
          clock: () => now,
        );
      });

      void answerAccountState(int version) => adapter.onGet(
        _statePath,
        (server) => server.reply(200, {
          'community': 'did:plc:community',
          'subject': 'did:plc:author',
          'kind': 'account',
          'version': version,
        }),
        queryParameters: {
          'subject': 'did:plc:author',
          'community': 'did:plc:community',
        },
      );

      void answerBan(int status, Map<String, Object> body) => adapter.onPost(
        _banPath,
        (server) => server.reply(status, body),
        data: Matchers.any,
      );

      Map<String, Object> banned(int version) => {
        'uri': 'at://did:plc:community/social.coves.community.ban/b1',
        'version': version,
        'actionId': 'action-3',
        'alreadyApplied': false,
      };

      Future<CommunityFlowResult> submit({
        String? reason,
        CommunityBanDuration duration = CommunityBanDuration.days7,
      }) => banFlow.submitBan(
        communityDid: 'did:plc:community',
        accountDid: 'did:plc:author',
        reason: reason,
        duration: duration,
      );

      test(
        'B3 reads the account state in the community, then bans at that '
        'version with the trimmed reason, the expiry and a new key',
        () async {
          answerAccountState(3);
          answerBan(200, banned(4));

          final result = await submit(reason: '  Repeated spam.  ');

          expect(requests.map((request) => request.path), [
            _statePath,
            _banPath,
          ]);
          expect(requests.first.method, 'GET');
          expect(requests.first.queryParameters, {
            'subject': 'did:plc:author',
            'community': 'did:plc:community',
          });
          expect(requests.last.method, 'POST');
          expect(requests.last.data, {
            'community': 'did:plc:community',
            'subject': 'did:plc:author',
            'reason': 'Repeated spam.',
            'expiresAt': '2026-12-12T10:00:05Z',
            'expectedVersion': 3,
            'idempotencyKey': 'key-1',
          });
          expect(result, isA<CommunityFlowSucceeded>());
          expect((result as CommunityFlowSucceeded).result.version, 4);
        },
      );

      for (final reason in [null, '', '   \n ']) {
        test(
          'B3 a permanent ban with an absent or blank reason sends neither '
          'reason nor expiresAt '
          '(${reason == null ? 'null' : '${reason.length} blank chars'})',
          () async {
            answerAccountState(3);
            answerBan(200, banned(4));

            await submit(
              reason: reason,
              duration: CommunityBanDuration.permanent,
            );

            // Map equality fails on any extra key.
            expect(requestsTo(_banPath).map((request) => request.data), [
              {
                'community': 'did:plc:community',
                'subject': 'did:plc:author',
                'expectedVersion': 3,
                'idempotencyKey': 'key-1',
              },
            ]);
          },
        );
      }

      // Limits: at most 2000 graphemes and at most 20000 UTF-8 bytes, checked
      // after trimming. U+0301 is 2 bytes and joins the preceding grapheme.
      final reasonRows = <({String name, String reason, String? sentReason})>[
        (
          name: '2000 graphemes padded with spaces is sent trimmed',
          reason: ' ${'a' * 2000} ',
          sentReason: 'a' * 2000,
        ),
        (
          name: '2001 graphemes is too long',
          reason: 'a' * 2001,
          sentReason: null,
        ),
        (
          name: 'one grapheme of 20001 bytes is too long',
          reason: 'a${'́' * 10000}',
          sentReason: null,
        ),
        (
          name: 'one grapheme of 19999 bytes is sent',
          reason: 'a${'́' * 9999}',
          sentReason: 'a${'́' * 9999}',
        ),
      ];

      for (final row in reasonRows) {
        test('B2 ban reason limit: ${row.name}', () async {
          answerAccountState(3);
          answerBan(200, banned(4));

          expect(
            CommunityModerationFlow.banReasonTooLong(row.reason),
            row.sentReason == null,
          );
          final result = await submit(reason: row.reason);

          if (row.sentReason == null) {
            expect(result, isA<CommunityFlowMessageTooLong>());
            expect(requests, isEmpty);
          } else {
            expect(result, isA<CommunityFlowSucceeded>());
            expect(requestsTo(_banPath).single.data['reason'], row.sentReason);
          }
        });
      }

      final banFailureRows =
          <
            ({
              String name,
              int status,
              String error,
              ModerationErrorCode code,
              ModerationRecovery recovery,
              String banMessage,
            })
          >[
            (
              name: 'SubjectHoldsRole',
              status: 400,
              error: 'SubjectHoldsRole',
              code: ModerationErrorCode.subjectHoldsRole,
              recovery: ModerationRecovery.clientBug,
              banMessage:
                  '@alice.test holds a role in this community. '
                  'Remove their role before banning them.',
            ),
            (
              name: 'RateLimitExceeded',
              status: 429,
              error: 'RateLimitExceeded',
              code: ModerationErrorCode.rateLimitExceeded,
              recovery: ModerationRecovery.clientBug,
              banMessage:
                  'You have reached the ban limit for now. Try again later.',
            ),
            (
              name: 'Forbidden',
              status: 403,
              error: 'Forbidden',
              code: ModerationErrorCode.forbidden,
              recovery: ModerationRecovery.reloadSubject,
              banMessage: 'You are no longer a moderator of this community.',
            ),
          ];

      for (final row in banFailureRows) {
        test('B3 ban failure ${row.name} retains nothing to retry', () async {
          answerAccountState(3);
          answerBan(row.status, {'error': row.error, 'message': 'No'});

          final failed = await submit(reason: 'Repeated spam.');

          expect(failed, isA<CommunityFlowMutationFailed>());
          final error = (failed as CommunityFlowMutationFailed).error;
          expect(error.code, row.code);
          expect(error.authority, ModerationAuthorityKind.community);
          expect(error.recovery, row.recovery);
          expect(error.banMessage('@alice.test'), row.banMessage);
          expect(await banFlow.retry(), isNull);
          expect(requestsTo(_banPath), hasLength(1));
        });
      }

      test('B3 StateConflict re-reads the account state in the community and '
          'carries its version', () async {
        answerAccountState(3);
        answerBan(409, {'error': 'StateConflict', 'message': 'Changed'});
        // The state changes between the preflight read and the re-read.
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (options.path == _banPath) {
                answerAccountState(4);
              }
              handler.next(options);
            },
          ),
        );

        final failed = await submit();

        expect(failed, isA<CommunityFlowMutationFailed>());
        final mutationFailed = failed as CommunityFlowMutationFailed;
        expect(mutationFailed.error.code, ModerationErrorCode.stateConflict);
        expect(
          mutationFailed.error.recovery,
          ModerationRecovery.reloadAndConfirm,
        );
        expect(requests.map((request) => request.path), [
          _statePath,
          _banPath,
          _statePath,
        ]);
        expect(requests.last.queryParameters, {
          'subject': 'did:plc:author',
          'community': 'did:plc:community',
        });
        expect(mutationFailed.currentState?.version, 4);
      });

      test('B3 ModerationUnavailable then retry with a later clock re-sends '
          'the same body, expiry and key', () async {
        answerAccountState(3);
        answerBan(503, {'error': 'ModerationUnavailable', 'message': 'Down'});

        final failed = await submit(reason: 'Repeated spam.');

        expect(failed, isA<CommunityFlowMutationFailed>());
        expect(
          (failed as CommunityFlowMutationFailed).error.code,
          ModerationErrorCode.moderationUnavailable,
        );
        now = DateTime.utc(2026, 12, 5, 11, 30);
        answerBan(200, banned(4));

        final replayed = await banFlow.retry();

        expect(replayed, isA<CommunityFlowSucceeded>());
        expect(requestsTo(_statePath), hasLength(1));
        const body = {
          'community': 'did:plc:community',
          'subject': 'did:plc:author',
          'reason': 'Repeated spam.',
          'expiresAt': '2026-12-12T10:00:05Z',
          'expectedVersion': 3,
          'idempotencyKey': 'key-1',
        };
        expect(requestsTo(_banPath).map((request) => request.data), [
          body,
          body,
        ]);
      });
    });

    group('unban', () {
      const accountQuery = {
        'subject': 'did:plc:alice',
        'community': 'did:plc:community1',
      };

      void answerAccountState(int version) => adapter.onGet(
        _statePath,
        (server) => server.reply(200, {
          'community': 'did:plc:community1',
          'subject': 'did:plc:alice',
          'kind': 'account',
          'version': version,
        }),
        queryParameters: accountQuery,
      );

      void answerUnban(int status, Map<String, Object> body) => adapter.onPost(
        _unbanPath,
        (server) => server.reply(status, body),
        data: Matchers.any,
      );

      const unbanned = {
        'uri': 'at://did:plc:community1/social.coves.community.unban/u1',
        'version': 5,
        'actionId': 'action-4',
        'alreadyApplied': false,
      };

      Future<CommunityFlowResult> submit() => flow.submitUnban(
        communityDid: 'did:plc:community1',
        accountDid: 'did:plc:alice',
      );

      test('B3 reads the account state in the community, then unbans at that '
          'version with a new key', () async {
        answerAccountState(4);
        answerUnban(200, unbanned);

        final result = await submit();

        expect(requests.map((request) => request.path), [
          _statePath,
          _unbanPath,
        ]);
        expect(requests.first.method, 'GET');
        expect(requests.first.queryParameters, accountQuery);
        expect(requests.last.method, 'POST');
        // Map equality fails on any extra key.
        expect(requests.last.data, {
          'community': 'did:plc:community1',
          'subject': 'did:plc:alice',
          'expectedVersion': 4,
          'idempotencyKey': 'key-1',
        });
        expect(result, isA<CommunityFlowSucceeded>());
        expect((result as CommunityFlowSucceeded).result.version, 5);
      });

      test('B3 ModerationUnavailable then retry re-sends the same body and '
          'key without a second state read', () async {
        answerAccountState(4);
        answerUnban(503, {'error': 'ModerationUnavailable', 'message': 'Down'});

        final failed = await submit();

        expect(failed, isA<CommunityFlowMutationFailed>());
        final error = (failed as CommunityFlowMutationFailed).error;
        expect(error.code, ModerationErrorCode.moderationUnavailable);
        expect(error.authority, ModerationAuthorityKind.community);
        answerUnban(200, unbanned);

        final replayed = await flow.retry();

        expect(replayed, isA<CommunityFlowSucceeded>());
        expect(requestsTo(_statePath), hasLength(1));
        const body = {
          'community': 'did:plc:community1',
          'subject': 'did:plc:alice',
          'expectedVersion': 4,
          'idempotencyKey': 'key-1',
        };
        expect(requestsTo(_unbanPath).map((request) => request.data), [
          body,
          body,
        ]);
      });

      test('B3 StateConflict re-reads the account state in the community, '
          'carries its version and keeps nothing to retry', () async {
        answerAccountState(4);
        answerUnban(409, {'error': 'StateConflict', 'message': 'Changed'});
        // The state changes between the preflight read and the re-read.
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (options.path == _unbanPath) {
                answerAccountState(6);
              }
              handler.next(options);
            },
          ),
        );

        final failed = await submit();

        expect(failed, isA<CommunityFlowMutationFailed>());
        final mutationFailed = failed as CommunityFlowMutationFailed;
        expect(mutationFailed.error.code, ModerationErrorCode.stateConflict);
        expect(
          mutationFailed.error.authority,
          ModerationAuthorityKind.community,
        );
        expect(requests.map((request) => request.path), [
          _statePath,
          _unbanPath,
          _statePath,
        ]);
        expect(requests.last.queryParameters, accountQuery);
        expect(mutationFailed.currentState?.version, 6);
        expect(await flow.retry(), isNull);
        expect(requestsTo(_unbanPath), hasLength(1));
      });

      test('B3 Forbidden fails as a community-authority forbidden and keeps '
          'nothing to retry', () async {
        answerAccountState(4);
        answerUnban(403, {'error': 'Forbidden', 'message': 'No'});

        final failed = await submit();

        expect(failed, isA<CommunityFlowMutationFailed>());
        final error = (failed as CommunityFlowMutationFailed).error;
        expect(error.code, ModerationErrorCode.forbidden);
        expect(error.authority, ModerationAuthorityKind.community);
        expect(await flow.retry(), isNull);
        expect(requestsTo(_unbanPath), hasLength(1));
      });

      test('B3 a failed state read is a preflight failure and sends no '
          'unban', () async {
        adapter.onGet(
          _statePath,
          (server) => server.reply(403, {
            'error': 'Forbidden',
            'message': 'Not a moderator',
          }),
          queryParameters: accountQuery,
        );
        answerUnban(200, unbanned);

        final failed = await submit();

        expect(failed, isA<CommunityFlowPreflightFailed>());
        final error = (failed as CommunityFlowPreflightFailed).error;
        expect(error.code, ModerationErrorCode.forbidden);
        expect(error.authority, ModerationAuthorityKind.community);
        expect(requests.map((request) => request.path), [_statePath]);
      });
    });

    group('label retraction', () {
      Map<String, Object> retracted({
        required int version,
        required bool alreadyApplied,
      }) => {
        'uri': 'at://did:plc:community/social.coves.community.contentLabel/l1',
        'version': version,
        if (!alreadyApplied) 'actionId': 'action-3',
        'alreadyApplied': alreadyApplied,
      };

      void answerRetraction(int status, Map<String, Object> body) =>
          adapter.onPost(
            _retractPath,
            (server) => server.reply(status, body),
            data: Matchers.any,
          );

      for (final alreadyApplied in [false, true]) {
        test('B3 reads the subject state, then retracts the nsfw label at '
            'that version (alreadyApplied: $alreadyApplied)', () async {
          answerState(7);
          answerRetraction(
            200,
            retracted(version: 8, alreadyApplied: alreadyApplied),
          );

          final result = await flow.submitLabelRetraction(subject: _postUri);

          expect(requests.map((request) => request.path), [
            _statePath,
            _retractPath,
          ]);
          expect(requests.first.queryParameters, {'subject': _postUri});
          expect(requests.last.data, {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'labelValue': 'nsfw',
            'expectedVersion': 7,
            'idempotencyKey': 'key-1',
          });
          expect(result, isA<CommunityFlowLabelRetracted>());
          final retraction = (result as CommunityFlowLabelRetracted).result;
          expect(retraction.alreadyApplied, alreadyApplied);
          expect(retraction.version, 8);
        });
      }

      test('B3 ModerationUnavailable then retry re-sends the identical body '
          'and key without a new state read', () async {
        answerState(7);
        answerRetraction(503, {
          'error': 'ModerationUnavailable',
          'message': 'Try later',
        });

        final failed = await flow.submitLabelRetraction(subject: _postUri);

        expect(failed, isA<CommunityFlowMutationFailed>());
        expect(
          (failed as CommunityFlowMutationFailed).error.code,
          ModerationErrorCode.moderationUnavailable,
        );
        answerRetraction(200, retracted(version: 8, alreadyApplied: false));

        final replayed = await flow.retry();

        expect(replayed, isA<CommunityFlowLabelRetracted>());
        expect(requestsTo(_statePath), hasLength(1));
        const body = {
          'subject': 'at://did:plc:author/social.coves.community.post/p1',
          'labelValue': 'nsfw',
          'expectedVersion': 7,
          'idempotencyKey': 'key-1',
        };
        expect(requestsTo(_retractPath).map((request) => request.data), [
          body,
          body,
        ]);
      });

      test('B3 StateConflict re-reads the state; the next retraction reads '
          'the state again and sends a fresh key', () async {
        answerState(7);
        answerRetraction(409, {'error': 'StateConflict', 'message': 'Changed'});
        // The state moves on between the preflight read and the re-read.
        var conflicted = false;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (options.path == _retractPath && !conflicted) {
                conflicted = true;
                answerState(9);
              }
              handler.next(options);
            },
          ),
        );

        final failed = await flow.submitLabelRetraction(subject: _postUri);

        expect(failed, isA<CommunityFlowMutationFailed>());
        final mutationFailed = failed as CommunityFlowMutationFailed;
        expect(mutationFailed.error.code, ModerationErrorCode.stateConflict);
        expect(mutationFailed.currentState?.version, 9);
        expect(flow.retainedSubmission, isNull);

        answerState(11);
        answerRetraction(200, retracted(version: 12, alreadyApplied: false));

        final next = await flow.submitLabelRetraction(subject: _postUri);

        expect(next, isA<CommunityFlowLabelRetracted>());
        expect(requests.map((request) => request.path), [
          _statePath,
          _retractPath,
          _statePath,
          _statePath,
          _retractPath,
        ]);
        expect(requestsTo(_retractPath).map((request) => request.data), [
          {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'labelValue': 'nsfw',
            'expectedVersion': 7,
            'idempotencyKey': 'key-1',
          },
          {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'labelValue': 'nsfw',
            'expectedVersion': 11,
            'idempotencyKey': 'key-2',
          },
        ]);
      });
    });

    group('community label', () {
      const cidOne = 'bafyreicidone';
      const cidTwo = 'bafyreicidtwo';

      Map<String, Object> labelled({
        required int version,
        required bool alreadyApplied,
      }) => {
        'uri': 'at://did:plc:community/social.coves.community.contentLabel/l1',
        'version': version,
        if (!alreadyApplied) 'actionId': 'action-4',
        'alreadyApplied': alreadyApplied,
      };

      void answerLabel(int status, Map<String, Object> body) => adapter.onPost(
        _labelPath,
        (server) => server.reply(status, body),
        data: Matchers.any,
      );

      for (final alreadyApplied in [false, true]) {
        test('B2 reads the subject state, then labels the shown cid nsfw at '
            'that version (alreadyApplied: $alreadyApplied)', () async {
          answerState(7);
          answerLabel(
            200,
            labelled(version: 8, alreadyApplied: alreadyApplied),
          );

          final result = await flow.submitLabel(subject: _postUri, cid: cidOne);

          expect(requests.map((request) => request.path), [
            _statePath,
            _labelPath,
          ]);
          expect(requests.first.queryParameters, {'subject': _postUri});
          expect(requests.last.data, {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'cid': 'bafyreicidone',
            'labelValue': 'nsfw',
            'expectedVersion': 7,
            'idempotencyKey': 'key-1',
          });
          expect(result, isA<CommunityFlowLabelApplied>());
          final applied = (result as CommunityFlowLabelApplied).result;
          expect(applied.alreadyApplied, alreadyApplied);
          expect(applied.version, 8);
        });
      }

      for (final row
          in <
            ({String name, int status, String error, ModerationErrorCode code})
          >[
            (
              name: 'ModerationUnavailable',
              status: 503,
              error: 'ModerationUnavailable',
              code: ModerationErrorCode.moderationUnavailable,
            ),
            (
              name: 'RateLimitExceeded',
              status: 429,
              error: 'RateLimitExceeded',
              code: ModerationErrorCode.rateLimitExceeded,
            ),
          ]) {
        test('B2 ${row.name} then retry re-sends the identical body and key '
            'without a new state read', () async {
          answerState(7);
          answerLabel(row.status, {'error': row.error, 'message': 'Later'});

          final failed = await flow.submitLabel(subject: _postUri, cid: cidOne);

          expect(failed, isA<CommunityFlowMutationFailed>());
          expect((failed as CommunityFlowMutationFailed).error.code, row.code);
          answerLabel(200, labelled(version: 8, alreadyApplied: false));

          final replayed = await flow.retry();

          expect(replayed, isA<CommunityFlowLabelApplied>());
          expect(requestsTo(_statePath), hasLength(1));
          const body = {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'cid': 'bafyreicidone',
            'labelValue': 'nsfw',
            'expectedVersion': 7,
            'idempotencyKey': 'key-1',
          };
          expect(requestsTo(_labelPath).map((request) => request.data), [
            body,
            body,
          ]);
        });
      }

      test('B3 ContentChanged retains nothing; the next label reads the state '
          'again and sends the new cid with a fresh key', () async {
        answerState(7);
        answerLabel(409, {'error': 'ContentChanged', 'message': 'Edited'});

        final failed = await flow.submitLabel(subject: _postUri, cid: cidOne);

        expect(failed, isA<CommunityFlowMutationFailed>());
        expect(
          (failed as CommunityFlowMutationFailed).error.code,
          ModerationErrorCode.contentChanged,
        );
        expect(await flow.retry(), isNull);
        expect(requestsTo(_labelPath), hasLength(1));

        answerState(9);
        answerLabel(200, labelled(version: 10, alreadyApplied: false));

        final next = await flow.submitLabel(subject: _postUri, cid: cidTwo);

        expect(next, isA<CommunityFlowLabelApplied>());
        expect(requests.map((request) => request.path), [
          _statePath,
          _labelPath,
          _statePath,
          _labelPath,
        ]);
        expect(requestsTo(_labelPath).map((request) => request.data), [
          {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'cid': 'bafyreicidone',
            'labelValue': 'nsfw',
            'expectedVersion': 7,
            'idempotencyKey': 'key-1',
          },
          {
            'subject': 'at://did:plc:author/social.coves.community.post/p1',
            'cid': 'bafyreicidtwo',
            'labelValue': 'nsfw',
            'expectedVersion': 9,
            'idempotencyKey': 'key-2',
          },
        ]);
      });
    });

    group('appeal denial', () {
      const body = {'appealId': '41', 'idempotencyKey': 'key-1'};

      void answerDenial(int status, Map<String, Object> answer) =>
          adapter.onPost(
            _denyPath,
            (server) => server.reply(status, answer),
            data: Matchers.any,
          );

      void answerDenied() => answerDenial(200, {
        'appealId': '41',
        'status': 'resolved',
        'outcome': 'denied',
        'resolvedAt': '2026-12-08T10:15:00Z',
      });

      test('B4 sends denyAppeal with the appeal and a key and no state read, '
          'and returns the decided appeal', () async {
        answerDenied();

        final result = await flow.submitAppealDenial(appealId: '41');

        expect(requests.map((request) => request.path), [_denyPath]);
        expect(requests.single.data, body);
        expect(result, isA<CommunityFlowAppealDenied>());
        final denial = (result as CommunityFlowAppealDenied).result;
        expect(denial.appealId, '41');
        expect(denial.status, 'resolved');
        expect(denial.outcome, 'denied');
        expect(denial.resolvedAt, DateTime.utc(2026, 12, 8, 10, 15));
      });

      test('B4 a network failure then retry re-sends the same body and '
          'key', () async {
        adapter.onPost(
          _denyPath,
          (server) => server.throws(
            503,
            DioException(
              requestOptions: RequestOptions(path: _denyPath, method: 'POST'),
              type: DioExceptionType.connectionError,
              message: 'Connection closed after send',
            ),
          ),
          data: Matchers.any,
        );

        final failed = await flow.submitAppealDenial(appealId: '41');

        expect(failed, isA<CommunityFlowMutationFailed>());
        expect(
          (failed as CommunityFlowMutationFailed).error.code,
          ModerationErrorCode.network,
        );
        answerDenied();

        final replayed = await flow.retry();

        expect(replayed, isA<CommunityFlowAppealDenied>());
        expect(requestsTo(_denyPath).map((request) => request.data), [
          body,
          body,
        ]);
      });

      for (final row in [
        (status: 409, error: 'AppealAlreadyResolved'),
        (status: 404, error: 'AppealNotFound'),
      ]) {
        test('B4 ${row.error} is an already-decided answer with '
            'nothing to retry', () async {
          answerDenial(row.status, {
            'error': row.error,
            'message': 'Already decided',
          });

          final result = await flow.submitAppealDenial(appealId: '41');

          expect(result, isA<CommunityFlowAppealAlreadyDecided>());
          expect(await flow.retry(), isNull);
          expect(requestsTo(_denyPath), hasLength(1));
        });
      }

      test('B4 a ModerationUnavailable, then a RateLimitExceeded on retry, '
          'then retry again re-sends the same key each time', () async {
        answerDenial(503, {
          'error': 'ModerationUnavailable',
          'message': 'Unavailable',
        });

        final unavailable = await flow.submitAppealDenial(appealId: '41');
        expect(unavailable, isA<CommunityFlowMutationFailed>());
        answerDenial(429, {'error': 'RateLimitExceeded', 'message': 'Slow'});
        final limited = await flow.retry();
        expect(limited, isA<CommunityFlowMutationFailed>());
        expect(
          (limited! as CommunityFlowMutationFailed).error.code,
          ModerationErrorCode.rateLimitExceeded,
        );
        answerDenied();
        final denied = await flow.retry();

        expect(denied, isA<CommunityFlowAppealDenied>());
        expect(requestsTo(_denyPath).map((request) => request.data), [
          body,
          body,
          body,
        ]);
      });

      test('B4 Forbidden fails as a community-authority forbidden with '
          'nothing to retry', () async {
        answerDenial(403, {'error': 'Forbidden', 'message': 'Not a moderator'});

        final result = await flow.submitAppealDenial(appealId: '41');

        expect(result, isA<CommunityFlowMutationFailed>());
        final error = (result as CommunityFlowMutationFailed).error;
        expect(error.code, ModerationErrorCode.forbidden);
        expect(error.authority, ModerationAuthorityKind.community);
        expect(await flow.retry(), isNull);
        expect(requestsTo(_denyPath), hasLength(1));
      });
    });
  });

  group('invitation answers', () {
    late FakeAuthProvider auth;
    late MockCovesApiService mockApi;
    late ViewerAuthorityProvider sessionAuthority;
    late CommunityModerationFlow invitationFlow;
    late Future<List<ViewerInvitation>> Function() listAnswer;
    late Future<RosterMutationResult> Function() acceptAnswer;

    ViewerInvitation invitationItem(String id, int rosterVersion) =>
        ViewerInvitation(
          invitation: InvitationView(
            id: id,
            community: 'did:plc:community1',
            subject: 'did:plc:invitee-a',
            role: CommunityRole.moderator,
            inviter: 'did:plc:owner',
            createdAt: DateTime.utc(2026, 12, 5, 12),
            expiresAt: DateTime.utc(2026, 12, 12, 12),
          ),
          rosterVersion: rosterVersion,
        );

    const accepted = RosterMutationResult(
      community: 'did:plc:community1',
      subject: 'did:plc:invitee-a',
      version: 8,
    );

    ApiException unavailable() => ApiException(
      'Down',
      statusCode: 503,
      errorCode: 'ModerationUnavailable',
    );

    List<({String invitation, int expectedVersion, String key})> acceptsSent() {
      final captured = verify(
        mockApi.acceptInvitation(
          invitation: captureAnyNamed('invitation'),
          expectedVersion: captureAnyNamed('expectedVersion'),
          idempotencyKey: captureAnyNamed('idempotencyKey'),
        ),
      ).captured;
      return [
        for (var i = 0; i < captured.length; i += 3)
          (
            invitation: captured[i] as String,
            expectedVersion: captured[i + 1] as int,
            key: captured[i + 2] as String,
          ),
      ];
    }

    setUp(() async {
      auth = FakeAuthProvider(signedInDid: 'did:plc:invitee-a');
      mockApi = MockCovesApiService();
      when(mockApi.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
      listAnswer = () async => [
        invitationItem('inv-0', 3),
        invitationItem('inv-1', 7),
      ];
      acceptAnswer = () async => accepted;
      when(mockApi.listViewerInvitations()).thenAnswer((_) => listAnswer());
      when(
        mockApi.acceptInvitation(
          invitation: anyNamed('invitation'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer((_) => acceptAnswer());
      when(
        mockApi.declineInvitation(
          invitation: anyNamed('invitation'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer((_) async {});
      sessionAuthority = ViewerAuthorityProvider(
        apiService: mockApi,
        authProvider: auth,
      );
      addTearDown(() {
        sessionAuthority.dispose();
        auth.dispose();
      });
      await pumpEventQueue();
      var nextKey = 0;
      invitationFlow = CommunityModerationFlow(
        mockApi,
        authority: sessionAuthority,
        idempotencyKeyGenerator: () => 'key-${++nextKey}',
      );
    });

    test('B3 accept sends the listed roster version and a key and returns '
        'the roster result', () async {
      final result = await invitationFlow.submitInvitationAnswer(
        invitationId: 'inv-1',
        answer: CommunityInvitationAnswer.accept,
      );

      expect(acceptsSent(), [
        (invitation: 'inv-1', expectedVersion: 7, key: 'key-1'),
      ]);
      expect(result, isA<CommunityFlowInvitationAnswered>());
      final roster = (result as CommunityFlowInvitationAnswered).roster;
      expect(roster?.community, 'did:plc:community1');
      expect(roster?.subject, 'did:plc:invitee-a');
      expect(roster?.version, 8);
    });

    test('B3 decline sends the listed roster version and a key', () async {
      final result = await invitationFlow.submitInvitationAnswer(
        invitationId: 'inv-1',
        answer: CommunityInvitationAnswer.decline,
      );

      verify(
        mockApi.declineInvitation(
          invitation: 'inv-1',
          expectedVersion: 7,
          idempotencyKey: 'key-1',
        ),
      );
      expect(result, isA<CommunityFlowInvitationAnswered>());
      expect((result as CommunityFlowInvitationAnswered).roster, isNull);
    });

    for (final answer in CommunityInvitationAnswer.values) {
      test('B3 ${answer.name} of an invitation missing from the list sends '
          'nothing and is closed', () async {
        listAnswer = () async => [invitationItem('inv-0', 3)];

        final result = await invitationFlow.submitInvitationAnswer(
          invitationId: 'inv-1',
          answer: answer,
        );

        expect(result, isA<CommunityFlowInvitationClosed>());
        verifyNever(
          mockApi.acceptInvitation(
            invitation: anyNamed('invitation'),
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
          ),
        );
        verifyNever(
          mockApi.declineInvitation(
            invitation: anyNamed('invitation'),
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
          ),
        );
      });
    }

    test('B3 accept failing with ModerationUnavailable then retry re-sends '
        'the same invitation, version and key without re-reading the '
        'list', () async {
      acceptAnswer = () async => throw unavailable();

      final failed = await invitationFlow.submitInvitationAnswer(
        invitationId: 'inv-1',
        answer: CommunityInvitationAnswer.accept,
      );

      expect(failed, isA<CommunityFlowMutationFailed>());
      expect(
        (failed as CommunityFlowMutationFailed).error.code,
        ModerationErrorCode.moderationUnavailable,
      );
      acceptAnswer = () async => accepted;

      final replayed = await invitationFlow.retry();

      expect(replayed, isA<CommunityFlowInvitationAnswered>());
      expect(acceptsSent(), [
        (invitation: 'inv-1', expectedVersion: 7, key: 'key-1'),
        (invitation: 'inv-1', expectedVersion: 7, key: 'key-1'),
      ]);
      verify(mockApi.listViewerInvitations()).called(1);
    });

    test('B3 an account switch while the list read is in flight sends no '
        'answer and is a stale session', () async {
      final heldList = Completer<List<ViewerInvitation>>();
      listAnswer = () => heldList.future;

      final pending = invitationFlow.submitInvitationAnswer(
        invitationId: 'inv-1',
        answer: CommunityInvitationAnswer.accept,
      );
      await pumpEventQueue();
      auth.setSignedInDid('did:plc:invitee-b');
      heldList.complete([invitationItem('inv-1', 7)]);

      expect(await pending, isA<CommunityFlowStaleSession>());
      verifyNever(
        mockApi.acceptInvitation(
          invitation: anyNamed('invitation'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      );
    });

    test('B3 an accept answer returning after an account switch is a stale '
        'session with nothing to retry', () async {
      final heldAccept = Completer<RosterMutationResult>();
      acceptAnswer = () => heldAccept.future;

      final pending = invitationFlow.submitInvitationAnswer(
        invitationId: 'inv-1',
        answer: CommunityInvitationAnswer.accept,
      );
      await pumpEventQueue();
      auth.setSignedInDid('did:plc:invitee-b');
      heldAccept.complete(accepted);

      expect(await pending, isA<CommunityFlowStaleSession>());
      expect(await invitationFlow.retry(), isNull);
    });

    for (final aSucceeds in [true, false]) {
      test('B3 a late ${aSucceeds ? 'success' : 'failure'} of the previous '
          "account's accept keeps the current account's Retry", () async {
        final heldAcceptA = Completer<RosterMutationResult>();
        acceptAnswer = () => heldAcceptA.future;

        final pendingA = invitationFlow.submitInvitationAnswer(
          invitationId: 'inv-1',
          answer: CommunityInvitationAnswer.accept,
        );
        await pumpEventQueue();
        auth.setSignedInDid('did:plc:invitee-b');
        await pumpEventQueue();
        listAnswer = () async => [invitationItem('inv-2', 11)];
        acceptAnswer = () async => throw unavailable();

        final failedB = await invitationFlow.submitInvitationAnswer(
          invitationId: 'inv-2',
          answer: CommunityInvitationAnswer.accept,
        );
        expect(failedB, isA<CommunityFlowMutationFailed>());

        if (aSucceeds) {
          heldAcceptA.complete(accepted);
        } else {
          heldAcceptA.completeError(unavailable());
        }
        expect(await pendingA, isA<CommunityFlowStaleSession>());

        acceptAnswer = () async => accepted;
        final replayed = await invitationFlow.retry();

        expect(replayed, isA<CommunityFlowInvitationAnswered>());
        expect(acceptsSent(), [
          (invitation: 'inv-1', expectedVersion: 7, key: 'key-1'),
          (invitation: 'inv-2', expectedVersion: 11, key: 'key-2'),
          (invitation: 'inv-2', expectedVersion: 11, key: 'key-2'),
        ]);
      });
    }
  });

  group('team submissions', () {
    late FakeAuthProvider auth;
    late MockCovesApiService mockApi;
    late ViewerAuthorityProvider sessionAuthority;
    late CommunityModerationFlow teamFlow;
    late List<Map<String, Object?>> stateReads;
    late List<Map<String, Object?>> sent;
    late Future<CommunityModerationState> Function() stateAnswer;
    ApiException? sendFailure;

    const community = 'did:plc:community1';

    final invitationResult = CommunityInvitationResult(
      invitation: InvitationView(
        id: 'inv-1',
        community: community,
        subject: 'did:plc:carol',
        role: CommunityRole.moderator,
        inviter: 'did:plc:owner1',
        createdAt: DateTime.utc(2026, 12, 6, 12),
        expiresAt: DateTime.utc(2026, 12, 13, 12),
      ),
      version: 8,
    );
    const rosterResult = RosterMutationResult(
      community: community,
      subject: 'did:plc:bob',
      version: 8,
    );

    Future<T> record<T>(String method, Invocation invocation, T result) async {
      sent.add({
        'method': method,
        for (final entry in invocation.namedArguments.entries)
          // Symbol('community') prints as Symbol("community").
          entry.key.toString().split('"')[1]: entry.value,
      });
      final failure = sendFailure;
      if (failure != null) {
        throw failure;
      }
      return result;
    }

    setUp(() async {
      auth = FakeAuthProvider(signedInDid: 'did:plc:owner1');
      mockApi = MockCovesApiService();
      stateReads = [];
      sent = [];
      sendFailure = null;
      stateAnswer = () async => const CommunityModerationState(
        community: community,
        subject: community,
        kind: CommunityModerationKind.roster,
        version: 7,
        roster: CommunityRosterState(
          owner: 'did:plc:owner1',
          moderators: ['did:plc:bob'],
        ),
      );
      when(mockApi.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
      when(mockApi.getCommunityState(any, community: anyNamed('community')))
          .thenAnswer((invocation) {
            stateReads.add({
              'subject': invocation.positionalArguments.single,
              'community': invocation.namedArguments[#community],
            });
            return stateAnswer();
          });
      when(
        mockApi.inviteModerator(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer(
        (invocation) => record('inviteModerator', invocation, invitationResult),
      );
      when(
        mockApi.offerOwnership(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer(
        (invocation) => record('offerOwnership', invocation, invitationResult),
      );
      when(
        mockApi.removeModerator(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer(
        (invocation) => record('removeModerator', invocation, rosterResult),
      );
      when(
        mockApi.resignModerator(
          community: anyNamed('community'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer(
        (invocation) => record('resignModerator', invocation, rosterResult),
      );
      sessionAuthority = ViewerAuthorityProvider(
        apiService: mockApi,
        authProvider: auth,
      );
      addTearDown(() {
        sessionAuthority.dispose();
        auth.dispose();
      });
      await pumpEventQueue();
      var nextKey = 0;
      teamFlow = CommunityModerationFlow(
        mockApi,
        authority: sessionAuthority,
        idempotencyKeyGenerator: () => 'key-${++nextKey}',
      );
    });

    final rows = [
      (
        name: 'invite',
        submit: (CommunityModerationFlow flow) => flow.submitModeratorInvite(
          communityDid: community,
          subject: 'carol.test',
        ),
        body: <String, Object?>{
          'method': 'inviteModerator',
          'community': community,
          'subject': 'carol.test',
          'expectedVersion': 7,
          'idempotencyKey': 'key-1',
        },
        sentVersion: (CommunityFlowResult result) =>
            (result as CommunityFlowTeamInvitationSent).result.version,
      ),
      (
        name: 'ownership offer',
        submit: (CommunityModerationFlow flow) => flow.submitOwnershipOffer(
          communityDid: community,
          subject: 'dave.test',
        ),
        body: <String, Object?>{
          'method': 'offerOwnership',
          'community': community,
          'subject': 'dave.test',
          'expectedVersion': 7,
          'idempotencyKey': 'key-1',
        },
        sentVersion: (CommunityFlowResult result) =>
            (result as CommunityFlowTeamInvitationSent).result.version,
      ),
      (
        name: 'moderator removal',
        submit: (CommunityModerationFlow flow) => flow.submitModeratorRemoval(
          communityDid: community,
          moderatorDid: 'did:plc:bob',
        ),
        body: <String, Object?>{
          'method': 'removeModerator',
          'community': community,
          'subject': 'did:plc:bob',
          'expectedVersion': 7,
          'idempotencyKey': 'key-1',
        },
        sentVersion: (CommunityFlowResult result) =>
            (result as CommunityFlowRosterChanged).result.version,
      ),
      (
        name: 'resignation',
        submit: (CommunityModerationFlow flow) =>
            flow.submitResignation(communityDid: community),
        body: <String, Object?>{
          'method': 'resignModerator',
          'community': community,
          'expectedVersion': 7,
          'idempotencyKey': 'key-1',
        },
        sentVersion: (CommunityFlowResult result) =>
            (result as CommunityFlowRosterChanged).result.version,
      ),
    ];

    for (final row in rows) {
      test('B2 ${row.name} reads the roster state of the community, then '
          'sends at the served version with a fresh key', () async {
        final result = await row.submit(teamFlow);

        expect(stateReads, [
          {'subject': community, 'community': community},
        ]);
        expect(sent, [row.body]);
        expect(row.sentVersion(result), 8);
      });

      for (final ambiguous in [
        (
          name: 'ModerationUnavailable',
          error: ApiException(
            'Down',
            statusCode: 503,
            errorCode: 'ModerationUnavailable',
          ),
        ),
        (name: 'a network failure', error: NetworkException('Lost')),
      ]) {
        test('B2 ${row.name} failing with ${ambiguous.name} then retry '
            're-sends the identical body and key', () async {
          sendFailure = ambiguous.error;

          final failed = await row.submit(teamFlow);

          expect(failed, isA<CommunityFlowMutationFailed>());
          sendFailure = null;

          final replayed = await teamFlow.retry();

          expect(sent, [row.body, row.body]);
          expect(row.sentVersion(replayed!), 8);
        });
      }

      test('B2 ${row.name} failing with InviteeHasRole retains nothing to '
          'retry', () async {
        sendFailure = ApiException(
          'Has role',
          statusCode: 400,
          errorCode: 'InviteeHasRole',
        );

        final failed = await row.submit(teamFlow);
        final replayed = await teamFlow.retry();

        expect(sent, [row.body]);
        expect(
          (failed as CommunityFlowMutationFailed).error.code,
          ModerationErrorCode.inviteeHasRole,
        );
        expect(replayed, isNull);
      });

      test('B2 ${row.name} with a failed state read is a preflight failure '
          'and sends nothing', () async {
        stateAnswer = () async => throw ApiException(
          'Down',
          statusCode: 503,
          errorCode: 'ModerationUnavailable',
        );

        final result = await row.submit(teamFlow);

        expect(result, isA<CommunityFlowPreflightFailed>());
        expect(sent, isEmpty);
      });
    }
  });

  group('report dismissal', () {
    late FakeAuthProvider auth;
    late MockCovesApiService mockApi;
    late ViewerAuthorityProvider sessionAuthority;
    late CommunityModerationFlow dismissFlow;
    late List<Map<String, Object?>> sent;
    ApiException? sendFailure;

    const community = 'did:plc:community1';
    const blockedPostUri = 'at://did:plc:carol/social.coves.community.post/p2';
    const body = <String, Object?>{
      'community': 'did:plc:community1',
      'subject': 'at://did:plc:carol/social.coves.community.post/p2',
      'idempotencyKey': 'key-1',
    };

    setUp(() async {
      auth = FakeAuthProvider(signedInDid: 'did:plc:owner1');
      mockApi = MockCovesApiService();
      sent = [];
      sendFailure = null;
      when(mockApi.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
      when(
        mockApi.dismissReports(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer((invocation) async {
        sent.add({
          for (final entry in invocation.namedArguments.entries)
            // Symbol('community') prints as Symbol("community").
            entry.key.toString().split('"')[1]: entry.value,
        });
        final failure = sendFailure;
        if (failure != null) {
          throw failure;
        }
        return 2;
      });
      sessionAuthority = ViewerAuthorityProvider(
        apiService: mockApi,
        authProvider: auth,
      );
      addTearDown(() {
        sessionAuthority.dispose();
        auth.dispose();
      });
      await pumpEventQueue();
      var nextKey = 0;
      dismissFlow = CommunityModerationFlow(
        mockApi,
        authority: sessionAuthority,
        idempotencyKeyGenerator: () => 'key-${++nextKey}',
      );
    });

    Future<CommunityFlowResult> submit() => dismissFlow.submitReportDismissal(
      communityDid: community,
      subject: blockedPostUri,
    );

    test('B2 sends dismissReports with a fresh key and no state read and '
        'returns the dismissed count', () async {
      final result = await submit();

      expect(sent, [body]);
      verifyNever(
        mockApi.getCommunityState(any, community: anyNamed('community')),
      );
      expect(result, isA<CommunityFlowReportsDismissed>());
      expect((result as CommunityFlowReportsDismissed).dismissedCount, 2);
    });

    for (final ambiguous in [
      (
        name: 'ModerationUnavailable',
        error: ApiException(
          'Down',
          statusCode: 503,
          errorCode: 'ModerationUnavailable',
        ),
      ),
      (name: 'a network failure', error: NetworkException('Lost')),
    ]) {
      test('B2 failing with ${ambiguous.name} then retry re-sends the '
          'identical body and key', () async {
        sendFailure = ambiguous.error;

        final failed = await submit();

        expect(failed, isA<CommunityFlowMutationFailed>());
        expect(
          (failed as CommunityFlowMutationFailed).error.authority,
          ModerationAuthorityKind.community,
        );
        sendFailure = null;

        final replayed = await dismissFlow.retry();

        expect(sent, [body, body]);
        expect(replayed, isA<CommunityFlowReportsDismissed>());
      });
    }

    test('B2 failing with IdempotencyConflict is an idempotencyConflict '
        'failure with nothing to retry', () async {
      sendFailure = ApiException(
        'Conflict',
        statusCode: 409,
        errorCode: 'IdempotencyConflict',
      );

      final failed = await submit();
      final replayed = await dismissFlow.retry();

      expect(failed, isA<CommunityFlowMutationFailed>());
      expect(
        (failed as CommunityFlowMutationFailed).error.code,
        ModerationErrorCode.idempotencyConflict,
      );
      expect(replayed, isNull);
      expect(sent, [body]);
    });
  });
}
