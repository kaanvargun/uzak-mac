// Uzak (mobil): Bağlantı sekmesinin gövdesi. Güncelleme bandı, hesap şeridi, tek arama,
// hesabın cihaz kartları, diğer hesapların cihazları, Ekranımı paylaş kartı (Android),
// "Aradığın cihaz yok mu?" yardımı; altta RustDesk'in kendi sekmeleri (PeerTabPage).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/peer_tab_page.dart';
import 'package:flutter_hbb/common/widgets/peers_view.dart' show peerSearchText;
import 'package:flutter_hbb/desktop/widgets/uzak_hesap.dart';
import 'package:flutter_hbb/desktop/widgets/uzak_tema.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import '../widgets/uzak_mobil_guncelleme.dart';
import '../widgets/uzak_mobil_hesap.dart';
import '../widgets/uzak_mobil_veri.dart';
import 'home_page.dart';

/// Öneri satırı / bağlan oku için hedef.
class _Hedef {
  final String id;
  final String ad;
  final String os;
  _Hedef(this.id, this.ad, this.os);
}

class UzakMobilAnaGovde extends StatefulWidget {
  const UzakMobilAnaGovde({Key? key}) : super(key: key);

  @override
  State<UzakMobilAnaGovde> createState() => _UzakMobilAnaGovdeState();
}

class _UzakMobilAnaGovdeState extends State<UzakMobilAnaGovde> {
  final _veri = UzakMobilVeri.ben;
  final _arama = TextEditingController();
  final _aramaOdak = FocusNode();
  final Set<String> _acik = {};
  final Map<String, GlobalKey> _digerAnahtar = {};

  @override
  void initState() {
    super.initState();
    UzakHesaplar.etkiniKaydet();
    _veri.addListener(_degisti);
    _veri.baslat();
    gFFI.recentPeersModel.addListener(_degisti);
    bind.mainLoadRecentPeers();
  }

  @override
  void dispose() {
    _veri.removeListener(_degisti);
    _veri.birak();
    gFFI.recentPeersModel.removeListener(_degisti);
    if (peerSearchText.value.isNotEmpty) peerSearchText.value = '';
    _arama.dispose();
    _aramaOdak.dispose();
    super.dispose();
  }

  void _degisti() {
    if (mounted) setState(() {});
  }

  // ---------- arama ----------

  String get _ara => _arama.text.trim().toLowerCase();

  String get _araId => _ara.replaceAll(' ', '');

  bool get _rakam => _araId.isNotEmpty && RegExp(r'^\d+$').hasMatch(_araId);

  bool _eslesir(UzakMobilCihaz c) {
    final a = _ara;
    if (a.isEmpty) return true;
    if (c.ad.toLowerCase().contains(a)) return true;
    return _araId.isNotEmpty && c.id.contains(_araId);
  }

  void _aramaDegisti(String v) {
    // RustDesk sekmelerindeki kartlar da aynı metinle süzülür.
    peerSearchText.value = v.trim().replaceAll(RegExp(r'(?<=\d) (?=\d)'), '');
    setState(() {});
  }

  void _temizle() {
    _arama.clear();
    _aramaDegisti('');
  }

  void _idOdakla() {
    _aramaOdak.requestFocus();
    _arama.selection =
        TextSelection(baseOffset: 0, extentOffset: _arama.text.length);
  }

  /// Önce hesaptaki cihazlar, sonra son bağlanılanlar; hiçbiri yoksa yazılan ID.
  _Hedef? _hedef() {
    if (_ara.isEmpty) return null;
    final aday = <_Hedef>[];
    for (final c in _veri.liste) {
      if (c.buCihaz || !_eslesir(c)) continue;
      aday.add(_Hedef(c.id, c.ad.isEmpty ? formatID(c.id) : c.ad, c.os));
    }
    for (final Peer p in gFFI.recentPeersModel.peers) {
      final ad = p.alias.isNotEmpty ? p.alias : p.hostname;
      if (aday.any((h) => h.id == p.id)) continue;
      if (ad.toLowerCase().contains(_ara) ||
          (_rakam && p.id.contains(_araId))) {
        aday.add(_Hedef(p.id, ad.isEmpty ? formatID(p.id) : ad, p.platform));
      }
    }
    if (_rakam) {
      for (final h in aday) {
        if (h.id == _araId) return h;
      }
      if (aday.isEmpty || _araId.length >= 9) return _Hedef(_araId, '', '');
    }
    return aday.isEmpty ? null : aday.first;
  }

