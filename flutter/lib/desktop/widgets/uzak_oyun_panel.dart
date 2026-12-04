import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show isWindows, isMacOS;
import 'package:flutter_hbb/models/uzak_oyun_model.dart';

const Color _ink = Color(0xFF2B2622);
const Color _krem = Color(0xFFFFF7E3);
const Color _sari = Color(0xFFFFD166);
const Color _pembe = Color(0xFFEF476F);
const Color _yesil = Color(0xFF06D6A0);
const Color _mavi = Color(0xFF118AB2);
const FontWeight _kalin = FontWeight.w700;

TextStyle _ys(double s, {FontWeight w = _kalin, Color c = _ink}) =>
    TextStyle(fontSize: s, fontWeight: w, color: c, height: 1.2, decoration: TextDecoration.none);

BoxDecoration _kutu(
        {Color renk = Colors.white, double r = 16, double kenar = 2.5, double gol = 3}) =>
    BoxDecoration(
      color: renk,
      borderRadius: BorderRadius.circular(r),
      border: Border.all(color: _ink, width: kenar),
      boxShadow: gol > 0
          ? [BoxShadow(color: _ink, offset: Offset(gol, gol), blurRadius: 0)]
          : null,
    );

/// Çizgi film düğmesi.
class _Dug extends StatefulWidget {
  final String yazi;
  final Color renk;
  final IconData? ikon;
  final VoidCallback? onTap;
  const _Dug(this.yazi, {this.renk = _yesil, this.ikon, this.onTap});
  @override
  State<_Dug> createState() => _DugState();
}

class _DugState extends State<_Dug> {
  bool _bas = false;
  @override
  Widget build(BuildContext context) {
    final aktif = widget.onTap != null;
    return GestureDetector(
      onTapDown: aktif ? (_) => setState(() => _bas = true) : null,
      onTapUp: aktif ? (_) => setState(() => _bas = false) : null,
      onTapCancel: () => setState(() => _bas = false),
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: aktif ? SystemMouseCursors.click : MouseCursor.defer,
        child: Transform.translate(
          offset: _bas ? const Offset(2, 2) : Offset.zero,
          child: Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: _kutu(
                renk: aktif ? widget.renk : const Color(0xFFE4DCC8),
                r: 19,
                gol: _bas ? 1 : 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (widget.ikon != null) ...[
                Icon(widget.ikon, size: 18, color: _ink),
                const SizedBox(width: 6),
              ],
              Text(widget.yazi, style: _ys(15)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _IkonDug extends StatelessWidget {
  final IconData ikon;
  final VoidCallback onTap;
  final bool aktif;
  final String ipucu;
  final double boy;
  const _IkonDug(this.ikon, this.onTap, this.ipucu, {this.aktif = false, this.boy = 36});
  @override
  Widget build(BuildContext context) => Tooltip(
        message: ipucu,
        child: GestureDetector(
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              width: boy,
              height: boy,
              decoration: BoxDecoration(
                color: aktif ? _sari : Colors.transparent,
                shape: BoxShape.circle,
                border: Border.all(color: aktif ? _ink : Colors.transparent, width: 2.5),
              ),
              child: Icon(ikon, size: boy * 0.58, color: _ink),
            ),
          ),
        ),
      );
}

/// CM yan sayfası: oyuncak kutusu paneli.
class UzakOyunPanel extends StatefulWidget {
  const UzakOyunPanel({Key? key}) : super(key: key);
  @override
  State<UzakOyunPanel> createState() => _UzakOyunPanelState();
}

class _UzakOyunPanelState extends State<UzakOyunPanel> {
  Timer? _t;
  final _tahmin = TextEditingController();
  final _odak = FocusNode();

  UzakOyunModel get m => gUzakOyun;

  @override
  void initState() {
    super.initState();
    m.addListener(_yenile);
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      final c = m.ciz;
      if (c['cizen'] != null) {
        if (m.kalanSn <= 0 && !m.sureSoruldu) {
          m.sureSoruldu = true;
          m.eylem('ciz', 'durum');
        }
        if (mounted) setState(() {});
      }
    });
  }

  void _yenile() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    m.removeListener(_yenile);
    _t?.cancel();
    _tahmin.dispose();
    _odak.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = m.durum;
    Widget govde;
    if (d == null) {
      govde = _baslik('Oyuncak kutusu', geri: false, children: [
        const SizedBox(height: 30),
        Center(child: Text('Yükleniyor…', style: _ys(16))),
      ]);
    } else if ((m.kalemAcik && (m.ekr == 'kalem' || m.ekr == 'sec')) ||
        (!isWindows && m.ekr == 'kalem')) {
      govde = _kalemEkrani();
    } else {
      switch (m.ekr) {
        case 'xox':
          govde = _xox();
          break;
        case 'tkm':
          govde = _tkm();
          break;
        case 'ciz':
          govde = _ciz();
          break;
        default:
          govde = _secici();
      }
    }
    return Container(
      color: const Color(0xFFEFE6D0),
      padding: const EdgeInsets.all(10),
      child: Stack(children: [
        Container(
          width: double.infinity,
          height: double.infinity,
          decoration: _kutu(renk: _krem, r: 22, kenar: 3, gol: 4),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: DefaultTextStyle(
              style: _ys(15), child: SingleChildScrollView(child: govde)),
        ),
        if (m.bildirim != null)
          Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(m.bildirim),
                  tween: Tween(begin: 0.4, end: 1),
                  duration: const Duration(milliseconds: 450),
                  curve: Curves.elasticOut,
                  builder: (_, v, ch) => Transform.scale(scale: v, child: ch),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    decoration: _kutu(renk: _sari, r: 20, kenar: 3, gol: 5),
                    child: Text(m.bildirim!, style: _ys(18), textAlign: TextAlign.center),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _baslik(String b, {bool geri = true, List<Widget> children = const []}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        if (geri && m.ekr != 'sec')
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _IkonDug(Icons.arrow_back_rounded, () => m.git('sec'), 'Geri',
                boy: 34),
          ),
        Expanded(child: Text(b, style: _ys(19))),
        _IkonDug(Icons.close_rounded, () => m.panelAc(false), 'Kapat', boy: 34),
      ]),
      const SizedBox(height: 10),
      ...children,
    ]);
  }

