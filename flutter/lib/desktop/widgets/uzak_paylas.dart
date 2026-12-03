// Uzak: "Ekranımı paylaş". Rastgele kod üretip `uzak-izle` ayarına yazar; link tarayıcıda
// (telefon/tablet/PC) hesapsız açılır, izleyici yalnız görür ve duyar (server/uzak_izle.rs).
// Durdur ayarı siler, host açık izle oturumlarını 1 sn içinde kapatır.
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kIzle = 'uzak-izle';
// Boşsa tüm ekran, doluysa paylaşılan pencerenin HWND'si (server/uzak_pencere.rs).
const _kPencere = 'uzak-izle-pencere';
const _kPencereAd = 'uzak-izle-pencere-ad';
const _kWeb = 'https://uzak.vargun.net/web/';

class UzakPaylasKarti extends StatefulWidget {
  const UzakPaylasKarti({Key? key}) : super(key: key);

  @override
  State<UzakPaylasKarti> createState() => _UzakPaylasKartiState();
}

class _UzakPaylasKartiState extends State<UzakPaylasKarti> {
  String _kod = '';
  String _id = '';
  String _pencere = '';
  String _pencereAd = '';

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  Future<void> _yukle() async {
    final kod = await bind.mainGetOption(key: _kIzle);
    final id = await bind.mainGetMyId();
    final pencere = await bind.mainGetOption(key: _kPencere);
    final pencereAd = await bind.mainGetOption(key: _kPencereAd);
    if (!mounted) return;
    setState(() {
      _kod = kod;
      _id = id;
      _pencere = pencere;
      _pencereAd = pencereAd;
    });
  }

  String get _link => '$_kWeb#izle=$_id.$_kod';

  static String _yeniKod() {
    const harfler = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    return List.generate(20, (_) => harfler[r.nextInt(harfler.length)]).join();
  }

  Future<void> _baslat() async {
    await bind.mainSetOption(key: _kIzle, value: _yeniKod());
    await _yukle();
    _kopyala();
  }

  Future<void> _durdur() async {
    await bind.mainSetOption(key: _kIzle, value: '');
    await _yukle();
    showToast('Paylaşım durduruldu, izleyenlerin bağlantısı kesildi');
  }

  Future<void> _kaynakSec() async {
    List<dynamic> liste = [];
    try {
      liste = jsonDecode(await bind.mainGetCommon(key: 'uzak-pencereler'));
    } catch (_) {}
    if (!mounted) return;
    final secim = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Ne paylaşılsın?'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, {'h': '', 'ad': ''}),
            child: const ListTile(
              leading: Icon(Icons.desktop_windows_rounded),
              title: Text('Tüm ekran'),
              subtitle: Text('Ekranda ne varsa görünür'),
            ),
          ),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 4, 24, 4),
            child: Text(
                'Yalnız bir uygulama: üstüne başka pencere açsan da izleyen yalnız onu görür.',
                style: TextStyle(fontSize: 12)),
          ),
          ...liste.map((p) {
            final ad = '${p['ad']}';
            final uyg = '${p['uyg']}';
            return SimpleDialogOption(
              onPressed: () => Navigator.pop(
                  ctx, {'h': '${p['h']}', 'ad': uyg.isEmpty ? ad : '$uyg — $ad'}),
              child: ListTile(
                leading: const Icon(Icons.web_asset_rounded),
                title: Text(ad, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: uyg.isEmpty ? null : Text(uyg),
              ),
            );
          }),
        ],
      ),
    );
    if (secim == null) return;
    await bind.mainSetOption(key: _kPencereAd, value: secim['ad']!);
    await bind.mainSetOption(key: _kPencere, value: secim['h']!);
    await _yukle();
  }

  void _kopyala() {
    Clipboard.setData(ClipboardData(text: _link));
    showToast('Link kopyalandı');
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final acik = _kod.isNotEmpty && _id.isNotEmpty;
    final ipucu = TextStyle(fontSize: 12, color: tema.hintColor);
    final yesil = Colors.green.shade600;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: tema.cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: acik ? yesil : tema.dividerColor.withOpacity(0.4),
            width: acik ? 1.5 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(acik ? Icons.cast_connected_rounded : Icons.cast_rounded,
                  size: 20, color: acik ? yesil : tema.colorScheme.primary),
              const SizedBox(width: 8),
              Text(acik ? 'Ekranın paylaşılıyor' : 'Ekranımı paylaş',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600)),
              const Spacer(),
              if (acik)
                TextButton.icon(
                  onPressed: _durdur,
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: const Text('Durdur'),
                  style: TextButton.styleFrom(foregroundColor: Colors.red),
                )
              else
                ElevatedButton.icon(
                  onPressed: _id.isEmpty ? null : _baslat,
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('Link oluştur'),
                  style: ElevatedButton.styleFrom(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
              acik
                  ? 'Linki olan en çok 3 kişi telefondan, tabletten ya da tarayıcıdan izleyebilir. Ekranına dokunamazlar.'
                  : 'Linki gönderdiğin kişi hesap açmadan ekranını izler; fareye, klavyeye dokunamaz.',
              style: ipucu),
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _kaynakSec,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                border: Border.all(color: tema.dividerColor.withOpacity(0.4)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                      _pencere.isEmpty
                          ? Icons.desktop_windows_rounded
                          : Icons.web_asset_rounded,
                      size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        _pencere.isEmpty
                            ? 'Paylaşılan: Tüm ekran'
                            : 'Paylaşılan: ${_pencereAd.isEmpty ? 'Uygulama penceresi' : _pencereAd}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13)),
                  ),
                  Text('Değiştir',
                      style: TextStyle(
                          fontSize: 13, color: tema.colorScheme.primary)),
                ],
              ),
            ),
          ),
          if (acik) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: tema.dividerColor.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: SelectableText(_link,
                        maxLines: 1, style: const TextStyle(fontSize: 13)),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 40,
                  child: ElevatedButton.icon(
                    onPressed: _kopyala,
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Kopyala'),
                    style: ElevatedButton.styleFrom(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
