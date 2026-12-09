import 'dart:async';

import 'package:coves_flutter/models/signup.dart';
import 'package:coves_flutter/providers/signup_controller.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/signup_api_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

const _password = 'pw-SECRET-123';
const _ticket1 = SignupTicket(
  value: 'ticket-1',
  verification: SignupVerification.codeSent,
);
const _created = CreatedAccount(
  did: 'did:plc:alice',
  handle: 'alice.coves.social',
);

/// Records every call the controller makes to the sign-up API and answers
/// with the reply the test set.
class _FakeSignupApi implements SignupApiService {
  final calls = <(String, Map<String, Object?>)>[];

  Future<HandleAvailabilityResult> Function(String handle) onCheck = (
    _,
  ) async => const HandleAvailabilityResult(available: true);
  Future<SignupTicket> Function() onRequestCode = () async => _ticket1;
  Future<CreatedAccount> Function() onCreate = () async => _created;

  List<Map<String, Object?>> callsTo(String name) => [
    for (final (callName, args) in calls)
      if (callName == name) args,
  ];

  @override
  Future<HandleAvailabilityResult> checkHandleAvailability(String handle) {
    calls.add(('check', {'handle': handle}));
    return onCheck(handle);
  }

  @override
  Future<SignupTicket> requestSignupEmailCode({
    required String email,
    required String turnstileToken,
  }) {
    calls.add((
      'requestCode',
      {'email': email, 'turnstileToken': turnstileToken},
    ));
    return onRequestCode();
  }

  @override
  Future<CreatedAccount> createAccount({
    required String handle,
    required String email,
    required String password,
    required String acceptedTermsVersion,
    required String signupTicket,
    String? emailCode,
  }) {
    calls.add((
      'create',
      {
        'handle': handle,
        'email': email,
        'password': password,
        'acceptedTermsVersion': acceptedTermsVersion,
        'signupTicket': signupTicket,
        'emailCode': ?emailCode,
      },
    ));
    return onCreate();
  }

  @override
  void dispose() {}
}

class _Harness {
  _Harness() {
    controller = SignupController(
      api: api,
      signIn: (handle) {
        signIns.add(handle);
        return onSignIn(handle);
      },
      handleSuffix: '.coves.social',
    );
    addTearDown(() {
      if (!_disposed) {
        controller.dispose();
      }
    });
  }

  final api = _FakeSignupApi();
  final signIns = <String>[];
  Future<void> Function(String handle) onSignIn = (_) async {};
  late final SignupController controller;
  var _disposed = false;

  void dispose() {
    _disposed = true;
    controller.dispose();
  }
}

const _debounce = Duration(milliseconds: 400);

/// Card 1 filled with "Alice " and a valid password, availability answered.
void _fillAccount(_Harness h, FakeAsync async) {
  h.controller
    ..setUsername('Alice ')
    ..setPassword(_password);
  async
    ..elapse(_debounce)
    ..flushMicrotasks();
}

/// On card 2 with no ticket.
void _toEmailCard(_Harness h, FakeAsync async) {
  _fillAccount(h, async);
  unawaited(h.controller.submitAccount());
  async.flushMicrotasks();
}

/// On card 3 holding ticket-1 for alice@example.test.
void _toCodeCard(_Harness h, FakeAsync async) {
  _toEmailCard(h, async);
  h.controller.setEmail('alice@example.test');
  unawaited(h.controller.requestCode('tok-1'));
  async.flushMicrotasks();
}

