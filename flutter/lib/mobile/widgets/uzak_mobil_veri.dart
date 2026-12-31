// Uzak (mobil): hesabın ve kayıtlı diğer hesapların cihaz listesi. Tek kaynak:
// ana ekran kartları, "diğer hesap" satırı, hesap paneli sayıları buradan okur.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/uzak_hesap.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

import '../../utils/http_service.dart' as http;

class UzakMobilCihaz {
  final String id;
  final String ad;
  final String os;
  final bool cevrimici;
  final bool buCihaz;
  final int sonGorulme;
  UzakMobilCihaz(this.id, this.ad, this.os, this.cevrimici, this.buCihaz,
      this.sonGorulme);
}

enum UzakDigerDurum { tamam, suresiDolmus, hata }

class UzakMobilDiger {
  final UzakHesap hesap;
  final UzakDigerDurum durum;
  final List<UzakMobilCihaz> cihazlar; // bu cihaz hariç
  UzakMobilDiger(this.hesap, this.durum, this.cihazlar);
  int get cevrimici => cihazlar.where((c) => c.cevrimici).length;
}

class UzakMobilVeri extends ChangeNotifier {
  UzakMobilVeri._();
  static final UzakMobilVeri ben = UzakMobilVeri._();

  List<UzakMobilCihaz> liste = [];
  bool yuklendi = false;
  String hata = '';
  Map<String, UzakMobilDiger> diger = {};

  Timer? _zamanlayici;
  Worker? _hesapIzleyici;
  int _kullanan = 0;

  void baslat() {
    _kullanan++;
    if (_kullanan > 1) return;
    yenile();
    _zamanlayici = Timer.periodic(const Duration(seconds: 15), (_) {
      // Arka planda yoklama yok: Android orada ağı kesiyor, istekler yalnız pil ve günlük harcıyordu
      final durum = WidgetsBinding.instance.lifecycleState;
      if (durum == AppLifecycleState.paused ||
          durum == AppLifecycleState.hidden) return;
      yenile();
    });
    _hesapIzleyici = ever(gFFI.userModel.userName, (_) {
      yuklendi = false;
      liste = [];
      notifyListeners();
      Future.delayed(const Duration(milliseconds: 600), yenile);
    });
  }

  void birak() {
    _kullanan--;
    if (_kullanan > 0) return;
    _kullanan = 0;
    _zamanlayici?.cancel();
    _zamanlayici = null;
    _hesapIzleyici?.dispose();
    _hesapIzleyici = null;
  }

  List<UzakMobilDiger> get digerListesi {
    final l = diger.values.toList();
    l.sort((a, b) =>
        a.hesap.ad.toLowerCase().compareTo(b.hesap.ad.toLowerCase()));
    return l;
  }

  int get cevrimiciSayi => liste.where((c) => c.cevrimici || c.buCihaz).length;

  static List<UzakMobilCihaz> _coz(Map j) {
    final l = <UzakMobilCihaz>[];
    for (final d in (j['cihazlar'] as List? ?? [])) {
      if (d is! Map) continue;
      l.add(UzakMobilCihaz(
          (d['id'] ?? '').toString(),
          (d['ad'] ?? '').toString(),
          (d['os'] ?? '').toString(),
          d['cevrimici'] == true,
          d['bu_cihaz'] == true,
          num.tryParse('${d['son_gorulme'] ?? 0}')?.toInt() ?? 0));
    }
    l.sort((a, b) {
      if (a.buCihaz != b.buCihaz) return a.buCihaz ? 1 : -1;
      if (a.cevrimici != b.cevrimici) return a.cevrimici ? -1 : 1;
      return a.ad.toLowerCase().compareTo(b.ad.toLowerCase());
    });
    return l;
  }

  Future<void> yenile() async {
    if (!gFFI.userModel.isLogin) return;
    try {
      final url = await bind.mainGetApiServer();
      final h = getHttpHeaders();
      h['Content-Type'] = 'application/json';
      final r = await http
          .post(Uri.parse('$url/api/uzak/cihazlar'), headers: h, body: '{}')
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 401) {
        await gFFI.userModel.reset(resetOther: true);
        return;
      }
      final j = jsonDecode(decode_http_response(r));
      if (j is! Map || j['error'] != null) {
        throw (j is Map ? j['error'] : null) ?? 'HTTP ${r.statusCode}';
      }
      liste = _coz(j);
      CihazlarimPaneli.idler.value = liste.map((c) => c.id).toSet();
      yuklendi = true;
      hata = '';
    } catch (e) {
      debugPrint('Uzak cihazlar alınamadı: $e');
      yuklendi = true;
      hata = 'Cihaz listesi alınamadı';
    }
    notifyListeners();
    await _digerleriYenile();
  }

  Future<UzakMobilDiger> _digerCek(UzakHesap h) async {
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
        return UzakMobilDiger(h, UzakDigerDurum.suresiDolmus, []);
      }
      final j = jsonDecode(decode_http_response(r));
      if (j is! Map || j['error'] != null) {
        return UzakMobilDiger(h, UzakDigerDurum.hata, []);
      }
      return UzakMobilDiger(h, UzakDigerDurum.tamam,
          _coz(j).where((c) => !c.buCihaz).toList());
    } catch (e) {
      return UzakMobilDiger(h, UzakDigerDurum.hata, []);
    }
  }

  Future<void> _digerleriYenile() async {
    final etkin = gFFI.userModel.userName.value.toLowerCase();
    final hesaplar =
        UzakHesaplar.liste().where((h) => h.ad.toLowerCase() != etkin).toList();
    final yeni = <String, UzakMobilDiger>{};
    await Future.wait(hesaplar.map((h) async {
      yeni[h.ad.toLowerCase()] = await _digerCek(h);
    }));
    diger = yeni;
    notifyListeners();
  }

  /// /api/uzak/cihaz-ad: boş ad = cihazın kendi adı.
  Future<bool> adDegistir(String id, String ad) async {
    try {
      final url = await bind.mainGetApiServer();
      final h = getHttpHeaders();
      h['Content-Type'] = 'application/json';
      final resp = await http
          .post(Uri.parse('$url/api/uzak/cihaz-ad'),
              headers: h, body: jsonEncode({'id': id, 'ad': ad.trim()}))
          .timeout(const Duration(seconds: 10));
      final j = jsonDecode(decode_http_response(resp));
      if (j is! Map || j['ok'] != true) {
        throw (j is Map ? j['error'] : null) ?? 'HTTP ${resp.statusCode}';
      }
      await yenile();
      return true;
    } catch (e) {
      showToast('Ad kaydedilemedi: $e');
      return false;
    }
  }
}
