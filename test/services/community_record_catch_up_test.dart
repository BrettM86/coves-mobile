import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/community_record_catch_up.dart';
import 'package:flutter_test/flutter_test.dart';

/// One scripted read: a result named `name` that is still removed by the
/// community or clear, or a failure when `fails` is true.
typedef _Read = ({String name, bool removed, bool fails});

_Read _removed(String name) => (name: name, removed: true, fails: false);
_Read _clear(String name) => (name: name, removed: false, fails: false);
_Read _failure(String name) => (name: name, removed: false, fails: true);

void main() {
  test('B5 the catch-up delays are 300, 700 and 1500 ms', () {
    expect(communityRecordCatchUpDelays, const [
      Duration(milliseconds: 300),
      Duration(milliseconds: 700),
      Duration(milliseconds: 1500),
    ]);
  });

  final rows =
      <
        ({
          String name,
          List<_Read> script,
          String returned,
          int reads,
          List<Duration> sleeps,
        })
      >[
        (
          name: 'a clear first read is returned without waiting',
          script: [_clear('first')],
          returned: 'first',
          reads: 1,
          sleeps: [],
        ),
        (
          name: 'removed, removed, clear returns the clear read',
          script: [_removed('first'), _removed('second'), _clear('third')],
          returned: 'third',
          reads: 3,
          sleeps: [
            const Duration(milliseconds: 300),
            const Duration(milliseconds: 700),
          ],
        ),
        (
          name:
              'always removed stops after three follow-ups and returns '
              'the last read',
          script: [
            _removed('first'),
            _removed('second'),
            _removed('third'),
            _removed('fourth'),
            _removed('fifth'),
          ],
          returned: 'fourth',
          reads: 4,
          sleeps: [
            const Duration(milliseconds: 300),
            const Duration(milliseconds: 700),
            const Duration(milliseconds: 1500),
          ],
        ),
      ];

  for (final row in rows) {
    test('B5 ${row.name}', () async {
      var reads = 0;
      final sleeps = <Duration>[];

      final result = await rereadWhileCommunityRecordLags<_Read>(
        read: () async {
          final next = row.script[reads++];
          if (next.fails) {
            throw ApiException('read ${next.name} failed');
          }
          return next;
        },
        stillRemovedByCommunity: (read) => read.removed,
        sleep: (delay) async => sleeps.add(delay),
      );

      expect(result?.name, row.returned);
      expect(reads, row.reads);
      expect(sleeps, row.sleeps);
    });
  }

  test('B5 a failed first read throws', () async {
    final sleeps = <Duration>[];

    await expectLater(
      rereadWhileCommunityRecordLags<_Read>(
        read: () async => throw ApiException('first read failed'),
        stillRemovedByCommunity: (read) => read.removed,
        sleep: (delay) async => sleeps.add(delay),
      ),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          'first read failed',
        ),
      ),
    );
    expect(sleeps, isEmpty);
  });

  test(
    'B5 a failed follow-up throws instead of returning the stale read',
    () async {
      var reads = 0;
      final script = [_removed('first'), _failure('second')];

      await expectLater(
        rereadWhileCommunityRecordLags<_Read>(
          read: () async {
            final next = script[reads++];
            if (next.fails) {
              throw ApiException('read ${next.name} failed');
            }
            return next;
          },
          stillRemovedByCommunity: (read) => read.removed,
          sleep: (delay) async {},
        ),
        throwsA(
          isA<ApiException>().having(
            (error) => error.message,
            'message',
            'read second failed',
          ),
        ),
      );
      expect(reads, 2);
    },
  );

  test('B5 stops re-reading once shouldContinue is false and returns no '
      'read', () async {
    var reads = 0;
    var showing = true;
    final sleeps = <Duration>[];

    final result = await rereadWhileCommunityRecordLags<_Read>(
      read: () async => _removed('read ${++reads}'),
      stillRemovedByCommunity: (read) => read.removed,
      sleep: (delay) async {
        sleeps.add(delay);
        showing = false;
      },
      shouldContinue: () => showing,
    );

    expect(result, isNull);
    expect(reads, 1);
    expect(sleeps, [const Duration(milliseconds: 300)]);
  });
}
