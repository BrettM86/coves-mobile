import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/widgets/community_avatar.dart';
import 'package:coves_flutter/widgets/user_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/semantics_helpers.dart';
import '../test_helpers/test_mocks.dart';
import '../test_helpers/theme_pump.dart';
import 'a11y_helpers.dart';

void main() {
  testWidgets('B5 CommunityAvatar fallback initial is not announced', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpUnderAppTheme(
      tester,
      const Center(child: CommunityAvatar(name: 'testcove', size: 40)),
    );

    // Still drawn, only silent.
    expect(find.text('T'), findsOneWidget);
    expect(find.bySemanticsLabel('T'), findsNothing);
    handle.dispose();
  });

  testWidgets('B5 UserAvatar initial mode is not announced', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpUnderAppTheme(
      tester,
      const Center(
        child: UserAvatar(
          name: 'bob',
          did: 'did:plc:bob',
          size: 40,
          fallbackColor: Colors.teal,
        ),
      ),
    );

    expect(find.text('B'), findsOneWidget);
    expect(find.bySemanticsLabel('B'), findsNothing);
    handle.dispose();
  });

  testWidgets('B5 community page heading reads only the community name', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = MockCovesApiService();
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    when(api.getCommunity(community: anyNamed('community')))
        .thenAnswer((_) async => buildFeedTestCommunity());
    when(
      api.getCommunityFeed(
        community: anyNamed('community'),
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => TimelineResponse(feed: []));

    await pumpCommunityFeedScreen(tester, api);
    await tester.pumpAndSettle();

    final anyNode = find.bySemanticsLabel(RegExp('Test Cove')).first;
    final headingLabels = [
      for (final node in allSemanticsNodes(tester, anyNode))
        if (node.getSemanticsData().flagsCollection.isHeader &&
            node.getSemanticsData().label.contains('Test Cove'))
          node.getSemanticsData().label,
    ];
    expect(headingLabels, ['Test Cove']);
    expect(announcedLabels(tester, anyNode), isNot(contains('T')));
    handle.dispose();
  });
}
