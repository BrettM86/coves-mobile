import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/signup.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/community_subscription_provider.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/screens/community/create_community_screen.dart';
import 'package:coves_flutter/screens/home/communities_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/signup_api_service.dart';
import 'package:coves_flutter/theme/coves_palette.dart';
import 'package:coves_flutter/utils/community_name_validator.dart';
import 'package:coves_flutter/utils/error_messages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/fake_providers.dart';
import '../../test_helpers/pump_helpers.dart';
import '../../test_helpers/test_mocks.dart';

const _did = 'did:plc:newcommunity';

const _available = HandleAvailabilityResult(available: true);
const _taken = HandleAvailabilityResult(available: false, reason: 'taken');

/// Answers the create screen's live handle availability checks and records
/// the handles it was asked about.
class _FakeAvailabilityApi implements SignupApiService {
  final checkedHandles = <String>[];

  /// Inconclusive unless a test says otherwise.
  Future<HandleAvailabilityResult> Function(String handle) onCheck = (_) =>
      Future.error(NetworkException('offline'));

  @override
  Future<HandleAvailabilityResult> checkHandleAvailability(String handle) {
    checkedHandles.add(handle);
    return onCheck(handle);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late MockCovesApiService api;
  late FakeAuthProvider auth;
  late _FakeAvailabilityApi availability;

  setUp(() {
    api = MockCovesApiService();
    auth = FakeAuthProvider(signedInDid: 'did:plc:alice');
    when(
      api.listCommunities(
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
        sort: anyNamed('sort'),
        subscribed: anyNamed('subscribed'),
      ),
    ).thenAnswer((_) async => CommunitiesResponse(communities: []));
    when(api.getCreationAllowance()).thenAnswer(
      (_) async => const CommunityCreationAllowance(canCreate: true),
    );
    availability = _FakeAvailabilityApi();
  });

  tearDown(() => auth.dispose());

  void stubAuthority(ViewerAuthority authority) {
    when(api.getViewerAuthority()).thenAnswer((_) async => authority);
  }

  Future<ViewerAuthorityProvider> pumpApp(
    WidgetTester tester, {
    String initialLocation = '/',
    ThemeData? theme,
  }) async {
    final authority = ViewerAuthorityProvider(
      apiService: api,
      authProvider: auth,
    );
    addTearDown(authority.dispose);
    final subscriptions = FakeSubscriptionProvider(
      authProvider: auth,
      apiService: api,
    );
    addTearDown(subscriptions.dispose);
    final router = GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(path: '/', builder: (_, _) => const CommunitiesScreen()),
        GoRoute(
          path: '/feed',
          builder: (_, _) => const Scaffold(body: Text('FEED')),
        ),
        GoRoute(
          path: '/communities/create',
          builder: (_, _) =>
              CreateCommunityScreen(availabilityApi: availability),
        ),
        GoRoute(
          path: '/admin/communities',
          builder: (_, _) => const Scaffold(body: Text('ADMIN TOOLS')),
        ),
        GoRoute(
          path: '/community/:identifier',
          builder: (_, state) => Scaffold(
            body: Text('COMMUNITY ${state.pathParameters['identifier']}'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<CovesApiService>.value(value: api),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<ViewerAuthorityProvider>.value(
            value: authority,
          ),
          ChangeNotifierProvider<CommunitySubscriptionProvider>.value(
            value: subscriptions,
          ),
        ],
        child: MaterialApp.router(
          theme: theme ?? AppTheme.dark,
          routerConfig: router,
        ),
      ),
    );
    await pumpFrames(tester);
    return authority;
  }

  Future<void> fillForm(
    WidgetTester tester, {
    String name = 'worldnews',
    String displayName = 'World News',
    String description = 'News from everywhere',
  }) async {
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), name);
    await tester.enterText(fields.at(1), displayName);
    await tester.enterText(fields.at(2), description);
    await tester.pump();
  }

  Finder submitButton() =>
      find.widgetWithText(ElevatedButton, 'Create community');

  Future<void> tapSubmit(WidgetTester tester) async {
    await tester.ensureVisible(submitButton());
    await tester.pump();
    await tester.tap(submitButton());
  }

  group('Communities header entry point', () {
    testWidgets('shown to a signed-in non-admin, without admin tools', (
      tester,
    ) async {
      stubAuthority(const ViewerAuthority(instanceAdmin: false));
      await pumpApp(tester);
      expect(find.byTooltip('Create community'), findsOneWidget);
      expect(find.byTooltip('Admin tools'), findsNothing);

      await tester.tap(find.byTooltip('Create community'));
      await pumpFrames(tester);
      expect(find.text('Create a community'), findsOneWidget);
    });

    testWidgets('shown to an admin, with admin tools', (tester) async {
      stubAuthority(const ViewerAuthority(instanceAdmin: true));
      await pumpApp(tester);
      expect(find.byTooltip('Create community'), findsOneWidget);
      expect(find.byTooltip('Admin tools'), findsOneWidget);
    });

    testWidgets('hidden while signed out', (tester) async {
      auth.setSignedInDid(null);
      await pumpApp(tester);
      expect(find.byTooltip('Create community'), findsNothing);
      verifyNever(api.getViewerAuthority());
    });

    testWidgets('admin tools open the admin panel route', (tester) async {
      stubAuthority(const ViewerAuthority(instanceAdmin: true));
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Admin tools'));
      await pumpFrames(tester);
      expect(find.text('ADMIN TOOLS'), findsOneWidget);
    });
  });

  group('CreateCommunityScreen', () {
    setUp(() {
      stubAuthority(const ViewerAuthority(instanceAdmin: false));
    });

    testWidgets('submit stays disabled until every field has text', (
      tester,
    ) async {
      await pumpApp(tester, initialLocation: '/communities/create');
      expect(tester.widget<ElevatedButton>(submitButton()).onPressed, isNull);
      await fillForm(tester, description: '');
      expect(tester.widget<ElevatedButton>(submitButton()).onPressed, isNull);
      await fillForm(tester);
      expect(
        tester.widget<ElevatedButton>(submitButton()).onPressed,
        isNotNull,
      );
    });

    testWidgets('the name field stops at the PDS-safe length', (tester) async {
      await pumpApp(tester, initialLocation: '/communities/create');
      await tester.enterText(find.byType(TextField).first, 'a' * 40);
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller?.text, 'a' * CommunityNameValidator.maxLength);
    });

    testWidgets('previews the address as the name is typed', (tester) async {
      await pumpApp(tester, initialLocation: '/communities/create');
      expect(find.text('!name@coves.social'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'World-News');
      await tester.pump();
      expect(find.text('!world-news@coves.social'), findsOneWidget);
    });

    testWidgets('a reserved c- name is refused without a request', (
      tester,
    ) async {
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester, name: 'c-sharp');
      await tapSubmit(tester);
      await tester.pump();
      expect(
        find.text(CommunityNameValidator.validate('c-sharp')!),
        findsOneWidget,
      );
      verifyNever(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      );
    });

    testWidgets('success sends the normalized draft and opens the community', (
      tester,
    ) async {
      when(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      ).thenAnswer(
        (_) async => const CreateCommunityResponse(
          uri: 'at://$_did/social.coves.community.profile/self',
          cid: 'bafy',
          did: _did,
          handle: 'c-worldnews.coves.social',
        ),
      );
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(
        tester,
        name: '  WorldNews ',
        displayName: ' World News ',
        description: ' News ',
      );
      await tapSubmit(tester);
      await pumpFrames(tester);

      verify(
        api.createCommunity(
          name: 'worldnews',
          displayName: 'World News',
          description: 'News',
        ),
      ).called(1);
      expect(find.text('COMMUNITY $_did'), findsOneWidget);
    });

    testWidgets('CommunityCreationRestricted replaces the form and hides the '
        'entry point', (tester) async {
      when(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      ).thenThrow(
        ApiException(
          'Community creation is restricted to instance admins',
          statusCode: 403,
          errorCode: 'CommunityCreationRestricted',
        ),
      );
      final authority = await pumpApp(tester);
      await tester.tap(find.byTooltip('Create community'));
      await pumpFrames(tester);
      await fillForm(tester);
      await tapSubmit(tester);
      await pumpFrames(tester);

      expect(
        find.text(ErrorMessage.communityCreationRestrictedMessage),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
      expect(authority.canCreateCommunity, isFalse);

      await tester.tap(find.text('Back to communities'));
      await pumpFrames(tester);
      expect(find.byTooltip('Create community'), findsNothing);
    });

    testWidgets('a refusal that lands after an account change does not '
        'restrict the new account', (tester) async {
      final pending = Completer<CreateCommunityResponse>();
      when(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      ).thenAnswer((_) => pending.future);
      final authority = await pumpApp(
        tester,
        initialLocation: '/communities/create',
      );
      await fillForm(tester);
      await tapSubmit(tester);
      await tester.pump();

      auth.setSignedInDid('did:plc:bob');
      await pumpFrames(tester);
      pending.completeError(
        ApiException(
          'Community creation is restricted to instance admins',
          statusCode: 403,
          errorCode: 'CommunityCreationRestricted',
        ),
      );
      await pumpFrames(tester);

      expect(authority.canCreateCommunity, isTrue);
    });

    testWidgets('NameTaken shows on the name field and keeps the draft', (
      tester,
    ) async {
      when(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      ).thenThrow(
        ApiException(
          'Community handle is already taken',
          statusCode: 409,
          errorCode: 'NameTaken',
        ),
      );
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);
      await tapSubmit(tester);
      await pumpFrames(tester);

      expect(find.text('That name is already taken.'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        'worldnews',
      );

      await tester.ensureVisible(find.byType(TextField).first);
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'worldnews2');
      // Let the decorator's error-to-helper fade finish.
      await pumpFrames(tester);
      expect(find.text('That name is already taken.'), findsNothing);
    });

    testWidgets('other failures show a form error and allow a retry', (
      tester,
    ) async {
      when(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      ).thenThrow(NetworkException('Offline'));
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);
      await tapSubmit(tester);
      await pumpFrames(tester);

      expect(
        find.text(ErrorMessage.createCommunity(NetworkException('Offline'))),
        findsOneWidget,
      );
      expect(
        tester.widget<ElevatedButton>(submitButton()).onPressed,
        isNotNull,
      );
    });

    void stubCreate(Future<CreateCommunityResponse> Function() answer) {
      when(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      ).thenAnswer((_) => answer());
    }

    const created = CreateCommunityResponse(
      uri: 'at://$_did/social.coves.community.profile/self',
      cid: 'bafy',
      did: _did,
      handle: 'worldnews.example.org',
    );

    testWidgets('success names the server handle and replaces the form', (
      tester,
    ) async {
      stubCreate(() async => created);
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Create community'));
      await pumpFrames(tester);
      await fillForm(tester);
      await tapSubmit(tester);
      await pumpFrames(tester);

      // The preview's domain is coves.social; the snackbar must use the
      // handle the server minted instead.
      expect(find.text('Created !worldnews@example.org'), findsOneWidget);
      expect(find.text('COMMUNITY $_did'), findsOneWidget);

      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await pumpFrames(tester);
      expect(find.byType(CreateCommunityScreen), findsNothing);
      expect(find.byTooltip('Create community'), findsOneWidget);
    });

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      testWidgets('create button contrast in ${theme.brightness}', (
        tester,
      ) async {
        final pending = Completer<CreateCommunityResponse>();
        stubCreate(() => pending.future);
        await pumpApp(
          tester,
          initialLocation: '/communities/create',
          theme: theme,
        );
        await fillForm(tester);
        final button = tester.widget<ElevatedButton>(submitButton());
        final palette = theme.extension<CovesPalette>()!;
        expect(button.onPressed, isNotNull);
        final foreground = button.style!.foregroundColor!.resolve({});

        await tapSubmit(tester);
        await pumpFrames(tester);
        final busy = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
        final background = busy.style!.backgroundColor!.resolve({
          WidgetState.disabled,
        })!;
        final spinner = tester.widget<CircularProgressIndicator>(
          find.descendant(
            of: find.byType(ElevatedButton),
            matching: find.byType(CircularProgressIndicator),
          ),
        );
        final color = spinner.valueColor?.value ?? spinner.color!;
        pending.complete(created);
        await pumpFrames(tester);

        expect(foreground, palette.onPrimary);
        final ratio =
            (color.computeLuminance() + 0.05) /
            (background.computeLuminance() + 0.05);
        expect(ratio < 1 ? 1 / ratio : ratio, greaterThanOrEqualTo(3));
      });
    }

    testWidgets('a pending create blocks Back and a second submit', (
      tester,
    ) async {
      final pending = Completer<CreateCommunityResponse>();
      stubCreate(() => pending.future);
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Create community'));
      await pumpFrames(tester);
      await fillForm(tester);
      await tapSubmit(tester);
      await tester.pump();

      // While submitting the button shows a spinner instead of its label.
      final pendingButton = find.byType(ElevatedButton);
      expect(tester.widget<ElevatedButton>(pendingButton).onPressed, isNull);
      await tester.tap(pendingButton, warnIfMissed: false);
      await tester.tap(find.byTooltip('Back'), warnIfMissed: false);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(CreateCommunityScreen), findsOneWidget);

      pending.complete(created);
      await pumpFrames(tester);
      verify(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      ).called(1);
      expect(find.text('COMMUNITY $_did'), findsOneWidget);
    });

    testWidgets('Back with nothing below goes to the feed', (tester) async {
      await pumpApp(tester, initialLocation: '/communities/create');
      await tester.tap(find.byTooltip('Back'));
      await pumpFrames(tester);
      expect(find.text('FEED'), findsOneWidget);
    });

    testWidgets('focusing the name field keeps a NameTaken error', (
      tester,
    ) async {
      when(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      ).thenThrow(
        ApiException('taken', statusCode: 409, errorCode: 'NameTaken'),
      );
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);
      await tapSubmit(tester);
      await pumpFrames(tester);
      expect(find.text('That name is already taken.'), findsOneWidget);

      final nameField = find.byType(TextField).first;
      await tester.ensureVisible(nameField);
      await tester.pump();
      await tester.tap(nameField);
      tester.widget<TextField>(nameField).controller!.selection =
          const TextSelection.collapsed(offset: 2);
      await pumpFrames(tester);
      expect(find.text('That name is already taken.'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('create-community-name-taken')),
        findsOneWidget,
      );
    });

    testWidgets('omits the static name helper copy', (tester) async {
      await pumpApp(tester, initialLocation: '/communities/create');
      expect(find.textContaining("Can't be changed later"), findsNothing);
    });

    testWidgets('entering an invalid symbol shows the symbol error immediately '
        'without checking availability', (tester) async {
      await pumpApp(tester, initialLocation: '/communities/create');
      final nameField = find.byType(TextField).first;
      await tester.enterText(nameField, '!world');
      await tester.pump();

      expect(
        find.text(
          'Cannot contain "!". Use lowercase letters, numbers and hyphens.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('create-community-name-available')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('create-community-name-taken')),
        findsNothing,
      );

      // Even after the debounce window, no availability lookup fires.
      await tester.pump(const Duration(milliseconds: 400));
      expect(availability.checkedHandles, isEmpty);

      // Removing the invalid symbol clears the error.
      await tester.enterText(nameField, 'world');
      await pumpFrames(tester);
      expect(find.textContaining('Cannot contain'), findsNothing);
    });

    testWidgets('shows a green checkmark when a community name is available', (
      tester,
    ) async {
      availability.onCheck = (_) async => _available;
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester, name: 'Gardening');

      // Nothing shown before the debounce fires.
      expect(
        find.byKey(const ValueKey('create-community-name-available')),
        findsNothing,
      );
      expect(availability.checkedHandles, isEmpty);

      await tester.pump(const Duration(milliseconds: 350));
      await pumpFrames(tester);

      expect(availability.checkedHandles, ['gardening.coves.social']);
      final mark = find.byKey(
        const ValueKey('create-community-name-available'),
      );
      expect(mark, findsOneWidget);
      expect(tester.widget<Icon>(mark).icon, Icons.check);
      expect(
        find.byKey(const ValueKey('create-community-name-taken')),
        findsNothing,
      );
      expect(
        tester.widget<ElevatedButton>(submitButton()).onPressed,
        isNotNull,
      );
    });

    testWidgets('shows a red X and disables Create when the handle is '
        'already taken, by a community or a user', (tester) async {
      availability.onCheck = (handle) async =>
          handle == 'worldnews.coves.social' ? _taken : _available;

      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);
      await tester.pump(const Duration(milliseconds: 350));
      await pumpFrames(tester);

      final takenMark = find.byKey(
        const ValueKey('create-community-name-taken'),
      );
      expect(takenMark, findsOneWidget);
      expect(tester.widget<Icon>(takenMark).icon, Icons.close);
      expect(find.text('That name is already taken.'), findsOneWidget);
      expect(tester.widget<ElevatedButton>(submitButton()).onPressed, isNull);

      // Editing to an available name replaces the X with a checkmark.
      await tester.enterText(find.byType(TextField).first, 'worldnews2');
      await tester.pump(const Duration(milliseconds: 350));
      await pumpFrames(tester);

      expect(takenMark, findsNothing);
      expect(
        find.byKey(const ValueKey('create-community-name-available')),
        findsOneWidget,
      );
      expect(find.text('That name is already taken.'), findsNothing);
      expect(
        tester.widget<ElevatedButton>(submitButton()).onPressed,
        isNotNull,
      );
    });

    testWidgets('ignores a stale availability verdict after the name changes', (
      tester,
    ) async {
      final firstLookup = Completer<HandleAvailabilityResult>();
      availability.onCheck = (handle) => handle == 'first.coves.social'
          ? firstLookup.future
          : Future.value(_available);

      await pumpApp(tester, initialLocation: '/communities/create');
      final nameField = find.byType(TextField).first;
      await tester.enterText(nameField, 'first');
      await tester.pump(const Duration(milliseconds: 350));

      await tester.enterText(nameField, 'second');
      await tester.pump(const Duration(milliseconds: 350));
      await pumpFrames(tester);
      expect(
        find.byKey(const ValueKey('create-community-name-available')),
        findsOneWidget,
      );

      // The stale lookup for 'first' resolves as taken; it must not overwrite
      // 'second'.
      firstLookup.complete(_taken);
      await pumpFrames(tester);

      expect(
        find.byKey(const ValueKey('create-community-name-available')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('create-community-name-taken')),
        findsNothing,
      );
    });

    testWidgets('an unavailable verdict other than taken shows no '
        'indicator', (tester) async {
      availability.onCheck = (_) async =>
          const HandleAvailabilityResult(available: false, reason: 'invalid');

      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);
      await tester.pump(const Duration(milliseconds: 350));
      await pumpFrames(tester);

      expect(availability.checkedHandles, ['worldnews.coves.social']);
      expect(
        find.byKey(const ValueKey('create-community-name-available')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('create-community-name-taken')),
        findsNothing,
      );
    });

    testWidgets('a case or whitespace edit keeps a taken verdict without a '
        'new lookup', (tester) async {
      availability.onCheck = (_) async => _taken;

      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);
      await tester.pump(const Duration(milliseconds: 350));
      await pumpFrames(tester);
      expect(availability.checkedHandles, ['worldnews.coves.social']);
      availability.checkedHandles.clear();

      final nameField = find.byType(TextField).first;
      for (final variant in ['worldnews ', 'WorldNews']) {
        await tester.enterText(nameField, variant);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('create-community-name-taken')),
          findsOneWidget,
        );
        expect(find.text('That name is already taken.'), findsOneWidget);
        expect(tester.widget<ElevatedButton>(submitButton()).onPressed, isNull);
      }

      await tester.pump(const Duration(milliseconds: 350));
      await pumpFrames(tester);
      expect(availability.checkedHandles, isEmpty);
      expect(
        find.byKey(const ValueKey('create-community-name-taken')),
        findsOneWidget,
      );
    });

    for (final (name, message) in [
      (
        '-world',
        'Name must use letters, numbers, and hyphens only '
            '(stored lowercase)',
      ),
      (
        'world-',
        'Name must use letters, numbers, and hyphens only '
            '(stored lowercase)',
      ),
      ('c-sharp', 'Name cannot start with "c-"'),
    ]) {
      testWidgets('"$name" shows its rule error once typing pauses, without '
          'a lookup', (tester) async {
        await pumpApp(tester, initialLocation: '/communities/create');
        await tester.enterText(find.byType(TextField).first, name);
        await tester.pump();
        expect(find.text(message), findsNothing);

        await tester.pump(const Duration(milliseconds: 350));
        await pumpFrames(tester);

        expect(find.text(message), findsOneWidget);
        expect(availability.checkedHandles, isEmpty);
      });
    }

    testWidgets('availability lookup errors stay silent and allow submit', (
      tester,
    ) async {
      availability.onCheck = (_) => Future.error(NetworkException('Offline'));

      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);
      await tester.pump(const Duration(milliseconds: 350));
      await pumpFrames(tester);

      expect(
        find.byKey(const ValueKey('create-community-name-available')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('create-community-name-taken')),
        findsNothing,
      );
      expect(
        tester.widget<ElevatedButton>(submitButton()).onPressed,
        isNotNull,
      );
    });
  });

  group('CreateCommunityScreen creation allowance', () {
    const limitNotice =
        "You've reached the limit of 4 new communities per week. "
        'You can create another on Sun, Dec 13 at 3:04 PM.';
    const limitFormError =
        "You've reached the limit on communities you can create.";
    // Sent as a UTC instant, as the wire carries it; the screen must show
    // it in local time.
    final nextAvailableAt = DateTime(2026, 12, 13, 15, 4).toUtc();
    final exhausted = CommunityCreationAllowance(
      canCreate: true,
      limit: 4,
      remaining: 0,
      nextAvailableAt: nextAvailableAt,
    );

    setUp(() {
      stubAuthority(const ViewerAuthority(instanceAdmin: false));
    });

    void stubCreate(Future<CreateCommunityResponse> Function() answer) {
      when(
        api.createCommunity(
          name: anyNamed('name'),
          displayName: anyNamed('displayName'),
          description: anyNamed('description'),
        ),
      ).thenAnswer((_) => answer());
    }

    void stubAllowanceSequence(
      List<Future<CommunityCreationAllowance> Function()> answers,
    ) {
      var call = 0;
      when(api.getCreationAllowance()).thenAnswer((_) {
        final answer =
            answers[call < answers.length ? call : answers.length - 1];
        call++;
        return answer();
      });
    }

    bool createEnabled(WidgetTester tester) =>
        tester.widget<ElevatedButton>(submitButton()).onPressed != null;

    Finder anyAllowanceText() => find.byWidgetPredicate((widget) {
      final text = widget is Text
          ? (widget.data ?? widget.textSpan?.toPlainText())
          : widget is RichText
          ? widget.text.toPlainText()
          : null;
      return text != null &&
          (text.contains('more communit') ||
              text.contains('this week') ||
              text.contains('new communities per week'));
    });

    for (final row in [
      (remaining: 3, expected: 'You can create 3 more communities this week.'),
      (remaining: 1, expected: 'You can create 1 more community this week.'),
    ]) {
      testWidgets('remaining ${row.remaining} shows "${row.expected}" and '
          'keeps Create enabled', (tester) async {
        when(api.getCreationAllowance()).thenAnswer(
          (_) async => CommunityCreationAllowance(
            canCreate: true,
            limit: 4,
            remaining: row.remaining,
            nextAvailableAt: nextAvailableAt,
          ),
        );
        await pumpApp(tester, initialLocation: '/communities/create');
        await fillForm(tester);

        expect(find.text(row.expected), findsOneWidget);
        expect(createEnabled(tester), isTrue);
      });
    }

    testWidgets('remaining 0 shows the limit notice with the local date, '
        'disables Create and keeps the draft editable', (tester) async {
      when(api.getCreationAllowance()).thenAnswer((_) async => exhausted);
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);

      expect(find.text(limitNotice), findsOneWidget);
      expect(createEnabled(tester), isFalse);

      final nameField = find.byType(TextField).first;
      expect(tester.widget<TextField>(nameField).enabled, isNot(isFalse));
      await tester.enterText(nameField, 'worldnews2');
      await tester.pump();
      expect(
        tester.widget<TextField>(nameField).controller?.text,
        'worldnews2',
      );
    });

    testWidgets('remaining 0 without a date shows only the first sentence '
        'and disables Create', (tester) async {
      when(api.getCreationAllowance()).thenAnswer(
        (_) async => const CommunityCreationAllowance(
          canCreate: true,
          limit: 4,
          remaining: 0,
        ),
      );
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);

      expect(
        find.text("You've reached the limit of 4 new communities per week."),
        findsOneWidget,
      );
      expect(find.textContaining('You can create another'), findsNothing);
      expect(createEnabled(tester), isFalse);
    });

    for (final row in <({String label, void Function() stub})>[
      (
        label: 'canCreate true without limit fields',
        stub: () => when(api.getCreationAllowance()).thenAnswer(
          (_) async => const CommunityCreationAllowance(canCreate: true),
        ),
      ),
      (
        label: 'canCreate false without limit fields',
        stub: () => when(api.getCreationAllowance()).thenAnswer(
          (_) async => const CommunityCreationAllowance(canCreate: false),
        ),
      ),
      (
        label: 'a fetch that throws synchronously',
        stub: () =>
            when(api.getCreationAllowance())
                .thenThrow(NetworkException('Offline')),
      ),
      (
        label: 'a fetch that fails',
        stub: () =>
            when(api.getCreationAllowance())
                .thenAnswer((_) async => throw NetworkException('Offline')),
      ),
    ]) {
      testWidgets('${row.label} requests the allowance once and shows nothing '
          'extra', (tester) async {
        row.stub();
        await pumpApp(tester, initialLocation: '/communities/create');
        await fillForm(tester);

        verify(api.getCreationAllowance()).called(1);
        expect(anyAllowanceText(), findsNothing);
        expect(createEnabled(tester), isTrue);
      });
    }

    testWidgets('a pending allowance fetch does not block the form or a '
        'submit', (tester) async {
      final pending = Completer<CommunityCreationAllowance>();
      when(api.getCreationAllowance()).thenAnswer((_) => pending.future);
      stubCreate(
        () async => const CreateCommunityResponse(
          uri: 'at://$_did/social.coves.community.profile/self',
          cid: 'bafy',
          did: _did,
          handle: 'c-worldnews.coves.social',
        ),
      );
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);

      verify(api.getCreationAllowance()).called(1);
      expect(anyAllowanceText(), findsNothing);
      expect(createEnabled(tester), isTrue);

      await tapSubmit(tester);
      await pumpFrames(tester);
      expect(find.text('COMMUNITY $_did'), findsOneWidget);
    });

    for (final statusCode in [400, 429]) {
      testWidgets('TooManyCommunities ($statusCode) on submit refetches and '
          'shows the limit notice instead of a form error', (tester) async {
        stubAllowanceSequence([
          () async => const CommunityCreationAllowance(canCreate: true),
          () async => exhausted,
        ]);
        stubCreate(
          () async => throw ApiException(
            'Community creation limit reached',
            statusCode: statusCode,
            errorCode: 'TooManyCommunities',
          ),
        );
        await pumpApp(tester, initialLocation: '/communities/create');
        await fillForm(tester);
        await tapSubmit(tester);
        await pumpFrames(tester);

        expect(find.text(limitNotice), findsOneWidget);
        expect(find.text(limitFormError), findsNothing);
        expect(createEnabled(tester), isFalse);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller
              ?.text,
          'worldnews',
        );
      });
    }

    for (final row
        in <
          ({
            String label,
            Future<CommunityCreationAllowance> Function() refetch,
          })
        >[
          (
            label: 'the refetch fails',
            refetch: () async => throw NetworkException('Offline'),
          ),
          (
            label: 'the refetch has no limit',
            refetch: () async =>
                const CommunityCreationAllowance(canCreate: true, remaining: 0),
          ),
        ]) {
      testWidgets('TooManyCommunities falls back to the form error when '
          '${row.label}', (tester) async {
        stubAllowanceSequence([
          () async => const CommunityCreationAllowance(canCreate: true),
          row.refetch,
        ]);
        stubCreate(
          () async => throw ApiException(
            'Community creation limit reached',
            statusCode: 429,
            errorCode: 'TooManyCommunities',
          ),
        );
        await pumpApp(tester, initialLocation: '/communities/create');
        await fillForm(tester);
        await tapSubmit(tester);
        await pumpFrames(tester);

        verify(api.getCreationAllowance()).called(2);
        expect(find.text(limitFormError), findsOneWidget);
        expect(anyAllowanceText(), findsNothing);
        expect(createEnabled(tester), isTrue);
      });
    }

    // The refetch is only a hint: unless it confirms the limit is used up,
    // the earlier allowance is stale and the server's refusal stands.
    final openingWithRoom = CommunityCreationAllowance(
      canCreate: true,
      limit: 4,
      remaining: 3,
      nextAvailableAt: nextAvailableAt,
    );

    for (final row
        in <
          ({
            String label,
            Future<CommunityCreationAllowance> Function() refetch,
          })
        >[
          (
            label: 'the refetch fails',
            refetch: () async => throw NetworkException('Offline'),
          ),
          (
            label: 'the refetch still has room',
            refetch: () async => CommunityCreationAllowance(
              canCreate: true,
              limit: 4,
              remaining: 2,
              nextAvailableAt: nextAvailableAt,
            ),
          ),
        ]) {
      testWidgets('TooManyCommunities after an opening allowance with room '
          'clears the allowance line when ${row.label}', (tester) async {
        stubAllowanceSequence([() async => openingWithRoom, row.refetch]);
        stubCreate(
          () async => throw ApiException(
            'Community creation limit reached',
            statusCode: 429,
            errorCode: 'TooManyCommunities',
          ),
        );
        await pumpApp(tester, initialLocation: '/communities/create');
        await fillForm(tester);
        expect(
          find.text('You can create 3 more communities this week.'),
          findsOneWidget,
        );
        await tapSubmit(tester);
        await pumpFrames(tester);

        verify(api.getCreationAllowance()).called(2);
        expect(find.text(limitFormError), findsOneWidget);
        expect(find.textContaining('more communit'), findsNothing);
        expect(anyAllowanceText(), findsNothing);
        expect(createEnabled(tester), isTrue);
      });
    }

    testWidgets('TooManyCommunities does not lock the form while the refetch '
        'is pending', (tester) async {
      final refetch = Completer<CommunityCreationAllowance>();
      stubAllowanceSequence([
        () async => openingWithRoom,
        () => refetch.future,
      ]);
      stubCreate(
        () async => throw ApiException(
          'Community creation limit reached',
          statusCode: 429,
          errorCode: 'TooManyCommunities',
        ),
      );
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Create community'));
      await pumpFrames(tester);
      await fillForm(tester);
      await tapSubmit(tester);
      await pumpFrames(tester);

      // The refetch is still pending here.
      verify(api.getCreationAllowance()).called(2);
      expect(find.text(limitFormError), findsOneWidget);
      for (final field in tester.widgetList<TextField>(
        find.byType(TextField),
      )) {
        expect(field.enabled, isNot(isFalse));
      }
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('Back'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNotNull,
      );
      final popScope = tester.widget<PopScope>(
        find
            .descendant(
              of: find.byType(CreateCommunityScreen),
              matching: find.byWidgetPredicate((widget) => widget is PopScope),
            )
            .first,
      );
      expect(popScope.canPop, isTrue);

      refetch.complete(exhausted);
      await pumpFrames(tester);

      expect(find.text(limitNotice), findsOneWidget);
      expect(find.text(limitFormError), findsNothing);
      expect(createEnabled(tester), isFalse);
    });

    testWidgets('a limit of 1 is worded in the singular', (tester) async {
      when(api.getCreationAllowance()).thenAnswer(
        (_) async => const CommunityCreationAllowance(
          canCreate: true,
          limit: 1,
          remaining: 0,
        ),
      );
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);

      expect(
        find.textContaining('the limit of 1 new community per week'),
        findsOneWidget,
      );
      expect(find.textContaining('1 new communities'), findsNothing);
      expect(createEnabled(tester), isFalse);
    });

    testWidgets('a 429 with another error code keeps the form error and does '
        'not refetch', (tester) async {
      final rateLimited = ApiException(
        'Too many requests',
        statusCode: 429,
        errorCode: 'RateLimitExceeded',
      );
      stubCreate(() async => throw rateLimited);
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);
      await tapSubmit(tester);
      await pumpFrames(tester);

      verify(api.getCreationAllowance()).called(1);
      expect(
        find.text(ErrorMessage.createCommunity(rateLimited)),
        findsOneWidget,
      );
      expect(anyAllowanceText(), findsNothing);
    });

    testWidgets('a stale opening fetch landing after the refetch does not '
        'replace the limit notice', (tester) async {
      final opening = Completer<CommunityCreationAllowance>();
      stubAllowanceSequence([() => opening.future, () async => exhausted]);
      stubCreate(
        () async => throw ApiException(
          'Community creation limit reached',
          statusCode: 400,
          errorCode: 'TooManyCommunities',
        ),
      );
      await pumpApp(tester, initialLocation: '/communities/create');
      await fillForm(tester);
      await tapSubmit(tester);
      await pumpFrames(tester);

      opening.complete(
        CommunityCreationAllowance(
          canCreate: true,
          limit: 4,
          remaining: 1,
          nextAvailableAt: nextAvailableAt,
        ),
      );
      await pumpFrames(tester);

      expect(find.text(limitNotice), findsOneWidget);
      expect(
        find.text('You can create 1 more community this week.'),
        findsNothing,
      );
      expect(createEnabled(tester), isFalse);
    });
  });
}
