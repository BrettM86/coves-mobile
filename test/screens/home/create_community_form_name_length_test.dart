// Acceptance test for the community-name length budget, observed through
// the create form rather than the validator.
//
// The backend mints the handle `<name>.coves.social`, so the handle's
// first label is the name. Coves caps the name at 24 characters, the
// patched PDS's label cap. The literals 24/25 are
// deliberate: deriving them from CommunityNameValidator.maxLength would let
// a wrong constant pass its own regression test.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/screens/home/create_community_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test_helpers/theme_pump.dart';

void main() {
  testWidgets('a 25-character name is rejected with the 24 limit, and a '
      '24-character name is submitted with a 24-character handle label', (
    tester,
  ) async {
    final nameController = TextEditingController();
    final displayNameController = TextEditingController();
    final descriptionController = TextEditingController();
    addTearDown(nameController.dispose);
    addTearDown(displayNameController.dispose);
    addTearDown(descriptionController.dispose);

    var submitCount = 0;

    await pumpUnderAppTheme(
      tester,
      CreateCommunityForm(
        nameController: nameController,
        displayNameController: displayNameController,
        descriptionController: descriptionController,
        createdCommunities: const <CreateCommunityResponse>[],
        isSubmitting: false,
        onSubmit: () => submitCount++,
      ),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(3));
    final nameField = fields.at(0);
    final displayNameField = fields.at(1);
    final descriptionField = fields.at(2);

    // The heading also reads "Create Community"; the button is the one
    // inside an ElevatedButton.
    final createButton = find.widgetWithText(
      ElevatedButton,
      'Create Community',
    );

    Future<void> tapCreate() async {
      await tester.ensureVisible(createButton);
      await tester.pumpAndSettle();
      await tester.tap(createButton);
      await tester.pumpAndSettle();
    }

    await tester.enterText(displayNameField, 'World News');
    await tester.enterText(descriptionField, 'Global news');

    // Given a 25-character name.
    await tester.enterText(nameField, 'a' * 25);
    await tester.pumpAndSettle();
    expect(
      tester.widget<ElevatedButton>(createButton).onPressed,
      isNotNull,
      reason: 'all three fields are filled, so Create must be enabled',
    );

    // When Create is tapped.
    await tapCreate();

    // Then nothing is submitted and the name field names the 24 limit.
    expect(
      submitCount,
      0,
      reason:
          'a 25-character name is a 25-character handle label, '
          'which exceeds the PDS cap of 24',
    );
    expect(
      find.descendant(of: nameField, matching: find.textContaining('24')),
      findsOneWidget,
      reason: 'the rendered name error must state 24 as the limit',
    );

    // Given a 24-character name.
    await tester.enterText(nameField, 'a' * 24);
    await tester.pumpAndSettle();

    // When Create is tapped.
    await tapCreate();

    // Then it is submitted exactly once.
    expect(submitCount, 1);

    // And the previewed handle's first label is exactly the PDS cap of 24.
    final handlePreview = find.byWidgetPredicate(
      (widget) => widget is Text && (widget.data?.startsWith('@') ?? false),
    );
    expect(handlePreview, findsOneWidget);
    final handle = tester.widget<Text>(handlePreview).data!;
    final firstLabel = handle.substring(1).split('.').first;
    expect(firstLabel, 'a' * 24);
  });
}