  // ---------- seçici ----------
  Widget _secici() {
    Widget kart(String e, String b, String s, Widget ikon) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: GestureDetector(
            onTap: () => m.git(e),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: _kutu(r: 18),
                child: Row(children: [
                  SizedBox(width: 48, height: 48, child: ikon),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(b, style: _ys(17)),
                      Text(s, style: _ys(13, w: FontWeight.w600, c: const Color(0xFF5A5148))),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        );
    return _baslik('Ne yapalım?', children: [
      kart('kalem', 'Ekrana çiz', 'Kalemle ekranın üstüne çiz',
          const Icon(Icons.edit_rounded, size: 34, color: _pembe)),
      kart(
          'xox',
          'XOX',
          'Üçünü yan yana diz',
          CustomPaint(painter: _XMini())),
      kart(
          'tkm',
          'Taş Kağıt Makas',
          'Gizlice seç, aynı anda aç',
          CustomPaint(painter: _TkmPainter(0))),
      kart('ciz', 'Çiz Bil', 'Biri çizer, herkes tahmin eder',
          const Icon(Icons.palette_rounded, size: 34, color: _mavi)),
    ]);
  }

  // ---------- kalem ----------
  Widget _seritCubugu() {
    Widget nokta(int i) => GestureDetector(
          onTap: () => m.kalemAyar(r: i),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              width: 26,
              height: 26,
              margin: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: Color(kUzakKalemRenk[i]),
                shape: BoxShape.circle,
                border: Border.all(color: _ink, width: 2.5),
                boxShadow: (i == m.renk && !m.silgi)
                    ? const [
                        BoxShadow(color: _krem, spreadRadius: 3),
                        BoxShadow(color: _ink, spreadRadius: 5.5)
                      ]
                    : null,
              ),
            ),
          ),
        );
    Widget kal(int i) => GestureDetector(
          onTap: () => m.kalemAyar(k: i),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              width: 34,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: i == m.kal ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: i == m.kal ? _ink : Colors.transparent, width: 2.5),
              ),
              child: Container(
                width: [6.0, 10.0, 16.0][i],
                height: [6.0, 10.0, 16.0][i],
                decoration: const BoxDecoration(color: _ink, shape: BoxShape.circle),
              ),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 2,
        runSpacing: 6,
        children: [
          _IkonDug(Icons.edit_rounded, () => m.kalemAyar(s: false), 'Kalem', aktif: !m.silgi),
          _IkonDug(Icons.auto_fix_normal_rounded, () => m.kalemAyar(s: true), 'Silgi',
              aktif: m.silgi),
          const SizedBox(width: 6),
          for (var i = 0; i < 6; i++) nokta(i),
          const SizedBox(width: 6),
          for (var i = 0; i < 3; i++) kal(i),
        ],
      ),
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        _IkonDug(Icons.undo_rounded, m.geriAl, 'Geri al'),
        const SizedBox(width: 10),
        _IkonDug(Icons.delete_outline_rounded, m.hepsiniSil, 'Hepsini sil'),
      ]),
    ]);
  }

  Widget _kalemEkrani() {
    return _baslik('Ekrana çiz', geri: false, children: [
      Container(
        padding: const EdgeInsets.all(10),
        decoration: _kutu(r: 18),
        child: _seritCubugu(),
      ),
      const SizedBox(height: 10),
      _Tahta(m: m, cizebilir: true),
      const SizedBox(height: 8),
      Center(
          child: Text(
              (isWindows || isMacOS)
                  ? 'Ekrana ya da bu tahtaya çiz. Sağ tık kalemi kapatır.'
                  : 'Bu tahtaya çiz, izleyiciler görüntünün üstünde görür.',
              textAlign: TextAlign.center,
              style: _ys(13, w: FontWeight.w600, c: const Color(0xFF5A5148)))),
      const SizedBox(height: 10),
      Center(child: _Dug('Kalemi kapat', renk: _pembe, ikon: Icons.close_rounded, onTap: () => m.kalemAc(false))),
    ]);
  }

  // ---------- XOX ----------
  Widget _xox() {
    final x = m.xox;
    final tahta = ((x['tahta'] as List?) ?? List.filled(9, 0)).cast<int>();
    final rakip = x['rakip'];
    final bitti = x['bitti'] == true;
    final sira = x['sira'];
    final hat = (x['hat'] as List?)?.cast<int>();
    final rakipAd = (x['rakipAd'] ?? 'izleyici').toString();
    final oT = ((m.onceki?['xox'] as Map?)?['tahta'] as List?)?.cast<int>();
    final String msg;
    if (rakip == null) {
      msg = 'İzleyicilere çağrı gitti, katılmalarını bekle';
    } else if (bitti) {
      msg = hat != null ? (tahta[hat[0]] == 1 ? 'Kazandın!' : '$rakipAd kazandı!') : 'Berabere!';
    } else {
      msg = sira == 1 ? 'Sıra sende' : '$rakipAd düşünüyor…';
    }
    final oynanir = rakip != null && !bitti && sira == 1;
    final yeniHat = !(((m.onceki?['xox'] as Map?)?['hat']) != null);
    return _baslik('XOX', children: [
      Center(child: Text(msg, style: _ys(16), textAlign: TextAlign.center)),
      const SizedBox(height: 8),
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240, maxHeight: 240),
          child: AspectRatio(
            aspectRatio: 1,
            child: LayoutBuilder(builder: (context, bc) {
              final w = bc.maxWidth;
              final g = 8.0;
              final h = (w - 2 * g) / 3;
              return Stack(children: [
                for (var i = 0; i < 9; i++)
                  Positioned(
                    left: (i % 3) * (h + g),
                    top: (i ~/ 3) * (h + g),
                    width: h,
                    height: h,
                    child: _Kare(
                      key: ValueKey('$i-${tahta[i]}'),
                      deger: tahta[i],
                      yeni: tahta[i] != 0 && oT != null && oT[i] == 0,
                      kazan: hat != null && hat.contains(i),
                      tikla: (tahta[i] == 0 && oynanir)
                          ? () => m.eylem('xox', 'hamle', ek: {'h': i})
                          : null,
                    ),
                  ),
                if (hat != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: yeniHat ? 0 : 1, end: 1),
                        duration: const Duration(milliseconds: 350),
                        builder: (_, v, __) => CustomPaint(
                            painter: _HatPainter(hat[0], hat[2], v)),
                      ),
                    ),
                  ),
              ]);
            }),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Center(
        child: RichText(
          text: TextSpan(style: _ys(13, w: FontWeight.w600), children: [
            const TextSpan(text: 'İşaretin: '),
            TextSpan(text: 'X', style: _ys(15, c: _pembe)),
          ]),
        ),
      ),
      if (rakip != null) ...[
        const SizedBox(height: 10),
        Center(child: _Dug('Yeniden', renk: _yesil, ikon: Icons.refresh_rounded, onTap: () => m.eylem('xox', 'yeni'))),
      ],
    ]);
  }

  // ---------- Taş Kağıt Makas ----------
  Widget _tkm() {
    final t = m.tkm;
    final rakip = t['rakip'];
    final acik = t['acik'] == true;
    final host = t['host'] as int?;
    final misafir = t['misafir'] as int?;
    final rakipAd = (t['rakipAd'] ?? 'izleyici').toString();
    final skor = (t['skor'] as List?)?.cast<int>() ?? [0, 0];
    final salliyor = acik && DateTime.now().difference(m.tkmSalla).inMilliseconds < 1200;
    if (salliyor) {
      Future.delayed(const Duration(milliseconds: 1250), _yenile);
    }
    String msg;
    Widget vs = const SizedBox.shrink();
    if (rakip == null) {
      msg = 'İzleyicilere çağrı gitti, katılmalarını bekle';
    } else if (salliyor) {
      msg = 'Taş… kağıt… makas!';
      vs = _vs(0, 0, 'Sen', rakipAd, salla: true);
    } else if (acik && host != null && misafir != null) {
      final w = host == misafir ? 0 : (host + 1) % 3 == misafir ? 2 : 1;
      msg = w == 0 ? 'Berabere!' : w == 1 ? 'Kazandın!' : '$rakipAd kazandı!';
      vs = _vs(host, misafir, 'Sen', rakipAd);
    } else if (host != null) {
      msg = t['misafirSecti'] == true ? 'Açılıyor…' : '$rakipAd seçiyor…';
    } else {
      msg = t['misafirSecti'] == true ? '$rakipAd seçti, sıra sende!' : 'Birini seç';
    }
    final kilit = rakip == null || acik || host != null;
    const ad = ['Taş', 'Kağıt', 'Makas'];
    return _baslik('Taş Kağıt Makas', children: [
      Center(child: Text(msg, style: _ys(16), textAlign: TextAlign.center)),
      const SizedBox(height: 8),
      vs,
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Opacity(
              opacity: (kilit && host != i) ? 0.55 : 1,
              child: GestureDetector(
                onTap: kilit ? null : () => m.eylem('tkm', 'sec', ek: {'s': i}),
                child: MouseRegion(
                  cursor: kilit ? MouseCursor.defer : SystemMouseCursors.click,
                  child: Container(
                    width: 74,
                    height: 84,
                    decoration: _kutu(renk: host == i ? _sari : Colors.white, r: 20, kenar: 3),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      SizedBox(width: 44, height: 44, child: CustomPaint(painter: _TkmPainter(i))),
                      const SizedBox(height: 2),
                      Text(ad[i], style: _ys(13)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]),
      if (rakip != null) ...[
        const SizedBox(height: 10),
        Center(
            child: Text('Sen ${skor[0]} – ${skor[1]} $rakipAd', style: _ys(14))),
      ],
      if (rakip != null && acik && !salliyor) ...[
        const SizedBox(height: 10),
        Center(child: _Dug('Yeni tur', ikon: Icons.refresh_rounded, onTap: () => m.eylem('tkm', 'tur'))),
      ],
    ]);
  }

  Widget _vs(int a, int b, String ya, String yb, {bool salla = false}) {
    Widget el(int s, String y) => Column(children: [
          _Salla(
            aktif: salla,
            child: SizedBox(width: 62, height: 62, child: CustomPaint(painter: _TkmPainter(s))),
          ),
          Text(y, style: _ys(12, w: FontWeight.w600)),
        ]);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        el(a, ya),
        Text('VS', style: _ys(18)),
        el(b, yb),
      ]),
    );
  }

  // ---------- Çiz Bil ----------
  Widget _ciz() {
    final c = m.ciz;
    final cizen = c['cizen'];
    final cizenBen = cizen == 'h';
    final puan = ((c['puan'] as List?) ?? []).map((e) => (e as List)).toList();
    final tahminler = ((c['tahminler'] as List?) ?? []).map((e) => (e as List)).toList();
    final kalan = math.max(0, m.kalanSn);
    final puanW = puan.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: [
              for (final p in puan)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                  decoration: _kutu(r: 999, kenar: 2, gol: 0),
                  child: Text('${p[0]} ${p[1]}', style: _ys(13, w: FontWeight.w600)),
                ),
            ]),
          );
    if (cizen == null) {
      final son = c['son']?.toString();
      return _baslik('Çiz Bil', children: [
        Center(child: Text(son ?? 'Kim çizecek?', style: _ys(16), textAlign: TextAlign.center)),
        puanW,
        const SizedBox(height: 12),
        Center(child: _Dug('Ben çizeyim', renk: _sari, ikon: Icons.edit_rounded, onTap: () => m.eylem('ciz', 'basla'))),
        const SizedBox(height: 8),
        Center(
            child: Text('Çizen gizli bir kelime alır, 80 saniyesi var.',
                style: _ys(13, w: FontWeight.w600, c: const Color(0xFF5A5148)))),
      ]);
    }
    final sure = Container(
      height: 12,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: _kutu(r: 999, kenar: 2.5, gol: 0),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: (kalan / 80).clamp(0.0, 1.0),
        child: Container(color: _pembe),
      ),
    );
    final tah = Container(
      constraints: const BoxConstraints(minHeight: 30, maxHeight: 92),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: _kutu(r: 12, kenar: 2.5, gol: 0),
      child: tahminler.isEmpty
          ? Text('Tahminler burada görünür',
              style: _ys(13, w: FontWeight.w600, c: const Color(0xFF7A7066)))
          : ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                for (final p in tahminler)
                  (p[1].toString().contains('bildi!'))
                      ? Text('${p[0]} bildi!',
                          style: _ys(14, c: const Color(0xFF078A5F)))
                      : RichText(
                          text: TextSpan(style: _ys(14, w: FontWeight.w600), children: [
                          TextSpan(text: '${p[0]}: ', style: _ys(14)),
                          TextSpan(text: p[1].toString()),
                        ])),
              ],
            ),
    );
    final sn = '${kalan.ceil()} sn';
    if (cizenBen) {
      return _baslik('Çiz Bil', children: [
        Center(child: Text('Bunu çiz: $sn', style: _ys(16))),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: _kutu(r: 14, gol: 0),
          child: Text('${c['kelime'] ?? ''}', style: _ys(24), textAlign: TextAlign.center),
        ),
        sure,
        _Tahta(m: m, cizebilir: true),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(8),
          decoration: _kutu(r: 18),
          child: _seritCubugu(),
        ),
        const SizedBox(height: 8),
        tah,
        puanW,
        const SizedBox(height: 10),
        Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
          if (isWindows || isMacOS)
            m.kalemAcik
                ? _Dug('Ekran kalemini kapat', renk: _pembe, ikon: Icons.close_rounded, onTap: () => m.kalemAc(false))
                : _Dug('Ekrana çiz', renk: _sari, ikon: Icons.edit_rounded, onTap: () => m.kalemAc(true)),
          _Dug('Bitir', renk: Colors.white, onTap: () => m.eylem('ciz', 'bitir')),
        ]),
      ]);
    }
    final bildi = c['bildi'] == true;
    void yolla() {
      final v = _tahmin.text.trim();
      if (v.isEmpty) return;
      m.eylem('ciz', 'tahmin', ek: {'m': v});
      _tahmin.clear();
      _odak.requestFocus();
    }
    return _baslik('Çiz Bil', children: [
      Center(child: Text('${c['cizenAd'] ?? ''} çiziyor · $sn', style: _ys(16), textAlign: TextAlign.center)),
      const SizedBox(height: 6),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: _kutu(r: 14, gol: 0),
        child: Text('${c['kelime'] ?? ''}',
            style: _ys(24).copyWith(letterSpacing: 2), textAlign: TextAlign.center),
      ),
      sure,
      _Tahta(m: m, cizebilir: false),
      const SizedBox(height: 8),
      tah,
      if (bildi)
        Center(child: Text('Bildin!', style: _ys(16, c: const Color(0xFF078A5F))))
      else
        Row(children: [
          Expanded(
            child: Container(
              height: 38,
              decoration: _kutu(r: 12, gol: 0),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              child: TextField(
                controller: _tahmin,
                focusNode: _odak,
                maxLength: 40,
                style: _ys(15, w: FontWeight.w600),
                cursorColor: _ink,
                onSubmitted: (_) => yolla(),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  counterText: '',
                  hintText: 'Tahminin…',
                  hintStyle: _ys(15, w: FontWeight.w600, c: const Color(0xFF9A9082)),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          _Dug('Gönder', onTap: yolla),
        ]),
      puanW,
    ]);
  }
}

