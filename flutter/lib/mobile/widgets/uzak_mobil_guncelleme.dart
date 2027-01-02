// Uzak (mobil): güncelleme bandı. Android: uzak-android.json; iOS: uzak-ios.json
// (yoksa band çıkmaz), Güncelle -> kurulum sayfası. iOS'ta yalnız Ad Hoc derlemede:
// App Store sürümü mağaza dışından güncelleme öneremez.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/uzak_tema.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/uzak_surum.dart';
import 'package:get/get.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../utils/http_service.dart' as http;

class UzakMobilGuncelleme {
  static const _androidJson = 'https://uzak.vargun.net/indir/uzak-android.json';
  static const _iosJson = 'https://uzak.vargun.net/indir/uzak-ios.json';
  static const _adhoc = bool.fromEnvironment('UZAK_ADHOC');
  static const _iosSayfa = _adhoc ? 'https://uzak.vargun.net/ios/' : '';
  static const _tabanAnahtar = 'uzak-apk-taban';

  /// Boş: güncelleme yok. Doluysa {url, surum?, notlar?}.
  static final bilgi = <String, dynamic>{}.obs;
  static final kapatildi = false.obs;
  static bool _denetlendi = false;

  static Future<void> denetle() async {
    if (_denetlendi || isWeb || !(isAndroid || (isIOS && _adhoc))) return;
    _denetlendi = true;
    try {
      final r = await http
          .get(Uri.parse(isAndroid ? _androidJson : _iosJson))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return;
      final j = jsonDecode(decode_http_response(r));
      if (j is! Map) return;
      final paket = await PackageInfo.fromPlatform();
      final derleme = int.tryParse(paket.buildNumber) ?? 0;
      bool yeni = false;
      final surum = num.tryParse('${j['surum'] ?? ''}')?.toInt();
      final kod = num.tryParse('${j['versionCode'] ?? ''}')?.toInt();
      if (surum != null) {
        yeni = surum > uzakSurum;
      } else if (kod != null) {
        yeni = kod > derleme;
      } else if (isAndroid) {
        // Dosyada sürüm yok: ilk açılışta yayındaki APK'nın özeti taban alınır,
        // özet değişirse yeni APK yayınlanmış demektir. Uygulama güncellenince
        // (derleme numarası değişince) taban yenilenir.
        final ozet = (j['sha256'] ?? '').toString();
        if (ozet.isEmpty) return;
        final taban = bind.mainGetLocalOption(key: _tabanAnahtar);
        final i = taban.indexOf(':');
        final tabanDerleme = i > 0 ? taban.substring(0, i) : '';
        final tabanOzet = i > 0 ? taban.substring(i + 1) : '';
        if (tabanDerleme != paket.buildNumber || tabanOzet.isEmpty) {
          await bind.mainSetLocalOption(
              key: _tabanAnahtar, value: '${paket.buildNumber}:$ozet');
        } else {
          yeni = tabanOzet != ozet;
        }
      }
      if (!yeni) return;
      bilgi.value = {
        'url': isAndroid ? (j['url'] ?? '').toString() : _iosSayfa,
        if (surum != null) 'surum': surum,
        if (j['notlar'] != null) 'notlar': j['notlar'].toString(),
      };
    } catch (e) {
      debugPrint('Uzak güncelleme denetlenemedi: $e');
    }
  }

  static Future<void> guncelle() async {
    final url = (bilgi['url'] ?? '').toString();
    if (url.isEmpty) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}

class UzakMobilGuncellemeBandi extends StatefulWidget {
  const UzakMobilGuncellemeBandi({Key? key}) : super(key: key);

  @override
  State<UzakMobilGuncellemeBandi> createState() =>
      _UzakMobilGuncellemeBandiState();
}

class _UzakMobilGuncellemeBandiState extends State<UzakMobilGuncellemeBandi> {
  @override
  void initState() {
    super.initState();
    UzakMobilGuncelleme.denetle();
  }

  void _yenilikler(BuildContext context) {
    final r = UzakRenk.of(context);
    final notlar = (UzakMobilGuncelleme.bilgi['notlar'] ?? '').toString();
    showDialog(
      context: context,
      builder: (ctx) => UzakDiyalog(
        baslik: 'Yenilikler',
        icerik: SingleChildScrollView(
          child: Text(
              notlar.isEmpty ? 'Yeni Uzak sürümü yayında.' : notlar,
              style: UzakYazi.body(r, renk: r.textMuted)),
        ),
        eylemler: [
          UzakDugme('Kapat',
              tur: UzakDugmeTur.metin,
              onPressed: () => Navigator.of(ctx).pop()),
          UzakDugme('Güncelle', tur: UzakDugmeTur.birincil, onPressed: () {
            Navigator.of(ctx).pop();
            UzakMobilGuncelleme.guncelle();
          }),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Obx(() {
      final b = UzakMobilGuncelleme.bilgi;
      if (b.isEmpty || UzakMobilGuncelleme.kapatildi.value) {
        return const SizedBox.shrink();
      }
      final surum = b['surum'];
      final metin =
          surum != null ? 'Uzak sürüm $surum hazır' : 'Uzak\'ın yeni sürümü hazır';
      return Container(
        margin: const EdgeInsets.only(bottom: UzakBosluk.s12),
        decoration: BoxDecoration(
          color: r.accentSoft,
          borderRadius: BorderRadius.circular(UzakKose.md),
          border: Border.all(color: r.accent.withOpacity(0.35)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(UzakKose.md),
            onTap: () => _yenilikler(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  UzakBosluk.s12, UzakBosluk.s8, UzakBosluk.s4, UzakBosluk.s8),
              child: Row(
                children: [
                  Icon(Icons.refresh_rounded, size: 20, color: r.accent),
                  const SizedBox(width: UzakBosluk.s8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        TextSpan(
                            text: metin,
                            style: UzakYazi.small(r, renk: r.text)
                                .copyWith(fontWeight: FontWeight.w600)),
                        TextSpan(
                            text: ' · yenilikleri gör',
                            style: UzakYazi.small(r)),
                      ]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: UzakBosluk.s8),
                  UzakDugme('Güncelle',
                      kucuk: true,
                      tur: UzakDugmeTur.birincil,
                      onPressed: UzakMobilGuncelleme.guncelle),
                  IconButton(
                    tooltip: 'Kapat',
                    visualDensity: VisualDensity.compact,
                    icon:
                        Icon(Icons.close_rounded, size: 18, color: r.textMuted),
                    onPressed: () => UzakMobilGuncelleme.kapatildi.value = true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}
