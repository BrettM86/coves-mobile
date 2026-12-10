import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/community_roster.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/test_mocks.dart';

const _community = 'did:plc:community-a';

CommunityRoleView _role(String subject, CommunityRole role) =>
    CommunityRoleView(
      subject: subject,
      role: role,
      createdAt: DateTime.utc(2026, 10, 1, 12),
    );

void main() {
  late MockCovesApiService api;

  setUp(() {
    api = MockCovesApiService();
  });

  void serveRoster({CommunityRoleView? owner, List<CommunityRoleView>? mods}) {
    when(api.getModerators(community: _community)).thenAnswer(
      (_) async => CommunityRoster(owner: owner, moderators: mods ?? const []),
    );
  }

  void serveProfile(String did, {String? handle, String? displayName}) {
    when(api.getProfile(actor: did)).thenAnswer(
      (_) async =>
          UserProfile(did: did, handle: handle, displayName: displayName),
    );
  }

  test('B3 rows are the owner then moderators in served order; a failed '
      'profile lookup keeps the DID', () async {
    serveRoster(
      owner: _role('did:plc:owner', CommunityRole.owner),
      mods: [
        _role('did:plc:mod-one', CommunityRole.moderator),
        _role('did:plc:mod-two', CommunityRole.moderator),
      ],
    );
    serveProfile('did:plc:owner', handle: 'alice.test', displayName: 'Alice');
    when(api.getProfile(actor: 'did:plc:mod-one'))
        .thenThrow(ApiException('Down', statusCode: 503));
    serveProfile('did:plc:mod-two', handle: 'carol.test', displayName: 'Carol');

    final rows = await loadCommunityModerators(api, _community);

    expect(rows, isNotNull);
    expect(
      [
        for (final row in rows!)
          (row.did, row.role, row.handle, row.displayName, row.label),
      ],
      [
        ('did:plc:owner', CommunityRole.owner, 'alice.test', 'Alice', 'Alice'),
        (
          'did:plc:mod-one',
          CommunityRole.moderator,
          null,
          null,
          'did:plc:mod-one',
        ),
        (
          'did:plc:mod-two',
          CommunityRole.moderator,
          'carol.test',
          'Carol',
          'Carol',
        ),
      ],
    );
  });

  for (final row in [
    (
      name: 'an empty displayName is dropped',
      handle: 'bob.test',
      displayName: '',
      label: 'bob.test',
      profileActor: 'bob.test',
    ),
    (
      name: "a 'handle.invalid' handle is dropped",
      handle: 'handle.invalid',
      displayName: null,
      label: 'did:plc:mod-one',
      profileActor: 'did:plc:mod-one',
    ),
  ]) {
    test('B3 ${row.name}', () async {
      serveRoster(mods: [_role('did:plc:mod-one', CommunityRole.moderator)]);
      serveProfile(
        'did:plc:mod-one',
        handle: row.handle,
        displayName: row.displayName,
      );

      final rows = await loadCommunityModerators(api, _community);

      expect(rows, isNotNull);
      expect(rows!.single.label, row.label);
      expect(rows.single.profileActor, row.profileActor);
    });
  }

  test('B3 a failed roster read returns null without throwing', () async {
    when(api.getModerators(community: _community))
        .thenThrow(ApiException('Down', statusCode: 503));

    final rows = await loadCommunityModerators(api, _community);

    expect(rows, isNull);
  });
}