// ---------------- parçalar ----------------

class _Kare extends StatefulWidget {
  final int deger;
  final bool yeni;
  final bool kazan;
  final VoidCallback? tikla;
  const _Kare({Key? key, required this.deger, required this.yeni, required this.kazan, this.tikla})
      : super(key: key);
  @override
  State<_Kare> createState() => _KareState();
}

class _KareState extends State<_Kare> {
  bool _ust = false;
  @override
  Widget build(BuildContext context) {
    final bos = widget.deger == 0;
    Color renk = Colors.white;
    if (widget.kazan) {
      renk = const Color(0xFFCAFFBF);
    } else if (bos && widget.tikla != null && _ust) {
      renk = const Color(0xFFFFF3C4);
    }
    return MouseRegion(
      cursor: widget.tikla != null ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _ust = true),
      onExit: (_) => setState(() => _ust = false),
      child: GestureDetector(
        onTap: widget.tikla,
        child: Container(
          decoration: _kutu(renk: renk, r: 16, kenar: 3, gol: 0),
          padding: const EdgeInsets.all(9),
          child: bos
              ? null
              : TweenAnimationBuilder<double>(
                  tween: Tween(begin: widget.yeni ? 0 : 1, end: 1),
                  duration: const Duration(milliseconds: 480),
                  builder: (_, v, __) {
                    final dam = Curves.elasticOut.transform(v.clamp(0.0, 1.0));
                    return Transform.scale(
                      scale: widget.yeni ? 0.4 + 0.6 * dam : 1,
                      child: CustomPaint(
                          painter: widget.deger == 1
                              ? _XPainter(math.min(1, v * 1.6))
                              : _OPainter(math.min(1, v * 1.6)),
                          size: Size.infinite),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

void _kismi(Canvas c, Path p, Paint pt, double t) {
  for (final mt in p.computeMetrics()) {
    c.drawPath(mt.extractPath(0, mt.length * t), pt);
  }
}

class _XPainter extends CustomPainter {
  final double t;
  _XPainter(this.t);
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 100;
    final pt = Paint()
      ..color = _pembe
      ..style = PaintingStyle.stroke
      ..strokeWidth = 15 * k
      ..strokeCap = StrokeCap.round;
    final a = Path()
      ..moveTo(22 * k, 24 * k)
      ..cubicTo(40 * k, 40 * k, 60 * k, 62 * k, 78 * k, 78 * k);
    final b = Path()
      ..moveTo(78 * k, 22 * k)
      ..cubicTo(60 * k, 40 * k, 42 * k, 60 * k, 22 * k, 78 * k);
    _kismi(c, a, pt, (t * 2).clamp(0.0, 1.0));
    if (t > 0.5) _kismi(c, b, pt, ((t - 0.5) * 2).clamp(0.0, 1.0));
  }

  @override
  bool shouldRepaint(_XPainter o) => o.t != t;
}

class _OPainter extends CustomPainter {
  final double t;
  _OPainter(this.t);
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 100;
    final pt = Paint()
      ..color = _mavi
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14 * k
      ..strokeCap = StrokeCap.round;
    final p = Path()
      ..moveTo(50 * k, 18 * k)
      ..cubicTo(70 * k, 17 * k, 83 * k, 32 * k, 82 * k, 51 * k)
      ..cubicTo(81 * k, 70 * k, 67 * k, 83 * k, 49 * k, 82 * k)
      ..cubicTo(30 * k, 81 * k, 17 * k, 67 * k, 18 * k, 49 * k)
      ..cubicTo(19 * k, 31 * k, 32 * k, 19 * k, 52 * k, 20 * k);
    _kismi(c, p, pt, t);
  }

  @override
  bool shouldRepaint(_OPainter o) => o.t != t;
}

class _XMini extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 64;
    final cerceve = RRect.fromRectAndRadius(
        Rect.fromLTWH(5 * k, 5 * k, 54 * k, 54 * k), Radius.circular(14 * k));
    c.drawRRect(cerceve, Paint()..color = Colors.white);
    c.drawRRect(
        cerceve,
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3 * k);
    final x = Paint()
      ..color = _pembe
      ..strokeWidth = 4.5 * k
      ..strokeCap = StrokeCap.round;
    c.drawLine(Offset(16 * k, 16 * k), Offset(27 * k, 27 * k), x);
    c.drawLine(Offset(27 * k, 16 * k), Offset(16 * k, 27 * k), x);
    c.drawLine(Offset(37 * k, 37 * k), Offset(48 * k, 48 * k), x);
    c.drawLine(Offset(48 * k, 37 * k), Offset(37 * k, 48 * k), x);
    c.drawCircle(
        Offset(40 * k, 24 * k),
        6 * k,
        Paint()
          ..color = _mavi
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5 * k);
    c.drawCircle(
        Offset(24 * k, 40 * k),
        6 * k,
        Paint()
          ..color = _mavi
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5 * k);
  }

  @override
  bool shouldRepaint(_XMini o) => false;
}

class _HatPainter extends CustomPainter {
  final int a, b;
  final double t;
  _HatPainter(this.a, this.b, this.t);
  Offset _p(int i, Size s) =>
      Offset(((i % 3) * 33.3 + 16.7) / 100 * s.width, ((i ~/ 3) * 33.3 + 16.7) / 100 * s.height);
  @override
  void paint(Canvas c, Size s) {
    final p = Offset.lerp(_p(a, s), _p(b, s), t)!;
    c.drawLine(
        _p(a, s),
        p,
        Paint()
          ..color = _ink
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_HatPainter o) => o.t != t || o.a != a || o.b != b;
}

/// 0 taş, 1 kağıt, 2 makas.
class _TkmPainter extends CustomPainter {
  final int tur;
  _TkmPainter(this.tur);
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 64;
    c.save();
    c.scale(k);
    final kenar = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    Paint dolgu(Color r) => Paint()..color = r;
    void ciz(Path p, Color r) {
      c.drawPath(p, dolgu(r));
      c.drawPath(p, kenar);
    }

    if (tur == 0) {
      final p = Path()
        ..moveTo(10, 44)
        ..cubicTo(7, 34, 14, 22, 24, 19)
        ..cubicTo(30, 11, 42, 12, 47, 19)
        ..cubicTo(56, 21, 60, 31, 57, 40)
        ..cubicTo(55, 47, 49, 50, 41, 50)
        ..lineTo(20, 50)
        ..cubicTo(15, 50, 11, 48, 10, 44)
        ..close();
      ciz(p, const Color(0xFFB8C0CC));
      c.drawPath(Path()..moveTo(22, 30)..quadraticBezierTo(25, 28, 28, 30), kenar);
      c.drawPath(Path()..moveTo(38, 28)..quadraticBezierTo(41, 26, 44, 28), kenar);
      c.drawPath(Path()..moveTo(30, 39)..quadraticBezierTo(33.5, 42, 37, 39), kenar);
    } else if (tur == 1) {
      ciz(
          Path()
            ..moveTo(14, 8)
            ..lineTo(40, 8)
            ..lineTo(52, 20)
            ..lineTo(52, 56)
            ..lineTo(14, 56)
            ..close(),
          Colors.white);
      ciz(
          Path()
            ..moveTo(40, 8)
            ..lineTo(40, 20)
            ..lineTo(52, 20)
            ..close(),
          const Color(0xFFE9E1CF));
      c.drawPath(Path()..moveTo(21, 33)..quadraticBezierTo(24, 31, 27, 33), kenar);
      c.drawPath(Path()..moveTo(37, 33)..quadraticBezierTo(40, 31, 43, 33), kenar);
      c.drawPath(Path()..moveTo(28, 42)..quadraticBezierTo(32, 45, 36, 42), kenar);
    } else {
      ciz(
          Path()
            ..moveTo(28, 29)
            ..lineTo(55, 9)
            ..cubicTo(57, 12, 56, 15, 53, 17)
            ..lineTo(32, 33)
            ..close(),
          const Color(0xFFDFE5EC));
      ciz(
          Path()
            ..moveTo(28, 35)
            ..lineTo(55, 55)
            ..cubicTo(57, 52, 56, 49, 53, 47)
            ..lineTo(32, 31)
            ..close(),
          const Color(0xFFC9D2DC));
      for (final y in [20.0, 44.0]) {
        c.drawCircle(Offset(16, y), 9, dolgu(_pembe));
        c.drawCircle(Offset(16, y), 9, kenar);
        c.drawCircle(Offset(16, y), 3.6, dolgu(Colors.white));
      }
      c.drawCircle(Offset(31, 32), 2.8, dolgu(_ink));
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_TkmPainter o) => o.tur != tur;
}

class _Salla extends StatefulWidget {
  final bool aktif;
  final Widget child;
  const _Salla({required this.aktif, required this.child});
  @override
  State<_Salla> createState() => _SallaState();
}

class _SallaState extends State<_Salla> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
        ..repeat(reverse: true);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.aktif) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, ch) => Transform.translate(
        offset: Offset(0, -6 + 10 * _c.value),
        child: Transform.rotate(angle: -0.17 + 0.31 * _c.value, child: ch),
      ),
      child: widget.child,
    );
  }
}

