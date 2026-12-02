// Acceptance: the first-sign-in flow runs before the automatic Bluesky
// import offer. The offer waits until the first-sign-in check has settled:
// answered "don't show", failed, or the flow finished.
//
// Wiring under test: main.dart registers FirstSignInProvider beside
// BlueskyProfileImportOfferProvider (here through profileScreenProviders).
// MainShellScreen listens to it; when pendingFlow is non-null it calls
// markShown() and pushes FirstSignInScreen(flow: ...) as a full-screen
// route, and it shows the Bluesky import dialog only once
// FirstSignInProvider.settled is true.

import 'dart:async';

import 'package:coves_flutter/models/bluesky_profile_import.dart';
import 'package:coves_flutter/providers/first_sign_in_provider.dart';
import 'package:coves_flutter/screens/home/main_shell_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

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
  testWidgets('after the flow saves a display name, the Bluesky import offer '
      'is checked again and the stale display-name offer is not shown', (
    tester,
  ) async {
    final harness = NotificationsShellHarness(count: 0);
    var profileSaved = false;
    when(harness.api.getFirstSignIn()).thenAnswer((_) async => true);
    when(harness.api.getBlueskyProfileImport()).thenAnswer(
      (_) async => profileSaved
          ? const BlueskyProfileImport(
              status: BlueskyProfileImportStatus.nothingToImport,
              fields: [],
            )
          : displayNameOffer,
    );
    when(harness.api.dismissBlueskyProfileImport()).thenAnswer((_) async {});
    when(
      harness.api.updateProfile(
        displayName: anyNamed('displayName'),
        bio: anyNamed('bio'),
        avatarBytes: anyNamed('avatarBytes'),
        avatarMimeType: anyNamed('avatarMimeType'),
        bannerBytes: anyNamed('bannerBytes'),
        bannerMimeType: anyNamed('bannerMimeType'),
      ),
    ).thenAnswer((_) async {
      profileSaved = true;
      return const UpdateProfileResponse(
        uri: 'at://did:plc:alice/social.coves.actor.profile/self',
        cid: 'bafyreiprofile',
      );
    });
    try {
      useShellViewport(tester, const Size(540, 960));
      await harness.mount(tester);
      await pumpFrames(tester);
      expect(firstSignInScreen, findsOneWidget);

      await tester.enterText(byKeyName('first-sign-in-display-name'), 'Mari');
      await tester.pump();
      await tester.tap(byKeyName('first-sign-in-save'));
      await pumpFrames(tester);

      verify(harness.api.updateProfile(displayName: 'Mari')).called(1);
      expect(firstSignInScreen, findsNothing);
      expect(blueskyImportCard, findsNothing);
    } finally {
      await harness.dispose(tester);
    }
  });

  testWidgets('a flow route removed while the display name is saving '
      'settles the check only after the save, so the stale display-name '
      'offer is not shown', (tester) async {
    final harness = NotificationsShellHarness(count: 0);
    final save = Completer<UpdateProfileResponse>();
    var profileSaved = false;
    when(harness.api.getFirstSignIn()).thenAnswer((_) async => true);
    when(harness.api.dismissFirstSignIn()).thenAnswer((_) async {});
    when(harness.api.getBlueskyProfileImport()).thenAnswer(
      (_) async => profileSaved
          ? const BlueskyProfileImport(
              status: BlueskyProfileImportStatus.nothingToImport,
              fields: [],
            )
          : displayNameOffer,
    );
    when(harness.api.dismissBlueskyProfileImport()).thenAnswer((_) async {});
    when(
      harness.api.updateProfile(
        displayName: anyNamed('displayName'),
        bio: anyNamed('bio'),
        avatarBytes: anyNamed('avatarBytes'),
        avatarMimeType: anyNamed('avatarMimeType'),
        bannerBytes: anyNamed('bannerBytes'),
        bannerMimeType: anyNamed('bannerMimeType'),
      ),
    ).thenAnswer((_) {
      profileSaved = true;
      return save.future;
    });
    try {
      useShellViewport(tester, const Size(540, 960));
      await harness.mount(tester);
      await pumpFrames(tester);
      expect(firstSignInScreen, findsOneWidget);

      await tester.enterText(byKeyName('first-sign-in-display-name'), 'Mari');
      await tester.pump();
      await tester.tap(byKeyName('first-sign-in-save'));
      await tester.pump();

      final route = ModalRoute.of(tester.element(firstSignInScreen));
      final navigator = route?.navigator;
      if (route == null || navigator == null) {
        fail('the flow screen has no route on a navigator');
      }
      navigator.removeRoute(route);
      await pumpFrames(tester);

      save.complete(
        const UpdateProfileResponse(
          uri: 'at://did:plc:alice/social.coves.actor.profile/self',
          cid: 'bafyreiprofile',
        ),
      );
      await pumpFrames(tester);

      expect(firstSignInScreen, findsNothing);
      expect(blueskyImportCard, findsNothing);
      expect(
        tester
            .element(find.byType(MainShellScreen))
            .read<FirstSignInProvider>()
            .settled,
        isTrue,
      );
    } finally {
      await harness.dispose(tester);
    }
  });

  final rows =
      <
        ({
          String label,
          void Function(Completer<bool> check) release,
          bool flowShown,
        })
      >[
        (
          label: 'the check answers show=false',
          release: (check) => check.complete(false),
          flowShown: false,
        ),
        (
          label: 'the check fails with a 500',
          release: (check) => check.completeError(
            ServerException('Internal error', statusCode: 500),
          ),
          flowShown: false,
        ),
        (
          label: 'the check answers show=true and the flow is skipped',
          release: (check) => check.complete(true),
          flowShown: true,
        ),
      ];

  for (final row in rows) {
    testWidgets('the Bluesky import offer waits for the first-sign-in check, '
        'and appears after ${row.label}', (tester) async {
      final harness = NotificationsShellHarness(count: 0);
      final check = Completer<bool>();
      when(harness.api.getFirstSignIn()).thenAnswer((_) => check.future);
      when(harness.api.getBlueskyProfileImport())
          .thenAnswer((_) async => bioOffer);
      when(harness.api.dismissBlueskyProfileImport()).thenAnswer((_) async {});
      try {
        useShellViewport(tester, const Size(540, 960));
        await harness.mount(tester);
        await pumpFrames(tester);

        expect(
          blueskyImportCard,
          findsNothing,
          reason: 'the offer is pending but the first-sign-in check is not',
        );

        row.release(check);
        await pumpFrames(tester);

        if (row.flowShown) {
          expect(firstSignInScreen, findsOneWidget);
          expect(blueskyImportCard, findsNothing);

          await tester.tap(byKeyName('first-sign-in-skip'));
          await pumpFrames(tester);

          verify(harness.api.dismissFirstSignIn()).called(1);
          verifyNever(
            harness.api.updateProfile(
              displayName: anyNamed('displayName'),
              bio: anyNamed('bio'),
              avatarBytes: anyNamed('avatarBytes'),
              avatarMimeType: anyNamed('avatarMimeType'),
              bannerBytes: anyNamed('bannerBytes'),
              bannerMimeType: anyNamed('bannerMimeType'),
            ),
          );
          expect(firstSignInScreen, findsNothing);
        }

        expect(blueskyImportCard, findsOneWidget);
      } finally {
        await harness.dispose(tester);
      }
    });
  }
}
