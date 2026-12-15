// Appeal entries of the Reports section of the Mod tools screen: what an
// appeal shows, granting it (retracting the community's NSFW label through
// the confirmation sheet), denying it, and an appeal and a report on the
// same subject.

import 'dart:async';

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

/// A moderator of the community, over Reports pages served by [reports]
/// (one page of [entries] when not given).
Future<ModToolsHarness> _pump(
  WidgetTester tester, {
  List<ReportQueueEntry> entries = const [],
  ModToolsReportsRead? reports,
}) async {
  _mockPlatform(tester);
  final harness = await pumpModToolsScreen(
    tester,
    viewers: {
      modToolsTestModeratorDid: modToolsViewer(role: CommunityRole.moderator),
    },
    reports: reports ?? (_, _) async => CommunityReportsPage(reports: entries),
  );
  await pumpFrames(tester);
  await pumpFrames(tester);
  return harness;
}

Future<void> _tapInAppeal(
  WidgetTester tester,
  String entryText,
  String label,
) async {
  final button = modToolsInAppealEntry(entryText, label);
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  await pumpFrames(tester);
  await tester.tap(button);
  await pumpFrames(tester);
}

/// Whether the button labelled [label] in the appeal entry holding
/// [entryText] takes taps.
bool _enabledInAppeal(WidgetTester tester, String entryText, String label) {
  final button = find.ancestor(
    of: modToolsInAppealEntry(entryText, label),
    matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
  );
  expect(button, findsOneWidget);
  return tester.widget<ButtonStyleButton>(button).enabled;
}

/// Unmounts the tree and runs out any snackbar timer.
Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

ApiException _unavailable() => ApiException(
  'Moderation unavailable',
  statusCode: 503,
  errorCode: 'ModerationUnavailable',
);

