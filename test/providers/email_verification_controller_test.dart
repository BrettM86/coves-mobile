import 'dart:async';

import 'package:coves_flutter/models/email_verification.dart';
import 'package:coves_flutter/providers/email_verification_controller.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';

ApiException _serverError(int statusCode, String errorCode) =>
    ApiException(errorCode, statusCode: statusCode, errorCode: errorCode);

/// Records what the controller sends and answers with the queued outcomes;
/// an empty queue answers with success.
class _FakeVerificationApi {
  final requestAnswers = <Future<void> Function()>[];
  final confirmAnswers = <Future<void> Function()>[];
  int requestCount = 0;
  final confirmedCodes = <String>[];
  int verifiedCount = 0;

  Future<void> request() {
    requestCount++;
    return requestAnswers.isEmpty
        ? Future.value()
        : requestAnswers.removeAt(0)();
  }

  Future<void> confirm(String code) {
    confirmedCodes.add(code);
    return confirmAnswers.isEmpty
        ? Future.value()
        : confirmAnswers.removeAt(0)();
  }

  EmailVerificationController controller() => EmailVerificationController(
    request: request,
    confirm: confirm,
    onVerified: () => verifiedCount++,
  );
}

void main() {
  late _FakeVerificationApi api;
  late EmailVerificationController controller;

  setUp(() {
    api = _FakeVerificationApi();
    controller = api.controller();
  });

  tearDown(() => controller.dispose());

  test('starts at start and a successful requestCode moves to code', () async {
    final before = controller.step;
    await controller.requestCode();

    expect(
      [before, controller.step],
      [EmailVerificationStep.start, EmailVerificationStep.code],
    );
  });

  test('a failed requestCode stays at start with the error kind', () async {
    api.requestAnswers.add(
      () async => throw _serverError(429, 'EmailBudgetExhausted'),
    );

    await controller.requestCode();

    expect(
      (controller.step, controller.error),
      (EmailVerificationStep.start, EmailVerificationError.budgetExhausted),
    );
  });

  test('canConfirm needs exactly six digits once whitespace is '
      'stripped', () async {
    await controller.requestCode();
    final inputs = ['12345', 'abcdef', '1234567', '12345x', ' 123 456 '];

    final observed = <bool>[];
    for (final input in inputs) {
      controller.updateCode(input);
      observed.add(controller.canConfirm);
    }

    expect(observed, [false, false, false, false, true]);
  });

  test('confirmCode sends the stripped code and a success moves to done '
      'and reports verified', () async {
    await controller.requestCode();
    controller.updateCode(' 123 456 ');

    await controller.confirmCode();

    expect(
      [api.confirmedCodes, controller.step, api.verifiedCount],
      equals([
        ['123456'],
        EmailVerificationStep.done,
        1,
      ]),
    );
  });

  test('a wrong or expired code stays on the code step with the error '
      'kind', () async {
    final rows = <(String, EmailVerificationError)>[
      ('InvalidEmailCode', EmailVerificationError.invalidCode),
      ('ExpiredEmailCode', EmailVerificationError.expiredCode),
    ];

    final observed = <(EmailVerificationStep, EmailVerificationError?, int)>[];
    for (final (errorCode, _) in rows) {
      final rowApi = _FakeVerificationApi();
      final rowController = rowApi.controller();
      addTearDown(rowController.dispose);
      rowApi.confirmAnswers.add(() async => throw _serverError(400, errorCode));
      await rowController.requestCode();
      rowController.updateCode('123456');

      await rowController.confirmCode();

      observed.add((
        rowController.step,
        rowController.error,
        rowApi.verifiedCount,
      ));
    }

    expect(observed, [
      (EmailVerificationStep.code, EmailVerificationError.invalidCode, 0),
      (EmailVerificationStep.code, EmailVerificationError.expiredCode, 0),
    ]);
  });

  test('EmailAlreadyVerified on confirm or on request counts as '
      'verified', () async {
    final alreadyVerified = _serverError(400, 'EmailAlreadyVerified');

    final confirmApi = _FakeVerificationApi()
      ..confirmAnswers.add(() async => throw alreadyVerified);
    final confirmController = confirmApi.controller();
    addTearDown(confirmController.dispose);
    await confirmController.requestCode();
    confirmController.updateCode('123456');
    await confirmController.confirmCode();

    final requestApi = _FakeVerificationApi()
      ..requestAnswers.add(() async => throw alreadyVerified);
    final requestController = requestApi.controller();
    addTearDown(requestController.dispose);
    await requestController.requestCode();

    expect(
      [
        (
          confirmController.step,
          confirmController.error,
          confirmApi.verifiedCount,
        ),
        (
          requestController.step,
          requestController.error,
          requestApi.verifiedCount,
        ),
      ],
      [
        (EmailVerificationStep.done, null, 1),
        (EmailVerificationStep.done, null, 1),
      ],
    );
  });

  test('resend from the code step requests a new code, stays on code and '
      'clears the previous error', () async {
    api.confirmAnswers.add(
      () async => throw _serverError(400, 'InvalidEmailCode'),
    );
    await controller.requestCode();
    controller.updateCode('123456');
    await controller.confirmCode();
    final afterWrongCode = (controller.step, controller.error);

    await controller.resend();

    expect(
      [afterWrongCode, (controller.step, controller.error)],
      [
        (EmailVerificationStep.code, EmailVerificationError.invalidCode),
        (EmailVerificationStep.code, null),
      ],
    );
    expect(api.requestCount, 2);
  });

  test('a second confirm while one is in flight is ignored', () async {
    final pending = Completer<void>();
    api.confirmAnswers.add(() => pending.future);
    await controller.requestCode();
    controller.updateCode('123456');

    final first = controller.confirmCode();
    final busyWhileInFlight = controller.busy;
    final second = controller.confirmCode();
    pending.complete();
    await Future.wait([first, second]);

    expect(
      [busyWhileInFlight, api.confirmedCodes, controller.step],
      equals([
        true,
        ['123456'],
        EmailVerificationStep.done,
      ]),
    );
  });
}
