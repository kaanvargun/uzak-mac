// Uzak (mobil): başlıktaki hesap düğmesi, "Hesap değiştir" paneli (telefonda alt sayfa,
// tablette ortada), hesap ekleme ve hesap yönetimi sayfaları.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/desktop/widgets/uzak_hesap.dart';
import 'package:flutter_hbb/desktop/widgets/uzak_tema.dart';
import 'package:get/get.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import '../../utils/http_service.dart' as http;

import 'uzak_mobil_veri.dart';

bool uzakTablet(BuildContext context) =>
    MediaQuery.of(context).size.shortestSide >= 600;

/// Tam ekran giriş (zorunlu giriş ve hesap ekleme aynı sayfa).
class UzakMobilGiris extends StatelessWidget {
  final VoidCallback? onBasarili;
  final VoidCallback? onIptal;
  const UzakMobilGiris({Key? key, this.onBasarili, this.onIptal})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Scaffold(
      backgroundColor: onIptal != null ? r.surfaceRaised : r.bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: UzakGirisSayfasi(
          onBasarili: onBasarili,
          onIptal: onIptal,
          mobil: true,
        ),
      ),
    );
  }
}

Future<void> uzakMobilHesapEkle(BuildContext context) async {
  await UzakHesaplar.etkiniKaydet();
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (ctx) => UzakMobilGiris(
      onBasarili: () => Navigator.of(ctx).pop(),
      onIptal: () => Navigator.of(ctx).pop(),
    ),
  ));
  UzakMobilVeri.ben.yenile();
}

Future<void> uzakMobilCikisOnay(BuildContext context) async {
  final r = UzakRenk.of(context);
  final ad = gFFI.userModel.userName.value;
  final tamam = await showDialog<bool>(
    context: context,
    builder: (ctx) => UzakDiyalog(
      baslik: 'Bu hesaptan çıkılsın mı?',
      icerik: Text(
          '$ad bu cihazdan kalkar. Başka kayıtlı hesap varsa ona geçilir; yoksa giriş ekranı açılır.',
          style: UzakYazi.body(r, renk: r.textMuted)),
      eylemler: [
        UzakDugme('Vazgeç',
            tur: UzakDugmeTur.metin,
            onPressed: () => Navigator.of(ctx).pop(false)),
        UzakDugme('Çıkış yap',
            tur: UzakDugmeTur.tehlike,
            onPressed: () => Navigator.of(ctx).pop(true)),
      ],
    ),
  );
  if (tamam != true) return;
  await UzakHesaplar.cikis();
}

/// App Store 5.1.1(v): hesabı uygulama içinden kalıcı silme (şifre onaylı).
Future<void> uzakMobilHesapSilOnay(BuildContext context) async {
  final r = UzakRenk.of(context);
  final ad = gFFI.userModel.userName.value;
  final sifre = TextEditingController();
  String hata = '';
  bool mesgul = false;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => UzakDiyalog(
        baslik: 'Hesap kalıcı olarak silinsin mi?',
        icerik: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                '$ad hesabı ve hesaba bağlı cihaz listesi silinir, bu geri alınamaz. Onaylamak için şifreni yaz.',
                style: UzakYazi.body(r, renk: r.textMuted)),
            const SizedBox(height: UzakBosluk.s12),
            TextField(
              controller: sifre,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Şifre'),
            ),
            if (hata.isNotEmpty) ...[
              const SizedBox(height: UzakBosluk.s8),
              Text(hata, style: UzakYazi.small(r).copyWith(color: r.danger)),
            ],
          ],
        ),
        eylemler: [
          UzakDugme('Vazgeç',
              tur: UzakDugmeTur.metin,
              onPressed: () => Navigator.of(ctx).pop()),
          UzakDugme(mesgul ? 'Siliniyor…' : 'Hesabı sil',
              tur: UzakDugmeTur.tehlike, onPressed: () async {
            if (mesgul) return;
            if (sifre.text.isEmpty) {
              setD(() => hata = 'Şifre gerekli');
              return;
            }
            setD(() {
              mesgul = true;
              hata = '';
            });
            try {
              final url = await bind.mainGetApiServer();
              final h = getHttpHeaders();
              h['Content-Type'] = 'application/json';
              final res = await http
                  .post(Uri.parse('$url/api/uzak/hesap-sil'),
                      headers: h, body: jsonEncode({'password': sifre.text}))
                  .timeout(const Duration(seconds: 15));
              if (res.statusCode != 200) {
                String m = 'Silinemedi (HTTP ${res.statusCode})';
                try {
                  m = (jsonDecode(res.body)['error'] ?? m).toString();
                } catch (_) {}
                setD(() {
                  mesgul = false;
                  hata = m;
                });
                return;
              }
              if (ctx.mounted) Navigator.of(ctx).pop();
              await UzakHesaplar.cikis();
              showToast('Hesap silindi');
            } catch (e) {
              setD(() {
                mesgul = false;
                hata = 'Bağlantı hatası, tekrar dene';
              });
            }
          }),
        ],
      ),
    ),
  );
}

