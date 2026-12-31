import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/saved.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/sign_in_exchange_harness.dart';

const _origin = 'https://api.test.coves.social';
const _post = 'at://did:plc:alice/social.coves.community.postv2/private-post';
const _comment =
    'at://did:plc:bob/social.coves.community.comment/private-reply';
const _gone = 'at://did:plc:alice/social.coves.community.post/legacy';
const _version = 'private-version+/=';
const _time = '2026-10-01T12:00:00Z';
const _saved = 'social.coves.actor.getSaved';
const _bookmark = '/xrpc/social.coves.feed.bookmark';
const _common = {
  'createdAt': _time,
  'indexedAt': _time,
  'author': {'did': 'did:plc:alice', 'handle': 'alice.test'},
  'viewer': {'saved': true, 'saveVersion': _version},
};
const _postView = {
  ..._common,
  'uri': _post,
  'cid': 'post-cid',
  'rkey': 'private-post',
  'community': {'did': 'did:plc:community', 'name': 'forum'},
  'record': {'title': 'Title', 'content': 'Body'},
  'stats': {'upvotes': 1, 'downvotes': 0, 'score': 1, 'commentCount': 1},
};
const _commentView = {
  ..._common,
  'uri': _comment,
  'cid': 'reply-cid',
  'post': {'uri': _post, 'cid': 'post-cid'},
  'record': {'content': 'Reply'},
  'stats': <String, int>{},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CovesApiService api;
  late FakeAuthBackend backend;
  late List<RequestOptions> requests;
  late StringBuffer logs;
  late String token;

  setUp(() {
    token = 'sealed';
    final previous = debugPrint;
    logs = StringBuffer();
    debugPrint = (message, {wrapWidth}) => logs.writeln(message);
    addTearDown(() => debugPrint = previous);
    requests = [];
    backend = FakeAuthBackend();
    final dio = Dio(BaseOptions(baseUrl: _origin))..httpClientAdapter = backend;
    api = CovesApiService(
      dio: dio,
      sessionKeyOf: () => (did: 'did:plc:alice', sessionId: 'session'),
      tokenGetter: () async => token,
      tokenRefresher: () async {
        token = 'renewed';
        return true;
      },
    );
    addTearDown(api.dispose);
  });

  void serve(BackendAnswer answer) {
    backend.answer = (request) {
      requests.add(request);
      return answer(request);
    };
  }

  void expectRequests(List<String> routes) {
    expect(requests.map((r) => '${r.method} ${r.uri.path}'), routes);
    for (final r in requests) {
      expect(r.uri.origin, _origin);
      expect(r.headers['Authorization'], 'Bearer sealed');
      if (r.method == 'POST') {
        expect(r.uri.hasQuery, isFalse);
      }
    }
    expect(logs.toString(), isNot(contains('private-')));
  }

  test('post and comment distinguish unknown, unsaved and versioned saves', () {
    for (final saved in [null, false, true]) {
      final json = {
        'vote': 'up',
        'saved': ?saved,
        if (saved == true) 'saveVersion': _version,
      };
      final post = ViewerState.fromJson(json);
      final comment = CommentViewerState.fromJson(json);
      final expected = (saved, saved == true ? _version : null, 'up');
      expect((post.saved, post.saveVersion, post.vote), expected);
      expect((comment.saved, comment.saveVersion, comment.vote), expected);
    }
  });

  test(
    'Saved preserves mixed views, context and removable unavailable rows',
    () async {
      serve(
        (_) => jsonAnswer(200, {
          'syncState': 'delayed',
          'cursor': 'private-next',
          'items': [
            {
              'subject': _post,
              'savedAt': _time,
              'saveVersion': _version,
              'view': {r'$type': '$_saved#savedPost', 'post': _postView},
            },
            {
              'subject': _comment,
              'savedAt': _time,
              'saveVersion': 'reply-v',
              'view': {
                r'$type': '$_saved#savedComment',
                'comment': _commentView,
                'root': _postView,
              },
            },
            {
              'subject': _gone,
              'savedAt': _time,
              'saveVersion': 'gone-v',
              'view': {r'$type': '$_saved#unavailableItem'},
            },
          ],
        }),
      );
      final page = await api.getSaved();
      expectRequests(['GET /xrpc/$_saved']);
      expect(requests.single.uri.queryParameters, {
        'filter': 'all',
        'limit': '50',
      });
      expect((page.syncState, page.cursor), ('delayed', 'private-next'));
      expect(
        page.items.map(
          (i) => (
            i.subject,
            i.saveVersion,
            i.post?.uri,
            i.comment?.uri,
            i.root?.uri,
          ),
        ),
        [
          (_post, _version, _post, null, null),
          (_comment, 'reply-v', null, _comment, _post),
          (_gone, 'gone-v', null, null, null),
        ],
      );
    },
  );

  test('filtered page sends only filter, limit and opaque cursor', () async {
    serve((_) => jsonAnswer(200, {'items': [], 'syncState': 'syncing'}));
    final page = await api.getSaved(
      filter: 'comments',
      limit: 7,
      cursor: 'private-+/=',
    );
    expectRequests(['GET /xrpc/$_saved']);
    expect(requests.single.uri.queryParameters, {
      'filter': 'comments',
      'limit': '7',
      'cursor': 'private-+/=',
    });
    expect(page.syncState, 'syncing');
    expect(page.cursor, isNull);
  });

  test('getSaved retries an expired bearer with the renewed token', () async {
    final attempts = <(String, String, String?)>[];
    serve((r) {
      final bearer = r.headers['Authorization'] as String?;
      attempts.add((r.method, r.uri.path, bearer));
      if (bearer != 'Bearer renewed') {
        return jsonAnswer(401, {'error': 'Unauthorized'});
      }
      return jsonAnswer(200, {'items': [], 'syncState': 'ready'});
    });
    final page = await api.getSaved();
    expect(page.syncState, 'ready');
    expect(attempts, [
      ('GET', '/xrpc/$_saved', 'Bearer sealed'),
      ('GET', '/xrpc/$_saved', 'Bearer renewed'),
    ]);
  });

  test(
    'ordinary discover responses must not log enriched viewer state',
    () async {
      serve(
        (_) => jsonAnswer(200, {
          'feed': [
            {'post': _postView},
          ],
        }),
      );
      final feed = await api.getDiscover();
      expect(feed.feed.single.post.viewer?.saveVersion, _version);
      expect(logs.toString(), isNot(contains(_version)));
    },
  );

  test(
    'create returns the opaque version; delete echoes it without owner or CID',
    () async {
      const confirmed = {'subject': _comment, 'saveVersion': _version};
      serve((_) => jsonAnswer(200, confirmed));
      final version = await api.createBookmark(_comment);
      expect(version, _version);
      await api.deleteBookmark(_comment, version);
      expectRequests(['POST $_bookmark.create', 'POST $_bookmark.delete']);
      expect(requests.first.data, {'subject': _comment});
      expect(requests.last.data, confirmed);
    },
  );

  for (final operation in ['create', 'delete']) {
    for (final failure in ['timeout', '401']) {
      test('$operation is not replayed after $failure', () async {
        serve((r) {
          if (failure == '401') {
            return jsonAnswer(401, {'error': 'Unauthorized'});
          }
          throw DioException(
            requestOptions: r,
            type: DioExceptionType.receiveTimeout,
          );
        });
        await expectLater(
          operation == 'create'
              ? api.createBookmark(_post)
              : api.deleteBookmark(_post, _version),
          failure == '401'
              ? throwsA(
                  isA<SaveException>().having(
                    (e) => e.code,
                    'code',
                    'TemporarilyUnavailable',
                  ),
                )
              : throwsException,
        );
        expectRequests(['POST $_bookmark.$operation']);
        if (failure == '401') {
          expect(token, 'renewed');
        }
      });
    }
  }
}
