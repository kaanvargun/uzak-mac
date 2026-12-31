// Uzak (Android/iOS) dokunma kipi: web istemcideki (uzak.js dokunmaOlaylari) telefon alışkanlığı.
// Tek dokunma = sol tık (stok), iki parmak dokunma = sağ tık, tek parmak sürükleme = kaydırma
// (bırakınca kayarak durur), uzun bas + bırak = çift tık, uzun bas + sürükle = sol tuş basılı (seç/taşı), iki parmak = yakınlaştır/gezdir
// (stok), yakınlaştırılmışken tek parmak sürükleme = görüntüyü gezdir.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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
  bool _bekleyen = false; // uzun basıldı, parmak henüz oynamadı
  Offset _basYer = Offset.zero;

  // Fare işleri sırayla gider: hızlı ikinci dokunuşun bas/bırak'ı ilkininkine karışmasın.
  Future<void> _sira = Future.value();
  Future<void> _siraya(Future<void> Function() f) =>
      _sira = _sira.then((_) => f()).catchError((e) {
        debugPrint('Uzak dokunma: $e');
      });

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
      uzakSinirla(ffi);
      return;
    }
    kaydirPiksel(d.dy);
  }

  void kaydirPiksel(double dy) {
    _gezdir = false;
    final pc = dy / _sy() * 1.2;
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
    await _siraya(() async {
      if (!await ffi.cursorModel.move(p.dx, p.dy)) return;
      tikIsareti();
      await Future.delayed(const Duration(milliseconds: 35));
      await ffi.cursorModel.move(p.dx, p.dy);
      await _solTik();
    });
  }

  Future<void> _solTik() async {
    await ffi.inputModel.sendMouse('down', MouseButtons.left);
    await Future.delayed(const Duration(milliseconds: 45));
    await ffi.inputModel.sendMouse('up', MouseButtons.left);
  }

  Future<void> uzunBas(Offset p) async {
    dur();
    await _siraya(() async {
      if (!await ffi.cursorModel.move(p.dx, p.dy)) return;
      _basYer = p;
      _bekleyen = true;
      HapticFeedback.mediumImpact();
      uzakIsaret.value = UzakIsaret(_sonGlobal, UzakIsaretTur.basili);
    });
  }

  // Sol tuş ancak parmak oynayınca basılır: oynamadan bırakılırsa çift tık olacak.
  Future<void> uzunTasi(Offset p) => _siraya(() async {
        if (_bekleyen) {
          if ((p - _basYer).distance < 8) return;
          _bekleyen = false;
          _basili = true;
          await ffi.inputModel.sendMouse('down', MouseButtons.left);
        }
        if (!_basili) return;
        await ffi.cursorModel.move(p.dx, p.dy);
        uzakIsaret.value = UzakIsaret(_sonGlobal, UzakIsaretTur.basili);
      });

  Future<void> uzunBirak() => _siraya(() async {
        final cift = _bekleyen;
        if (!cift && !_basili) return;
        _uzunSifirla();
        if (cift) {
          await _solTik();
          await Future.delayed(const Duration(milliseconds: 60));
          await _solTik();
        } else {
          await ffi.inputModel.sendMouse('up', MouseButtons.left);
        }
      });

  void _uzunSifirla() {
    _bekleyen = false;
    _basili = false;
    if (uzakIsaret.value?.tur == UzakIsaretTur.basili) uzakIsaret.value = null;
  }

  Future<void> sagTik(Offset p) async {
    dur();
    // web: iki parmak yakınlaştırma/gezdirme yaptıysa sağ tık sayılmaz
    final c = ffi.canvasModel;
    if ((c.scale - _ikiOlcek).abs() > 0.01 ||
        (Offset(c.x, c.y) - _ikiKonum).distance > 2) {
      return;
    }
    if (await ffi.cursorModel.move(p.dx, p.dy)) {
      uzakIsaret.value = UzakIsaret(_ikiGlobal, UzakIsaretTur.sag);
      await ffi.inputModel.tap(MouseButtons.right);
    }
  }

  // ---- ham dokunuş izleme (Listener): üç parmak orta tık, yetim sol tuş, geri bildirim konumu ----
  final Map<int, List<Offset>> _parmak = {}; // id -> [ilk yerel, ilk global, son global]
  int _enCok = 0;
  double _diziBas = 0;
  bool _diziKaydi = false;
  Offset _ucYer = Offset.zero;
  Offset _sonGlobal = Offset.zero;
  double _ikiOlcek = 1;
  Offset _ikiKonum = Offset.zero;
  Offset _ikiGlobal = Offset.zero;

  void isaretci(PointerEvent e) {
    if (e.kind != PointerDeviceKind.touch) return;
    if (e is PointerDownEvent) {
      if (_parmak.isEmpty) {
        _enCok = 0;
        _diziBas = _t;
        _diziKaydi = false;
        _ucYer = e.localPosition;
      }
      _parmak[e.pointer] = [e.localPosition, e.position, e.position];
      _enCok = math.max(_enCok, _parmak.length);
      _sonGlobal = e.position;
      if (_parmak.length == 2) {
        final c = ffi.canvasModel;
        _ikiOlcek = c.scale;
        _ikiKonum = Offset(c.x, c.y);
        _ikiGlobal = _parmak.values.first[1];
      }
    } else if (e is PointerMoveEvent) {
      final k = _parmak[e.pointer];
      if (k == null) return;
      k[2] = e.position;
      _sonGlobal = e.position;
      if ((e.position - k[1]).distance > 20) _diziKaydi = true;
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      _sonGlobal = e.position;
      _parmak.remove(e.pointer);
      if (_parmak.isNotEmpty) return;
      // üç parmak dokunma = orta tık (web tikla(4))
      if (_enCok == 3 && !_diziKaydi && _t - _diziBas < 400) {
        final p = _ucYer;
        () async {
          if (await ffi.cursorModel.move(p.dx, p.dy)) {
            await ffi.inputModel.tap(MouseButtons.wheel);
          }
        }();
      }
      // parmak kalktı ama sol tuş basılı kaldıysa (hareket sonu gelmedi) 150 ms sonra bırak
      if (_basili || _bekleyen) {
        Timer(const Duration(milliseconds: 150), () {
          if (_parmak.isNotEmpty) return;
          if (_bekleyen) _uzunSifirla(); // iptal: çift tık gönderme
          uzunBirak();
        });
      }
    }
  }

  void tikIsareti() =>
      uzakIsaret.value = UzakIsaret(_sonGlobal, UzakIsaretTur.tik);
}