  void _baglan() {
    final h = _hedef();
    if (h == null) {
      _idOdakla();
      return;
    }
    connect(context, h.id);
  }

  // ---------- düzen ----------

  int _sutun(double genislik) {
    if (genislik < 600) return 2;
    if (genislik < 1000) return 4;
    return 5;
  }

  double _kenar(BuildContext context) => uzakTablet(context) ? 20 : 12;

  Widget _hesapSeridi(UzakRenk r) {
    final etkin = gFFI.userModel.userName.value;
    final hesaplar = UzakHesaplar.liste();
    if (etkin.isNotEmpty &&
        !hesaplar.any((h) => h.ad.toLowerCase() == etkin.toLowerCase())) {
      hesaplar.insert(0, UzakHesap(etkin, '', ''));
    }
    Widget cip(
        {required Widget onek,
        required String etiket,
        bool aktif = false,
        VoidCallback? onTap}) {
      return Padding(
        padding: const EdgeInsets.only(right: UzakBosluk.s8),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(UzakKose.tam),
            onTap: onTap,
            child: Container(
              height: 40,
              padding: const EdgeInsets.only(left: 5, right: UzakBosluk.s12),
              decoration: BoxDecoration(
                color: aktif ? r.accentSoft : r.surface,
                borderRadius: BorderRadius.circular(UzakKose.tam),
                border: Border.all(
                    color: aktif ? r.accent.withOpacity(0.45) : r.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  onek,
                  const SizedBox(width: UzakBosluk.s8),
                  Text(etiket,
                      style: UzakYazi.small(r, renk: r.text).copyWith(
                          fontWeight:
                              aktif ? FontWeight.w700 : FontWeight.w500)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final h in hesaplar)
            () {
              final aktif = h.ad.toLowerCase() == etkin.toLowerCase();
              return cip(
                  onek: UzakAvatar(h.ad, boyut: 28),
                  etiket: h.ad,
                  aktif: aktif,
                  onTap: aktif ? null : () => UzakHesaplar.gecVeBildir(h));
            }(),
          cip(
              onek: SizedBox(
                  width: 28,
                  height: 28,
                  child: Icon(Icons.add_rounded, size: 20, color: r.textMuted)),
              etiket: 'Hesap ekle',
              onTap: () => uzakMobilHesapEkle(context)),
        ],
      ),
    );
  }

  Widget _yuvarDugme(UzakRenk r, IconData ikon, String ipucu,
      {required VoidCallback onTap, bool mavi = false}) {
    return Tooltip(
      message: ipucu,
      child: Material(
        color: mavi ? r.accent : r.surfaceSunk,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(ikon, size: 20, color: mavi ? r.accentFg : r.textMuted),
          ),
        ),
      ),
    );
  }

