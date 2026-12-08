// Uzak tasarım sistemi (DESIGN.md): renk token'ları (açık/koyu), boşluk, köşe, metin stilleri ve ortak küçük bileşenler.
// Uzak widget'ları renk/boyut değerlerini yalnız buradan okur; global tema değişmez.

import 'package:flutter/material.dart';

@immutable
class UzakRenk {
  final Color bg;
  final Color surface;
  final Color surfaceRaised;
  final Color surfaceSunk;
  final Color text;
  final Color textMuted;
  final Color textFaint;
  final Color border;
  final Color borderStrong;
  final Color accent;
  final Color accentFg;
  final Color accentSoft;
  final Color online;
  final Color danger;
  final Color warning;
  final Color focus;
  final bool koyu;

  const UzakRenk({
    required this.bg,
    required this.surface,
    required this.surfaceRaised,
    required this.surfaceSunk,
    required this.text,
    required this.textMuted,
    required this.textFaint,
    required this.border,
    required this.borderStrong,
    required this.accent,
    required this.accentFg,
    required this.accentSoft,
    required this.online,
    required this.danger,
    required this.warning,
    required this.focus,
    required this.koyu,
  });

  static const acik = UzakRenk(
    bg: Color(0xFFF4F3F0),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFFFFFFF),
    surfaceSunk: Color(0xFFEBE9E4),
    text: Color(0xFF17191C),
    textMuted: Color(0xFF5D636C),
    textFaint: Color(0xFF8A9099),
    border: Color(0xFFDDDAD3),
    borderStrong: Color(0xFFC6C2B9),
    accent: Color(0xFFD9771F),
    accentFg: Color(0xFFFFFFFF),
    accentSoft: Color(0x1FD9771F),
    online: Color(0xFF1E9E62),
    danger: Color(0xFFC8373D),
    warning: Color(0xFFA9830F),
    focus: Color(0xFF2F6FEB),
    koyu: false,
  );

  static const koyuTema = UzakRenk(
    bg: Color(0xFF0F1114),
    surface: Color(0xFF171A1F),
    surfaceRaised: Color(0xFF20242B),
    surfaceSunk: Color(0xFF0B0D10),
    text: Color(0xFFECEEF1),
    textMuted: Color(0xFF9BA3AE),
    textFaint: Color(0xFF6B7380),
    border: Color(0xFF2A2F37),
    borderStrong: Color(0xFF3A414C),
    accent: Color(0xFFF59E2B),
    accentFg: Color(0xFF1B1204),
    accentSoft: Color(0x24F59E2B),
    online: Color(0xFF3DD68C),
    danger: Color(0xFFF2555A),
    warning: Color(0xFFE8C547),
    focus: Color(0xFF7AA2FF),
    koyu: true,
  );

  static UzakRenk of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? koyuTema : acik;
}

class UzakBosluk {
  UzakBosluk._();
  static const double s4 = 4;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s20 = 20;
  static const double s24 = 24;
  static const double s32 = 32;
  static const double s48 = 48;
  static const double icerikGenislik = 1040;
  static const double kartMin = 240;
  static const double aramaGenislik = 520;
}

class UzakKose {
  UzakKose._();
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double tam = 999;
}

class UzakSure {
  UzakSure._();
  static const hizli = Duration(milliseconds: 120);
  static const normal = Duration(milliseconds: 200);
  static const yavas = Duration(milliseconds: 320);
  static const egri = Cubic(0.2, 0.8, 0.2, 1);
}

class UzakGolge {
  UzakGolge._();
  static List<BoxShadow> kart(UzakRenk r) => r.koyu
      ? const []
      : const [
          BoxShadow(
              color: Color(0x0F17191C), blurRadius: 2, offset: Offset(0, 1)),
        ];
  static const yuzen = [
    BoxShadow(color: Color(0x73000000), blurRadius: 32, offset: Offset(0, 12)),
  ];
}

class UzakYazi {
  UzakYazi._();
  static const _aile = 'Onest';
  static const idAilesi = 'JetBrainsMono';

  static TextStyle _t(double boyut, double satir, FontWeight agirlik,
          Color renk) =>
      TextStyle(
          fontFamily: _aile,
          fontSize: boyut,
          height: satir / boyut,
          fontWeight: agirlik,
          color: renk);

  static TextStyle display(UzakRenk r, {Color? renk}) =>
      _t(28, 34, FontWeight.w700, renk ?? r.text);
  static TextStyle h1(UzakRenk r, {Color? renk}) =>
      _t(22, 28, FontWeight.w700, renk ?? r.text);
  static TextStyle h2(UzakRenk r, {Color? renk}) =>
      _t(17, 24, FontWeight.w600, renk ?? r.text);
  static TextStyle body(UzakRenk r, {Color? renk}) =>
      _t(14, 20, FontWeight.w400, renk ?? r.text);
  static TextStyle small(UzakRenk r, {Color? renk}) =>
      _t(13, 18, FontWeight.w500, renk ?? r.textMuted);
  static TextStyle caption(UzakRenk r, {Color? renk}) =>
      _t(12, 16, FontWeight.w500, renk ?? r.textMuted);

