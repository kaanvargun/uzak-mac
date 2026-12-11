// Uzak (mobil): Ayarlar sekmesindeki "Uzak" bölümü (Güvenilen hesaplar, Görünüm,
// Bu cihazın ID'si). Ayrıntı sayfası masaüstündeki UzakAyarlar'ı kullanır.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/desktop/widgets/uzak_ayarlar.dart';
import 'package:flutter_hbb/desktop/widgets/uzak_tema.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';
import 'package:settings_ui/settings_ui.dart';

import 'uzak_mobil_hesap.dart';

class UzakAyarlarSayfasi extends StatelessWidget {
  const UzakAyarlarSayfasi({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return UzakGirisBekci(
      child: Scaffold(
        appBar: AppBar(title: const Text('Uzak ayarları')),
        body: const UzakAyarlar(),
      ),
    );
  }
}

String _gorunumAdi() {
  switch (MyTheme.getThemeModePreference()) {
    case ThemeMode.light:
      return 'Açık';
    case ThemeMode.dark:
      return 'Koyu';
    default:
      return 'Sistem';
  }
}

/// [yenile]: sayfadan dönünce ayarlar sekmesini yeniden çizmek için.
AbstractSettingsSection uzakAyarlarBolumu(
    BuildContext context, VoidCallback yenile) {
  Future<void> ac() async {
    await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const UzakAyarlarSayfasi()));
    yenile();
  }

  Widget sag(Future<String> f) => FutureBuilder<String>(
        future: f,
        builder: (_, s) => Text(s.data ?? '',
            maxLines: 1, overflow: TextOverflow.ellipsis),
      );

  return SettingsSection(
    title: const Text('Uzak'),
    tiles: [
      SettingsTile.navigation(
        leading: const Icon(Icons.verified_user_outlined),
        title: const Text('Güvenilen hesaplar'),
        value: sag(bind.mainGetOption(key: 'uzak-guvenilen').then((g) {
          final l = g
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();
          return l.isEmpty ? 'Yok' : l.join(', ');
        })),
        onPressed: (_) => ac(),
      ),
      SettingsTile.navigation(
        leading: const Icon(Icons.dark_mode_outlined),
        title: const Text('Görünüm'),
        value: Text(_gorunumAdi()),
        onPressed: (_) => ac(),
      ),
      SettingsTile(
        leading: const Icon(Icons.connected_tv_rounded),
        title: const Text('Bu cihazın ID\'si'),
        value: sag(bind.mainGetMyId().then(formatID)),
        trailing: const Icon(Icons.copy_rounded, size: 18),
        onPressed: (_) async {
          final id = await bind.mainGetMyId();
          await Clipboard.setData(ClipboardData(text: id));
          showToast('ID kopyalandı');
        },
      ),
    ],
  );
}

/// Hesap bölümünün tek satırı: bizim hesap sistemi (hesap değiştir paneli).
AbstractSettingsTile uzakHesapSatiri() {
  return SettingsTile.navigation(
    leading: Obx(() => UzakAvatar(gFFI.userModel.userName.value, boyut: 28)),
    title: const Text('Hesap'),
    value: Obx(() => Text(gFFI.userModel.userName.value,
        maxLines: 1, overflow: TextOverflow.ellipsis)),
    description: const Text('Hesap değiştir, hesap ekle, çıkış'),
    onPressed: (context) => uzakHesapPaneliAc(context),
  );
}
