// The handle is `<name>.<domain>`, so the name is the whole first handle
// label, which the PDS bounds at 3 to 18 characters. 2/3/18/19 are literals
// on purpose so a wrong constant cannot pass its own regression test.

import 'package:coves_flutter/utils/community_name_validator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CommunityNameValidator handle label budget', () {
    test('reservedPrefix is the c- prefix older community handles carry', () {
      expect(CommunityNameValidator.reservedPrefix, 'c-');
    });

    test('maxLength is 18 and minLength is 3', () {
      expect(CommunityNameValidator.maxLength, 18);
      expect(CommunityNameValidator.minLength, 3);
    });

    test('a 19-character name is rejected with a message naming 18', () {
      final error = CommunityNameValidator.validate('a' * 19);

      expect(error, isNotNull);
      expect(error, contains('18'));
    });

    test('an 18-character name is accepted', () {
      expect(CommunityNameValidator.validate('a' * 18), isNull);
      expect(CommunityNameValidator.pdsHandleLabelMaxLength, 18);
    });

    test('a 2-character name is rejected with a message naming 3', () {
      final error = CommunityNameValidator.validate('ab');

      expect(error, isNotNull);
      expect(error, contains('3'));
    });

    test('a 3-character name is accepted', () {
      expect(CommunityNameValidator.validate('abc'), isNull);
    });
  });
}
