import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/screens/auth/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../test_helpers/fake_providers.dart';

void main() {
  testWidgets('the handle field asks the password manager for the saved '
      'username', (tester) async {
    final auth = FakeAuthProvider();
    final router = GoRouter(
      initialLocation: '/login',
      routes: [GoRoute(path: '/login', builder: (_, _) => const LoginScreen())],
    );
    addTearDown(() {
      router.dispose();
      auth.dispose();
    });
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.autofillHints, [AutofillHints.username]);
  });
}
