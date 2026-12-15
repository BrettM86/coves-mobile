import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/source_scan.dart';

void main() {
  test('only appSnackBar constructs Material snackbars', () {
    final constructor = RegExp(r'\bSnackBar\s*(?:\(|\.new\b)');
    final lines = readSourceLines(
      resolveLibDir(),
      'lib',
      isExempt: isGenerated,
    );
    final locations = [
      for (final line in lines)
        if (constructor.hasMatch(line.code)) line.location,
    ];
    expect(locations, [
      startsWith('lib/widgets/app_snack_bar.dart:'),
    ], reason: 'Use appSnackBar so every message follows the Coastal theme.');
  });
}