void main() {
  testWidgets('B7 an appeal entry shows the subject, the "Appeal" badge, '
      'the appellant, the quoted reason, Grant and Deny, and no report '
      'count, Remove or Dismiss', (tester) async {
    await _pump(tester, entries: [appealPostEntry()]);

    final entry = modToolsAppealEntry(reportPostTitle);
    expect(entry, findsOneWidget);
    await tester.ensureVisible(entry);
    await pumpFrames(tester);
    expect(
      modToolsInAppealEntry(reportPostTitle, 'Appealed by alice.test'),
      findsOneWidget,
    );
    expect(
      modToolsInAppealEntry(reportPostTitle, '“$appealReason”'),
      findsOneWidget,
    );
    expect(modToolsInAppealEntry(reportPostTitle, 'Grant'), findsOneWidget);
    expect(modToolsInAppealEntry(reportPostTitle, 'Deny'), findsOneWidget);
    expect(
      find.descendant(
        of: entry,
        matching: find.textContaining(RegExp(r'^\d+ reports?$')),
      ),
      findsNothing,
    );
    expect(modToolsInAppealEntry(reportPostTitle, 'Remove'), findsNothing);
    expect(modToolsInAppealEntry(reportPostTitle, 'Dismiss'), findsNothing);
    await _finish(tester);
  });

  group('B8 Grant retracts the NSFW label through the confirmation sheet', () {
    for (final row in [
      (
        name: 'a served post',
        entry: appealPostEntry,
        text: reportPostTitle,
        subject: reportPostUri,
        kind: CommunityModerationKind.post,
        scope: "The community's NSFW label will be removed from this post.",
        granted: "Appeal granted. The post's NSFW label was removed.",
        already: "This post's NSFW label was already removed.",
      ),
      (
        name: 'a served comment',
        entry: appealCommentEntry,
        text: reportCommentText,
        subject: reportCommentUri,
        kind: CommunityModerationKind.comment,
        scope: "The community's NSFW label will be removed from this comment.",
        granted: "Appeal granted. The comment's NSFW label was removed.",
        already: "This comment's NSFW label was already removed.",
      ),
      (
        name: 'a post with no served view',
        entry: appealBlockedPostEntry,
        text: 'You blocked this author.',
        subject: reportBlockedPostUri,
        kind: CommunityModerationKind.post,
        scope: "The community's NSFW label will be removed from this post.",
        granted: "Appeal granted. The post's NSFW label was removed.",
        already: "This post's NSFW label was already removed.",
      ),
    ]) {
      for (final alreadyApplied in [false, true]) {
        testWidgets('${row.name}: confirming "Remove label" retracts the '
            'label of the subject, shows '
            '"${alreadyApplied ? row.already : row.granted}" and the entry '
            'leaves', (tester) async {
          final harness = await _pump(tester, entries: [row.entry()]);
          stubAppealLabelRetraction(
            harness.api,
            subject: row.subject,
            kind: row.kind,
            alreadyApplied: alreadyApplied,
          );

          await _tapInAppeal(tester, row.text, 'Grant');

          expect(find.text('Remove NSFW label'), findsOneWidget);
          expect(find.text(row.scope), findsOneWidget);
          final confirm = find.text('Remove label');
          expect(confirm, findsOneWidget);
          await tester.tap(confirm);
          await pumpFrames(tester);
          await pumpFrames(tester);

          expect(labelRetractions(harness.api), [(row.subject, 5)]);
          expect(
            find.text(alreadyApplied ? row.already : row.granted),
            findsOneWidget,
          );
          expect(modToolsAppealEntry(row.text), findsNothing);
          expect(find.text(row.text), findsNothing);
          await _finish(tester);
        });
      }
    }

    testWidgets('ModerationUnavailable keeps the sheet open with the '
        'temporary error, and "Try again" resends the same idempotency key '
        'without reading the state again', (tester) async {
      final harness = await _pump(tester, entries: [appealPostEntry()]);
      stubAppealLabelRetraction(harness.api);
      var calls = 0;
      when(
        harness.api.retractCommunityContentLabel(
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer((_) async {
        calls++;
        if (calls == 1) {
          throw _unavailable();
        }
        return const CommunityMutationResult(
          uri: 'at://did:plc:community1/social.coves.community.contentLabel/l1',
          version: 6,
          actionId: 'A3',
          alreadyApplied: false,
        );
      });

      await _tapInAppeal(tester, reportPostTitle, 'Grant');
      await tester.tap(find.text('Remove label'));
      await pumpFrames(tester);
      await pumpFrames(tester);

      expect(
        find.text('Moderation is temporarily unavailable. Try again.'),
        findsOneWidget,
      );
      expect(modToolsAppealEntry(reportPostTitle), findsOneWidget);
      final again = find.text('Try again');
      expect(again, findsOneWidget);
      await tester.tap(again);
      await pumpFrames(tester);
      await pumpFrames(tester);

      final keys = verify(
        harness.api.retractCommunityContentLabel(
          subject: reportPostUri,
          expectedVersion: 5,
          idempotencyKey: captureAnyNamed('idempotencyKey'),
        ),
      ).captured;
      expect(keys, hasLength(2));
      expect(keys.first, isA<String>());
      expect(keys.last, keys.first);
      verify(
        harness.api.getCommunityState(
          reportPostUri,
          community: anyNamed('community'),
        ),
      ).called(1);
      expect(
        find.text("Appeal granted. The post's NSFW label was removed."),
        findsOneWidget,
      );
      expect(modToolsAppealEntry(reportPostTitle), findsNothing);
      await _finish(tester);
    });

    testWidgets('RateLimitExceeded keeps the sheet open with "You have '
        'reached the NSFW label limit for now. Try again later."', (
      tester,
    ) async {
      final harness = await _pump(tester, entries: [appealPostEntry()]);
      stubAppealLabelRetraction(harness.api);
      when(
        harness.api.retractCommunityContentLabel(
          subject: anyNamed('subject'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenThrow(
        ApiException(
          'Too Many Requests',
          statusCode: 429,
          errorCode: 'RateLimitExceeded',
        ),
      );

      await _tapInAppeal(tester, reportPostTitle, 'Grant');
      await tester.tap(find.text('Remove label'));
      await pumpFrames(tester);
      await pumpFrames(tester);

      expect(
        find.text(
          'You have reached the NSFW label limit for now. Try again later.',
        ),
        findsOneWidget,
      );
      expect(find.text('Remove NSFW label'), findsOneWidget);
      expect(modToolsAppealEntry(reportPostTitle), findsOneWidget);
      await _finish(tester);
    });
  });

  testWidgets('B9 Grant is disabled while Deny is in flight and after it '
      'fails; ModerationUnavailable shows the temporary error with Retry, '
      'Retry resends the same key, and success shows "Appeal denied." and '
      'the entry leaves', (tester) async {
    final harness = await _pump(tester, entries: [appealPostEntry()]);
    final held = Completer<CommunityAppealDenial>();
    stubAppealDenial(
      harness.api,
      answers: [() => held.future, () async => appealDenied()],
    );

    await _tapInAppeal(tester, reportPostTitle, 'Deny');

    expect(
      _enabledInAppeal(tester, reportPostTitle, 'Grant'),
      isFalse,
      reason: 'Grant is disabled while Deny is in flight',
    );

    held.completeError(_unavailable());
    await pumpFrames(tester);

    expect(
      modToolsInAppealEntry(
        reportPostTitle,
        'Moderation is temporarily unavailable. Try again.',
      ),
      findsOneWidget,
    );
    expect(modToolsInAppealEntry(reportPostTitle, 'Retry'), findsOneWidget);
    expect(
      _enabledInAppeal(tester, reportPostTitle, 'Grant'),
      isFalse,
      reason: 'Grant stays disabled after a failed Deny',
    );

    await _tapInAppeal(tester, reportPostTitle, 'Retry');
    await pumpFrames(tester);

    final denials = appealDenials(harness.api);
    expect(denials, hasLength(2));
    expect(denials.first.$1, '41');
    expect(denials.last.$1, '41');
    expect(denials.first.$2, isA<String>());
    expect(denials.last.$2, denials.first.$2);
    expect(find.text('Appeal denied.'), findsOneWidget);
    expect(
      find.widgetWithIcon(SnackBar, Icons.check_circle_outline),
      findsOneWidget,
    );
    expect(modToolsAppealEntry(reportPostTitle), findsNothing);
    expect(find.text(reportPostTitle), findsNothing);
    await _finish(tester);
  });

  testWidgets('B9 a Deny that hits ModerationUnavailable, then '
      'RateLimitExceeded on Retry, then Retry again sends the same key all '
      'three times', (tester) async {
    final harness = await _pump(tester, entries: [appealPostEntry()]);
    stubAppealDenial(
      harness.api,
      answers: [
        () async => throw _unavailable(),
        () async => throw ApiException(
          'Rate limited',
          statusCode: 429,
          errorCode: 'RateLimitExceeded',
        ),
        () async => appealDenied(),
      ],
    );

    await _tapInAppeal(tester, reportPostTitle, 'Deny');
    await pumpFrames(tester);
    await _tapInAppeal(tester, reportPostTitle, 'Retry');
    await pumpFrames(tester);

    expect(
      modToolsInAppealEntry(
        reportPostTitle,
        'Too many requests. Try again later.',
      ),
      findsOneWidget,
    );

    await _tapInAppeal(tester, reportPostTitle, 'Retry');
    await pumpFrames(tester);

    final keys = appealDenials(harness.api).map((denial) => denial.$2);
    expect(keys, hasLength(3));
    expect(keys.toSet(), hasLength(1), reason: 'every attempt reuses K1');
    expect(find.text('Appeal denied.'), findsOneWidget);
    await _finish(tester);
  });

  group('B10 a Deny that cannot apply', () {
    testWidgets('AppealAlreadyResolved shows "This appeal was already '
        'decided." and the entry leaves', (tester) async {
      final harness = await _pump(tester, entries: [appealPostEntry()]);
      stubAppealDenial(
        harness.api,
        answers: [
          () async => throw ApiException(
            'Already resolved',
            statusCode: 409,
            errorCode: 'AppealAlreadyResolved',
          ),
        ],
      );

      await _tapInAppeal(tester, reportPostTitle, 'Deny');
      await pumpFrames(tester);

      expect(find.text('This appeal was already decided.'), findsOneWidget);
      expect(find.widgetWithIcon(SnackBar, Icons.info_outline), findsOneWidget);
      expect(modToolsAppealEntry(reportPostTitle), findsNothing);
      expect(find.text(reportPostTitle), findsNothing);
      await _finish(tester);
    });

    testWidgets('Forbidden shows "You no longer have access to this '
        "community's appeals.\" with no Retry, and Grant stays disabled", (
      tester,
    ) async {
      final harness = await _pump(tester, entries: [appealPostEntry()]);
      stubAppealDenial(
        harness.api,
        answers: [
          () async => throw ApiException(
            'Forbidden',
            statusCode: 403,
            errorCode: 'Forbidden',
          ),
        ],
      );

      await _tapInAppeal(tester, reportPostTitle, 'Deny');
      await pumpFrames(tester);

      expect(
        modToolsInAppealEntry(
          reportPostTitle,
          "You no longer have access to this community's appeals.",
        ),
        findsOneWidget,
      );
      expect(modToolsInAppealEntry(reportPostTitle, 'Retry'), findsNothing);
      expect(_enabledInAppeal(tester, reportPostTitle, 'Grant'), isFalse);
      expect(harness.communityReads, [
        (
          account: modToolsTestModeratorDid,
          community: modToolsTestCommunityDid,
        ),
        (
          account: modToolsTestModeratorDid,
          community: modToolsTestCommunityDid,
        ),
      ], reason: 'the community is read on open and again after the Forbidden');
      await _finish(tester);
    });
  });

  group('B11 a report on page 1 and an appeal on page 2 for the same post', () {
    for (final action in ['Deny', 'Grant']) {
      testWidgets('both show after Load more; $action on the appeal drops '
          'only the appeal, and the report keeps Remove and Dismiss', (
        tester,
      ) async {
        final harness = await _pump(
          tester,
          reports: (_, cursor) async => cursor == 'c2'
              ? CommunityReportsPage(reports: [appealPostEntry()])
              : CommunityReportsPage(
                  reports: [reportPostEntry()],
                  cursor: 'c2',
                ),
        );
        stubAppealDenial(harness.api);
        stubAppealLabelRetraction(harness.api);

        final loadMore = find.widgetWithText(OutlinedButton, 'Load more');
        expect(loadMore, findsOneWidget);
        await tester.ensureVisible(loadMore);
        await pumpFrames(tester);
        await tester.tap(loadMore);
        await pumpFrames(tester);

        expect(harness.listReportsCursors, [null, 'c2']);
        expect(modToolsReportEntry(reportPostTitle), findsOneWidget);
        expect(modToolsAppealEntry(reportPostTitle), findsOneWidget);

        await _tapInAppeal(tester, reportPostTitle, action);
        if (action == 'Grant') {
          await tester.tap(find.text('Remove label'));
          await pumpFrames(tester);
        }
        await pumpFrames(tester);

        if (action == 'Grant') {
          expect(labelRetractions(harness.api), [(reportPostUri, 5)]);
        } else {
          expect(appealDenials(harness.api).single.$1, '41');
        }
        expect(modToolsAppealEntry(reportPostTitle), findsNothing);
        expect(modToolsReportEntry(reportPostTitle), findsOneWidget);
        expect(
          modToolsInReportEntry(reportPostTitle, 'Remove'),
          findsOneWidget,
        );
        expect(
          modToolsInReportEntry(reportPostTitle, 'Dismiss'),
          findsOneWidget,
        );
        await _finish(tester);
      });
    }
  });
}
