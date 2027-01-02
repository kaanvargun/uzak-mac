// Uzak: zorunlu hesap girişi, kayıtlı hesaplar arası geçiş ve "Cihazlarım" listesi.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/hbbs/hbbs.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../utils/http_service.dart' as http;
import 'uzak_tema.dart';

/// Kayıtlı bir hesap. Jeton diskte RustDesk yapılandırma şifrelemesiyle saklanır
/// (Rust tarafı 'uzak-hesaplar' ve 'access_token' yerel ayarlarını şifreler).
class UzakHesap {
  final String ad;
  final String jeton;
  final String bilgi; // user_info JSON
  UzakHesap(this.ad, this.jeton, this.bilgi);

  Map<String, dynamic> toJson() => {'ad': ad, 'jeton': jeton, 'bilgi': bilgi};
}

class UzakHesaplar {
  static const _anahtar = 'uzak-hesaplar';

  static List<UzakHesap> liste() {
    try {
      final ham = bind.mainGetLocalOption(key: _anahtar);
      if (ham.isEmpty) return [];
      final l = jsonDecode(ham);
      if (l is! List) return [];
      return l
          .whereType<Map>()
          .map((m) => UzakHesap((m['ad'] ?? '').toString(),
              (m['jeton'] ?? '').toString(), (m['bilgi'] ?? '').toString()))
          .where((h) => h.ad.isNotEmpty && h.jeton.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('Uzak hesap listesi okunamadı: $e');
      return [];
    }
  }

  static Future<void> _yaz(List<UzakHesap> l) => bind.mainSetLocalOption(
      key: _anahtar, value: jsonEncode(l.map((h) => h.toJson()).toList()));

  static bool _ayni(String a, String b) => a.toLowerCase() == b.toLowerCase();

  /// Etkin oturumu (access_token + user_info) listeye ekler ya da günceller.
  static Future<void> etkiniKaydet() async {
    final jeton = bind.mainGetLocalOption(key: 'access_token');
    final ad = gFFI.userModel.userName.value;
    if (jeton.isEmpty || ad.isEmpty) return;
    final bilgi = bind.mainGetLocalOption(key: 'user_info');
    final l = liste()..removeWhere((h) => _ayni(h.ad, ad));
    l.insert(0, UzakHesap(ad, jeton, bilgi));
    await _yaz(l);
  }

  static Future<void> kaldir(String ad) async {
    final l = liste()..removeWhere((h) => _ayni(h.ad, ad));
    await _yaz(l);
  }

  /// Kayıtlı hesaba geçer: bu cihazı o hesaba bağlar (API), jetonu etkinleştirir,
  /// servis tarafındaki 'uzak-hesap' ayarı userModel üzerinden güncellenir.
  static Future<bool> gec(UzakHesap h) async {
    if (_ayni(h.ad, gFFI.userModel.userName.value)) return true;
    await etkiniKaydet();
    try {
      final url = await bind.mainGetApiServer();
      final r = await http
          .post(Uri.parse('$url/api/uzak/etkin'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${h.jeton}',
              },
              body: '{}')
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 401) {
        await kaldir(h.ad);
        showToast('${h.ad}: oturum süresi dolmuş, yeniden giriş yapın');
        return false;
      }
      if (r.statusCode != 200) {
        showToast('Hesap değiştirilemedi (HTTP ${r.statusCode})');
        return false;
      }
    } catch (e) {
      showToast('Sunucuya ulaşılamadı');
      return false;
    }
    await bind.mainSetLocalOption(key: 'access_token', value: h.jeton);
    await bind.mainSetLocalOption(key: 'user_info', value: h.bilgi);
    gFFI.userModel.refreshCurrentUser();
    return true;
  }

  /// gec() + geçiş olduysa "Artık X hesabındasın" bildirimi.
  static Future<bool> gecVeBildir(UzakHesap h) async {
    final zatenEtkin = _ayni(h.ad, gFFI.userModel.userName.value);
    final ok = await gec(h);
    if (ok && !zatenEtkin) showToast('Artık ${h.ad} hesabındasın');
    return ok;
  }

  /// Etkin hesaptan çıkar; başka kayıtlı hesap varsa ona geçer.
  static Future<void> cikis() async {
    final ad = gFFI.userModel.userName.value;
    await gFFI.userModel.logOut();
    await kaldir(ad);
    for (final h in liste()) {
      if (await gec(h)) return;
    }
  }

  static Future<void> hesapEkle(BuildContext context) async {
    await etkiniKaydet();
    if (!context.mounted) return;
    final r = UzakRenk.of(context);
    await showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: r.surfaceRaised,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(UzakKose.lg),
          side: BorderSide(color: r.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 400,
          height: 540,
          child: UzakGirisSayfasi(
            onBasarili: () => Navigator.of(ctx).pop(),
            onIptal: () => Navigator.of(ctx).pop(),
          ),
        ),
      ),
    );
  }
}

