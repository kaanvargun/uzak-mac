// Uzak mobil oturum arayüzü (tasarim/rustdesk-giris.html, oturum() ve baglaniyor(); S1-S12, B1-B2).
// Yalnız Android/iOS oturum ekranında kullanılır (remote_page.dart, uzakMobilOturum).

import 'uzak_dokunma.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/uzak_tema.dart';
import 'package:flutter_hbb/mobile/widgets/dialog.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

/// Uzak oturum tasarımı yalnız yerel mobil uygulamada; masaüstü ve web stok kalır.
final bool uzakMobilOturum = !isWeb && (isAndroid || isIOS);

// Oturum görüntüsünün üstünde durduğu için tema ne olursa olsun koyu yüzeyler.
const UzakRenk _r = UzakRenk.koyuTema;

const _kKalite = 'uzak-kalite';
const _kYerlesim = 'uzak-yerlesim';
const _kOtoKlavye = 'uzak-oto-klavye';
const _kUydur = 'uzak-uydur';
const _kKisayol = 'uzak-kisayol';
const _kYuzen = 'uzak-yuzen';
const _kKodek = 'uzak-kodek';

String _ayar(String k, String varsayilan) {
  final v = bind.getLocalFlutterOption(k: k);
  return v.isEmpty ? varsayilan : v;
}

void _ayarYaz(String k, String v) => bind.setLocalFlutterOption(k: k, v: v);

/// Tam doldur (en-boy bozarak), Kırparak (kapla), Sığdır (stok adaptive).
String uzakYerlesim() => _ayar(_kYerlesim, 'doldur');

// ---------------- Bağlantı optimizasyonu (web uzak.js:130-145 ile aynı) ----------------

/// hiz: Low + 30 fps, denge: Balanced + 60, kalite: Best + 60, oyun: özel kalite 200 (host'ta <<8) + 60 fps.
Future<void> uzakKaliteUygula(FFI ffi, String k) async {
  final s = ffi.sessionId;
  if (k == 'oyun') {
    await bind.sessionSetCustomImageQuality(sessionId: s, value: 200);
    await bind.sessionSetCustomFps(sessionId: s, fps: 60);
    return;
  }
  final q = k == 'hiz'
      ? kRemoteImageQualityLow
      : k == 'kalite'
          ? kRemoteImageQualityBest
          : kRemoteImageQualityBalanced;
  await bind.sessionSetImageQuality(sessionId: s, value: q);
  await bind.sessionSetCustomFps(sessionId: s, fps: k == 'hiz' ? 30 : 60);
}

/// Dokunmatikte H264 tercih (web ile aynı); menüden H265 seçilebilir. Yalnız iki taraf da destekliyorsa
/// ve kullanıcı stok ayarlardan kodek seçmediyse.
Future<void> uzakKodekH264(FFI ffi) async {
  final s = ffi.sessionId;
  final istenen = _ayar(_kKodek, 'h264');
  try {
    final pref =
        await bind.sessionGetOption(sessionId: s, arg: kOptionCodecPreference) ??
            '';
    if (!const ['', 'auto', 'h264', 'h265'].contains(pref)) return;
    final j = jsonDecode(await bind.sessionAlternativeCodecs(sessionId: s));
    if (j is! Map) return;
    final kodek = j[istenen] == true ? istenen : (j['h264'] == true ? 'h264' : '');
    if (kodek.isNotEmpty) {
      await bind.sessionPeerOption(
          sessionId: s, name: kOptionCodecPreference, value: kodek);
      await bind.sessionChangePreferCodec(sessionId: s);
    }
  } catch (e) {
    debugPrint('uzakKodekH264: $e');
  }
}

final _uydurIlk = <String, List<int>>{};

/// PC çözünürlüğünü uydur (web uzak.js uydur()): uzak ekranı bu ekranın en-boyuna en yakın moda alır.
/// [geriAl] ilk çözünürlüğe döndürür. Oturum kapanınca host kendisi eski çözünürlüğe döner.
void uzakUydur(FFI ffi, Size alan, {bool geriAl = false}) {
  final m = ffi.ffiModel;
  final pi = m.pi;
  final d = pi.tryGetDisplayIfNotAllDisplay(display: pi.currentDisplay);
  if (d == null || !m.keyboard || pi.resolutions.length < 2) return;
  if (alan.width <= 0 || alan.height <= 0) return;
  final anahtar = '${ffi.sessionId}-${pi.currentDisplay}';
  final ilk = _uydurIlk.putIfAbsent(
      anahtar,
      () => d.isOriginalResolutionSet &&
              d.originalWidth > 0 &&
              d.originalHeight > 0
          ? [d.originalWidth, d.originalHeight]
          : [d.width, d.height]);
  var sec = ilk;
  if (!geriAl) {
    final hedef = alan.width / alan.height;
    double fark(int w, int h) => (math.log(w / h / hedef)).abs();
    List<int>? en;
    double enF = 0, enAlan = 0;
    for (final r in pi.resolutions) {
      if (r.width < 1024 ||
          r.height < 600 ||
          r.width * r.height > ilk[0] * ilk[1] * 1.01) {
        continue;
      }
      final f = fark(r.width, r.height);
      final a = (r.width * r.height - ilk[0] * ilk[1]).abs().toDouble();
      if (en == null || f < enF - 0.01 || ((f - enF).abs() <= 0.01 && a < enAlan)) {
        en = [r.width, r.height];
        enF = f;
        enAlan = a;
      }
    }
    if (en != null && enF < fark(ilk[0], ilk[1]) - 0.03) sec = en;
  }
  if (sec[0] == d.width && sec[1] == d.height) return;
  bind.sessionChangeResolution(
      sessionId: ffi.sessionId,
      display: pi.currentDisplay,
      width: sec[0],
      height: sec[1]);
}

/// Kırparak: görüntüyü ekranı kaplayacak ölçeğe büyütüp ortalar (kenarlar taşar, kaydırılabilir).
void uzakKirpUygula(FFI ffi) {
  final c = ffi.canvasModel;
  final sz = c.size;
  final dw = c.getDisplayWidth().toDouble();
  final dh = c.getDisplayHeight().toDouble();
  if (dw <= 0 || dh <= 0 || sz.width <= 0 || sz.height <= 0) return;
  final s = math.max(sz.width / dw, sz.height / dh);
  c.update((sz.width - dw * s) / 2, (sz.height - dh * s) / 2, s);
}

