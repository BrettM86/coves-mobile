// Acceptance: the automatic Bluesky import offer runs before the first-sign-in
// welcome flow, matching the web client. The welcome flow waits until the
// import check has settled: answered "nothing to import", failed, or the
// import dialog closed. Any imported profile fields are shown on the welcome
// card.

import 'dart:async';

import 'package:coves_flutter/models/bluesky_profile_import.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/bluesky_import_test_helpers.dart';
import '../test_helpers/first_sign_in_test_helpers.dart';
import '../test_helpers/notifications_shell_harness.dart';
import '../test_helpers/pump_helpers.dart';

/// An offer with one importable field, so the import dialog has a card.
const BlueskyProfileImport bioOffer = BlueskyProfileImport(
  status: BlueskyProfileImportStatus.offer,
  fields: [
    BlueskyProfileImportFieldView(
      field: BlueskyProfileField.description,
      bluesky: 'Bio from Bluesky',
      covesIsEmpty: true,
    ),
  ],
);

/// An offer that would fill the Coves display name from Bluesky.
const BlueskyProfileImport displayNameOffer = BlueskyProfileImport(
  status: BlueskyProfileImportStatus.offer,
  fields: [
    BlueskyProfileImportFieldView(
      field: BlueskyProfileField.displayName,
      bluesky: 'Name from Bluesky',
      covesIsEmpty: true,
    ),
  ],
);

void main() {
  testWidgets('when a Bluesky import offer is accepted, the welcome card '
      'opens next and displays the imported display name', (tester) async {
    final harness = NotificationsShellHarness(count: 0);
    when(harness.api.getFirstSignIn()).thenAnswer((_) async => true);
    when(harness.api.dismissFirstSignIn()).thenAnswer((_) async {});
    when(harness.api.getBlueskyProfileImport())
        .thenAnswer((_) async => displayNameOffer);
    when(harness.api.importBlueskyProfile(any))
        .thenAnswer((_) async => [BlueskyProfileField.displayName]);
    try {
      useShellViewport(tester, const Size(540, 960));
      await harness.mount(tester);
      await pumpFrames(tester);

      expect(blueskyImportCard, findsOneWidget);
      expect(firstSignInScreen, findsNothing);

      await tapMoveToCoves(tester);
      await pumpThroughImportSuccess(tester);
      await pumpFrames(tester);

      expect(blueskyImportCard, findsNothing);
      expect(firstSignInScreen, findsOneWidget);
      expect(find.text('Name from Bluesky'), findsOneWidget);

      await tester.tap(byKeyName('first-sign-in-later'));
      await pumpFrames(tester);

      verify(harness.api.dismissFirstSignIn()).called(1);
      expect(firstSignInScreen, findsNothing);
    } finally {
      await harness.dispose(tester);
    }
  });

  final rows =
      <
        ({
          String label,
          void Function(Completer<BlueskyProfileImport> check) release,
          bool importShown,
        })
      >[
        (
          label: 'the import check answers nothingToImport',
          release: (check) => check.complete(
            const BlueskyProfileImport(
              status: BlueskyProfileImportStatus.nothingToImport,
              fields: [],
            ),
          ),
          importShown: false,
        ),
        (
          label: 'the import check fails with a 500',
          release: (check) =>
              check.completeError(ServerException('boom', statusCode: 500)),
          importShown: false,
        ),
        (
          label: 'the import check returns an offer and the dialog is declined',
          release: (check) => check.complete(bioOffer),
          importShown: true,
        ),
      ];

  for (final row in rows) {
    testWidgets('the first-sign-in welcome flow waits for the Bluesky import '
        'check, and appears after ${row.label}', (tester) async {
      final harness = NotificationsShellHarness(count: 0);
      final check = Completer<BlueskyProfileImport>();
      when(harness.api.getFirstSignIn()).thenAnswer((_) async => true);
      when(harness.api.dismissFirstSignIn()).thenAnswer((_) async {});
      when(harness.api.getBlueskyProfileImport())
          .thenAnswer((_) => check.future);
      when(harness.api.dismissBlueskyProfileImport()).thenAnswer((_) async {});
      try {
        useShellViewport(tester, const Size(540, 960));
        await harness.mount(tester);
        await pumpFrames(tester);

        expect(
          firstSignInScreen,
          findsNothing,
          reason: 'welcome flow must wait until the import offer check settles',
        );

        row.release(check);
        await pumpFrames(tester);

        if (row.importShown) {
          expect(blueskyImportCard, findsOneWidget);
          expect(firstSignInScreen, findsNothing);

          await tester.tap(noThanksButton);
          await pumpFrames(tester);

          verify(harness.api.dismissBlueskyProfileImport()).called(1);
          expect(blueskyImportCard, findsNothing);
        }

        expect(firstSignInScreen, findsOneWidget);
      } finally {
        await harness.dispose(tester);
      }
    });
  }

  testWidgets('a tap outside the welcome dialog leaves it open and does not '
      'end the first-sign-in flow', (tester) async {
    final harness = NotificationsShellHarness(count: 0);
    when(harness.api.getFirstSignIn()).thenAnswer((_) async => true);
    when(harness.api.dismissFirstSignIn()).thenAnswer((_) async {});
    when(harness.api.getBlueskyProfileImport()).thenAnswer(
      (_) async => const BlueskyProfileImport(
        status: BlueskyProfileImportStatus.nothingToImport,
        fields: [],
      ),
    );
    try {
      useShellViewport(tester, const Size(540, 960));
      await harness.mount(tester);
      await pumpFrames(tester);
      expect(firstSignInScreen, findsOneWidget);

      await tester.tapAt(const Offset(4, 4));
      await pumpFrames(tester);

      expect(firstSignInScreen, findsOneWidget);
      verifyNever(harness.api.dismissFirstSignIn());
    } finally {
      await harness.dispose(tester);
    }
  });
}
