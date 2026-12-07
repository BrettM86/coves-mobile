// A profile opened by link (/profile/:actor) can be the only route on the
// stack. Its back arrow and system Back must then land on the home feed
// instead of doing nothing (or exiting the app); when something is below,
// back still pops to it. The shell's own profile tab (no actor) installs no
// back handling of its own.

import 'dart:async';

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/screens/home/profile_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/widgets/icons/back_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';
import '../test_helpers/test_mocks.dart';

const String myDid = 'did:plc:me';
const String myHandle = 'me.coves.test';
const String otherDid = 'did:plc:other';
const String otherHandle = 'other.coves.test';

class _Placeholder extends StatelessWidget {
  const _Placeholder(this.label);
  final String label;
  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: Text(label)));
}

/// The screen below a pushed profile, with state of its own that must
/// survive the profile being popped.
class _StatefulOrigin extends StatefulWidget {
  const _StatefulOrigin();
  @override
  State<_StatefulOrigin> createState() => _StatefulOriginState();
}

class _StatefulOriginState extends State<_StatefulOrigin> {
  int _taps = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () => setState(() => _taps++),
        child: Text('ORIGIN TAPS $_taps'),
      ),
    ),
  );
}

enum _Back { arrow, system }

enum _ProfileState { loading, error, loaded }

