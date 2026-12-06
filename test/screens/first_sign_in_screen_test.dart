// The first-sign-in flow screen: email code step (when the flow has one),
// then the profile step; complete, skip and close all finish the flow.
//
// Wiring under test: FirstSignInScreen(flow:) reads FirstSignInProvider,
// CovesApiService, ProfileCache and AuthProvider from context (registered
// as main.dart registers them). Complete, skip and close (including system
// back) call FirstSignInProvider.finishFlow(flow), which posts
// dismissFirstSignIn, and pop the screen. The email step drives an
// EmailVerificationController over requestEmailVerification /
// confirmEmailVerification. Save sends updateProfile with only what was
// entered, then refreshOwnProfile, then finishes.

import 'dart:async';
import 'dart:io';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/bluesky_profile_import_offer_provider.dart';
import 'package:coves_flutter/providers/first_sign_in_provider.dart';
import 'package:coves_flutter/screens/first_sign_in/first_sign_in_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/profile_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_cropper_platform_interface/image_cropper_platform_interface.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/first_sign_in_test_helpers.dart';
import '../test_helpers/image_fixtures.dart';
import '../test_helpers/image_picking_fakes.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const String aliceDid = 'did:plc:alice';
const FirstSignInFlowRequest withEmailStep = FirstSignInFlowRequest(
  did: aliceDid,
  includeEmailStep: true,
);
const FirstSignInFlowRequest withoutEmailStep = FirstSignInFlowRequest(
  did: aliceDid,
  includeEmailStep: false,
);

final Finder hostPage = find.byKey(const Key('host-page'));

/// A signed-in host page with the app-level registrations the flow reads;
/// the flow is pushed over it so its pop is observable.
class FlowHost {
  FlowHost() {
    stubNoFirstSignIn(api);
    when(api.requestEmailVerification()).thenAnswer((_) async {});
    when(api.confirmEmailVerification(any)).thenAnswer((_) async {});
    when(
      api.updateProfile(
        displayName: anyNamed('displayName'),
        bio: anyNamed('bio'),
        avatarBytes: anyNamed('avatarBytes'),
        avatarMimeType: anyNamed('avatarMimeType'),
        bannerBytes: anyNamed('bannerBytes'),
        bannerMimeType: anyNamed('bannerMimeType'),
      ),
    ).thenAnswer(
      (_) async => const UpdateProfileResponse(
        uri: 'at://did:plc:alice/social.coves.actor.profile/self',
        cid: 'bafyreiprofile',
      ),
    );
    when(api.getProfile(actor: aliceDid)).thenAnswer(
      (_) async =>
          UserProfile(did: aliceDid, handle: 'alice.test', displayName: 'Mari'),
    );
    cache = ProfileCache(auth);
  }

  final auth = FakeAuthProvider(
    signedInDid: aliceDid,
    signedInHandle: 'alice.test',
  );
  final api = MockCovesApiService();

  /// Created, and checks, on first read (at [mount]), so a test can stub
  /// getFirstSignIn and getVerifiedMethods before it.
  late final FirstSignInProvider firstSignIn = FirstSignInProvider(
    apiService: api,
    authProvider: auth,
    sessionKeyOf: () => 'alice-session-1',
  );
  late final ProfileCache cache;

  Future<void> mount(
    WidgetTester tester,
    FirstSignInFlowRequest flow, {
    ImportedBlueskyProfilePreview? imported,
  }) async {
    tester.view.physicalSize = const Size(540, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          Provider<CovesApiService>.value(value: api),
          Provider<ProfileCache>.value(value: cache),
          ChangeNotifierProvider<FirstSignInProvider>.value(value: firstSignIn),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(key: Key('host-page'), body: SizedBox.expand()),
        ),
      ),
    );
    unawaited(
      Navigator.of(tester.element(hostPage)).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => FirstSignInScreen(flow: flow, imported: imported),
        ),
      ),
    );
    await pumpFrames(tester);
    expect(firstSignInScreen, findsOneWidget);
  }

  /// The flow finished: dismissFirstSignIn was posted once and the screen
  /// is gone, back to the host.
  void expectFinished() {
    verify(api.dismissFirstSignIn()).called(1);
    expect(firstSignInScreen, findsNothing);
    expect(hostPage, findsOneWidget);
  }

  void expectNoProfileUpdate() {
    verifyNever(
      api.updateProfile(
        displayName: anyNamed('displayName'),
        bio: anyNamed('bio'),
        avatarBytes: anyNamed('avatarBytes'),
        avatarMimeType: anyNamed('avatarMimeType'),
        bannerBytes: anyNamed('bannerBytes'),
        bannerMimeType: anyNamed('bannerMimeType'),
      ),
    );
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    firstSignIn.dispose();
    cache.dispose();
    auth.dispose();
  }
}

