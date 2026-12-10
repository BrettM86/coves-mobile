import 'package:coves_flutter/utils/removal_copy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RemovalCopy.forCommunityRemovalCode', () {
    const rows = <String, String>{
      'spam': 'Spam',
      'author-banned': 'Author banned',
      'rule-violation': 'Breaks a community rule',
      'zzz-new': 'Other reason',
    };
    for (final MapEntry(key: code, value: text) in rows.entries) {
      test('"$code" reads "$text"', () {
        expect(RemovalCopy.forCommunityRemovalCode(code), text);
      });
    }
  });
}
