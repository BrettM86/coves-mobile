import 'dart:async';

import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/services/seen_reporter.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const String seenEvent = 'social.coves.feed.defs#interactionSeen';
const String clickthroughEvent = 'social.coves.feed.defs#clickthroughItem';

const String discoverHotFeed =
    'at://did:web:dev.example/social.coves.feed.generator/discover-hot';
const String hotFeed =
    'at://did:web:dev.example/social.coves.feed.generator/hot';

const String alice = 'did:plc:alice';
const String bob = 'did:plc:bob';

String postUri(String rkey) =>
    'at://did:plc:author/social.coves.community.post/$rkey';

FeedViewPost stampedPost(
  String rkey, {
  String? key = 'discover-hot',
  String? feedContext,
  String? reqId,
}) {
  return FeedViewPost(
    post: PostView(
      uri: postUri(rkey),
      cid: 'cid-$rkey',
      rkey: rkey,
      author: AuthorView(did: 'did:plc:author', handle: 'test.user'),
      community: CommunityRef(did: 'did:plc:community', name: 'testcove'),
      createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
      indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
      record: PostRecord(title: 'Post $rkey', content: 'Body'),
      stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
    ),
    feedContext: feedContext,
    reqId: reqId,
    seenRecordKey: key,
  );
}

/// A reporter wired to recording fakes. [sent] collects every successful
/// send as (feed uri, interaction JSON maps).
class ReporterHarness {
  ReporterHarness({this.currentViewer = alice}) {
    reporter = SeenReporter(
      send: (feedUri, interactions) async {
        final override = sendOverride;
        if (override != null) {
          await override(feedUri);
        }
        sent.add((
          feedUri,
          [for (final interaction in interactions) interaction.toJson()],
        ));
      },
      resolveFeed: (recordKey) {
        resolveCalls.add(recordKey);
        final override = resolveOverride;
        if (override != null) {
          return override(recordKey);
        }
        return Future.value(feedUris[recordKey]);
      },
      viewer: () => currentViewer,
    );
  }

  late final SeenReporter reporter;
  String? currentViewer;
  final List<(String, List<Map<String, dynamic>>)> sent = [];
  final List<String> resolveCalls = [];
  Future<void> Function(String feedUri)? sendOverride;
  Future<String?> Function(String recordKey)? resolveOverride;

  Map<String, String> feedUris = {
    'discover-hot': discoverHotFeed,
    'hot': hotFeed,
  };

  /// Every interaction sent, grouped by feed uri, across all sends.
  Map<String, List<Map<String, dynamic>>> sentByFeed() {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final (feed, interactions) in sent) {
      grouped.putIfAbsent(feed, () => []).addAll(interactions);
    }
    return grouped;
  }
}

Map<String, dynamic> seenJson(String rkey) => {
  'item': postUri(rkey),
  'event': seenEvent,
};