// Dokunma geri bildirimi (web .halka): tık noktası, uzun basılı (mavi), sağ tık (turuncu "Sağ tık")
enum UzakIsaretTur { tik, basili, sag }

class UzakIsaret {
  final Offset yer; // global
  final UzakIsaretTur tur;
  UzakIsaret(this.yer, this.tur);
}

final uzakIsaret = ValueNotifier<UzakIsaret?>(null);

class UzakIsaretKatmani extends StatefulWidget {
  const UzakIsaretKatmani({super.key});
  @override
  State<UzakIsaretKatmani> createState() => _UzakIsaretKatmaniState();
}

class _UzakIsaretKatmaniState extends State<UzakIsaretKatmani> {
  Timer? _sil;

  @override
  void initState() {
    super.initState();
    uzakIsaret.addListener(_degisti);
  }

  @override
  void dispose() {
    uzakIsaret.removeListener(_degisti);
    _sil?.cancel();
    super.dispose();
  }

  void _degisti() {
    final v = uzakIsaret.value;
    _sil?.cancel();
    if (v != null && v.tur != UzakIsaretTur.basili) {
      _sil = Timer(const Duration(milliseconds: 700), () {
        if (uzakIsaret.value == v) uzakIsaret.value = null;
      });
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final v = uzakIsaret.value;
    final kutu = context.findRenderObject() as RenderBox?;
    if (v == null || kutu == null || !kutu.hasSize) {
      return const SizedBox.expand();
    }
    final p = kutu.globalToLocal(v.yer);
    final renk = v.tur == UzakIsaretTur.sag
        ? const Color(0xFFF59E2B)
        : v.tur == UzakIsaretTur.basili
            ? const Color(0xFF3B82F6)
            : Colors.white;
    final r = v.tur == UzakIsaretTur.tik ? 16.0 : 26.0;
    return Stack(children: [
      Positioned(
        left: p.dx - r,
        top: p.dy - r,
        child: TweenAnimationBuilder<double>(
          key: ValueKey(v),
          tween: Tween(begin: 0.6, end: 1),
          duration: const Duration(milliseconds: 180),
          builder: (_, k, __) => Transform.scale(
            scale: k,
            child: Container(
              width: r * 2,
              height: r * 2,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: renk.withOpacity(v.tur == UzakIsaretTur.basili ? 0.25 : 0.18),
                border: Border.all(color: renk.withOpacity(0.9), width: 2),
              ),
            ),
          ),
        ),
      ),
      if (v.tur == UzakIsaretTur.sag)
        Positioned(
          left: p.dx - 40,
          top: p.dy + r + 4,
          width: 80,
          child: const Text('Sağ tık',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Color(0xFFF59E2B),
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
        ),
    ]);
  }
}
