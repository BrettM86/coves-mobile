import 'package:flutter/foundation.dart';

import '../models/email_verification.dart';
import '../services/api_exceptions.dart';

/// Where the email code step is: before sending, entering a code, or done.
enum EmailVerificationStep { start, code, done }

final _whitespace = RegExp(r'\s');
final _sixDigits = RegExp(r'^\d{6}$');

/// Drives the email verification code step: send a code, confirm it, send a
/// new one. One call runs at a time.
class EmailVerificationController extends ChangeNotifier {
  EmailVerificationController({
    required this._request,
    required this._confirm,
    required this._onVerified,
  });

  final Future<void> Function() _request;
  final Future<void> Function(String code) _confirm;
  final void Function() _onVerified;

  EmailVerificationStep _step = EmailVerificationStep.start;
  bool _busy = false;
  EmailVerificationError? _error;
  String _code = '';
  bool _isDisposed = false;

  EmailVerificationStep get step => _step;
  bool get busy => _busy;
  EmailVerificationError? get error => _error;

  /// True when the entered code is six digits once whitespace is removed.
  bool get canConfirm => _sixDigits.hasMatch(_strippedCode);

  String get _strippedCode => _code.replaceAll(_whitespace, '');

  void updateCode(String code) {
    if (code == _code) {
      return;
    }
    _code = code;
    _notify();
  }

  /// Sends a verification code and moves to the code step.
  Future<void> requestCode() => _run(_request);

  /// Confirms the entered code; does nothing unless [canConfirm].
  Future<void> confirmCode() async {
    if (!canConfirm) {
      return;
    }
    final code = _strippedCode;
    await _run(() => _confirm(code), verifiesOnSuccess: true);
  }

  /// Sends a new code from the code step.
  Future<void> resend() => _run(_request);

  Future<void> _run(
    Future<void> Function() call, {
    bool verifiesOnSuccess = false,
  }) async {
    if (_busy || _step == EmailVerificationStep.done) {
      return;
    }
    _busy = true;
    _error = null;
    _notify();
    try {
      await call();
      if (verifiesOnSuccess) {
        _markVerified();
      } else {
        _step = EmailVerificationStep.code;
      }
    } on Exception catch (e) {
      if (e is ApiException && e.errorCode == 'EmailAlreadyVerified') {
        _markVerified();
      } else {
        _error = emailVerificationErrorFor(e);
        if (_error == EmailVerificationError.generic && kDebugMode) {
          debugPrint(
            '❌ Email verification failed: '
            '${e is ApiException ? 'HTTP ${e.statusCode}' : e.runtimeType}',
          );
        }
      }
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _markVerified() {
    _step = EmailVerificationStep.done;
    _onVerified();
  }

  void _notify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
