// Removing a reported post or comment from the Reports section of the Mod
// tools screen through the community removal sheet, and the entries that
// show a state text instead of the item.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/mod_tools_report_fixtures.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

final Finder _sheet = find.byType(BottomSheet);

void _mockPlatform(WidgetTester tester) {
  tester.view.physicalSize = const Size(540, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (_) async => null,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

/// A moderator of the community, over a Reports page of [entries]; an
/// instance admin when [instanceAdmin].
Future<ModToolsHarness> _pump(
  WidgetTester tester,
  List<ReportQueueEntry> entries, {
  bool instanceAdmin = false,
}) async {
  _mockPlatform(tester);
  final harness = await pumpModToolsScreen(
    tester,
    instanceAdmin: instanceAdmin,
    viewers: {
      modToolsTestModeratorDid: modToolsViewer(role: CommunityRole.moderator),
    },
    reports: (_, _) async => CommunityReportsPage(reports: entries),
  );
  await pumpFrames(tester);
  await pumpFrames(tester);
  return harness;
}

Future<void> _tapInEntry(
  WidgetTester tester,
  String entryText,
  String label,
) async {
  final button = modToolsInReportEntry(entryText, label);
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  await pumpFrames(tester);
  await tester.tap(button);
  await pumpFrames(tester);
}

/// In the open community removal sheet, picks Spam and confirms.
Future<void> _pickSpamAndConfirm(WidgetTester tester) async {
  await tester.tap(find.descendant(of: _sheet, matching: find.text('Spam')));
  await pumpFrames(tester);
  await tester.tap(
    find.descendant(
      of: _sheet,
      matching: find.widgetWithText(FilledButton, 'Remove'),
    ),
  );
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// The subjectUri of each removePost call.
List<Object?> _removedPosts(MockCovesApiService api) => verify(
  api.removePost(
    subjectUri: captureAnyNamed('subjectUri'),
    code: anyNamed('code'),
    reason: anyNamed('reason'),
    expectedVersion: anyNamed('expectedVersion'),
    idempotencyKey: anyNamed('idempotencyKey'),
  ),
).captured;

/// The subjectUri of each removeComment call.
List<Object?> _removedComments(MockCovesApiService api) => verify(
  api.removeComment(
    subjectUri: captureAnyNamed('subjectUri'),
    code: anyNamed('code'),
    reason: anyNamed('reason'),
    expectedVersion: anyNamed('expectedVersion'),
    idempotencyKey: anyNamed('idempotencyKey'),
  ),
).captured;

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  group('B5 removing a reported post', () {
    for (final row in [
      (name: 'a post view with no viewer', viewer: null, admin: false),
      (
        name: 'a served viewer with no community capability',
        viewer: ViewerState(),
        admin: false,
      ),
      (
        name: 'an instance admin viewer',
        viewer: ViewerState(moderation: {ModerationCapability.remove}),
        admin: true,
      ),
    ]) {
      testWidgets('${row.name}: Remove opens "Remove from community" with no '
          '"Act as", and confirming removes the post, drops the entry and '
          'shows "Post removed from the community."', (tester) async {
        final harness = await _pump(tester, [
          reportPostEntry(post: reportPostView(viewer: row.viewer)),
          reportCommentEntry(),
        ], instanceAdmin: row.admin);
        stubReportPostRemoval(harness.api);

        await _tapInEntry(tester, reportPostTitle, 'Remove');

        expect(find.text('Remove from community'), findsOneWidget);
        expect(find.text('Act as'), findsNothing);

        await _pickSpamAndConfirm(tester);

        expect(_removedPosts(harness.api), [reportPostUri]);
        expect(modToolsReportEntry(reportPostTitle), findsNothing);
        expect(find.text('Post removed from the community.'), findsOneWidget);
        // Control: the other entry stays.
        expect(modToolsReportEntry(reportCommentText), findsOneWidget);
        await _finish(tester);
      });
    }
  });

  testWidgets('B5 a Forbidden post removal re-reads the queue, and a '
      'Forbidden re-read reports the lost role and drops Remove and Dismiss', (
    tester,
  ) async {
    _mockPlatform(tester);
    var queueForbidden = false;
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {
        modToolsTestModeratorDid: modToolsViewer(role: CommunityRole.moderator),
      },
      reports: (_, _) async {
        if (queueForbidden) {
          throw ApiException(
            'Forbidden',
            statusCode: 403,
            errorCode: 'Forbidden',
          );
        }
        return CommunityReportsPage(reports: [reportPostEntry()]);
      },
    );
    await pumpFrames(tester);
    await pumpFrames(tester);
    stubReportPostRemoval(harness.api);
    when(
      harness.api.removePost(
        subjectUri: anyNamed('subjectUri'),
        code: anyNamed('code'),
        reason: anyNamed('reason'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) async {
      queueForbidden = true;
      throw ApiException('Forbidden', statusCode: 403, errorCode: 'Forbidden');
    });

    await _tapInEntry(tester, reportPostTitle, 'Remove');
    await _pickSpamAndConfirm(tester);
    await pumpFrames(tester);

    expect(_removedPosts(harness.api), [reportPostUri]);
    expect(harness.listReportsCursors, [
      null,
      null,
    ], reason: 'the queue is read again after the refused removal');
    expect(
      harness.communityReads,
      hasLength(2),
      reason: 'the community is read again after the Forbidden queue read',
    );
    expect(find.text('Remove'), findsNothing);
    expect(find.text('Dismiss'), findsNothing);
    await _finish(tester);
  });

  group('B6 removing a reported comment and entries with no view', () {
    testWidgets('Remove on the comment entry removes the comment and drops '
        'the entry', (tester) async {
      final harness = await _pump(tester, [
        reportCommentEntry(),
        reportPostEntry(),
      ]);
      stubReportCommentRemoval(harness.api);

      await _tapInEntry(tester, reportCommentText, 'Remove');
      expect(find.text('Remove from community'), findsOneWidget);
      await _pickSpamAndConfirm(tester);

      expect(_removedComments(harness.api), [reportCommentUri]);
      expect(modToolsReportEntry(reportCommentText), findsNothing);
      // Control: the other entry stays.
      expect(modToolsReportEntry(reportPostTitle), findsOneWidget);
      await _finish(tester);
    });

    for (final row in [
      (
        entry: reportStateEntry(postState: 'blocked'),
        text: 'You blocked this author.',
      ),
      (
        entry: reportStateEntry(postState: 'removed'),
        text: 'Removed by the community.',
      ),
      (
        entry: reportStateEntry(postState: 'moderated'),
        text: 'Removed by Coves moderators.',
      ),
      (
        entry: reportStateEntry(postState: 'notFound'),
        text: 'This post is not available.',
      ),
      (
        entry: reportStateEntry(
          subject: reportCommentUri,
          subjectType: 'comment',
          commentState: 'blocked',
        ),
        text: 'You blocked this author.',
      ),
      (
        entry: reportStateEntry(postState: 'quarantined'),
        text: 'This item cannot be shown.',
      ),
    ]) {
      testWidgets('${row.entry.subjectType} state '
          '${row.entry.postState ?? row.entry.commentState} shows '
          '"${row.text}" and no Remove', (tester) async {
        await _pump(tester, [row.entry]);

        expect(modToolsReportEntry(row.text), findsOneWidget);
        expect(modToolsInReportEntry(row.text, 'Dismiss'), findsOneWidget);
        expect(modToolsInReportEntry(row.text, 'Remove'), findsNothing);
        await _finish(tester);
      });
    }

    testWidgets("the blocked entry's Dismiss dismisses its reports and drops "
        'the entry', (tester) async {
      final harness = await _pump(tester, [
        reportStateEntry(postState: 'blocked'),
        reportPostEntry(),
      ]);
      stubReportDismissal(harness.api);

      await _tapInEntry(tester, 'You blocked this author.', 'Dismiss');
      await tester.tap(
        find.descendant(of: _sheet, matching: find.text('Dismiss')),
      );
      await pumpFrames(tester);
      await pumpFrames(tester);

      expect(reportDismissals(harness.api), [
        (modToolsTestCommunityDid, reportBlockedPostUri),
      ]);
      expect(modToolsReportEntry('You blocked this author.'), findsNothing);
      expect(modToolsReportEntry(reportPostTitle), findsOneWidget);
      await _finish(tester);
    });
  });
}