/// Telefon fotoğrafı gibi yakınlaştırma (web: tarayıcı pinch-zoom): ekrana sığan boydan küçülmez,
/// görüntü kenarı ekran kenarından içeri kaymaz (boşluk kalmaz); görüntü ekrandan darsa ortalanır.
void uzakSinirla(FFI ffi) {
  final c = ffi.canvasModel;
  final sz = c.size;
  final s0 = c.viewStyle.scale;
  final dw = c.getDisplayWidth().toDouble();
  final dh = c.getDisplayHeight().toDouble();
  if (dw <= 0 || dh <= 0 || s0 <= 0 || sz.width <= 0 || sz.height <= 0) {
    return;
  }
  final adj = c.getAdjustY();
  double v0x = 0, vlx = sz.width, v0y = adj, vly = sz.height;
  if (uzakYerlesim() == 'doldur') {
    // görünen alan = UzakUzatma'nın ekrana yaydığı sığdırılmış dikdörtgen
    vlx = dw * s0;
    vly = dh * s0;
    v0x = (sz.width - vlx) / 2;
    v0y = (sz.height - vly) / 2 + adj;
  }
  final s = math.max(c.scale, s0);
  double eksen(double p, double v0, double vl, double boy) {
    if (boy <= vl + 0.5) return v0 + (vl - boy) / 2;
    return p.clamp(v0 + vl - boy, v0).toDouble();
  }

  final x = eksen(c.x, v0x, vlx, dw * s);
  final y = eksen(c.y + adj, v0y, vly, dh * s) - adj;
  if ((x - c.x).abs() > 0.01 ||
      (y - c.y).abs() > 0.01 ||
      (s - c.scale).abs() > 1e-6) {
    c.update(x, y, s);
  }
}

Future<void> uzakYerlesimUygula(FFI ffi, String k) async {
  final c = ffi.canvasModel;
  await bind.sessionSetViewStyle(
      sessionId: ffi.sessionId, value: kRemoteViewStyleAdaptive);
  await c.updateViewStyle();
  c.reset();
  if (k == 'kirp') uzakKirpUygula(ffi);
}

/// Tam doldur: dokunma bölgesi ve görüntü birlikte en-boy bozularak ekrana yayılır.
/// Dönüşüm hem çizime hem dokunma koordinatlarına aynı uygulandığı için dokunuşlar doğru yere gider.
class UzakUzatma extends StatelessWidget {
  final FFI ffi;
  final Widget child;
  const UzakUzatma({Key? key, required this.ffi, required this.child})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, k) => AnimatedBuilder(
        animation: ffi.canvasModel,
        child: child,
        builder: (context, cocuk) {
          final c = ffi.canvasModel;
          var m = Matrix4.identity();
          c.uzakSx = c.uzakSy = 1;
          final s0 = c.viewStyle.scale;
          final dw = c.getDisplayWidth() * s0;
          final dh = c.getDisplayHeight() * s0;
          if (c.viewStyle.style == kRemoteViewStyleAdaptive &&
              dw > 0 &&
              dh > 0 &&
              k.maxWidth.isFinite &&
              k.maxHeight.isFinite) {
            final ax = (c.size.width - dw) / 2;
            final ay = (c.size.height - dh) / 2 + c.getAdjustY();
            c.uzakSx = k.maxWidth / dw;
            c.uzakSy = k.maxHeight / dh;
            m = Matrix4.diagonal3Values(k.maxWidth / dw, k.maxHeight / dh, 1)
              ..translate(-ax, -ay);
          }
          return ClipRect(child: Transform(transform: m, child: cocuk));
        },
      ),
    );
  }
}

// ---------------- Otomatik klavye (web uzak.js otoKlavye) ----------------

/// Yazı alanına dokununca (uzak imleç I şekline dönünce) klavyeyi açar; kendiliğinden açtığını
/// yazı olmayan yere dokununca kapatır.
class UzakOtoKlavye {
  int? _parmak;
  Offset? _bas;
  DateTime? _zaman;
  bool _otoAcik = false;
  int _tur = 0;
  static final _yaziMi = Expando<bool>();

  void elleDegisti() => _otoAcik = false;

  void basildi(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch) return;
    if (_parmak != null) {
      _bas = null;
      return;
    }
    _parmak = e.pointer;
    _bas = e.position;
    _zaman = DateTime.now();
  }

  void birakildi(PointerEvent e,
      {required FFI ffi,
      required bool Function() acik,
      required VoidCallback ac,
      required VoidCallback kapat}) {
    if (e.pointer != _parmak) return;
    _parmak = null;
    final b = _bas;
    final z = _zaman;
    _bas = null;
    if (e is! PointerUpEvent || b == null || z == null) return;
    if ((e.position - b).distance > 12 ||
        DateTime.now().difference(z).inMilliseconds > 350) {
      return;
    }
    if (_ayar(_kOtoKlavye, 'Y') != 'Y') return;
    final m = ffi.ffiModel;
    if (m.viewOnly || !m.keyboard || m.isPeerAndroid) return;
    final tur = ++_tur;
    Future<void> bak(int kalan) async {
      await Future.delayed(const Duration(milliseconds: 180));
      if (tur != _tur) return;
      final yazi = await _imlecYazi(ffi);
      if (tur != _tur) return;
      final a = acik();
      if (yazi && !a) {
        ac();
        _otoAcik = true;
      } else if (!yazi && a && _otoAcik && kalan == 0) {
        kapat();
        _otoAcik = false;
      } else if (!yazi && kalan > 0) {
        await bak(kalan - 1);
      }
    }

    bak(2);
  }

  // Yazı imleci (I): opak piksellerin kutusu dar ve uzun (web imlecVeri ile aynı ölçüt).
  static Future<bool> _imlecYazi(FFI ffi) async {
    try {
      final img = ffi.cursorModel.image;
      if (img == null) return false;
      final onbellek = _yaziMi[img];
      if (onbellek != null) return onbellek;
      final w = img.width, h = img.height;
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bd == null) return false;
      var x0 = 1 << 30, x1 = -1, y0 = 1 << 30, y1 = -1;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (bd.getUint8((y * w + x) * 4 + 3) > 40) {
            if (x < x0) x0 = x;
            if (x > x1) x1 = x;
            if (y < y0) y0 = y;
            if (y > y1) y1 = y;
          }
        }
      }
      final yazi = x1 >= 0 &&
          x1 - x0 + 1 <= 11 &&
          y1 - y0 + 1 >= 12 &&
          (y1 - y0 + 1) >= 2 * (x1 - x0 + 1);
      _yaziMi[img] = yazi;
      return yazi;
    } catch (_) {
      return false;
    }
  }
}