  Widget _aramaAlani(UzakRenk r) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
          UzakBosluk.s16, UzakBosluk.s8, UzakBosluk.s8, UzakBosluk.s8),
      decoration: BoxDecoration(
        color: r.surface,
        borderRadius: BorderRadius.circular(UzakKose.lg),
        border: Border.all(color: r.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Cihaz adı ya da ID', style: UzakYazi.caption(r)),
                TextField(
                  controller: _arama,
                  focusNode: _aramaOdak,
                  cursorColor: r.text,
                  style: UzakYazi.h2(r),
                  textInputAction: TextInputAction.go,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: _aramaDegisti,
                  onSubmitted: (_) => _baglan(),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 4),
                    hintText: 'Ara ya da ID yaz',
                    hintStyle: UzakYazi.h2(r, renk: r.textFaint),
                  ),
                ),
              ],
            ),
          ),
          if (_arama.text.isNotEmpty) ...[
            _yuvarDugme(r, Icons.close_rounded, 'Temizle', onTap: _temizle),
            const SizedBox(width: UzakBosluk.s8),
          ],
          _yuvarDugme(r, Icons.arrow_forward_rounded, 'Bağlan',
              onTap: _baglan, mavi: true),
        ],
      ),
    );
  }

  Widget _oneri(UzakRenk r) {
    final h = _hedef();
    if (h == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: UzakBosluk.s8),
      child: Material(
        color: r.surfaceRaised,
        borderRadius: BorderRadius.circular(UzakKose.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(UzakKose.md),
          onTap: () => connect(context, h.id),
          child: Container(
            padding: const EdgeInsets.symmetric(
                horizontal: UzakBosluk.s12, vertical: UzakBosluk.s12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(UzakKose.md),
              border: Border.all(color: r.border),
            ),
            child: Row(
              children: [
                Icon(
                    h.ad.isEmpty
                        ? Icons.arrow_forward_rounded
                        : uzakCihazIkonu(h.os),
                    size: 18,
                    color: r.textMuted),
                const SizedBox(width: UzakBosluk.s12),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      if (h.ad.isNotEmpty)
                        TextSpan(
                            text: '${h.ad}  ',
                            style: UzakYazi.body(r)
                                .copyWith(fontWeight: FontWeight.w700)),
                      TextSpan(
                          text: formatID(h.id),
                          style: UzakYazi.id(r, boyut: 13, renk: r.textMuted)),
                      TextSpan(
                          text: ' · ID\'sine bağlan ↵',
                          style: UzakYazi.small(r)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------- kartlar ----------

  Future<void> _adDegistir(UzakMobilCihaz c) async {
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
            Text('Boş bırakırsan cihazın kendi adı kullanılır',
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
    await _veri.adDegistir(c.id, yeni);
  }

  Future<void> _digerOnay(UzakHesap h, UzakMobilCihaz c) async {
    final r = UzakRenk.of(context);
    final tamam = await showDialog<bool>(
      context: context,
      builder: (ctx) => UzakDiyalog(
        baslik: '${h.ad} hesabına geçilsin mi?',
        icerik: Text(
            '${h.ad} hesabına geçilecek; bu cihaz da ${h.ad} hesabının cihazları arasında görünecek.',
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

  Widget _kartMenusu(UzakRenk r, UzakMobilCihaz c, UzakHesap? diger) {
    return SizedBox(
      width: 32,
      height: 32,
      child: PopupMenuButton<String>(
        tooltip: 'Diğer işlemler',
        padding: EdgeInsets.zero,
        icon: Icon(Icons.more_vert_rounded, size: 20, color: r.textMuted),
        color: r.surfaceRaised,
        surfaceTintColor: Colors.transparent,
        shape: UzakMenu.sekil(r),
        itemBuilder: (_) {
          PopupMenuItem<String> satir(String deger, IconData ikon, String ad) =>
              PopupMenuItem<String>(
                value: deger,
                child: Row(children: [
                  Icon(ikon, size: 18, color: r.textMuted),
                  const SizedBox(width: UzakBosluk.s12),
                  Text(ad, style: UzakYazi.body(r)),
                ]),
              );
          return [
            if (!c.buCihaz) satir('baglan', Icons.connected_tv_rounded, 'Bağlan'),
            if (!c.buCihaz && diger == null)
              satir('dosya', Icons.folder_outlined, 'Dosya aktarımı'),
            if (diger == null)
              satir('ad', Icons.edit_outlined, 'Adını değiştir'),
            satir('id', Icons.copy_rounded, 'ID\'yi kopyala'),
          ];
        },
        onSelected: (v) {
          switch (v) {
            case 'baglan':
              diger == null ? connect(context, c.id) : _digerOnay(diger, c);
              break;
            case 'dosya':
              connect(context, c.id, isFileTransfer: true);
              break;
            case 'ad':
              _adDegistir(c);
              break;
            default:
              Clipboard.setData(ClipboardData(text: c.id));
              showToast('ID kopyalandı');
          }
        },
      ),
    );
  }

  Widget _kart(UzakRenk r, UzakMobilCihaz c, {UzakHesap? diger}) {
    final ad = c.ad.isEmpty ? formatID(c.id) : c.ad;
    final cevrimdisi = !c.cevrimici && !c.buCihaz;
    void baglan() =>
        diger == null ? connect(context, c.id) : _digerOnay(diger, c);
    final altYazi = cevrimdisi && c.sonGorulme > 0
        ? '${formatID(c.id)} · ${uzakGoreli(c.sonGorulme)}'
        : formatID(c.id);
    return Container(
      decoration: BoxDecoration(
        color: r.surface,
        borderRadius: BorderRadius.circular(UzakKose.lg),
        border: Border.all(color: r.border),
        boxShadow: UzakGolge.kart(r),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: c.buCihaz ? null : baglan,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Opacity(
                  opacity: cevrimdisi ? 0.55 : 1,
                  child: Container(
                    color: str2color('${c.id}${c.os}'),
                    alignment: Alignment.center,
                    child: Icon(uzakCihazIkonu(c.os),
                        size: 40, color: Colors.white),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 2, 8),
                child: Row(
                  children: [
                    UzakNokta(
                        cevrimdisi ? r.textFaint : r.online, boyut: 8),
                    const SizedBox(width: UzakBosluk.s8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(ad,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: UzakYazi.body(r).copyWith(
                                        fontWeight: FontWeight.w700)),
                              ),
                              if (c.buCihaz) ...[
                                const SizedBox(width: 6),
                                const UzakRozet('Bu cihaz'),
                              ],
                            ],
                          ),
                          Text(altYazi,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: UzakYazi.caption(r)),
                        ],
                      ),
                    ),
                    _kartMenusu(r, c, diger),
                  ],
                ),
              ),
              if (cevrimdisi)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                  child: SizedBox(
                    height: 32,
                    child: OutlinedButton(
                      onPressed: baglan,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: r.text,
                        side: BorderSide(color: r.border),
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(UzakKose.sm)),
                      ),
                      child: Text('Yine de dene',
                          style: UzakYazi.small(r, renk: r.text)
                              .copyWith(fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _izgara(UzakRenk r, List<UzakMobilCihaz> l, {UzakHesap? diger}) {
    final dene = l.any((c) => !c.cevrimici && !c.buCihaz);
    return LayoutBuilder(builder: (context, k) {
      final n = _sutun(MediaQuery.of(context).size.width);
      return GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: l.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: n,
          mainAxisSpacing: UzakBosluk.s12,
          crossAxisSpacing: UzakBosluk.s12,
          mainAxisExtent: dene ? 196 : 154,
        ),
        itemBuilder: (_, i) => _kart(r, l[i], diger: diger),
      );
    });
  }

  Widget _iskelet(UzakRenk r) {
    final n = _sutun(MediaQuery.of(context).size.width);
    return GridView.count(
      crossAxisCount: n,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: UzakBosluk.s12,
      crossAxisSpacing: UzakBosluk.s12,
      childAspectRatio: 1.1,
      children: [
        for (var i = 0; i < n; i++)
          Container(
            padding: const EdgeInsets.all(UzakBosluk.s12),
            decoration: BoxDecoration(
              color: r.surface,
              borderRadius: BorderRadius.circular(UzakKose.lg),
              border: Border.all(color: r.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Expanded(child: UzakIskelet(yukseklik: double.infinity)),
                SizedBox(height: UzakBosluk.s8),
                UzakIskelet(genislik: 90, yukseklik: 12),
                SizedBox(height: 6),
                UzakIskelet(genislik: 60, yukseklik: 10),
              ],
            ),
          ),
      ],
    );
  }

  Widget _hataKarti(UzakRenk r) {
    return Container(
      padding: const EdgeInsets.all(UzakBosluk.s16),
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
              child: Text('${_veri.hata}. İnternet bağlantını kontrol et.',
                  style: UzakYazi.small(r, renk: r.text))),
          UzakDugme('Tekrar dene', kucuk: true, onPressed: _veri.yenile),
        ],
      ),
    );
  }

  void _digerleriGoster(UzakMobilDiger d) {
    final a = d.hesap.ad.toLowerCase();
    setState(() => _acik.add(a));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _digerAnahtar[a]?.currentContext;
      if (c != null) {
        Scrollable.ensureVisible(c,
            duration: UzakSure.yavas, curve: UzakSure.egri);
      }
    });
  }

  Widget _digerBolum(UzakRenk r, UzakMobilDiger d) {
    final anahtar = d.hesap.ad.toLowerCase();
    final suzulen = d.cihazlar.where(_eslesir).toList();
    final acik =
        _acik.contains(anahtar) || (_ara.isNotEmpty && suzulen.isNotEmpty);
    late final String baslik;
    switch (d.durum) {
      case UzakDigerDurum.tamam:
        baslik = d.cihazlar.isEmpty
            ? '${d.hesap.ad} hesabında cihaz yok'
            : '${d.hesap.ad} hesabında ${d.cihazlar.length} cihaz (${d.cevrimici} çevrimiçi) · dokun, o hesapla bağlan';
        break;
      case UzakDigerDurum.suresiDolmus:
        baslik = '${d.hesap.ad} hesabı · oturum süresi dolmuş';
        break;
      case UzakDigerDurum.hata:
        baslik = '${d.hesap.ad} hesabına ulaşılamadı';
        break;
    }
    final acilir = d.durum == UzakDigerDurum.tamam && d.cihazlar.isNotEmpty;
    return Column(
      key: _digerAnahtar.putIfAbsent(anahtar, () => GlobalKey()),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(top: UzakBosluk.s12),
          decoration: BoxDecoration(
            color: r.surface,
            borderRadius: BorderRadius.circular(UzakKose.md),
            border: Border.all(color: r.border),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(UzakKose.md),
              onTap: acilir
                  ? () => setState(() {
                        if (!_acik.remove(anahtar)) _acik.add(anahtar);
                      })
                  : (d.durum == UzakDigerDurum.suresiDolmus
                      ? () => uzakMobilHesapEkle(context)
                      : null),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: UzakBosluk.s12, vertical: UzakBosluk.s12),
                child: Row(
                  children: [
                    Icon(
                        acik && acilir
                            ? Icons.expand_more_rounded
                            : Icons.chevron_right_rounded,
                        size: 20,
                        color: r.textMuted),
                    const SizedBox(width: UzakBosluk.s8),
                    UzakAvatar(d.hesap.ad, boyut: 24),
                    const SizedBox(width: UzakBosluk.s8),
                    Expanded(
                        child: Text(baslik,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: UzakYazi.small(r, renk: r.text))),
                    if (d.durum == UzakDigerDurum.suresiDolmus)
                      UzakDugme('Yeniden giriş',
                          kucuk: true,
                          onPressed: () => uzakMobilHesapEkle(context)),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (acik && suzulen.isNotEmpty) ...[
          const SizedBox(height: UzakBosluk.s12),
          _izgara(r, suzulen, diger: d.hesap),
        ],
      ],
    );
  }

  Widget _paylasKarti(UzakRenk r) {
    void ac() => HomePage.homeKey.currentState?.paylasSekmesineGec();
    return Container(
      margin: const EdgeInsets.only(top: UzakBosluk.s16),
      padding: const EdgeInsets.all(UzakBosluk.s12),
      decoration: BoxDecoration(
        color: r.surface,
        borderRadius: BorderRadius.circular(UzakKose.lg),
        border: Border.all(color: r.border),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: r.accentSoft,
              borderRadius: BorderRadius.circular(UzakKose.md),
            ),
            child: Icon(Icons.cast_rounded, color: r.accent, size: 24),
          ),
          const SizedBox(width: UzakBosluk.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Ekranımı paylaş',
                    style: UzakYazi.body(r)
                        .copyWith(fontWeight: FontWeight.w700)),
                Text('Link gönder, izlesinler',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: UzakYazi.small(r)),
              ],
            ),
          ),
          const SizedBox(width: UzakBosluk.s8),
          UzakDugme('Paylaşmaya başla',
              kucuk: true, tur: UzakDugmeTur.birincil, onPressed: ac),
        ],
      ),
    );
  }

  Widget _yardim(UzakRenk r, List<UzakMobilDiger> digerler) {
    Widget bag(String metin, VoidCallback onTap) => InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(UzakKose.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            child: Text(metin,
                style: UzakYazi.small(r, renk: r.text).copyWith(
                    decoration: TextDecoration.underline,
                    fontWeight: FontWeight.w600)),
          ),
        );
    final ayrac = Text(' · ', style: UzakYazi.small(r));
    return Padding(
      padding: const EdgeInsets.only(top: UzakBosluk.s16),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Aradığın cihaz yok mu? ', style: UzakYazi.small(r)),
          for (final d in digerler) ...[
            bag('${d.hesap.ad} hesabına bak', () => _digerleriGoster(d)),
            ayrac,
          ],
          bag('Hesap ekle', () => uzakMobilHesapEkle(context)),
          ayrac,
          bag('ID ile bağlan', _idOdakla),
        ],
      ),
    );
  }

  Widget _bos(UzakRenk r) {
    return Container(
      padding: const EdgeInsets.all(UzakBosluk.s16),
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
              'Diğer cihazında Uzak\'a aynı hesapla giriş yap; burada görünür ve tek dokunuşla bağlanırsın.',
              style: UzakYazi.small(r)),
        ],
      ),
    );
  }

  Widget _cihazlar(UzakRenk r) {
    if (!_veri.yuklendi) return _iskelet(r);
    if (_veri.hata.isNotEmpty && _veri.liste.isEmpty) return _hataKarti(r);
    final baskasi = _veri.liste.where((c) => !c.buCihaz).toList();
    final suzulen = _veri.liste.where(_eslesir).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (baskasi.isEmpty && _ara.isEmpty) ...[
          _bos(r),
          const SizedBox(height: UzakBosluk.s12),
        ],
        if (suzulen.isNotEmpty)
          _izgara(r, suzulen)
        else if (_ara.isNotEmpty)
          Text('"${_arama.text.trim()}" ile eşleşen cihaz yok.',
              style: UzakYazi.small(r)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    final kenar = _kenar(context);
    final digerler = _veri.digerListesi;
    final paylas = isAndroid && !bind.isOutgoingOnly();
    final etkin = gFFI.userModel.userName.value;
    return DefaultTextStyle(
      style: UzakYazi.body(r),
      child: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(kenar, UzakBosluk.s12, kenar, 0),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                const UzakMobilGuncellemeBandi(),
                _hesapSeridi(r),
                const SizedBox(height: UzakBosluk.s12),
                _aramaAlani(r),
                _oneri(r),
                const SizedBox(height: UzakBosluk.s16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                          etkin.isEmpty ? 'Cihazlarım' : '$etkin · cihazlarım',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: UzakYazi.h2(r)),
                    ),
                    if (_veri.yuklendi && _veri.liste.isNotEmpty)
                      Text('${_veri.cevrimiciSayi} çevrimiçi',
                          style: UzakYazi.small(r)),
                    IconButton(
                      tooltip: 'Yenile',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.refresh_rounded,
                          size: 20, color: r.textMuted),
                      onPressed: _veri.yenile,
                    ),
                  ],
                ),
                const SizedBox(height: UzakBosluk.s8),
                _cihazlar(r),
                if (_veri.yuklendi)
                  for (final d in digerler) _digerBolum(r, d),
                if (paylas) _paylasKarti(r),
                if (_veri.yuklendi) _yardim(r, digerler),
                const SizedBox(height: UzakBosluk.s20),
              ]),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: kenar - 2),
            sliver: SliverFillRemaining(
              hasScrollBody: true,
              child: PeerTabPage(),
            ),
          ),
        ],
      ),
    );
  }
}
