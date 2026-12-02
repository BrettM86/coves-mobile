// STUB: remove with the stub bodies.
// ignore_for_file: avoid_unused_constructor_parameters

import 'package:flutter/foundation.dart';

import '../models/email_verification.dart';

// STUB
enum EmailVerificationStep { start, code, done }

// STUB
class EmailVerificationController extends ChangeNotifier {
  EmailVerificationController({
    required Future<void> Function() request,
    required Future<void> Function(String code) confirm,
    required void Function() onVerified,
  });

  EmailVerificationStep get step => EmailVerificationStep.start;
  bool get busy => false;
  EmailVerificationError? get error => null;
  bool get canConfirm => false;

  void updateCode(String code) {}

  Future<void> requestCode() async {}

  Future<void> confirmCode() async {}

  Future<void> resend() async {}
}
