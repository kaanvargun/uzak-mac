// Uzak: sade ayarlar. Görünüm, bu cihazın ID'si, hesap ve güvenilen hesaplar.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

import 'uzak_hesap.dart';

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

  Widget _kart(BuildContext context, String baslik, List<Widget> icerik,
      {String? aciklama}) {
    final tema = Theme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: tema.cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tema.dividerColor.withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(baslik,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          if (aciklama != null)
            Text(aciklama,
                    style: TextStyle(fontSize: 12, color: tema.hintColor))
                .marginOnly(top: 4),
          const SizedBox(height: 12),
          ...icerik,
        ],
      ),
    );
  }

  Widget _tema(BuildContext context) {
    final secili = MyTheme.getThemeModePreference().toShortString();
    Widget secenek(String deger, String etiket, IconData ikon) {
      return ChoiceChip(
        avatar: Icon(ikon, size: 16),
        label: Text(etiket),
        selected: secili == deger,
        onSelected: (_) async {
          await MyTheme.changeDarkMode(MyTheme.themeModeFromString(deger));
          if (mounted) setState(() {});
        },
      ).marginOnly(right: 8);
    }

    return _kart(context, 'Görünüm', [
      Row(children: [
        secenek('light', 'Açık', Icons.light_mode_outlined),
        secenek('dark', 'Koyu', Icons.dark_mode_outlined),
        secenek('system', 'Sistem', Icons.brightness_auto_outlined),
      ]),
    ]);
  }

  Widget _cihaz(BuildContext context) {
    return _kart(
        context,
        'Bu cihaz',
        [
          Row(children: [
            SelectableText(formatID(_id),
                style: const TextStyle(
                    fontSize: 20,
                    letterSpacing: 1,
                    fontWeight: FontWeight.w600)),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Kopyala',
              icon: const Icon(Icons.copy, size: 18),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _id));
                showToast('Kopyalandı');
              },
            ),
          ]),
        ],
        aciklama:
            'Başka bir hesaptan bağlanmak isteyene bu ID\'yi verin. İlk bağlantıda onay sorulur.');
  }

  Widget _hesap(BuildContext context) {
    return _kart(context, 'Hesap', [
      Obx(() => Text('Giriş yapılan: ${gFFI.userModel.userName.value}')),
      const SizedBox(height: 10),
      Wrap(spacing: 10, children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
          label: const Text('Hesap ekle'),
          onPressed: () => UzakHesaplar.hesapEkle(context),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.logout, size: 18),
          label: const Text('Çıkış yap'),
          onPressed: () => UzakHesaplar.cikis(),
        ),
      ]),
    ]);
  }

  Widget _guvenilenler(BuildContext context) {
    final ipucu = Theme.of(context).hintColor;
    return _kart(
        context,
        'Güvenilen hesaplar',
        [
          if (_guvenilen.isEmpty)
            Text('Henüz yok.', style: TextStyle(fontSize: 13, color: ipucu)),
          ..._guvenilen.map((ad) => Row(
                children: [
                  Icon(Icons.verified_user_outlined, size: 18, color: ipucu),
                  const SizedBox(width: 10),
                  Expanded(child: Text(ad)),
                  TextButton(
                    onPressed: () => _guvenKaldir(ad),
                    child: const Text('Kaldır'),
                  ),
                ],
              )),
        ],
        aciklama:
            'Bir kez "Kabul" ettiğiniz hesaplar bu cihaza onaysız ve tam erişimle bağlanır. Kaldırırsanız bir dahaki bağlantıda yine sorulur.');
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _tema(context),
              _cihaz(context),
              _hesap(context),
              _guvenilenler(context),
            ],
          ),
        ),
      ),
    );
  }
}
