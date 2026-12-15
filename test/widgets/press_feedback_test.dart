import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/widgets/community_list_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/press_feedback.dart';

void main() {
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    for (final (control, overlay) in [
      ('Switch', theme.switchTheme.overlayColor),
      ('Radio', theme.radioTheme.overlayColor),
    ]) {
      test('${theme.brightness} $control suppresses only the press halo', () {
        expect(overlay?.resolve({WidgetState.pressed})?.a, 0.0);
        expect(overlay?.resolve({WidgetState.focused}), isNull);
        expect(overlay?.resolve({WidgetState.hovered}), isNull);
      });
    }

    testWidgets(
      '${theme.brightness} app bar icon has no press halo or ripple',
      (tester) async {
        final action = IconButton(
          onPressed: () {},
          icon: const Icon(Icons.close),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(appBar: AppBar(actions: [action])),
          ),
        );
        await expectPressFeedback(tester, find.byWidget(action), tinted: false);
      },
    );

    final cases = [
      (
        Card(
          child: InkWell(onTap: () {}, child: const Text('Card')),
        ),
        false,
      ),
      (IconButton(onPressed: () {}, icon: const Icon(Icons.close)), false),
      (FilledButton(onPressed: () {}, child: const Text('Save')), true),
      (
        CommunityListTile(
          community: CommunityView(did: 'did:plc:games', name: 'Games'),
          onTap: () {},
        ),
        true,
      ),
    ];
    for (final (widget, tinted) in cases) {
      testWidgets(
        '${theme.brightness} ${widget.runtimeType} no ripple, tint=$tinted',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(body: Center(child: widget)),
            ),
          );
          await expectPressFeedback(
            tester,
            find.byWidget(widget),
            tinted: tinted,
          );
        },
      );
    }
  }
}
