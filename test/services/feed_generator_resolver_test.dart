import 'dart:async';

import 'package:coves_flutter/services/seen_reporter.dart';
import 'package:flutter_test/flutter_test.dart';

const List<String> describedUris = [
  'at://did:web:dev.example/social.coves.feed.generator/discover-hot',
  'at://did:web:dev.example/social.coves.feed.generator/hot',
  'at://did:web:dev.example/social.coves.feed.generator/new',
  'at://did:web:dev.example/social.coves.feed.generator/top',
];

void main() {
  test('B8 maps record keys to the described generator uris', () async {
    final resolver = FeedGeneratorResolver(() async => describedUris);

    expect(
      await resolver.resolve('discover-hot'),
      'at://did:web:dev.example/social.coves.feed.generator/discover-hot',
    );
    expect(
      await resolver.resolve('new'),
      'at://did:web:dev.example/social.coves.feed.generator/new',
    );
    expect(await resolver.resolve('best'), isNull);
  });

  test('B8 one describe is shared by concurrent and later resolves', () async {
    var describeCalls = 0;
    final pending = Completer<List<String>>();
    final resolver = FeedGeneratorResolver(() {
      describeCalls++;
      return pending.future;
    });

    final first = resolver.resolve('hot');
    final second = resolver.resolve('top');
    pending.complete(describedUris);

    expect(
      await first,
      'at://did:web:dev.example/social.coves.feed.generator/hot',
    );
    expect(
      await second,
      'at://did:web:dev.example/social.coves.feed.generator/top',
    );
    expect(
      await resolver.resolve('discover-hot'),
      'at://did:web:dev.example/social.coves.feed.generator/discover-hot',
    );
    expect(describeCalls, 1);
  });

  test(
    'B8 a failed describe resolves null and the next resolve retries',
    () async {
      var describeCalls = 0;
      final resolver = FeedGeneratorResolver(() async {
        describeCalls++;
        if (describeCalls == 1) {
          throw StateError('describe failed');
        }
        return describedUris;
      });

      expect(await resolver.resolve('hot'), isNull);
      expect(
        await resolver.resolve('hot'),
        'at://did:web:dev.example/social.coves.feed.generator/hot',
      );
      expect(describeCalls, 2);
    },
  );

  test('F4 a describe with no generators resolves null and the next resolve '
      'retries', () async {
    var describeCalls = 0;
    final resolver = FeedGeneratorResolver(() async {
      describeCalls++;
      return describeCalls == 1 ? const <String>[] : describedUris;
    });

    expect(await resolver.resolve('hot'), isNull);
    expect(
      await resolver.resolve('hot'),
      'at://did:web:dev.example/social.coves.feed.generator/hot',
    );
  });
}
