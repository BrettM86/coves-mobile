import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/widgets/status_bar_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('status bar overlay passes taps through the top inset', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.padding = const FakeViewPadding(top: 32);
    addTearDown(tester.view.resetPadding);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Stack(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              child: const SizedBox.expand(),
            ),
            const StatusBarOverlay(color: Colors.transparent),
          ],
        ),
      ),
    );

    const point = Offset(80, 16);
    expect(
      tester.getRect(find.byType(StatusBarOverlay)).contains(point),
      isTrue,
    );
    await tester.tapAt(point);
    expect(taps, 1);
  });
}
