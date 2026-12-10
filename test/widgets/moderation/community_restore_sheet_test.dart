import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/providers/viewer_authority_provider.dart';
import 'package:coves_flutter/widgets/moderation/community_restore_sheet.dart';
import 'package:coves_flutter/widgets/moderation/moderation_action_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test_helpers/fake_providers.dart';

void main() {
  testWidgets('an unexpected failure is reported without the account in '
      'the title', (tester) async {
    // Signed out, so the session never changes under this test.
    final apiService = tokenlessApiService();
    final auth = FakeAuthProvider();
    final authority = ViewerAuthorityProvider(
      apiService: apiService,
      authProvider: auth,
    );
    addTearDown(() {
      authority.dispose();
      auth.dispose();
      apiService.dispose();
    });
    final reported = <FlutterErrorDetails>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = reported.add;
    addTearDown(() => FlutterError.onError = previousOnError);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: CommunityRestoreSheet.confirmation(
            authority: authority,
            title: 'Remove @alice.test (did:plc:secret) as a moderator?',
            body: null,
            confirmLabel: 'Remove',
            failureMessage: "Couldn't remove this moderator. Try again.",
            onSubmit: () async => throw StateError('unexpected'),
            onResult: (_) async => const ModerationSheetDecision(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    FlutterError.onError = previousOnError;

    expect(reported, hasLength(1));
    final details = reported.single;
    expect(details.exception, isA<StateError>());
    final context = details.context!.toDescription();
    for (final marker in ['alice.test', 'did:plc:secret']) {
      expect(context, isNot(contains(marker)));
      expect(details.toString(), isNot(contains(marker)));
    }
    expect(
      find.text("Couldn't remove this moderator. Try again."),
      findsOneWidget,
    );
  });
}