void main() {
  group('B2 availability', () {
    test('B2 checks the trimmed lowercase handle once, 400 ms after the last '
        'keystroke', () {
      fakeAsync((async) {
        final h = _Harness();

        h.controller.setUsername('Alice');
        async.elapse(const Duration(milliseconds: 300));
        h.controller.setUsername('  AliceSmith ');
        async.elapse(const Duration(milliseconds: 399));
        final before = [...h.api.callsTo('check')];
        final stateBefore = h.controller.availability;
        async
          ..elapse(const Duration(milliseconds: 1))
          ..flushMicrotasks();

        expect(
          [
            h.controller.handle,
            before,
            stateBefore,
            h.api.callsTo('check'),
            h.controller.availability,
          ],
          [
            'alicesmith.coves.social',
            <Object?>[],
            AvailabilityState.checking,
            [
              {'handle': 'alicesmith.coves.social'},
            ],
            AvailabilityState.available,
          ],
        );
      });
    });

    test('B2 maps available, taken, invalid with its message, and other '
        'reasons or a failed check to unknown', () {
      final replies = <Future<HandleAvailabilityResult> Function(String)>[
        (_) async => const HandleAvailabilityResult(available: true),
        (_) async =>
            const HandleAvailabilityResult(available: false, reason: 'taken'),
        (_) async => const HandleAvailabilityResult(
          available: false,
          reason: 'invalid',
          message: 'Handles must start with a letter.',
        ),
        (_) async => const HandleAvailabilityResult(
          available: false,
          reason: 'reserved',
        ),
        (_) async => throw NetworkException('Network error'),
      ];
      final observed = <Object?>[];
      for (final reply in replies) {
        fakeAsync((async) {
          final h = _Harness();
          h.api.onCheck = reply;

          h.controller.setUsername('alice');
          async
            ..elapse(_debounce)
            ..flushMicrotasks();

          observed.add((
            h.controller.availability,
            h.controller.availabilityMessage,
          ));
        });
      }

      expect(observed, [
        (AvailabilityState.available, null),
        (AvailabilityState.taken, null),
        (AvailabilityState.invalid, 'Handles must start with a letter.'),
        (AvailabilityState.unknown, null),
        (AvailabilityState.unknown, null),
      ]);
    });

    test('B2 ignores an answer for an earlier username', () {
      fakeAsync((async) {
        final h = _Harness();
        final replies = <String, Completer<HandleAvailabilityResult>>{
          'alice.coves.social': Completer(),
          'alicia.coves.social': Completer(),
        };
        h.api.onCheck = (handle) => replies[handle]!.future;

        h.controller.setUsername('alice');
        async.elapse(_debounce);
        h.controller.setUsername('alicia');
        async.elapse(_debounce);
        replies['alice.coves.social']!.complete(
          const HandleAvailabilityResult(available: false, reason: 'taken'),
        );
        async.flushMicrotasks();
        final whileNewerPending = h.controller.availability;
        replies['alicia.coves.social']!.complete(
          const HandleAvailabilityResult(available: true),
        );
        async.flushMicrotasks();

        expect(
          [whileNewerPending, h.controller.availability],
          [AvailabilityState.checking, AvailabilityState.available],
        );
      });
    });

    test('B2 an empty username is idle and sends no check', () {
      fakeAsync((async) {
        final h = _Harness();

        h.controller.setUsername('alice');
        async.elapse(const Duration(milliseconds: 100));
        h.controller.setUsername('   ');
        async
          ..elapse(const Duration(seconds: 1))
          ..flushMicrotasks();

        expect(
          [h.api.callsTo('check'), h.controller.availability],
          [<Object?>[], AvailabilityState.idle],
        );
      });
    });
  });

  group('B3 card 1', () {
    test('B3 canContinueAccount needs a username, a handle not taken or '
        'invalid, and 8 password characters', () {
      final cases =
          <(String, Future<HandleAvailabilityResult> Function(String), String)>[
            (
              '',
              (_) async => const HandleAvailabilityResult(available: true),
              'abcdefgh',
            ),
            (
              'alice',
              (_) async => const HandleAvailabilityResult(
                available: false,
                reason: 'taken',
              ),
              'abcdefgh',
            ),
            (
              'alice',
              (_) async => const HandleAvailabilityResult(
                available: false,
                reason: 'invalid',
                message: 'Handles must start with a letter.',
              ),
              'abcdefgh',
            ),
            (
              'alice',
              (_) async => const HandleAvailabilityResult(available: true),
              'abcdefg',
            ),
            (
              'alice',
              (_) async => const HandleAvailabilityResult(available: true),
              'abcdefgh',
            ),
            (
              'alice',
              (_) async => throw NetworkException('Network error'),
              'abcdefgh',
            ),
          ];
      final observed = <bool>[];
      for (final (username, reply, password) in cases) {
        fakeAsync((async) {
          final h = _Harness();
          h.api.onCheck = reply;

          h.controller
            ..setUsername(username)
            ..setPassword(password);
          async
            ..elapse(_debounce)
            ..flushMicrotasks();

          observed.add(h.controller.canContinueAccount);
        });
      }

      expect(observed, [false, false, false, false, true, true]);
    });

    test('B3 Continue without a ticket moves to card 2 with no request', () {
      fakeAsync((async) {
        final h = _Harness();
        _fillAccount(h, async);

        unawaited(h.controller.submitAccount());
        async.flushMicrotasks();

        expect(
          [
            h.controller.card,
            h.api.callsTo('requestCode'),
            h.api.callsTo('create'),
          ],
          [SignupCard.email, <Object?>[], <Object?>[]],
        );
      });
    });

    test('B3 Continue with a held ticket resubmits createAccount with the '
        "ticket's email and no new code request", () {
      fakeAsync((async) {
        final h = _Harness();
        var creates = 0;
        h.api.onCreate = () async {
          creates++;
          if (creates == 1) {
            throw ApiException(
              'Handle not available',
              statusCode: 400,
              errorCode: 'HandleNotAvailable',
            );
          }
          return const CreatedAccount(
            did: 'did:plc:alice2',
            handle: 'alice2.coves.social',
          );
        };
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();
        final cardAfterRefusal = h.controller.card;

        h.controller
          ..setEmail('other@example.test')
          ..setUsername('Alice2');
        async
          ..elapse(_debounce)
          ..flushMicrotasks();
        unawaited(h.controller.submitAccount());
        async.flushMicrotasks();

        expect(
          [
            cardAfterRefusal,
            h.api.callsTo('requestCode').length,
            h.api.callsTo('create').last,
          ],
          [
            SignupCard.account,
            1,
            {
              'handle': 'alice2.coves.social',
              'email': 'alice@example.test',
              'password': _password,
              'acceptedTermsVersion': '2026-11-14',
              'signupTicket': 'ticket-1',
              'emailCode': '123456',
            },
          ],
        );
      });
    });
  });

  group('B4 code request', () {
    test('B4 a codeSent reply shows card 3 for that email', () {
      fakeAsync((async) {
        final h = _Harness();
        _toEmailCard(h, async);
        h.controller.setEmail('alice@example.test');

        unawaited(h.controller.requestCode('tok-1'));
        async.flushMicrotasks();

        expect(
          [
            h.controller.card,
            h.controller.codeSentTo,
            h.api.callsTo('requestCode'),
          ],
          [
            SignupCard.code,
            'alice@example.test',
            [
              {'email': 'alice@example.test', 'turnstileToken': 'tok-1'},
            ],
          ],
        );
      });
    });

    test('B4 a skipped reply creates the account at once without emailCode, '
        'for the email the request was sent to', () {
      fakeAsync((async) {
        final h = _Harness();
        final reply = Completer<SignupTicket>();
        h.api.onRequestCode = () => reply.future;
        _toEmailCard(h, async);
        h.controller.setEmail('alice@example.test');

        unawaited(h.controller.requestCode('tok-1'));
        async.flushMicrotasks();
        h.controller.setEmail('edited@example.test');
        reply.complete(
          const SignupTicket(
            value: 'ticket-skip',
            verification: SignupVerification.skipped,
          ),
        );
        async.flushMicrotasks();

        expect(
          [h.api.callsTo('create'), h.controller.finished],
          [
            [
              {
                'handle': 'alice.coves.social',
                'email': 'alice@example.test',
                'password': _password,
                'acceptedTermsVersion': '2026-11-14',
                'signupTicket': 'ticket-skip',
              },
            ],
            true,
          ],
        );
      });
    });

    test('B4+ a resend from card 3 goes to the address the code was sent to '
        'and the account uses the new ticket', () {
      fakeAsync((async) {
        final h = _Harness();
        _toCodeCard(h, async);
        h.api.onRequestCode = () async => const SignupTicket(
          value: 'ticket-2',
          verification: SignupVerification.codeSent,
        );

        h.controller.setEmail('changed@example.test');
        unawaited(h.controller.requestCode('tok-2'));
        async.flushMicrotasks();
        h.controller.setEmailCode('654321');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();

        expect(
          [h.api.callsTo('requestCode').last, h.api.callsTo('create')],
          [
            {'email': 'alice@example.test', 'turnstileToken': 'tok-2'},
            [
              {
                'handle': 'alice.coves.social',
                'email': 'alice@example.test',
                'password': _password,
                'acceptedTermsVersion': '2026-11-14',
                'signupTicket': 'ticket-2',
                'emailCode': '654321',
              },
            ],
          ],
        );
      });
    });

    test('B4+ the code field clears when a resend starts and a code typed '
        'while it is pending survives the reply', () {
      fakeAsync((async) {
        final h = _Harness();
        _toCodeCard(h, async);
        final reply = Completer<SignupTicket>();
        h.api.onRequestCode = () => reply.future;
        h.controller.setEmailCode('111111');

        unawaited(h.controller.requestCode('tok-2'));
        async.flushMicrotasks();
        final atStart = h.controller.emailCode;
        h.controller.setEmailCode('222222');
        reply.complete(
          const SignupTicket(
            value: 'ticket-2',
            verification: SignupVerification.codeSent,
          ),
        );
        async.flushMicrotasks();

        expect([atStart, h.controller.emailCode], ['', '222222']);
      });
    });

    test('B4 changeEmail drops the ticket, code and address and returns to '
        'card 2', () {
      fakeAsync((async) {
        final h = _Harness();
        h.api.onCreate = () async => throw ApiException(
          'Invalid email code',
          statusCode: 400,
          errorCode: 'InvalidEmailCode',
        );
        _toCodeCard(h, async);
        h.controller.setEmailCode('000000');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();

        h.controller.changeEmail();
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();

        expect(
          [
            h.controller.card,
            h.controller.codeSentTo,
            h.controller.emailCode,
            h.controller.error,
            h.controller.canSubmitCode,
            h.api.callsTo('create').length,
          ],
          [SignupCard.email, null, '', null, false, 1],
        );
      });
    });

    test('B4 backToAccount returns to card 1 from card 2 only', () {
      final observed = <Object?>[];
      for (final toCard in [_toEmailCard, _toCodeCard]) {
        fakeAsync((async) {
          final h = _Harness();
          toCard(h, async);

          observed.add((h.controller.backToAccount(), h.controller.card));
        });
      }

      expect(observed, [(true, SignupCard.account), (false, SignupCard.code)]);
    });
  });

  test('B5 routes every error reply to its card and code, keeping or '
      'dropping the ticket', () {
    ApiException xrpc(int status, String error, [String? message]) =>
        status >= 500
        ? ServerException(
            message ?? error,
            statusCode: status,
            errorCode: error,
          )
        : ApiException(message ?? error, statusCode: status, errorCode: error);
    final tooMany = ApiException('Too Many Requests', statusCode: 429);
    final network = NetworkException('Network error');

    // (row, where the error happens, the error)
    final rows = <(String, String, Exception)>[
      ('code request 429', 'codeRequest', tooMany),
      ('code request InvalidEmail', 'codeRequest', xrpc(400, 'InvalidEmail')),
      (
        'code request InvalidCaptcha',
        'codeRequest',
        xrpc(403, 'InvalidCaptcha'),
      ),
      (
        'code request CaptchaUnavailable',
        'codeRequest',
        xrpc(503, 'CaptchaUnavailable'),
      ),
      ('code request network', 'codeRequest', network),
      (
        'code request bad body',
        'codeRequest',
        ApiException('Invalid sign-up response'),
      ),
      ('resend InvalidCaptcha', 'resend', xrpc(403, 'InvalidCaptcha')),
      ('resend 429', 'resend', tooMany),
      ('create 429', 'create', tooMany),
      ('create HandleNotAvailable', 'create', xrpc(400, 'HandleNotAvailable')),
      (
        'create InvalidHandle',
        'create',
        xrpc(400, 'InvalidHandle', 'Handles cannot contain spaces.'),
      ),
      (
        'create WeakPassword',
        'create',
        xrpc(400, 'WeakPassword', 'Password is too common.'),
      ),
      (
        'create InvalidHandle without a message',
        'create',
        xrpc(400, 'InvalidHandle'),
      ),
      (
        'create WeakPassword without a message',
        'create',
        xrpc(400, 'WeakPassword'),
      ),
      (
        'create WeakPassword with an empty message',
        'create',
        ApiException('', statusCode: 400, errorCode: 'WeakPassword'),
      ),
      ('create InvalidEmail', 'create', xrpc(400, 'InvalidEmail')),
      ('create InvalidEmailCode', 'create', xrpc(400, 'InvalidEmailCode')),
      (
        'create ExpiredSignupTicket after a code',
        'create',
        xrpc(400, 'ExpiredSignupTicket'),
      ),
      (
        'create InvalidSignupTicket when skipped',
        'createSkipped',
        xrpc(400, 'InvalidSignupTicket'),
      ),
      (
        'create EmailAlreadyRegistered',
        'create',
        xrpc(400, 'EmailAlreadyRegistered'),
      ),
      (
        'create AccountSetupIncomplete',
        'create',
        xrpc(500, 'AccountSetupIncomplete'),
      ),
      ('create AccountNotCreated', 'create', xrpc(400, 'AccountNotCreated')),
      ('create network', 'create', network),
    ];

    final observed = <Object?>[];
    for (final (name, where, error) in rows) {
      fakeAsync((async) {
        final h = _Harness();
        switch (where) {
          case 'codeRequest':
            h.api.onRequestCode = () async => throw error;
            _toCodeCard(h, async);
          case 'resend':
            _toCodeCard(h, async);
            h.api.onRequestCode = () async => throw error;
            unawaited(h.controller.requestCode('tok-2'));
            async.flushMicrotasks();
          case 'create':
            h.api.onCreate = () async => throw error;
            _toCodeCard(h, async);
            h.controller.setEmailCode('123456');
            unawaited(h.controller.submitCode());
            async.flushMicrotasks();
          case 'createSkipped':
            h.api.onRequestCode = () async => const SignupTicket(
              value: 'ticket-skip',
              verification: SignupVerification.skipped,
            );
            h.api.onCreate = () async => throw error;
            _toCodeCard(h, async);
        }
        final c = h.controller;
        observed.add((
          name,
          c.card,
          c.error?.card,
          c.error?.code,
          c.error?.message,
          c.availability,
          c.canSubmitCode,
          c.finished,
        ));
      });
    }

    const email = SignupCard.email;
    const code = SignupCard.code;
    const account = SignupCard.account;
    const available = AvailabilityState.available;
    expect(observed, [
      (
        'code request 429',
        email,
        email,
        SignupErrorCode.rateLimited,
        null,
        available,
        false,
        false,
      ),
      (
        'code request InvalidEmail',
        email,
        email,
        SignupErrorCode.invalidEmail,
        null,
        available,
        false,
        false,
      ),
      (
        'code request InvalidCaptcha',
        email,
        email,
        SignupErrorCode.captcha,
        null,
        available,
        false,
        false,
      ),
      (
        'code request CaptchaUnavailable',
        email,
        email,
        SignupErrorCode.generic,
        null,
        available,
        false,
        false,
      ),
      (
        'code request network',
        email,
        email,
        SignupErrorCode.generic,
        null,
        available,
        false,
        false,
      ),
      (
        'code request bad body',
        email,
        email,
        SignupErrorCode.generic,
        null,
        available,
        false,
        false,
      ),
      (
        'resend InvalidCaptcha',
        code,
        code,
        SignupErrorCode.captcha,
        null,
        available,
        true,
        false,
      ),
      (
        'resend 429',
        code,
        code,
        SignupErrorCode.rateLimited,
        null,
        available,
        true,
        false,
      ),
      (
        'create 429',
        code,
        code,
        SignupErrorCode.rateLimited,
        null,
        available,
        true,
        false,
      ),
      (
        'create HandleNotAvailable',
        account,
        account,
        SignupErrorCode.handleTaken,
        null,
        AvailabilityState.taken,
        true,
        false,
      ),
      (
        'create InvalidHandle',
        account,
        account,
        SignupErrorCode.handleInvalid,
        'Handles cannot contain spaces.',
        available,
        true,
        false,
      ),
      (
        'create WeakPassword',
        account,
        account,
        SignupErrorCode.weakPassword,
        'Password is too common.',
        available,
        true,
        false,
      ),
      (
        'create InvalidHandle without a message',
        account,
        account,
        SignupErrorCode.handleInvalid,
        null,
        available,
        true,
        false,
      ),
      (
        'create WeakPassword without a message',
        account,
        account,
        SignupErrorCode.weakPassword,
        null,
        available,
        true,
        false,
      ),
      (
        'create WeakPassword with an empty message',
        account,
        account,
        SignupErrorCode.weakPassword,
        null,
        available,
        true,
        false,
      ),
      (
        'create InvalidEmail',
        email,
        email,
        SignupErrorCode.invalidEmail,
        null,
        available,
        false,
        false,
      ),
      (
        'create InvalidEmailCode',
        code,
        code,
        SignupErrorCode.invalidCode,
        null,
        available,
        true,
        false,
      ),
      (
        'create ExpiredSignupTicket after a code',
        code,
        code,
        SignupErrorCode.expiredCode,
        null,
        available,
        false,
        false,
      ),
      (
        'create InvalidSignupTicket when skipped',
        email,
        email,
        SignupErrorCode.expiredTicket,
        null,
        available,
        false,
        false,
      ),
      (
        'create EmailAlreadyRegistered',
        code,
        code,
        SignupErrorCode.alreadyRegistered,
        null,
        available,
        false,
        false,
      ),
      (
        'create AccountSetupIncomplete',
        code,
        code,
        SignupErrorCode.setupIncomplete,
        null,
        available,
        false,
        true,
      ),
      (
        'create AccountNotCreated',
        code,
        code,
        SignupErrorCode.generic,
        null,
        available,
        true,
        false,
      ),
      (
        'create network',
        code,
        code,
        SignupErrorCode.generic,
        null,
        available,
        true,
        false,
      ),
    ]);
  });

  test('B5+ after AccountSetupIncomplete, retrySignIn signs in the submitted '
      'handle without a new createAccount', () {
    fakeAsync((async) {
      final h = _Harness();
      h.api.onCreate = () async => throw ServerException(
        'Account setup incomplete',
        statusCode: 500,
        errorCode: 'AccountSetupIncomplete',
      );
      _toCodeCard(h, async);
      h.controller.setEmailCode('123456');
      unawaited(h.controller.submitCode());
      async.flushMicrotasks();

      unawaited(h.controller.retrySignIn());
      async.flushMicrotasks();

      expect(
        [h.signIns, h.api.callsTo('create').length, h.controller.signedIn],
        [
          ['alice.coves.social'],
          1,
          true,
        ],
      );
    });
  });

  group('B6 finish and sign-in hand-off', () {
    test('B6 a created account finishes the flow and signs in the created '
        'handle', () {
      fakeAsync((async) {
        final h = _Harness();
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');

        unawaited(h.controller.submitCode());
        async.flushMicrotasks();

        expect(
          [
            h.controller.finished,
            h.signIns,
            h.controller.signedIn,
            h.controller.error,
          ],
          [
            true,
            ['alice.coves.social'],
            true,
            null,
          ],
        );
      });
    });

    test('B6 a cancelled or failed sign-in shows setupIncomplete on the '
        'current card and later submits send nothing', () {
      final observed = <Object?>[];
      for (final fail in <Never Function()>[
        () => throw StateError('Sign-in cancelled'),
        () => throw Exception('Sign-in failed'),
      ]) {
        fakeAsync((async) {
          final h = _Harness()..onSignIn = (_) async => fail();
          _toCodeCard(h, async);
          h.controller.setEmailCode('123456');
          unawaited(h.controller.submitCode());
          async.flushMicrotasks();

          unawaited(h.controller.submitCode());
          unawaited(h.controller.submitAccount());
          unawaited(h.controller.requestCode('tok-3'));
          async.flushMicrotasks();

          observed.add((
            h.controller.card,
            h.controller.error?.card,
            h.controller.error?.code,
            h.controller.finished,
            h.controller.signedIn,
            h.api.callsTo('create').length,
            h.api.callsTo('requestCode').length,
          ));
        });
      }

      const row = (
        SignupCard.code,
        SignupCard.code,
        SignupErrorCode.setupIncomplete,
        true,
        false,
        1,
        1,
      );
      expect(observed, [row, row]);
    });

    test('B6 retrySignIn signs the same handle in again and succeeds', () {
      fakeAsync((async) {
        final h = _Harness();
        var attempts = 0;
        h.onSignIn = (_) async {
          attempts++;
          if (attempts == 1) {
            throw StateError('Sign-in cancelled');
          }
        };
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();

        unawaited(h.controller.retrySignIn());
        async.flushMicrotasks();

        expect(
          [h.signIns, h.controller.signedIn, h.api.callsTo('create').length],
          [
            ['alice.coves.social', 'alice.coves.social'],
            true,
            1,
          ],
        );
      });
    });

    test('B6 the password reaches only createAccount', () {
      fakeAsync((async) {
        final h = _Harness();
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();

        final elsewhere = [
          for (final (name, args) in h.api.calls)
            if (name != 'create') args,
          ...h.signIns,
        ].toString();
        expect(
          [
            elsewhere.contains(_password),
            h.api.callsTo('create').single['password'],
          ],
          [false, _password],
        );
      });
    });

    test('B6+ a held createAccount reply blocks a second submit', () {
      fakeAsync((async) {
        final h = _Harness();
        final reply = Completer<CreatedAccount>();
        h.api.onCreate = () => reply.future;
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');

        unawaited(h.controller.submitCode());
        async.flushMicrotasks();
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();
        reply.complete(_created);
        async.flushMicrotasks();

        expect(h.api.callsTo('create').length, 1);
      });
    });

    test('B6+ while sign-in runs the flow is finished and busy and submits '
        'send nothing', () {
      fakeAsync((async) {
        final h = _Harness();
        final signIn = Completer<void>();
        h.onSignIn = (_) => signIn.future;
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');

        unawaited(h.controller.submitCode());
        async.flushMicrotasks();
        final whileSigningIn = [
          h.controller.finished,
          h.controller.busy,
          h.controller.signedIn,
        ];
        unawaited(h.controller.submitCode());
        unawaited(h.controller.submitAccount());
        unawaited(h.controller.requestCode('tok-3'));
        async.flushMicrotasks();
        signIn.complete();
        async.flushMicrotasks();

        expect(
          [
            whileSigningIn,
            h.api.callsTo('create').length,
            h.api.callsTo('requestCode').length,
            h.controller.signedIn,
          ],
          [
            [true, true, false],
            1,
            1,
            true,
          ],
        );
      });
    });

    test('B6+ a second requestCode while the first is pending sends one '
        'request', () {
      fakeAsync((async) {
        final h = _Harness();
        final reply = Completer<SignupTicket>();
        h.api.onRequestCode = () => reply.future;
        _toEmailCard(h, async);
        h.controller.setEmail('alice@example.test');

        unawaited(h.controller.requestCode('tok-1'));
        async.flushMicrotasks();
        unawaited(h.controller.requestCode('tok-2'));
        async.flushMicrotasks();
        reply.complete(_ticket1);
        async.flushMicrotasks();

        expect(h.api.callsTo('requestCode'), [
          {'email': 'alice@example.test', 'turnstileToken': 'tok-1'},
        ]);
      });
    });
  });

  group('review fixes', () {
    test('F5 the email is sent trimmed and the code is sent trimmed', () {
      fakeAsync((async) {
        final h = _Harness();
        _toEmailCard(h, async);
        h.controller.setEmail('  alice@example.test ');
        unawaited(h.controller.requestCode('tok-1'));
        async.flushMicrotasks();
        h.controller.setEmailCode(' 123456 ');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();

        expect(
          [
            h.api.callsTo('requestCode'),
            h.controller.codeSentTo,
            h.api.callsTo('create'),
          ],
          [
            [
              {'email': 'alice@example.test', 'turnstileToken': 'tok-1'},
            ],
            'alice@example.test',
            [
              {
                'handle': 'alice.coves.social',
                'email': 'alice@example.test',
                'password': _password,
                'acceptedTermsVersion': '2026-11-14',
                'signupTicket': 'ticket-1',
                'emailCode': '123456',
              },
            ],
          ],
        );
      });
    });

    test('F6 sign-in and retrySignIn use the handle the server returned', () {
      fakeAsync((async) {
        final h = _Harness();
        h.api.onCreate = () async => const CreatedAccount(
          did: 'did:plc:alice',
          handle: 'Alice.coves.social',
        );
        var attempts = 0;
        h.onSignIn = (_) async {
          attempts++;
          if (attempts == 1) {
            throw StateError('Sign-in cancelled');
          }
        };
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();

        unawaited(h.controller.retrySignIn());
        async.flushMicrotasks();

        expect(
          [h.signIns, h.controller.signedIn],
          [
            ['Alice.coves.social', 'Alice.coves.social'],
            true,
          ],
        );
      });
    });

    test('F7 changeEmail does nothing while a resend or a create is in '
        'flight', () {
      final observed = <Object?>[];
      for (final pending in ['resend', 'create']) {
        fakeAsync((async) {
          final h = _Harness();
          _toCodeCard(h, async);
          final resend = Completer<SignupTicket>();
          final create = Completer<CreatedAccount>();
          h.api
            ..onRequestCode = (() => resend.future)
            ..onCreate = (() => create.future);
          if (pending == 'resend') {
            unawaited(h.controller.requestCode('tok-2'));
          } else {
            h.controller.setEmailCode('123456');
            unawaited(h.controller.submitCode());
          }
          async.flushMicrotasks();

          h.controller.changeEmail();
          observed.add((
            pending,
            h.controller.card,
            h.controller.codeSentTo,
            h.controller.busy,
          ));
          resend.complete(
            const SignupTicket(
              value: 'ticket-2',
              verification: SignupVerification.codeSent,
            ),
          );
          create.complete(_created);
          async.flushMicrotasks();
        });
      }

      expect(observed, [
        ('resend', SignupCard.code, 'alice@example.test', true),
        ('create', SignupCard.code, 'alice@example.test', true),
      ]);
    });

    test('F8 HandleNotAvailable on a resubmit does not mark a username '
        'edited while the request was in flight as taken', () {
      fakeAsync((async) {
        final h = _Harness();
        final replies = <Completer<CreatedAccount>>[];
        h.api.onCreate = () {
          final reply = Completer<CreatedAccount>();
          replies.add(reply);
          return reply.future;
        };
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();
        replies.last.completeError(
          ApiException(
            'Handle not available',
            statusCode: 400,
            errorCode: 'HandleNotAvailable',
          ),
        );
        async.flushMicrotasks();
        h.controller.setUsername('Alice2');
        async
          ..elapse(_debounce)
          ..flushMicrotasks();
        unawaited(h.controller.submitAccount());
        async.flushMicrotasks();

        h.controller.setUsername('Alice3');
        replies.last.completeError(
          ApiException(
            'Handle not available',
            statusCode: 400,
            errorCode: 'HandleNotAvailable',
          ),
        );
        async.flushMicrotasks();
        final afterReply = h.controller.availability;
        async
          ..elapse(_debounce)
          ..flushMicrotasks();

        expect(
          [afterReply, h.controller.availability, h.api.callsTo('check').last],
          [
            AvailabilityState.checking,
            AvailabilityState.available,
            {'handle': 'alice3.coves.social'},
          ],
        );
      });
    });

    test('F8 HandleNotAvailable on a resubmit is not overwritten by an '
        'availability check still in flight for the same username', () {
      fakeAsync((async) {
        final h = _Harness();
        final replies = <Completer<CreatedAccount>>[];
        h.api.onCreate = () {
          final reply = Completer<CreatedAccount>();
          replies.add(reply);
          return reply.future;
        };
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();
        replies.last.completeError(
          ApiException(
            'Handle not available',
            statusCode: 400,
            errorCode: 'HandleNotAvailable',
          ),
        );
        async.flushMicrotasks();
        final check = Completer<HandleAvailabilityResult>();
        h.api.onCheck = (_) => check.future;

        // Continue straight after the edit: the check is still pending.
        h.controller.setUsername('Alice2');
        unawaited(h.controller.submitAccount());
        async
          ..flushMicrotasks()
          ..elapse(_debounce)
          ..flushMicrotasks();
        replies.last.completeError(
          ApiException(
            'Handle not available',
            statusCode: 400,
            errorCode: 'HandleNotAvailable',
          ),
        );
        async.flushMicrotasks();
        check.complete(const HandleAvailabilityResult(available: true));
        async.flushMicrotasks();

        expect(
          [
            h.api.callsTo('create').last['handle'],
            h.controller.availability,
            h.controller.error?.code,
          ],
          [
            'alice2.coves.social',
            AvailabilityState.taken,
            SignupErrorCode.handleTaken,
          ],
        );
      });
    });
  });

  group('B6b dispose', () {
    test('B6b a skipped reply after dispose creates nothing and signs in '
        'nobody', () {
      fakeAsync((async) {
        final h = _Harness();
        final reply = Completer<SignupTicket>();
        h.api.onRequestCode = () => reply.future;
        _toEmailCard(h, async);
        h.controller.setEmail('alice@example.test');
        unawaited(h.controller.requestCode('tok-1'));
        async.flushMicrotasks();

        h.dispose();
        reply.complete(
          const SignupTicket(
            value: 'ticket-skip',
            verification: SignupVerification.skipped,
          ),
        );
        async.flushMicrotasks();

        expect([h.api.callsTo('create'), h.signIns], [<Object?>[], <String>[]]);
      });
    });

    test('B6b a created account reply after dispose signs in nobody', () {
      fakeAsync((async) {
        final h = _Harness();
        final reply = Completer<CreatedAccount>();
        h.api.onCreate = () => reply.future;
        _toCodeCard(h, async);
        h.controller.setEmailCode('123456');
        unawaited(h.controller.submitCode());
        async.flushMicrotasks();

        h.dispose();
        reply.complete(_created);
        async.flushMicrotasks();

        expect(h.signIns, <String>[]);
      });
    });
  });

  group('frontend design alignment', () {
    test('client-side handle checks reject disallowed characters and >24 '
        'chars without calling the API', () {
      fakeAsync((async) {
        final h = _Harness();
        h.controller.setPassword('correct-horse-9');

        h.controller.setUsername('alice_smith!');
        async.elapse(const Duration(milliseconds: 500));
        expect(h.controller.availability, AvailabilityState.invalidCharacters);
        expect(h.controller.disallowedCharacters, '“_”, “!”');
        expect(h.controller.canContinueAccount, isFalse);
        expect(h.api.callsTo('check'), isEmpty);

        h.controller.setUsername('alice smith');
        async.elapse(const Duration(milliseconds: 500));
        expect(h.controller.availability, AvailabilityState.invalidCharacters);
        expect(h.controller.disallowedCharacters, 'spaces');
        expect(h.controller.canContinueAccount, isFalse);
        expect(h.api.callsTo('check'), isEmpty);

        h.controller.setUsername('a' * 25);
        async.elapse(const Duration(milliseconds: 500));
        expect(h.controller.availability, AvailabilityState.tooLong);
        expect(h.controller.canContinueAccount, isFalse);
        expect(h.api.callsTo('check'), isEmpty);

        // 24 characters is the backend and PDS limit, so it is checked.
        h.controller.setUsername('a' * 24);
        expect(h.controller.availability, AvailabilityState.checking);
        async.elapse(const Duration(milliseconds: 500));
        expect(h.api.callsTo('check'), hasLength(1));
        expect(h.api.callsTo('check').single['handle'], startsWith('a' * 24));
      });
    });

    test('reserved handle message maps to AvailabilityState.reserved', () {
      fakeAsync((async) {
        final h = _Harness();
        h.api.onCheck = (_) async => const HandleAvailabilityResult(
          available: false,
          reason: 'invalid',
          message: 'That handle is reserved',
        );
        h.controller
          ..setPassword('correct-horse-9')
          ..setUsername('admin');
        async.elapse(const Duration(milliseconds: 450));

        expect(h.controller.availability, AvailabilityState.reserved);
        expect(h.controller.canContinueAccount, isFalse);
      });
    });

    test('looksLikeEmail validates public internet email addresses', () {
      expect(looksLikeEmail('alice@example.com'), isTrue);
      expect(looksLikeEmail('  alice+tag@sub.example.co.uk '), isTrue);
      expect(looksLikeEmail('alice'), isFalse);
      expect(looksLikeEmail('alice@localhost'), isFalse);
      expect(looksLikeEmail('alice@'), isFalse);
      expect(looksLikeEmail('@example.com'), isFalse);
    });

    test('codeSentAt and resendWaitSeconds track the 60s cooldown', () {
      fakeAsync((async) {
        final now = DateTime(2026, 12, 5, 12);
        final api = _FakeSignupApi();
        final controller = SignupController(
          api: api,
          signIn: (_) async {},
          handleSuffix: '.coves.social',
          now: () => now,
        );
        addTearDown(controller.dispose);

        controller
          ..setUsername('alice')
          ..setPassword('correct-horse-9');
        async.elapse(const Duration(milliseconds: 450));
        unawaited(controller.submitAccount());
        async.flushMicrotasks();
        controller.setEmail('alice@example.test');
        unawaited(controller.requestCode('tok-1'));
        async.flushMicrotasks();

        expect(controller.codeSentAt, now);
        expect(controller.resendWaitSeconds(now), 60);
        expect(
          controller.resendWaitSeconds(now.add(const Duration(seconds: 25))),
          35,
        );
        expect(
          controller.resendWaitSeconds(now.add(const Duration(seconds: 60))),
          0,
        );
      });
    });

    test('resend failure on card 3 sets error.resend = true, while card 2 '
        'error clears on backToAccount', () {
      fakeAsync((async) {
        final h = _Harness();
        _toEmailCard(h, async);
        h.controller.setEmail('alice@example.test');
        h.api.onRequestCode = () => Future.error(
          ApiException(
            'bad captcha',
            statusCode: 403,
            errorCode: 'InvalidCaptcha',
          ),
        );

        unawaited(h.controller.requestCode('tok-bad'));
        async.flushMicrotasks();
        expect(h.controller.error?.card, SignupCard.email);
        expect(h.controller.error?.resend, isFalse);

        expect(h.controller.backToAccount(), isTrue);
        expect(h.controller.error, isNull);

        unawaited(h.controller.submitAccount());
        async.flushMicrotasks();
        h.api.onRequestCode = () async => _ticket1;
        unawaited(h.controller.requestCode('tok-1'));
        async.flushMicrotasks();

        h.api.onRequestCode = () => Future.error(
          ApiException(
            'bad captcha',
            statusCode: 403,
            errorCode: 'InvalidCaptcha',
          ),
        );
        unawaited(h.controller.requestCode('tok-bad-2'));
        async.flushMicrotasks();
        expect(h.controller.error?.card, SignupCard.code);
        expect(h.controller.error?.resend, isTrue);
      });
    });
  });

  test('R1 a resend answered skipped whose create fails leaves card 3 for '
      'card 2, where Continue can make a fresh request', () {
    fakeAsync((async) {
      final h = _Harness();
      _toCodeCard(h, async);
      expect(h.controller.card, SignupCard.code);

      h.api.onRequestCode = () async => const SignupTicket(
        value: 'ticket-skipped',
        verification: SignupVerification.skipped,
      );
      h.api.onCreate = () async =>
          throw ApiException('Too Many Requests', statusCode: 429);
      unawaited(h.controller.requestCode('tok-2'));
      async.flushMicrotasks();

      expect(h.controller.card, SignupCard.email);
      expect(h.controller.error?.code, SignupErrorCode.rateLimited);
    });
  });
}
