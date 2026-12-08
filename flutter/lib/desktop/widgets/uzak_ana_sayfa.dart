// Uzak: ana ekran. Sabit başlık (logo · arama/ID · Ekranımı paylaş · hesap · ayarlar), paylaşım canlı bandı,
// Cihazlarım (hesap şeridi, kartlar), son bağlantılar. Hesap menüsü kayıtlı hesaplar arasında tek tıkla geçer.
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/desktop/pages/connection_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import 'uzak_guncelleme.dart';
import 'uzak_hesap.dart';
import 'uzak_paylas.dart';
import 'uzak_tema.dart';

class UzakAnaSayfa extends StatefulWidget {
  /// Kurulum/güncelleme gibi sistem kartları (varsa) üstte gösterilir.
  final Widget? ustKart;
  const UzakAnaSayfa({Key? key, this.ustKart}) : super(key: key);

  @override
  State<UzakAnaSayfa> createState() => _UzakAnaSayfaState();
}

class _UzakAnaSayfaState extends State<UzakAnaSayfa> {
  final _arama = TextEditingController();
  final _aramaOdak = FocusNode();
  final _aramaMetni = ValueNotifier<String>('');
  final _kaydirma = ScrollController();
  final _baglanti = LayerLink();
  double _aramaGenislik = UzakBosluk.aramaGenislik;

  @override
  void initState() {
    super.initState();
    // Bu sürümden önce giriş yapılmış hesabı da kayıtlı hesaplara al.
    UzakHesaplar.etkiniKaydet();
    gFFI.recentPeersModel.addListener(_sonGuncellendi);
    CihazlarimPaneli.idler.addListener(_sonGuncellendi);
    bind.mainLoadRecentPeers();
  }

  @override
  void dispose() {
    gFFI.recentPeersModel.removeListener(_sonGuncellendi);
    CihazlarimPaneli.idler.removeListener(_sonGuncellendi);
    _arama.dispose();
    _aramaOdak.dispose();
    _aramaMetni.dispose();
    _kaydirma.dispose();
    super.dispose();
  }

  void _sonGuncellendi() {
    if (mounted) setState(() {});
  }

  /// Yalnız rakam (ve boşluk) yazıldıysa ID olarak ele alınır.
  String get _yazilanId {
    final t = _arama.text.trim();
    if (t.isEmpty || !RegExp(r'^[0-9 ]+$').hasMatch(t)) return '';
    return t.replaceAll(' ', '');
  }

  void _baglan() {
    final id = _yazilanId;
    if (id.isEmpty) return;
    connect(context, id);
  }

  void _idOdakla() {
    _aramaOdak.requestFocus();
    _arama.selection =
        TextSelection(baseOffset: 0, extentOffset: _arama.text.length);
  }