  /// ID: JetBrains Mono 500, tabular rakamlar.
  static TextStyle id(UzakRenk r, {double boyut = 13, Color? renk}) =>
      TextStyle(
        fontFamily: idAilesi,
        fontSize: boyut,
        height: 1.4,
        fontWeight: FontWeight.w500,
        color: renk ?? r.textMuted,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}

/// Göreli Türkçe zaman: az önce, N dakika önce, N saat önce, dün, N gün önce, sonra "8 Ara".
String uzakGoreli(int unixSn, {DateTime? simdi}) {
  if (unixSn <= 0) return 'Çevrimdışı';
  final t = DateTime.fromMillisecondsSinceEpoch(unixSn * 1000);
  final n = simdi ?? DateTime.now();
  final fark = n.difference(t);
  if (fark.inSeconds < 90) return 'az önce görüldü';
  if (fark.inMinutes < 60) return '${fark.inMinutes} dakika önce görüldü';
  if (fark.inHours < 24) return '${fark.inHours} saat önce görüldü';
  if (fark.inHours < 48) return 'dün görüldü';
  if (fark.inDays < 7) return '${fark.inDays} gün önce görüldü';
  const aylar = [
    'Oca',
    'Şub',
    'Mar',
    'Nis',
    'May',
    'Haz',
    'Tem',
    'Ağu',
    'Eyl',
    'Eki',
    'Kas',
    'Ara'
  ];
  return '${t.day} ${aylar[t.month - 1]} görüldü';
}

/// Giriş alanı süsü: surface-sunk zemin, odakta focus halkası, hata danger.
InputDecoration uzakAlanSusu(UzakRenk r,
    {String? ipucu, Widget? onek, Widget? sonek, bool hata = false}) {
  OutlineInputBorder k(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(UzakKose.md),
      borderSide: BorderSide(color: c, width: w));
  return InputDecoration(
    isDense: true,
    filled: true,
    fillColor: r.surfaceSunk,
    hintText: ipucu,
    hintStyle: UzakYazi.body(r, renk: r.textFaint),
    prefixIcon: onek,
    suffixIcon: sonek,
    counterText: '',
    contentPadding:
        const EdgeInsets.symmetric(horizontal: UzakBosluk.s12, vertical: 12),
    border: k(hata ? r.danger : r.border),
    enabledBorder: k(hata ? r.danger : r.border),
    focusedBorder: k(hata ? r.danger : r.focus, 2),
    disabledBorder: k(r.border),
  );
}

enum UzakDugmeTur { birincil, ikincil, metin, tehlike }

class UzakDugme extends StatelessWidget {
  final String etiket;
  final IconData? ikon;
  final VoidCallback? onPressed;
  final UzakDugmeTur tur;
  final bool yukleniyor;
  final bool kucuk;
  final bool genis;

  const UzakDugme(
    this.etiket, {
    Key? key,
    this.ikon,
    this.onPressed,
    this.tur = UzakDugmeTur.ikincil,
    this.yukleniyor = false,
    this.kucuk = false,
    this.genis = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    final h = kucuk ? 36.0 : 44.0;
    late Color bg;
    late Color fg;
    BorderSide kenar = BorderSide.none;
    switch (tur) {
      case UzakDugmeTur.birincil:
        bg = r.accent;
        fg = r.accentFg;
        break;
      case UzakDugmeTur.ikincil:
        bg = r.surface;
        fg = r.text;
        kenar = BorderSide(color: r.border);
        break;
      case UzakDugmeTur.metin:
        bg = Colors.transparent;
        fg = r.text;
        break;
      case UzakDugmeTur.tehlike:
        bg = Colors.transparent;
        fg = r.danger;
        break;
    }
    final cocuk = yukleniyor
        ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg))
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (ikon != null) ...[
                Icon(ikon, size: 18),
                const SizedBox(width: 8),
              ],
              Flexible(
                  child: Text(etiket,
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
          );
    final stil = TextButton.styleFrom(
      backgroundColor: bg,
      foregroundColor: fg,
      disabledForegroundColor: fg.withOpacity(0.45),
      disabledBackgroundColor: bg.withOpacity(0.5),
      minimumSize: Size(0, h),
      padding: EdgeInsets.symmetric(horizontal: kucuk ? 12 : 16),
      textStyle: TextStyle(
          fontFamily: UzakYazi._aile,
          fontSize: 14,
          fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(UzakKose.md)),
    ).copyWith(
      side: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.focused)) {
          return BorderSide(color: r.focus, width: 2);
        }
        if (s.contains(WidgetState.hovered) && tur == UzakDugmeTur.ikincil) {
          return BorderSide(color: r.borderStrong);
        }
        return kenar;
      }),
    );
    final d = TextButton(
        style: stil,
        onPressed: yukleniyor ? null : onPressed,
        child: cocuk);
    return genis ? SizedBox(width: double.infinity, child: d) : d;
  }
}

