// Uzak: sade ana ekran. Cihazlarım (büyük, çevrimiçiler üstte), ID ile bağlan, son bağlantılar,
// sağ üstte hesap menüsü (kayıtlı hesaplar arasında tek tıkla geçiş, hesap ekle, çıkış).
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

class UzakAnaSayfa extends StatefulWidget {
  /// Kurulum/güncelleme gibi sistem kartları (varsa) üstte gösterilir.
  final Widget? ustKart;
  const UzakAnaSayfa({Key? key, this.ustKart}) : super(key: key);

  @override
  State<UzakAnaSayfa> createState() => _UzakAnaSayfaState();
}

class _UzakAnaSayfaState extends State<UzakAnaSayfa> {
  final _id = IDTextEditingController();
  final _kaydirma = ScrollController();

  @override
  void initState() {
    super.initState();
    // Bu sürümden önce giriş yapılmış hesabı da kayıtlı hesaplara al.
    UzakHesaplar.etkiniKaydet();
    gFFI.recentPeersModel.addListener(_sonGuncellendi);
    bind.mainLoadRecentPeers();
  }

  @override
  void dispose() {
    gFFI.recentPeersModel.removeListener(_sonGuncellendi);
    _id.dispose();
    _kaydirma.dispose();
    super.dispose();
  }

  void _sonGuncellendi() {
    if (mounted) setState(() {});
  }

  void _baglan() {
    final id = _id.id.replaceAll(' ', '');
    if (id.isEmpty) return;
    connect(context, id);
  }

  Widget _baslik(BuildContext context) {
    final renk = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: renk.withOpacity(0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(Icons.desktop_windows_rounded, color: renk, size: 20),
        ),
        const SizedBox(width: 10),
        const Text('Uzak',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const Spacer(),
        const UzakHesapMenusu(),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Ayarlar',
          icon: const Icon(Icons.settings_outlined, size: 20),
          onPressed: () => DesktopTabPage.onAddSetting(),
        ),
      ],
    );
  }

  Widget _kutu(BuildContext context, {required Widget child}) {
    final tema = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: tema.cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tema.dividerColor.withOpacity(0.4)),
      ),
      child: child,
    );
  }

  Widget _idIleBaglan(BuildContext context) {
    return _kutu(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('ID ile bağlan',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text('Başka bir hesabın cihazı için karşı taraf bir kez onay verir.',
              style:
                  TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _id,
                  inputFormatters: [IDTextInputFormatter()],
                  onSubmitted: (_) => _baglan(),
                  style: const TextStyle(fontSize: 16, letterSpacing: 1),
                  decoration: InputDecoration(
                    hintText: 'Cihaz ID',
                    isDense: true,
                    prefixIcon: const Icon(Icons.tag, size: 18),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 42,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _baglan,
                  child: const Text('Bağlan'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sonBaglantilar(BuildContext context) {
    final ipucu = Theme.of(context).hintColor;
    final List<Peer> l = gFFI.recentPeersModel.peers.take(6).toList();
    return _kutu(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Son bağlantılar',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          if (l.isEmpty)
            Text('Henüz bağlantı yok.',
                    style: TextStyle(fontSize: 13, color: ipucu))
                .marginOnly(top: 4),
          ...l.map((p) {
            final ad = p.alias.isNotEmpty
                ? p.alias
                : (p.hostname.isNotEmpty ? p.hostname : formatID(p.id));
            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => connect(context, p.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                child: Row(
                  children: [
                    Icon(uzakCihazIkonu(p.platform), size: 18, color: ipucu),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(ad,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    Text(formatID(p.id),
                        style: TextStyle(fontSize: 12, color: ipucu)),
                    const SizedBox(width: 6),
                    Icon(Icons.chevron_right, size: 18, color: ipucu),
                  ],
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
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(
        children: [
          // Başlık (hesap menüsü, ayarlar) kaymasın: sayfa aşağı kayınca hesap değiştirme kayboluyordu.
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 18, 28, 0),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: _baslik(context),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              controller: _kaydirma,
              padding: const EdgeInsets.fromLTRB(28, 18, 28, 18),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 960),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const UzakGuncellemeBandi(),
                      if (widget.ustKart != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 360),
                            child: widget.ustKart!,
                          ),
                        ),
                      const CihazlarimPaneli(),
                      const SizedBox(height: 14),
                      const UzakPaylasKarti(),
                      const SizedBox(height: 26),
                      LayoutBuilder(builder: (context, c) {
                        if (c.maxWidth < 640) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _idIleBaglan(context),
                              const SizedBox(height: 14),
                              _sonBaglantilar(context),
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: _idIleBaglan(context)),
                            const SizedBox(width: 14),
                            Expanded(child: _sonBaglantilar(context)),
                          ],
                        );
                      }),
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
    );
  }
}

/// Sağ üstteki hesap düğmesi: kayıtlı hesaplar arasında tek tıkla geçiş, hesap ekle, çıkış.
class UzakHesapMenusu extends StatelessWidget {
  const UzakHesapMenusu({Key? key}) : super(key: key);

  static Widget _harf(BuildContext context, String ad, {double r = 13}) {
    final renk = Theme.of(context).colorScheme.primary;
    return CircleAvatar(
      radius: r,
      backgroundColor: renk.withOpacity(0.15),
      child: Text(ad.isEmpty ? '?' : ad.characters.first.toUpperCase(),
          style: TextStyle(
              fontSize: r * 0.95, color: renk, fontWeight: FontWeight.w700)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Hesaplar',
      offset: const Offset(0, 42),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      itemBuilder: (context) {
        final etkin = gFFI.userModel.userName.value;
        final hesaplar = UzakHesaplar.liste();
        return [
          ...hesaplar.map((h) {
            final secili = h.ad.toLowerCase() == etkin.toLowerCase();
            return PopupMenuItem<String>(
              value: 'h:${h.ad}',
              child: Row(
                children: [
                  _harf(context, h.ad, r: 12),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(h.ad,
                          style: TextStyle(
                              fontWeight:
                                  secili ? FontWeight.w700 : FontWeight.w400))),
                  if (secili)
                    Icon(Icons.check,
                        size: 18, color: Theme.of(context).colorScheme.primary),
                ],
              ),
            );
          }),
          if (hesaplar.isNotEmpty) const PopupMenuDivider(),
          const PopupMenuItem<String>(
            value: 'guncelleme',
            child: Row(children: [
              Icon(Icons.system_update_alt, size: 20),
              SizedBox(width: 10),
              Text('Güncellemeler'),
            ]),
          ),
          const PopupMenuItem<String>(
            value: 'ekle',
            child: Row(children: [
              Icon(Icons.person_add_alt_1_outlined, size: 20),
              SizedBox(width: 10),
              Text('Hesap ekle'),
            ]),
          ),
          const PopupMenuItem<String>(
            value: 'cikis',
            child: Row(children: [
              Icon(Icons.logout, size: 20),
              SizedBox(width: 10),
              Text('Çıkış yap'),
            ]),
          ),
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
              await UzakHesaplar.gec(h);
              break;
            }
          }
        }
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 5, 10, 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border:
              Border.all(color: Theme.of(context).dividerColor.withOpacity(0.5)),
        ),
        child: Obx(() {
          final ad = gFFI.userModel.userName.value;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _harf(context, ad),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(ad,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              const Icon(Icons.expand_more, size: 18),
            ],
          );
        }),
      ),
    );
  }
}
