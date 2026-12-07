import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/first_sign_in_provider.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import 'test_mocks.dart';

/// The app-wide first-sign-in provider, as main.dart registers it beside
/// the Bluesky import offer provider. Reads the [ViewerAuthorityProvider]
/// registered above it for the session key.
///
/// Lazy: it is created, and checks, only once something reads it (the
/// shell does), so a harness that never mounts the shell makes no
/// `getFirstSignIn` call.
SingleChildWidget firstSignInRegistration({
  required AuthProvider auth,
  required CovesApiService apiService,
}) => ChangeNotifierProvider<FirstSignInProvider>(
  create: (context) {
    final authority = context.read<ViewerAuthorityProvider>();
    return FirstSignInProvider(
      apiService: apiService,
      authProvider: auth,
      sessionKeyOf: () => authority.sessionKey,
    );
  },
);

/// Answers the first-sign-in check with "don't show" for an account that is
/// not Coves-hosted, so neither the flow nor the verify-email banner
/// appears over the shell.
void stubNoFirstSignIn(MockCovesApiService api) {
  when(api.getFirstSignIn()).thenAnswer((_) async => false);
  when(api.getVerifiedMethods()).thenAnswer((_) async => null);
  when(api.dismissFirstSignIn()).thenAnswer((_) async {});
}

/// Finds the widget carrying `Key(name)`.
Finder byKeyName(String name) => find.byKey(Key(name));

Finder get firstSignInScreen => byKeyName('first-sign-in-screen');
Finder get firstSignInProfileStep => byKeyName('first-sign-in-profile-step');
Finder get emailCodeField => byKeyName('email-verification-code-field');
Finder get verifyEmailBanner => byKeyName('verify-email-banner');
Finder get verifyEmailScreen => byKeyName('verify-email-screen');

/// The text currently in the field carrying [key] (a TextField or
/// TextFormField, found through its EditableText).
String fieldText(WidgetTester tester, Finder key) => tester
    .widget<EditableText>(
      find.descendant(
        of: key,
        matching: find.byType(EditableText),
        matchRoot: true,
      ),
    )
    .controller
    .text;