// ---------------- B1/B2 Bağlanıyor ----------------

IconData _osIkon(String os) {
  final o = os.toLowerCase();
  if (o.contains('android') || o.contains('ios')) return Icons.smartphone_rounded;
  if (o.contains('mac')) return Icons.laptop_mac_rounded;
  if (o.contains('linux')) return Icons.computer_rounded;
  return Icons.desktop_windows_rounded;
}

/// Stok "Connecting..." yerine tam ekran bağlanıyor ekranı. Parola/onay diyalogları bunun üstünde açılır.
/// Adımlar gerçek olaylardan: bağlantı türü geldi -> sunucuya ulaşıldı; pi.isSet -> cihaz yanıt verdi;
/// ilk görüntü gelince ekran kalkar.
class UzakBaglaniyor extends StatefulWidget {
  final String id;
  final FFI ffi;
  final VoidCallback onVazgec;
  const UzakBaglaniyor(
      {Key? key, required this.id, required this.ffi, required this.onVazgec})
      : super(key: key);

  @override
  State<UzakBaglaniyor> createState() => _UzakBaglaniyorState();
}

class _UzakBaglaniyorState extends State<UzakBaglaniyor> {
  Timer? _bekleme;
  String _ad = '';
  String _os = '';

  @override
  void initState() {
    super.initState();
    try {
      _ad = bind.mainGetPeerOptionSync(id: widget.id, key: 'alias');
      final p = jsonDecode(bind.mainGetPeerSync(id: widget.id));
      if (p is Map && p['info'] is Map) {
        if (_ad.isEmpty) _ad = '${p['info']['hostname'] ?? ''}';
        _os = '${p['info']['platform'] ?? ''}';
      }
    } catch (_) {}
    // Stok "Connected, waiting for image..." diyaloğu yerine 3. adım gösterilir.
    _bekleme = Timer.periodic(const Duration(milliseconds: 300), (_) {
      widget.ffi.dialogManager
          .dismissByTag('${widget.ffi.sessionId}-waiting-for-image');
    });
  }

  @override
  void dispose() {
    _bekleme?.cancel();
    super.dispose();
  }

  Widget _adim(String metin, int durum) {
    // 0 bekliyor, 1 sürüyor, 2 tamam
    final renk = durum == 2
        ? _r.online
        : durum == 1
            ? _r.text
            : _r.textMuted;
    final ikon = durum == 2
        ? Icon(Icons.check_rounded, size: 20, color: renk)
        : durum == 1
            ? SizedBox(
                width: 20,
                height: 20,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: CircularProgressIndicator(strokeWidth: 2, color: renk),
                ))
            : Icon(Icons.radio_button_unchecked_rounded, size: 20, color: renk);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      ikon,
      const SizedBox(width: 10),
      Text(metin,
          style: UzakYazi.body(_r, renk: renk).copyWith(
              fontWeight: durum == 1 ? FontWeight.w600 : FontWeight.w400)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _r.bg,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(UzakBosluk.s24),
            child: Obx(() {
              final pi = widget.ffi.ffiModel.pi;
              final girdi = pi.isSet.value;
              var yol = kInvalidValueStr;
              try {
                yol = ConnectionTypeState.find(widget.id).direct.value;
              } catch (_) {}
              final ulasti = yol != kInvalidValueStr || girdi;
              final ad = _ad.isNotEmpty
                  ? _ad
                  : (pi.hostname.isNotEmpty ? pi.hostname : formatID(widget.id));
              final os = pi.platform.isNotEmpty ? pi.platform : _os;
              final altYazi = yol == ConnectionType.strDirect
                  ? 'Doğrudan bağlandı (P2P)'
                  : yol == ConnectionType.strIndirect
                      ? 'Sunucu üzerinden bağlandı'
                      : 'Doğrudan (P2P) deneniyor · olmazsa sunucu üzerinden';
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                        color: UzakAvatar.zemin(ad),
                        borderRadius: BorderRadius.circular(20)),
                    child: Icon(_osIkon(os), size: 40, color: Colors.white),
                  ),
                  const SizedBox(height: 14),
                  Text(ad,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: UzakYazi.h1(_r)),
                  const SizedBox(height: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _adim(ulasti ? 'Sunucuya ulaşıldı' : 'Sunucuya ulaşılıyor…',
                          ulasti ? 2 : 1),
                      const SizedBox(height: 10),
                      _adim(girdi ? 'Cihaz yanıt verdi' : 'Cihaz yanıt veriyor…',
                          girdi ? 2 : (ulasti ? 1 : 0)),
                      const SizedBox(height: 10),
                      _adim(girdi ? 'Görüntü geliyor…' : 'Görüntü geliyor',
                          girdi ? 1 : 0),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(altYazi,
                      textAlign: TextAlign.center,
                      style: UzakYazi.caption(_r)),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 42,
                    child: TextButton(
                      onPressed: widget.onVazgec,
                      style: TextButton.styleFrom(
                        backgroundColor: _r.surfaceRaised,
                        foregroundColor: _r.text,
                        padding: const EdgeInsets.symmetric(horizontal: 26),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(UzakKose.sm)),
                        textStyle: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      child: const Text('Vazgeç'),
                    ),
                  ),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }
}

// ---------------- Oturum katmanı (S1-S12) ----------------

class UzakOturumEylem {
  final String ad;
  final IconData ikon;
  final VoidCallback onTap;
  const UzakOturumEylem(this.ad, this.ikon, this.onTap);
}

class UzakOturumKatmani extends StatefulWidget {
  final String id;
  final FFI ffi;
  final ValueNotifier<bool> menuAcik;
  final ValueNotifier<String> yerlesim;
  final bool Function() klavyeAcik;
  final VoidCallback klavyeAcKapat;
  final VoidCallback sohbet;
  final VoidCallback ayril;

  /// Eski stok menünün tamamı ("Diğer").
  final List<UzakOturumEylem> Function() digerEylemler;

  /// Mobilde dosya aktarımı/kamera aynı FFI'yi kullanır: oturum kapanıp sonra açılır.
  final void Function({bool dosya, bool kamera}) ayrilipAc;

  /// İzle linkiyle açılan oturum: yalnız görüntü + ses (view-only, girdi araçları yok).
  final bool izle;

  const UzakOturumKatmani({
    Key? key,
    required this.id,
    required this.ffi,
    required this.menuAcik,
    required this.yerlesim,
    required this.klavyeAcik,
    required this.klavyeAcKapat,
    required this.sohbet,
    required this.ayril,
    required this.digerEylemler,
    required this.ayrilipAc,
    this.izle = false,
  }) : super(key: key);

