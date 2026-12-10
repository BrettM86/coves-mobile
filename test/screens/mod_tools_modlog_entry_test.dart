// The Mod tools screen's Modlog entry: it pushes the modlog filtered to
// the community by its handle, and back returns to Mod tools.

import 'package:coves_flutter/models/community.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/pump_helpers.dart';

void main() {
  testWidgets('Community entries B4 tapping Modlog pushes '
      '/modlog?community=<handle>, and back returns to Mod tools', (
    tester,
  ) async {
    await pumpModToolsScreen(
      tester,
      communityRead: (_) async => CommunityView(
        did: modToolsTestCommunityDid,
        name: 'testcove',
        displayName: 'Test Cove',
        handle: 'c-testcove.coves.social',
        viewer: modToolsViewer(role: CommunityRole.moderator),
      ),
    );
    await pumpFrames(tester);
    expect(find.widgetWithText(AppBar, 'Mod tools'), findsOneWidget);

    expect(find.text('Modlog'), findsOneWidget);
    await tester.tap(find.text('Modlog'));
    await pumpFrames(tester);

    expect(
      find.text(
        modToolsModlogPageText('/modlog?community=c-testcove.coves.social'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byType(BackButton));
    await pumpFrames(tester);

    expect(find.widgetWithText(AppBar, 'Mod tools'), findsOneWidget);
  });
}
