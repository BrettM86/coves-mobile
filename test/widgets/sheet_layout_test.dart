import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/constants/default_avatars.dart';
import 'package:coves_flutter/widgets/avatar_preset_picker.dart';
import 'package:coves_flutter/widgets/image_source_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

void main() {
  group('320×568 with 2× text', () {
    Future<BuildContext> pumpScreen(WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: const Scaffold()),
      );
      return tester.element(find.byType(Scaffold));
    }

    testWidgets('avatar grid and actions remain reachable', (tester) async {
      final context = await pumpScreen(tester);
      final result = AvatarPresetPicker.show(
        context,
        initialSlug: 'beach-bucket-and-spade',
        initialTint: defaultAvatarTints.first,
      );
      await tester.pumpAndSettle();
      final anchor = find.byKey(const Key('avatar-preset-anchor'));
      await tester.scrollUntilVisible(anchor, 100);
      await tester.pumpAndSettle();
      expect(anchor.hitTestable(), findsOneWidget);
      await tester.tap(anchor);
      await tester.pumpAndSettle();
      final preview = find.text('Anchor');
      await tester.scrollUntilVisible(preview, -100);
      await tester.pumpAndSettle();
      expect(preview.hitTestable(), findsOneWidget);

      for (final action in ['Use avatar', 'Cancel']) {
        final button = find.text(action);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        expect(button.hitTestable(), findsOneWidget);
      }
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(await result, isNull);
    });

    testWidgets('both image sources remain reachable', (tester) async {
      final context = await pumpScreen(tester);
      final result = ImageSourcePicker.show(context);
      await tester.pumpAndSettle();
      for (final source in ['Choose from Gallery', 'Take a Photo']) {
        final row = find.text(source);
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        expect(row.hitTestable(), findsOneWidget);
      }
      await tester.tap(find.text('Take a Photo'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(await result, ImageSource.camera);
    });
  });

  testWidgets('a scrollable image source sheet dismisses from its handle', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 240);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const Scaffold()),
    );
    final result = ImageSourcePicker.show(
      tester.element(find.byType(Scaffold)),
    );
    await tester.pumpAndSettle();
    final camera = find.text('Take a Photo');
    final scroll = Scrollable.of(tester.element(camera)).position;
    expect(scroll.maxScrollExtent, greaterThan(0));
    await tester.ensureVisible(camera);
    await tester.pumpAndSettle();
    expect(camera.hitTestable(), findsOneWidget);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    final handle = tester.getRect(sheet).topCenter + const Offset(0, 14);
    await tester.dragFrom(handle, const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(await result, isNull);
  });

  for (final avatar in [false, true]) {
    final title = avatar ? 'Choose an avatar' : 'Select Image Source';
    testWidgets('$title has consistent spacing around its handle and title', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: avatar ? AppTheme.dark : AppTheme.light,
          home: const Scaffold(),
        ),
      );
      final context = tester.element(find.byType(Scaffold));
      final result = avatar
          ? AvatarPresetPicker.show(
              context,
              initialSlug: defaultAvatarSlugs.first,
              initialTint: defaultAvatarTints.first,
            )
          : ImageSourcePicker.show(context);
      await tester.pumpAndSettle();

      final sheet = find.byType(BottomSheet);
      final top = tester.getTopLeft(sheet).dy;
      final handles = find
          .descendant(of: sheet, matching: find.byType(DecoratedBox))
          .evaluate()
          .map((element) => element.findRenderObject()! as RenderBox)
          .where((box) => box.size == const Size(40, 4));
      expect(handles, hasLength(1), reason: 'Expected one 40×4 sheet handle');
      final handle = handles.single.localToGlobal(Offset.zero);
      expect(handle.dy - top, 12);
      final heading = tester.getRect(find.text(title));
      expect(heading.top - handle.dy - 4, 16);
      final body = avatar
          ? find
                .ancestor(
                  of: find.text('Background color'),
                  matching: find.byType(DecoratedBox),
                )
                .first
          : find.widgetWithText(ListTile, 'Choose from Gallery');
      expect(tester.getTopLeft(body).dy - heading.bottom, 16);
      final style = tester
          .renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(title),
              matching: find.byType(RichText),
            ),
          )
          .text
          .style!;
      expect(style.fontSize, 20);
      expect(style.fontWeight, FontWeight.w600);

      await tester.dragFrom(handle + const Offset(20, 2), const Offset(0, 550));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(await result, isNull);
    });
  }
}