/// Giriş / kayıt ekranı. Başarılı girişte userModel.userName dolar, ana ekran açılır.
class UzakGirisSayfasi extends StatefulWidget {
  final VoidCallback? onBasarili;
  final VoidCallback? onIptal;

  /// Telefon/tablet: dar ekrana sığar, mobil metinler.
  final bool mobil;
  const UzakGirisSayfasi(
      {Key? key, this.onBasarili, this.onIptal, this.mobil = false})
      : super(key: key);

  @override
  State<UzakGirisSayfasi> createState() => _UzakGirisSayfasiState();
}

class _UzakGirisSayfasiState extends State<UzakGirisSayfasi> {
  final _ad = TextEditingController();
  final _sifre = TextEditingController();
  final _sifre2 = TextEditingController();
  bool _kayit = false;
  bool _mesgul = false;
  String _hata = '';

  @override
  void dispose() {
    _ad.dispose();
    _sifre.dispose();
    _sifre2.dispose();
    super.dispose();
  }

  Future<void> _gonder() async {
    if (_mesgul) return;
    final ad = _ad.text.trim();
    final sifre = _sifre.text;
    if (ad.isEmpty || sifre.isEmpty) {
      setState(() => _hata = 'Kullanıcı adı ve şifre gerekli');
      return;
    }
    if (_kayit && sifre != _sifre2.text) {
      setState(() => _hata = 'Şifreler aynı değil');
      return;
    }
    setState(() {
      _mesgul = true;
      _hata = '';
    });
    try {
      final url = await bind.mainGetApiServer();
      if (_kayit) {
        final r = await http.post(Uri.parse('$url/api/register'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'username': ad, 'password': sifre}));
        Map<String, dynamic> j = {};
        try {
          j = jsonDecode(decode_http_response(r));
        } catch (_) {}
        if (r.statusCode != 200 || j['error'] != null) {
          throw RequestException(
              r.statusCode, (j['error'] ?? 'HTTP ${r.statusCode}').toString());
        }
      }
      final resp = await gFFI.userModel.login(LoginRequest(
          username: ad,
          password: sifre,
          id: await bind.mainGetMyId(),
          uuid: await bind.mainGetUuid(),
          autoLogin: true,
          type: HttpType.kAuthReqTypeAccount));
      if (resp.type == HttpType.kAuthResTypeToken &&
          resp.access_token != null) {
        await bind.mainSetLocalOption(
            key: 'access_token', value: resp.access_token!);
        // user_info ve uzak-hesap, login() içinde (_parseAndUpdateUser) yazıldı.
        await UzakHesaplar.etkiniKaydet();
        widget.onBasarili?.call();
      } else {
        throw RequestException(0, 'Beklenmeyen yanıt');
      }
    } on RequestException catch (e) {
      setState(() => _hata = e.cause.isEmpty ? 'Giriş başarısız' : e.cause);
    } catch (e) {
      setState(() => _hata = 'Sunucuya ulaşılamadı');
    } finally {
      if (mounted) setState(() => _mesgul = false);
    }
  }

  Widget _alan(UzakRenk r, TextEditingController c, String etiket,
      {bool gizli = false, bool odak = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: UzakBosluk.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(etiket,
              style: UzakYazi.small(r, renk: r.text)
                  .copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          TextField(
            controller: c,
            obscureText: gizli,
            autofocus: odak,
            enabled: !_mesgul,
            onSubmitted: (_) => _gonder(),
            cursorColor: r.text,
            style: UzakYazi.body(r),
            decoration: uzakAlanSusu(r, hata: _hata.isNotEmpty),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    final diyalog = widget.onIptal != null;
    return Container(
      color: diyalog ? r.surfaceRaised : r.bg,
      alignment: Alignment.center,
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle(
          style: UzakYazi.body(r),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(UzakBosluk.s24),
            child: ConstrainedBox(
              constraints: widget.mobil
                  ? const BoxConstraints(maxWidth: 340)
                  : const BoxConstraints.tightFor(width: 340),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: r.surface,
                        borderRadius: BorderRadius.circular(UzakKose.lg),
                        border: Border.all(color: r.border),
                      ),
                      child: Icon(
                          widget.mobil
                              ? Icons.connected_tv_rounded
                              : Icons.desktop_windows_rounded,
                          color: r.text,
                          size: 28),
                    ),
                  ),
                  const SizedBox(height: UzakBosluk.s16),
                  Text(
                      diyalog
                          ? 'Hesap ekle'
                          : (widget.mobil ? 'Uzak\'a giriş yap' : 'Uzak'),
                      textAlign: TextAlign.center, style: UzakYazi.display(r)),
                  const SizedBox(height: UzakBosluk.s4),
                  Text(
                    _kayit
                        ? 'Yeni hesap oluştur'
                        : (widget.mobil && !diyalog
                            ? 'Cihazların hesabında; giriş yapınca listelenir.'
                            : 'Devam etmek için hesabına giriş yap'),
                    textAlign: TextAlign.center,
                    style: UzakYazi.body(r, renk: r.textMuted),
                  ),
                  const SizedBox(height: UzakBosluk.s24),
                  _alan(r, _ad, 'Kullanıcı adı', odak: true),
                  _alan(r, _sifre, widget.mobil ? 'Parola' : 'Şifre',
                      gizli: true),
                  if (_kayit)
                    _alan(r, _sifre2,
                        widget.mobil ? 'Parola (tekrar)' : 'Şifre (tekrar)',
                        gizli: true),
                  if (_hata.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: UzakBosluk.s12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.error_outline_rounded,
                              size: 16, color: r.danger),
                          const SizedBox(width: 6),
                          Expanded(
                              child: Text(_hata,
                                  style: UzakYazi.small(r, renk: r.danger))),
                        ],
                      ),
                    ),
                  UzakDugme(_kayit ? 'Kayıt ol' : 'Giriş yap',
                      tur: UzakDugmeTur.birincil,
                      genis: true,
                      yukleniyor: _mesgul,
                      onPressed: _gonder),
                  if (widget.mobil) ...[
                    const SizedBox(height: UzakBosluk.s12),
                    Text('Kendi cihazlarına parolasız bağlanırsın (bilet)',
                        textAlign: TextAlign.center,
                        style: UzakYazi.small(r)),
                  ],
                  const SizedBox(height: UzakBosluk.s8),
                  UzakDugme(
                      _kayit
                          ? 'Hesabın var mı? Giriş yap'
                          : 'Hesabın yok mu? Kayıt ol',
                      tur: UzakDugmeTur.metin,
                      onPressed: _mesgul
                          ? null
                          : () => setState(() {
                                _kayit = !_kayit;
                                _hata = '';
                              })),
                  if (widget.mobil)
                    UzakDugme('Gizlilik politikası',
                        tur: UzakDugmeTur.metin,
                        onPressed: () => launchUrl(
                            Uri.parse('https://uzak.vargun.net/gizlilik'),
                            mode: LaunchMode.externalApplication)),
                  if (diyalog)
                    UzakDugme('İptal',
                        tur: UzakDugmeTur.metin,
                        onPressed: _mesgul ? null : widget.onIptal),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Cihaz {
  final String id;
  final String ad;
  final String os;
  final bool cevrimici;
  final bool buCihaz;
  final int sonGorulme;
  _Cihaz(this.id, this.ad, this.os, this.cevrimici, this.buCihaz,
      this.sonGorulme);
}

enum _DigerDurum { tamam, suresiDolmus, hata }

class _DigerHesap {
  final UzakHesap hesap;
  final _DigerDurum durum;
  final List<_Cihaz> cihazlar;
  _DigerHesap(this.hesap, this.durum, this.cihazlar);
}

IconData uzakCihazIkonu(String os) {
  final o = os.toLowerCase();
  if (o.contains('android') || o.contains('ios')) {
    return Icons.smartphone_rounded;
  }
  if (o.contains('mac')) return Icons.laptop_mac_rounded;
  if (o.contains('linux')) return Icons.computer_rounded;
  return Icons.desktop_windows_rounded;
}

/// Ana ekrandaki "Cihazlarım" listesi: hesaba bağlı cihazlar, çevrimiçiler üstte, tek tıkla bağlan.
class CihazlarimPaneli extends StatefulWidget {
  /// Hesaptaki (etkin hesap) cihaz ID'leri; ana ekran "Son bağlantılar"da çakışanları gizler.
  static final idler = ValueNotifier<Set<String>>(<String>{});

  /// Başlıktaki arama/ID alanının metni: cihazlar süzülür.
  final ValueListenable<String>? arama;

  /// "ID ile bağlan" yardımı: arama alanına odaklanır.
  final VoidCallback? idOdakla;
  const CihazlarimPaneli({Key? key, this.arama, this.idOdakla})
      : super(key: key);

  @override
  State<CihazlarimPaneli> createState() => _CihazlarimPaneliState();
}

class _CihazlarimPaneliState extends State<CihazlarimPaneli> {
  static const double _aralik = UzakBosluk.s16;

  List<_Cihaz> _liste = [];
  bool _yuklendi = false;
  String _hata = '';
  Map<String, _DigerHesap> _diger = {};
  final Set<String> _acik = {};
  final _digerAnahtar = GlobalKey();
  Timer? _zamanlayici;
  Worker? _hesapIzleyici;

  @override
  void initState() {
    super.initState();
    widget.arama?.addListener(_aramaDegisti);
    _yenile();
    _zamanlayici =
        Timer.periodic(const Duration(seconds: 15), (_) => _yenile());
    // Hesap değişince listeyi yenile (jeton userName'den hemen sonra yazılır).
    _hesapIzleyici = ever(gFFI.userModel.userName, (_) {
      if (mounted) setState(() => _yuklendi = false);
      Future.delayed(const Duration(milliseconds: 600), _yenile);
    });
  }

  @override
  void dispose() {
    widget.arama?.removeListener(_aramaDegisti);
    _zamanlayici?.cancel();
    _hesapIzleyici?.dispose();
    super.dispose();
  }

  void _aramaDegisti() {
    if (mounted) setState(() {});
  }

  String get _ara => (widget.arama?.value ?? '').trim().toLowerCase();

  bool _eslesir(_Cihaz c) {
    final a = _ara;
    if (a.isEmpty) return true;
    final aId = a.replaceAll(' ', '');
    if (c.ad.toLowerCase().contains(a)) return true;
    return aId.isNotEmpty && c.id.contains(aId);
  }

  List<_Cihaz> _cihazlariCoz(Map j) {
    final l = <_Cihaz>[];
    for (final d in (j['cihazlar'] as List? ?? [])) {
      l.add(_Cihaz(
          (d['id'] ?? '').toString(),
          (d['ad'] ?? '').toString(),
          (d['os'] ?? '').toString(),
          d['cevrimici'] == true,
          d['bu_cihaz'] == true,
          num.tryParse('${d['son_gorulme'] ?? 0}')?.toInt() ?? 0));
    }
    // Çevrimiçiler önde, bu cihaz en sonda
    l.sort((a, b) {
      if (a.buCihaz != b.buCihaz) return a.buCihaz ? 1 : -1;
      if (a.cevrimici != b.cevrimici) return a.cevrimici ? -1 : 1;
      return a.ad.toLowerCase().compareTo(b.ad.toLowerCase());
    });
    return l;
  }

  Future<void> _yenile() async {
    if (!gFFI.userModel.isLogin) return;
    try {
      final url = await bind.mainGetApiServer();
      final h = getHttpHeaders();
      h['Content-Type'] = 'application/json';
      final r = await http
          .post(Uri.parse('$url/api/uzak/cihazlar'), headers: h, body: '{}')
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 401) {
        // Oturum geçersiz: giriş ekranına dön
        await gFFI.userModel.reset(resetOther: true);
        return;
      }
      final j = jsonDecode(decode_http_response(r));
      if (j is! Map || j['error'] != null) {
        throw (j is Map ? j['error'] : null) ?? 'HTTP ${r.statusCode}';
      }
      final l = _cihazlariCoz(j);
      CihazlarimPaneli.idler.value = l.map((c) => c.id).toSet();
      if (mounted) {
        setState(() {
          _liste = l;
          _yuklendi = true;
          _hata = '';
        });
      }
    } catch (e) {
      debugPrint('Cihazlarım alınamadı: $e');
      if (mounted) {
        setState(() {
          _yuklendi = true;
          _hata = 'Cihaz listesi alınamadı';
        });
      }
    }
    await _digerleriYenile();
  }

  Future<_DigerHesap> _digerCek(UzakHesap h) async {
    try {
      final url = await bind.mainGetApiServer();
      final r = await http
          .post(Uri.parse('$url/api/uzak/cihazlar'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${h.jeton}',
              },
              body: '{}')
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 401) {
        return _DigerHesap(h, _DigerDurum.suresiDolmus, []);
      }
      final j = jsonDecode(decode_http_response(r));
      if (j is! Map || j['error'] != null) {
        return _DigerHesap(h, _DigerDurum.hata, []);
      }
      return _DigerHesap(h, _DigerDurum.tamam,
          _cihazlariCoz(j).where((c) => !c.buCihaz).toList());
    } catch (e) {
      debugPrint('Diğer hesap cihazları alınamadı: $e');
      return _DigerHesap(h, _DigerDurum.hata, []);
    }
  }

  Future<void> _digerleriYenile() async {
    final etkin = gFFI.userModel.userName.value.toLowerCase();
    final hesaplar = UzakHesaplar.liste()
        .where((h) => h.ad.toLowerCase() != etkin)
        .toList();
    final yeni = <String, _DigerHesap>{};
    await Future.wait(hesaplar.map((h) async {
      yeni[h.ad.toLowerCase()] = await _digerCek(h);
    }));
    if (mounted) setState(() => _diger = yeni);
  }

  Future<void> _adDegistir(_Cihaz c) async {
    final ctl = TextEditingController(text: c.ad);
    final r = UzakRenk.of(context);
    final yeni = await showDialog<String>(
      context: context,
      builder: (ctx) => UzakDiyalog(
        baslik: 'Cihazın adı',
        icerik: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctl,
              autofocus: true,
              maxLength: 40,
              cursorColor: r.text,
              style: UzakYazi.body(r),
              decoration: uzakAlanSusu(r, ipucu: formatID(c.id)),
              onSubmitted: (v) => Navigator.of(ctx).pop(v),
            ),
            const SizedBox(height: UzakBosluk.s8),
            Text('Boş bırakırsan bilgisayarın kendi adı kullanılır',
                style: UzakYazi.small(r)),
          ],
        ),
        eylemler: [
          UzakDugme('Vazgeç',
              tur: UzakDugmeTur.metin,
              onPressed: () => Navigator.of(ctx).pop()),
          UzakDugme('Kaydet',
              tur: UzakDugmeTur.birincil,
              onPressed: () => Navigator.of(ctx).pop(ctl.text)),
        ],
      ),
    );
    if (yeni == null) return;
    try {
      final url = await bind.mainGetApiServer();
      final h = getHttpHeaders();
      h['Content-Type'] = 'application/json';
      final resp = await http
          .post(Uri.parse('$url/api/uzak/cihaz-ad'),
              headers: h, body: jsonEncode({'id': c.id, 'ad': yeni.trim()}))
          .timeout(const Duration(seconds: 10));
      final j = jsonDecode(decode_http_response(resp));
      if (j is! Map || j['ok'] != true) {
        throw (j is Map ? j['error'] : null) ?? 'HTTP ${resp.statusCode}';
      }
      await _yenile();
    } catch (e) {
      showToast('Ad kaydedilemedi: $e');
    }
  }

  Future<void> _digerOnay(UzakHesap h, _Cihaz c) async {
    final r = UzakRenk.of(context);
    final tamam = await showDialog<bool>(
      context: context,
      builder: (ctx) => UzakDiyalog(
        baslik: '${h.ad} hesabına geçilsin mi?',
        icerik: Text(
            '${h.ad} hesabına geçilecek; bu bilgisayar da ${h.ad} hesabının cihazları arasında görünecek.',
            style: UzakYazi.body(r, renk: r.textMuted)),
        eylemler: [
          UzakDugme('Vazgeç',
              tur: UzakDugmeTur.metin,
              onPressed: () => Navigator.of(ctx).pop(false)),
          UzakDugme('Geç ve bağlan',
              tur: UzakDugmeTur.birincil,
              onPressed: () => Navigator.of(ctx).pop(true)),
        ],
      ),
    );
    if (tamam != true) return;
    if (!await UzakHesaplar.gecVeBildir(h)) return;
    if (mounted) connect(context, c.id);
  }

  Widget _izgara(List<Widget> Function(double kartGenislik) cocuklar) {
    return LayoutBuilder(builder: (context, k) {
      final n = ((k.maxWidth + _aralik) / (UzakBosluk.kartMin + _aralik))
          .floor()
          .clamp(1, 8);
      final w = (k.maxWidth - _aralik * (n - 1)) / n;
      return Wrap(
        spacing: _aralik,
        runSpacing: _aralik,
        children: cocuklar(w),
      );
    });
  }

  Widget _iskeletKart(UzakRenk r, double w) {
    return SizedBox(
      width: w,
      child: Container(
        padding: const EdgeInsets.all(UzakBosluk.s16),
        decoration: BoxDecoration(
          color: r.surface,
          borderRadius: BorderRadius.circular(UzakKose.lg),
          border: Border.all(color: r.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const UzakIskelet(genislik: 40, yukseklik: 40),
              const SizedBox(width: UzakBosluk.s12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  UzakIskelet(genislik: 110, yukseklik: 14),
                  SizedBox(height: UzakBosluk.s8),
                  UzakIskelet(genislik: 70, yukseklik: 10),
                ],
              ),
            ]),
            const SizedBox(height: UzakBosluk.s12),
            const UzakIskelet(yukseklik: 36),
          ],
        ),
      ),
    );
  }

  Widget _durumSatiri(UzakRenk r, _Cihaz c) {
    if (c.buCihaz || c.cevrimici) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          UzakNokta(r.online),
          const SizedBox(width: 6),
          Text('Çevrimiçi', style: UzakYazi.small(r)),
        ],
      );
    }
    return Text(uzakGoreli(c.sonGorulme),
        maxLines: 1, overflow: TextOverflow.ellipsis, style: UzakYazi.small(r));
  }

  Widget _kartMenusu(UzakRenk r, _Cihaz c) {
    return SizedBox(
      width: 28,
      height: 28,
      child: PopupMenuButton<String>(
        tooltip: 'Diğer işlemler',
        padding: EdgeInsets.zero,
        iconSize: 20,
        icon: Icon(Icons.more_horiz_rounded, size: 20, color: r.textMuted),
        color: r.surfaceRaised,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: UzakMenu.sekil(r),
        itemBuilder: (_) => [
          PopupMenuItem<String>(
            value: 'ad',
            child: Row(children: [
              Icon(Icons.edit_outlined, size: 18, color: r.textMuted),
              const SizedBox(width: UzakBosluk.s12),
              Text('Adını değiştir', style: UzakYazi.body(r)),
            ]),
          ),
          PopupMenuItem<String>(
            value: 'id',
            child: Row(children: [
              Icon(Icons.copy_rounded, size: 18, color: r.textMuted),
              const SizedBox(width: UzakBosluk.s12),
              Text('ID\'yi kopyala', style: UzakYazi.body(r)),
            ]),
          ),
        ],
        onSelected: (v) {
          if (v == 'ad') {
            _adDegistir(c);
          } else {
            Clipboard.setData(ClipboardData(text: c.id));
            showToast('ID kopyalandı');
          }
        },
      ),
    );
  }

  Widget _kart(BuildContext context, UzakRenk r, _Cihaz c, double w,
      {UzakHesap? diger}) {
    final ad = c.ad.isEmpty ? formatID(c.id) : c.ad;
    final tiklanir = !c.buCihaz;
    final cevrimdisi = !c.cevrimici && !c.buCihaz;
    void baglan() =>
        diger == null ? connect(context, c.id) : _digerOnay(diger, c);
    Widget kart = UzakHover(
      builder: (context, hover) => Container(
        decoration: BoxDecoration(
          color: r.surface,
          borderRadius: BorderRadius.circular(UzakKose.lg),
          border: Border.all(
              color: hover && tiklanir ? r.borderStrong : r.border),
          boxShadow: UzakGolge.kart(r),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(UzakKose.lg),
            hoverColor: Colors.transparent,
            focusColor: r.focus.withOpacity(0.12),
            onTap: tiklanir ? baglan : null,
            child: Padding(
              padding: const EdgeInsets.all(UzakBosluk.s16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: r.surfaceSunk,
                          borderRadius: BorderRadius.circular(UzakKose.sm),
                        ),
                        child: Icon(uzakCihazIkonu(c.os),
                            color: r.text, size: 22),
                      ),
                      const SizedBox(width: UzakBosluk.s12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(ad,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: UzakYazi.h2(r)),
                            _durumSatiri(r, c),
                          ],
                        ),
                      ),
                      if (diger == null) _kartMenusu(r, c),
                    ],
                  ),
                  const SizedBox(height: UzakBosluk.s12),
                  SizedBox(
                    height: 36,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(formatID(c.id),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: UzakYazi.id(r)),
                        ),
                        if (c.buCihaz)
                          const UzakRozet('Bu cihaz')
                        else if (c.cevrimici)
                          UzakDugme('Bağlan',
                              kucuk: true,
                              tur: hover
                                  ? UzakDugmeTur.birincil
                                  : UzakDugmeTur.ikincil,
                              onPressed: baglan),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (cevrimdisi) {
      kart = Tooltip(
          message: 'Yine de dene',
          waitDuration: const Duration(milliseconds: 600),
          child: Opacity(opacity: 0.7, child: kart));
    }
    return SizedBox(width: w, child: kart);
  }

  Widget _cip(UzakRenk r,
      {required Widget onek,
      required String etiket,
      bool aktif = false,
      VoidCallback? onTap}) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(UzakKose.sm),
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.only(left: 6, right: UzakBosluk.s12),
          decoration: BoxDecoration(
            color: aktif ? r.accentSoft : r.surface,
            borderRadius: BorderRadius.circular(UzakKose.sm),
            border: Border.all(
                color: aktif ? r.accent.withOpacity(0.4) : r.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              onek,
              const SizedBox(width: UzakBosluk.s8),
              Text(etiket,
                  style: UzakYazi.small(r, renk: r.text).copyWith(
                      fontWeight: aktif ? FontWeight.w700 : FontWeight.w500)),
              if (aktif) ...[
                const SizedBox(width: 6),
                Icon(Icons.check_rounded, size: 16, color: r.accent),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _hesapSeridi(UzakRenk r) {
    final etkin = gFFI.userModel.userName.value;
    final hesaplar = UzakHesaplar.liste();
    if (etkin.isNotEmpty &&
        !hesaplar.any((h) => h.ad.toLowerCase() == etkin.toLowerCase())) {
      hesaplar.insert(0, UzakHesap(etkin, '', ''));
    }
    return Wrap(
      spacing: UzakBosluk.s8,
      runSpacing: UzakBosluk.s8,
      children: [
        for (final h in hesaplar)
          () {
            final aktif = h.ad.toLowerCase() == etkin.toLowerCase();
            return _cip(r,
                onek: UzakAvatar(h.ad, boyut: 24),
                etiket: h.ad,
                aktif: aktif,
                onTap: aktif ? null : () => UzakHesaplar.gecVeBildir(h));
          }(),
        _cip(r,
            onek: SizedBox(
                width: 24,
                height: 24,
                child: Icon(Icons.add_rounded, size: 18, color: r.textMuted)),
            etiket: 'Hesap ekle',
            onTap: () => UzakHesaplar.hesapEkle(context)),
      ],
    );
  }

  void _digerleriGoster(_DigerHesap d) {
    setState(() => _acik.add(d.hesap.ad.toLowerCase()));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _digerAnahtar.currentContext;
      if (c != null) {
        Scrollable.ensureVisible(c, duration: UzakSure.yavas, curve: UzakSure.egri);
      }
    });
  }

  List<_DigerHesap> _digerListesi() {
    final l = _diger.values.toList();
    l.sort((a, b) =>
        a.hesap.ad.toLowerCase().compareTo(b.hesap.ad.toLowerCase()));
    return l;
  }

  /// Boş durum: aynı üçlü büyük.
  Widget _bos(UzakRenk r, List<_DigerHesap> digerler) {
    return Container(
      padding: const EdgeInsets.all(UzakBosluk.s24),
      margin: const EdgeInsets.only(bottom: _aralik),
      decoration: BoxDecoration(
        color: r.surface,
        borderRadius: BorderRadius.circular(UzakKose.lg),
        border: Border.all(color: r.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Bu hesapta başka cihaz yok', style: UzakYazi.h2(r)),
          const SizedBox(height: UzakBosluk.s4),
          Text(
              'Diğer bilgisayarında Uzak\'a aynı hesapla giriş yap; burada görünür ve tek tıkla bağlanırsın.',
              style: UzakYazi.body(r, renk: r.textMuted)),
          const SizedBox(height: UzakBosluk.s16),
          Wrap(
            spacing: UzakBosluk.s8,
            runSpacing: UzakBosluk.s8,
            children: [
              for (final d in digerler)
                UzakDugme('${d.hesap.ad} hesabına bak',
                    ikon: Icons.swap_horiz_rounded,
                    onPressed: () => _digerleriGoster(d)),
              UzakDugme('Hesap ekle',
                  ikon: Icons.person_add_alt_1_outlined,
                  onPressed: () => UzakHesaplar.hesapEkle(context)),
              UzakDugme('ID ile bağlan',
                  ikon: Icons.tag_rounded, onPressed: widget.idOdakla),
            ],
          ),
        ],
      ),
    );
  }

  /// Liste sonunda "Aradığın cihaz burada değil mi?" satırı.
  Widget _yardim(UzakRenk r, List<_DigerHesap> digerler) {
    return Padding(
      padding: const EdgeInsets.only(top: UzakBosluk.s16),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: UzakBosluk.s4,
        runSpacing: UzakBosluk.s4,
        children: [
          Text('Aradığın cihaz burada değil mi?', style: UzakYazi.small(r)),
          for (final d in digerler)
            UzakDugme('${d.hesap.ad} hesabına bak',
                kucuk: true,
                tur: UzakDugmeTur.metin,
                onPressed: () => _digerleriGoster(d)),
          UzakDugme('Hesap ekle',
              kucuk: true,
              tur: UzakDugmeTur.metin,
              onPressed: () => UzakHesaplar.hesapEkle(context)),
          UzakDugme('ID ile bağlan',
              kucuk: true,
              tur: UzakDugmeTur.metin,
              onPressed: widget.idOdakla),
        ],
      ),
    );
  }

  Widget _hataKarti(UzakRenk r) {
    return Container(
      padding: const EdgeInsets.all(UzakBosluk.s20),
      decoration: BoxDecoration(
        color: r.surface,
        borderRadius: BorderRadius.circular(UzakKose.lg),
        border: Border.all(color: r.border),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: r.danger, size: 22),
          const SizedBox(width: UzakBosluk.s12),
          Expanded(
              child: Text('$_hata. İnternet bağlantını kontrol edip tekrar dene.',
                  style: UzakYazi.body(r))),
          const SizedBox(width: UzakBosluk.s12),
          UzakDugme('Tekrar dene', onPressed: () {
            setState(() => _yuklendi = false);
            _yenile();
          }),
        ],
      ),
    );
  }

  Widget _digerBolum(UzakRenk r, _DigerHesap d) {
    final anahtar = d.hesap.ad.toLowerCase();
    final suzulen = d.cihazlar.where(_eslesir).toList();
    final acik = _acik.contains(anahtar) ||
        (_ara.isNotEmpty && suzulen.isNotEmpty && d.cihazlar.isNotEmpty);
    final on = d.cihazlar.where((c) => c.cevrimici).length;
    late final String baslik;
    switch (d.durum) {
      case _DigerDurum.tamam:
        baslik = d.cihazlar.isEmpty
            ? '${d.hesap.ad} hesabında cihaz yok'
            : '${d.hesap.ad} hesabında ${d.cihazlar.length} cihaz ($on çevrimiçi)';
        break;
      case _DigerDurum.suresiDolmus:
        baslik = '${d.hesap.ad} hesabı · Oturum süresi dolmuş';
        break;
      case _DigerDurum.hata:
        baslik = '${d.hesap.ad} hesabına ulaşılamadı';
        break;
    }
    final acilir = d.durum == _DigerDurum.tamam && d.cihazlar.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(UzakKose.md),
            onTap: acilir
                ? () => setState(() {
                      if (!_acik.remove(anahtar)) _acik.add(anahtar);
                    })
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  vertical: UzakBosluk.s8, horizontal: UzakBosluk.s4),
              child: Row(
                children: [
                  SizedBox(
                    width: 20,
                    child: acilir
                        ? Icon(
                            acik
                                ? Icons.expand_more_rounded
                                : Icons.chevron_right_rounded,
                            size: 20,
                            color: r.textMuted)
                        : null,
                  ),
                  const SizedBox(width: UzakBosluk.s8),
                  UzakAvatar(d.hesap.ad, boyut: 24),
                  const SizedBox(width: UzakBosluk.s12),
                  Expanded(
                      child: Text(baslik,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: UzakYazi.small(r, renk: r.text))),
                  if (d.durum == _DigerDurum.suresiDolmus)
                    UzakDugme('Yeniden giriş',
                        kucuk: true,
                        onPressed: () => UzakHesaplar.hesapEkle(context)),
                ],
              ),
            ),
          ),
        ),
        if (acik && suzulen.isNotEmpty) ...[
          const SizedBox(height: UzakBosluk.s8),
          _izgara((w) => [
                for (final c in suzulen)
                  _kart(context, r, c, w, diger: d.hesap),
              ]),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    final digerler = _digerListesi();
    final sayi = _liste.where((c) => c.cevrimici && !c.buCihaz).length;
    final baskasi = _liste.where((c) => !c.buCihaz).toList();
    final suzulen = _liste.where(_eslesir).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('Cihazlarım', style: UzakYazi.h1(r)),
            const SizedBox(width: UzakBosluk.s12),
            if (_yuklendi && baskasi.isNotEmpty)
              Text('$sayi çevrimiçi', style: UzakYazi.small(r)),
            const Spacer(),
            UzakIkonDugme(Icons.refresh_rounded, 'Yenile', onPressed: _yenile),
          ],
        ),
        const SizedBox(height: UzakBosluk.s12),
        _hesapSeridi(r),
        const SizedBox(height: UzakBosluk.s20),
        if (!_yuklendi)
          _izgara((w) => [for (var i = 0; i < 3; i++) _iskeletKart(r, w)])
        else if (_hata.isNotEmpty && _liste.isEmpty)
          _hataKarti(r)
        else ...[
          if (baskasi.isEmpty) _bos(r, digerler),
          if (suzulen.isNotEmpty)
            _izgara((w) => [for (final c in suzulen) _kart(context, r, c, w)])
          else if (_ara.isNotEmpty)
            Text('"${widget.arama?.value.trim()}" ile eşleşen cihaz yok.',
                style: UzakYazi.small(r)),
          if (baskasi.isNotEmpty) _yardim(r, digerler),
        ],
        if (_yuklendi && digerler.isNotEmpty)
          Padding(
            key: _digerAnahtar,
            padding: const EdgeInsets.only(top: UzakBosluk.s24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final d in digerler) ...[
                  _digerBolum(r, d),
                  const SizedBox(height: UzakBosluk.s8),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
