// The Reports section of the Mod tools screen: what each entry shows, how
// the next page loads from the Load more footer, and
// the list's empty and failure states.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/mod_tools_report_fixtures.dart';
import '../test_helpers/pump_helpers.dart';

/// A moderator with no community actions.
final CommunityViewerState _moderator = modToolsViewer(
  role: CommunityRole.moderator,
);

/// Page 1: the post, comment and unknown-reason entries, then enough filler
/// entries to overflow the view, and cursor "c2".
final CommunityReportsPage _page1 = CommunityReportsPage(
  reports: [
    reportPostEntry(),
    reportCommentEntry(),
    reportUnknownReasonEntry(),
    for (var i = 1; i <= 20; i++)
      reportPostEntry(
        post: reportPostView(
          uri: 'at://did:plc:filler$i/social.coves.community.post/f$i',
          title: 'Filler post $i',
          authorHandle: 'filler$i.test',
        ),
        reasons: const ['spam'],
        reportCount: 1,
      ),
  ],
  cursor: 'c2',
);

final CommunityReportsPage _page2 = CommunityReportsPage(
  reports: [reportPage2Entry()],
);

void main() {
  testWidgets('B4 a moderator sees each entry with its reasons, count and '
      'last report, and Load more at the end of the queue loads the next '
      'page', (tester) async {
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      reports: (_, cursor) async => cursor == 'c2' ? _page2 : _page1,
    );
    await pumpFrames(tester);

    expect(find.text('Reports'), findsOneWidget);
    await tester.ensureVisible(modToolsReportEntry(reportPostTitle));
    await pumpFrames(tester);
    expect(
      modToolsInReportEntry(reportPostTitle, 'Harassment'),
      findsOneWidget,
    );
    expect(modToolsInReportEntry(reportPostTitle, 'Spam'), findsOneWidget);
    expect(modToolsInReportEntry(reportPostTitle, '3 reports'), findsOneWidget);
    expect(
      modToolsInReportEntry(reportPostTitle, 'Last reported 3h'),
      findsOneWidget,
    );
    await tester.ensureVisible(modToolsReportEntry(reportCommentText));
    await pumpFrames(tester);
    expect(
      modToolsInReportEntry(reportCommentText, '1 report'),
      findsOneWidget,
    );
    await tester.ensureVisible(
      modToolsReportEntry(reportUnknownReasonPostTitle),
    );
    await pumpFrames(tester);
    expect(
      modToolsInReportEntry(reportUnknownReasonPostTitle, 'Other reason'),
      findsOneWidget,
    );
    expect(
      [
        for (final call in harness.listReportsCalls)
          (call.community, call.cursor),
      ],
      [(modToolsTestCommunityDid, null)],
      reason: 'the first page of this community is read once',
    );

    final loadMore = find.widgetWithText(OutlinedButton, 'Load more');
    await tester.scrollUntilVisible(
      loadMore,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await pumpFrames(tester);
    expect(harness.listReportsCursors, [
      null,
    ], reason: 'reaching the end of the queue does not load the next page');
    await tester.tap(loadMore);
    await pumpFrames(tester);

    expect(harness.listReportsCursors, [null, 'c2']);
    await tester.scrollUntilVisible(
      find.text(reportPage2PostTitle),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(modToolsReportEntry(reportPage2PostTitle), findsOneWidget);
  });

  testWidgets('B4 below a long Bans list, the last page-1 entry is followed '
      'by Load more, and only tapping it loads the next page', (tester) async {
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {
        modToolsTestModeratorDid: modToolsViewer(
          role: CommunityRole.moderator,
          actions: {CommunityAction.banAccount, CommunityAction.unbanAccount},
        ),
      },
      listBans: (_, _) async => CommunityBansPage(
        bans: [
          for (var i = 1; i <= 30; i++)
            CommunityBan(
              subject: 'did:plc:banned$i',
              uri:
                  'at://did:plc:community1/social.coves.community.ban/banned$i',
              active: true,
            ),
        ],
      ),
      reports: (_, cursor) async => cursor == 'c2'
          ? _page2
          : CommunityReportsPage(reports: [reportPostEntry()], cursor: 'c2'),
    );
    await pumpFrames(tester);

    // Scroll the Mod tools list to its end.
    for (var drags = 0; drags < 15; drags++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
      await pumpFrames(tester);
    }

    expect(harness.listReportsCursors, [
      null,
    ], reason: 'scrolling never loads the next page');
    final loadMore = find.widgetWithText(OutlinedButton, 'Load more');
    expect(loadMore, findsOneWidget);
    await tester.ensureVisible(loadMore);
    await pumpFrames(tester);
    await tester.tap(loadMore);
    await pumpFrames(tester);

    expect(harness.listReportsCursors, [null, 'c2']);
    expect(modToolsReportEntry(reportPage2PostTitle), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Load more'), findsNothing);
  });

  testWidgets('B4 a first page whose entries were all malformed still reaches '
      'the page-2 entry without scrolling', (tester) async {
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      reports: (_, cursor) async => cursor == 'c2'
          ? _page2
          : const CommunityReportsPage(reports: [], cursor: 'c2'),
    );
    await pumpFrames(tester);
    await pumpFrames(tester);

    expect(find.text('Reports'), findsOneWidget);
    // The design may load page 2 at once or offer a Load more footer; a tap
    // on that footer is not a scroll.
    final loadMore = find.text('Load more');
    if (loadMore.evaluate().isNotEmpty) {
      await tester.tap(loadMore);
      await pumpFrames(tester);
    }

    expect(harness.listReportsCursors, [null, 'c2']);
    expect(modToolsReportEntry(reportPage2PostTitle), findsOneWidget);
  });

  testWidgets('B4 an empty first page shows "No open reports."', (
    tester,
  ) async {
    await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      reports: (_, _) async => const CommunityReportsPage(reports: []),
    );
    await pumpFrames(tester);

    expect(find.text('Reports'), findsOneWidget);
    expect(find.text('No open reports.'), findsOneWidget);
  });

  testWidgets('B4 a failed first page shows "The reports could not be '
      'loaded." and Retry loads the page', (tester) async {
    var fails = true;
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      reports: (_, _) async {
        if (fails) {
          throw ApiException('Server error', statusCode: 500);
        }
        return CommunityReportsPage(reports: [reportPostEntry()]);
      },
    );
    await pumpFrames(tester);

    expect(find.text('The reports could not be loaded.'), findsOneWidget);
    expect(find.text(reportPostTitle), findsNothing);

    fails = false;
    await tester.tap(find.text('Retry'));
    await pumpFrames(tester);

    expect(harness.listReportsCursors, [null, null]);
    expect(modToolsReportEntry(reportPostTitle), findsOneWidget);
    expect(find.text('The reports could not be loaded.'), findsNothing);
  });

  testWidgets('B4 an instance admin with no role and only ban-account sees '
      'Reports', (tester) async {
    tester.view.physicalSize = const Size(540, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpModToolsScreen(
      tester,
      instanceAdmin: true,
      viewers: {
        modToolsTestModeratorDid: modToolsViewer(
          actions: {CommunityAction.banAccount},
        ),
      },
      reports: (_, _) async =>
          CommunityReportsPage(reports: [reportPostEntry()]),
    );
    await pumpFrames(tester);

    expect(find.text('Reports'), findsOneWidget);
    await tester.ensureVisible(modToolsReportEntry(reportPostTitle));
    expect(modToolsReportEntry(reportPostTitle), findsOneWidget);
  });
  testWidgets('back from a report leaves the ban field and keyboard idle', (
    tester,
  ) async {
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {
        modToolsTestModeratorDid: modToolsViewer(
          role: CommunityRole.moderator,
          actions: {CommunityAction.banAccount},
        ),
      },
      reports: (_, _) async =>
          CommunityReportsPage(reports: [reportPostEntry()]),
    );
    await pumpFrames(tester);

    final field = find.widgetWithText(TextField, 'Ban an account');
    final focus = tester.widget<TextField>(field).focusNode!;
    await tester.enterText(field, 'alice.test');
    // Dismissing the Android keyboard leaves the last edited field focused.
    tester.testTextInput.hide();
    expect(focus.hasFocus, isTrue);

    final report = find.text(reportPostTitle);
    await tester.ensureVisible(report);
    await pumpFrames(tester);
    await tester.tap(report);
    await pumpFrames(tester);
    expect(find.text(modToolsPostPageText), findsOneWidget);

    harness.router.pop();
    await pumpFrames(tester);
    expect(find.text('Mod tools'), findsOneWidget);
    expect(focus.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.ensureVisible(field);
    await pumpFrames(tester);
    await tester.tap(field);
    await pumpFrames(tester);
    expect(focus.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.widget<TextField>(field).controller!.text, 'alice.test');
  });

  for (final row in [
    (
      name: 'the post entry opens the post',
      preview: reportPostTitle,
      location:
          '/post/at%3A%2F%2Fdid%3Aplc%3Aalice'
          '%2Fsocial.coves.community.post%2Fp1',
    ),
    (
      name: 'the comment entry opens the comment in its post',
      preview: reportCommentText,
      location:
          '/post/at%3A%2F%2Fdid%3Aplc%3Apostauthor'
          '%2Fsocial.coves.community.post%2Fp'
          '?comment=at%3A%2F%2Fdid%3Aplc%3Abob'
          '%2Fsocial.coves.community.comment%2Fc1',
    ),
  ]) {
    testWidgets('B4 tapping the preview text: ${row.name}', (tester) async {
      final harness = await pumpModToolsScreen(
        tester,
        viewers: {modToolsTestModeratorDid: _moderator},
        reports: (_, _) async => CommunityReportsPage(
          reports: [reportPostEntry(), reportCommentEntry()],
        ),
      );
      await pumpFrames(tester);

      await tester.ensureVisible(find.text(row.preview));
      await pumpFrames(tester);
      await tester.tap(find.text(row.preview));
      await pumpFrames(tester);

      expect(harness.router.state.uri.toString(), row.location);
      expect(find.text(modToolsPostPageText), findsOneWidget);
    });
  }

  testWidgets('B4 a Forbidden first page shows "You no longer have access to '
      'this community\'s reports." and re-reads the community', (tester) async {
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      reports: (_, _) async => throw ApiException(
        'Forbidden',
        statusCode: 403,
        errorCode: 'Forbidden',
      ),
    );
    await pumpFrames(tester);
    await pumpFrames(tester);

    expect(
      find.text("You no longer have access to this community's reports."),
      findsOneWidget,
    );
    expect(harness.communityReads, [
      (account: modToolsTestModeratorDid, community: modToolsTestCommunityDid),
      (account: modToolsTestModeratorDid, community: modToolsTestCommunityDid),
    ], reason: 'the community is read on open and again after the Forbidden');
  });

  testWidgets('B4 a failed next page shows the snackbar "The reports could '
      'not be loaded." and keeps the page-1 entries', (tester) async {
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      reports: (_, cursor) async {
        if (cursor == 'c2') {
          throw ApiException('Server error', statusCode: 500);
        }
        return _page1;
      },
    );
    await pumpFrames(tester);

    final loadMore = find.widgetWithText(OutlinedButton, 'Load more');
    await tester.scrollUntilVisible(
      loadMore,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await pumpFrames(tester);
    await tester.tap(loadMore);
    await pumpFrames(tester);

    expect(harness.listReportsCursors, [null, 'c2']);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('The reports could not be loaded.'),
      ),
      findsOneWidget,
    );
    expect(modToolsReportEntry('Filler post 20'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text(reportPostTitle),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(modToolsReportEntry(reportPostTitle), findsOneWidget);
  });
}