/// CM kart düğmesi: yalnız izleyici varken görünen oyuncak kutusu.
class UzakKutuDugmesi extends StatelessWidget {
  final VoidCallback onTap;
  final bool aktif;
  const UzakKutuDugmesi({Key? key, required this.onTap, required this.aktif}) : super(key: key);
  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'Oyuncak kutusu',
        child: GestureDetector(
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              width: 40,
              height: 40,
              decoration: _kutu(renk: aktif ? _sari : _krem, r: 20, gol: 2),
              child: CustomPaint(painter: _KutuIkon()),
            ),
          ),
        ),
      );
}

class _KutuIkon extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 24;
    final kenar = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6 * k
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    void r(Rect rc, Color col) {
      final rr = RRect.fromRectAndRadius(rc, Radius.circular(1.5 * k));
      c.drawRRect(rr, Paint()..color = col);
      c.drawRRect(rr, kenar);
    }

    r(Rect.fromLTWH(5 * k, 12 * k, 14 * k, 8 * k), const Color(0xFF9B5DE5));
    r(Rect.fromLTWH(4 * k, 9 * k, 16 * k, 3.4 * k), _sari);
    c.drawLine(Offset(12 * k, 9 * k), Offset(12 * k, 20 * k),
        Paint()..color = Colors.white..strokeWidth = 1.6 * k);
    for (final dx in [-1.0, 1.0]) {
      final p = Path()
        ..moveTo(12 * k, 9 * k)
        ..cubicTo((12 + 4 * dx) * k, 8 * k, (12 + 5 * dx) * k, 4 * k, (12 + 2.5 * dx) * k, 4.5 * k)
        ..cubicTo((12 + 1 * dx) * k, 5 * k, 12 * k, 6.5 * k, 12 * k, 9 * k);
      c.drawPath(p, Paint()..color = _pembe);
      c.drawPath(p, kenar..strokeWidth = 1.3 * k);
    }
  }

  @override
  bool shouldRepaint(_KutuIkon o) => false;
}