  @override
  State<UzakOturumKatmani> createState() => _UzakOturumKatmaniState();
}

class _UzakOturumKatmaniState extends State<UzakOturumKatmani> {
  FFI get ffi => widget.ffi;
  Worker? _ilkGoruntu;
  Offset? _yuzen; // kesir (0..1)
  Size _alan = Size.zero;
  Timer? _uydurT;
  late String _kalite = _ayar(_kKalite, 'denge');
  bool _kisayol = _ayar(_kKisayol, 'Y') == 'Y';

  @override
  void initState() {
    super.initState();
    final y = _ayar(_kYuzen, '').split(',');
    if (y.length == 2) {
      final dx = double.tryParse(y[0]), dy = double.tryParse(y[1]);
      if (dx != null && dy != null) {
        _yuzen = Offset(dx.clamp(0.0, 1.0), dy.clamp(0.0, 1.0));
      }
    }
    _ilkGoruntu = ever(ffi.ffiModel.waitForFirstImage, (bool bekliyor) {
      if (!bekliyor) _oturumHazir();
    });
    if (ffi.ffiModel.waitForFirstImage.isFalse) _oturumHazir();
    ffi.canvasModel.addListener(_tuvalDegisti);
  }

  @override
  void dispose() {
    _ilkGoruntu?.dispose();
    _uydurT?.cancel();
    ffi.canvasModel.removeListener(_tuvalDegisti);
    super.dispose();
  }

  // Görüntü kipi, kodek, yerleşim ve çözünürlük oturum açılınca (ve yeniden bağlanınca) uygulanır.
  void _oturumHazir() {
    uzakKaliteUygula(ffi, _kalite);
    uzakKodekH264(ffi);
    uzakYerlesimUygula(ffi, widget.yerlesim.value);
    if (_ayar(_kUydur, 'N') == 'Y') {
      Future.delayed(const Duration(milliseconds: 800), () {
        if (mounted) uzakUydur(ffi, _alan);
      });
    }
  }