/// Yalnız ikonlu küçük düğme (başlıkta dar pencerede ve araç düğmeleri).
class UzakIkonDugme extends StatelessWidget {
  final IconData ikon;
  final String ipucu;
  final VoidCallback? onPressed;
  const UzakIkonDugme(this.ikon, this.ipucu, {Key? key, this.onPressed})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return IconButton(
      tooltip: ipucu,
      onPressed: onPressed,
      icon: Icon(ikon, size: 20, color: r.textMuted),
      style: IconButton.styleFrom(
        minimumSize: const Size(40, 40),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(UzakKose.md)),
      ),
    );
  }
}

/// İmleç üstündeyken builder yeniden çağrılır.
class UzakHover extends StatefulWidget {
  final Widget Function(BuildContext context, bool hover) builder;
  const UzakHover({Key? key, required this.builder}) : super(key: key);

  @override
  State<UzakHover> createState() => _UzakHoverState();
}

class _UzakHoverState extends State<UzakHover> {
  bool _h = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _h = true),
      onExit: (_) => setState(() => _h = false),
      child: widget.builder(context, _h),
    );
  }
}

/// Hesap avatarı: adın ilk harfi, ada göre sabit 6 nötr renkten zemin.
class UzakAvatar extends StatelessWidget {
  final String ad;
  final double boyut;
  const UzakAvatar(this.ad, {Key? key, this.boyut = 28}) : super(key: key);

  static const _palet = [
    Color(0xFF5B6B7C),
    Color(0xFF5F7A6B),
    Color(0xFF8A6F5E),
    Color(0xFF75697F),
    Color(0xFF557089),
    Color(0xFF76765A),
  ];

  static Color zemin(String ad) {
    var t = 0;
    for (final c in ad.toLowerCase().codeUnits) {
      t += c;
    }
    return _palet[t % _palet.length];
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: boyut,
      height: boyut,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: zemin(ad), shape: BoxShape.circle),
      child: Text(ad.isEmpty ? '?' : ad.characters.first.toUpperCase(),
          style: TextStyle(
              fontFamily: UzakYazi._aile,
              fontSize: boyut * 0.46,
              fontWeight: FontWeight.w700,
              color: Colors.white)),
    );
  }
}

class UzakRozet extends StatelessWidget {
  final String metin;
  const UzakRozet(this.metin, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: r.surfaceSunk,
        borderRadius: BorderRadius.circular(UzakKose.sm),
      ),
      child: Text(metin, style: UzakYazi.caption(r)),
    );
  }
}

/// İskelet kutu (yükleniyor).
class UzakIskelet extends StatelessWidget {
  final double? genislik;
  final double yukseklik;
  const UzakIskelet({Key? key, this.genislik, this.yukseklik = 12})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Container(
      width: genislik,
      height: yukseklik,
      decoration: BoxDecoration(
        color: r.surfaceSunk,
        borderRadius: BorderRadius.circular(UzakKose.sm),
      ),
    );
  }
}

/// Çevrimiçi/çevrimdışı durum noktası.
class UzakNokta extends StatelessWidget {
  final Color renk;
  final double boyut;
  const UzakNokta(this.renk, {Key? key, this.boyut = 8}) : super(key: key);

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: UzakSure.normal,
        width: boyut,
        height: boyut,
        decoration: BoxDecoration(color: renk, shape: BoxShape.circle),
      );
}

/// Diyalog kabuğu: surface-raised, lg köşe, yüzen gölge.
class UzakDiyalog extends StatelessWidget {
  final String baslik;
  final Widget icerik;
  final List<Widget> eylemler;
  final double genislik;
  const UzakDiyalog({
    Key? key,
    required this.baslik,
    required this.icerik,
    this.eylemler = const [],
    this.genislik = 400,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = UzakRenk.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(UzakBosluk.s24),
      child: Container(
        width: genislik,
        constraints: BoxConstraints(
            maxWidth: genislik,
            maxHeight: MediaQuery.of(context).size.height - 96),
        padding: const EdgeInsets.all(UzakBosluk.s24),
        decoration: BoxDecoration(
          color: r.surfaceRaised,
          borderRadius: BorderRadius.circular(UzakKose.lg),
          border: Border.all(color: r.border),
          boxShadow: UzakGolge.yuzen,
        ),
        child: DefaultTextStyle(
          style: UzakYazi.body(r),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(baslik, style: UzakYazi.h2(r)),
              const SizedBox(height: UzakBosluk.s12),
              Flexible(child: icerik),
              if (eylemler.isNotEmpty) ...[
                const SizedBox(height: UzakBosluk.s24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    for (var i = 0; i < eylemler.length; i++) ...[
                      if (i > 0) const SizedBox(width: UzakBosluk.s8),
                      eylemler[i],
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Açılır menü (PopupMenuButton) ortak süsü.
class UzakMenu {
  UzakMenu._();
  static ShapeBorder sekil(UzakRenk r) => RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(UzakKose.md),
        side: BorderSide(color: r.border),
      );
}
