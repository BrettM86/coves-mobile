import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/screens/home/create_post_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../test_helpers/create_post_harness.dart' as create_post;
import '../test_helpers/reply_screen_harness.dart';
import '../test_helpers/semantics_helpers.dart';
import 'a11y_helpers.dart';

void usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  group('B14 reply composer', () {
    late ReplyScreenHarness harness;
    late List<String> submitted;

    setUp(() {
      harness = ReplyScreenHarness();
      submitted = [];
    });

    tearDown(() => harness.dispose());

    Future<void> pumpReply(WidgetTester tester) async {
      usePhoneViewport(tester);
      await harness.pumpBase(tester);
      await harness.pushReply(
        tester,
        comment: harness.threadComment(
          'at://did:plc:test/social.coves.community.comment/c1',
        ),
        onSubmit: (content, facets, embed, {required isNsfw}) async =>
            submitted.add(content),
      );
    }

    Finder mention() => find.bySemanticsLabel('Mention user');
    Finder addImage() => find.bySemanticsLabel('Add image');

    testWidgets('Mention user is at least 48x48 and acts', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpReply(tester);

      expect(
        tester.getSemantics(mention()),
        isSemantics(isButton: true, hasTapAction: true),
      );
      expectTapTargetAtLeast48(tester, mention());

      activateBySemantics(tester, mention());
      await tester.pumpAndSettle();
      expect(find.text('Mention feature coming soon!'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 3));
      expect(find.text('Mention feature coming soon!'), findsNothing);

      await tapInsideAddedArea(
        tester,
        mention(),
        oldBounds: Rect.fromCenter(
          center: tester.getCenter(find.byIcon(Icons.alternate_email_rounded)),
          width: 40,
          height: 40,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mention feature coming soon!'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 3));

      handle.dispose();
    });

    testWidgets('Add image is at least 48x48 and opens the source sheet', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpReply(tester);

      expect(
        tester.getSemantics(addImage()),
        isSemantics(isButton: true, hasTapAction: true),
      );
      expectTapTargetAtLeast48(tester, addImage());

      activateBySemantics(tester, addImage());
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsOneWidget);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsNothing);

      await tapInsideAddedArea(
        tester,
        addImage(),
        oldBounds: Rect.fromCenter(
          center: tester.getCenter(find.byIcon(Icons.image_outlined)),
          width: 40,
          height: 40,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Select Image Source'), findsOneWidget);

      handle.dispose();
    });

    testWidgets('passes the labelled tap-target guideline, and the text field '
        'and Send stay exposed and usable', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpReply(tester);

      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      expect(
        tester.getSemantics(find.byType(EditableText)),
        isSemantics(isTextField: true),
      );
      await tester.enterText(find.byType(TextField), 'A reply');
      await tester.pump();
      activateBySemantics(tester, replySendControl);
      await tester.pumpAndSettle();
      expect(submitted, ['A reply']);

      handle.dispose();
    });

    testWidgets('F9 the NSFW switch row does not overflow at 2x text on a '
        '360-wide screen', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await harness.pumpBase(tester);
      await harness.pushReply(
        tester,
        comment: harness.threadComment(
          'at://did:plc:test/social.coves.community.comment/c1',
        ),
        onSubmit: (content, facets, embed, {required isNsfw}) async {},
      );

      final overflows = <String>[];
      for (
        Object? error = tester.takeException();
        error != null;
        error = tester.takeException()
      ) {
        overflows.add(error.toString());
      }
      expect(overflows, isEmpty, reason: 'layout errors while rendering');
      expect(find.text('NSFW'), findsOneWidget);
    });

    testWidgets('guard: tapping outside the text field still dismisses the '
        'keyboard', (tester) async {
      await pumpReply(tester);

      final editable = find.byType(EditableText);
      expect(
        tester.widget<EditableText>(editable).focusNode.hasFocus,
        isTrue,
        reason: 'the reply field autofocuses',
      );

      await tester.tap(
        find.text(
          'Parent comment for '
          'at://did:plc:test/social.coves.community.comment/c1',
        ),
      );
      await tester.pump();
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isFalse);
    });
  });

  testWidgets('B15 create post NSFW switch is announced with its visible '
      'label and toggles', (tester) async {
    final handle = tester.ensureSemantics();
    usePhoneViewport(tester);
    final auth = create_post.FakeAuthProvider();
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const CreatePostScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(Switch));
    await tester.pumpAndSettle();

    final toggle = find.byType(Switch);
    final node = tester.getSemantics(toggle);
    expect(node.label, 'NSFW');
    expect(
      node,
      isSemantics(hasToggledState: true, isToggled: false, hasTapAction: true),
    );
    expect(
      announcedLabels(tester, toggle).where((label) => label.contains('NSFW')),
      ['NSFW'],
      reason: 'the visible label must not be announced as a separate node',
    );

    activateBySemantics(tester, toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(
      tester.getSemantics(toggle),
      isSemantics(hasToggledState: true, isToggled: true),
    );

    handle.dispose();
  });

  testWidgets('B15 create post NSFW switch is at least 48x48 on screen and a '
      'tap near its edge toggles it', (tester) async {
    usePhoneViewport(tester);
    final auth = create_post.FakeAuthProvider();
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const CreatePostScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(Switch));
    await tester.pumpAndSettle();

    final toggle = find.byType(Switch);
    // The on-screen bounds, after any transform the switch sits under.
    final onScreen = tester.getRect(toggle);
    expect(
      onScreen.width >= 48 && onScreen.height >= 48,
      isTrue,
      reason:
          'the on-screen switch must be at least 48x48, found '
          '${onScreen.size}',
    );

    // Old bounds: the Material switch box (60x48) scaled by 0.8.
    await tapInsideAddedArea(
      tester,
      toggle,
      oldBounds: Rect.fromCenter(
        center: tester.getCenter(toggle),
        width: 48,
        height: 38.4,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
  });
}
