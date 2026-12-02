import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/community_subscription_provider.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/screens/community/create_community_screen.dart';
import 'package:coves_flutter/screens/home/communities_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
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

void main() {
  late MockCovesApiService api;
  late FakeAuthProvider auth;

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
  });

  tearDown(() => auth.dispose());

  void stubAuthority(ViewerAuthority authority) {
    when(api.getViewerAuthority()).thenAnswer((_) async => authority);
  }

  Future<ViewerAuthorityProvider> pumpApp(
    WidgetTester tester, {
    String initialLocation = '/',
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
          builder: (_, _) => const CreateCommunityScreen(),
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
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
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
      handle: 'c-worldnews.example.org',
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
    });
  });
}
