import 'dart:async';

import 'package:coves_flutter/models/coves_session.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/providers/saves_provider.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/coves_http.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/sign_in_exchange_harness.dart';

const savedSubject = 'at://did:plc:author/social.coves.community.postv2/one';

Map<String, Object> unavailable(String subject, String version) => {
  'subject': subject,
  'saveVersion': version,
  'savedAt': '2026-01-02T03:04:05Z',
  'view': {r'$type': 'social.coves.actor.getSaved#unavailableItem'},
};

class SavesAuth extends FakeAuthProvider {
  SavesAuth()
    : super(signedInDid: 'did:plc:alice', signedInHandle: 'alice.test');

  String sessionId = 'first';

  @override
  CovesSession get session => CovesSession(
    token: 'test',
    did: did!,
    sessionId: sessionId,
    handle: handle,
  );
}

// SavedScreen acceptance drives the same service and provider.
class SavesHarness {
  SavesHarness(
    BackendAnswer answer, {
    Future<bool> Function()? tokenRefresher,
  }) {
    backend.answer = answer;
    dio.httpClientAdapter = backend;
    api = CovesApiService(
      dio: dio,
      sessionKeyOf: () =>
          (did: auth.session.did, sessionId: auth.session.sessionId),
      tokenGetter: () async => auth.session.token,
      tokenRefresher: tokenRefresher,
    );
    saves = SavesProvider(apiService: api, authProvider: auth);
    addTearDown(() {
      saves.dispose();
      api.dispose();
      auth.dispose();
    });
  }

  final auth = SavesAuth();
  final dio = createCovesDio();
  final backend = FakeAuthBackend();
  late final CovesApiService api;
  late final SavesProvider saves;

  SaveState state(PostView post) => saves.stateFor(
    post.uri,
    saved: post.viewer!.saved,
    saveVersion: post.viewer!.saveVersion,
    saveSession: post.viewer!.saveSession,
  );
}

