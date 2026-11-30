import 'dart:async';

import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

void main() {
  late MockCovesApiService api;
  late FakeAuthProvider auth;

  setUp(() {
    api = MockCovesApiService();
    auth = FakeAuthProvider();
  });

  tearDown(() => auth.dispose());

  ViewerAuthorityProvider createProvider() {
    final provider = ViewerAuthorityProvider(
      apiService: api,
      authProvider: auth,
    );
    addTearDown(provider.dispose);
    return provider;
  }

  group('canCreateCommunity', () {
    for (final (name, authority, expected) in [
      (
        'falls back to admin when the flag is missing (admin)',
        const ViewerAuthority(instanceAdmin: true),
        true,
      ),
      (
        'falls back to admin when the flag is missing (not admin)',
        const ViewerAuthority(instanceAdmin: false),
        false,
      ),
      (
        'follows a true flag for a non-admin',
        const ViewerAuthority(instanceAdmin: false, canCreateCommunity: true),
        true,
      ),
      (
        'follows a false flag for an admin',
        const ViewerAuthority(instanceAdmin: true, canCreateCommunity: false),
        false,
      ),
    ]) {
      test(name, () async {
        when(api.getViewerAuthority()).thenAnswer((_) async => authority);
        auth.setSignedInDid('did:plc:alice');
        final provider = createProvider();
        await pumpEventQueue();
        expect(provider.canCreateCommunity, expected);
      });
    }

    test('is false while signed out', () {
      final provider = createProvider();
      expect(provider.canCreateCommunity, isFalse);
    });

    test('is false while loading, even for a future yes', () async {
      final answer = Completer<ViewerAuthority>();
      when(api.getViewerAuthority()).thenAnswer((_) => answer.future);
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      expect(provider.canCreateCommunity, isFalse);
      answer.complete(
        const ViewerAuthority(instanceAdmin: false, canCreateCommunity: true),
      );
      await pumpEventQueue();
      expect(provider.canCreateCommunity, isTrue);
    });

    test('is false when authority is unavailable', () async {
      when(api.getViewerAuthority())
          .thenThrow(ApiException('Unavailable', statusCode: 503));
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      expect(provider.status, ViewerAuthorityStatus.unavailable);
      expect(provider.canCreateCommunity, isFalse);
    });

    test('is false once revoked', () async {
      when(api.getViewerAuthority()).thenAnswer(
        (_) async => const ViewerAuthority(
          instanceAdmin: true,
          canCreateCommunity: true,
        ),
      );
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      provider.markRevoked();
      expect(provider.canCreateCommunity, isFalse);
    });

    test('a flag-only change on refresh notifies listeners', () async {
      var calls = 0;
      when(api.getViewerAuthority()).thenAnswer(
        (_) async => ViewerAuthority(
          instanceAdmin: false,
          canCreateCommunity: ++calls > 1,
        ),
      );
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      expect(provider.canCreateCommunity, isFalse);

      var notified = 0;
      provider.addListener(() => notified++);
      await provider.refresh();
      expect(provider.status, ViewerAuthorityStatus.notAdmin);
      expect(provider.canCreateCommunity, isTrue);
      expect(notified, greaterThan(0));
    });

    test('an account change forgets the previous flag', () async {
      final second = Completer<ViewerAuthority>();
      var calls = 0;
      when(api.getViewerAuthority()).thenAnswer(
        (_) => calls++ == 0
            ? Future.value(
                const ViewerAuthority(
                  instanceAdmin: false,
                  canCreateCommunity: true,
                ),
              )
            : second.future,
      );
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      expect(provider.canCreateCommunity, isTrue);

      auth.setSignedInDid('did:plc:bob');
      second.complete(const ViewerAuthority(instanceAdmin: false));
      await pumpEventQueue();
      expect(provider.canCreateCommunity, isFalse);
    });
  });

  group('markCommunityCreationRestricted', () {
    test('hides creation for the session and notifies once', () async {
      when(api.getViewerAuthority()).thenAnswer(
        (_) async => const ViewerAuthority(
          instanceAdmin: false,
          canCreateCommunity: true,
        ),
      );
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      var notified = 0;
      provider
        ..addListener(() => notified++)
        ..markCommunityCreationRestricted()
        ..markCommunityCreationRestricted();

      expect(provider.canCreateCommunity, isFalse);
      expect(notified, 1);
    });

    test('does nothing while signed out', () {
      final provider = createProvider();
      var notified = 0;
      provider
        ..addListener(() => notified++)
        ..markCommunityCreationRestricted();
      expect(notified, 0);
    });
  });
}
