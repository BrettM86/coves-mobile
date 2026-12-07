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
    test('is false while signed out', () {
      final provider = createProvider();
      expect(provider.canCreateCommunity, isFalse);
    });

    for (final admin in [true, false]) {
      test('is true for a signed-in viewer (admin: $admin)', () async {
        when(api.getViewerAuthority())
            .thenAnswer((_) async => ViewerAuthority(instanceAdmin: admin));
        auth.setSignedInDid('did:plc:alice');
        final provider = createProvider();
        await pumpEventQueue();
        expect(provider.canCreateCommunity, isTrue);
      });
    }

    test('does not wait for the authority answer', () {
      when(api.getViewerAuthority())
          .thenAnswer((_) => Completer<ViewerAuthority>().future);
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      expect(provider.status, ViewerAuthorityStatus.loading);
      expect(provider.canCreateCommunity, isTrue);
    });

    test('stays true when authority is unavailable', () async {
      when(api.getViewerAuthority())
          .thenThrow(ApiException('Unavailable', statusCode: 503));
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      expect(provider.status, ViewerAuthorityStatus.unavailable);
      expect(provider.canCreateCommunity, isTrue);
    });

    test('stays true when instance-admin rights are revoked', () async {
      when(api.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: true));
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      provider.markRevoked();
      expect(provider.isInstanceAdmin, isFalse);
      expect(provider.canCreateCommunity, isTrue);
    });

    test('turns false on sign-out', () async {
      when(api.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      auth.setSignedInDid(null);
      expect(provider.canCreateCommunity, isFalse);
    });
  });

  group('markCommunityCreationRestricted', () {
    setUp(() {
      when(api.getViewerAuthority())
          .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    });

    test('hides creation for the session and notifies once', () async {
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      var notified = 0;
      provider
        ..addListener(() => notified++)
        ..markCommunityCreationRestricted(sessionKey: provider.sessionKey)
        ..markCommunityCreationRestricted(sessionKey: provider.sessionKey);

      expect(provider.canCreateCommunity, isFalse);
      expect(notified, 1);
    });

    test('survives an authority refresh', () async {
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      provider.markCommunityCreationRestricted(sessionKey: provider.sessionKey);
      await provider.refresh();
      expect(provider.canCreateCommunity, isFalse);
    });

    test('is forgotten when the account changes', () async {
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      provider.markCommunityCreationRestricted(sessionKey: provider.sessionKey);

      auth.setSignedInDid('did:plc:bob');
      await pumpEventQueue();
      expect(provider.canCreateCommunity, isTrue);
    });

    test('does nothing while signed out', () {
      final provider = createProvider();
      var notified = 0;
      provider
        ..addListener(() => notified++)
        ..markCommunityCreationRestricted(sessionKey: provider.sessionKey);
      expect(notified, 0);
    });

    test('ignores a refusal sent before the account changed', () async {
      auth.setSignedInDid('did:plc:alice');
      final provider = createProvider();
      await pumpEventQueue();
      final aliceSession = provider.sessionKey;

      auth.setSignedInDid('did:plc:bob');
      await pumpEventQueue();
      provider.markCommunityCreationRestricted(sessionKey: aliceSession);
      expect(provider.canCreateCommunity, isTrue);
    });
  });
}