ResponseBody _discover(String subject, {String? version}) => jsonAnswer(200, {
  'feed': [
    {
      'post': {
        'uri': subject,
        'rkey': subject.split('/').last,
        'cid': 'cid',
        'author': {'did': 'did:plc:author', 'handle': 'author.test'},
        'community': {'did': 'did:plc:forum', 'name': 'forum'},
        'createdAt': '2026-01-02T03:04:05Z',
        'indexedAt': '2026-01-02T03:04:05Z',
        'record': {'title': 'Title'},
        'stats': {'upvotes': 1, 'downvotes': 0, 'score': 1, 'commentCount': 0},
        'viewer': {'saved': version != null, 'saveVersion': ?version},
      },
    },
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const confirmation = {'subject': savedSubject, 'saveVersion': 'v1'};
  ResponseBody savedPage() => jsonAnswer(200, {
    'syncState': 'ready',
    'items': [unavailable(savedSubject, 'v1')],
  });

  test('a stale tap with unknown state cannot delete a loaded save', () async {
    final h = SavesHarness(
      (r) => r.method == 'POST' ? jsonAnswer(200, confirmation) : savedPage(),
    );
    final stale = h.saves.stateFor(savedSubject);
    expect(stale.saved, isNull);
    await h.saves.load();
    expect(h.saves.stateFor(savedSubject).saveVersion, 'v1');
    await h.saves.toggle(savedSubject, saved: stale.saved);
    expect(
      h.backend.requests.where((r) => r.path.endsWith('.bookmark.delete')),
      isEmpty,
    );
    expect(h.saves.stateFor(savedSubject).saveVersion, 'v1');
  });

  test('only a newer Discover viewer can supersede a Saved row', () async {
    final h = SavesHarness(
      (r) => r.uri.path.endsWith('.getDiscover')
          ? _discover(savedSubject)
          : savedPage(),
    );
    final cached = (await h.api.getDiscover()).feed.single.post;
    expect(h.state(cached).saved, isFalse);
    await h.saves.load();
    expect(h.state(cached).saveVersion, 'v1');
    final fresh = (await h.api.getDiscover()).feed.single.post;
    expect(h.state(fresh).saved, isFalse);
    expect(h.state(fresh).saveVersion, isNull);
  });

  testWidgets('Discover removing a Saved row notifies once after the frame', (
    tester,
  ) async {
    final h = SavesHarness((_) => savedPage());
    late PostView fresh;
    await tester.runAsync(() async {
      await h.saves.load();
      h.backend.answer = (_) => _discover(savedSubject);
      fresh = (await h.api.getDiscover()).feed.single.post;
    });
    expect(h.saves.items.single.subject, savedSubject);
    var notifications = 0;
    h.saves.addListener(() => notifications++);

    expect(h.state(fresh).saved, isFalse);
    expect(notifications, 0);
    await tester.pump();
    expect(h.saves.items, isEmpty);
    expect(notifications, 1);

    h.state(fresh);
    await tester.pump();
    expect(notifications, 1);
  });

  test('a ready last page cannot prove absence after a delayed page', () async {
    final h = SavesHarness((_) => savedPage());
    await h.saves.load();
    h.backend.answer = (r) {
      final last = r.uri.queryParameters['cursor'] == 'next';
      return jsonAnswer(200, {
        'syncState': last ? 'ready' : 'delayed',
        'items': [unavailable('$savedSubject-$last', 'other')],
        if (!last) 'cursor': 'next',
      });
    };
    await h.saves.load();
    await h.saves.loadMore();
    expect(h.saves.items, hasLength(2));
    expect(h.saves.stateFor(savedSubject).saved, isTrue);
    expect(h.saves.stateFor(savedSubject).saveVersion, 'v1');
  });

  test('duplicate taps while saving share one optimistic change', () async {
    final h = SavesHarness((_) => jsonAnswer(200, confirmation));
    final saves = h.saves;
    final first = saves.toggle(savedSubject, saved: false);
    expect(saves.stateFor(savedSubject).busy, isTrue);
    expect(saves.stateFor(savedSubject).saved, isTrue);
    final duplicate = saves.toggle(savedSubject, saved: false);
    await first;
    await duplicate;
    expect(h.backend.requests.where((r) => r.method == 'POST'), hasLength(1));
    expect(saves.stateFor(savedSubject).busy, isFalse);
    expect(saves.stateFor(savedSubject).saveVersion, 'v1');
  });

  test(
    'definite rejection restores the observed bookmark and version',
    () async {
      final saves = SavesHarness(
        (_) => jsonAnswer(400, {'error': 'InvalidRequest'}),
      ).saves;
      final pending = saves.toggle(
        savedSubject,
        saved: true,
        saveVersion: 'v1',
      );
      expect(saves.stateFor(savedSubject).saved, isFalse);
      await pending;
      expect(saves.stateFor(savedSubject).saved, isTrue);
      expect(saves.stateFor(savedSubject).saveVersion, 'v1');
      expect(saves.stateFor(savedSubject).busy, isFalse);
    },
  );

  test('lagging index cannot resurrect a confirmed removal', () async {
    final saves = SavesHarness(
      (r) => jsonAnswer(
        200,
        r.method == 'POST'
            ? confirmation
            : {
                'syncState': 'delayed',
                'items': [unavailable(savedSubject, 'v1')],
              },
      ),
    ).saves;
    await saves.load();
    expect(saves.items, hasLength(1));
    await saves.toggle(savedSubject, saved: true, saveVersion: 'v1');
    await saves.load();
    expect(saves.items, isEmpty);
    expect(saves.stateFor(savedSubject).saved, isFalse);
  });

  for (final (status, error) in [
    (409, 'StaleVersion'),
    (503, 'OutcomeUnknown'),
  ]) {
    test('$error refreshes the version without repeating Unsave', () async {
      final h = SavesHarness(
        (r) => r.method == 'POST'
            ? jsonAnswer(status, {'error': error})
            : jsonAnswer(200, {
                'syncState': 'ready',
                'items': [unavailable(savedSubject, 'v2')],
              }),
      );
      await h.saves.toggle(savedSubject, saved: true, saveVersion: 'v1');
      expect(h.saves.stateFor(savedSubject).saveVersion, 'v2');
      expect(h.saves.stateFor(savedSubject).saved, isTrue);
      expect(h.backend.requests.where((r) => r.method == 'POST'), hasLength(1));
    });
  }

  test('delayed v1 cannot re-enable Unsave after StaleVersion', () async {
    final h = SavesHarness(
      (r) => r.method == 'POST'
          ? jsonAnswer(409, {'error': 'StaleVersion'})
          : jsonAnswer(200, {
              'syncState': 'delayed',
              'items': [unavailable(savedSubject, 'v1')],
            }),
    );
    final saves = h.saves;
    await saves.toggle(savedSubject, saved: true, saveVersion: 'v1');
    expect(saves.stateFor(savedSubject).checking, isTrue);
    await saves.toggle(savedSubject, saved: true, saveVersion: 'v1');
    expect(saves.stateFor(savedSubject).checking, isTrue);
    h.backend.answer = (_) => jsonAnswer(200, {
      'syncState': 'ready',
      'items': [unavailable(savedSubject, 'v2')],
    });
    await saves.refresh();
    expect(saves.stateFor(savedSubject).checking, isFalse);
    expect(saves.stateFor(savedSubject).saveVersion, 'v2');
    expect(h.backend.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  for (final operation in ['quiet refresh', 'loadMore']) {
    test(
      'temporary $operation failure keeps rows and cursor for retry',
      () async {
        final h = SavesHarness(
          (_) => jsonAnswer(200, {
            'syncState': 'ready',
            'items': [unavailable(savedSubject, 'v1')],
            'cursor': 'next',
          }),
        );
        final saves = h.saves;
        await saves.load();
        h.backend.answer = (_) =>
            jsonAnswer(503, {'error': 'TemporarilyUnavailable'});
        if (operation == 'loadMore') {
          await saves.loadMore();
        } else {
          await saves.load(quiet: true);
        }
        expect(saves.items.map((row) => row.subject), [savedSubject]);
        expect(saves.hasMore, isTrue);
        expect(saves.retryable, isTrue);
        String? retryCursor;
        h.backend.answer = (r) {
          retryCursor = r.uri.queryParameters['cursor'];
          return jsonAnswer(200, {
            'syncState': 'ready',
            'items': [unavailable('$savedSubject-other', 'other')],
          });
        };
        await saves.loadMore();
        expect(retryCursor, 'next');
        expect(saves.items.map((row) => row.subject), [
          savedSubject,
          '$savedSubject-other',
        ]);
      },
    );
  }

  test('loadMore never sends an old cursor to another AppView', () async {
    const nextOrigin = 'https://other.test';
    final forwarded = <String?>[];
    final h = SavesHarness((r) {
      if (r.uri.origin == nextOrigin) {
        forwarded.add(r.uri.queryParameters['cursor']);
        return jsonAnswer(200, {'syncState': 'ready', 'items': []});
      }
      return jsonAnswer(200, {
        'syncState': 'ready',
        'items': [unavailable(savedSubject, 'v1')],
        'cursor': 'private-cursor',
      });
    });
    await h.saves.load();
    expect(h.saves.items, hasLength(1));
    expect(h.saves.hasMore, isTrue);
    h.dio.options.baseUrl = nextOrigin;
    await h.saves.loadMore();
    expect(forwarded, isNot(contains('private-cursor')));
    expect(h.saves.items, isEmpty);
    expect(h.saves.stateFor(savedSubject).saveVersion, isNull);
  });

  test('refresh resolves StaleVersion on page two without replay', () async {
    var ready = false;
    final h = SavesHarness((r) {
      if (r.method == 'POST') {
        return jsonAnswer(409, {'error': 'StaleVersion'});
      }
      if (!ready) {
        return jsonAnswer(200, {'syncState': 'delayed', 'items': []});
      }
      final second = r.uri.queryParameters['cursor'] == 'next';
      return jsonAnswer(200, {
        'syncState': 'ready',
        'items': [
          if (second)
            unavailable(savedSubject, 'v2')
          else
            unavailable('$savedSubject-other', 'other'),
        ],
        if (!second) 'cursor': 'next',
      });
    });
    await h.saves.toggle(savedSubject, saved: true, saveVersion: 'v1');
    ready = true;
    await h.saves.refresh();
    final state = h.saves.stateFor(savedSubject);
    expect(state.saveVersion, 'v2');
    expect(state.saved, isTrue);
    expect(state.checking, isFalse);
    expect(h.backend.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  test('refresh resumes StaleVersion checking on page eleven', () async {
    final pages = <int>[];
    final h = SavesHarness((r) {
      if (r.method == 'POST') {
        return jsonAnswer(409, {'error': 'StaleVersion'});
      }
      final page = int.parse(r.uri.queryParameters['cursor'] ?? '1');
      pages.add(page);
      return jsonAnswer(200, {
        'syncState': 'ready',
        'items': [
          if (page == 11)
            unavailable(savedSubject, 'v2')
          else
            unavailable('$savedSubject-$page', 'other'),
        ],
        if (page < 11) 'cursor': '${page + 1}',
      });
    });
    await h.saves.toggle(savedSubject, saved: true, saveVersion: 'v1');
    expect(pages, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    expect(h.saves.stateFor(savedSubject).checking, isTrue);

    await h.saves.refresh();
    expect(pages.skip(10), [11]);
    final state = h.saves.stateFor(savedSubject);
    expect(state.saveVersion, 'v2');
    expect(state.saved, isTrue);
    expect(state.checking, isFalse);
    expect(h.backend.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  test(
    '401 with failed token refresh allows retry in the same session',
    () async {
      var attempted = false;
      final h = SavesHarness(
        (_) => jsonAnswer(401, {'error': 'AuthenticationRequired'}),
        tokenRefresher: () async {
          attempted = true;
          return false;
        },
      );
      await h.saves.load();
      expect(attempted, isTrue);
      h.backend.answer = (_) => savedPage();
      await h.saves.refresh();
      expect(h.saves.items.map((row) => row.subject), [savedSubject]);
      expect(h.saves.needsSignIn, isFalse);
    },
  );

  test('401 on getSaved hides the library and cached viewer state', () async {
    final h = SavesHarness((_) => savedPage());
    await h.saves.load();
    expect(h.saves.items, hasLength(1));
    expect(h.saves.stateFor(savedSubject).saveVersion, 'v1');
    h.backend.answer = (_) =>
        jsonAnswer(401, {'error': 'AuthenticationRequired'});
    await h.saves.refresh();
    expect(h.saves.items, isEmpty);
    expect(h.saves.stateFor(savedSubject).saved, isNull);
    expect(h.saves.stateFor(savedSubject).saveVersion, isNull);
  });

  test(
    'ConsentRequired clears saves; signing in again never replays Save',
    () async {
      var key = 'old';
      final h = SavesHarness((r) {
        switch ('${r.method} ${r.uri.path}') {
          case 'GET /xrpc/social.coves.feed.getDiscover':
            return _discover('$savedSubject-$key', version: key);
          case 'GET /xrpc/social.coves.actor.getSaved':
            return jsonAnswer(200, {
              'syncState': 'ready',
              'items': [unavailable('$savedSubject-row', 'private')],
            });
          case 'POST /xrpc/social.coves.feed.bookmark.create':
            return key == 'old'
                ? jsonAnswer(403, {'error': 'ConsentRequired'})
                : jsonAnswer(200, confirmation);
          default:
            return jsonAnswer(404, {'error': 'NotFound'});
        }
      });
      final state = h.state;

      await h.saves.load();
      expect(h.saves.items, hasLength(1));
      final old = (await h.api.getDiscover()).feed.single.post;
      expect(state(old).saved, isTrue);
      expect(state(old).saveVersion, 'old');
      await h.saves.toggle(savedSubject, saved: false);
      expect(h.saves.items, isEmpty);
      expect(h.saves.stateFor('$savedSubject-row').saveVersion, isNull);
      expect(h.saves.stateFor(savedSubject).saved, isNull);
      expect(state(old).saved, isNull);
      expect(state(old).saveVersion, isNull);
      key = 'fresh';
      h.auth.sessionId = 'second';
      h.auth.notifyWithoutChange();
      final fresh = (await h.api.getDiscover()).feed.single.post;
      expect(state(old).saved, isNull);
      expect(state(old).saveVersion, isNull);
      expect(state(fresh).saved, isTrue);
      expect(state(fresh).saveVersion, 'fresh');
      final paths = h.backend.requests.map((r) => r.path);
      expect(paths.where((p) => p.startsWith('/oauth/authorize')), isEmpty);
      expect(paths.where((p) => p.endsWith('.bookmark.create')), hasLength(1));
    },
  );

  test('late page and write cannot restore saves after re-login', () async {
    final h = SavesHarness(
      (r) => jsonAnswer(
        200,
        r.method == 'POST'
            ? confirmation
            : {
                'syncState': 'ready',
                'items': [unavailable('$savedSubject-other', 'old')],
              },
      ),
    );
    final release = Completer<void>();
    final started = Completer<void>();
    var waiting = 0;
    h.dio.interceptors.add(
      InterceptorsWrapper(
        onResponse: (response, handler) async {
          if (++waiting == 2) {
            started.complete();
          }
          await release.future;
          handler.next(response);
        },
      ),
    );
    final saves = h.saves;
    final page = saves.load();
    final write = saves.toggle(savedSubject, saved: false);
    await started.future.timeout(const Duration(seconds: 2));
    h.auth.sessionId = 'second';
    h.auth.notifyWithoutChange();
    release.complete();
    await page;
    await write;
    expect(saves.items, isEmpty);
    expect(saves.stateFor(savedSubject).saved, isNull);
    expect(saves.stateFor(savedSubject).saveVersion, isNull);
  });
}
