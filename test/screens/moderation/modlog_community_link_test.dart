// The production /modlog route's community link: the screen resolves the
// community first and only then reads the log, filtered to it.

import 'dart:async';

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/moderation_action.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../../test_helpers/fake_providers.dart';
import '../../test_helpers/modlog_fixtures.dart';
import '../../test_helpers/pump_helpers.dart';
import '../../test_helpers/test_mocks.dart';

const String _location = '/modlog?community=modarea.coves.social';

void main() {
  group('Community entries B3 /modlog?community=', () {
    late MockCovesApiService api;

    /// The `community` of each listModerationActions call, in order.
    late List<String?> logCommunities;

    /// Whether getCommunity('modarea.coves.social') fails.
    late bool communityFails;

    setUp(() {
      api = MockCovesApiService();
      logCommunities = [];
      communityFails = false;
      when(
        api.listModerationActions(
          cursor: anyNamed('cursor'),
          limit: anyNamed('limit'),
          action: anyNamed('action'),
          community: anyNamed('community'),
          subject: anyNamed('subject'),
        ),
      ).thenAnswer((invocation) async {
        logCommunities.add(invocation.namedArguments[#community] as String?);
        return const ModerationActionPage(actions: []);
      });
      when(api.getCommunity(community: 'modarea.coves.social'))
          .thenAnswer((_) async {
            if (communityFails) {
              throw ApiException('Server error', statusCode: 500);
            }
            return CommunityView(
              did: 'did:plc:community1',
              name: 'modarea',
              origin: 'coves.social',
            );
          });
    });

    Future<void> openLink(WidgetTester tester) async {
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
        productionLocation: _location,
      );
    }

    testWidgets('the log is read filtered to the resolved community DID, '
        'never unfiltered, and the filter shows its display handle', (
      tester,
    ) async {
      await openLink(tester);

      expect(logCommunities, everyElement('did:plc:community1'));
      expect(logCommunities, isNotEmpty);
      expect(find.text('!modarea@coves.social'), findsOneWidget);
    });

    testWidgets('a failed community lookup reads no log and offers Retry; '
        'Retry after the lookup succeeds loads the filtered log', (
      tester,
    ) async {
      communityFails = true;
      await openLink(tester);

      expect(logCommunities, isEmpty);
      expect(find.text('Retry'), findsOneWidget);

      communityFails = false;
      await tester.tap(find.text('Retry'));
      await pumpFrames(tester);

      expect(logCommunities, everyElement('did:plc:community1'));
      expect(logCommunities, isNotEmpty);
      expect(find.text('!modarea@coves.social'), findsOneWidget);
    });

    testWidgets('an authority switch to instance admin while the community '
        'lookup is pending reads no log until the lookup completes, then '
        'reads it filtered to the community DID', (tester) async {
      final adminLogCommunities = <String?>[];
      when(
        api.listAdminModerationActions(
          cursor: anyNamed('cursor'),
          limit: anyNamed('limit'),
          action: anyNamed('action'),
          community: anyNamed('community'),
          subject: anyNamed('subject'),
        ),
      ).thenAnswer((invocation) async {
        adminLogCommunities.add(
          invocation.namedArguments[#community] as String?,
        );
        return const AdminModerationActionPage(actions: []);
      });
      final lookup = Completer<CommunityView>();
      when(api.getCommunity(community: 'modarea.coves.social'))
          .thenAnswer((_) => lookup.future);
      final authorityAnswer = Completer<ViewerAuthority>();
      when(api.getViewerAuthority()).thenAnswer((_) => authorityAnswer.future);
      final auth = FakeAuthProvider(
        signedInDid: 'did:plc:admin',
        signedInHandle: 'admin.coves.social',
      );
      final authority = ViewerAuthorityProvider(
        apiService: api,
        authProvider: auth,
      );
      await pumpModlog(
        tester,
        api: api,
        auth: auth,
        authority: authority,
        productionLocation: _location,
      );
      expect(authority.isInstanceAdmin, isFalse);

      authorityAnswer.complete(const ViewerAuthority(instanceAdmin: true));
      await pumpFrames(tester);

      expect(authority.isInstanceAdmin, isTrue);
      expect(logCommunities, isEmpty, reason: 'no public read before lookup');
      expect(
        adminLogCommunities,
        isEmpty,
        reason: 'no admin read before lookup',
      );

      lookup.complete(
        CommunityView(
          did: 'did:plc:community1',
          name: 'modarea',
          origin: 'coves.social',
        ),
      );
      await pumpFrames(tester);

      expect(logCommunities, isEmpty);
      expect(adminLogCommunities, isNotEmpty);
      expect(adminLogCommunities, everyElement('did:plc:community1'));
    });
  });
}
