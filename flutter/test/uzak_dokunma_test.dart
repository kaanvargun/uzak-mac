import 'package:flutter/gestures.dart';
import 'package:flutter_hbb/mobile/widgets/uzak_dokunma.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';

final _olay = <String>[];

class _Input extends Fake implements InputModel {
  @override
  Future<void> sendMouse(String type, MouseButtons button) async =>
      _olay.add('$type ${button.name}');
}

class _Cursor extends Fake implements CursorModel {
  @override
  Future<bool> move(double x, double y) async {
    final m = 'move ${x.round()}';
    if (_olay.isEmpty || _olay.last != m) _olay.add(m);
    return true;
  }
}

class _FFI extends Fake implements FFI {
  @override
  final InputModel inputModel = _Input();
  @override
  final CursorModel cursorModel = _Cursor();
}

void main() {
  const p = Offset(100, 100);
  const tik = ['down left', 'up left'];
  setUp(_olay.clear);

  testWidgets('a quick second tap does not interleave with the first',
      (tester) async {
    final u = UzakDokunma(_FFI());
    u.tikla(p);
    await tester.pump(const Duration(milliseconds: 20));
    u.tikla(p + const Offset(9, 0));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(_olay, ['move 100', ...tik, 'move 100', ...tik]);
  });

  testWidgets('hold and release is a double click', (tester) async {
    final u = UzakDokunma(_FFI());
    u.uzunBas(p);
    await tester.pump();
    u.uzunTasi(p + const Offset(3, 0));
    await tester.pump();
    expect(_olay, ['move 100']);
    u.uzunBirak();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_olay, ['move 100', ...tik, ...tik]);
  });

  testWidgets('hold and drag presses at the start and releases at the end',
      (tester) async {
    final u = UzakDokunma(_FFI());
    u.uzunBas(p);
    u.uzunTasi(p + const Offset(30, 0));
    u.uzunTasi(p + const Offset(60, 0));
    u.uzunBirak();
    await tester.pump(const Duration(seconds: 1));
    expect(_olay,
        ['move 100', 'down left', 'move 130', 'move 160', 'up left']);
  });

  testWidgets('a cancelled hold sends no click', (tester) async {
    final u = UzakDokunma(_FFI());
    u.isaretci(const PointerDownEvent(pointer: 1, position: p));
    u.uzunBas(p);
    await tester.pump();
    u.isaretci(const PointerCancelEvent(pointer: 1, position: p));
    await tester.pump(const Duration(seconds: 1));
    u.uzunBirak();
    await tester.pump(const Duration(seconds: 1));
    expect(_olay, ['move 100']);
  });
}
