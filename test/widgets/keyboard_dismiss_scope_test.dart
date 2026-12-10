import 'package:coves_flutter/widgets/keyboard_dismiss_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/theme_pump.dart';

void main() {
  testWidgets('unfocuses active field when keyboard closes in foreground', (
    tester,
  ) async {
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    addTearDown(tester.view.resetViewInsets);

    await pumpUnderAppTheme(
      tester,
      KeyboardDismissScope(child: TextField(focusNode: focusNode)),
    );

    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    expect(focusNode.hasFocus, isFalse);
  });

  testWidgets('keeps focus when keyboard closes while app is paused', (
    tester,
  ) async {
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );

    await pumpUnderAppTheme(
      tester,
      KeyboardDismissScope(child: TextField(focusNode: focusNode)),
    );

    focusNode.requestFocus();
    await tester.pump();

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();

    expect(focusNode.hasFocus, isTrue);
  });
}
