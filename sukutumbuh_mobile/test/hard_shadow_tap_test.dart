import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';

Widget buildButtonApp(VoidCallback onPressed, {bool reduceMotion = false}) {
  return MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: MaterialApp(
      home: Scaffold(
        body: Center(
          child: AppButton(label: 'Tekan', onPressed: onPressed),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
      'Sekali ketuk saat animasi tekan berjalan memicu onPressed tepat satu kali '
      'tanpa mengganti element tombol', (tester) async {
    var calls = 0;
    await tester.pumpWidget(buildButtonApp(() => calls++));

    final button = find.byType(FilledButton);
    final elementBefore = tester.element(button);
    final gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));

    expect(tester.element(button), same(elementBefore));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('Ketukan cepat beruntun: tiap ketuk memicu onPressed tepat satu kali',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(buildButtonApp(() => calls++));

    final button = find.byType(FilledButton);
    final center = tester.getCenter(button);
    for (var i = 0; i < 3; i++) {
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();

    expect(calls, 3);
  });

  testWidgets('Geser melebihi slop membatalkan ketuk, lalu ketuk berikutnya tetap bekerja',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(buildButtonApp(() => calls++));

    final button = find.byType(FilledButton);
    final gesture = await tester.startGesture(tester.getCenter(button));
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(calls, 0);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('Reduce motion aktif: sekali ketuk langsung memicu onPressed',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(buildButtonApp(() => calls++, reduceMotion: true));

    final button = find.byType(FilledButton);
    final gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.up();
    await tester.pump();

    expect(calls, 1);
  });
}