/// Ortak tahta: herkesin çizgileri; paylaşan buradan da çizer (Mac'te tek yol).
class _Tahta extends StatelessWidget {
  final UzakOyunModel m;
  final bool cizebilir;
  const _Tahta({required this.m, required this.cizebilir});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, bc) {
      final w = bc.maxWidth;
      final h = (w / m.oran).clamp(80.0, 420.0);
      List<int> nokta(Offset p) => [
            (p.dx / w * 1000).round().clamp(0, 1000),
            (p.dy / h * 1000).round().clamp(0, 1000),
          ];
      return Container(
        width: w,
        height: h,
        decoration: _kutu(r: 12, kenar: 2.5, gol: 0),
        clipBehavior: Clip.antiAlias,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: cizebilir
              ? (e) {
                  if (e.buttons != 1) return;
                  final q = nokta(e.localPosition);
                  m.tahtaBas(q[0], q[1]);
                }
              : null,
          onPointerMove: cizebilir
              ? (e) {
                  if (e.buttons != 1) return;
                  final q = nokta(e.localPosition);
                  m.tahtaSur(q[0], q[1]);
                }
              : null,
          onPointerUp: cizebilir ? (_) => m.tahtaBirak() : null,
          onPointerCancel: cizebilir ? (_) => m.tahtaBirak() : null,
          child: MouseRegion(
            cursor: cizebilir ? SystemMouseCursors.precise : MouseCursor.defer,
            child: CustomPaint(size: Size(w, h), painter: _TahtaPainter(m)),
          ),
        ),
      );
    });
  }
}

