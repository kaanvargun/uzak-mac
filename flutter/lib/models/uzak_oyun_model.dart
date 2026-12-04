import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:window_manager/window_manager.dart';

import '../main.dart' show showCmWindow;
import 'server_model.dart';

const String kUzakOyunOnek = '\u0001uz';
const List<int> kUzakKalemRenk = [
  0xFFef476f,
  0xFFffd166,
  0xFF06d6a0,
  0xFF118ab2,
  0xFF9b5de5,
  0xFF2b2622,
];

/// Uzak izle: paylaşanın oyuncak kutusu (kalem + oyunlar). Durum paylaşanın
/// Rust sunucusunda; burası yalnız gösterir ve eylem yollar.
class UzakOyunModel with ChangeNotifier {
  Map<String, dynamic>? durum;
  Map<String, dynamic>? onceki;
  bool panelAcik = false;
  String ekr = 'sec'; // sec | xox | tkm | ciz
  bool kalemAcik = false;
  bool _otoKalem = false;
  int renk = 0;
  int kal = 1;
  bool silgi = false;
  DateTime tkmSalla = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _cizAlindi = DateTime.now();
  double _cizKalan = 0;
  bool sureSoruldu = false;
  String? bildirim;
  int _bildirimNo = 0;

  /// Ortak tahtanın çizgileri (g -> {o,i,r,k,n}); noktalar 0..1000.
  final Map<int, Map<String, dynamic>> cizgiler = {};
  double oran = 16 / 9;
  /// Paneldeki tahtada şu an çizilen yerel çizgi (sunucudan dönene kadar).
  List<int>? aktif;
  int aktifNo = 0;
  int _yerelNo = 1 << 20;
  final List<int> _bekleyen = [];
  Timer? _yollaT;

  static bool izleyiciMi(Client c) {
    if (c.disconnected) return false;
    final n = c.name.replaceAll('​', '').trimRight();
    return n.endsWith('(izliyor)');
  }

  /// Yazılacak bir izleyici bağlantısı (yoksa null).
  int? get izleyiciId {
    for (final c in gFFI.serverModel.clients) {
      if (izleyiciMi(c)) return c.id;
    }
    return null;
  }

  double get kalanSn =>
      _cizKalan - DateTime.now().difference(_cizAlindi).inMilliseconds / 1000;

