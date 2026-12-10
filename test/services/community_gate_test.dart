import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/services/community_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

typedef _Arranged = ({Object? stamp, ViewerAuthorityProvider authority});

typedef _Row = ({
  String name,
  Future<_Arranged> Function() arrange,
  bool allowed,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// A settled provider for [did].
  Future<(FakeAuthProvider, ViewerAuthorityProvider)> authorityFor(
    String? did,
  ) async {
    final auth = FakeAuthProvider(signedInDid: did);
    final api = MockCovesApiService();
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    final authority = ViewerAuthorityProvider(
      apiService: api,
      authProvider: auth,
    );
    addTearDown(() {
      authority.dispose();
      auth.dispose();
    });
    await pumpEventQueue();
    return (auth, authority);
  }

  test('B4 community viewer state needs a stamp from the current '
      'signed-in session', () async {
    final rows = <_Row>[
      (
        name: 'stamp from the current session under A',
        arrange: () async {
          final (_, authority) = await authorityFor('did:plc:viewer-a');
          expect(authority.sessionKey, isNotNull);
          return (stamp: authority.sessionKey, authority: authority);
        },
        allowed: true,
      ),
      (
        name: 'stamp from A after a switch to B',
        arrange: () async {
          final (auth, authority) = await authorityFor('did:plc:viewer-a');
          final stamp = authority.sessionKey;
          auth.setSignedInDid('did:plc:viewer-b');
          await pumpEventQueue();
          expect(authority.sessionKey, isNotNull);
          return (stamp: stamp, authority: authority);
        },
        allowed: false,
      ),
      (
        name: 'signed out',
        arrange: () async {
          final (_, authority) = await authorityFor(null);
          expect(authority.sessionKey, isNull);
          return (stamp: authority.sessionKey, authority: authority);
        },
        allowed: false,
      ),
      (
        name: 'signed in, no stamp',
        arrange: () async {
          final (_, authority) = await authorityFor('did:plc:viewer-a');
          expect(authority.sessionKey, isNotNull);
          return (stamp: null, authority: authority);
        },
        allowed: false,
      ),
    ];

    for (final row in rows) {
      final arranged = await row.arrange();
      expect(
        communityViewerStateAllowed(
          loadedUnderSessionKey: arranged.stamp,
          authority: arranged.authority,
        ),
        row.allowed,
        reason: row.name,
      );
    }
  });
}
