// Uzak: güncelleme durumu (servis arka planda denetler ve indirir), ana sayfadaki bant ve
// ayrıntılı güncelleme penceresi. Durum servisten IPC ile okunur: mainGetCommon('uzak-guncelleme:*').
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

import '../../uzak_surum.dart';

class UzakGuncelleme {
  static final durum = <String, dynamic>{}.obs;
  static Timer? _zamanlayici;
  static bool _pencereAcik = false;
  static bool _bantKapatildi = false;

  static String get asama => (durum['durum'] ?? 'bos').toString();
  static int get yayinda => (durum['yayinda'] as num?)?.toInt() ?? 0;

  static void baslat() {
    if (_zamanlayici != null) return;
    yenile();
    _zamanlayici =
        Timer.periodic(const Duration(seconds: 4), (_) => yenile());
  }

  static Future<void> yenile() async {
    try {
      final j = await bind.mainGetCommon(key: 'uzak-guncelleme:durum');
      if (j.isEmpty) return;
      final m = jsonDecode(j);
      if (m is! Map) return;
      durum.value = Map<String, dynamic>.from(m);
      if (m['goster'] == true && !_pencereAcik) {
        final ctx = globalKey.currentContext;
        if (ctx != null) pencere(ctx);
      }
    } catch (e) {
      debugPrint('Uzak güncelleme durumu: $e');
    }
  }

  static Future<void> denetle() async {
    durum['durum'] = 'denetleniyor';
    durum.refresh();
    await bind.mainGetCommon(key: 'uzak-guncelleme:denetle');
    // Servis denetimi ayrı iş parçacığında yapar; sonucu yoklama getirir.
    for (var i = 0; i < 6; i++) {
      await Future.delayed(const Duration(milliseconds: 700));
      await yenile();
      if (asama != 'denetleniyor') break;
    }
  }

  static Future<void> kur() async {
    durum['durum'] = 'kuruluyor';
    durum.refresh();
    final r = await bind.mainGetCommon(key: 'uzak-guncelleme:kur');
    if (r != 'Y') {
      showToast('Güncelleme henüz hazır değil, biraz sonra tekrar dene.');
      await yenile();
    }
  }

  static String _boyut(num b) {
    if (b <= 0) return '';
    return '${(b / (1024 * 1024)).toStringAsFixed(0)} MB';
  }

  static String _ne_zaman(num sn) {
    if (sn <= 0) return 'henüz denetlenmedi';
    final fark =
        DateTime.now().millisecondsSinceEpoch ~/ 1000 - sn.toInt();
    if (fark < 60) return 'az önce';
    if (fark < 3600) return '${fark ~/ 60} dakika önce';
    if (fark < 86400) return '${fark ~/ 3600} saat önce';
    return '${fark ~/ 86400} gün önce';
  }

  static Future<void> pencere(BuildContext context) async {
    if (_pencereAcik) return;
    _pencereAcik = true;
    yenile();
    await showDialog(
        context: context,
        builder: (ctx) => const Dialog(
              insetPadding: EdgeInsets.all(24),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(18))),
              child: _GuncellemePenceresi(),
            ));
    _pencereAcik = false;
  }

  /// Duruma göre başlık, açıklama, simge ve renk.
  static (String, String, IconData, Color) gorunum(BuildContext context) {
    final birincil = Theme.of(context).colorScheme.primary;
    const yesil = Color(0xFF22A559);
    const turuncu = Color(0xFFE08A00);
    const kirmizi = Color(0xFFD64545);
    final y = yayinda;
    switch (asama) {
      case 'denetleniyor':
        return ('Denetleniyor…', 'Yeni sürüm aranıyor.', Icons.sync, birincil);
      case 'indiriliyor':
        return (
          'Sürüm $y indiriliyor',
          'Arka planda iniyor (${_boyut(durum['boyut'] ?? 0)}). Uzak\'ı kullanmaya devam edebilirsin.',
          Icons.downloading,
          birincil
        );
      case 'hazir':
        return (
          'Sürüm $y hazır',
          'İndirildi ve doğrulandı. Yeniden başlatınca birkaç saniyede kurulur, Uzak kendiliğinden geri açılır.',
          Icons.system_update_alt,
          turuncu
        );
      case 'kuruluyor':
        return (
          'Kuruluyor…',
          'Uzak kapanıp yeni sürümle yeniden açılacak. Bu pencereyi kapatma.',
          Icons.install_desktop,
          turuncu
        );
      case 'hata':
        final h = (durum['hata'] ?? '').toString();
        return (
          'Güncelleme denetlenemedi',
          h.isEmpty ? 'İnternet bağlantını kontrol et.' : h,
          Icons.error_outline,
          kirmizi
        );
      case 'guncel':
        return (
          'Uzak güncel',
          'En son sürümü kullanıyorsun.',
          Icons.verified_outlined,
          yesil
        );
      default:
        return (
          'Güncellemeler',
          'Uzak her 10 dakikada bir kendiliğinden denetler.',
          Icons.update,
          birincil
        );
    }
  }
}