/// Stubs the API so the profile screen sits in [state]: loading never
/// answers, error throws, loaded answers with a profile and no posts.
MockCovesApiService _api(_ProfileState state) {
  final api = MockCovesApiService();
  when(api.getViewerAuthority())
      .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
  when(api.getProfile(actor: anyNamed('actor'))).thenAnswer((invocation) {
    switch (state) {
      case _ProfileState.loading:
        return Completer<UserProfile>().future;
      case _ProfileState.error:
        return Future<UserProfile>.error(
          ApiException('Profile unavailable', statusCode: 500),
        );
      case _ProfileState.loaded:
        final actor = invocation.namedArguments[#actor] as String;
        return Future.value(
          UserProfile(
            did: actor,
            handle: actor == myDid ? myHandle : otherHandle,
          ),
        );
    }
  });
  when(
    api.getAuthorPosts(
      actor: anyNamed('actor'),
      filter: anyNamed('filter'),
      community: anyNamed('community'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
    ),
  ).thenAnswer((_) async => TimelineResponse(feed: const []));
  return api;
}

Future<void> _usePhoneLayout(WidgetTester tester) async {
  tester.view.physicalSize = const Size(540, 960);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Pumps the /profile/:actor route, either opened by link (sole route) or
/// pushed on top of a stateful `/origin` whose counter was tapped once.
Future<GoRouter> _pumpProfileRoute(
  WidgetTester tester, {
  required bool pushedOverOrigin,
  required _ProfileState state,
}) async {
  await _usePhoneLayout(tester);
  final auth = FakeAuthProvider(signedInDid: myDid, signedInHandle: myHandle);
  addTearDown(auth.dispose);
  final api = _api(state);

  final router = GoRouter(
    initialLocation: pushedOverOrigin ? '/origin' : '/profile/$otherDid',
    routes: [
      GoRoute(
        path: '/feed',
        builder: (_, _) => const _Placeholder('FEED PLACEHOLDER'),
      ),
      GoRoute(path: '/origin', builder: (_, _) => const _StatefulOrigin()),
      // Mirrors lib/main.dart's /profile/:actor route.
      GoRoute(
        path: '/profile/:actor',
        builder: (context, state) {
          final actor = state.pathParameters['actor']!;
          return ProfileScreen(actor: actor);
        },
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: profileScreenProviders(
        auth: auth,
        apiService: api,
        commentService: MockCommentService(),
      ),
      child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
    ),
  );
  await tester.pump();

  if (pushedOverOrigin) {
    await tester.tap(find.text('ORIGIN TAPS 0'));
    await tester.pump();
    expect(find.text('ORIGIN TAPS 1'), findsOneWidget);
    unawaited(router.push('/profile/$otherDid'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
  // Let the profile answer (or fail) land; the loading spinner never
  // settles, so pump a bounded number of frames.
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));

  expect(find.byType(ProfileScreen), findsOneWidget);
  if (state == _ProfileState.loaded) {
    // The loaded collapsing header, not the loading/error app bar.
    expect(find.byType(SliverAppBar), findsOneWidget);
    expect(find.text('Failed to load profile'), findsNothing);
  } else if (state == _ProfileState.error) {
    expect(find.text('Failed to load profile'), findsOneWidget);
  } else {
    expect(find.byType(SliverAppBar), findsNothing);
    expect(find.text('Failed to load profile'), findsNothing);
  }
  return router;
}

void main() {
  for (final state in _ProfileState.values) {
    for (final back in _Back.values) {
      for (final pushed in [false, true]) {
        final where = pushed ? 'pushed over /origin' : 'sole route';
        final expectedPath = pushed ? '/origin' : '/feed';
        final expectedText = pushed ? 'ORIGIN TAPS 1' : 'FEED PLACEHOLDER';
        testWidgets(
          'profile back navigation: ${state.name}, $where, ${back.name} '
          '-> $expectedPath',
          (tester) async {
            final router = await _pumpProfileRoute(
              tester,
              pushedOverOrigin: pushed,
              state: state,
            );

            if (back == _Back.arrow) {
              await tester.tap(find.byType(BackIcon));
            } else {
              await tester.binding.handlePopRoute();
            }
            await tester.pump();
            await tester.pump(const Duration(seconds: 1));

            expect(
              router.routerDelegate.currentConfiguration.uri.path,
              expectedPath,
            );
            expect(find.text(expectedText), findsOneWidget);
            // The profile left the stack: not merely covered by a pushed
            // route, which would bring it back on the next Back.
            expect(
              find.byType(ProfileScreen, skipOffstage: false),
              findsNothing,
            );
            expect(router.canPop(), isFalse);
          },
        );
      }
    }
  }

  testWidgets(
    'sole-route profile: system Back after a sheet closes still goes to '
    '/feed even if the profile rebuilt while the sheet was open',
    (tester) async {
      final router = await _pumpProfileRoute(
        tester,
        pushedOverOrigin: false,
        state: _ProfileState.loaded,
      );

      final profileElement = tester.element(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_ProfileView',
        ),
      ) as StatefulElement;
      unawaited(
        showModalBottomSheet<void>(
          context: profileElement,
          builder: (_) => const Text('SHEET'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('SHEET'), findsOneWidget);

      // Rebuild the profile while the sheet sits above it, as a provider
      // notification would.
      profileElement.markNeedsBuild();
      await tester.pump();

      // Close the sheet through its own context so this test does not
      // rebuild the profile itself.
      Navigator.of(tester.element(find.text('SHEET'))).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('SHEET'), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(router.routerDelegate.currentConfiguration.uri.path, '/feed');
      expect(find.text('FEED PLACEHOLDER'), findsOneWidget);
      expect(find.byType(ProfileScreen, skipOffstage: false), findsNothing);
    },
  );

  testWidgets('the shell profile tab (no actor) installs no PopScope', (
    tester,
  ) async {
    await _usePhoneLayout(tester);
    final auth = FakeAuthProvider(signedInDid: myDid, signedInHandle: myHandle);
    addTearDown(auth.dispose);
    final api = _api(_ProfileState.loaded);

    await tester.pumpWidget(
      MultiProvider(
        providers: profileScreenProviders(
          auth: auth,
          apiService: api,
          commentService: MockCommentService(),
        ),
        child: MaterialApp(theme: AppTheme.dark, home: const ProfileScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.text('@$myHandle'), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(ProfileScreen),
        matching: find.byWidgetPredicate((w) => w is PopScope),
      ),
      findsNothing,
    );
  });
}
