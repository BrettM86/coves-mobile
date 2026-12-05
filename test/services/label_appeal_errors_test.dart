// B10: the message shown for each way a label appeal can fail.
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/label_appeal_errors.dart';
import 'package:flutter_test/flutter_test.dart';

const _generic = "Couldn't send your appeal. Try again.";

ApiException _xrpc(int status, String code) =>
    ApiException('server message', statusCode: status, errorCode: code);

void main() {
  test('B10 labelAppealErrorMessage maps each error name to its message', () {
    final rows = <(String, Object, String)>[
      (
        'AppealAlreadyOpen',
        _xrpc(400, 'AppealAlreadyOpen'),
        'You already have an open appeal for this.',
      ),
      (
        'AlreadyAppealed',
        _xrpc(400, 'AlreadyAppealed'),
        'You already appealed this version.',
      ),
      (
        'NoActiveLabel',
        _xrpc(400, 'NoActiveLabel'),
        'This no longer has a Coves moderation label.',
      ),
      (
        'SubjectChanged',
        _xrpc(400, 'SubjectChanged'),
        'This changed after it was labeled. Reload and try again.',
      ),
      ('NotSubjectAuthor', _xrpc(403, 'NotSubjectAuthor'), _generic),
      ('InvalidRequest', _xrpc(400, 'InvalidRequest'), _generic),
      ('RateLimitExceeded', _xrpc(429, 'RateLimitExceeded'), _generic),
      ('no error name', ApiException('boom', statusCode: 400), _generic),
      ('network', NetworkException('offline'), _generic),
      ('not an ApiException', StateError('bug'), _generic),
    ];
    for (final (name, error, message) in rows) {
      expect(labelAppealErrorMessage(error), message, reason: name);
    }
  });

  test('T2 isFinalLabelAppealError is true only for the errors that end the '
      'appeal', () {
    final rows = <(String, Object, bool)>[
      ('AppealAlreadyOpen', _xrpc(400, 'AppealAlreadyOpen'), true),
      ('AlreadyAppealed', _xrpc(400, 'AlreadyAppealed'), true),
      ('NoActiveLabel', _xrpc(400, 'NoActiveLabel'), true),
      ('SubjectChanged', _xrpc(400, 'SubjectChanged'), false),
      ('InvalidRequest', _xrpc(400, 'InvalidRequest'), false),
      ('NotSubjectAuthor', _xrpc(403, 'NotSubjectAuthor'), false),
      ('RateLimitExceeded', _xrpc(429, 'RateLimitExceeded'), false),
      ('network', NetworkException('offline'), false),
    ];
    for (final (name, error, isFinal) in rows) {
      expect(isFinalLabelAppealError(error), isFinal, reason: name);
    }
  });
}
