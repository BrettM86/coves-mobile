import 'package:coves_flutter/models/actor_role.dart';
import 'package:coves_flutter/services/acting_authority.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/test_mocks.dart';

void main() {
  late MockCovesApiService api;

  setUp(() {
    api = MockCovesApiService();
  });

  void answerRolesInCommunityA() => when(api.getActorRoles('did:plc:viewer'))
      .thenAnswer(
        (_) async => [
          ActorRoleView(
            community: 'did:plc:community-a',
            role: 'moderator',
            createdAt: DateTime.utc(2026, 11, 2),
          ),
        ],
      );

  final rows =
      <
        ({
          String name,
          void Function() arrange,
          String? viewerDid,
          String? communityDid,
          ActingAuthority expected,
        })
      >[
        (
          name: 'a role in the post community defaults to Community',
          arrange: answerRolesInCommunityA,
          viewerDid: 'did:plc:viewer',
          communityDid: 'did:plc:community-a',
          expected: ActingAuthority.community,
        ),
        (
          name: 'no role in the post community defaults to Coves admin',
          arrange: answerRolesInCommunityA,
          viewerDid: 'did:plc:viewer',
          communityDid: 'did:plc:community-b',
          expected: ActingAuthority.admin,
        ),
        (
          name: 'a failed role lookup defaults to Coves admin',
          arrange: () =>
              when(api.getActorRoles('did:plc:viewer'))
                  .thenThrow(ApiException('Down', statusCode: 503)),
          viewerDid: 'did:plc:viewer',
          communityDid: 'did:plc:community-a',
          expected: ActingAuthority.admin,
        ),
        (
          name: 'a post without a community defaults to Coves admin',
          arrange: answerRolesInCommunityA,
          viewerDid: 'did:plc:viewer',
          communityDid: null,
          expected: ActingAuthority.admin,
        ),
        (
          name: 'no signed-in viewer defaults to Coves admin',
          arrange: answerRolesInCommunityA,
          viewerDid: null,
          communityDid: 'did:plc:community-a',
          expected: ActingAuthority.admin,
        ),
      ];

  for (final row in rows) {
    test('B3 ${row.name}', () async {
      row.arrange();

      final authority = await defaultActingAuthority(
        api,
        viewerDid: row.viewerDid,
        communityDid: row.communityDid,
      );

      expect(authority, row.expected);
    });
  }
}
