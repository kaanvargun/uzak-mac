// Uzak: sade ayarlar. Görünüm, bu cihazın ID'si, hesap ve güvenilen hesaplar.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

import 'uzak_hesap.dart';
import 'uzak_tema.dart';

const _kGuvenilen = 'uzak-guvenilen';

class UzakAyarlar extends StatefulWidget {
  const UzakAyarlar({Key? key}) : super(key: key);

  @override
  State<UzakAyarlar> createState() => _UzakAyarlarState();
}

class _UzakAyarlarState extends State<UzakAyarlar> {
  List<String> _guvenilen = [];
  String _id = '';

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  Future<void> _yukle() async {
    final g = await bind.mainGetOption(key: _kGuvenilen);
    final id = await bind.mainGetMyId();
    if (!mounted) return;
    setState(() {
      _guvenilen = g
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      _id = id;
    });
  }

  Future<void> _guvenKaldir(String ad) async {
    final l = _guvenilen.where((s) => s != ad).toList();
    await bind.mainSetOption(key: _kGuvenilen, value: l.join(','));
    await _yukle();
  }

  Widget _kart(UzakRenk r, String baslik, List<Widget> icerik,
      {String? aciklama}) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: UzakBosluk.s16),
      padding: const EdgeInsets.all(UzakBosluk.s20),
      decoration: BoxDecoration(
        color: r.surface,
        borderRadius: BorderRadius.circular(UzakKose.lg),
        border: Border.all(color: r.border),
        boxShadow: UzakGolge.kart(r),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(baslik, style: UzakYazi.h2(r)),
          if (aciklama != null)
            Padding(
              padding: const EdgeInsets.only(top: UzakBosluk.s4),
              child: Text(aciklama, style: UzakYazi.small(r)),
            ),
          const SizedBox(height: UzakBosluk.s16),
          ...icerik,
        ],
      ),
    );
  }

  Widget _tema(UzakRenk r) {
    final secili = MyTheme.getThemeModePreference().toShortString();
    Widget secenek(String deger, String etiket, IconData ikon) {
      final aktif = secili == deger;
      return Padding(
        padding: const EdgeInsets.only(right: UzakBosluk.s8),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(UzakKose.sm),
            onTap: () async {
              await MyTheme.changeDarkMode(MyTheme.themeModeFromString(deger));
              if (mounted) setState(() {});
            },
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: UzakBosluk.s12),
              decoration: BoxDecoration(
                color: aktif ? r.accentSoft : r.surface,
                borderRadius: BorderRadius.circular(UzakKose.sm),
                border: Border.all(
                    color: aktif ? r.accent.withOpacity(0.4) : r.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(ikon, size: 16, color: aktif ? r.text : r.textMuted),
                  const SizedBox(width: 6),
                  Text(etiket,
                      style: UzakYazi.small(r, renk: r.text).copyWith(
                          fontWeight:
                              aktif ? FontWeight.w700 : FontWeight.w500)),
                  if (aktif) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.check_rounded, size: 16, color: r.accent),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return _kart(r, 'Görünüm', [
      Row(children: [
        secenek('light', 'Açık', Icons.light_mode_outlined),
        secenek('dark', 'Koyu', Icons.dark_mode_outlined),
        secenek('system', 'Sistem', Icons.brightness_auto_outlined),
      ]),
    ]);
  }

  Widget _cihaz(UzakRenk r) {
    return _kart(
        r,
        'Bu cihaz',
        [
          Row(children: [
            SelectableText(formatID(_id),
                style: UzakYazi.id(r, boyut: 20, renk: r.text)),
            const SizedBox(width: UzakBosluk.s8),
            UzakIkonDugme(Icons.copy_rounded, 'Kopyala', onPressed: () {
              Clipboard.setData(ClipboardData(text: _id));
              showToast('Kopyalandı');
            }),
          ]),
        ],
        aciklama:
            'Başka bir hesaptan bağlanmak isteyene bu ID\'yi ver. İlk bağlantıda onay sorulur.');
  }

  Widget _hesapSatiri(UzakRenk r, UzakHesap h, bool etkin) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: UzakBosluk.s4),
      child: Row(children: [
        UzakAvatar(h.ad, boyut: 32),
        const SizedBox(width: UzakBosluk.s12),
        Expanded(
          child: Text(h.ad,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: UzakYazi.body(r).copyWith(
                  fontWeight: etkin ? FontWeight.w700 : FontWeight.w500)),
        ),
        if (etkin)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.check_rounded, size: 16, color: r.accent),
            const SizedBox(width: 4),
            Text('Etkin', style: UzakYazi.small(r)),
          ])
        else ...[
          UzakDugme('Geç',
              kucuk: true, onPressed: () => UzakHesaplar.gecVeBildir(h)),
          const SizedBox(width: UzakBosluk.s8),
          UzakDugme('Kaldır',
              kucuk: true,
              tur: UzakDugmeTur.tehlike,
              onPressed: () async {
                await UzakHesaplar.kaldir(h.ad);
                if (mounted) setState(() {});
              }),
        ],
      ]),
    );
  }

  Widget _hesap(UzakRenk r) {
    return _kart(r, 'Hesap', [
      Obx(() {
        final etkin = gFFI.userModel.userName.value;
        final hesaplar = UzakHesaplar.liste();
        if (etkin.isNotEmpty &&
            !hesaplar.any((h) => h.ad.toLowerCase() == etkin.toLowerCase())) {
          hesaplar.insert(0, UzakHesap(etkin, '', ''));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final h in hesaplar)
              _hesapSatiri(r, h, h.ad.toLowerCase() == etkin.toLowerCase()),
          ],
        );
      }),
      const SizedBox(height: UzakBosluk.s16),
      Wrap(spacing: UzakBosluk.s8, runSpacing: UzakBosluk.s8, children: [
        UzakDugme('Hesap ekle',
            ikon: Icons.person_add_alt_1_outlined,
            onPressed: () => UzakHesaplar.hesapEkle(context)),
        UzakDugme('Çıkış yap',
            ikon: Icons.logout_rounded,
            tur: UzakDugmeTur.tehlike,
            onPressed: () => UzakHesaplar.cikis()),
      ]),
    ]);
  }

  Widget _guvenilenler(UzakRenk r) {
    return _kart(
        r,
        'Güvenilen hesaplar',
        [
          if (_guvenilen.isEmpty) Text('Henüz yok.', style: UzakYazi.small(r)),
          ..._guvenilen.map((ad) => Row(
                children: [
                  Icon(Icons.verified_user_outlined,
                      size: 18, color: r.textMuted),
                  const SizedBox(width: UzakBosluk.s12),
                  Expanded(child: Text(ad, style: UzakYazi.body(r))),
                  UzakDugme('Kaldır',
                      kucuk: true,
                      tur: UzakDugmeTur.tehlike,
                      onPressed: () => _guvenKaldir(ad)),
                ],
              )),
        ],
        aciklama:
            'Bir kez "Kabul" ettiğin hesaplar bu cihaza onaysız ve tam erişimle bağlanır. Kaldırırsan bir dahaki bağlantıda yine sorulur.');
  }

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Material(
      color: r.bg,
      child: DefaultTextStyle(
        style: UzakYazi.body(r),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(UzakBosluk.s24),
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _tema(r),
                  _cihaz(r),
                  _hesap(r),
                  _guvenilenler(r),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