  Widget _logo(UzakRenk r) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: r.surface,
            borderRadius: BorderRadius.circular(UzakKose.sm),
            border: Border.all(color: r.border),
          ),
          child: Icon(Icons.desktop_windows_rounded, color: r.text, size: 18),
        ),
        const SizedBox(width: UzakBosluk.s8),
        Text('Uzak', style: UzakYazi.h2(r)),
      ],
    );
  }

  Widget _aramaAlani(UzakRenk r) {
    return CompositedTransformTarget(
      link: _baglanti,
      child: LayoutBuilder(builder: (context, k) {
        _aramaGenislik = k.maxWidth;
        return SizedBox(
          height: 40,
          child: TextField(
            controller: _arama,
            focusNode: _aramaOdak,
            cursorColor: r.text,
            style: UzakYazi.body(r),
            onChanged: (v) {
              _aramaMetni.value = v;
              setState(() {});
            },
            onSubmitted: (_) => _baglan(),
            decoration: uzakAlanSusu(
              r,
              ipucu: 'Cihaz adı ya da ID',
              onek: Icon(Icons.search_rounded, size: 20, color: r.textMuted),
              sonek: _arama.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Temizle',
                      icon: Icon(Icons.close_rounded,
                          size: 18, color: r.textMuted),
                      onPressed: () {
                        _arama.clear();
                        _aramaMetni.value = '';
                        setState(() {});
                      },
                    ),
            ),
          ),
        );
      }),
    );
  }

  Widget _baslik(UzakRenk r) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: UzakBosluk.s32, vertical: UzakBosluk.s12),
      decoration: BoxDecoration(
        color: r.bg,
        border: Border(bottom: BorderSide(color: r.border)),
      ),
      child: LayoutBuilder(builder: (context, k) {
        final dar = k.maxWidth < 860;
        return Row(
          children: [
            _logo(r),
            const SizedBox(width: UzakBosluk.s24),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                      maxWidth: UzakBosluk.aramaGenislik),
                  child: _aramaAlani(r),
                ),
              ),
            ),
            const SizedBox(width: UzakBosluk.s16),
            UzakPaylasDugmesi(kompakt: dar),
            const SizedBox(width: UzakBosluk.s8),
            const UzakHesapMenusu(),
            const SizedBox(width: UzakBosluk.s4),
            UzakIkonDugme(Icons.settings_outlined, 'Ayarlar',
                onPressed: () => DesktopTabPage.onAddSetting()),
          ],
        );
      }),
    );
  }

  /// Aramaya uyan, hesapta olmayan son bağlanılan cihazlar (açılır listede gösterilir).
  List<Peer> _sonEslesen() {
    final a = _arama.text.trim().toLowerCase();
    if (a.isEmpty) return [];
    final aId = a.replaceAll(' ', '');
    final hesapta = CihazlarimPaneli.idler.value;
    return gFFI.recentPeersModel.peers.where((p) {
      if (hesapta.contains(p.id) || p.id == _yazilanId) return false;
      final ad = p.alias.isNotEmpty ? p.alias : p.hostname;
      return ad.toLowerCase().contains(a) ||
          (aId.isNotEmpty && RegExp(r'^\d+$').hasMatch(aId) && p.id.contains(aId));
    }).take(4).toList();
  }

  Widget _oneriSatir(UzakRenk r, Peer p) {
    final ad = p.alias.isNotEmpty
        ? p.alias
        : (p.hostname.isNotEmpty ? p.hostname : formatID(p.id));
    return InkWell(
      onTap: () => connect(context, p.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: UzakBosluk.s12, vertical: UzakBosluk.s8),
        child: Row(
          children: [
            Icon(uzakCihazIkonu(p.platform), size: 18, color: r.textMuted),
            const SizedBox(width: UzakBosluk.s12),
            Expanded(
              child: Text(ad,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UzakYazi.body(r)),
            ),
            Text(formatID(p.id), style: UzakYazi.id(r, boyut: 12)),
          ],
        ),
      ),
    );
  }

  Widget _oneri(UzakRenk r) {
    final id = _yazilanId;
    final son = _sonEslesen();
    if (id.isEmpty && son.isEmpty) return const SizedBox.shrink();
    if (id.isEmpty) {
      return CompositedTransformFollower(
        link: _baglanti,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        followerAnchor: Alignment.topLeft,
        offset: const Offset(0, UzakBosluk.s4),
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: _aramaGenislik,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: UzakBosluk.s4),
              decoration: BoxDecoration(
                color: r.surfaceRaised,
                borderRadius: BorderRadius.circular(UzakKose.md),
                border: Border.all(color: r.border),
                boxShadow: UzakGolge.yuzen,
              ),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(UzakBosluk.s12,
                          UzakBosluk.s4, UzakBosluk.s12, UzakBosluk.s4),
                      child: Text('Son bağlanılanlar',
                          style: UzakYazi.caption(r)),
                    ),
                    ...son.map((p) => _oneriSatir(r, p)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return CompositedTransformFollower(
      link: _baglanti,
      showWhenUnlinked: false,
      targetAnchor: Alignment.bottomLeft,
      followerAnchor: Alignment.topLeft,
      offset: const Offset(0, UzakBosluk.s4),
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _aramaGenislik,
          child: Container(
            decoration: BoxDecoration(
              color: r.surfaceRaised,
              borderRadius: BorderRadius.circular(UzakKose.md),
              border: Border.all(color: r.border),
              boxShadow: UzakGolge.yuzen,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(UzakKose.md),
                onTap: _baglan,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: UzakBosluk.s12, vertical: UzakBosluk.s12),
                  child: Row(
                    children: [
                      Icon(Icons.arrow_forward_rounded,
                          size: 18, color: r.textMuted),
                      const SizedBox(width: UzakBosluk.s12),
                      Expanded(
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(
                                text: formatID(id),
                                style: UzakYazi.id(r, boyut: 14, renk: r.text)),
                            TextSpan(
                                text: ' ID\'sine bağlan',
                                style: UzakYazi.body(r)),
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text('↵', style: UzakYazi.small(r)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sonBaglantilar(UzakRenk r) {
    final hesapta = CihazlarimPaneli.idler.value;
    final a = _arama.text.trim().toLowerCase();
    final aId = a.replaceAll(' ', '');
    final List<Peer> l = gFFI.recentPeersModel.peers.where((p) {
      if (hesapta.contains(p.id)) return false;
      if (a.isEmpty) return true;
      final ad = p.alias.isNotEmpty ? p.alias : p.hostname;
      return ad.toLowerCase().contains(a) ||
          (aId.isNotEmpty && p.id.contains(aId));
    }).take(6).toList();
    if (l.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: UzakBosluk.s32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Son bağlanılanlar', style: UzakYazi.h2(r)),
          const SizedBox(height: UzakBosluk.s8),
          ...l.map((p) {
            final ad = p.alias.isNotEmpty
                ? p.alias
                : (p.hostname.isNotEmpty ? p.hostname : formatID(p.id));
            return Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(UzakKose.sm),
                onTap: () => connect(context, p.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: UzakBosluk.s8, horizontal: UzakBosluk.s8),
                  child: Row(
                    children: [
                      Icon(uzakCihazIkonu(p.platform),
                          size: 18, color: r.textMuted),
                      const SizedBox(width: UzakBosluk.s12),
                      Expanded(
                        child: Text(ad,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: UzakYazi.body(r)),
                      ),
                      Text(formatID(p.id), style: UzakYazi.id(r, boyut: 12)),
                      const SizedBox(width: UzakBosluk.s8),
                      Icon(Icons.chevron_right_rounded,
                          size: 18, color: r.textFaint),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Material(
      color: r.bg,
      child: DefaultTextStyle(
        style: UzakYazi.body(r),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Column(
              children: [
                _baslik(r),
                const UzakPaylasBandi(),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _kaydirma,
                    padding: const EdgeInsets.all(UzakBosluk.s32),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                            maxWidth: UzakBosluk.icerikGenislik),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const UzakGuncellemeBandi(),
                            if (widget.ustKart != null)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 360),
                                  child: widget.ustKart!,
                                ),
                              ),
                            CihazlarimPaneli(
                                arama: _aramaMetni, idOdakla: _idOdakla),
                            _sonBaglantilar(r),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                ChangeNotifierProvider.value(
                  value: gFFI.serverModel,
                  child: const OnlineStatusWidget(),
                ),
              ],
            ),
            _oneri(r),
          ],
        ),
      ),
    );
  }
}

/// Sağ üstteki hesap düğmesi: etkin hesap üstte, diğer kayıtlı hesaplar tek tıkla, hesap ekle, güncellemeler, çıkış.
class UzakHesapMenusu extends StatelessWidget {
  const UzakHesapMenusu({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return PopupMenuButton<String>(
      tooltip: 'Hesaplar',
      offset: const Offset(0, 48),
      color: r.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      constraints: const BoxConstraints(minWidth: 264),
      shape: UzakMenu.sekil(r),
      itemBuilder: (context) {
        final etkin = gFFI.userModel.userName.value;
        final hesaplar = UzakHesaplar.liste();
        final digerleri = hesaplar
            .where((h) => h.ad.toLowerCase() != etkin.toLowerCase())
            .toList();
        PopupMenuItem<String> satir(String deger, IconData ikon, String ad,
            {Color? renk}) {
          return PopupMenuItem<String>(
            value: deger,
            child: Row(children: [
              Icon(ikon, size: 18, color: renk ?? r.textMuted),
              const SizedBox(width: UzakBosluk.s12),
              Text(ad, style: UzakYazi.body(r, renk: renk)),
            ]),
          );
        }

        return [
          if (etkin.isNotEmpty)
            PopupMenuItem<String>(
              value: 'etkin',
              height: 56,
              child: Row(children: [
                UzakAvatar(etkin, boyut: 32),
                const SizedBox(width: UzakBosluk.s12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(etkin,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: UzakYazi.body(r)
                              .copyWith(fontWeight: FontWeight.w700)),
                      Text('Bu bilgisayar bu hesapta',
                          style: UzakYazi.caption(r)),
                    ],
                  ),
                ),
                Icon(Icons.check_rounded, size: 18, color: r.accent),
              ]),
            ),
          ...digerleri.map((h) => PopupMenuItem<String>(
                value: 'h:${h.ad}',
                child: Row(children: [
                  UzakAvatar(h.ad, boyut: 24),
                  const SizedBox(width: UzakBosluk.s12),
                  Expanded(
                      child: Text(h.ad,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: UzakYazi.body(r))),
                ]),
              )),
          const PopupMenuDivider(),
          satir('ekle', Icons.person_add_alt_1_outlined, 'Hesap ekle'),
          satir('guncelleme', Icons.system_update_alt_rounded, 'Güncellemeler'),
          const PopupMenuDivider(),
          satir('cikis', Icons.logout_rounded, 'Çıkış yap', renk: r.danger),
        ];
      },
      onSelected: (v) async {
        if (v == 'guncelleme') {
          await UzakGuncelleme.pencere(context);
        } else if (v == 'ekle') {
          await UzakHesaplar.hesapEkle(context);
        } else if (v == 'cikis') {
          await UzakHesaplar.cikis();
        } else if (v.startsWith('h:')) {
          final ad = v.substring(2);
          for (final h in UzakHesaplar.liste()) {
            if (h.ad.toLowerCase() == ad.toLowerCase()) {
              await UzakHesaplar.gecVeBildir(h);
              break;
            }
          }
        }
      },
      child: Container(
        height: 40,
        padding: const EdgeInsets.fromLTRB(6, 0, UzakBosluk.s8, 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(UzakKose.md),
          border: Border.all(color: r.border),
        ),
        child: Obx(() {
          final ad = gFFI.userModel.userName.value;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              UzakAvatar(ad, boyut: 28),
              const SizedBox(width: UzakBosluk.s8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140),
                child: Text(ad,
                    overflow: TextOverflow.ellipsis,
                    style: UzakYazi.small(r, renk: r.text)
                        .copyWith(fontWeight: FontWeight.w600)),
              ),
              Icon(Icons.expand_more_rounded, size: 18, color: r.textMuted),
            ],
          );
        }),
      ),
    );
  }
}