  // Kırparak: dönüş/ekran değişiminde stok updateViewStyle ölçeği sığdıra döndürür; yeniden kapla.
  void _tuvalDegisti() {
    if (widget.yerlesim.value != 'kirp') return;
    final c = ffi.canvasModel;
    if ((c.scale - c.viewStyle.scale).abs() > 1e-6) return;
    final dw = c.getDisplayWidth(), dh = c.getDisplayHeight();
    if (dw <= 0 || dh <= 0) return;
    final s = math.max(c.size.width / dw, c.size.height / dh);
    if ((s - c.scale).abs() < 1e-3) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.yerlesim.value == 'kirp') uzakKirpUygula(ffi);
    });
  }

  void _alanDegisti(Size s) {
    if (_alan == s) return;
    final eski = _alan;
    _alan = s;
    if (eski == Size.zero) return;
    if (_ayar(_kUydur, 'N') != 'Y') return;
    _uydurT?.cancel();
    _uydurT = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) uzakUydur(ffi, _alan);
    });
  }

  void _menu(bool acik) {
    widget.menuAcik.value = acik;
  }

  // ---------- eylemler ----------

  bool get _klavyeIzinli =>
      !widget.izle && !ffi.ffiModel.viewOnly && ffi.ffiModel.keyboard;

  bool get _mac => ffi.ffiModel.pi.platform == kPeerPlatformMacOS;

  void _tus(String ad, {bool ctrl = false, bool alt = false}) {
    final im = ffi.inputModel;
    final eCtrl = im.ctrl, eAlt = im.alt, eCmd = im.command;
    if (ctrl) {
      if (_mac) {
        im.command = true;
      } else {
        im.ctrl = true;
      }
    }
    if (alt) im.alt = true;
    im.inputKey(ad);
    im.ctrl = eCtrl;
    im.alt = eAlt;
    im.command = eCmd;
  }

  void _yapistir() {
    _menu(false);
    final m = toolbarControls(context, widget.id, ffi)
        .where((e) => e.actionId == kShortcutActionSendClipboardKeystrokes);
    if (m.isNotEmpty) m.first.onPressed?.call();
  }

  bool get _yapistirVar =>
      _klavyeIzinli && ffi.ffiModel.pi.platform != kPeerPlatformAndroid;

  Future<void> _ekranGoruntusu() async {
    _menu(false);
    final img = ffi.imageModel.image;
    if (img == null) {
      showToast('Görüntü alınamadı');
      return;
    }
    try {
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      if (bd == null) throw 'png';
      final kok = isAndroid
          ? (await getExternalStorageDirectory() ??
              await getApplicationDocumentsDirectory())
          : await getApplicationDocumentsDirectory();
      final dizin = Directory('${kok.path}/Ekran görüntüleri');
      await dizin.create(recursive: true);
      final t = DateTime.now();
      String iki(int v) => v.toString().padLeft(2, '0');
      final ad =
          'uzak_${t.year}${iki(t.month)}${iki(t.day)}_${iki(t.hour)}${iki(t.minute)}${iki(t.second)}.png';
      await File('${dizin.path}/$ad').writeAsBytes(bd.buffer.asUint8List());
      showToast(isIOS
          ? 'Kaydedildi: Dosyalar > Uzak > Ekran görüntüleri'
          : 'Kaydedildi: ${dizin.path}');
    } catch (e) {
      showToast('Ekran görüntüsü kaydedilemedi');
    }
  }

  List<TToggleMenu> _gizlilikListesi() {
    final pi = ffi.ffiModel.pi;
    final durum = PrivacyModeState.find(widget.id);
    if ((pi.features.privacyMode && ffi.ffiModel.keyboard) ||
        durum.isNotEmpty) {
      return toolbarPrivacyMode(durum, context, widget.id, ffi);
    }
    return [];
  }

  void _gizlilik(List<TToggleMenu> liste) {
    _menu(false);
    if (liste.length == 1) {
      liste[0].onChanged?.call(!liste[0].value);
    } else if (liste.length > 1) {
      setPrivacyModeDialog(
          ffi.dialogManager, liste, PrivacyModeState.find(widget.id));
    }
  }

  bool get _ekranSecVar {
    final pi = ffi.ffiModel.pi;
    final durum = PrivacyModeState.find(widget.id);
    return pi.displays.length > 1 &&
        pi.currentDisplay != kAllDisplayValue &&
        (durum.isEmpty || allowDisplaySwitchInPrivacyMode(pi, durum.value));
  }

  void _ekranSec() {
    _menu(false);
    final pi = ffi.ffiModel.pi;
    _sayfa((ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Ekran seç', style: UzakYazi.h2(_r)),
            const SizedBox(height: UzakBosluk.s12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < pi.displays.length; i++)
                  _SecimKutu(
                    metin: '${i + 1}',
                    alt: '${pi.displays[i].width}×${pi.displays[i].height}',
                    secili: i == pi.currentDisplay,
                    onTap: () {
                      Navigator.pop(ctx);
                      if (i != pi.currentDisplay) {
                        openMonitorInTheSameTab(i, ffi, pi);
                      }
                    },
                  ),
              ],
            ),
          ],
        ));
  }

  void _diger() {
    _menu(false);
    final liste = widget.digerEylemler();
    _sayfa((ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Diğer', style: UzakYazi.h2(_r)),
            const SizedBox(height: UzakBosluk.s8),
            for (final e in liste)
              InkWell(
                borderRadius: BorderRadius.circular(UzakKose.md),
                onTap: () {
                  Navigator.pop(ctx);
                  e.onTap();
                },
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(children: [
                    Icon(e.ikon, size: 20, color: _r.textMuted),
                    const SizedBox(width: UzakBosluk.s12),
                    Expanded(child: Text(e.ad, style: UzakYazi.body(_r))),
                  ]),
                ),
              ),
          ],
        ));
  }

  void _sayfa(Widget Function(BuildContext) icerik) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _r.surfaceRaised,
      constraints: const BoxConstraints(maxWidth: 480),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const _Tutamak(),
            DefaultTextStyle(style: UzakYazi.body(_r), child: icerik(ctx)),
          ]),
        ),
      ),
    );
  }

  void _ayrilipAcSor({bool dosya = false, bool kamera = false}) {
    _menu(false);
    final ne = dosya ? 'Dosya aktarımı' : 'Kamera';
    showDialog(
      context: context,
      builder: (ctx) => UzakDiyalog(
        baslik: '$ne açılsın mı?',
        icerik: Text(
            'Telefonda aynı anda tek bağlantı açılabiliyor. Bu oturum kapanır, '
            '${dosya ? 'dosya aktarımı' : 'kamera'} aynı cihaza açılır.'),
        eylemler: [
          UzakDugme('Vazgeç',
              tur: UzakDugmeTur.metin, onPressed: () => Navigator.pop(ctx)),
          UzakDugme('Devam',
              tur: UzakDugmeTur.birincil,
              onPressed: () {
                Navigator.pop(ctx);
                widget.ayrilipAc(dosya: dosya, kamera: kamera);
              }),
        ],
      ),
    );
  }

  // ---------- görünüm ----------

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, k) {
      final alan = Size(k.maxWidth, k.maxHeight);
      _alanDegisti(alan);
      final mq = MediaQuery.of(context);
      final yan = mq.size.shortestSide >= 600 &&
          mq.orientation == Orientation.landscape;
      final klavyeGorunur = mq.viewInsets.bottom > 0;
      // Klavye ekranı küçültmüyor: düğmeler ve menü klavye + kısayol çubuğunun üstünde kalsın.
      final altBos = klavyeGorunur ? mq.viewInsets.bottom + 50 : 0.0;
      final gorunen = Size(alan.width, math.max(0.0, alan.height - altBos));
      return ValueListenableBuilder<bool>(
        valueListenable: widget.menuAcik,
        builder: (context, menuAcik, _) {
          return AnimatedBuilder(
            animation: Listenable.merge(
                [ffi.ffiModel, ffi.recordingModel, ffi.qualityMonitorModel]),
            builder: (context, _) => Stack(
              children: [
                const Positioned.fill(
                    child: IgnorePointer(child: UzakIsaretKatmani())),
                Positioned(
                  left: 12 + mq.padding.left,
                  top: 14 + mq.padding.top,
                  child: _rozet(),
                ),
                // Klavye açıkken de görünür: web gibi kısayol çubuğu klavyenin hemen üstünde
                if (!menuAcik && (_kisayol || klavyeGorunur) && _klavyeIzinli)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: mq.viewInsets.bottom,
                    child: _kisayolCubugu(mq),
                  ),
                if (menuAcik)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _menu(false),
                      child: const SizedBox.expand(),
                    ),
                  ),
                _yuzenDugmeler(gorunen, mq, menuAcik && yan),
                if (menuAcik)
                  yan
                      ? Positioned(
                          right: 0,
                          top: 0,
                          bottom: mq.viewInsets.bottom,
                          width: 340,
                          child: _menuPanel(mq, yan: true),
                        )
                      : Positioned(
                          left: 0,
                          right: 0,
                          bottom: mq.viewInsets.bottom,
                          child: ConstrainedBox(
                            constraints:
                                BoxConstraints(maxHeight: gorunen.height * 0.85),
                            child: _menuPanel(mq, yan: false),
                          ),
                        ),
              ],
            ),
          );
        },
      );
    });
  }

  // S2 bağlantı rozeti
  Widget _rozet() {
    var yol = kInvalidValueStr;
    try {
      yol = ConnectionTypeState.find(widget.id).direct.value;
    } catch (_) {}
    final q = ffi.qualityMonitorModel.data;
    final ad = yol == ConnectionType.strDirect
        ? 'P2P'
        : yol == ConnectionType.strIndirect
            ? 'Sunucu'
            : '…';
    final renk = yol == ConnectionType.strDirect
        ? _r.online
        : yol == ConnectionType.strIndirect
            ? _r.warning
            : _r.textFaint;
    final fps = (q.fps ?? '').trim();
    final gecikme = (q.delay ?? '').trim();
    final kodek = (q.codecFormat ?? '').trim();
    if (widget.izle) return _izleRozeti(ad, renk);
    return GestureDetector(
      onTap: () async {
        await bind.sessionToggleOption(
            sessionId: ffi.sessionId, value: 'show-quality-monitor');
        ffi.qualityMonitorModel.checkShowQualityMonitor(ffi.sessionId);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: _r.bg.withOpacity(0.88),
          borderRadius: BorderRadius.circular(UzakKose.tam),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          UzakNokta(renk, boyut: 7),
          const SizedBox(width: 6),
          Text(
            '$ad · ${fps.isEmpty ? '–' : fps} fps · ${gecikme.isEmpty ? '–' : gecikme} ms${kodek.isEmpty ? '' : ' · $kodek'}',
            style: UzakYazi.caption(_r, renk: _r.text).copyWith(
                fontSize: 11,
                fontFeatures: const [ui.FontFeature.tabularFigures()]),
          ),
        ]),
      ),
    );
  }

  Widget _izleRozeti(String yol, Color renk) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _r.bg.withOpacity(0.88),
        borderRadius: BorderRadius.circular(UzakKose.tam),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        UzakNokta(_r.danger, boyut: 7),
        const SizedBox(width: 6),
        Text('CANLI',
            style: UzakYazi.caption(_r, renk: _r.danger)
                .copyWith(fontSize: 11, fontWeight: FontWeight.w800)),
        const SizedBox(width: 6),
        Text('İzliyorsun · $yol',
            style: UzakYazi.caption(_r, renk: _r.text).copyWith(fontSize: 11)),
      ]),
    );
  }

  // S10 kısayol çubuğu
  Widget _kisayolCubugu(MediaQueryData mq) {
    final tuslar = <List<Object>>[
      if (mq.viewInsets.bottom > 0) ['⌨ Kapat', widget.klavyeAcKapat],
      ['Esc', () => _tus('VK_ESCAPE')],
      ['Tab', () => _tus('VK_TAB')],
      ['←', () => _tus('VK_LEFT')],
      ['↑', () => _tus('VK_UP')],
      ['↓', () => _tus('VK_DOWN')],
      ['→', () => _tus('VK_RIGHT')],
      ['Del', () => _tus('VK_DELETE')],
      [_mac ? 'Cmd+C' : 'Ctrl+C', () => _tus('VK_C', ctrl: true)],
      [_mac ? 'Cmd+V' : 'Ctrl+V', () => _tus('VK_V', ctrl: true)],
      ['Alt+Tab', () => _tus('VK_TAB', alt: true)],
      [_mac ? 'Cmd' : 'Win', () => _tus('Meta')],
      [_mac ? 'Cmd+Z' : 'Ctrl+Z', () => _tus('VK_Z', ctrl: true)],
      ['F5', () => _tus('VK_F5')],
    ];
    return Container(
      color: const Color(0xEB0F1114),
      padding: EdgeInsets.only(
          left: 8 + mq.padding.left,
          right: 8 + mq.padding.right,
          top: 6,
          bottom: 6 + mq.padding.bottom),
      child: SizedBox(
        height: 34,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: tuslar.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (_, i) => Material(
            color: const Color(0xFF2A2B32),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(UzakKose.sm),
                side: BorderSide(color: _r.border)),
            child: InkWell(
              borderRadius: BorderRadius.circular(UzakKose.sm),
              onTap: tuslar[i][1] as VoidCallback,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Center(
                  child: Text(tuslar[i][0] as String,
                      style: UzakYazi.id(_r, boyut: 12, renk: _r.text)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // S1 sürüklenebilir yüzen düğmeler
  Widget _yuzenDugmeler(Size alan, MediaQueryData mq, bool panelAcik) {
    const cap = 46.0, ara = 10.0;
    final klavye = _klavyeIzinli;
    final yukseklik = klavye ? cap * 2 + ara : cap;
    final solMin = 12 + mq.padding.left, ustMin = 14 + mq.padding.top;
    final genis = math.max(0.0, alan.width - mq.padding.right - 12 - cap - solMin);
    final yuksek = math.max(0.0, alan.height - 14 - yukseklik - ustMin);
    final f = _yuzen ?? const Offset(1, 0);
    var sol = solMin + f.dx * genis;
    final ust = ustMin + f.dy * yuksek;
    if (panelAcik) sol = math.min(sol, alan.width - 340 - 12 - cap);
    Widget dugme(IconData ikon, String ipucu, VoidCallback onTap) => Tooltip(
          message: ipucu,
          child: Material(
            color: _r.bg.withOpacity(0.92),
            shape: CircleBorder(side: BorderSide(color: _r.borderStrong)),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(
                  width: cap,
                  height: cap,
                  child: Icon(ikon, size: 22, color: _r.text)),
            ),
          ),
        );
    return Positioned(
      left: sol,
      top: ust,
      child: GestureDetector(
        onPanUpdate: (d) {
          final o = _yuzen ?? const Offset(1, 0);
          setState(() {
            _yuzen = Offset(
              genis > 0 ? (o.dx + d.delta.dx / genis).clamp(0.0, 1.0) : o.dx,
              yuksek > 0 ? (o.dy + d.delta.dy / yuksek).clamp(0.0, 1.0) : o.dy,
            );
          });
        },
        onPanEnd: (_) {
          final o = _yuzen;
          if (o != null) {
            _ayarYaz(_kYuzen,
                '${o.dx.toStringAsFixed(4)},${o.dy.toStringAsFixed(4)}');
          }
        },
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (klavye) ...[
            dugme(Icons.keyboard_rounded, 'Klavye', () {
              _menu(false);
              widget.klavyeAcKapat();
            }),
            const SizedBox(height: ara),
          ],
          dugme(Icons.menu_rounded, 'Menü',
              () => _menu(!widget.menuAcik.value)),
        ]),
      ),
    );
  }

  Widget _menuPanel(MediaQueryData mq, {required bool yan}) {
    return Material(
      color: const Color(0xFF2A2B32),
      elevation: 16,
      shadowColor: Colors.black,
      shape: RoundedRectangleBorder(
        borderRadius: yan
            ? const BorderRadius.horizontal(left: Radius.circular(18))
            : const BorderRadius.vertical(top: Radius.circular(18)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              14 + (yan ? 0 : mq.padding.left),
              10 + (yan ? mq.padding.top : 0),
              14 + mq.padding.right,
              18 + mq.padding.bottom),
          child: DefaultTextStyle(
            style: UzakYazi.body(_r),
            child: _menuIcerik(yan),
          ),
      ),
    );
  }

  Widget _menuIcerik(bool yan) {
    final m = ffi.ffiModel;
    final pi = m.pi;
    final perms = m.permissions;
    final masaustuPeer = pi.platform == kPeerPlatformWindows ||
        pi.platform == kPeerPlatformLinux ||
        pi.platform == kPeerPlatformMacOS;
    final yerlesim = widget.yerlesim.value;
    final gizlilik = _gizlilikListesi();
    final gizlilikAcik = PrivacyModeState.find(widget.id).isNotEmpty;
    final sesVar = perms['audio'] != false;
    final sesAcik = !bind.sessionGetToggleOptionSync(
        sessionId: ffi.sessionId, arg: 'disable-audio');
    final display = pi.tryGetDisplayIfNotAllDisplay(display: pi.currentDisplay);
    final uydurVar = m.keyboard && pi.resolutions.length > 1 && display != null;
    final kayitVar =
        bind.mainGetLocalOption(key: kOptionHideRecordingButton) != 'Y' &&
            (ffi.recordingModel.start || perms['recording'] != false);

    final hizli = <Widget>[
      if (_klavyeIzinli)
        _Kutu(Icons.keyboard_rounded, 'Klavye', () {
          _menu(false);
          widget.klavyeAcKapat();
        }),
      if (_yapistirVar) _Kutu(Icons.content_paste_rounded, 'Yapıştır', _yapistir),
      _Kutu(Icons.chat_bubble_outline_rounded, 'Sohbet', () {
        _menu(false);
        widget.sohbet();
      }),
    ];

    final oyunAcik = bind.sessionOyunModuAcik(sessionId: ffi.sessionId);
    final bizden = <Widget>[
      if (masaustuPeer && pi.platform == kPeerPlatformWindows && !widget.izle)
        _Arac(Icons.sports_esports_rounded,
            oyunAcik ? 'Oyun modunu kapat' : 'Oyun modu', () async {
          _menu(false);
          final hata = await bind.sessionOyunModu(
              sessionId: ffi.sessionId, ac: !oyunAcik);
          if (hata.isNotEmpty) {
            showToast(hata);
          } else if (oyunAcik) {
            sessionRefreshVideo(ffi.sessionId, pi);
          }
          if (mounted) setState(() {});
        }, secili: oyunAcik),
      if (kayitVar)
        _Arac(
            ffi.recordingModel.start
                ? Icons.stop_circle_outlined
                : Icons.fiber_manual_record_outlined,
            ffi.recordingModel.start ? 'Kaydı durdur' : 'Kaydet', () {
          _menu(false);
          ffi.recordingModel.toggle();
        }, secili: ffi.recordingModel.start),
      if (_ekranSecVar) _Arac(Icons.tv_rounded, 'Ekran seç', _ekranSec),
      if (_klavyeIzinli)
        _Arac(Icons.keyboard_command_key_rounded, 'Kısayollar', () {
          setState(() => _kisayol = !_kisayol);
          _ayarYaz(_kKisayol, _kisayol ? 'Y' : 'N');
        }, secili: _kisayol),
    ];

    final araclar = widget.izle
        ? <Widget>[
            _Arac(Icons.photo_camera_outlined, 'Ekran görüntüsü',
                _ekranGoruntusu),
          ]
        : <Widget>[
      if (masaustuPeer)
        _Arac(Icons.folder_outlined, 'Dosya',
            () => _ayrilipAcSor(dosya: true)),
      if (masaustuPeer)
        _Arac(Icons.terminal_rounded, 'Terminal', () {
          _menu(false);
          connect(context, widget.id,
              isTerminal: true,
              loginMethod: bind.sessionGetCommonSync(
                      sessionId: ffi.sessionId,
                      key: 'login_method',
                      param: '') ??
                  '');
        }),
      _Arac(Icons.photo_camera_outlined, 'Ekran görüntüsü', _ekranGoruntusu),
      if (gizlilik.isNotEmpty)
        _Arac(Icons.lock_outline_rounded, 'Gizlilik modu',
            () => _gizlilik(gizlilik),
            secili: gizlilikAcik),
      if (_klavyeIzinli && (pi.platform == kPeerPlatformLinux || pi.sasEnabled))
        _Arac(Icons.keyboard_alt_outlined, 'Ctrl+Alt+Del', () {
          _menu(false);
          bind.sessionCtrlAltDel(sessionId: ffi.sessionId);
        }),
      if (perms['restart'] != false && masaustuPeer)
        _Arac(Icons.power_settings_new_rounded, 'Yeniden başlat', () {
          _menu(false);
          showRestartRemoteDevice(
              pi, widget.id, ffi.sessionId, ffi.dialogManager);
        }),
      if (masaustuPeer)
        _Arac(Icons.videocam_outlined, 'Kamera',
            () => _ayrilipAcSor(kamera: true)),
      _Arac(Icons.more_horiz_rounded, 'Diğer', _diger),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!yan) const _Tutamak(),
        Align(
          alignment: Alignment.centerRight,
          child: IconButton(
            tooltip: 'Kapat',
            icon: Icon(Icons.close_rounded, color: _r.text),
            onPressed: () => _menu(false),
          ),
        ),
        if (hizli.isNotEmpty) ...[
          const _Baslik('HIZLI', ust: 0),
          _Izgara(hizli, ara: 8),
        ],
        if (!widget.izle) const _Baslik('GÖRÜNTÜ'),
        if (!widget.izle)
        _Segment(
          secenekler: const [
            ['hiz', 'Hız'],
            ['denge', 'Dengeli'],
            ['kalite', 'Kalite'],
            ['oyun', 'Oyun/Film'],
          ],
          secili: _kalite,
          onSec: (v) {
            setState(() => _kalite = v);
            _ayarYaz(_kKalite, v);
            uzakKaliteUygula(ffi, v);
          },
        ),
        const _Baslik('YERLEŞİM'),
        _Segment(
          secenekler: const [
            ['doldur', 'Tam doldur'],
            ['kirp', 'Kırparak'],
            ['sigdir', 'Sığdır'],
          ],
          secili: yerlesim,
          onSec: (v) {
            widget.yerlesim.value = v;
            _ayarYaz(_kYerlesim, v);
            uzakYerlesimUygula(ffi, v);
            setState(() {});
          },
        ),
        if (!widget.izle) ...[
          const _Baslik('KODEK'),
          _Segment(
            secenekler: const [
              ['h264', 'H.264'],
              ['h265', 'H.265'],
            ],
            secili: _ayar(_kKodek, 'h264'),
            onSec: (v) {
              _ayarYaz(_kKodek, v);
              uzakKodekH264(ffi);
              setState(() {});
            },
          ),
        ],
        if (_klavyeIzinli && !m.isPeerAndroid) ...[
          const _Baslik('FARE'),
          _Segment(
            secenekler: const [
              ['dokunma', 'Dokunma'],
              ['touchpad', 'Touchpad'],
            ],
            secili: m.touchMode ? 'dokunma' : 'touchpad',
            onSec: (v) {
              if ((v == 'dokunma') == m.touchMode) return;
              m.toggleTouchMode();
              bind.mainSetLocalOption(
                  key: kOptionTouchMode, value: m.touchMode ? 'Y' : 'N');
              bind.mainSetLocalOption(
                  key: 'uzak-dokunma-kip', value: m.touchMode ? 'Y' : 'N');
              setState(() {});
            },
          ),
        ],
        const _Baslik('SEÇENEKLER'),
        if (sesVar)
          _Anahtar('Ses', sesAcik, (v) async {
            await bind.sessionToggleOption(
                sessionId: ffi.sessionId, value: 'disable-audio');
            setState(() {});
          }),
        if (_klavyeIzinli && !m.isPeerAndroid)
          _Anahtar('Otomatik klavye', _ayar(_kOtoKlavye, 'Y') == 'Y', (v) {
            _ayarYaz(_kOtoKlavye, v ? 'Y' : 'N');
            setState(() {});
          }),
        if (_klavyeIzinli && !m.isPeerAndroid)
          _Anahtar('Kendi klavyemle yaz', _ayar('uzak-yerel-klavye', 'Y') == 'Y', (v) {
            _ayarYaz('uzak-yerel-klavye', v ? 'Y' : 'N');
            setState(() {});
          }),
        if (uydurVar)
          _Anahtar('PC çözünürlüğünü uydur', _ayar(_kUydur, 'N') == 'Y', (v) {
            _ayarYaz(_kUydur, v ? 'Y' : 'N');
            uzakUydur(ffi, _alan, geriAl: !v);
            setState(() {});
          }),
        if (bizden.isNotEmpty) ...[
          const _Baslik('BİZDEN'),
          _Izgara(bizden),
        ],
        _Baslik(widget.izle ? 'ARAÇLAR' : 'RUSTDESK ARAÇLARI'),
        _Izgara(araclar),
        const SizedBox(height: 10),
        SizedBox(
          height: 44,
          child: OutlinedButton(
            onPressed: () {
              _menu(false);
              widget.ayril();
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: _r.danger,
              side: BorderSide(color: _r.danger.withOpacity(0.33)),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(UzakKose.md)),
              textStyle:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            child: const Text('Ayrıl'),
          ),
        ),
      ],
    );
  }
}