  Map<String, dynamic> get xox => (durum?['xox'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get tkm => (durum?['tkm'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get ciz => (durum?['ciz'] as Map?)?.cast<String, dynamic>() ?? {};

  /// Sohbet kanalından gelen ham metin. Önekliyse işler, true döner.
  bool metin(String t) {
    if (!t.startsWith(kUzakOyunOnek)) return false;
    try {
      final m = jsonDecode(t.substring(kUzakOyunOnek.length));
      if (m is Map) al(m.cast<String, dynamic>());
    } catch (e) {
      debugPrint('uzak oyun: $e');
    }
    return true;
  }

  void al(Map<String, dynamic> m) {
    switch (m['t']) {
      case 'oyun':
        onceki = durum;
        durum = m;
        final o = onceki;
        final tk = m['tkm'] as Map? ?? {};
        final ot = o?['tkm'] as Map?;
        // Bir izleyici paylaşana karşı oyun açtı: pencere gizliyse (sessiz yeniden bağlanma) göster.
        final xr = (m['xox'] as Map?)?['rakip'], oxr = (o?['xox'] as Map?)?['rakip'];
        final tr = tk['rakip'], otr = ot?['rakip'];
        if (o != null && ((xr != null && xr != oxr) || (tr != null && tr != otr))) {
          showCmWindow();
          bildir('${xr != null && xr != oxr ? (m['xox'] as Map)['rakipAd'] : tk['rakipAd']} seninle oynamak istiyor');
        }
        if (ot != null && ot['acik'] != true && tk['acik'] == true) {
          tkmSalla = DateTime.now();
        }
        final c = m['ciz'] as Map? ?? {};
        _cizKalan = ((c['kalan'] ?? 0) as num).toDouble();
        _cizAlindi = DateTime.now();
        final cizenBen = c['cizen'] != null && c['cizen'] == m['ben'];
        final oc = o?['ciz'] as Map?;
        final oncedenBen = oc != null && oc['cizen'] == m['ben'];
        if (cizenBen && !oncedenBen) {
          kalemAc(true);
          _otoKalem = true;
          ekr = 'ciz';
        }
        if (!cizenBen && oncedenBen && _otoKalem) {
          kalemAc(false);
          _otoKalem = false;
        }
        // Bir izleyici çizmeye başladı: panel Çiz Bil'e geçer (tahta orada).
        if (oc != null && oc['cizen'] == null && c['cizen'] != null && !cizenBen) {
          ekr = 'ciz';
          showCmWindow();
          panelAc(true).then((_) {
            ekr = 'ciz';
            notifyListeners();
          });
          bildir('${c['cizenAd'] ?? 'İzleyici'} çiziyor, tahmin et!');
        }
        if (oc != null && oc['cizen'] != null && c['cizen'] == null && c['son'] != null) {
          bildir(c['son'].toString());
        }
        if (c['cizen'] == null) sureSoruldu = false;
        break;
      case 'hepsi':
        cizgiler.clear();
        for (final c in (m['c'] as List? ?? [])) {
          final cm = (c as Map).cast<String, dynamic>();
          cizgiler[cm['g'] as int] = {...cm, 'n': List<int>.from(cm['n'] as List)};
        }
        for (final c in cizgiler.values) {
          if (c['o'] == 0) _yerelNo = math.max(_yerelNo, ((c['i'] as int?) ?? 0) + 1);
        }
        final w = (m['w'] as num?)?.toDouble() ?? 0, h = (m['h'] as num?)?.toDouble() ?? 0;
        if (w > 0 && h > 0) oran = w / h;
        break;
      case 'c':
        final g = m['g'] as int;
        final c = cizgiler.putIfAbsent(
            g, () => {'g': g, 'o': m['o'], 'i': m['i'], 'r': m['r'], 'k': m['k'], 'n': <int>[]});
        (c['n'] as List<int>).addAll(List<int>.from(m['n'] as List));
        if (m['o'] == 0) _yerelNo = math.max(_yerelNo, ((m['i'] as int?) ?? 0) + 1);
        _izleyiciCizdi(m['o']);
        break;
      case 's':
        for (final g in (m['g'] as List? ?? [])) {
          cizgiler.remove(g);
        }
        break;
      case 'temizle':
        cizgiler.clear();
        break;
      case 'hkalem':
        if (m['acik'] == false && kalemAcik) {
          kalemAcik = false;
        }
        break;
      default:
        return;
    }
    notifyListeners();
  }

  void bildir(String t) {
    bildirim = t;
    final no = ++_bildirimNo;
    Future.delayed(const Duration(milliseconds: 3200), () {
      if (no == _bildirimNo) {
        bildirim = null;
        notifyListeners();
      }
    });
  }

  void gonder(Map<String, dynamic> m) {
    final id = izleyiciId;
    if (id == null) return;
    bind.cmSendChat(connId: id, msg: kUzakOyunOnek + jsonEncode(m));
  }

  void eylem(String t, String a, {Map<String, dynamic>? ek}) {
    gonder({'t': t, 'a': a, ...?ek});
  }

  Future<void> panelAc(bool ac) async {
    if (ac == panelAcik) return;
    if (ac) {
      if (izleyiciId == null) return;
      panelAcik = true;
      ekr = kalemAcik ? 'kalem' : 'sec';
      notifyListeners();
      gonder({'t': 'durum'});
      if (!gFFI.chatModel.isShowCMSidePage) {
        await gFFI.chatModel.toggleCMSidePage();
      }
    } else {
      if (kalemAcik) kalemAc(false);
      panelAcik = false;
      notifyListeners();
      if (gFFI.chatModel.isShowCMSidePage) {
        await gFFI.chatModel.toggleCMSidePage();
      }
    }
  }

  /// Sohbet/dosya düğmesi yan sayfayı kapattıysa panel de kapanır.
  void yanSayfaDegisti() {
    if (panelAcik && !gFFI.chatModel.isShowCMSidePage) {
      if (kalemAcik) kalemAc(false);
      panelAcik = false;
      notifyListeners();
    }
  }

  void git(String e) {
    ekr = e;
    if (e == 'kalem') {
      kalemAc(true);
      return;
    }
    notifyListeners();
    gonder({'t': 'durum'});
    // Rakipsiz oyuna girince izleyicileri çağır.
    final o = e == 'xox' ? xox : e == 'tkm' ? tkm : e == 'ciz' ? ciz : null;
    if (o != null && o['rakip'] == null && o['cizen'] == null) {
      gonder({'t': 'davet', 'oyun': e});
    }
  }

  void kalemAc(bool ac) {
    kalemAcik = ac;
    if (!ac) _otoKalem = false;
    gonder({'t': 'hkalem', 'acik': ac, 'r': renk, 'k': kal, 'silgi': silgi});
    if (ac) {
      if (ekr == 'sec') ekr = 'kalem';
      windowOnTop(null);
      windowManager.setAlwaysOnTop(true);
    } else if (ekr == 'kalem') {
      ekr = 'sec';
    }
    notifyListeners();
  }

  void kalemAyar({int? r, int? k, bool? s}) {
    if (r != null) renk = r;
    if (k != null) kal = k;
    if (s != null) silgi = s;
    if (r != null) silgi = false;
    gonder({'t': 'hkalem', 'acik': kalemAcik, 'r': renk, 'k': kal, 'silgi': silgi});
    notifyListeners();
  }

  /// Mac'te ekran katmanı yok: izleyici serbest çizince tahtayı göster.
  DateTime _sonCizimUyari = DateTime.fromMillisecondsSinceEpoch(0);
  void _izleyiciCizdi(dynamic o) {
    if (isWindows || o == 0) return;
    final tahtaGorunur = panelAcik && (ekr == 'kalem' || (ekr == 'ciz' && ciz['cizen'] != null));
    if (tahtaGorunur || ciz['cizen'] != null) return;
    if (DateTime.now().difference(_sonCizimUyari).inSeconds < 10) return;
    _sonCizimUyari = DateTime.now();
    if (panelAcik && (ekr == 'xox' || ekr == 'tkm')) {
      bildir('İzleyici çiziyor');
      return;
    }
    showCmWindow();
    ekr = 'kalem';
    panelAc(true).then((_) {
      ekr = 'kalem';
      notifyListeners();
      gonder({'t': 'durum'});
    });
    bildir('İzleyici çiziyor');
  }

  // ---------- paneldeki tahta (paylaşan) ----------
  void tahtaBas(int x, int y) {
    if (silgi) {
      _bekleyen.addAll([x, y]);
    } else {
      aktifNo = _yerelNo++;
      aktif = [x, y];
      _bekleyen
        ..clear()
        ..addAll([x, y]);
    }
    _yollaT ??= Timer.periodic(const Duration(milliseconds: 50), (_) => _yolla());
    notifyListeners();
  }

  void tahtaSur(int x, int y) {
    _bekleyen.addAll([x, y]);
    if (!silgi && aktif != null) {
      aktif!.addAll([x, y]);
      notifyListeners();
    }
  }

  void tahtaBirak() {
    _yolla();
    _yollaT?.cancel();
    _yollaT = null;
    // Sunucudan dönen çizgi yerini alır.
    Future.delayed(const Duration(milliseconds: 400), () {
      if (_yollaT == null && aktif != null) {
        aktif = null;
        notifyListeners();
      }
    });
  }

  void _yolla() {
    while (_bekleyen.isNotEmpty) {
      final n = _bekleyen.length > 140 ? _bekleyen.sublist(0, 140) : List<int>.from(_bekleyen);
      _bekleyen.removeRange(0, n.length);
      if (silgi) {
        gonder({'t': 'sil', 'rr': 10 + [3, 7, 13][kal] * 2, 'n': n});
      } else {
        gonder({'t': 'c', 'i': aktifNo, 'r': renk, 'k': kal, 'n': n});
      }
    }
  }

  void geriAl() => gonder({'t': 'geri'});
  void hepsiniSil() => gonder({'t': 'temizle'});

  /// Bağlantı/izleyici kalmadı.
  void sifirla() {
    if (!panelAcik && durum == null && !kalemAcik) return;
    durum = null;
    onceki = null;
    cizgiler.clear();
    aktif = null;
    kalemAcik = false;
    _otoKalem = false;
    panelAcik = false;
    notifyListeners();
  }
}

final UzakOyunModel gUzakOyun = UzakOyunModel();
