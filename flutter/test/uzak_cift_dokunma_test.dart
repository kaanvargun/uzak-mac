import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

// The recognizers of the remote screen as set up for the Uzak phone/tablet touch mode.
Future<List<String>> _kur(WidgetTester tester, {bool uzak = true}) async {
  final olay = <String>[];
  await tester.pumpWidget(RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    gestures: {
      TapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(),
              (i) => i.onTapUp = (_) => olay.add('tik')),
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(),
              (i) => i
                ..onLongPress = (() => olay.add('uzun'))
                ..onLongPressUp = () => olay.add('uzunBirak')),
      HoldTapMoveGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<HoldTapMoveGestureRecognizer>(
              () => HoldTapMoveGestureRecognizer(), (i) {
        if (!uzak) i.onHoldDragStart = (_) {};
      }),
      DoubleFinerTapGestureRecognizer: GestureRecognizerFactoryWithHandlers<
              DoubleFinerTapGestureRecognizer>(
          () => DoubleFinerTapGestureRecognizer(),
          (i) => i
            ..uzakBirlikte = uzak
            ..onDoubleFinerTap = (_) => olay.add('ikiParmak')),
      CustomTouchGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<CustomTouchGestureRecognizer>(
              () => CustomTouchGestureRecognizer(),
              (i) => i.onOneFingerPanStart = (_) => olay.add('kaydir')),
    },
    child: const SizedBox.expand(),
  ));
  return olay;
}

void main() {
  const yer = Offset(200, 200);

  for (final (bas, ara) in [(40, 60), (60, 120), (90, 200)]) {
    testWidgets('two quick taps ($bas/$ara ms) are two clicks', (tester) async {
      final olay = await _kur(tester);
      for (var i = 0; i < 2; i++) {
        final g = await tester.startGesture(yer);
        await tester.pump(Duration(milliseconds: bas));
        await g.up();
        await tester.pump(const Duration(milliseconds: 1));
        // no wait for the double-tap timeout
        expect(olay.length, i + 1);
        await tester.pump(Duration(milliseconds: ara));
      }
      await tester.pump(const Duration(seconds: 1));
      expect(olay, ['tik', 'tik']);
    });
  }

  testWidgets('two fingers together are still a two-finger tap',
      (tester) async {
    final olay = await _kur(tester);
    final a = await tester.startGesture(yer, pointer: 7);
    await tester.pump(const Duration(milliseconds: 30));
    final b = await tester.startGesture(yer + const Offset(80, 0), pointer: 8);
    await tester.pump(const Duration(milliseconds: 60));
    await a.up();
    await tester.pump(const Duration(milliseconds: 20));
    await b.up();
    await tester.pump(const Duration(seconds: 1));
    expect(olay, ['ikiParmak']);
  });

  testWidgets('press and hold reports down and release', (tester) async {
    final olay = await _kur(tester);
    final g = await tester.startGesture(yer);
    await tester.pump(const Duration(milliseconds: 700));
    await g.up();
    await tester.pump(const Duration(seconds: 1));
    expect(olay, ['uzun', 'uzunBirak']);
  });
}
