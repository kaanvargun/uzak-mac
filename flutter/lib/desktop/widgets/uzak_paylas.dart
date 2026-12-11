// Uzak: "Ekranımı paylaş". Rastgele kod üretip `uzak-izle` ayarına yazar; link tarayıcıda
// (telefon/tablet/PC) hesapsız açılır, izleyici yalnız görür ve duyar (server/uzak_izle.rs).
// Durdur ayarı siler, host açık izle oturumlarını 1 sn içinde kapatır.
// Ana sayfada "Ekranımı paylaş" kartı (UzakPaylasKarti). UzakPaylasDugmesi/UzakPaylasBandi şimdilik kullanılmıyor.
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'uzak_tema.dart';

const _kIzle = 'uzak-izle';
// Boşsa tüm ekran, doluysa paylaşılan pencerenin HWND'si (server/uzak_pencere.rs).
const _kPencere = 'uzak-izle-pencere';
const _kPencereAd = 'uzak-izle-pencere-ad';
const _kWeb = 'https://uzak.vargun.net/web/';

class UzakPaylasDurum {
  final String kod;
  final String id;
  final String pencere;
  final String pencereAd;
  const UzakPaylasDurum(this.kod, this.id, this.pencere, this.pencereAd);

  bool get acik => kod.isNotEmpty && id.isNotEmpty;
  String get kaynak => pencere.isEmpty
      ? 'Tüm ekran'
      : (pencereAd.isEmpty ? 'Uygulama penceresi' : pencereAd);
  String get link => '$_kWeb#izle=$id.$kod';
}

class UzakPaylas {
  UzakPaylas._();

  static final durum =
      ValueNotifier<UzakPaylasDurum>(const UzakPaylasDurum('', '', '', ''));

  static Future<void> yukle() async {
    final kod = await bind.mainGetOption(key: _kIzle);
    final id = await bind.mainGetMyId();
    final pencere = await bind.mainGetOption(key: _kPencere);
    final pencereAd = await bind.mainGetOption(key: _kPencereAd);
    durum.value = UzakPaylasDurum(kod, id, pencere, pencereAd);
  }

  static String _yeniKod() {
    const harfler = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    return List.generate(20, (_) => harfler[r.nextInt(harfler.length)]).join();
  }

  /// Kaynak seçtirir; seçilirse link oluşturur ve kopyalar.
  static Future<void> baslat(BuildContext context) async {
    final secildi = await kaynakSec(context);
    if (!secildi) return;
    await bind.mainSetOption(key: _kIzle, value: _yeniKod());
    await yukle();
    kopyala();
  }

  /// Android Paylaş sekmesi: pencere seçimi yok, tüm ekran için yeni kod yazar (kopyalamaz).
  static Future<void> baslatTumEkran() async {
    await bind.mainSetOption(key: _kPencereAd, value: '');
    await bind.mainSetOption(key: _kPencere, value: '');
    await bind.mainSetOption(key: _kIzle, value: _yeniKod());
    await yukle();
  }

  static Future<void> durdur() async {
    await bind.mainSetOption(key: _kIzle, value: '');
    await yukle();
    showToast('Paylaşım durduruldu, izleyenlerin bağlantısı kesildi');
  }

  static void kopyala() {
    Clipboard.setData(ClipboardData(text: durum.value.link));
    showToast('Link kopyalandı');
  }

  /// Kaynak seçici (Tüm ekran / pencere listesi). Seçim yapıldıysa true.
  static Future<bool> kaynakSec(BuildContext context) async {
    List<dynamic> liste = [];
    try {
      liste = jsonDecode(await bind.mainGetCommon(key: 'uzak-pencereler'));
    } catch (_) {}
    if (!context.mounted) return false;
    final secim = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => _KaynakSecici(liste),
    );
    if (secim == null) return false;
    await bind.mainSetOption(key: _kPencereAd, value: secim['ad']!);
    await bind.mainSetOption(key: _kPencere, value: secim['h']!);
    return true;
  }
}

class _KaynakSecici extends StatelessWidget {
  final List<dynamic> pencereler;
  const _KaynakSecici(this.pencereler);

