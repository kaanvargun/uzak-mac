// Uzak (Android Paylaş sekmesi): yerel paylaşım geçmişi ve bağlı olanların süresi.
// ServerModel değişikliklerini dinler; yetkili bağlantı görününce başlangıcı tutar, gidince
// (koptu/kapandı/servis durdu) kaydı yazar. Yalnız bu cihazda: local flutter option, son 20.
// Aynı izleyicinin P2P devrinde iki bağlantısı olabilir; anahtar peerId + tür olduğu için tek kayıt.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';

const _kGecmis = 'uzak-paylasim-gecmisi';
const _kEnCok = 20;

class UzakGecmisKaydi {
  final String ad;
  final String peerId;
  final int baslangicMs;
  final int sureSn;
  final String tur;
  const UzakGecmisKaydi(
      this.ad, this.peerId, this.baslangicMs, this.sureSn, this.tur);

  Map<String, dynamic> toJson() =>
      {'ad': ad, 'id': peerId, 't': baslangicMs, 'sure': sureSn, 'tur': tur};

  static UzakGecmisKaydi? fromJson(dynamic j) {
    if (j is! Map) return null;
    return UzakGecmisKaydi(
      (j['ad'] ?? '').toString(),
      (j['id'] ?? '').toString(),
      (j['t'] as num?)?.toInt() ?? 0,
      (j['sure'] as num?)?.toInt() ?? 0,
      (j['tur'] ?? 'izledi').toString(),
    );
  }
}

class _Aktif {
  final String ad;
  final String peerId;
  final String tur;
  final DateTime baslangic;
  _Aktif(this.ad, this.peerId, this.tur, this.baslangic);
}

class UzakPaylasimGecmisi {
  UzakPaylasimGecmisi._();

  static final kayitlar = ValueNotifier<List<UzakGecmisKaydi>>(const []);
  static final Map<String, _Aktif> _aktif = {};
  static ServerModel? _model;

  /// androidChannelInit'ten bir kez çağrılır.
  static void baslat(ServerModel model) {
    if (_model != null) return;
    _model = model;
    _yukle();
    model.addListener(_guncelle);
    _guncelle();
  }

  /// Masaüstü CM ile aynı ayrım: izle bağlantısının adı "(izliyor)" ile biter
  /// (connection.rs uzak_izle_giris; sessiz yeniden bağlanmada sonda sıfır genişlikli boşluk).
  static bool izleMi(Client c) =>
      c.name.replaceAll('​', '').trimRight().endsWith('(izliyor)');

  static String gorunenAd(Client c) {
    var n = c.name.replaceAll('​', '').trimRight();
    if (n.endsWith('(izliyor)')) {
      n = n.substring(0, n.length - '(izliyor)'.length).trimRight();
    }
    if (n.isEmpty) n = c.peerId.isEmpty ? '?' : c.peerId;
    return n;
  }

  /// Geçmişe yazılacak tür (geçmiş zaman).
  static String tur(Client c) {
    if (c.isFileTransfer) return 'dosya aktardı';
    if (c.isTerminal) return 'terminal açtı';
    if (c.isViewCamera) return 'kamerayı izledi';
    if (izleMi(c) || !c.keyboard) return 'izledi';
    return 'kontrol etti';
  }

  /// Bağlı olanlar satırı için şimdiki zaman.
  static String durum(Client c) {
    if (c.isFileTransfer) return 'dosya aktarıyor';
    if (c.isTerminal) return 'terminal';
    if (c.isViewCamera) return 'kamerayı izliyor';
    if (izleMi(c) || !c.keyboard) return 'izliyor';
    return 'kontrol ediyor';
  }

  // Klavye izni oturum içinde değişebilir; anahtara katılmaz, tür başlangıçta sabitlenir.
  static String _anahtar(Client c) =>
      '${c.peerId}|${c.isFileTransfer}|${c.isTerminal}|${c.isViewCamera}|${izleMi(c)}';

  static DateTime? baslangic(Client c) => _aktif[_anahtar(c)]?.baslangic;

  static void _yukle() {
    try {
      final l = jsonDecode(bind.getLocalFlutterOption(k: _kGecmis));
      if (l is List) {
        kayitlar.value = l
            .map(UzakGecmisKaydi.fromJson)
            .whereType<UzakGecmisKaydi>()
            .toList();
      }
    } catch (_) {}
  }

  static void _guncelle() {
    final m = _model;
    if (m == null) return;
    final simdi = DateTime.now();
    final gorulen = <String>{};
    for (final c in m.clients) {
      if (!c.authorized || c.disconnected) continue;
      final k = _anahtar(c);
      gorulen.add(k);
      _aktif.putIfAbsent(k, () => _Aktif(gorunenAd(c), c.peerId, tur(c), simdi));
    }
    final biten = _aktif.keys.where((k) => !gorulen.contains(k)).toList();
    if (biten.isEmpty) return;
    final yeni = List<UzakGecmisKaydi>.from(kayitlar.value);
    for (final k in biten) {
      final a = _aktif.remove(k)!;
      yeni.insert(
          0,
          UzakGecmisKaydi(a.ad, a.peerId, a.baslangic.millisecondsSinceEpoch,
              simdi.difference(a.baslangic).inSeconds, a.tur));
    }
    if (yeni.length > _kEnCok) yeni.removeRange(_kEnCok, yeni.length);
    kayitlar.value = yeni;
    bind.setLocalFlutterOption(
        k: _kGecmis, v: jsonEncode(yeni.map((e) => e.toJson()).toList()));
  }

  static Future<void> temizle() async {
    kayitlar.value = const [];
    await bind.setLocalFlutterOption(k: _kGecmis, v: '');
  }
}

/// "35 dk", "1 sa", "1 sa 20 dk", "40 sn".
String uzakSure(int sn) {
  if (sn < 60) return '$sn sn';
  final dk = sn ~/ 60;
  if (dk < 60) return '$dk dk';
  final sa = dk ~/ 60;
  final kalan = dk % 60;
  return kalan == 0 ? '$sa sa' : '$sa sa $kalan dk';
}

/// "bugün 14:05", "dün 21:40", "pzt 18:05" (son 7 gün), sonra "8 Ara 18:05".
String uzakZaman(int ms, {DateTime? simdi}) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final n = simdi ?? DateTime.now();
  String iki(int v) => v.toString().padLeft(2, '0');
  final saat = '${iki(t.hour)}:${iki(t.minute)}';
  final bugun = DateTime(n.year, n.month, n.day);
  final gun = DateTime(t.year, t.month, t.day);
  final fark = bugun.difference(gun).inDays;
  if (fark <= 0) return 'bugün $saat';
  if (fark == 1) return 'dün $saat';
  if (fark < 7) {
    const gunler = ['pzt', 'sal', 'çar', 'per', 'cum', 'cmt', 'paz'];
    return '${gunler[t.weekday - 1]} $saat';
  }
  const aylar = [
    'Oca', 'Şub', 'Mar', 'Nis', 'May', 'Haz',
    'Tem', 'Ağu', 'Eyl', 'Eki', 'Kas', 'Ara'
  ];
  return '${t.day} ${aylar[t.month - 1]} $saat';
}
