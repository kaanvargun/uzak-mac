// Uzak (Android/iOS) dokunma kipi: web istemcideki (uzak.js dokunmaOlaylari) telefon alışkanlığı.
// Tek dokunma = sol tık (stok), iki parmak dokunma = sağ tık, tek parmak sürükleme = kaydırma
// (bırakınca kayarak durur), uzun bas + sürükle = sol tuş basılı (seç/taşı), iki parmak = yakınlaştır/gezdir
// (stok), yakınlaştırılmışken tek parmak sürükleme = görüntüyü gezdir.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';

import 'uzak_oturum.dart';

class UzakDokunma {
  final FFI ffi;
  UzakDokunma(this.ffi);

  static bool etkin(FFI f) =>
      uzakMobilOturum && f.ffiModel.touchMode && !f.ffiModel.isPeerMobile;

  // Bir teker adımı başına parmak yolu (mantıksal piksel): telefonda sayfa parmakla aşağı yukarı gider.
  static const double _adim = 20;

  bool _gezdir = false;
  double _birikim = 0;
  Timer? _atalet;
  bool _basili = false;

  bool _yakin() {
    final c = ffi.canvasModel;
    final dw = c.getDisplayWidth().toDouble();
    final dh = c.getDisplayHeight().toDouble();
    final sz = c.size;
    if (dw <= 0 || dh <= 0 || sz.width <= 0 || sz.height <= 0) return false;
    final taban = uzakYerlesim() == 'kirp'
        ? math.max(sz.width / dw, sz.height / dh)
        : c.viewStyle.scale;
    return c.scale > taban * 1.01;
  }

  void dur() {
    _atalet?.cancel();
    _atalet = null;
  }

  void panBasla() {
    dur();
    _gezdir = _yakin();
    _birikim = 0;
  }

  void panGuncelle(Offset d) {
    if (_gezdir) {
      ffi.canvasModel.panX(d.dx);
      ffi.canvasModel.panY(d.dy);
      return;
    }
    _kaydir(d.dy);
  }

  void _kaydir(double dy) {
    _birikim += dy;
    while (_birikim >= _adim) {
      ffi.inputModel.scroll(1);
      _birikim -= _adim;
    }
    while (_birikim <= -_adim) {
      ffi.inputModel.scroll(-1);
      _birikim += _adim;
    }
  }

  void panBitir(Velocity v) {
    if (_gezdir) return;
    var hiz = v.pixelsPerSecond.dy;
    if (hiz.abs() < 300) return;
    _atalet = Timer.periodic(const Duration(milliseconds: 16), (_) {
      _kaydir(hiz * 0.016);
      hiz *= 0.94;
      if (hiz.abs() < 60) dur();
    });
  }

  Future<void> uzunBas(Offset p) async {
    dur();
    if (!await ffi.cursorModel.move(p.dx, p.dy)) return;
    await ffi.inputModel.sendMouse('down', MouseButtons.left);
    _basili = true;
    HapticFeedback.mediumImpact();
  }

  Future<void> uzunTasi(Offset p) async {
    if (_basili) await ffi.cursorModel.move(p.dx, p.dy);
  }

  Future<void> uzunBirak() async {
    if (!_basili) return;
    _basili = false;
    await ffi.inputModel.sendMouse('up', MouseButtons.left);
  }

  Future<void> sagTik(Offset p) async {
    dur();
    if (await ffi.cursorModel.move(p.dx, p.dy)) {
      await ffi.inputModel.tap(MouseButtons.right);
    }
  }
}
