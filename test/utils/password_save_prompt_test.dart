import 'dart:async';

import 'package:coves_flutter/utils/password_save_prompt.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records the text-input channel calls and returns them.
List<MethodCall> _recordTextInputCalls(WidgetTester tester) {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.textInput,
    (call) async {
      calls.add(call);
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.textInput,
      null,
    ),
  );
  return calls;
}

void main() {
  testWidgets('commits the autofill context so the password manager offers '
      'to save', (tester) async {
    final calls = _recordTextInputCalls(tester);

    final done = savePasswordAndWait();
    await tester.pump(passwordSavePromptAppearWithin);
    await done;

    expect(
      calls.where((call) => call.method == 'TextInput.finishAutofillContext'),
      [isA<MethodCall>().having((call) => call.arguments, 'shouldSave', true)],
    );
  });

  testWidgets('with no save prompt it completes once the wait for one runs '
      'out', (tester) async {
    _recordTextInputCalls(tester);
    var completed = false;
    unawaited(savePasswordAndWait().then((_) => completed = true));

    await tester.pump(
      passwordSavePromptAppearWithin - const Duration(milliseconds: 1),
    );
    expect(completed, isFalse);

    await tester.pump(const Duration(milliseconds: 1));
    expect(completed, isTrue);
  });

  testWidgets('while the save prompt shows it waits, however long, and '
      'completes when the app is resumed', (tester) async {
    _recordTextInputCalls(tester);
    var completed = false;
    unawaited(savePasswordAndWait().then((_) => completed = true));

    await tester.pump(const Duration(milliseconds: 200));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 30));
    expect(completed, isFalse, reason: 'the prompt is still showing');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(completed, isTrue);
  });

  testWidgets('a prompt that shows after the wait ran out is not waited for', (
    tester,
  ) async {
    _recordTextInputCalls(tester);
    var completed = false;
    unawaited(savePasswordAndWait().then((_) => completed = true));

    await tester.pump(passwordSavePromptAppearWithin);
    expect(completed, isTrue);

    // The listener is gone: later lifecycle changes do nothing.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });

  testWidgets('an app already in the background waits until it is resumed', (
    tester,
  ) async {
    _recordTextInputCalls(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    var completed = false;
    unawaited(savePasswordAndWait().then((_) => completed = true));

    await tester.pump(passwordSavePromptAppearWithin * 4);
    expect(completed, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(completed, isTrue);
  });
}
