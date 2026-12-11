// Uzak açılış animasyonu: web istemcisindeki #acilis'in (sunucu/indir/web/index.html) birebir
// Flutter karşılığı. Monitörler çizilir, dalga ve sinyal geçer, turuncu nokta yanar, "Uzak" yazısı
// belirir; 2,9 sn sonra (dokununca hemen) solarak kalkar.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class UzakAcilis extends StatefulWidget {
  final VoidCallback bitti;
  const UzakAcilis({super.key, required this.bitti});

  @override
  State<UzakAcilis> createState() => _UzakAcilisState();
}

class _UzakAcilisState extends State<UzakAcilis> with TickerProviderStateMixin {
  static const _sure = 3150; // ms: en uzun parça (halka) 2050 + 1100
  static const _kapanis = 2900;
  late final AnimationController _a =
      AnimationController(vsync: this, duration: const Duration(milliseconds: _sure));
  late final AnimationController _sol =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 500));
  bool _kapaniyor = false;

  @override
  void initState() {
    super.initState();
    _a.forward();
    Future.delayed(const Duration(milliseconds: _kapanis), _kapat);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations && !_kapaniyor) {
      _a.value = 1;
      Future.delayed(const Duration(milliseconds: 600), _kapat);
    }
  }

  void _kapat() {
    if (_kapaniyor || !mounted) return;
    _kapaniyor = true;
    _sol.forward().whenComplete(() {
      if (mounted) widget.bitti();
    });
  }

  @override
  void dispose() {
    _a.dispose();
    _sol.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _kapat,
      child: AnimatedBuilder(
        animation: Listenable.merge([_a, _sol]),
        builder: (context, _) {
          final ms = _a.value * _sure;
          final s = Curves.easeOutCubic.transform(_sol.value);
          final arka = Color.lerp(Colors.black, const Color(0xFF0F1114),
              _p(ms, 0, 500, const Cubic(.2, .8, .2, 1)))!;
          final w = MediaQuery.of(context).size.width;
          final gen = math.min(w * .6, 300.0);
          final ad = _p(ms, 1650, 700, const Cubic(.2, .8, .2, 1));
          return Opacity(
            opacity: 1 - s,
            child: Transform.scale(
              scale: 1 + .04 * s,
              child: ColoredBox(
                color: arka,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: gen,
                        height: gen * 344 / 484,
                        child: CustomPaint(painter: _Cizim(ms)),
                      ),
                      const SizedBox(height: 22),
                      Opacity(
                        opacity: ad,
                        child: Transform.translate(
                          offset: Offset(0, 6 * (1 - ad)),
                          child: Text('Uzak',
                              style: TextStyle(
                                color: const Color(0xFFECEEF1),
                                fontSize: 34,
                                height: 1,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 34 * (.32 + (.06 - .32) * ad),
                                decoration: TextDecoration.none,
                              )),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Opacity(
                        opacity: _p(ms, 2000, 600, Curves.linear),
                        child: const Text('Bilgisayarın her yerde seninle',
                            style: TextStyle(
                              color: Color(0xFF9BA3AE),
                              fontSize: 13,
                              height: 1,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 13 * .04,
                              decoration: TextDecoration.none,
                            )),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// [bas] ms'de başlayıp [uzun] ms süren parçanın 0..1 ilerlemesi.
double _p(double ms, double bas, double uzun, Curve c) =>
    c.transform(((ms - bas) / uzun).clamp(0.0, 1.0));

const _ciz = Cubic(.65, 0, .35, 1);
const _yumusak = Cubic(.2, .8, .2, 1);

class _Cizim extends CustomPainter {
  final double ms;
  _Cizim(this.ms);

  static final _dalga = Path()
    ..moveTo(28, 298)
    ..cubicTo(110, 332, 196, 312, 258, 248)
    ..cubicTo(320, 184, 392, 138, 484, 186);
  static final _dalgaIc = Path()
    ..moveTo(60, 304)
    ..cubicTo(130, 322, 200, 306, 258, 252)
    ..cubicTo(316, 198, 380, 156, 450, 176);
  static final _ayak = Path()
    ..moveTo(186, 384)
    ..lineTo(186, 406)
    ..moveTo(216, 384)
    ..lineTo(216, 406)
    ..moveTo(152, 412)
    ..lineTo(250, 412);

  static Path _kutu(double x, double y, double w, double h, double r) =>
      Path()..addRRect(RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(r)));

  /// Yolun [bas]..[son] (0..1, toplam uzunluğa göre) kısmı; çok parçalı yollarda sırayla.
  static Path _parca(Path p, double bas, double son) {
    final ms = p.computeMetrics().toList();
    final top = ms.fold<double>(0, (a, m) => a + m.length);
    final out = Path();
    var once = 0.0;
    for (final m in ms) {
      final a = (bas * top - once).clamp(0.0, m.length);
      final b = (son * top - once).clamp(0.0, m.length);
      if (b > a) out.addPath(m.extractPath(a, b), Offset.zero);
      once += m.length;
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 484;
    canvas.scale(k);
    canvas.translate(-14, -82);
    final gumus = ui.Gradient.linear(const Offset(0, 82), const Offset(0, 426),
        const [Color(0xFFF2F4F7), Color(0xFFC3C8D0), Color(0xFF8C939D)], const [0, .55, 1]);
    Paint cizgi(double kalin) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = kalin
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..shader = gumus;

    void cam(Path p, double bas) {
      final t = ((ms - bas) / 600).clamp(0.0, 1.0);
      if (t <= 0) return;
      final e = _yumusak.transform(t);
      final renk = e < .4
          ? Color.lerp(const Color(0xFF20242B), const Color(0xFF2B313A), e / .4)!
          : Color.lerp(const Color(0xFF2B313A), const Color(0xFF1A1E24), (e - .4) / .6)!;
      canvas.drawPath(p, Paint()..color = renk.withOpacity(math.min(1, e / .4)));
    }

    final arka = _kutu(182, 100, 252, 174, 20);
    final on = _kutu(84, 196, 234, 184, 20);
    cam(_kutu(196, 114, 224, 146, 6), 1550);
    canvas.drawPath(_parca(arka, 0, _p(ms, 250, 750, _ciz)), cizgi(13));
    if (ms >= 450) canvas.drawPath(on, Paint()..color = const Color(0xFF0F1114));
    cam(_kutu(98, 210, 206, 156, 6), 1700);
    canvas.drawPath(_parca(on, 0, _p(ms, 450, 750, _ciz)), cizgi(13));
    canvas.drawPath(_parca(_ayak, 0, _p(ms, 950, 400, _ciz)), cizgi(13));
    canvas.drawPath(_parca(_dalga, 0, _p(ms, 1050, 700, _ciz)), cizgi(15));
    canvas.drawPath(
        _parca(_dalgaIc, 0, _p(ms, 1120, 700, _ciz)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFF0F1114));

    // Sinyal: dalga boyunca kayan turuncu ışık (uzunluk %22).
    final st = ((ms - 1000) / 950).clamp(0.0, 1.0);
    if (st > 0 && st < 1) {
      final e = const Cubic(.45, 0, .2, 1).transform(st);
      final op = st < .1 ? st / .1 : (st > .85 ? (1 - st) / .15 : 1.0);
      final bas = -.22 + e * 1.22;
      final yol = _parca(_dalga, bas.clamp(0.0, 1.0), (bas + .22).clamp(0.0, 1.0));
      final turuncu = const Color(0xFFF59E2B);
      canvas.drawPath(
          yol,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 11
            ..strokeCap = StrokeCap.round
            ..color = turuncu.withOpacity(.7 * op)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
      canvas.drawPath(
          yol,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 11
            ..strokeCap = StrokeCap.round
            ..color = turuncu.withOpacity(op));
    }

    const merkez = Offset(404, 130);
    final ht = ((ms - 2050) / 1100).clamp(0.0, 1.0);
    if (ht > 0 && ht < 1) {
      final e = _yumusak.transform(ht);
      canvas.drawCircle(
          merkez,
          11 * (1 + 2.2 * e),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = const Color(0xFFF59E2B).withOpacity(.9 * (1 - e)));
    }
    final nt = ((ms - 1850) / 1100).clamp(0.0, 1.0);
    if (nt > 0) {
      final e = _yumusak.transform(nt);
      final double olcek, op;
      if (e < .35) {
        olcek = .3 + (1.25 - .3) * (e / .35);
        op = e / .35;
      } else {
        olcek = 1.25 - .25 * ((e - .35) / .65);
        op = 1;
      }
      canvas.drawCircle(merkez, 11 * olcek,
          Paint()..color = const Color(0xFFF59E2B).withOpacity(op.clamp(0.0, 1.0)));
    }
  }

  @override
  bool shouldRepaint(_Cizim eski) => eski.ms != ms;
}

/// Masaüstü ana pencere: uygulama açılışında bir kez [UzakAcilis]'i içeriğin üstünde oynatır.
class UzakAcilisKatmani extends StatefulWidget {
  final Widget child;
  const UzakAcilisKatmani({super.key, required this.child});

  @override
  State<UzakAcilisKatmani> createState() => _UzakAcilisKatmaniState();
}

class _UzakAcilisKatmaniState extends State<UzakAcilisKatmani> {
  static bool _bitti = false;

  @override
  Widget build(BuildContext context) {
    if (_bitti) return widget.child;
    return Stack(textDirection: TextDirection.ltr, children: [
      Positioned.fill(child: widget.child),
      Positioned.fill(
          child: UzakAcilis(bitti: () => setState(() => _bitti = true))),
    ]);
  }
}
