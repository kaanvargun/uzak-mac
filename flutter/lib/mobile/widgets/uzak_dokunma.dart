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
import 'package:flutter_hbb/models/platform_model.dart';

import 'uzak_oturum.dart';

class UzakDokunma {
  final FFI ffi;
  UzakDokunma(this.ffi);

  static bool etkin(FFI f) =>
      uzakMobilOturum && f.ffiModel.touchMode && !f.ffiModel.isPeerMobile;

  bool _gezdir = false;
  bool _basili = false;

  // Kaydırma (web kaydirici ile aynı): parmak yolu PC pikseline çevrilir, trackpad (piksel) olarak
  // kare başına bir mesajla gider; Windows'ta 120 = bir çentik, 1.2 çarpanı ≈ parmakla birebir.
  double _birikim = 0;
  double _hiz = 0; // birim / ms
  bool _suzulme = false;
  final List<List<double>> _ornek = [];
  final Stopwatch _saat = Stopwatch()..start();
  double _sonT = 0;
  Timer? _kare;

  double get _t => _saat.elapsedMicroseconds / 1000.0;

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

  // Ekrandaki mantıksal pikselin uzak PC pikseli karşılığı (dikey)
  double _sy() {
    final c = ffi.canvasModel;
    final dh = c.getDisplayHeight().toDouble();
    if (uzakYerlesim() == 'doldur' && !_yakin() && dh > 0 && c.size.height > 0) {
      return c.size.height / dh;
    }
    return c.scale > 0 ? c.scale : 1;
  }

  void dur() {
    _suzulme = false;
    _birikim = 0;
    _hiz = 0;
    _ornek.clear();
    _kare?.cancel();
    _kare = null;
  }

  void panBasla() {
    dur();
    _gezdir = _yakin();
  }

  void panGuncelle(Offset d) {
    if (_gezdir) {
      ffi.canvasModel.panX(d.dx);
      ffi.canvasModel.panY(d.dy);
      return;
    }
    final pc = d.dy / _sy() * 1.2;
    _suzulme = false;
    _birikim += pc;
    final t = _t;
    _ornek.add([t, pc]);
    while (_ornek.isNotEmpty && t - _ornek.first[0] > 100) {
      _ornek.removeAt(0);
    }
    _planla();
  }

  void panBitir(Velocity v) {
    if (_gezdir) return;
    final t = _t;
    while (_ornek.isNotEmpty && t - _ornek.first[0] > 100) {
      _ornek.removeAt(0);
    }
    if (_ornek.length >= 2) {
      final sure = math.max(16.0, t - _ornek.first[0]);
      _hiz = _ornek.fold<double>(0, (a, e) => a + e[1]) / sure;
      if (_hiz.abs() > 0.15) {
        _suzulme = true;
        _sonT = t;
        _planla();
      }
    }
    _ornek.clear();
  }

  void _planla() {
    _kare ??= Timer(const Duration(milliseconds: 16), _kareIsle);
  }

  void _kareIsle() {
    _kare = null;
    if (_suzulme) {
      final t = _t;
      final dt = math.min(50.0, t - _sonT);
      _sonT = t;
      _birikim += _hiz * dt;
      _hiz *= math.pow(0.996, dt).toDouble();
      if (_hiz.abs() < 0.05) _suzulme = false;
    }
    final d = _birikim.truncate();
    if (d != 0) {
      _birikim -= d;
      bind.sessionSendMouse(
          sessionId: ffi.sessionId,
          msg: '{"type": "trackpad", "x": "0", "y": "$d"}');
    }
    if (_suzulme) _planla();
  }

  // Tek dokunma (web tikla): önce imleç oraya gider, 35 ms sonra bas, 45 ms sonra bırak.
  // Hepsi aynı anda gidince ilk dokunuş çoğu zaman tık sayılmıyordu. 400 ms içinde 40 px yakına düşen
  // ikinci dokunuş ilkinin noktasına gider (Windows çift tık saysın).
  double _sonTikT = -1000;
  Offset _sonTikYer = Offset.zero;

  Future<void> tikla(Offset p) async {
    dur();
    final t = _t;
    if (t - _sonTikT < 400 && (p - _sonTikYer).distance < 40) {
      p = _sonTikYer;
    } else {
      _sonTikYer = p;
    }
    _sonTikT = t;
    if (!await ffi.cursorModel.move(p.dx, p.dy)) return;
    await Future.delayed(const Duration(milliseconds: 35));
    await ffi.cursorModel.move(p.dx, p.dy);
    await ffi.inputModel.sendMouse('down', MouseButtons.left);
    await Future.delayed(const Duration(milliseconds: 45));
    await ffi.inputModel.sendMouse('up', MouseButtons.left);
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
