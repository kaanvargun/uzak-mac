// Uzak: zorunlu hesap girişi, kayıtlı hesaplar arası geçiş ve "Cihazlarım" listesi.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/hbbs/hbbs.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

import '../../utils/http_service.dart' as http;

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
    await showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 400,
          height: 480,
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
  const UzakGirisSayfasi({Key? key, this.onBasarili, this.onIptal})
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

  Widget _alan(TextEditingController c, String etiket, IconData ikon,
      {bool gizli = false, bool odak = false}) {
    return TextField(
      controller: c,
      obscureText: gizli,
      autofocus: odak,
      enabled: !_mesgul,
      onSubmitted: (_) => _gonder(),
      decoration: InputDecoration(
        labelText: etiket,
        prefixIcon: Icon(ikon, size: 20),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        isDense: true,
      ),
    ).marginOnly(bottom: 14);
  }

  @override
  Widget build(BuildContext context) {
    final renk = Theme.of(context).colorScheme.primary;
    final diyalog = widget.onIptal != null;
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      alignment: Alignment.center,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: renk.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(Icons.desktop_windows_rounded,
                      color: renk, size: 30),
                ),
              ),
              const SizedBox(height: 14),
              Text(diyalog ? 'Hesap ekle' : 'Uzak',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 26, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                _kayit
                    ? 'Yeni hesap oluştur'
                    : 'Devam etmek için hesabınıza giriş yapın',
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).hintColor),
              ),
              const SizedBox(height: 24),
              _alan(_ad, 'Kullanıcı adı', Icons.person_outline, odak: true),
              _alan(_sifre, 'Şifre', Icons.lock_outline, gizli: true),
              if (_kayit)
                _alan(_sifre2, 'Şifre (tekrar)', Icons.lock_outline,
                    gizli: true),
              if (_hata.isNotEmpty)
                Text(_hata,
                        style: const TextStyle(color: Colors.red),
                        textAlign: TextAlign.center)
                    .marginOnly(bottom: 12),
              SizedBox(
                height: 44,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10))),
                  onPressed: _mesgul ? null : _gonder,
                  child: _mesgul
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(_kayit ? 'Kayıt ol' : 'Giriş yap',
                          style: const TextStyle(fontSize: 15)),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _mesgul
                    ? null
                    : () => setState(() {
                          _kayit = !_kayit;
                          _hata = '';
                        }),
                child: Text(_kayit
                    ? 'Hesabın var mı? Giriş yap'
                    : 'Hesabın yok mu? Kayıt ol'),
              ),
              if (diyalog)
                TextButton(
                  onPressed: _mesgul ? null : widget.onIptal,
                  child: const Text('İptal'),
                ),
            ],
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
  _Cihaz(this.id, this.ad, this.os, this.cevrimici, this.buCihaz);
}

IconData uzakCihazIkonu(String os) {
  final o = os.toLowerCase();
  if (o.contains('android') || o.contains('ios')) return Icons.smartphone;
  if (o.contains('mac')) return Icons.laptop_mac;
  if (o.contains('linux')) return Icons.computer;
  return Icons.desktop_windows_outlined;
}

/// Ana ekrandaki "Cihazlarım" listesi: hesaba bağlı cihazlar, çevrimiçiler üstte, tek tıkla bağlan.
class CihazlarimPaneli extends StatefulWidget {
  const CihazlarimPaneli({Key? key}) : super(key: key);

  @override
  State<CihazlarimPaneli> createState() => _CihazlarimPaneliState();
}

class _CihazlarimPaneliState extends State<CihazlarimPaneli> {
  List<_Cihaz> _liste = [];
  bool _yuklendi = false;
  String _hata = '';
  Timer? _zamanlayici;
  Worker? _hesapIzleyici;

  @override
  void initState() {
    super.initState();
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
    _zamanlayici?.cancel();
    _hesapIzleyici?.dispose();
    super.dispose();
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
      final l = <_Cihaz>[];
      for (final d in (j['cihazlar'] as List? ?? [])) {
        l.add(_Cihaz(
            (d['id'] ?? '').toString(),
            (d['ad'] ?? '').toString(),
            (d['os'] ?? '').toString(),
            d['cevrimici'] == true,
            d['bu_cihaz'] == true));
      }
      // Çevrimiçiler önde, bu cihaz en sonda
      l.sort((a, b) {
        if (a.buCihaz != b.buCihaz) return a.buCihaz ? 1 : -1;
        if (a.cevrimici != b.cevrimici) return a.cevrimici ? -1 : 1;
        return a.ad.toLowerCase().compareTo(b.ad.toLowerCase());
      });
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
  }