class _TahtaPainter extends CustomPainter {
  final UzakOyunModel m;
  _TahtaPainter(this.m);
  static const _kal = [3.0, 7.0, 13.0];

  void _cizgi(Canvas cv, Size s, List<int> n, int r, int k) {
    if (n.length < 2) return;
    final p = Paint()
      ..color = Color(kUzakKalemRenk[r.clamp(0, kUzakKalemRenk.length - 1)])
      ..strokeWidth = math.max(1.5, _kal[k.clamp(0, 2)] * s.width / 900)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    Offset o(int i) => Offset(n[i] / 1000 * s.width, n[i + 1] / 1000 * s.height);
    if (n.length == 2) {
      cv.drawCircle(o(0), p.strokeWidth / 2, p..style = PaintingStyle.fill);
      return;
    }
    final yol = Path()..moveTo(o(0).dx, o(0).dy);
    for (var i = 2; i + 1 < n.length; i += 2) {
      final q = o(i);
      yol.lineTo(q.dx, q.dy);
    }
    cv.drawPath(yol, p);
  }

  @override
  void paint(Canvas cv, Size s) {
    final a = m.aktif;
    for (final c in m.cizgiler.values) {
      if (a != null && c['o'] == 0 && c['i'] == m.aktifNo) continue;
      _cizgi(cv, s, c['n'] as List<int>, (c['r'] ?? 0) as int, (c['k'] ?? 1) as int);
    }
    if (a != null) _cizgi(cv, s, a, m.renk, m.kal);
  }

  @override
  bool shouldRepaint(covariant _TahtaPainter old) => true;
}
