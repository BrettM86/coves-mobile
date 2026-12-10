// The Mod tools screen: which sections a viewer's role and actions open,
// the not-found state, and the sign-in redirect.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/pump_helpers.dart';

const String _alice = 'did:plc:alice';

void main() {
  group('B6 Mod tools screen', () {
    testWidgets('a moderator with ban and unban sees Banned accounts, the '
        'Ban an account field and Unban on an in-force ban', (tester) async {
      await pumpModToolsScreen(
        tester,
        viewers: {
          modToolsTestModeratorDid: modToolsViewer(
            role: CommunityRole.moderator,
            actions: {CommunityAction.banAccount, CommunityAction.unbanAccount},
          ),
        },
        listBans: (_, _) async => const CommunityBansPage(
          bans: [
            CommunityBan(
              subject: _alice,
              uri: 'at://did:plc:community1/social.coves.community.ban/1',
              reason: 'spam',
              active: true,
            ),
          ],
        ),
        profiles: {_alice: UserProfile(did: _alice, handle: 'alice.test')},
      );
      await pumpFrames(tester);

      expect(find.widgetWithText(AppBar, 'Mod tools'), findsOneWidget);
      expect(find.text('Banned accounts'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Ban an account'), findsOneWidget);
      expect(find.text('Unban'), findsOneWidget);
      expect(find.text('Not found'), findsNothing);
    });

    testWidgets('a viewer with no role and no action sees Not found and no '
        'Banned accounts', (tester) async {
      await pumpModToolsScreen(
        tester,
        viewers: {modToolsTestModeratorDid: modToolsViewer()},
      );
      await pumpFrames(tester);

      expect(find.text('Not found'), findsOneWidget);
      expect(find.text('Banned accounts'), findsNothing);
    });

    testWidgets('a moderator with no actions sees the screen with neither '
        'Not found nor Banned accounts', (tester) async {
      await pumpModToolsScreen(
        tester,
        viewers: {
          modToolsTestModeratorDid: modToolsViewer(
            role: CommunityRole.moderator,
          ),
        },
      );
      await pumpFrames(tester);

      expect(find.widgetWithText(AppBar, 'Mod tools'), findsOneWidget);
      expect(find.text('Not found'), findsNothing);
      expect(find.text('Banned accounts'), findsNothing);
    });

    testWidgets('signed out, the mod-tools route goes to the login screen', (
      tester,
    ) async {
      final harness = await pumpModToolsScreen(
        tester,
        signedInDid: null,
        productionRouter: true,
      );
      await pumpFrames(tester);

      expect(harness.router.routeInformationProvider.value.uri.path, '/login');
    });
  });
}
