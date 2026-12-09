// The handle is `<name>.<domain>`, so the name is the whole first handle
// label: at least 3 characters (the PDS minimum) and at most 24 (the backend
// limit, equal to the patched PDS's everyday label cap). 2/3/24/25 are
// literals on purpose so a wrong constant cannot pass its own regression test.

import 'package:coves_flutter/utils/community_name_validator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CommunityNameValidator handle label budget', () {
    test('reservedPrefix is the c- prefix older community handles carry', () {
      expect(CommunityNameValidator.reservedPrefix, 'c-');
    });

    test('maxLength is 24 and minLength is 3', () {
      expect(CommunityNameValidator.maxLength, 24);
      expect(CommunityNameValidator.minLength, 3);
    });

    test('a 25-character name is rejected with a message naming 24', () {
      final error = CommunityNameValidator.validate('a' * 25);

      expect(error, isNotNull);
      expect(error, contains('24'));
    });

    test('a 24-character name is accepted', () {
      expect(CommunityNameValidator.validate('a' * 24), isNull);
      expect(CommunityNameValidator.pdsHandleLabelMaxLength, 24);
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