  Widget _satir(BuildContext context, UzakRenk r, IconData ikon, String baslik,
      String? alt, VoidCallback onTap) {
    return UzakHover(
      builder: (context, hover) => Material(
        color: hover ? r.surfaceSunk : Colors.transparent,
        borderRadius: BorderRadius.circular(UzakKose.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(UzakKose.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(UzakBosluk.s8),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: r.surfaceSunk,
                    borderRadius: BorderRadius.circular(UzakKose.sm),
                  ),
                  child: Icon(ikon, size: 22, color: r.textMuted),
                ),
                const SizedBox(width: UzakBosluk.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(baslik,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: UzakYazi.body(r)
                              .copyWith(fontWeight: FontWeight.w600)),
                      if (alt != null && alt.isNotEmpty)
                        Text(alt,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: UzakYazi.small(r)),
                    ],
                  ),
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
    final r = UzakRenk.of(context);
    return UzakDiyalog(
      baslik: 'Ne paylaşılsın?',
      genislik: 440,
      eylemler: [
        UzakDugme('Vazgeç',
            tur: UzakDugmeTur.metin, onPressed: () => Navigator.pop(context)),
      ],
      icerik: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _satir(context, r, Icons.desktop_windows_rounded, 'Tüm ekran',
                'Ekranda ne varsa görünür',
                () => Navigator.pop(context, {'h': '', 'ad': ''})),
            if (pencereler.isNotEmpty) ...[
              const SizedBox(height: UzakBosluk.s16),
              Text('Yalnız bir uygulama', style: UzakYazi.caption(r)),
              const SizedBox(height: UzakBosluk.s4),
              Text(
                  'Üstüne başka pencere açsan da izleyen yalnız onu görür.',
                  style: UzakYazi.small(r)),
              const SizedBox(height: UzakBosluk.s8),
              ...pencereler.map((p) {
                final ad = '${p['ad']}';
                final uyg = '${p['uyg']}';
                return _satir(
                    context,
                    r,
                    Icons.web_asset_rounded,
                    ad,
                    uyg,
                    () => Navigator.pop(context, {
                          'h': '${p['h']}',
                          'ad': uyg.isEmpty ? ad : '$uyg — $ad'
                        }));
              }),
            ],
          ],
        ),
      ),
    );
  }
}

/// Başlıktaki ikincil "Ekranımı paylaş" düğmesi. Paylaşım açıkken canlı bant görünür, düğme gizlenir.
class UzakPaylasDugmesi extends StatefulWidget {
  final bool kompakt;
  const UzakPaylasDugmesi({Key? key, this.kompakt = false}) : super(key: key);

  @override
  State<UzakPaylasDugmesi> createState() => _UzakPaylasDugmesiState();
}

class _UzakPaylasDugmesiState extends State<UzakPaylasDugmesi> {
  @override
  void initState() {
    super.initState();
    UzakPaylas.yukle();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UzakPaylasDurum>(
      valueListenable: UzakPaylas.durum,
      builder: (context, d, _) {
        if (d.acik) return const SizedBox.shrink();
        final etkin = d.id.isNotEmpty;
        void tikla() => UzakPaylas.baslat(context);
        if (widget.kompakt) {
          return UzakIkonDugme(Icons.cast_rounded, 'Ekranımı paylaş',
              onPressed: etkin ? tikla : null);
        }
        return UzakDugme('Ekranımı paylaş',
            ikon: Icons.cast_rounded, onPressed: etkin ? tikla : null);
      },
    );
  }
}

/// Paylaşım açıkken başlığın hemen altında sabit canlı bant.
class UzakPaylasBandi extends StatefulWidget {
  const UzakPaylasBandi({Key? key}) : super(key: key);

  @override
  State<UzakPaylasBandi> createState() => _UzakPaylasBandiState();
}

