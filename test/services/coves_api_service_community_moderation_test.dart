import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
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

  group('getCommunityState service contract', () {
    const subjectUri = 'at://did:plc:author/social.coves.community.post/p1';

    test('B2 GETs the state for the subject and parses it', () async {
      adapter.onGet(
        '/xrpc/social.coves.moderation.getCommunityState',
        (server) => server.reply(200, {
          'community': 'did:plc:community',
          'subject': subjectUri,
          'kind': 'post',
          'version': 3,
          'post': {'status': 'accepted'},
        }),
        queryParameters: {'subject': subjectUri},
      );

      final state = await service.getCommunityState(subjectUri);

      expect(requests, hasLength(1));
      expect(requests.single.method, 'GET');
      expect(
        requests.single.path,
        '/xrpc/social.coves.moderation.getCommunityState',
      );
      expect(requests.single.queryParameters, {
        'subject': 'at://did:plc:author/social.coves.community.post/p1',
      });
      expect(state.version, 3);
      expect(state.postStatus, CommunityPostStatus.accepted);
    });

    for (final row in [
      (name: 'missing version', version: null),
      (name: 'string version', version: '3'),
      (name: 'fractional version', version: 3.5),
    ]) {
      test('B2 ${row.name} throws ApiException', () async {
        adapter.onGet(
          '/xrpc/social.coves.moderation.getCommunityState',
          (server) => server.reply(200, {
            'community': 'did:plc:community',
            'subject': subjectUri,
            'kind': 'post',
            'version': ?row.version,
            'post': {'status': 'accepted'},
          }),
          queryParameters: {'subject': subjectUri},
        );

        await expectLater(
          service.getCommunityState(subjectUri),
          throwsA(isA<ApiException>()),
        );
      });
    }
  });

  group('ban service contract', () {
    test('B3 getCommunityState sends the community with the account '
        'subject', () async {
      adapter.onGet(
        '/xrpc/social.coves.moderation.getCommunityState',
        (server) => server.reply(200, {
          'community': 'did:plc:community',
          'subject': 'did:plc:author',
          'kind': 'account',
          'version': 6,
        }),
        queryParameters: {
          'subject': 'did:plc:author',
          'community': 'did:plc:community',
        },
      );

      // A request without the community matches no route and fails, so the
      // query is checked before the outcome.
      final state = await service
          .getCommunityState('did:plc:author', community: 'did:plc:community')
          .then<CommunityModerationState?>(
            (state) => state,
            onError: (Object _) => null,
          );

      expect(requests.single.queryParameters, {
        'subject': 'did:plc:author',
        'community': 'did:plc:community',
      });
      expect(state?.version, 6);
    });

    for (final row in [
      (
        name: 'with a reason and an expiry',
        reason: 'Repeated spam.' as String?,
        expiresAt: '2026-12-12T10:00:05Z' as String?,
        body: <String, Object>{
          'community': 'did:plc:community',
          'subject': 'did:plc:author',
          'reason': 'Repeated spam.',
          'expiresAt': '2026-12-12T10:00:05Z',
          'expectedVersion': 6,
          'idempotencyKey': 'key-1',
        },
      ),
      (
        name: 'permanent without a reason',
        reason: null as String?,
        expiresAt: null as String?,
        body: <String, Object>{
          'community': 'did:plc:community',
          'subject': 'did:plc:author',
          'expectedVersion': 6,
          'idempotencyKey': 'key-1',
        },
      ),
    ]) {
      test('B3 banAccount POSTs the body ${row.name} and parses the '
          'result', () async {
        adapter.onPost(
          '/xrpc/social.coves.community.banAccount',
          (server) => server.reply(200, {
            'uri': 'at://did:plc:community/social.coves.community.ban/b1',
            'version': 7,
            'actionId': 'action-3',
            'alreadyApplied': true,
          }),
          data: Matchers.any,
        );

        final result = await service.banAccount(
          community: 'did:plc:community',
          subject: 'did:plc:author',
          reason: row.reason,
          expiresAt: row.expiresAt,
          expectedVersion: 6,
          idempotencyKey: 'key-1',
        );

        expect(requests.single.method, 'POST');
        expect(requests.single.path, '/xrpc/social.coves.community.banAccount');
        // Map equality fails on any extra key, null fields included.
        expect(requests.single.data, row.body);
        expect(
          result.uri,
          'at://did:plc:community/social.coves.community.ban/b1',
        );
        expect(result.version, 7);
        expect(result.alreadyApplied, isTrue);
      });
    }
  });

  group('listBans and unbanAccount service contract', () {
    const listBansPath = '/xrpc/social.coves.community.listBans';
    const unbanPath = '/xrpc/social.coves.community.unbanAccount';

    for (final row in [
      (
        name: 'with limit and cursor',
        limit: 25 as int?,
        cursor: 'c1' as String?,
        query: <String, Object>{
          'community': 'did:plc:community1',
          'limit': 25,
          'cursor': 'c1',
        },
      ),
      (
        name: 'without limit or cursor',
        limit: null as int?,
        cursor: null as String?,
        query: <String, Object>{'community': 'did:plc:community1'},
      ),
    ]) {
      test('B4 listBans GETs its path ${row.name} and decodes the '
          'page', () async {
        adapter.onGet(
          listBansPath,
          (server) => server.reply(200, {
            'bans': [
              {
                'subject': 'did:plc:alice',
                'uri': 'at://did:plc:community1/social.coves.community.ban/b1',
                'reason': 'spam',
                'active': true,
              },
            ],
            'cursor': 'c2',
          }),
          queryParameters: row.query,
        );

        // A request with other query parameters matches no route and fails,
        // so the query is checked before the outcome.
        final page = await service
            .listBans(
              community: 'did:plc:community1',
              limit: row.limit,
              cursor: row.cursor,
            )
            .then<CommunityBansPage?>(
              (page) => page,
              onError: (Object _) => null,
            );

        expect(requests.single.method, 'GET');
        expect(requests.single.path, listBansPath);
        // Map equality fails on any extra key, null fields included.
        expect(requests.single.queryParameters, row.query);
        expect([for (final ban in page!.bans) ban.subject], ['did:plc:alice']);
        expect(page.cursor, 'c2');
      });
    }

    test('B4 unbanAccount POSTs exactly community, subject, expectedVersion '
        'and idempotencyKey and parses the result', () async {
      adapter.onPost(
        unbanPath,
        (server) => server.reply(200, {
          'uri': 'at://did:plc:community1/social.coves.community.unban/u1',
          'version': 5,
          'actionId': 'action-4',
          'alreadyApplied': true,
        }),
        data: Matchers.any,
      );

      final result = await service.unbanAccount(
        community: 'did:plc:community1',
        subject: 'did:plc:alice',
        expectedVersion: 4,
        idempotencyKey: 'key-1',
      );

      expect(requests.single.method, 'POST');
      expect(requests.single.path, unbanPath);
      // Map equality fails on any extra key.
      expect(requests.single.data, {
        'community': 'did:plc:community1',
        'subject': 'did:plc:alice',
        'expectedVersion': 4,
        'idempotencyKey': 'key-1',
      });
      expect(
        result.uri,
        'at://did:plc:community1/social.coves.community.unban/u1',
      );
      expect(result.version, 5);
      expect(result.alreadyApplied, isTrue);
    });

    group('debug log redaction', () {
      late List<String> logLines;
      late DebugPrintCallback originalDebugPrint;

      setUp(() {
        logLines = <String>[];
        originalDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          logLines.add(message ?? '');
        };
      });

      tearDown(() => debugPrint = originalDebugPrint);

      for (final row in [
        (
          name: 'unbanAccount',
          path: unbanPath,
          answer: () => adapter.onPost(
            unbanPath,
            (server) => server.reply(200, {
              'uri': 'at://did:plc:community1/RESPONSE-URI-MARKER',
              'version': 5,
              'actionId': 'RESPONSE-ACTION-MARKER',
              'alreadyApplied': false,
            }),
            data: Matchers.any,
          ),
          send: (CovesApiService service) => service.unbanAccount(
            community: 'did:plc:BODY-COMMUNITY-MARKER',
            subject: 'did:plc:BODY-SUBJECT-MARKER',
            expectedVersion: 4,
            idempotencyKey: 'BODY-KEY-MARKER',
          ),
          markers: [
            'BODY-COMMUNITY-MARKER',
            'BODY-SUBJECT-MARKER',
            'BODY-KEY-MARKER',
            'RESPONSE-URI-MARKER',
            'RESPONSE-ACTION-MARKER',
          ],
        ),
        (
          name: 'listBans',
          path: listBansPath,
          answer: () => adapter.onGet(
            listBansPath,
            (server) => server.reply(200, {
              'bans': [
                {
                  'subject': 'did:plc:LIST-SUBJECT-MARKER',
                  'uri': 'at://did:plc:community1/LIST-URI-MARKER',
                  'reason': 'LIST-REASON-MARKER',
                  'active': true,
                },
              ],
            }),
            queryParameters: {'community': 'did:plc:community1'},
          ),
          send: (CovesApiService service) =>
              service.listBans(community: 'did:plc:community1'),
          markers: [
            'LIST-SUBJECT-MARKER',
            'LIST-URI-MARKER',
            'LIST-REASON-MARKER',
          ],
        ),
      ]) {
        test('B4 ${row.name} logs metadata only', () async {
          row.answer();

          await row.send(service);

          final output = logLines.join('\n');
          expect(output, contains(row.path));
          for (final marker in row.markers) {
            expect(output, isNot(contains(marker)), reason: marker);
          }
        });
      }
    });
  });

  group('listReports and dismissReports service contract', () {
    const listReportsPath = '/xrpc/social.coves.community.listReports';
    const dismissPath = '/xrpc/social.coves.community.dismissReports';
    const blockedPostUri = 'at://did:plc:carol/social.coves.community.post/p2';

    for (final row in [
      (
        name: 'with limit and cursor',
        limit: 25 as int?,
        cursor: 'c1' as String?,
        query: <String, Object>{
          'community': 'did:plc:community1',
          'limit': 25,
          'cursor': 'c1',
        },
      ),
      (
        name: 'without a cursor',
        limit: 25 as int?,
        cursor: null as String?,
        query: <String, Object>{'community': 'did:plc:community1', 'limit': 25},
      ),
    ]) {
      test('B2 listReports GETs its path ${row.name} and decodes the '
          'page', () async {
        adapter.onGet(
          listReportsPath,
          (server) => server.reply(200, {
            'reports': [
              {
                'subject': blockedPostUri,
                'subjectType': 'post',
                'postState': 'blocked',
                'reasons': ['spam'],
                'reportCount': 2,
                'firstReportedAt': '2026-12-03T12:00:00Z',
                'lastReportedAt': '2026-12-04T12:00:00Z',
              },
            ],
            'cursor': 'c2',
          }),
          queryParameters: row.query,
        );

        // A request with other query parameters matches no route and fails,
        // so the query is checked before the outcome.
        final page = await service
            .listReports(
              community: 'did:plc:community1',
              limit: row.limit,
              cursor: row.cursor,
            )
            .then<CommunityReportsPage?>(
              (page) => page,
              onError: (Object _) => null,
            );

        expect(requests, hasLength(1));
        expect(requests.single.method, 'GET');
        expect(requests.single.path, listReportsPath);
        // Map equality fails on any extra key, null fields included.
        expect(requests.single.queryParameters, row.query);
        expect(
          [for (final entry in page!.reports) entry.subject],
          ['at://did:plc:carol/social.coves.community.post/p2'],
        );
        expect(page.reports.single.postState, 'blocked');
        expect(page.reports.single.reportCount, 2);
        expect(page.cursor, 'c2');
      });
    }

    test('B2 dismissReports POSTs exactly community, subject and '
        'idempotencyKey and returns dismissedCount', () async {
      adapter.onPost(
        dismissPath,
        (server) => server.reply(200, {'dismissedCount': 3}),
        data: Matchers.any,
      );

      final dismissed = await service
          .dismissReports(
            community: 'did:plc:community1',
            subject: blockedPostUri,
            idempotencyKey: 'key-1',
          )
          .then<int?>((count) => count, onError: (Object _) => null);

      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(requests.single.path, dismissPath);
      // Map equality fails on any extra key.
      expect(requests.single.data, {
        'community': 'did:plc:community1',
        'subject': 'at://did:plc:carol/social.coves.community.post/p2',
        'idempotencyKey': 'key-1',
      });
      expect(dismissed, 3);
    });

    group('debug log redaction', () {
      late List<String> logLines;
      late DebugPrintCallback originalDebugPrint;

      setUp(() {
        logLines = <String>[];
        originalDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          logLines.add(message ?? '');
        };
      });

      tearDown(() => debugPrint = originalDebugPrint);

      for (final row in [
        (
          name: 'dismissReports',
          path: dismissPath,
          answer: () => adapter.onPost(
            dismissPath,
            (server) => server.reply(200, {'dismissedCount': 1}),
            data: Matchers.any,
          ),
          send: (CovesApiService service) => service.dismissReports(
            community: 'did:plc:BODY-COMMUNITY-MARKER',
            subject: 'at://did:plc:BODY-SUBJECT-MARKER/x/y',
            idempotencyKey: 'BODY-KEY-MARKER',
          ),
          markers: const [
            'BODY-COMMUNITY-MARKER',
            'BODY-SUBJECT-MARKER',
            'BODY-KEY-MARKER',
          ],
        ),
        (
          name: 'listReports',
          path: listReportsPath,
          answer: () => adapter.onGet(
            listReportsPath,
            (server) => server.reply(200, {
              'reports': [
                {
                  'subject': 'at://did:plc:LIST-SUBJECT-MARKER/x/y',
                  'subjectType': 'post',
                  'postState': 'notFound',
                  'reasons': ['LIST-REASON-MARKER'],
                  'reportCount': 1,
                  'firstReportedAt': '2026-12-03T12:00:00Z',
                  'lastReportedAt': '2026-12-04T12:00:00Z',
                },
              ],
            }),
            queryParameters: {'community': 'did:plc:community1'},
          ),
          send: (CovesApiService service) =>
              service.listReports(community: 'did:plc:community1'),
          markers: const ['LIST-SUBJECT-MARKER', 'LIST-REASON-MARKER'],
        ),
      ]) {
        test('B2 ${row.name} logs metadata only', () async {
          row.answer();

          final sent = await row
              .send(service)
              .then((_) => true, onError: (Object _) => false);

          final output = logLines.join('\n');
          expect(output, contains(row.path));
          for (final marker in row.markers) {
            expect(output, isNot(contains(marker)), reason: marker);
          }
          expect(sent, isTrue);
        });
      }
    });
  });

  group('restorePost service contract', () {
    test('B2 POSTs exactly subject, expectedVersion and idempotencyKey and '
        'parses the result', () async {
      adapter.onPost(
        '/xrpc/social.coves.community.restorePost',
        (server) => server.reply(200, {
          'uri': 'at://did:plc:community/social.coves.community.restore/r1',
          'version': 5,
          'actionId': 'action-7',
          'alreadyApplied': false,
        }),
        data: Matchers.any,
      );

      final result = await service.restorePost(
        subjectUri: 'at://did:plc:author/social.coves.community.post/p1',
        expectedVersion: 4,
        idempotencyKey: 'key-1',
      );

      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(requests.single.path, '/xrpc/social.coves.community.restorePost');
      expect(requests.single.data, {
        'subject': 'at://did:plc:author/social.coves.community.post/p1',
        'expectedVersion': 4,
        'idempotencyKey': 'key-1',
      });
      expect(
        result.uri,
        'at://did:plc:community/social.coves.community.restore/r1',
      );
      expect(result.version, 5);
      expect(result.actionId, 'action-7');
      expect(result.alreadyApplied, isFalse);
    });
  });

  group('comment community moderation service contract', () {
    const commentUri =
        'at://did:plc:commenter/social.coves.community.comment/c1';

    for (final row in [
      (name: 'removed', removed: true),
      (name: 'not removed', removed: false),
    ]) {
      test('B2 getCommunityState for a comment parses comment.removed '
          '(${row.name})', () async {
        adapter.onGet(
          '/xrpc/social.coves.moderation.getCommunityState',
          (server) => server.reply(200, {
            'community': 'did:plc:community',
            'subject': commentUri,
            'kind': 'comment',
            'version': 2,
            'comment': {'removed': row.removed},
          }),
          queryParameters: {'subject': commentUri},
        );

        final state = await service.getCommunityState(commentUri);

        expect(state.kind, CommunityModerationKind.comment);
        expect(state.version, 2);
        expect(state.commentRemoved, row.removed);
      });
    }

    for (final row in [
      (
        name: 'with a reason',
        reason: 'Selling things.' as String?,
        body: <String, Object>{
          'subject': 'at://did:plc:commenter/social.coves.community.comment/c1',
          'code': 'spam',
          'reason': 'Selling things.',
          'expectedVersion': 2,
          'idempotencyKey': 'key-1',
        },
      ),
      (
        name: 'without a reason',
        reason: null as String?,
        body: <String, Object>{
          'subject': 'at://did:plc:commenter/social.coves.community.comment/c1',
          'code': 'spam',
          'expectedVersion': 2,
          'idempotencyKey': 'key-1',
        },
      ),
    ]) {
      test('B2 removeComment POSTs the body ${row.name} and parses the '
          'result', () async {
        adapter.onPost(
          '/xrpc/social.coves.community.removeComment',
          (server) => server.reply(200, {
            'uri': 'at://did:plc:community/social.coves.community.removal/r1',
            'version': 3,
            'actionId': 'action-1',
            'alreadyApplied': false,
          }),
          data: Matchers.any,
        );

        final result = await service.removeComment(
          subjectUri: commentUri,
          code: CommunityRemovalCode.spam,
          reason: row.reason,
          expectedVersion: 2,
          idempotencyKey: 'key-1',
        );

        expect(requests, hasLength(1));
        expect(requests.single.method, 'POST');
        expect(
          requests.single.path,
          '/xrpc/social.coves.community.removeComment',
        );
        // Map equality fails on any extra key, `reason` included.
        expect(requests.single.data, row.body);
        expect(
          result.uri,
          'at://did:plc:community/social.coves.community.removal/r1',
        );
        expect(result.version, 3);
        expect(result.actionId, 'action-1');
        expect(result.alreadyApplied, isFalse);
      });
    }

    test('B2 restoreComment POSTs exactly subject, expectedVersion and '
        'idempotencyKey and parses the result', () async {
      adapter.onPost(
        '/xrpc/social.coves.community.restoreComment',
        (server) => server.reply(200, {
          'uri': 'at://did:plc:community/social.coves.community.restore/r2',
          'version': 4,
          'actionId': 'action-2',
          'alreadyApplied': true,
        }),
        data: Matchers.any,
      );

      final result = await service.restoreComment(
        subjectUri: commentUri,
        expectedVersion: 3,
        idempotencyKey: 'key-2',
      );

      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(
        requests.single.path,
        '/xrpc/social.coves.community.restoreComment',
      );
      expect(requests.single.data, {
        'subject': 'at://did:plc:commenter/social.coves.community.comment/c1',
        'expectedVersion': 3,
        'idempotencyKey': 'key-2',
      });
      expect(
        result.uri,
        'at://did:plc:community/social.coves.community.restore/r2',
      );
      expect(result.version, 4);
      expect(result.actionId, 'action-2');
      expect(result.alreadyApplied, isTrue);
    });
  });

  group('getActorRoles service contract', () {
    test('B2 GETs the roles for the actor and parses them', () async {
      adapter.onGet(
        '/xrpc/social.coves.community.getActorRoles',
        (server) => server.reply(200, {
          'actor': 'did:plc:viewer',
          'roles': [
            {
              'community': 'did:plc:community-a',
              'role': 'moderator',
              'createdAt': '2026-11-01T12:00:00.000Z',
            },
          ],
        }),
        queryParameters: {'actor': 'did:plc:viewer'},
      );

      final roles = await service.getActorRoles('did:plc:viewer');

      expect(requests, hasLength(1));
      expect(requests.single.method, 'GET');
      expect(
        requests.single.path,
        '/xrpc/social.coves.community.getActorRoles',
      );
      expect(requests.single.queryParameters, {'actor': 'did:plc:viewer'});
      expect(roles, hasLength(1));
      expect(roles.single.community, 'did:plc:community-a');
      expect(roles.single.role, 'moderator');
      expect(roles.single.createdAt, DateTime.utc(2026, 11, 1, 12));
    });
  });

  group('getModerators service contract', () {
    const community = 'did:plc:community-a';

    test('B2 GETs the roster for the community and parses owner and '
        'moderators in served order', () async {
      adapter.onGet(
        '/xrpc/social.coves.community.getModerators',
        (server) => server.reply(200, {
          'owner': {
            'subject': 'did:plc:owner',
            'role': 'owner',
            'createdAt': '2026-10-01T12:00:00.000Z',
          },
          'moderators': [
            {
              'subject': 'did:plc:mod-one',
              'role': 'moderator',
              'createdAt': '2026-10-02T12:00:00.000Z',
            },
            {
              'subject': 'did:plc:mod-two',
              'role': 'moderator',
              'createdAt': '2026-10-03T12:00:00.000Z',
            },
          ],
        }),
        queryParameters: {'community': community},
      );

      final roster = await service.getModerators(community: community);

      expect(requests, hasLength(1));
      expect(requests.single.method, 'GET');
      expect(
        requests.single.path,
        '/xrpc/social.coves.community.getModerators',
      );
      expect(requests.single.queryParameters, {
        'community': 'did:plc:community-a',
      });
      expect(roster.owner!.subject, 'did:plc:owner');
      expect(roster.owner!.role, CommunityRole.owner);
      expect(roster.owner!.createdAt, DateTime.utc(2026, 10, 1, 12));
      expect(
        [
          for (final moderator in roster.moderators)
            (moderator.subject, moderator.role, moderator.createdAt),
        ],
        [
          (
            'did:plc:mod-one',
            CommunityRole.moderator,
            DateTime.utc(2026, 10, 2, 12),
          ),
          (
            'did:plc:mod-two',
            CommunityRole.moderator,
            DateTime.utc(2026, 10, 3, 12),
          ),
        ],
      );
    });

    test('B2 a roster without an owner parses with owner null', () async {
      adapter.onGet(
        '/xrpc/social.coves.community.getModerators',
        (server) => server.reply(200, {
          'moderators': [
            {
              'subject': 'did:plc:mod-one',
              'role': 'moderator',
              'createdAt': '2026-10-02T12:00:00.000Z',
            },
          ],
        }),
        queryParameters: {'community': community},
      );

      final roster = await service.getModerators(community: community);

      expect(roster.owner, isNull);
      expect(
        [for (final moderator in roster.moderators) moderator.subject],
        ['did:plc:mod-one'],
      );
    });
  });

  group('invitation service contract', () {
    const acceptPath = '/xrpc/social.coves.community.acceptInvitation';
    const declinePath = '/xrpc/social.coves.community.declineInvitation';
    const listPath = '/xrpc/social.coves.community.listViewerInvitations';

    for (final row in [
      (
        name: 'acceptInvitation',
        path: acceptPath,
        send: (CovesApiService service) => service.acceptInvitation(
          invitation: 'inv-1',
          expectedVersion: 7,
          idempotencyKey: 'key-1',
        ),
      ),
      (
        name: 'declineInvitation',
        path: declinePath,
        send: (CovesApiService service) => service.declineInvitation(
          invitation: 'inv-1',
          expectedVersion: 7,
          idempotencyKey: 'key-1',
        ),
      ),
    ]) {
      test('B5 ${row.name} POSTs exactly invitation, expectedVersion and '
          'idempotencyKey', () async {
        adapter.onPost(
          row.path,
          (server) => server.reply(200, {
            'community': 'did:plc:community1',
            'subject': 'did:plc:invitee',
            'version': 8,
          }),
          data: Matchers.any,
        );

        await row.send(service);

        expect(requests, hasLength(1));
        expect(requests.single.method, 'POST');
        expect(requests.single.path, row.path);
        expect(requests.single.data, {
          'invitation': 'inv-1',
          'expectedVersion': 7,
          'idempotencyKey': 'key-1',
        });
      });
    }

    test('B5 acceptInvitation decodes the roster result', () async {
      adapter.onPost(
        acceptPath,
        (server) => server.reply(200, {
          'community': 'did:plc:community1',
          'subject': 'did:plc:invitee',
          'version': 8,
        }),
        data: Matchers.any,
      );

      final result = await service.acceptInvitation(
        invitation: 'inv-1',
        expectedVersion: 7,
        idempotencyKey: 'key-1',
      );

      expect(result.community, 'did:plc:community1');
      expect(result.subject, 'did:plc:invitee');
      expect(result.version, 8);
    });

    test('B5 listViewerInvitations GETs its path and returns each '
        'invitation with its roster version', () async {
      adapter.onGet(
        listPath,
        (server) => server.reply(200, {
          'invitations': [
            {
              'invitation': {
                'id': 'inv-1',
                'community': 'did:plc:community1',
                'subject': 'did:plc:invitee',
                'role': 'moderator',
                'inviter': 'did:plc:owner',
                'createdAt': '2026-12-05T12:00:00Z',
                'expiresAt': '2026-12-12T12:00:00Z',
              },
              'rosterVersion': 7,
            },
          ],
        }),
      );

      final invitations = await service.listViewerInvitations();

      expect(requests, hasLength(1));
      expect(requests.single.method, 'GET');
      expect(requests.single.path, listPath);
      expect(
        [
          for (final item in invitations)
            (item.invitation.id, item.rosterVersion),
        ],
        [('inv-1', 7)],
      );
    });

    test('listInvitations without an invitations list throws ApiException '
        'instead of returning no invitations', () async {
      adapter.onGet(
        '/xrpc/social.coves.community.listInvitations',
        (server) => server.reply(200, {'cursor': 'c2'}),
        queryParameters: {'community': 'did:plc:community1'},
      );

      await expectLater(
        service.listInvitations(community: 'did:plc:community1'),
        throwsA(isA<ApiException>()),
      );
    });

    group('debug log redaction', () {
      late List<String> logLines;
      late DebugPrintCallback originalDebugPrint;

      setUp(() {
        logLines = <String>[];
        originalDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          logLines.add(message ?? '');
        };
      });

      tearDown(() => debugPrint = originalDebugPrint);

      const rosterResponse = {
        'community': 'did:plc:RESPONSE-COMMUNITY-MARKER',
        'subject': 'did:plc:RESPONSE-SUBJECT-MARKER',
        'version': 8,
      };

      for (final row in [
        (
          name: 'acceptInvitation',
          path: acceptPath,
          answer: () => adapter.onPost(
            acceptPath,
            (server) => server.reply(200, rosterResponse),
            data: Matchers.any,
          ),
          send: (CovesApiService service) => service.acceptInvitation(
            invitation: 'INVITATION-ID-MARKER',
            expectedVersion: 7,
            idempotencyKey: 'BODY-KEY-MARKER',
          ),
          markers: [
            'INVITATION-ID-MARKER',
            'BODY-KEY-MARKER',
            'RESPONSE-COMMUNITY-MARKER',
            'RESPONSE-SUBJECT-MARKER',
          ],
        ),
        (
          name: 'declineInvitation',
          path: declinePath,
          answer: () => adapter.onPost(
            declinePath,
            (server) => server.reply(200, rosterResponse),
            data: Matchers.any,
          ),
          send: (CovesApiService service) => service.declineInvitation(
            invitation: 'INVITATION-ID-MARKER',
            expectedVersion: 7,
            idempotencyKey: 'BODY-KEY-MARKER',
          ),
          markers: [
            'INVITATION-ID-MARKER',
            'BODY-KEY-MARKER',
            'RESPONSE-COMMUNITY-MARKER',
            'RESPONSE-SUBJECT-MARKER',
          ],
        ),
        (
          name: 'listViewerInvitations',
          path: listPath,
          answer: () => adapter.onGet(
            listPath,
            (server) => server.reply(200, {
              'invitations': [
                {
                  'invitation': {
                    'id': 'LIST-INVITATION-MARKER',
                    'community': 'did:plc:LIST-COMMUNITY-MARKER',
                    'subject': 'did:plc:invitee',
                    'role': 'moderator',
                    'inviter': 'did:plc:LIST-INVITER-MARKER',
                    'createdAt': '2026-12-05T12:00:00Z',
                    'expiresAt': '2026-12-12T12:00:00Z',
                  },
                  'rosterVersion': 7,
                },
              ],
            }),
          ),
          send: (CovesApiService service) => service.listViewerInvitations(),
          markers: [
            'LIST-INVITATION-MARKER',
            'LIST-COMMUNITY-MARKER',
            'LIST-INVITER-MARKER',
          ],
        ),
      ]) {
        test('B5 ${row.name} logs metadata only', () async {
          row.answer();

          await row.send(service);

          final output = logLines.join('\n');
          expect(output, contains(row.path));
          for (final marker in row.markers) {
            expect(output, isNot(contains(marker)), reason: marker);
          }
        });
      }
    });
  });

  group('team service contract', () {
    const invitePath = '/xrpc/social.coves.community.inviteModerator';
    const offerPath = '/xrpc/social.coves.community.offerOwnership';
    const removePath = '/xrpc/social.coves.community.removeModerator';
    const resignPath = '/xrpc/social.coves.community.resignModerator';
    const listPath = '/xrpc/social.coves.community.listInvitations';

    Map<String, dynamic> invitationJson({
      String id = 'inv-1',
      String subject = 'did:plc:carol',
      String role = 'moderator',
    }) => {
      'id': id,
      'community': 'did:plc:community1',
      'subject': subject,
      'role': role,
      'inviter': 'did:plc:owner1',
      'createdAt': '2026-12-06T12:00:00Z',
      'expiresAt': '2026-12-13T12:00:00Z',
    };

    for (final row in [
      (
        name: 'inviteModerator',
        path: invitePath,
        role: 'moderator',
        expectedRole: CommunityRole.moderator,
        send: (CovesApiService service) => service.inviteModerator(
          community: 'did:plc:community1',
          subject: 'carol.test',
          expectedVersion: 7,
          idempotencyKey: 'key-1',
        ),
      ),
      (
        name: 'offerOwnership',
        path: offerPath,
        role: 'owner',
        expectedRole: CommunityRole.owner,
        send: (CovesApiService service) => service.offerOwnership(
          community: 'did:plc:community1',
          subject: 'carol.test',
          expectedVersion: 7,
          idempotencyKey: 'key-1',
        ),
      ),
    ]) {
      test('B3 ${row.name} POSTs exactly community, subject, expectedVersion '
          'and idempotencyKey and parses the invitation and version', () async {
        adapter.onPost(
          row.path,
          (server) => server.reply(200, {
            'invitation': invitationJson(role: row.role),
            'version': 8,
          }),
          data: Matchers.any,
        );

        final result = await row
            .send(service)
            .then<CommunityInvitationResult?>(
              (result) => result,
              onError: (Object _) => null,
            );

        expect(requests, hasLength(1));
        expect(requests.single.method, 'POST');
        expect(requests.single.path, row.path);
        // Map equality fails on any extra key.
        expect(requests.single.data, {
          'community': 'did:plc:community1',
          'subject': 'carol.test',
          'expectedVersion': 7,
          'idempotencyKey': 'key-1',
        });
        expect(result?.version, 8);
        expect(result?.invitation.id, 'inv-1');
        expect(result?.invitation.subject, 'did:plc:carol');
        expect(result?.invitation.role, row.expectedRole);
        expect(result?.invitation.expiresAt, DateTime.utc(2026, 12, 13, 12));
      });
    }

    for (final row in [
      (
        name: 'removeModerator',
        path: removePath,
        body: <String, Object>{
          'community': 'did:plc:community1',
          'subject': 'did:plc:bob',
          'expectedVersion': 7,
          'idempotencyKey': 'key-1',
        },
        send: (CovesApiService service) => service.removeModerator(
          community: 'did:plc:community1',
          subject: 'did:plc:bob',
          expectedVersion: 7,
          idempotencyKey: 'key-1',
        ),
      ),
      (
        name: 'resignModerator',
        path: resignPath,
        body: <String, Object>{
          'community': 'did:plc:community1',
          'expectedVersion': 7,
          'idempotencyKey': 'key-1',
        },
        send: (CovesApiService service) => service.resignModerator(
          community: 'did:plc:community1',
          expectedVersion: 7,
          idempotencyKey: 'key-1',
        ),
      ),
    ]) {
      test('B3 ${row.name} POSTs exactly its lexicon body and parses the '
          'roster result', () async {
        adapter.onPost(
          row.path,
          (server) => server.reply(200, {
            'community': 'did:plc:community1',
            'subject': 'did:plc:bob',
            'version': 8,
          }),
          data: Matchers.any,
        );

        final result = await row
            .send(service)
            .then<RosterMutationResult?>(
              (result) => result,
              onError: (Object _) => null,
            );

        expect(requests, hasLength(1));
        expect(requests.single.method, 'POST');
        expect(requests.single.path, row.path);
        // Map equality fails on any extra key.
        expect(requests.single.data, row.body);
        expect(result?.community, 'did:plc:community1');
        expect(result?.subject, 'did:plc:bob');
        expect(result?.version, 8);
      });
    }

    test('B3 listInvitations GETs with the community and returns each '
        'well-formed invitation, skipping a malformed one', () async {
      adapter.onGet(
        listPath,
        (server) => server.reply(200, {
          'invitations': [
            invitationJson(),
            {'id': 'inv-broken', 'community': 'did:plc:community1'},
            invitationJson(id: 'inv-2', subject: 'did:plc:bob', role: 'owner'),
          ],
        }),
        queryParameters: {'community': 'did:plc:community1'},
      );

      // A request with other query parameters matches no route and fails,
      // so the query is checked before the outcome.
      final invitations = await service
          .listInvitations(community: 'did:plc:community1')
          .then<List<InvitationView>?>(
            (invitations) => invitations,
            onError: (Object _) => null,
          );

      expect(requests, hasLength(1));
      expect(requests.single.method, 'GET');
      expect(requests.single.path, listPath);
      expect(requests.single.queryParameters, {
        'community': 'did:plc:community1',
      });
      expect(
        [
          for (final invitation in invitations!)
            (invitation.id, invitation.subject, invitation.role),
        ],
        [
          ('inv-1', 'did:plc:carol', CommunityRole.moderator),
          ('inv-2', 'did:plc:bob', CommunityRole.owner),
        ],
      );
    });

    group('debug log redaction', () {
      late List<String> logLines;
      late DebugPrintCallback originalDebugPrint;

      setUp(() {
        logLines = <String>[];
        originalDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          logLines.add(message ?? '');
        };
      });

      tearDown(() => debugPrint = originalDebugPrint);

      const invitationResponse = {
        'invitation': {
          'id': 'RESPONSE-INVITATION-MARKER',
          'community': 'did:plc:RESPONSE-COMMUNITY-MARKER',
          'subject': 'did:plc:RESPONSE-SUBJECT-MARKER',
          'role': 'moderator',
          'inviter': 'did:plc:RESPONSE-INVITER-MARKER',
          'createdAt': '2026-12-06T12:00:00Z',
          'expiresAt': '2026-12-13T12:00:00Z',
        },
        'version': 8,
      };
      const rosterResponse = {
        'community': 'did:plc:RESPONSE-COMMUNITY-MARKER',
        'subject': 'did:plc:RESPONSE-SUBJECT-MARKER',
        'version': 8,
      };
      const invitationMarkers = [
        'BODY-COMMUNITY-MARKER',
        'BODY-SUBJECT-MARKER',
        'BODY-KEY-MARKER',
        'RESPONSE-INVITATION-MARKER',
        'RESPONSE-COMMUNITY-MARKER',
        'RESPONSE-SUBJECT-MARKER',
        'RESPONSE-INVITER-MARKER',
      ];

      for (final row in [
        (
          name: 'inviteModerator',
          path: invitePath,
          answer: () => adapter.onPost(
            invitePath,
            (server) => server.reply(200, invitationResponse),
            data: Matchers.any,
          ),
          send: (CovesApiService service) => service.inviteModerator(
            community: 'did:plc:BODY-COMMUNITY-MARKER',
            subject: 'BODY-SUBJECT-MARKER.test',
            expectedVersion: 7,
            idempotencyKey: 'BODY-KEY-MARKER',
          ),
          markers: invitationMarkers,
        ),
        (
          name: 'offerOwnership',
          path: offerPath,
          answer: () => adapter.onPost(
            offerPath,
            (server) => server.reply(200, invitationResponse),
            data: Matchers.any,
          ),
          send: (CovesApiService service) => service.offerOwnership(
            community: 'did:plc:BODY-COMMUNITY-MARKER',
            subject: 'BODY-SUBJECT-MARKER.test',
            expectedVersion: 7,
            idempotencyKey: 'BODY-KEY-MARKER',
          ),
          markers: invitationMarkers,
        ),
        (
          name: 'removeModerator',
          path: removePath,
          answer: () => adapter.onPost(
            removePath,
            (server) => server.reply(200, rosterResponse),
            data: Matchers.any,
          ),
          send: (CovesApiService service) => service.removeModerator(
            community: 'did:plc:BODY-COMMUNITY-MARKER',
            subject: 'did:plc:BODY-SUBJECT-MARKER',
            expectedVersion: 7,
            idempotencyKey: 'BODY-KEY-MARKER',
          ),
          markers: const [
            'BODY-COMMUNITY-MARKER',
            'BODY-SUBJECT-MARKER',
            'BODY-KEY-MARKER',
            'RESPONSE-COMMUNITY-MARKER',
            'RESPONSE-SUBJECT-MARKER',
          ],
        ),
        (
          name: 'resignModerator',
          path: resignPath,
          answer: () => adapter.onPost(
            resignPath,
            (server) => server.reply(200, rosterResponse),
            data: Matchers.any,
          ),
          send: (CovesApiService service) => service.resignModerator(
            community: 'did:plc:BODY-COMMUNITY-MARKER',
            expectedVersion: 7,
            idempotencyKey: 'BODY-KEY-MARKER',
          ),
          markers: const [
            'BODY-COMMUNITY-MARKER',
            'BODY-KEY-MARKER',
            'RESPONSE-COMMUNITY-MARKER',
            'RESPONSE-SUBJECT-MARKER',
          ],
        ),
        (
          name: 'listInvitations',
          path: listPath,
          answer: () => adapter.onGet(
            listPath,
            (server) => server.reply(200, {
              'invitations': [
                {
                  'id': 'LIST-INVITATION-MARKER',
                  'community': 'did:plc:community1',
                  'subject': 'did:plc:LIST-SUBJECT-MARKER',
                  'role': 'moderator',
                  'inviter': 'did:plc:LIST-INVITER-MARKER',
                  'createdAt': '2026-12-06T12:00:00Z',
                  'expiresAt': '2026-12-13T12:00:00Z',
                },
              ],
            }),
            queryParameters: {'community': 'did:plc:community1'},
          ),
          send: (CovesApiService service) =>
              service.listInvitations(community: 'did:plc:community1'),
          markers: const [
            'LIST-INVITATION-MARKER',
            'LIST-SUBJECT-MARKER',
            'LIST-INVITER-MARKER',
          ],
        ),
      ]) {
        test('B3 ${row.name} logs metadata only', () async {
          row.answer();

          final sent = await row
              .send(service)
              .then((_) => true, onError: (Object _) => false);

          final output = logLines.join('\n');
          expect(output, contains(row.path));
          for (final marker in row.markers) {
            expect(output, isNot(contains(marker)), reason: marker);
          }
          expect(sent, isTrue);
        });
      }
    });
  });
}