/// Başlıktaki avatar ▾ düğmesi: hesap değiştir panelini açar.
class UzakMobilHesapDugmesi extends StatelessWidget {
  const UzakMobilHesapDugmesi({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: UzakBosluk.s8),
      child: Center(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(UzakKose.tam),
            onTap: () => uzakHesapPaneliAc(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Obx(() {
                final ad = gFFI.userModel.userName.value;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    UzakAvatar(ad, boyut: 30),
                    Icon(Icons.expand_more_rounded,
                        size: 20, color: r.textMuted),
                  ],
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> uzakHesapPaneliAc(BuildContext context) async {
  final r = UzakRenk.of(context);
  UzakMobilVeri.ben.yenile();
  if (uzakTablet(context)) {
    await showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: r.surfaceRaised,
        insetPadding: const EdgeInsets.all(UzakBosluk.s24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(UzakKose.lg),
          side: BorderSide(color: r.border),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: const _HesapPaneli(),
        ),
      ),
    );
  } else {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: r.surfaceRaised,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => const _HesapPaneli(tutamak: true),
    );
  }
}

class _HesapPaneli extends StatefulWidget {
  final bool tutamak;
  const _HesapPaneli({Key? key, this.tutamak = false}) : super(key: key);

  @override
  State<_HesapPaneli> createState() => _HesapPaneliState();
}

class _HesapPaneliState extends State<_HesapPaneli> {
  final _veri = UzakMobilVeri.ben;

  @override
  void initState() {
    super.initState();
    _veri.addListener(_degisti);
  }

  @override
  void dispose() {
    _veri.removeListener(_degisti);
    super.dispose();
  }

  void _degisti() {
    if (mounted) setState(() {});
  }

  Widget _satir(UzakRenk r,
      {required Widget onek,
      required String baslik,
      required String alt,
      Widget? son,
      Color? renk,
      bool vurgulu = false,
      VoidCallback? onTap}) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(UzakKose.md),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(
              horizontal: UzakBosluk.s12, vertical: UzakBosluk.s8),
          decoration: vurgulu
              ? BoxDecoration(
                  color: r.accentSoft,
                  borderRadius: BorderRadius.circular(UzakKose.md),
                )
              : null,
          child: Row(
            children: [
              SizedBox(width: 36, child: Center(child: onek)),
              const SizedBox(width: UzakBosluk.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(baslik,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: UzakYazi.body(r, renk: renk ?? r.text)
                            .copyWith(fontWeight: FontWeight.w600)),
                    Text(alt,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: UzakYazi.small(r,
                            renk: renk?.withOpacity(0.7) ?? r.textMuted)),
                  ],
                ),
              ),
              if (son != null) son,
            ],
          ),
        ),
      ),
    );
  }

  String _sayilar(int cihaz, int on) => '$cihaz cihaz · $on çevrimiçi';

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    final etkin = gFFI.userModel.userName.value;
    final hesaplar = UzakHesaplar.liste();
    final digerleri =
        hesaplar.where((h) => h.ad.toLowerCase() != etkin.toLowerCase());
    final nav = Navigator.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
            UzakBosluk.s12, UzakBosluk.s8, UzakBosluk.s12, UzakBosluk.s16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.tutamak)
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: UzakBosluk.s12),
                  decoration: BoxDecoration(
                    color: r.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              )
            else
              const SizedBox(height: UzakBosluk.s8),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, UzakBosluk.s8),
              child: Text('Hesap değiştir', style: UzakYazi.h2(r)),
            ),
            if (etkin.isNotEmpty)
              _satir(r,
                  onek: UzakAvatar(etkin, boyut: 34),
                  baslik: etkin,
                  alt: _veri.yuklendi
                      ? 'Bu cihaz bu hesapta · ${_sayilar(_veri.liste.length, _veri.cevrimiciSayi)}'
                      : 'Bu cihaz bu hesapta',
                  vurgulu: true,
                  son: Icon(Icons.check_rounded, size: 20, color: r.accent)),
            for (final h in digerleri)
              () {
                final d = _veri.diger[h.ad.toLowerCase()];
                String alt = 'dokun, geç';
                if (d != null) {
                  switch (d.durum) {
                    case UzakDigerDurum.tamam:
                      alt =
                          '${_sayilar(d.cihazlar.length, d.cevrimici)} · dokun, geç';
                      break;
                    case UzakDigerDurum.suresiDolmus:
                      alt = 'Oturum süresi dolmuş · dokun, yeniden giriş yap';
                      break;
                    case UzakDigerDurum.hata:
                      alt = 'Ulaşılamadı · dokun, geç';
                      break;
                  }
                }
                return _satir(r,
                    onek: UzakAvatar(h.ad, boyut: 34),
                    baslik: h.ad,
                    alt: alt, onTap: () async {
                  nav.pop();
                  if (d?.durum == UzakDigerDurum.suresiDolmus) {
                    await uzakMobilHesapEkle(nav.context);
                  } else {
                    await UzakHesaplar.gecVeBildir(h);
                  }
                });
              }(),
            _satir(r,
                onek: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                      color: r.surfaceSunk, shape: BoxShape.circle),
                  child: Icon(Icons.add_rounded, size: 20, color: r.textMuted),
                ),
                baslik: 'Hesap ekle',
                alt: 'Giriş yap, şeride eklensin', onTap: () {
              final c = nav.context;
              nav.pop();
              uzakMobilHesapEkle(c);
            }),
            _satir(r,
                onek: Icon(Icons.manage_accounts_outlined,
                    size: 24, color: r.textMuted),
                baslik: 'Hesap yönetimi',
                alt: 'Kayıtlı hesaplar, kaldır, çıkış', onTap: () {
              final c = nav.context;
              nav.pop();
              Navigator.of(c).push(MaterialPageRoute(
                  builder: (_) => const UzakHesapYonetimiSayfasi()));
            }),
            if (etkin.isNotEmpty)
              _satir(r,
                  onek: Icon(Icons.logout_rounded, size: 22, color: r.danger),
                  baslik: 'Bu hesaptan çık',
                  alt: '$etkin bu cihazdan kalkar',
                  renk: r.danger, onTap: () async {
                final c = nav.context;
                nav.pop();
                await uzakMobilCikisOnay(c);
              }),
          ],
        ),
      ),
    );
  }
}