// ---------------- küçük parçalar ----------------

class _Tutamak extends StatelessWidget {
  const _Tutamak();
  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 40,
          height: 4,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
              color: _r.borderStrong, borderRadius: BorderRadius.circular(2)),
        ),
      );
}

class _Baslik extends StatelessWidget {
  final String metin;
  final double ust;
  const _Baslik(this.metin, {this.ust = 12});
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: ust, bottom: 6),
        child: Text(metin,
            style: UzakYazi.caption(_r)
                .copyWith(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.5)),
      );
}

class _Izgara extends StatelessWidget {
  final List<Widget> cocuklar;
  final double ara;
  const _Izgara(this.cocuklar, {this.ara = 6});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, k) {
        final w = (k.maxWidth - ara * 3) / 4;
        return Wrap(
          spacing: ara,
          runSpacing: ara,
          children: [for (final c in cocuklar) SizedBox(width: w, child: c)],
        );
      });
}

class _Kutu extends StatelessWidget {
  final IconData ikon;
  final String ad;
  final VoidCallback onTap;
  const _Kutu(this.ikon, this.ad, this.onTap);
  @override
  Widget build(BuildContext context) => Material(
        color: _r.surfaceRaised,
        borderRadius: BorderRadius.circular(UzakKose.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(UzakKose.md),
          onTap: onTap,
          child: SizedBox(
            height: 62,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(ikon, size: 22, color: _r.text),
              const SizedBox(height: 5),
              Text(ad,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UzakYazi.caption(_r, renk: _r.text)
                      .copyWith(fontSize: 11, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );
}

class _Arac extends StatelessWidget {
  final IconData ikon;
  final String ad;
  final VoidCallback onTap;
  final bool secili;
  const _Arac(this.ikon, this.ad, this.onTap, {this.secili = false});
  @override
  Widget build(BuildContext context) => Material(
        color: secili ? _r.accentSoft : _r.surfaceRaised,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 58),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
              child:
                  Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(ikon, size: 20, color: secili ? _r.accent : _r.textMuted),
                const SizedBox(height: 4),
                Text(ad,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: UzakYazi.caption(_r,
                            renk: secili ? _r.accent : _r.textMuted)
                        .copyWith(fontSize: 10.5, height: 1.2)),
              ]),
            ),
          ),
        ),
      );
}