  Future<void> _adDegistir(_Cihaz c) async {
    final ctl = TextEditingController(text: c.ad);
    final yeni = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cihazın adı'),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: ctl,
            autofocus: true,
            maxLength: 40,
            decoration: InputDecoration(
              hintText: formatID(c.id),
              helperText: 'Boş bırakırsan bilgisayarın kendi adı kullanılır',
            ),
            onSubmitted: (v) => Navigator.of(ctx).pop(v),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Vazgeç')),
          ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(ctl.text),
              child: const Text('Kaydet')),
        ],
      ),
    );
    if (yeni == null) return;
    try {
      final url = await bind.mainGetApiServer();
      final h = getHttpHeaders();
      h['Content-Type'] = 'application/json';
      final r = await http
          .post(Uri.parse('$url/api/uzak/cihaz-ad'),
              headers: h, body: jsonEncode({'id': c.id, 'ad': yeni.trim()}))
          .timeout(const Duration(seconds: 10));
      final j = jsonDecode(decode_http_response(r));
      if (j is! Map || j['ok'] != true) {
        throw (j is Map ? j['error'] : null) ?? 'HTTP ${r.statusCode}';
      }
      await _yenile();
    } catch (e) {
      showToast('Ad kaydedilemedi: $e');
    }
  }

  Widget _kart(BuildContext context, _Cihaz c) {
    final tema = Theme.of(context);
    final ad = c.ad.isEmpty ? formatID(c.id) : c.ad;
    final ipucu = tema.hintColor;
    final birincil = tema.colorScheme.primary;
    final durum =
        c.buCihaz ? 'Bu cihaz' : (c.cevrimici ? 'Çevrimiçi' : 'Çevrimdışı');
    final durumRenk = c.buCihaz
        ? ipucu
        : (c.cevrimici ? const Color(0xFF22A559) : ipucu);
    return SizedBox(
      width: 220,
      child: Material(
        color: tema.cardColor,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: c.buCihaz ? null : () => connect(context, c.id),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: c.cevrimici && !c.buCihaz
                      ? birincil.withOpacity(0.35)
                      : tema.dividerColor.withOpacity(0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: (c.cevrimici ? birincil : ipucu)
                            .withOpacity(0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(uzakCihazIkonu(c.os),
                          color: c.cevrimici ? birincil : ipucu, size: 22),
                    ),
                    const Spacer(),
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        tooltip: 'Adını değiştir',
                        icon: Icon(Icons.edit_outlined, size: 16, color: ipucu),
                        onPressed: () => _adDegistir(c),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.cevrimici
                              ? const Color(0xFF22A559)
                              : Colors.grey.withOpacity(0.6)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(ad,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(formatID(c.id),
                    style: TextStyle(fontSize: 12, color: ipucu)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(durum,
                        style: TextStyle(fontSize: 12, color: durumRenk)),
                    const Spacer(),
                    if (!c.buCihaz)
                      SizedBox(
                        height: 30,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => connect(context, c.id),
                          child: const Text('Bağlan'),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ipucu = Theme.of(context).hintColor;
    final cevrimici = _liste.where((c) => c.cevrimici && !c.buCihaz).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text('Cihazlarım',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(width: 10),
            if (_yuklendi && _liste.isNotEmpty)
              Text('$cevrimici çevrimiçi',
                  style: TextStyle(fontSize: 13, color: ipucu)),
            const Spacer(),
            IconButton(
              tooltip: 'Yenile',
              icon: const Icon(Icons.refresh, size: 20),
              onPressed: _yenile,
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (!_yuklendi)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
                child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2))),
          )
        else if (_hata.isNotEmpty && _liste.isEmpty)
          Text(_hata, style: TextStyle(color: ipucu)).marginAll(8)
        else if (_liste.where((c) => !c.buCihaz).isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: Theme.of(context).dividerColor.withOpacity(0.4)),
            ),
            child: Text(
                'Bu hesapta başka cihaz yok. Diğer bilgisayarınızda Uzak\'a aynı hesapla giriş yapın; burada görünür ve tek tıkla bağlanırsınız.',
                style: TextStyle(color: ipucu, fontSize: 13)),
          ),
        if (_liste.isNotEmpty)
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: _liste.map((c) => _kart(context, c)).toList(),
          ),
      ],
    );
  }
}
