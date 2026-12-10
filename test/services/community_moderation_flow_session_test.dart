import 'dart:async';

import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/community_moderation_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

const _postUri = 'at://did:plc:author/social.coves.community.post/p1';

const _state = CommunityModerationState(
  community: 'did:plc:community',
  subject: _postUri,
  kind: CommunityModerationKind.post,
  version: 3,
  postStatus: CommunityPostStatus.accepted,
);

const _removed = CommunityMutationResult(
  uri: 'at://did:plc:community/social.coves.community.removal/r1',
  version: 4,
  actionId: 'action-1',
  alreadyApplied: false,
);

ApiException _unavailable() =>
    ApiException('Down', statusCode: 503, errorCode: 'ModerationUnavailable');

/// Which request a row holds in flight while the session changes.
enum _Held { preflight, removal }

typedef _Row = ({
  String name,
  _Held held,
  void Function(
    Completer<CommunityModerationState> state,
    Completer<CommunityMutationResult> removal,
  )
  release,
  int removals,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAuthProvider auth;
  late MockCovesApiService api;
  late ViewerAuthorityProvider authority;
  late CommunityModerationFlow flow;
  late int stateFetches;
  late int removals;
  late Future<CommunityModerationState> Function() stateAnswer;
  late Future<CommunityMutationResult> Function() removalAnswer;

  setUp(() async {
    auth = FakeAuthProvider(signedInDid: 'did:plc:moderator-a');
    api = MockCovesApiService();
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    stateFetches = 0;
    removals = 0;
    stateAnswer = () async => _state;
    removalAnswer = () async => _removed;
    when(api.getCommunityState(any)).thenAnswer((_) {
      stateFetches++;
      return stateAnswer();
    });
    when(
      api.removePost(
        subjectUri: anyNamed('subjectUri'),
        code: anyNamed('code'),
        reason: anyNamed('reason'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) {
      removals++;
      return removalAnswer();
    });
    authority = ViewerAuthorityProvider(apiService: api, authProvider: auth);
    addTearDown(() {
      authority.dispose();
      auth.dispose();
    });
    await pumpEventQueue();
    var nextKey = 0;
    flow = CommunityModerationFlow(
      api,
      authority: authority,
      idempotencyKeyGenerator: () => 'key-${++nextKey}',
    );
  });

  final rows = <_Row>[
    (
      name: 'a preflight read in flight answers a version',
      held: _Held.preflight,
      release: (state, _) => state.complete(_state),
      removals: 0,
    ),
    (
      name: 'a removal in flight answers success',
      held: _Held.removal,
      release: (_, removal) => removal.complete(_removed),
      removals: 1,
    ),
    (
      name: 'a removal in flight answers 503 ModerationUnavailable',
      held: _Held.removal,
      release: (_, removal) => removal.completeError(_unavailable()),
      removals: 1,
    ),
  ];

  for (final row in rows) {
    test('B8 an account switch during the request is a stale session '
        '(${row.name})', () async {
      final heldState = Completer<CommunityModerationState>();
      final heldRemoval = Completer<CommunityMutationResult>();
      // A held error is still delivered to the flow; this only keeps it
      // from being reported as unhandled when nothing awaits it.
      heldRemoval.future.ignore();
      switch (row.held) {
        case _Held.preflight:
          stateAnswer = () => heldState.future;
        case _Held.removal:
          removalAnswer = () => heldRemoval.future;
      }

      final pending = flow.submitPostRemoval(
        postUri: _postUri,
        code: CommunityRemovalCode.spam,
      );
      await pumpEventQueue();
      final inFlight = (stateFetches: stateFetches, removals: removals);

      auth.setSignedInDid('did:plc:moderator-b');
      row.release(heldState, heldRemoval);
      final result = await pending;

      expect(result, isA<CommunityFlowStaleSession>());
      expect(flow.retainedSubmission, isNull);
      expect(inFlight, (
        stateFetches: 1,
        removals: row.held == _Held.preflight ? 0 : 1,
      ));
      await flow.retry();
      expect(stateFetches, 1);
      expect(removals, row.removals);
    });
  }
}
