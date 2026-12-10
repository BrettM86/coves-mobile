// The public modlog's community entries: bans, unbans and role changes
// read as the web's sentences, naming the account and the community.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/moderation_action.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../../test_helpers/fake_providers.dart';
import '../../test_helpers/modlog_fixtures.dart';
import '../../test_helpers/test_mocks.dart';

const String _service = 'did:web:coves.social';
const String _community = 'did:plc:community1';
const ModerationScope _communityScope = ModerationScope(
  kind: ModerationScopeKind.community,
  communityDid: _community,
);
const ModerationSubjectRef _carol = ModerationSubjectRef(
  uri: 'at://did:plc:carol',
);

void main() {
  testWidgets('Community entries B2 ban, unban and role rows read as the web '
      'sentences, the admin-acting row says so once, and account rows show '
      'no subject box', (tester) async {
    final api = MockCovesApiService();
    ModerationActionView row(
      String id,
      ModerationActionKind kind, {
      ModerationSubjectRef subject = _carol,
      ModerationScope scope = _communityScope,
      String authorityDid = _community,
      CommunityRole? role,
      bool adminActing = false,
    }) => action(
      _service,
      id,
      kind: kind,
      actorDid: 'did:plc:mod',
      subject: subject,
      scope: scope,
      authorityDid: authorityDid,
      role: role,
      adminActing: adminActing,
    );

    // (row, headline)
    final cases = <(ModerationActionView, String)>[
      (
        row('ban', ModerationActionKind.remove),
        '@mod.test banned @carol.test from !modarea@coves.social',
      ),
      (
        row('unban', ModerationActionKind.restore),
        '@mod.test unbanned @carol.test from !modarea@coves.social',
      ),
      (
        row(
          'grant-moderator',
          ModerationActionKind.grantRole,
          role: CommunityRole.moderator,
          adminActing: true,
        ),
        '@mod.test made @carol.test a moderator of !modarea@coves.social',
      ),
      (
        row(
          'grant-owner',
          ModerationActionKind.grantRole,
          role: CommunityRole.owner,
        ),
        '@mod.test made @carol.test the owner of !modarea@coves.social',
      ),
      (
        row(
          'remove-moderator',
          ModerationActionKind.removeRole,
          role: CommunityRole.moderator,
        ),
        '@mod.test removed @carol.test as a moderator of '
            '!modarea@coves.social',
      ),
      (
        row(
          'transfer',
          ModerationActionKind.transferOwnership,
          role: CommunityRole.owner,
        ),
        '@mod.test transferred ownership of !modarea@coves.social to '
            '@carol.test',
      ),
      (
        row(
          'instance-remove',
          ModerationActionKind.remove,
          scope: const ModerationScope(kind: ModerationScopeKind.instance),
          authorityDid: _service,
        ),
        '@mod.test removed @carol.test',
      ),
      (
        row(
          'ban-unresolved',
          ModerationActionKind.remove,
          subject: const ModerationSubjectRef(uri: 'at://did:plc:dave'),
        ),
        '@mod.test banned did:plc:dave from !modarea@coves.social',
      ),
      (
        row(
          'ban-authority-scope',
          ModerationActionKind.remove,
          scope: const ModerationScope(kind: ModerationScopeKind.community),
        ),
        '@mod.test banned @carol.test from !modarea@coves.social',
      ),
      (
        row(
          'grant-unknown-role',
          ModerationActionKind.grantRole,
          role: CommunityRole.unknown,
        ),
        '@mod.test gave @carol.test a role in !modarea@coves.social',
      ),
      (
        row('grant-no-role', ModerationActionKind.grantRole),
        '@mod.test gave @carol.test a role in !modarea@coves.social',
      ),
      (
        row(
          'remove-owner',
          ModerationActionKind.removeRole,
          role: CommunityRole.owner,
        ),
        '@mod.test removed @carol.test as the owner of '
            '!modarea@coves.social',
      ),
      (
        row(
          'remove-unknown-role',
          ModerationActionKind.removeRole,
          role: CommunityRole.unknown,
        ),
        "@mod.test removed @carol.test's role in !modarea@coves.social",
      ),
      (
        row('remove-no-role', ModerationActionKind.removeRole),
        "@mod.test removed @carol.test's role in !modarea@coves.social",
      ),
      (
        row(
          'transfer-unknown-role',
          ModerationActionKind.transferOwnership,
          role: CommunityRole.unknown,
        ),
        '@mod.test transferred !modarea@coves.social to @carol.test',
      ),
      (
        row('transfer-no-role', ModerationActionKind.transferOwnership),
        '@mod.test transferred !modarea@coves.social to @carol.test',
      ),
      (
        row(
          'instance-grant',
          ModerationActionKind.grantRole,
          scope: const ModerationScope(kind: ModerationScopeKind.instance),
          authorityDid: _service,
          role: CommunityRole.moderator,
        ),
        '@mod.test took a moderation action',
      ),
      (
        row(
          'instance-remove-role',
          ModerationActionKind.removeRole,
          scope: const ModerationScope(kind: ModerationScopeKind.instance),
          authorityDid: _service,
          role: CommunityRole.moderator,
        ),
        '@mod.test took a moderation action',
      ),
      (
        row(
          'instance-transfer',
          ModerationActionKind.transferOwnership,
          scope: const ModerationScope(kind: ModerationScopeKind.instance),
          authorityDid: _service,
          role: CommunityRole.owner,
        ),
        '@mod.test took a moderation action',
      ),
    ];

    when(
      api.listModerationActions(
        cursor: anyNamed('cursor'),
        limit: anyNamed('limit'),
        action: anyNamed('action'),
        community: anyNamed('community'),
        subject: anyNamed('subject'),
      ),
    ).thenAnswer(
      (_) async => ModerationActionPage(
        actions: [for (final (entry, _) in cases) entry],
      ),
    );
    when(api.getProfile(actor: 'did:plc:mod')).thenAnswer(
      (_) async => UserProfile(did: 'did:plc:mod', handle: 'mod.test'),
    );
    when(api.getProfile(actor: 'did:plc:carol')).thenAnswer(
      (_) async => UserProfile(did: 'did:plc:carol', handle: 'carol.test'),
    );
    when(api.getProfile(actor: 'did:plc:dave'))
        .thenThrow(ApiException('Server error', statusCode: 500));
    when(api.getCommunity(community: _community)).thenAnswer(
      (_) async => CommunityView(
        did: _community,
        name: 'modarea',
        origin: 'coves.social',
      ),
    );
    final auth = FakeAuthProvider();
    final authority = ViewerAuthorityProvider(
      apiService: api,
      authProvider: auth,
    );

    await pumpModlog(
      tester,
      api: api,
      auth: auth,
      authority: authority,
      viewport: const Size(400, 3200),
    );

    for (final (entry, _) in cases) {
      final id = entry.ref.actionId;
      expect(tile(_service, id), findsOneWidget, reason: '$id tile is built');
    }
    for (final (entry, headline) in cases) {
      final id = entry.ref.actionId;
      final rowTile = tile(_service, id);
      expect(
        find.descendant(of: rowTile, matching: renderedText(headline)),
        findsOneWidget,
        reason: '$id headline',
      );
      expect(
        find.descendant(of: rowTile, matching: find.text('Item')),
        findsNothing,
        reason: '$id shows no subject box',
      );
    }
    expect(find.text('A Coves admin acted for this community'), findsOneWidget);
    expect(
      find.descendant(
        of: tile(_service, 'grant-moderator'),
        matching: find.text('A Coves admin acted for this community'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Community entries an instance admin gets no Restore on a '
      'community ban of an account, while a post removal keeps it', (
    tester,
  ) async {
    final api = MockCovesApiService();
    const postUri = 'at://did:plc:author/social.coves.community.postv2/p1';
    final ban = AdminModerationActionView(
      action: action(
        _service,
        'ban',
        actorDid: 'did:plc:mod',
        subject: _carol,
        scope: _communityScope,
        authorityDid: _community,
      ),
    );
    final postRemoval = AdminModerationActionView(
      action: action(
        _service,
        'post-remove',
        actorDid: 'did:plc:mod',
        reason: ModerationReason.spam,
        subject: const ModerationSubjectRef(uri: postUri),
      ),
    );
    when(
      api.listAdminModerationActions(
        cursor: anyNamed('cursor'),
        limit: anyNamed('limit'),
        action: anyNamed('action'),
        community: anyNamed('community'),
        subject: anyNamed('subject'),
      ),
    ).thenAnswer(
      (_) async => AdminModerationActionPage(actions: [ban, postRemoval]),
    );
    stubPublicLog(api);
    when(api.getProfile(actor: 'did:plc:mod')).thenAnswer(
      (_) async => UserProfile(did: 'did:plc:mod', handle: 'mod.test'),
    );
    when(api.getProfile(actor: 'did:plc:carol')).thenAnswer(
      (_) async => UserProfile(did: 'did:plc:carol', handle: 'carol.test'),
    );
    when(api.getCommunity(community: _community)).thenAnswer(
      (_) async => CommunityView(
        did: _community,
        name: 'modarea',
        origin: 'coves.social',
      ),
    );
    final (auth, authority) = await signedInAdmin(tester, api);

    await pumpModlog(tester, api: api, auth: auth, authority: authority);

    final banTile = tile(_service, 'ban');
    final postTile = tile(_service, 'post-remove');
    expect(banTile, findsOneWidget);
    expect(postTile, findsOneWidget);
    expect(
      find.descendant(of: postTile, matching: find.text('Restore')),
      findsOneWidget,
      reason: 'a post removal offers Restore',
    );
    expect(
      find.descendant(of: banTile, matching: find.text('Restore')),
      findsNothing,
      reason: 'a community ban of an account offers no Restore',
    );
  });
}