class _GuncellemePenceresi extends StatelessWidget {
  const _GuncellemePenceresi();

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final ipucu = tema.hintColor;
    return SizedBox(
      width: 460,
      child: Obx(() {
        UzakGuncelleme.durum.length; // Obx bağımlılığı
        final (baslik, aciklama, ikon, renk) =
            UzakGuncelleme.gorunum(context);
        final asama = UzakGuncelleme.asama;
        final calisiyor = asama == 'denetleniyor' ||
            asama == 'indiriliyor' ||
            asama == 'kuruluyor';
        final notlar = (UzakGuncelleme.durum['notlar'] ?? '')
            .toString()
            .split('\n')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        final yayinda = UzakGuncelleme.yayinda;
        return Padding(
          padding: const EdgeInsets.fromLTRB(26, 24, 26, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Image.asset('assets/icon.png', width: 40, height: 40,
                    errorBuilder: (_, __, ___) =>
                        Icon(Icons.desktop_windows, size: 36, color: renk)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Uzak güncellemeleri',
                          style: TextStyle(
                              fontSize: 19, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text('Kurulu sürüm $uzakSurum',
                          style: TextStyle(fontSize: 13, color: ipucu)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Kapat',
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ]),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: renk.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: renk.withOpacity(0.25)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                            color: renk.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(10)),
                        child: Icon(ikon, color: renk, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(baslik,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w600)),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    Text(aciklama,
                        style: TextStyle(fontSize: 13, color: ipucu, height: 1.4)),
                    if (calisiyor) ...[
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                            minHeight: 5,
                            color: renk,
                            backgroundColor: renk.withOpacity(0.15)),
                      ),
                    ],
                  ],
                ),
              ),
              if (notlar.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                    yayinda > uzakSurum
                        ? 'Sürüm $yayinda ile gelenler'
                        : 'Bu sürümde',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: notlar
                          .map((n) => Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Container(
                                          width: 5,
                                          height: 5,
                                          decoration: BoxDecoration(
                                              color: tema.colorScheme.primary,
                                              shape: BoxShape.circle)),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                        child: Text(
                                            n.replaceFirst(
                                                RegExp(r'^[-•*]\s*'), ''),
                                            style: const TextStyle(
                                                fontSize: 13, height: 1.4))),
                                  ],
                                ),
                              ))
                          .toList(),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(children: [
                Icon(Icons.schedule, size: 14, color: ipucu),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                      'Son denetim: ${UzakGuncelleme._ne_zaman(UzakGuncelleme.durum['son_denetim'] ?? 0)} · otomatik, 10 dakikada bir',
                      style: TextStyle(fontSize: 12, color: ipucu)),
                ),
              ]),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed:
                        calisiyor ? null : () => UzakGuncelleme.denetle(),
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Şimdi denetle'),
                  ),
                  if (asama == 'hazir' || asama == 'kuruluyor') ...[
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: renk,
                          foregroundColor: Colors.white,
                          elevation: 0),
                      onPressed: asama == 'hazir'
                          ? () => UzakGuncelleme.kur()
                          : null,
                      icon: const Icon(Icons.restart_alt, size: 18),
                      label: const Text('Yeniden başlat ve güncelle'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      }),
    );
  }
}

/// Ana sayfanın üstünde: yeni sürüm hazırsa ya da kuruluyorsa görünen bant.
class UzakGuncellemeBandi extends StatelessWidget {
  const UzakGuncellemeBandi({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    UzakGuncelleme.baslat();
    return Obx(() {
      UzakGuncelleme.durum.length;
      final asama = UzakGuncelleme.asama;
      if (UzakGuncelleme._bantKapatildi && asama != 'kuruluyor') {
        return const SizedBox.shrink();
      }
      if (asama != 'hazir' && asama != 'kuruluyor' && asama != 'indiriliyor') {
        return const SizedBox.shrink();
      }
      final (baslik, _, ikon, renk) = UzakGuncelleme.gorunum(context);
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Material(
          color: renk.withOpacity(0.10),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => UzakGuncelleme.pencere(context),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: renk.withOpacity(0.3)),
              ),
              child: Row(children: [
                Icon(ikon, color: renk, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                      asama == 'hazir'
                          ? '$baslik · yeniden başlatınca kurulur'
                          : baslik,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                TextButton(
                  onPressed: () => UzakGuncelleme.pencere(context),
                  child: const Text('Ayrıntılar'),
                ),
                if (asama == 'hazir') ...[
                  const SizedBox(width: 4),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                        backgroundColor: renk,
                        foregroundColor: Colors.white,
                        elevation: 0),
                    onPressed: () => UzakGuncelleme.kur(),
                    icon: const Icon(Icons.restart_alt, size: 18),
                    label: const Text('Yeniden başlat'),
                  ),
                  IconButton(
                    tooltip: 'Sonra',
                    icon: Icon(Icons.close,
                        size: 18, color: Theme.of(context).hintColor),
                    onPressed: () {
                      UzakGuncelleme._bantKapatildi = true;
                      UzakGuncelleme.durum.refresh();
                    },
                  ),
                ],
              ]),
            ),
          ),
        ),
      );
    });
  }
}