class _UzakPaylasBandiState extends State<UzakPaylasBandi> {
  @override
  void initState() {
    super.initState();
    UzakPaylas.yukle();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UzakPaylasDurum>(
      valueListenable: UzakPaylas.durum,
      builder: (context, d, _) {
        if (!d.acik) return const SizedBox.shrink();
        final r = UzakRenk.of(context);
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
              horizontal: UzakBosluk.s32, vertical: UzakBosluk.s8),
          decoration: BoxDecoration(
            color: r.accentSoft,
            border: Border(bottom: BorderSide(color: r.border)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(maxWidth: UzakBosluk.icerikGenislik),
              child: Row(
                children: [
                  UzakNokta(r.accent, boyut: 10),
                  const SizedBox(width: UzakBosluk.s12),
                  Flexible(
                    child: Text('Ekranın paylaşılıyor · ${d.kaynak}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: UzakYazi.body(r)
                            .copyWith(fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: UzakBosluk.s8),
                  UzakDugme('Değiştir',
                      kucuk: true,
                      tur: UzakDugmeTur.metin,
                      onPressed: () async {
                        if (await UzakPaylas.kaynakSec(context)) {
                          await UzakPaylas.yukle();
                        }
                      }),
                  const Spacer(),
                  UzakDugme('Linki kopyala',
                      kucuk: true,
                      ikon: Icons.copy_rounded,
                      onPressed: UzakPaylas.kopyala),
                  const SizedBox(width: UzakBosluk.s8),
                  UzakDugme('Durdur',
                      kucuk: true,
                      tur: UzakDugmeTur.tehlike,
                      ikon: Icons.stop_circle_outlined,
                      onPressed: UzakPaylas.durdur),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Ana sayfadaki "Ekranımı paylaş" kartı (eski yerinde, yeni görünümle). Kapalıyken açıklama +
/// "Paylaşmaya başla"; açıkken canlı durum, link ve Değiştir / Linki kopyala / Durdur.
class UzakPaylasKarti extends StatefulWidget {
  const UzakPaylasKarti({Key? key}) : super(key: key);

  @override
  State<UzakPaylasKarti> createState() => _UzakPaylasKartiState();
}

class _UzakPaylasKartiState extends State<UzakPaylasKarti> {
  @override
  void initState() {
    super.initState();
    UzakPaylas.yukle();
  }

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return ValueListenableBuilder<UzakPaylasDurum>(
      valueListenable: UzakPaylas.durum,
      builder: (context, d, _) {
        final acik = d.acik;
        final ikon = Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: r.accentSoft,
            borderRadius: BorderRadius.circular(UzakKose.md),
          ),
          child: Icon(Icons.cast_rounded, size: 20, color: r.accent),
        );
        final metin = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (acik)
              Row(children: [
                UzakNokta(r.accent, boyut: 10),
                const SizedBox(width: UzakBosluk.s8),
                Flexible(
                  child: Text('Ekranın paylaşılıyor · ${d.kaynak}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: UzakYazi.h2(r)),
                ),
              ])
            else
              Text('Ekranımı paylaş', style: UzakYazi.h2(r)),
            const SizedBox(height: UzakBosluk.s4),
            if (acik)
              SelectableText(d.link,
                  maxLines: 1, style: UzakYazi.id(r, renk: r.textMuted))
            else
              Text(
                  'Link oluştur; telefon, tablet ya da başka bir bilgisayardan hesapsız izlensin. İzleyen yalnız görür, kontrol edemez.',
                  style: UzakYazi.small(r, renk: r.textMuted)),
          ],
        );
        final dugmeler = Wrap(
          spacing: UzakBosluk.s8,
          runSpacing: UzakBosluk.s8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: acik
              ? [
                  UzakDugme('Değiştir',
                      kucuk: true,
                      tur: UzakDugmeTur.metin,
                      onPressed: () async {
                        if (await UzakPaylas.kaynakSec(context)) {
                          await UzakPaylas.yukle();
                        }
                      }),
                  UzakDugme('Linki kopyala',
                      kucuk: true,
                      ikon: Icons.copy_rounded,
                      onPressed: UzakPaylas.kopyala),
                  UzakDugme('Durdur',
                      kucuk: true,
                      tur: UzakDugmeTur.tehlike,
                      ikon: Icons.stop_circle_outlined,
                      onPressed: UzakPaylas.durdur),
                ]
              : [
                  UzakDugme('Paylaşmaya başla',
                      tur: UzakDugmeTur.birincil,
                      ikon: Icons.cast_rounded,
                      onPressed: d.id.isEmpty
                          ? null
                          : () => UzakPaylas.baslat(context)),
                ],
        );
        return Padding(
          padding: const EdgeInsets.only(top: UzakBosluk.s32),
          child: AnimatedContainer(
            duration: UzakSure.normal,
            curve: UzakSure.egri,
            padding: const EdgeInsets.all(UzakBosluk.s20),
            decoration: BoxDecoration(
              color: acik ? r.accentSoft : r.surface,
              borderRadius: BorderRadius.circular(UzakKose.lg),
              border: Border.all(color: acik ? r.accent : r.border),
            ),
            child: LayoutBuilder(builder: (context, k) {
              if (k.maxWidth < 640) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      ikon,
                      const SizedBox(width: UzakBosluk.s16),
                      Expanded(child: metin),
                    ]),
                    const SizedBox(height: UzakBosluk.s16),
                    dugmeler,
                  ],
                );
              }
              return Row(children: [
                ikon,
                const SizedBox(width: UzakBosluk.s16),
                Expanded(child: metin),
                const SizedBox(width: UzakBosluk.s16),
                dugmeler,
              ]);
            }),
          ),
        );
      },
    );
  }
}
