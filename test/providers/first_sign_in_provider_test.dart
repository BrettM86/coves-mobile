import 'dart:async';

import 'package:coves_flutter/providers/first_sign_in_provider.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

const _aliceDid = 'did:plc:alice';
const _bobDid = 'did:plc:bob';

/// The pending flow as (did, includeEmailStep), or null.
(String, bool)? _flowOf(FirstSignInProvider provider) {
  final flow = provider.pendingFlow;
  return flow == null ? null : (flow.did, flow.includeEmailStep);
}

void main() {
  late FakeAuthProvider auth;
  late MockCovesApiService apiService;
  late Object? sessionKey;
  FirstSignInProvider? provider;

  setUp(() {
    auth = FakeAuthProvider(signedInDid: _aliceDid);
    apiService = MockCovesApiService();
    sessionKey = 'alice-session-1';
    provider = null;
    when(apiService.dismissFirstSignIn()).thenAnswer((_) async {});
    when(apiService.getVerifiedMethods()).thenAnswer((_) async => null);
  });

  tearDown(() {
    provider?.dispose();
    auth.dispose();
  });

  FirstSignInProvider createProvider() => provider = FirstSignInProvider(
    apiService: apiService,
    authProvider: auth,
    sessionKeyOf: () => sessionKey,
  );

  group('first sign-in check', () {
    test('the check yields a pending flow only when show is true, with the '
        'email step only for an unverified Coves-hosted account', () async {
      final rows =
          <
            ({
              String label,
              Future<bool> Function() show,
              Future<List<String>?> Function() verifiedMethods,
            })
          >[
            (
              label: 'show, unverified',
              show: () async => true,
              verifiedMethods: () async => <String>[],
            ),
            (
              label: 'show, verified',
              show: () async => true,
              verifiedMethods: () async => ['email'],
            ),
            (
              label: 'show, not Coves-hosted',
              show: () async => true,
              verifiedMethods: () async => null,
            ),
            (
              label: 'do not show',
              show: () async => false,
              verifiedMethods: () async => <String>[],
            ),
            (
              label: '404 AccountNotFound',
              show: () async => throw NotFoundException(
                'account not found',
                errorCode: 'AccountNotFound',
              ),
              verifiedMethods: () async => <String>[],
            ),
            (
              label: 'server failure',
              show: () async =>
                  throw ServerException('server error', statusCode: 500),
              verifiedMethods: () async => <String>[],
            ),
            (
              label: 'show, verifiedMethods lookup fails',
              show: () async => true,
              verifiedMethods: () async =>
                  throw ServerException('server error', statusCode: 500),
            ),
          ];

      final observed = <(String, (String, bool)?, bool)>[];
      for (final row in rows) {
        final rowAuth = FakeAuthProvider(signedInDid: _aliceDid);
        final rowApi = MockCovesApiService();
        when(rowApi.getFirstSignIn()).thenAnswer((_) => row.show());
        when(rowApi.getVerifiedMethods())
            .thenAnswer((_) => row.verifiedMethods());
        final rowProvider = FirstSignInProvider(
          apiService: rowApi,
          authProvider: rowAuth,
          sessionKeyOf: () => 'alice-session-1',
        );
        addTearDown(() {
          rowProvider.dispose();
          rowAuth.dispose();
        });
        await pumpEventQueue();

        observed.add((row.label, _flowOf(rowProvider), rowProvider.settled));
      }

      expect(observed, [
        ('show, unverified', (_aliceDid, true), false),
        ('show, verified', (_aliceDid, false), false),
        ('show, not Coves-hosted', (_aliceDid, false), false),
        ('do not show', null, true),
        ('404 AccountNotFound', null, true),
        ('server failure', null, true),
        ('show, verifiedMethods lookup fails', (_aliceDid, false), false),
      ]);
    });

    test('markShown clears the pending flow without settling', () async {
      when(apiService.getFirstSignIn()).thenAnswer((_) async => true);

      final firstSignIn = createProvider();
      await pumpEventQueue();
      final before = (_flowOf(firstSignIn), firstSignIn.settled);
      firstSignIn.markShown();

      expect(
        [before, (_flowOf(firstSignIn), firstSignIn.settled)],
        [((_aliceDid, false), false), (null, false)],
      );
    });

    test('finishFlow records dismissFirstSignIn and settles, also when the '
        'dismiss fails', () async {
      final rows = <(String, Future<void> Function())>[
        ('dismiss succeeds', () async {}),
        (
          'dismiss fails',
          () async => throw ServerException('server error', statusCode: 500),
        ),
      ];

      for (final (label, dismiss) in rows) {
        final rowAuth = FakeAuthProvider(signedInDid: _aliceDid);
        final rowApi = MockCovesApiService();
        when(rowApi.getFirstSignIn()).thenAnswer((_) async => true);
        when(rowApi.getVerifiedMethods()).thenAnswer((_) async => null);
        when(rowApi.dismissFirstSignIn()).thenAnswer((_) => dismiss());
        final rowProvider = FirstSignInProvider(
          apiService: rowApi,
          authProvider: rowAuth,
          sessionKeyOf: () => 'alice-session-1',
        );
        addTearDown(() {
          rowProvider.dispose();
          rowAuth.dispose();
        });
        await pumpEventQueue();
        rowProvider.markShown();

        final outcome = await rowProvider
            .finishFlow(
              const FirstSignInFlowRequest(
                did: _aliceDid,
                includeEmailStep: false,
              ),
            )
            .then<Object?>((_) => 'completed', onError: (Object e) => e);

        expect(
          (outcome, rowProvider.settled),
          ('completed', true),
          reason: label,
        );
        verify(rowApi.dismissFirstSignIn()).called(1);
      }
    });

    test('a check that completes after an account switch is discarded and '
        'the new account is checked', () async {
      final aliceCheck = Completer<bool>();
      final bobCheck = Completer<bool>();
      final answers = [aliceCheck.future, bobCheck.future];
      when(apiService.getFirstSignIn()).thenAnswer((_) => answers.removeAt(0));
      when(apiService.getVerifiedMethods()).thenAnswer((_) async => ['email']);

      final firstSignIn = createProvider();
      await pumpEventQueue();
      sessionKey = 'bob-session-1';
      auth.setSignedInDid(_bobDid);
      await pumpEventQueue();
      bobCheck.complete(true);
      await pumpEventQueue();
      aliceCheck.complete(true);
      await pumpEventQueue();

      expect(
        (_flowOf(firstSignIn), firstSignIn.settled),
        ((_bobDid, false), false),
      );
    });

    test('a 404 is not remembered: the same account signing in again under '
        'a new session key is checked again', () async {
      final answers = <Future<bool> Function()>[
        () async => throw NotFoundException(
          'account not found',
          errorCode: 'AccountNotFound',
        ),
        () async => true,
      ];
      when(apiService.getFirstSignIn())
          .thenAnswer((_) => answers.removeAt(0)());

      final firstSignIn = createProvider();
      await pumpEventQueue();
      sessionKey = null;
      auth.setSignedInDid(null);
      await pumpEventQueue();
      sessionKey = 'alice-session-2';
      auth.setSignedInDid(_aliceDid);
      await pumpEventQueue();

      expect(
        (_flowOf(firstSignIn), firstSignIn.settled),
        ((_aliceDid, false), false),
      );
    });

    test('without a session nothing is checked until a session '
        'exists', () async {
      var checks = 0;
      when(apiService.getFirstSignIn()).thenAnswer((_) async {
        checks++;
        return true;
      });
      sessionKey = null;
      auth.setSignedInDid(null);

      final firstSignIn = createProvider();
      await pumpEventQueue();
      final checksWhileSignedOut = checks;
      sessionKey = 'alice-session-1';
      auth.setSignedInDid(_aliceDid);
      await pumpEventQueue();

      expect(
        (checksWhileSignedOut, _flowOf(firstSignIn)),
        (0, (_aliceDid, false)),
      );
    });
  });

  group('verify-email banner', () {
    test('the banner shows when verifiedMethods is present and lacks email, '
        'whatever show says', () async {
      final rows = <(String, bool, List<String>?)>[
        ('do not show, unverified', false, <String>[]),
        ('show, unverified', true, <String>[]),
        ('do not show, verified', false, ['email']),
        ('do not show, not Coves-hosted', false, null),
        ('show, verified', true, ['email']),
      ];

      final observed = <(String, bool)>[];
      for (final (label, show, methods) in rows) {
        final rowAuth = FakeAuthProvider(signedInDid: _aliceDid);
        final rowApi = MockCovesApiService();
        when(rowApi.getFirstSignIn()).thenAnswer((_) async => show);
        when(rowApi.getVerifiedMethods()).thenAnswer((_) async => methods);
        final rowProvider = FirstSignInProvider(
          apiService: rowApi,
          authProvider: rowAuth,
          sessionKeyOf: () => 'alice-session-1',
        );
        addTearDown(() {
          rowProvider.dispose();
          rowAuth.dispose();
        });
        await pumpEventQueue();

        observed.add((label, rowProvider.showVerifyEmailBanner));
      }

      expect(observed, [
        ('do not show, unverified', true),
        ('show, unverified', true),
        ('do not show, verified', false),
        ('do not show, not Coves-hosted', false),
        ('show, verified', false),
      ]);
    });

    test('a dismissed banner stays hidden when the same account is checked '
        'again', () async {
      when(apiService.getFirstSignIn()).thenAnswer((_) async => false);
      when(apiService.getVerifiedMethods()).thenAnswer((_) async => <String>[]);

      final firstSignIn = createProvider();
      await pumpEventQueue();
      final observed = [firstSignIn.showVerifyEmailBanner];
      firstSignIn.dismissVerifyEmailBanner();
      observed.add(firstSignIn.showVerifyEmailBanner);
      auth.notifyWithoutChange();
      await pumpEventQueue();
      observed.add(firstSignIn.showVerifyEmailBanner);
      sessionKey = 'alice-session-2';
      auth.notifyWithoutChange();
      await pumpEventQueue();
      observed.add(firstSignIn.showVerifyEmailBanner);

      expect(observed, [true, false, false, false]);
    });

    test('dismissing one account\'s banner does not hide another\'s, and '
        'switching back keeps it dismissed', () async {
      when(apiService.getFirstSignIn()).thenAnswer((_) async => false);
      when(apiService.getVerifiedMethods()).thenAnswer((_) async => <String>[]);

      final firstSignIn = createProvider();
      await pumpEventQueue();
      final observed = [firstSignIn.showVerifyEmailBanner];
      firstSignIn.dismissVerifyEmailBanner();
      sessionKey = 'bob-session-1';
      auth.setSignedInDid(_bobDid);
      await pumpEventQueue();
      observed.add(firstSignIn.showVerifyEmailBanner);
      sessionKey = 'alice-session-2';
      auth.setSignedInDid(_aliceDid);
      await pumpEventQueue();
      observed.add(firstSignIn.showVerifyEmailBanner);

      expect(observed, [true, true, false]);
    });

    test('markEmailVerified hides the banner and drops the email step from '
        'an unshown pending flow', () async {
      when(apiService.getFirstSignIn()).thenAnswer((_) async => true);
      when(apiService.getVerifiedMethods()).thenAnswer((_) async => <String>[]);

      final firstSignIn = createProvider();
      await pumpEventQueue();
      final before = (firstSignIn.showVerifyEmailBanner, _flowOf(firstSignIn));
      firstSignIn.markEmailVerified(_aliceDid);

      expect(
        [before, (firstSignIn.showVerifyEmailBanner, _flowOf(firstSignIn))],
        [(true, (_aliceDid, true)), (false, (_aliceDid, false))],
      );
    });

    test('markEmailVerified for an account that is no longer current is '
        'ignored', () async {
      when(apiService.getFirstSignIn()).thenAnswer((_) async => true);
      when(apiService.getVerifiedMethods()).thenAnswer((_) async => <String>[]);

      final firstSignIn = createProvider();
      await pumpEventQueue();
      sessionKey = 'bob-session-1';
      auth.setSignedInDid(_bobDid);
      await pumpEventQueue();
      firstSignIn.markEmailVerified(_aliceDid);

      expect(
        (firstSignIn.showVerifyEmailBanner, _flowOf(firstSignIn)),
        (true, (_bobDid, true)),
      );
    });
  });
}