void main() {
  group('SeenInteraction.toJson', () {
    test('B1 includes feedContext and reqId when present', () {
      final interaction = SeenInteraction(
        item: 'at://did:plc:author/social.coves.community.post/a',
        event: 'social.coves.feed.defs#interactionSeen',
        feedContext: 'ctx-a',
        reqId: 'req-1',
      );

      expect(interaction.toJson(), {
        'item': 'at://did:plc:author/social.coves.community.post/a',
        'event': 'social.coves.feed.defs#interactionSeen',
        'feedContext': 'ctx-a',
        'reqId': 'req-1',
      });
    });

    test('B1 omits absent feedContext and reqId', () {
      final interaction = SeenInteraction(
        item: 'at://did:plc:author/social.coves.community.post/a',
        event: 'social.coves.feed.defs#clickthroughItem',
      );

      expect(interaction.toJson(), {
        'item': 'at://did:plc:author/social.coves.community.post/a',
        'event': 'social.coves.feed.defs#clickthroughItem',
      });
    });
  });

  group('seenRecordKeyFor', () {
    for (final (source, sort, expected) in [
      (SeenFeedSource.discover, 'hot', 'discover-hot'),
      (SeenFeedSource.discover, 'new', 'new'),
      (SeenFeedSource.discover, 'top', 'top'),
      (SeenFeedSource.home, 'hot', 'hot'),
      (SeenFeedSource.community, 'new', 'new'),
    ]) {
      test('B9 ($source, $sort) -> $expected', () {
        expect(seenRecordKeyFor(source: source, sort: sort), expected);
      });
    }
  });

  group('SeenReporter', () {
    test('B1 flush sends queued items grouped per resolved feed uri', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        harness.reporter
          ..seen(stampedPost('a', feedContext: 'ctx-a', reqId: 'req-1'))
          ..seen(stampedPost('b', reqId: 'req-1'))
          ..seen(stampedPost('c', key: 'hot'));
        async.flushMicrotasks();

        harness.reporter.flush();
        async.flushMicrotasks();

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
              unorderedEquals([
                {
                  'item': 'at://did:plc:author/social.coves.community.post/a',
                  'event': 'social.coves.feed.defs#interactionSeen',
                  'feedContext': 'ctx-a',
                  'reqId': 'req-1',
                },
                {
                  'item': 'at://did:plc:author/social.coves.community.post/b',
                  'event': 'social.coves.feed.defs#interactionSeen',
                  'reqId': 'req-1',
                },
              ]),
          'at://did:web:dev.example/social.coves.feed.generator/hot': [
            {
              'item': 'at://did:plc:author/social.coves.community.post/c',
              'event': 'social.coves.feed.defs#interactionSeen',
            },
          ],
        });
      });
    });

    test('B2 dedupes per (key, uri, event) and keeps dedupe after flush', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        harness.reporter
          ..seen(stampedPost('a'))
          ..seen(stampedPost('a'))
          ..seen(stampedPost('a', key: 'hot'))
          ..clickthrough(stampedPost('a'))
          ..clickthrough(stampedPost('a'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        harness.reporter
          ..seen(stampedPost('a'))
          ..clickthrough(stampedPost('a', key: 'hot'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
              unorderedEquals([
                {
                  'item': 'at://did:plc:author/social.coves.community.post/a',
                  'event': 'social.coves.feed.defs#interactionSeen',
                },
                {
                  'item': 'at://did:plc:author/social.coves.community.post/a',
                  'event': 'social.coves.feed.defs#clickthroughItem',
                },
              ]),
          'at://did:web:dev.example/social.coves.feed.generator/hot':
              unorderedEquals([
                {
                  'item': 'at://did:plc:author/social.coves.community.post/a',
                  'event': 'social.coves.feed.defs#interactionSeen',
                },
                {
                  'item': 'at://did:plc:author/social.coves.community.post/a',
                  'event': 'social.coves.feed.defs#clickthroughItem',
                },
              ]),
        });
      });
    });

    test('B3 signed out viewer and unstamped posts send nothing', () {
      fakeAsync((async) {
        final harness = ReporterHarness(currentViewer: null);
        harness.reporter
          ..seen(stampedPost('a'))
          ..clickthrough(stampedPost('b'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();
        expect(harness.sent, isEmpty);

        harness.currentViewer = alice;
        harness.reporter
          ..seen(stampedPost('c', key: null))
          ..clickthrough(stampedPost('d', key: null))
          ..seen(stampedPost('e'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        // Only the stamped post seen while signed in is sent.
        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot': [
            {
              'item': 'at://did:plc:author/social.coves.community.post/e',
              'event': 'social.coves.feed.defs#interactionSeen',
            },
          ],
        });
      });
    });

    test('B4 the 20th queued item sends without an explicit flush', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        for (var index = 1; index <= 19; index++) {
          harness.reporter.seen(stampedPost('p$index'));
        }
        async.flushMicrotasks();
        expect(harness.sent, isEmpty, reason: '19 items stay queued');

        harness.reporter.seen(stampedPost('p20'));
        async.flushMicrotasks();

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
              unorderedEquals([
                for (var index = 1; index <= 20; index++) seenJson('p$index'),
              ]),
        });
      });
    });

    test('R7 threshold counts items across feeds', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        for (var index = 1; index <= 19; index++) {
          harness.reporter.seen(stampedPost('p$index'));
        }
        harness.reporter.seen(stampedPost('h1', key: 'hot'));
        async.flushMicrotasks();

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
              unorderedEquals([
                for (var index = 1; index <= 19; index++) seenJson('p$index'),
              ]),
          'at://did:web:dev.example/social.coves.feed.generator/hot': [
            {
              'item': 'at://did:plc:author/social.coves.community.post/h1',
              'event': 'social.coves.feed.defs#interactionSeen',
            },
          ],
        });
      });
    });

    test('B4 sends 15 s after the first queued item, not before', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        harness.reporter.seen(stampedPost('a'));
        async.elapse(const Duration(seconds: 10));
        harness.reporter.seen(stampedPost('b'));
        async.elapse(const Duration(milliseconds: 4900));
        expect(harness.sent, isEmpty, reason: 'nothing before 15 s');

        async.elapse(const Duration(milliseconds: 100));

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
              unorderedEquals([
                {
                  'item': 'at://did:plc:author/social.coves.community.post/a',
                  'event': 'social.coves.feed.defs#interactionSeen',
                },
                {
                  'item': 'at://did:plc:author/social.coves.community.post/b',
                  'event': 'social.coves.feed.defs#interactionSeen',
                },
              ]),
        });
      });
    });

    for (final (state, flushes) in [
      (AppLifecycleState.paused, true),
      (AppLifecycleState.hidden, true),
      (AppLifecycleState.detached, true),
      (AppLifecycleState.resumed, false),
      (AppLifecycleState.inactive, false),
    ]) {
      test('B5 lifecycle $state ${flushes ? 'flushes' : 'does not flush'}', () {
        fakeAsync((async) {
          final harness = ReporterHarness();
          harness.reporter.seen(stampedPost('a'));
          async.flushMicrotasks();

          harness.reporter.didChangeAppLifecycleState(state);
          async.elapse(const Duration(seconds: 1));

          if (flushes) {
            expect(harness.sentByFeed(), {
              'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
                  [
                    {
                      'item':
                          'at://did:plc:author/social.coves.community.post/a',
                      'event': 'social.coves.feed.defs#interactionSeen',
                    },
                  ],
            });
          } else {
            expect(harness.sent, isEmpty);
            // The item is still queued and leaves on the 15 s timer.
            async.elapse(const Duration(seconds: 15));
            expect(harness.sentByFeed(), {
              'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
                  [
                    {
                      'item':
                          'at://did:plc:author/social.coves.community.post/a',
                      'event': 'social.coves.feed.defs#interactionSeen',
                    },
                  ],
            });
          }
        });
      });
    }

    test('B6 items queued under viewer A are dropped when B flushes', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        harness.reporter.seen(stampedPost('a'));
        async.flushMicrotasks();

        harness.currentViewer = bob;
        harness.reporter.seen(stampedPost('b'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot': [
            {
              'item': 'at://did:plc:author/social.coves.community.post/b',
              'event': 'social.coves.feed.defs#interactionSeen',
            },
          ],
        });
      });
    });

    test('B6 a new viewer has fresh dedupe', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        harness.reporter.seen(stampedPost('a', reqId: 'req-alice'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        harness.currentViewer = bob;
        harness.reporter.seen(stampedPost('a', reqId: 'req-bob'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
              unorderedEquals([
                {
                  'item': 'at://did:plc:author/social.coves.community.post/a',
                  'event': 'social.coves.feed.defs#interactionSeen',
                  'reqId': 'req-alice',
                },
                {
                  'item': 'at://did:plc:author/social.coves.community.post/a',
                  'event': 'social.coves.feed.defs#interactionSeen',
                  'reqId': 'req-bob',
                },
              ]),
        });
      });
    });

    test('B6 batch is dropped when the viewer changes while resolving', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        final pending = Completer<String?>();
        harness.resolveOverride = (recordKey) => recordKey == 'discover-hot'
            ? pending.future
            : Future.value(hotFeed);
        harness.reporter
          ..seen(stampedPost('a'))
          ..seen(stampedPost('h1', key: 'hot'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        harness.currentViewer = bob;
        pending.complete(discoverHotFeed);
        async.flushMicrotasks();
        harness.reporter.flush();
        async.elapse(const Duration(seconds: 16));

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/hot': [
            {
              'item': 'at://did:plc:author/social.coves.community.post/h1',
              'event': 'social.coves.feed.defs#interactionSeen',
            },
          ],
        });
      });
    });

    test('R4 A -> signed out -> A drops the queue and dedupe', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        harness.reporter.seen(stampedPost('a', reqId: 'req-first'));
        async.flushMicrotasks();

        harness.currentViewer = null;
        harness.reporter.viewerChanged();
        harness.currentViewer = alice;
        harness.reporter.viewerChanged();

        harness.reporter.seen(stampedPost('a', reqId: 'req-second'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot': [
            {
              'item': 'at://did:plc:author/social.coves.community.post/a',
              'event': 'social.coves.feed.defs#interactionSeen',
              'reqId': 'req-second',
            },
          ],
        });
      });
    });

    test('R4 A -> signed out -> A while a resolve is pending drops the '
        'pending batch', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        final pending = Completer<String?>();
        var resolveCount = 0;
        harness.resolveOverride = (recordKey) {
          resolveCount++;
          return resolveCount == 1 ? pending.future : Future.value(hotFeed);
        };
        harness.reporter.seen(stampedPost('a', key: 'hot', reqId: 'req-first'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        harness.currentViewer = null;
        harness.reporter.viewerChanged();
        harness.currentViewer = alice;
        harness.reporter.viewerChanged();
        pending.complete(hotFeed);
        async.flushMicrotasks();

        harness.reporter.seen(
          stampedPost('a', key: 'hot', reqId: 'req-second'),
        );
        async.flushMicrotasks();
        harness.reporter.flush();
        async.elapse(const Duration(seconds: 16));

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/hot': [
            {
              'item': 'at://did:plc:author/social.coves.community.post/a',
              'event': 'social.coves.feed.defs#interactionSeen',
              'reqId': 'req-second',
            },
          ],
        });
      });
    });

    test('B7 a failed send does not throw and the next flush sends', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        var sendAttempts = 0;
        harness.sendOverride = (feedUri) async {
          sendAttempts++;
          if (sendAttempts == 1) {
            throw StateError('send failed');
          }
        };
        harness.reporter.seen(stampedPost('a'));
        async.flushMicrotasks();
        Object? flushError;
        harness.reporter.flush().catchError((Object error) {
          flushError = error;
        });
        async.flushMicrotasks();
        expect(flushError, isNull);

        harness.reporter.seen(stampedPost('b'));
        async.flushMicrotasks();
        harness.reporter.flush().catchError((Object error) {
          flushError = error;
        });
        async.flushMicrotasks();

        expect(flushError, isNull);
        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot': [
            {
              'item': 'at://did:plc:author/social.coves.community.post/b',
              'event': 'social.coves.feed.defs#interactionSeen',
            },
          ],
        });
      });
    });

    for (final failure in ['null', 'throw']) {
      test('B7 resolve returning $failure drops the batch and the next flush '
          'sends', () {
        fakeAsync((async) {
          final harness = ReporterHarness();
          var resolveCount = 0;
          harness.resolveOverride = (recordKey) {
            resolveCount++;
            if (resolveCount == 1) {
              return failure == 'null'
                  ? Future.value()
                  : Future.error(StateError('describe failed'));
            }
            return Future.value(discoverHotFeed);
          };
          harness.reporter.seen(stampedPost('a'));
          async.flushMicrotasks();
          Object? flushError;
          harness.reporter.flush().catchError((Object error) {
            flushError = error;
          });
          async.flushMicrotasks();

          harness.reporter.seen(stampedPost('b'));
          async.flushMicrotasks();
          harness.reporter.flush().catchError((Object error) {
            flushError = error;
          });
          async.flushMicrotasks();

          expect(flushError, isNull);
          expect(harness.sentByFeed(), {
            'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
                [
                  {
                    'item': 'at://did:plc:author/social.coves.community.post/b',
                    'event': 'social.coves.feed.defs#interactionSeen',
                  },
                ],
          });
        });
      });
    }

    test('B7 resolveFeed runs when the first item for a key is queued', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        harness.reporter.seen(stampedPost('a'));
        async.flushMicrotasks();

        expect(harness.resolveCalls, contains('discover-hot'));
        expect(harness.sent, isEmpty);
      });
    });

    test('R7 an eager resolve that throws is not an uncaught error', () {
      final uncaught = <Object>[];
      final harness = ReporterHarness();
      runZonedGuarded(() {
        fakeAsync((async) {
          harness.resolveOverride = (recordKey) =>
              Future.error(StateError('describe failed'));
          harness.reporter.seen(stampedPost('a'));
          async.elapse(const Duration(seconds: 1));
        });
      }, (error, stack) => uncaught.add(error));

      expect(harness.resolveCalls, ['discover-hot']);
      expect(uncaught, isEmpty);
    });

    test('R7 a flush while a send is pending neither duplicates nor loses '
        'items', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        final firstSend = Completer<void>();
        var sendAttempts = 0;
        harness.sendOverride = (feedUri) {
          sendAttempts++;
          return sendAttempts == 1 ? firstSend.future : Future.value();
        };
        harness.reporter.seen(stampedPost('a'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        harness.reporter.seen(stampedPost('b'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        firstSend.complete();
        async.flushMicrotasks();
        harness.reporter.flush();
        async.elapse(const Duration(seconds: 16));

        expect(harness.sentByFeed(), {
          'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
              unorderedEquals([
                {
                  'item': 'at://did:plc:author/social.coves.community.post/a',
                  'event': 'social.coves.feed.defs#interactionSeen',
                },
                {
                  'item': 'at://did:plc:author/social.coves.community.post/b',
                  'event': 'social.coves.feed.defs#interactionSeen',
                },
              ]),
        });
      });
    });

    for (final failure in ['resolve', 'send']) {
      test('R7 one feed failing to $failure does not stop another feed', () {
        fakeAsync((async) {
          final harness = ReporterHarness();
          if (failure == 'resolve') {
            harness.resolveOverride = (recordKey) => recordKey == 'hot'
                ? Future.error(StateError('describe failed'))
                : Future.value(discoverHotFeed);
          } else {
            harness.sendOverride = (feedUri) async {
              if (feedUri == hotFeed) {
                throw StateError('send failed');
              }
            };
          }
          harness.reporter
            ..seen(stampedPost('h1', key: 'hot'))
            ..seen(stampedPost('a'));
          async.flushMicrotasks();
          harness.reporter.flush().catchError((Object _) {});
          async.flushMicrotasks();

          expect(harness.sentByFeed(), {
            'at://did:web:dev.example/social.coves.feed.generator/discover-hot':
                [
                  {
                    'item': 'at://did:plc:author/social.coves.community.post/a',
                    'event': 'social.coves.feed.defs#interactionSeen',
                  },
                ],
          });
        });
      });
    }

    test('F5 a flush resolving across dispose sends nothing', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        final pending = Completer<String?>();
        harness.resolveOverride = (recordKey) => pending.future;
        harness.reporter.seen(stampedPost('a'));
        async.flushMicrotasks();
        harness.reporter.flush();
        async.flushMicrotasks();

        harness.reporter.dispose();
        pending.complete(discoverHotFeed);
        async.elapse(const Duration(seconds: 16));

        expect(harness.sent, isEmpty);
      });
    });

    test('F5 seen after dispose sends nothing, before or after 15 s', () {
      fakeAsync((async) {
        final harness = ReporterHarness();
        harness.reporter.dispose();

        harness.reporter
          ..seen(stampedPost('a'))
          ..clickthrough(stampedPost('b'));
        async.elapse(const Duration(seconds: 15));

        expect(harness.sent, isEmpty);
      });
    });
  });
}