Future<void> tapKey(WidgetTester tester, String name) async {
  await tester.ensureVisible(byKeyName(name));
  await tester.tap(byKeyName(name));
  await pumpFrames(tester);
}

Future<void> enterCode(WidgetTester tester, String code) async {
  await tester.enterText(emailCodeField, code);
  await tester.pump();
}

void main() {
  late FlowHost host;

  setUp(() => host = FlowHost());

  testWidgets('email step: Send code shows the code field; Confirm does '
      'nothing for 5 digits; a wrong code shows an error on the code field; '
      'the right code moves to the profile step and hides the verify-email '
      'banner', (tester) async {
    when(host.api.getVerifiedMethods()).thenAnswer((_) async => <String>[]);
    when(host.api.confirmEmailVerification('000000')).thenAnswer(
      (_) async => throw ApiException(
        'Invalid code',
        statusCode: 400,
        errorCode: 'InvalidEmailCode',
      ),
    );
    try {
      await host.mount(tester, withEmailStep);
      expect(host.firstSignIn.showVerifyEmailBanner, isTrue);

      await tapKey(tester, 'email-verification-send');
      expect(emailCodeField, findsOneWidget);

      await enterCode(tester, '12345');
      await tapKey(tester, 'email-verification-confirm');
      verifyNever(host.api.confirmEmailVerification(any));

      await enterCode(tester, '000000');
      await tapKey(tester, 'email-verification-confirm');
      expect(byKeyName('email-verification-error'), findsOneWidget);
      expect(emailCodeField, findsOneWidget);
      expect(firstSignInProfileStep, findsNothing);

      await enterCode(tester, '123456');
      await tapKey(tester, 'email-verification-confirm');
      verify(host.api.confirmEmailVerification('123456')).called(1);
      expect(byKeyName('first-sign-in-welcome-step'), findsOneWidget);
      expect(host.firstSignIn.showVerifyEmailBanner, isFalse);
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('Do this later on the email step moves to the welcome step, '
      'and Customize profile opens the profile editor with an empty display '
      'name', (tester) async {
    try {
      await host.mount(tester, withEmailStep);

      await tapKey(tester, 'first-sign-in-email-skip');
      expect(byKeyName('first-sign-in-welcome-step'), findsOneWidget);

      await tapKey(tester, 'first-sign-in-customize');
      expect(firstSignInProfileStep, findsOneWidget);

      await tapKey(tester, 'profile-card-display-name');
      expect(fieldText(tester, byKeyName('first-sign-in-display-name')), '');
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('the display name and bio fields are announced by their '
      'labels, not only by the Optional hint', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await host.mount(tester, withEmailStep);
      await tapKey(tester, 'first-sign-in-email-skip');
      await tapKey(tester, 'first-sign-in-customize');

      await tapKey(tester, 'profile-card-display-name');
      final nameNode = tester.getSemantics(
        find.descendant(
          of: byKeyName('first-sign-in-display-name'),
          matching: find.byType(EditableText),
        ),
      );
      expect(nameNode, isSemantics(isTextField: true));
      expect(nameNode.label.split('\n').first, 'Display name');

      await tapKey(tester, 'profile-card-bio');
      final bioNode = tester.getSemantics(
        find.descendant(
          of: byKeyName('first-sign-in-bio'),
          matching: find.byType(EditableText),
        ),
      );
      expect(bioNode, isSemantics(isTextField: true));
      expect(bioNode.label.split('\n').first, 'Bio');
    } finally {
      await host.dispose(tester);
      semantics.dispose();
    }
  });

  testWidgets('a confirmation that lands after Do this later and Customize '
      'records the email as verified but leaves the profile editor open', (
    tester,
  ) async {
    final confirm = Completer<void>();
    when(host.api.getVerifiedMethods()).thenAnswer((_) async => <String>[]);
    when(host.api.confirmEmailVerification('123456'))
        .thenAnswer((_) => confirm.future);
    try {
      await host.mount(tester, withEmailStep);
      await tapKey(tester, 'email-verification-send');
      await enterCode(tester, '123456');
      await tapKey(tester, 'email-verification-confirm');

      await tapKey(tester, 'first-sign-in-email-skip');
      await tapKey(tester, 'first-sign-in-customize');
      expect(firstSignInProfileStep, findsOneWidget);

      confirm.complete();
      await tester.pump();
      await tester.pump();

      expect(firstSignInProfileStep, findsOneWidget);
      expect(host.firstSignIn.showVerifyEmailBanner, isFalse);
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('the email step shows why to verify once', (tester) async {
    try {
      await host.mount(tester, withEmailStep);
      expect(
        find.text(
          'Verify your email so you can recover your account if you lose '
          'your password.',
        ),
        findsOneWidget,
      );
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('Customize starts the name and bio from the current profile: '
      'the saved value over the imported one', (tester) async {
    try {
      host.cache.put(
        UserProfile(
          did: aliceDid,
          handle: 'alice.test',
          displayName: 'Saved name',
        ),
      );
      await host.mount(
        tester,
        withoutEmailStep,
        imported: const ImportedBlueskyProfilePreview(
          displayName: 'Imported name',
          bio: 'Imported bio',
        ),
      );
      await tapKey(tester, 'first-sign-in-customize');

      await tapKey(tester, 'profile-card-display-name');
      expect(
        fieldText(tester, byKeyName('first-sign-in-display-name')),
        'Saved name',
      );
      await tapKey(tester, 'profile-card-bio');
      expect(fieldText(tester, byKeyName('first-sign-in-bio')), 'Imported bio');
      expect(find.text('Do this later'), findsOneWidget);

      await tapKey(tester, 'first-sign-in-save');
      host
        ..expectNoProfileUpdate()
        ..expectFinished();
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('clearing the current bio saves it as empty and leaves the '
      'unchanged name alone', (tester) async {
    try {
      await host.mount(
        tester,
        withoutEmailStep,
        imported: const ImportedBlueskyProfilePreview(
          displayName: 'Imported name',
          bio: 'Imported bio',
        ),
      );
      await tapKey(tester, 'first-sign-in-customize');
      await tapKey(tester, 'profile-card-bio');
      await tester.enterText(byKeyName('first-sign-in-bio'), '');
      await tester.pump();
      expect(find.text('Imported bio'), findsNothing);

      await tapKey(tester, 'first-sign-in-save');
      verify(host.api.updateProfile(bio: '')).called(1);
      host.expectFinished();
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('Send a new code sends another verification email', (
    tester,
  ) async {
    try {
      await host.mount(tester, withEmailStep);

      await tapKey(tester, 'email-verification-send');
      await tapKey(tester, 'email-verification-resend');

      verify(host.api.requestEmailVerification()).called(2);
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('a failed profile save shows the error and keeps the flow '
      'open without dismissing it', (tester) async {
    when(
      host.api.updateProfile(
        displayName: anyNamed('displayName'),
        bio: anyNamed('bio'),
        avatarBytes: anyNamed('avatarBytes'),
        avatarMimeType: anyNamed('avatarMimeType'),
        bannerBytes: anyNamed('bannerBytes'),
        bannerMimeType: anyNamed('bannerMimeType'),
      ),
    ).thenAnswer(
      (_) async => throw ServerException('server error', statusCode: 500),
    );
    try {
      await host.mount(tester, withoutEmailStep);
      await tapKey(tester, 'first-sign-in-customize');
      await tapKey(tester, 'profile-card-display-name');

      await tester.enterText(byKeyName('first-sign-in-display-name'), 'Mari');
      await tester.pump();
      await tapKey(tester, 'first-sign-in-save');

      verifyNever(host.api.dismissFirstSignIn());
      expect(firstSignInScreen, findsOneWidget);
      expect(
        find.text('Server error. Please try again later.'),
        findsOneWidget,
      );
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('a flow route removed without the user closing it still '
      'settles the first-sign-in check', (tester) async {
    when(host.api.getFirstSignIn()).thenAnswer((_) async => true);
    try {
      await host.mount(tester, withoutEmailStep);
      expect(host.firstSignIn.settled, isFalse);

      final route = ModalRoute.of(tester.element(firstSignInScreen));
      if (route == null) {
        fail('the flow screen has no route');
      }
      tester.state<NavigatorState>(find.byType(Navigator)).removeRoute(route);
      await pumpFrames(tester);

      expect(firstSignInScreen, findsNothing);
      expect(host.firstSignIn.settled, isTrue);
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('finishing removes the flow route, not a route pushed above it '
      'while the dismiss was in flight', (tester) async {
    final dismiss = Completer<void>();
    when(host.api.dismissFirstSignIn()).thenAnswer((_) => dismiss.future);
    try {
      await host.mount(tester, withoutEmailStep);

      await tapKey(tester, 'first-sign-in-later');
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(key: Key('other-page')),
              ),
            ),
      );
      await pumpFrames(tester);
      expect(find.byKey(const Key('other-page')), findsOneWidget);

      dismiss.complete();
      await pumpFrames(tester);

      expect(find.byKey(const Key('other-page')), findsOneWidget);
      expect(
        find.byKey(const Key('first-sign-in-screen'), skipOffstage: false),
        findsNothing,
      );
    } finally {
      await host.dispose(tester);
    }
  });

  final finishRows =
      <({String label, String? name, String button, bool saves})>[
        (
          label: 'Save with a display name sends only the name',
          name: 'Mari',
          button: 'first-sign-in-save',
          saves: true,
        ),
        (
          label: 'Save with nothing entered sends no update',
          name: null,
          button: 'first-sign-in-save',
          saves: false,
        ),
        (
          label: 'Skip after typing a name sends no update',
          name: 'Mari',
          button: 'first-sign-in-skip',
          saves: false,
        ),
      ];

  for (final row in finishRows) {
    testWidgets('profile step: ${row.label}, and the flow finishes', (
      tester,
    ) async {
      try {
        await host.mount(tester, withoutEmailStep);
        expect(byKeyName('first-sign-in-welcome-step'), findsOneWidget);
        await tapKey(tester, 'first-sign-in-customize');
        expect(firstSignInProfileStep, findsOneWidget);

        final name = row.name;
        if (name != null) {
          await tapKey(tester, 'profile-card-display-name');
          await tester.enterText(byKeyName('first-sign-in-display-name'), name);
          await tester.pump();
        }
        await tapKey(tester, row.button);

        if (row.saves) {
          verify(host.api.updateProfile(displayName: 'Mari')).called(1);
          expect(host.cache.get(aliceDid)?.displayName, 'Mari');
        } else {
          host.expectNoProfileUpdate();
        }
        host.expectFinished();
      } finally {
        await host.dispose(tester);
      }
    });
  }

  testWidgets('profile step: an avatar chosen and cropped is saved with its '
      'bytes and mime type, without a display name or bio', (tester) async {
    final directory = Directory.systemTemp.createTempSync('first_sign_in');
    addTearDown(() => directory.deleteSync(recursive: true));
    final pickedPath = '${directory.path}/picked.png';
    final croppedPath = '${directory.path}/cropped.jpg';
    File(pickedPath).writeAsBytesSync(tinyPng4x3);
    File(croppedPath).writeAsBytesSync(tinyJpeg4x3);

    final originalPicker = ImagePickerPlatform.instance;
    final originalCropper = ImageCropperPlatform.instance;
    addTearDown(() {
      ImagePickerPlatform.instance = originalPicker;
      ImageCropperPlatform.instance = originalCropper;
    });
    ImagePickerPlatform.instance = FakePostImagePicker()
      ..nextSingle = XFile(pickedPath);
    final cropper = FakeImageCropper(croppedPath);
    ImageCropperPlatform.instance = cropper;

    try {
      await host.mount(tester, withoutEmailStep);
      await tapKey(tester, 'first-sign-in-customize');

      await tapKey(tester, 'first-sign-in-avatar');
      await tester.tap(find.byIcon(Icons.photo_library));
      await settleRealIo(tester);
      expect(cropper.sourcePaths, [pickedPath]);

      await tapKey(tester, 'first-sign-in-save');
      await settleRealIo(tester);

      verify(
        host.api.updateProfile(
          avatarBytes: argThat(equals(tinyJpeg4x3), named: 'avatarBytes'),
          avatarMimeType: 'image/jpeg',
        ),
      ).called(1);
      host.expectFinished();
    } finally {
      await host.dispose(tester);
    }
  });

  testWidgets('profile step: an image that cannot be read shows its error '
      'inside the dialog, not behind it', (tester) async {
    final directory = Directory.systemTemp.createTempSync('first_sign_in');
    addTearDown(() => directory.deleteSync(recursive: true));
    final pickedPath = '${directory.path}/picked.png';
    final croppedPath = '${directory.path}/cropped.jpg';
    File(pickedPath).writeAsBytesSync(tinyPng4x3);
    // The cropped file is never written, so reading it fails.

    final originalPicker = ImagePickerPlatform.instance;
    final originalCropper = ImageCropperPlatform.instance;
    addTearDown(() {
      ImagePickerPlatform.instance = originalPicker;
      ImageCropperPlatform.instance = originalCropper;
    });
    ImagePickerPlatform.instance = FakePostImagePicker()
      ..nextSingle = XFile(pickedPath);
    ImageCropperPlatform.instance = FakeImageCropper(croppedPath);
    // The card's network avatar stays loading: real-async windows would
    // otherwise reach the cache manager's missing path_provider plugin.
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathProvider,
      (call) => Completer<Object?>().future,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProvider,
        null,
      ),
    );

    try {
      await host.mount(tester, withoutEmailStep);
      await tapKey(tester, 'first-sign-in-customize');
      await tapKey(tester, 'first-sign-in-avatar');
      await tester.tap(find.byIcon(Icons.photo_library));
      await settleRealIo(tester);

      expect(
        find.descendant(
          of: firstSignInScreen,
          matching: byKeyName('first-sign-in-image-error'),
        ),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      host.expectNoProfileUpdate();
    } finally {
      await host.dispose(tester);
    }
  });

  final closeRows =
      <
        ({
          String label,
          FirstSignInFlowRequest flow,
          Future<void> Function(WidgetTester tester) close,
        })
      >[
        (
          label: 'the close button on the email step',
          flow: withEmailStep,
          close: (tester) => tapKey(tester, 'first-sign-in-close'),
        ),
        (
          label: 'the close button on the profile step',
          flow: withoutEmailStep,
          close: (tester) => tapKey(tester, 'first-sign-in-close'),
        ),
        (
          label: 'system back',
          flow: withEmailStep,
          close: (tester) async {
            await tester.binding.handlePopRoute();
            await pumpFrames(tester);
          },
        ),
      ];

  for (final row in closeRows) {
    testWidgets('closing the flow with ${row.label} counts as skip: '
        'dismissFirstSignIn is posted and the screen is removed', (
      tester,
    ) async {
      try {
        await host.mount(tester, row.flow);

        await row.close(tester);

        host
          ..expectNoProfileUpdate()
          ..expectFinished();
      } finally {
        await host.dispose(tester);
      }
    });
  }

  testWidgets('profile step: tapping bio slot edits bio and saves it; '
      'Choose an avatar opens the preset picker', (tester) async {
    try {
      await host.mount(tester, withoutEmailStep);
      await tapKey(tester, 'first-sign-in-customize');

      await tapKey(tester, 'first-sign-in-choose-avatar');
      expect(byKeyName('avatar-preset-picker'), findsOneWidget);
      await tapKey(tester, 'avatar-preset-cancel');
      expect(byKeyName('avatar-preset-picker'), findsNothing);

      await tapKey(tester, 'profile-card-bio');
      await tester.enterText(byKeyName('first-sign-in-bio'), 'Hello Coves');
      await tester.pump();
      expect(find.text('Discard changes'), findsOneWidget);

      await tapKey(tester, 'first-sign-in-save');
      verify(host.api.updateProfile(bio: 'Hello Coves')).called(1);
      host.expectFinished();
    } finally {
      await host.dispose(tester);
    }
  });
}