class _Segment extends StatelessWidget {
  final List<List<String>> secenekler;
  final String secili;
  final ValueChanged<String> onSec;
  const _Segment(
      {required this.secenekler, required this.secili, required this.onSec});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
            color: _r.surfaceSunk, borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          for (final s in secenekler)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSec(s[0]),
                child: AnimatedContainer(
                  duration: UzakSure.hizli,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: s[0] == secili ? _r.border : Colors.transparent,
                    borderRadius: BorderRadius.circular(UzakKose.sm),
                  ),
                  child: Text(s[1],
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: UzakYazi.caption(_r,
                              renk: s[0] == secili ? _r.text : _r.textMuted)
                          .copyWith(fontWeight: FontWeight.w600)),
                ),
              ),
            ),
        ]),
      );
}

class _Anahtar extends StatelessWidget {
  final String ad;
  final bool deger;
  final ValueChanged<bool> onDegis;
  const _Anahtar(this.ad, this.deger, this.onDegis);
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => onDegis(!deger),
        child: Container(
          decoration:
              BoxDecoration(border: Border(top: BorderSide(color: _r.border))),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(
                child: Text(ad,
                    style: UzakYazi.body(_r).copyWith(fontSize: 13))),
            Switch(
              value: deger,
              onChanged: onDegis,
              activeColor: _r.accent,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ]),
        ),
      );
}

class _SecimKutu extends StatelessWidget {
  final String metin;
  final String alt;
  final bool secili;
  final VoidCallback onTap;
  const _SecimKutu(
      {required this.metin,
      required this.alt,
      required this.secili,
      required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
        color: secili ? _r.accentSoft : _r.surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(UzakKose.md),
            side: BorderSide(color: secili ? _r.accent : _r.border)),
        child: InkWell(
          borderRadius: BorderRadius.circular(UzakKose.md),
          onTap: onTap,
          child: SizedBox(
            width: 96,
            height: 64,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(metin,
                  style: UzakYazi.h2(_r, renk: secili ? _r.accent : _r.text)),
              Text(alt, style: UzakYazi.caption(_r)),
            ]),
          ),
        ),
      );
}
