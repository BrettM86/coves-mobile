// B8: createLabelAppeal posts a com.atproto.moderation.createReport appeal for
// the signed-in author's own labelled post or comment.
import 'package:coves_flutter/models/moderation_subject_state.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

const _path = '/xrpc/com.atproto.moderation.createReport';
const _subject = StrongRef(
  uri: 'at://did:plc:author/social.coves.community.comment/c1',
  cid: 'bafy-comment',
);

Map<String, Object> _reportResponse() => {
  'id': 12,
  'reasonType': 'com.atproto.moderation.defs#reasonAppeal',
  'subject': {
    r'$type': 'com.atproto.repo.strongRef',
    'uri': 'at://did:plc:author/social.coves.community.comment/c1',
    'cid': 'bafy-comment',
  },
  'reportedBy': 'did:plc:author',
  'createdAt': '2026-11-30T12:00:00.000Z',
};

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
      dio: dio,
      tokenGetter: () async => null,
      sessionKeyOf: () => null,
    );
  });

  tearDown(() => service.dispose());

  final rows = <({String name, String? reason, Map<String, Object> body})>[
    (
      name: 'with a reason',
      reason: 'This is a photo of a sculpture, not nudity.',
      body: {
        'reasonType': 'com.atproto.moderation.defs#reasonAppeal',
        'subject': {
          r'$type': 'com.atproto.repo.strongRef',
          'uri': 'at://did:plc:author/social.coves.community.comment/c1',
          'cid': 'bafy-comment',
        },
        'reason': 'This is a photo of a sculpture, not nudity.',
      },
    ),
    (
      name: 'F7 with a reason inside surrounding whitespace sends it trimmed',
      reason: '  \n This is a photo of a sculpture, not nudity. \t ',
      body: {
        'reasonType': 'com.atproto.moderation.defs#reasonAppeal',
        'subject': {
          r'$type': 'com.atproto.repo.strongRef',
          'uri': 'at://did:plc:author/social.coves.community.comment/c1',
          'cid': 'bafy-comment',
        },
        'reason': 'This is a photo of a sculpture, not nudity.',
      },
    ),
    for (final (name, reason) in [
      ('without a reason', null),
      ('with an empty reason', ''),
      ('with a whitespace-only reason', '  \n\t '),
    ])
      (
        name: name,
        reason: reason,
        body: {
          'reasonType': 'com.atproto.moderation.defs#reasonAppeal',
          'subject': {
            r'$type': 'com.atproto.repo.strongRef',
            'uri': 'at://did:plc:author/social.coves.community.comment/c1',
            'cid': 'bafy-comment',
          },
        },
      ),
  ];

  for (final row in rows) {
    test('B8 createLabelAppeal ${row.name} posts the createReport appeal '
        'body', () async {
      adapter.onPost(
        _path,
        (server) => server.reply(200, _reportResponse()),
        data: Matchers.any,
      );

      await service.createLabelAppeal(subject: _subject, reason: row.reason);

      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(requests.single.path, _path);
      expect(requests.single.data, row.body);
    });
  }

  test(
    'B8 createLabelAppeal surfaces the XRPC error name as errorCode',
    () async {
      final errorRows = <(int, String)>[
        (403, 'NotSubjectAuthor'),
        (400, 'NoActiveLabel'),
        (400, 'SubjectChanged'),
        (400, 'AppealAlreadyOpen'),
        (400, 'AlreadyAppealed'),
        (400, 'InvalidRequest'),
        (429, 'RateLimitExceeded'),
      ];
      for (final (status, code) in errorRows) {
        adapter.onPost(
          _path,
          (server) => server.reply(status, {
            'error': code,
            'message': 'Server says $code',
          }),
          data: Matchers.any,
        );

        final outcome = await service
            .createLabelAppeal(subject: _subject, reason: 'Please review')
            .then<Object?>((_) => null, onError: (Object error) => error);

        expect(outcome, isA<ApiException>(), reason: code);
        expect((outcome as ApiException?)?.errorCode, code, reason: code);
        expect(outcome?.statusCode, status, reason: code);
      }
    },
  );

  group('B4 appealCommunityContentLabel', () {
    const communityPath = '/xrpc/social.coves.community.appealContentLabel';
    const postSubject = StrongRef(
      uri: 'at://did:plc:author/social.coves.community.post/p1',
      cid: 'bafy-post',
    );
    const subjectJson = {
      'uri': 'at://did:plc:author/social.coves.community.post/p1',
      'cid': 'bafy-post',
    };

    final bodyRows =
        <({String name, String? reason, Map<String, Object> body})>[
          (
            name:
                'with a reason inside surrounding whitespace sends it trimmed',
            reason: '  \n Not nudity, a museum sculpture. \t ',
            body: {
              'subject': subjectJson,
              'reason': 'Not nudity, a museum sculpture.',
            },
          ),
          (
            name: 'without a reason',
            reason: null,
            body: {'subject': subjectJson},
          ),
          (
            name: 'with a whitespace-only reason',
            reason: '  \n\t ',
            body: {'subject': subjectJson},
          ),
        ];

    for (final row in bodyRows) {
      test('${row.name} posts the appeal body and parses the answer', () async {
        adapter.onPost(
          communityPath,
          (server) => server.reply(200, {
            'appealId': 'appeal-7',
            'createdAt': '2026-12-01T10:00:00.000Z',
          }),
          data: Matchers.any,
        );

        final result = await service.appealCommunityContentLabel(
          subject: postSubject,
          reason: row.reason,
        );

        expect(requests, hasLength(1));
        expect(requests.single.method, 'POST');
        expect(requests.single.path, communityPath);
        expect(requests.single.data, row.body);
        expect(
          (appealId: result.appealId, createdAt: result.createdAt),
          (appealId: 'appeal-7', createdAt: DateTime.utc(2026, 12, 1, 10)),
        );
      });
    }

    test('surfaces the XRPC error name as errorCode', () async {
      final errorRows = <(int, String)>[
        (400, 'NotAppealable'),
        (403, 'NotSubjectAuthor'),
        (400, 'SubjectChanged'),
      ];
      for (final (status, code) in errorRows) {
        adapter.onPost(
          communityPath,
          (server) => server.reply(status, {
            'error': code,
            'message': 'Server says $code',
          }),
          data: Matchers.any,
        );

        final outcome = await service
            .appealCommunityContentLabel(subject: postSubject, reason: 'Hi')
            .then<Object?>((_) => null, onError: (Object error) => error);

        expect(outcome, isA<ApiException>(), reason: code);
        expect((outcome as ApiException?)?.errorCode, code, reason: code);
        expect(outcome?.statusCode, status, reason: code);
      }
    });
  });
}
