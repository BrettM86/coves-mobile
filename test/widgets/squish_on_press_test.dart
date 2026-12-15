import 'package:coves_flutter/widgets/squish_on_press.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const targetKey = Key('target');

  Widget harness({bool disableAnimations = false, VoidCallback? onTap}) {
    return MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SquishOnPress(
            child: GestureDetector(
              onTap: onTap,
              child: const ColoredBox(
                color: Color(0xFF000000),
                child: SizedBox(key: targetKey, width: 40, height: 40),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Drawn scale of the target: its on-screen width over its 40px layout width.
  double drawnScale(WidgetTester tester) {
    final box = tester.renderObject<RenderBox>(find.byKey(targetKey));
    final topLeft = box.localToGlobal(Offset.zero);
    final topRight = box.localToGlobal(const Offset(40, 0));
    return (topRight.dx - topLeft.dx) / 40;
  }

  Widget subtleControl({bool enabled = true}) => SquishOnPress.subtle(
    enabled: enabled,
    child: const ColoredBox(
      color: Color(0xFF000000),
      child: SizedBox(key: targetKey, width: 40, height: 40),
    ),
  );

  testWidgets('disabled subtle controls stay full size while held', (
    tester,
  ) async {
    await tester.pumpWidget(Center(child: subtleControl(enabled: false)));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(targetKey)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(drawnScale(tester), 1.0);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'disabling a held subtle control restores full size immediately',
    (tester) async {
      await tester.pumpWidget(Center(child: subtleControl()));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(targetKey)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(drawnScale(tester), closeTo(0.97, 0.001));

      await tester.pumpWidget(Center(child: subtleControl(enabled: false)));
      expect(drawnScale(tester), 1.0);
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(drawnScale(tester), 1.0);
    },
  );

  testWidgets('subtle press releases as a drag scrolls before lift', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SingleChildScrollView(
          child: Column(
            children: [
              const SizedBox(height: 200),
              subtleControl(),
              const SizedBox(height: 1200),
            ],
          ),
        ),
      ),
    );
    final target = find.byKey(targetKey);
    final start = tester.getCenter(target);
    final gesture = await tester.startGesture(start);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(drawnScale(tester), closeTo(0.97, 0.001));

    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.getCenter(target).dy, lessThan(start.dy));
    expect(drawnScale(tester), 1.0);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('subtle controls compress in 90ms and return in 150ms', (
    tester,
  ) async {
    await tester.pumpWidget(Center(child: subtleControl()));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(targetKey)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    expect(drawnScale(tester), inExclusiveRange(0.97, 1.0));
    await tester.pump(const Duration(milliseconds: 45));
    expect(drawnScale(tester), closeTo(0.97, 0.001));

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(drawnScale(tester), inExclusiveRange(0.97, 1.0));
    await tester.pump(const Duration(milliseconds: 75));
    expect(drawnScale(tester), 1.0);
  });

  testWidgets('shrinks while held, overshoots on release, settles at full '
      'size, and the tap still lands', (tester) async {
    var taps = 0;
    await tester.pumpWidget(harness(onTap: () => taps++));
    expect(drawnScale(tester), 1.0);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(targetKey)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(drawnScale(tester), closeTo(0.88, 0.001));

    await gesture.up();
    var largest = 0.0;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final scale = drawnScale(tester);
      if (scale > largest) {
        largest = scale;
      }
    }
    expect(largest, greaterThan(1.005));
    expect(largest, lessThan(1.02));

    await tester.pumpAndSettle();
    expect(drawnScale(tester), 1.0);
    expect(taps, 1);
  });

  testWidgets('a quick tap starts returning from its current scale on lift', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(targetKey)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    final scaleAtLift = drawnScale(tester);
    expect(scaleAtLift, inExclusiveRange(0.88, 1.0));

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(drawnScale(tester), greaterThan(scaleAtLift));
    await tester.pumpAndSettle();
    expect(drawnScale(tester), 1.0);
  });

  testWidgets('a tap near the full-size edge lands while the target is '
      'drawn shrunken', (tester) async {
    var taps = 0;
    await tester.pumpWidget(harness(onTap: () => taps++));
    final center = tester.getCenter(find.byKey(targetKey));
    final first = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await first.up();
    await tester.pump(const Duration(milliseconds: 16));
    expect(drawnScale(tester), lessThan(0.95));

    // 19px from the centre: inside the 40px box, outside the shrunken one.
    await tester.tapAt(center + const Offset(19, 0));
    await tester.pumpAndSettle();
    expect(taps, 2);
  });

  testWidgets('with two fingers down, lifting one keeps it pressed', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    final center = tester.getCenter(find.byKey(targetKey));
    final first = await tester.startGesture(center, pointer: 1);
    final second = await tester.startGesture(center, pointer: 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await first.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(drawnScale(tester), closeTo(0.88, 0.001));
    await second.up();
    await tester.pumpAndSettle();
    expect(drawnScale(tester), 1.0);
  });

  testWidgets('a cancelled press springs back and later presses still '
      'release', (tester) async {
    await tester.pumpWidget(harness());
    final center = tester.getCenter(find.byKey(targetKey));
    final cancelled = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(drawnScale(tester), 1.0);

    final next = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(drawnScale(tester), closeTo(0.88, 0.001));
    await next.up();
    await tester.pumpAndSettle();
    expect(drawnScale(tester), 1.0);
  });

  testWidgets('reduced motion: no scaling on press', (tester) async {
    await tester.pumpWidget(harness(disableAnimations: true));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(targetKey)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(drawnScale(tester), 1.0);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('turning on reduced motion mid-press restores full size and '
      'skips the spring', (tester) async {
    await tester.pumpWidget(harness());
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(targetKey)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(drawnScale(tester), closeTo(0.88, 0.001));

    await tester.pumpWidget(harness(disableAnimations: true));
    expect(drawnScale(tester), 1.0);

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(drawnScale(tester), 1.0);
    await tester.pumpAndSettle();
  });
}
