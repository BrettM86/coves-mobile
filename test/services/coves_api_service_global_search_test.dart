import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CovesApiService api;
  late DioAdapter adapter;
  const actor = {
    'did': 'did:plc:river',
    'handle': 'river.test',
    'displayName': 'River',
    'aggregator': true,
  };

  const postRef = {
    'uri': 'at://did:plc:river/social.coves.community.post/abc',
    'cid': 'post-cid',
  };
  const metadata = {
    'author': actor,
    'createdAt': '2026-07-01T12:00:00Z',
    'indexedAt': '2026-07-01T12:00:00Z',
  };
  const pair = {
    'comment': {
      ...metadata,
      'uri': 'at://did:plc:river/social.coves.community.comment/xyz',
      'cid': 'comment-cid',
      'post': postRef,
      'record': {'content': 'Saw a trout'},
      'stats': <String, dynamic>{},
    },
    'post': {
      ...metadata,
      ...postRef,
      'rkey': 'abc',
      'community': {'did': 'did:plc:fish', 'name': 'fish'},
      'record': {'title': 'Fishing trip'},
      'stats': {'upvotes': 2, 'downvotes': 0, 'score': 2, 'commentCount': 1},
    },
  };

  setUp(() {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.test.coves.social'));
    adapter = DioAdapter(dio: dio);
    api = CovesApiService(
      sessionKeyOf: () => null,
      dio: dio,
      tokenGetter: () async => null,
    );
  });

  tearDown(() => api.dispose());

  test('people search preserves actor identity and opaque cursors', () async {
    adapter.onGet(
      '/xrpc/social.coves.actor.searchActors',
      (server) => server.reply(200, {
        'actors': [actor],
        'cursor': 'next=',
      }),
      queryParameters: {'q': 'river', 'cursor': 'start='},
    );

    final page = await api.searchActors(q: 'river', cursor: 'start=');
    expect(page.actors.single.did, actor['did']);
    expect(page.actors.single.handle, actor['handle']);
    expect(page.actors.single.displayName, actor['displayName']);
    expect(page.actors.single.aggregator, isTrue);
    expect(page.cursor, 'next=');
  });

  test('comment search pairs the matching reply with its post', () async {
    adapter.onGet(
      '/xrpc/social.coves.feed.searchComments',
      (server) => server.reply(200, {
        'comments': [pair],
        'cursor': 'next',
      }),
      queryParameters: {'q': 'trout', 'sort': 'top', 'cursor': 'previous'},
    );

    final page = await api.searchComments(
      q: 'trout',
      sort: 'top',
      cursor: 'previous',
    );
    final match = page.comments.single;
    expect(match.comment.record?.content, 'Saw a trout');
    expect(match.post.uri, postRef['uri']);
    expect(match.post.record?.title, 'Fishing trip');
    expect(page.cursor, 'next');
  });

  test('people search keeps matches despite an integer cursor', () async {
    adapter.onGet(
      '/xrpc/social.coves.actor.searchActors',
      (server) => server.reply(200, {
        'actors': [actor],
        'cursor': 1,
      }),
      queryParameters: {'q': 'river'},
    );
    final page = await api.searchActors(q: 'river');
    expect(page.actors.single.did, actor['did']);
    expect(page.cursor, isNull);
  });

  test('comment search keeps matches despite an integer cursor', () async {
    adapter.onGet(
      '/xrpc/social.coves.feed.searchComments',
      (server) => server.reply(200, {
        'comments': [pair],
        'cursor': 1,
      }),
      queryParameters: {'q': 'trout', 'sort': 'new'},
    );
    final page = await api.searchComments(q: 'trout');
    expect(page.comments.single.comment.record?.content, 'Saw a trout');
    expect(page.comments.single.post.uri, postRef['uri']);
    expect(page.cursor, isNull);
  });

  test('people search keeps valid actors around a malformed row', () async {
    adapter.onGet(
      '/xrpc/social.coves.actor.searchActors',
      (server) => server.reply(200, {
        'actors': [
          actor,
          {'did': 42},
          {...actor, 'did': 'did:plc:brook'},
        ],
      }),
      queryParameters: {'q': 'river'},
    );
    final page = await api.searchActors(q: 'river');
    expect(page.actors.map((actor) => actor.did), [
      'did:plc:river',
      'did:plc:brook',
    ]);
  });

  test('comment search keeps valid pairs alongside malformed rows', () async {
    adapter.onGet(
      '/xrpc/social.coves.feed.searchComments',
      (server) => server.reply(200, {
        'comments': [
          null,
          pair,
          {'comment': 1, 'post': pair['post']},
        ],
      }),
      queryParameters: {'q': 'trout', 'sort': 'new'},
    );
    final page = await api.searchComments(q: 'trout');
    expect(page.comments.single.comment.record?.content, 'Saw a trout');
  });

  test('a nonempty page of invalid actors reports an error', () async {
    adapter.onGet(
      '/xrpc/social.coves.actor.searchActors',
      (server) => server.reply(200, {
        'actors': [
          {'handle': 'missing.test'},
        ],
      }),
      queryParameters: {'q': 'river'},
    );
    await expectLater(
      api.searchActors(q: 'river'),
      throwsA(isA<ApiException>()),
    );
  });

  for (final (reason, row) in [
    ('missing post', {'comment': pair['comment']}),
    (
      'wrong thread',
      {
        ...pair,
        'post': {
          ...pair['post']!,
          'uri': 'at://did:plc:river/social.coves.community.post/other',
          'rkey': 'other',
        },
      },
    ),
  ]) {
    test('comment search rejects an unusable page ($reason)', () async {
      adapter.onGet(
        '/xrpc/social.coves.feed.searchComments',
        (server) => server.reply(200, {
          'comments': [row],
        }),
        queryParameters: {'q': 'trout', 'sort': 'new'},
      );
      await expectLater(
        api.searchComments(q: 'trout'),
        throwsA(isA<ApiException>()),
      );
    });
  }

  test('people search rejects a response missing actors', () async {
    adapter.onGet(
      '/xrpc/social.coves.actor.searchActors',
      (server) => server.reply(200, <String, dynamic>{}),
      queryParameters: {'q': 'river'},
    );
    await expectLater(
      api.searchActors(q: 'river'),
      throwsA(isA<ApiException>()),
    );
  });

  test('comment search rejects a response missing comments', () async {
    adapter.onGet(
      '/xrpc/social.coves.feed.searchComments',
      (server) => server.reply(200, <String, dynamic>{}),
      queryParameters: {'q': 'trout', 'sort': 'new'},
    );
    await expectLater(
      api.searchComments(q: 'trout'),
      throwsA(isA<ApiException>()),
    );
  });

  for (final (reason, rows) in [
    ('missing results', null),
    ('only malformed results', [<String, dynamic>{}]),
  ]) {
    test('post search rejects a page with $reason', () async {
      adapter.onGet(
        '/xrpc/social.coves.feed.searchPosts',
        (server) => server.reply(200, {'feed': ?rows}),
        queryParameters: {'q': 'trout', 'sort': 'relevance', 'limit': 15},
      );
      await expectLater(
        api.searchPosts(q: 'trout'),
        throwsA(isA<ApiException>()),
      );
    });

    test('community search rejects a page with $reason', () async {
      adapter.onGet(
        '/xrpc/social.coves.community.search',
        (server) => server.reply(200, {'communities': ?rows}),
        queryParameters: {'q': 'fish', 'limit': 50},
      );
      await expectLater(
        api.searchCommunities(query: 'fish'),
        throwsA(isA<ApiException>()),
      );
    });
  }

  for (final (endpoint, key, options, request) in [
    (
      'actor.searchActors',
      'actors',
      <String, dynamic>{},
      (String? cursor) async {
        final page = await api.searchActors(q: 'fish', cursor: cursor);
        return (page.actors, page.cursor);
      },
    ),
    (
      'feed.searchComments',
      'comments',
      {'sort': 'new'},
      (String? cursor) async {
        final page = await api.searchComments(q: 'fish', cursor: cursor);
        return (page.comments, page.cursor);
      },
    ),
    (
      'feed.searchPosts',
      'feed',
      {'sort': 'relevance', 'limit': 15},
      (String? cursor) async {
        final page = await api.searchPosts(q: 'fish', cursor: cursor);
        return (page.feed, page.cursor);
      },
    ),
    (
      'community.search',
      'communities',
      {'limit': 50},
      (String? cursor) async {
        final page = await api.searchCommunities(query: 'fish', cursor: cursor);
        return (page.communities, page.cursor);
      },
    ),
  ]) {
    for (final (reason, cursor, next) in [
      ('advancing cursor', '1', '2'),
      ('missing rows', '1', '2'),
      ('first page', null, '2'),
      ('repeated cursor', '1', '1'),
      ('no continuation', '1', null),
    ]) {
      test('$key search handles malformed pages with $reason', () async {
        adapter.onGet(
          '/xrpc/social.coves.$endpoint',
          (server) => server.reply(200, {
            if (reason != 'missing rows') key: [<String, dynamic>{}],
            if (key == 'communities') ...{
              'cursor': int.parse(next ?? '2'),
              'total': next == null ? 2 : 3,
            } else
              'cursor': ?next,
          }),
          queryParameters: {'q': 'fish', ...options, 'cursor': ?cursor},
        );
        if (reason == 'advancing cursor') {
          final (items, continuation) = await request(cursor);
          expect(items, isEmpty);
          expect(continuation, next);
        } else {
          await expectLater(
            request(cursor),
            throwsA(
              isA<ApiException>().having(
                (error) => error.errorCode,
                'errorCode',
                'InvalidSearchResponse',
              ),
            ),
          );
        }
      });
    }
  }

  test('post search skips malformed dates without logging them', () async {
    const marker = 'PRIVATE-DATE-MARKER';
    final log = StringBuffer();
    final original = debugPrint;
    addTearDown(() => debugPrint = original);
    debugPrint = (String? message, {int? wrapWidth}) => log.writeln(message);
    adapter.onGet(
      '/xrpc/social.coves.feed.searchPosts',
      (server) => server.reply(200, {
        'feed': [
          {
            'post': {...pair['post']!, 'createdAt': marker},
          },
          {'post': pair['post']},
        ],
      }),
      queryParameters: {'q': 'trout', 'sort': 'relevance', 'limit': 15},
    );

    final page = await api.searchPosts(q: 'trout');
    expect(page.feed.single.post.uri, postRef['uri']);
    expect(log.toString(), isNot(contains(marker)));
  });

  for (final status in [200, 400]) {
    test(
      'search keeps queries and response bodies out of debug logs ($status)',
      () async {
        const query = 'QUERY-MARKER';
        const marker = 'BODY-MARKER';
        final log = StringBuffer();
        final original = debugPrint;
        addTearDown(() => debugPrint = original);
        debugPrint = (String? message, {int? wrapWidth}) =>
            log.writeln(message);
        for (final (endpoint, key, options, request) in [
          (
            'actor.searchActors',
            'actors',
            <String, dynamic>{},
            () => api.searchActors(q: query),
          ),
          (
            'feed.searchComments',
            'comments',
            {'sort': 'new'},
            () => api.searchComments(q: query),
          ),
          (
            'feed.searchPosts',
            'feed',
            {'sort': 'relevance', 'limit': 15},
            () => api.searchPosts(q: query),
          ),
          (
            'community.search',
            'communities',
            {'limit': 50},
            () => api.searchCommunities(query: query),
          ),
        ]) {
          adapter.onGet(
            '/xrpc/social.coves.$endpoint',
            (server) => server.reply(status, {key: [], 'message': marker}),
            queryParameters: {'q': query, ...options},
          );
          if (status == 200) {
            await request();
          } else {
            await expectLater(request(), throwsA(isA<ApiException>()));
          }
          expect(log.toString(), isNot(contains(query)), reason: endpoint);
          expect(log.toString(), isNot(contains(marker)), reason: endpoint);
        }
      },
    );
  }

  test(
    'community search exposes the next offset while results remain',
    () async {
      adapter.onGet(
        '/xrpc/social.coves.community.search',
        (server) => server.reply(200, {
          'communities': [
            {'did': 'did:plc:fish', 'name': 'fish'},
          ],
          'cursor': 2,
          'total': 3,
        }),
        queryParameters: {
          'q': 'fish',
          'limit': 1,
          'sort': 'popular',
          'cursor': '1',
        },
      );

      final page = await api.searchCommunities(
        query: 'fish',
        limit: 1,
        sort: 'popular',
        cursor: '1',
      );
      expect(page.communities.single.name, 'fish');
      expect(page.cursor, '2');
    },
  );
}