/// Oturum kapanınca (çıkış ya da süresi dolan jeton) üstteki sayfayı kapatır.
class UzakGirisBekci extends StatefulWidget {
  final Widget child;
  const UzakGirisBekci({Key? key, required this.child}) : super(key: key);

  @override
  State<UzakGirisBekci> createState() => _UzakGirisBekciState();
}

class _UzakGirisBekciState extends State<UzakGirisBekci> {
  Worker? _w;

  @override
  void initState() {
    super.initState();
    _w = ever(gFFI.userModel.userName, (String ad) {
      if (ad.isEmpty && mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  void dispose() {
    _w?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class UzakHesapYonetimiSayfasi extends StatefulWidget {
  const UzakHesapYonetimiSayfasi({Key? key}) : super(key: key);

  @override
  State<UzakHesapYonetimiSayfasi> createState() =>
      _UzakHesapYonetimiSayfasiState();
}

class _UzakHesapYonetimiSayfasiState extends State<UzakHesapYonetimiSayfasi> {
  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return UzakGirisBekci(
      child: Scaffold(
        backgroundColor: r.bg,
        appBar: AppBar(title: const Text('Hesap yönetimi')),
        body: Obx(() {
          final etkin = gFFI.userModel.userName.value;
          final hesaplar = UzakHesaplar.liste();
          if (etkin.isNotEmpty &&
              !hesaplar
                  .any((h) => h.ad.toLowerCase() == etkin.toLowerCase())) {
            hesaplar.insert(0, UzakHesap(etkin, '', ''));
          }
          return ListView(
            padding: const EdgeInsets.all(UzakBosluk.s16),
            children: [
              Text(
                  'Bu cihazda kayıtlı hesaplar. Geçtiğin hesabın cihazları ana ekranda listelenir; bu cihaz da o hesaba taşınır.',
                  style: UzakYazi.small(r)),
              const SizedBox(height: UzakBosluk.s16),
              for (final h in hesaplar)
                () {
                  final aktif = h.ad.toLowerCase() == etkin.toLowerCase();
                  return Container(
                    margin: const EdgeInsets.only(bottom: UzakBosluk.s8),
                    padding: const EdgeInsets.all(UzakBosluk.s12),
                    decoration: BoxDecoration(
                      color: r.surface,
                      borderRadius: BorderRadius.circular(UzakKose.lg),
                      border: Border.all(
                          color: aktif ? r.accent.withOpacity(0.4) : r.border),
                    ),
                    child: Row(children: [
                      UzakAvatar(h.ad, boyut: 36),
                      const SizedBox(width: UzakBosluk.s12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(h.ad,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: UzakYazi.body(r)
                                    .copyWith(fontWeight: FontWeight.w700)),
                            Text(aktif ? 'Etkin · bu cihaz bu hesapta' : 'Kayıtlı',
                                style: UzakYazi.small(r)),
                          ],
                        ),
                      ),
                      if (aktif)
                        UzakDugme('Çıkış',
                            kucuk: true,
                            tur: UzakDugmeTur.tehlike,
                            onPressed: () => uzakMobilCikisOnay(context))
                      else ...[
                        UzakDugme('Geç',
                            kucuk: true,
                            onPressed: () => UzakHesaplar.gecVeBildir(h)),
                        const SizedBox(width: UzakBosluk.s8),
                        UzakDugme('Kaldır',
                            kucuk: true,
                            tur: UzakDugmeTur.tehlike, onPressed: () async {
                          await UzakHesaplar.kaldir(h.ad);
                          UzakMobilVeri.ben.yenile();
                          if (mounted) setState(() {});
                        }),
                      ],
                    ]),
                  );
                }(),
              const SizedBox(height: UzakBosluk.s8),
              Align(
                alignment: Alignment.centerLeft,
                child: UzakDugme('Hesap ekle',
                    ikon: Icons.person_add_alt_1_outlined, onPressed: () async {
                  await uzakMobilHesapEkle(context);
                  if (mounted) setState(() {});
                }),
              ),
              if (etkin.isNotEmpty) ...[
                const SizedBox(height: UzakBosluk.s24),
                Text('Hesabı silmek, hesabı ve bağlı cihaz listesini sunucudan kalıcı olarak kaldırır.',
                    style: UzakYazi.small(r)),
                const SizedBox(height: UzakBosluk.s8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: UzakDugme('Hesabı sil',
                      ikon: Icons.delete_forever_outlined,
                      tur: UzakDugmeTur.tehlike,
                      onPressed: () => uzakMobilHesapSilOnay(context)),
                ),
              ],
            ],
          );
        }),
      ),
    );
  }
}
