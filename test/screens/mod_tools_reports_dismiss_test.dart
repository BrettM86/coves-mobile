// Dismissing the open reports on an entry of the Reports section of the Mod
// tools screen through its confirmation sheet, and the sheet's errors.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/mod_tools_report_fixtures.dart';
import '../test_helpers/pump_helpers.dart';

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

/// A moderator over the post and comment entries; dismissReports answers
/// [dismiss] (3 dismissed by default).
Future<ModToolsHarness> _pump(
  WidgetTester tester, {
  Future<int> Function()? dismiss,
}) async {
  _mockPlatform(tester);
  final harness = await pumpModToolsScreen(
    tester,
    viewers: {
      modToolsTestModeratorDid: modToolsViewer(role: CommunityRole.moderator),
    },
    reports: (_, _) async => CommunityReportsPage(
      reports: [reportPostEntry(), reportCommentEntry()],
    ),
  );
  stubReportDismissal(harness.api, answer: dismiss);
  await pumpFrames(tester);
  await pumpFrames(tester);
  return harness;
}

/// Taps Dismiss on the post entry, which opens the confirmation sheet.
Future<void> _openDismiss(WidgetTester tester) async {
  final button = modToolsInReportEntry(reportPostTitle, 'Dismiss');
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  await pumpFrames(tester);
  await tester.tap(button);
  await pumpFrames(tester);
}

/// Taps the sheet's confirm button, whatever it reads (Dismiss, or its
/// retry label after an uncertain failure).
Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(
    find.descendant(of: _sheet, matching: find.byType(FilledButton)).last,
  );
  await pumpFrames(tester);
  await pumpFrames(tester);
}

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  group('B7 dismissing reports', () {
    testWidgets('Dismiss opens "Dismiss these reports?" and sends nothing '
        'until confirmed; confirming sends exactly one dismissal of the '
        'post, drops the entry and shows "Reports dismissed."', (tester) async {
      final harness = await _pump(tester);

      await _openDismiss(tester);

      expect(find.text('Dismiss these reports?'), findsOneWidget);
      verifyNever(
        harness.api.dismissReports(
          community: anyNamed('community'),
          subject: anyNamed('subject'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      );
      expect(
        find.descendant(of: _sheet, matching: find.text('Dismiss')),
        findsOneWidget,
      );

      await _confirm(tester);

      expect(reportDismissals(harness.api), [
        (modToolsTestCommunityDid, reportPostUri),
      ]);
      expect(modToolsReportEntry(reportPostTitle), findsNothing);
      expect(find.text('Reports dismissed.'), findsOneWidget);
      // Control: the other entry stays.
      expect(modToolsReportEntry(reportCommentText), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('ModerationUnavailable shows its message, and retrying sends '
        'the dismissal again and, on success, drops the entry', (tester) async {
      var calls = 0;
      final harness = await _pump(
        tester,
        dismiss: () async {
          if (calls++ == 0) {
            throw ServerException(
              'down',
              statusCode: 503,
              errorCode: 'ModerationUnavailable',
            );
          }
          return 3;
        },
      );

      await _openDismiss(tester);
      await _confirm(tester);

      expect(
        find.text('Moderation is temporarily unavailable. Try again.'),
        findsOneWidget,
      );
      expect(modToolsReportEntry(reportPostTitle), findsOneWidget);

      await _confirm(tester);

      // Both attempts dismiss the post, and the retry reuses the first
      // attempt's idempotency key.
      final captured = verify(
        harness.api.dismissReports(
          community: captureAnyNamed('community'),
          subject: captureAnyNamed('subject'),
          idempotencyKey: captureAnyNamed('idempotencyKey'),
        ),
      ).captured;
      expect(captured, hasLength(6));
      expect(captured.sublist(0, 2), [modToolsTestCommunityDid, reportPostUri]);
      expect(captured.sublist(3, 5), [modToolsTestCommunityDid, reportPostUri]);
      final firstKey = captured[2];
      expect(firstKey, isA<String>().having((key) => key, 'key', isNotEmpty));
      expect(captured[5], firstKey);
      expect(modToolsReportEntry(reportPostTitle), findsNothing);
      await _finish(tester);
    });

    testWidgets('IdempotencyConflict shows "This request conflicted with an '
        'earlier one. Try again."', (tester) async {
      await _pump(
        tester,
        dismiss: () async => throw ApiException(
          'conflict',
          statusCode: 409,
          errorCode: 'IdempotencyConflict',
        ),
      );

      await _openDismiss(tester);
      await _confirm(tester);

      expect(
        find.text('This request conflicted with an earlier one. Try again.'),
        findsOneWidget,
      );
      await _finish(tester);
    });

    testWidgets('RateLimitExceeded shows "Too many requests. Try again '
        'later." rather than the removal-limit message', (tester) async {
      await _pump(
        tester,
        dismiss: () async => throw ApiException(
          'slow down',
          statusCode: 429,
          errorCode: 'RateLimitExceeded',
        ),
      );

      await _openDismiss(tester);
      await _confirm(tester);

      expect(find.text('Too many requests. Try again later.'), findsOneWidget);
      expect(
        find.text(
          'You have reached the removal limit for now. Try again later.',
        ),
        findsNothing,
      );
      expect(modToolsReportEntry(reportPostTitle), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('Forbidden shows "You no longer have access to this '
        "community's reports.\" and reads the community again", (tester) async {
      final harness = await _pump(
        tester,
        dismiss: () async => throw ApiException(
          'forbidden',
          statusCode: 403,
          errorCode: 'Forbidden',
        ),
      );
      expect(harness.communityReads, hasLength(1));

      await _openDismiss(tester);
      await _confirm(tester);

      expect(
        find.text("You no longer have access to this community's reports."),
        findsWidgets,
      );
      expect(harness.communityReads, hasLength(2));
      await _finish(tester);
    });

    testWidgets('PostNotFound closes the sheet, says "This post no longer '
        'exists." and reads the queue again', (tester) async {
      _mockPlatform(tester);
      var reportReads = 0;
      final harness = await pumpModToolsScreen(
        tester,
        viewers: {
          modToolsTestModeratorDid: modToolsViewer(
            role: CommunityRole.moderator,
          ),
        },
        reports: (_, _) async {
          reportReads++;
          return CommunityReportsPage(
            reports: [
              if (reportReads == 1) reportPostEntry(),
              reportCommentEntry(),
            ],
          );
        },
      );
      stubReportDismissal(
        harness.api,
        answer: () async => throw ApiException(
          'gone',
          statusCode: 404,
          errorCode: 'PostNotFound',
        ),
      );
      await pumpFrames(tester);
      await pumpFrames(tester);
      expect(reportReads, 1);

      await _openDismiss(tester);
      await _confirm(tester);

      expect(_sheet, findsNothing);
      expect(find.text('This post no longer exists.'), findsOneWidget);
      expect(reportReads, 2);
      expect(modToolsReportEntry(reportPostTitle), findsNothing);
      expect(modToolsReportEntry(reportCommentText), findsOneWidget);
      await _finish(tester);
    });
  });
}
