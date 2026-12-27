/// Le papier de Mhasbi : le ticket dentelé de la caisse et la bande qui se déroule au fil de la journée.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import 'tokens.dart';

/// Un ticket de caisse : papier clair, bords dentelés en haut et en bas, ombre portée.
class PaperTicket extends StatelessWidget {
  const PaperTicket({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return PhysicalShape(
      clipper: const _TicketClipper(),
      color: p.surface,
      elevation: 5,
      shadowColor: p.shadow.withValues(alpha: .4),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

class _TicketClipper extends CustomClipper<Path> {
  const _TicketClipper();

  static const _tooth = 7.0;

  @override
  Path getClip(Size size) {
    final n = math.max(1, (size.width / (2 * _tooth)).round());
    final w = size.width / n;
    final path = Path()..moveTo(0, _tooth);
    for (var i = 0; i < n; i++) {
      path
        ..lineTo((i + .5) * w, 0)
        ..lineTo((i + 1) * w, _tooth);
    }
    path.lineTo(size.width, size.height - _tooth);
    for (var i = n; i > 0; i--) {
      path
        ..lineTo((i - .5) * w, size.height)
        ..lineTo((i - 1) * w, size.height - _tooth);
    }
    return path..close();
  }

  @override
  bool shouldReclip(_TicketClipper old) => false;
}

/// Trait pointillé d'un ticket.
class DashedRule extends StatelessWidget {
  const DashedRule({super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size(double.infinity, 1), painter: _DashPainter(Palette.current.borderStrong));
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2;
    for (var x = 0.0; x < size.width; x += 8) {
      canvas.drawLine(Offset(x, .5), Offset(math.min(x + 4.5, size.width), .5), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter o) => o.color != color;
}

/// La journée sur une bande de papier : elle se déroule jusqu'à l'heure qu'il est, chaque commande de table y laisse un point.
class DayRibbon extends StatelessWidget {
  const DayRibbon({super.key, this.orders = const [], this.now});

  /// Heures des commandes du jour
  final List<DateTime> orders;
  final DateTime? now;

  static const _from = 6.0, _to = 27.0;

  /// Heure du jour, de 6 h à 3 h : après minuit, la soirée continue.
  static double _at(DateTime d) => ((d.hour < 5 ? d.hour + 24 : d.hour) + d.minute / 60).clamp(_from, _to);

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final time = now ?? DateTime.now();
    final clock = ltr('${'${time.hour}'.padLeft(2, '0')}:${'${time.minute}'.padLeft(2, '0')}');
    return Semantics(
      label: clock,
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: Motion.reduced(context) ? 1 : 0, end: 1),
        duration: const Duration(milliseconds: 1100),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => CustomPaint(
          size: const Size(double.infinity, 58),
          painter: _RibbonPainter(
            now: _from + (_at(time) - _from) * t,
            clock: t == 1 ? clock : null,
            orders: [for (final o in orders) _at(o)],
            rtl: Directionality.of(context) == TextDirection.rtl,
            p: p,
          ),
        ),
      ),
    );
  }
}

class _RibbonPainter extends CustomPainter {
  _RibbonPainter({required this.now, required this.clock, required this.orders, required this.rtl, required this.p});

  final double now;
  final String? clock;
  final List<double> orders;
  final bool rtl;
  final Palette p;

  @override
  void paint(Canvas canvas, Size size) {
    const top = 8.0, height = 40.0, roll = 25.0, end = 34.0;
    final wide = size.width - end;
    // Sens de lecture : de droite à gauche en arabe
    double x(double h) {
      final v = (h - DayRibbon._from) / (DayRibbon._to - DayRibbon._from) * wide;
      return rtl ? size.width - v : v;
    }

    void word(String text, double cx, double cy, Color color, {bool strong = false}) {
      final w = TextPainter(
        text: TextSpan(
          text: text,
          style: TypeScale.plex(13, weight: strong ? FontWeight.w600 : FontWeight.w400).copyWith(color: color, height: 1, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      w.paint(canvas, Offset(cx - w.width / 2, cy - w.height / 2));
    }

    final here = x(now), start = x(DayRibbon._from), dir = rtl ? -1.0 : 1.0;
    const mid = top + height / 2;
    // Ce qui reste de la journée : un pointillé
    final dots = Paint()..color = p.borderStrong.withValues(alpha: .7);
    for (var d = here + dir * (roll + 12); rtl ? d > 0 : d < size.width; d += dir * 9) {
      canvas.drawCircle(Offset(d, mid + 13), 1.3, dots);
    }
    // Le papier déjà déroulé, dentelé au début
    final paper = Path()..moveTo(here, top);
    paper.lineTo(start, top);
    for (var i = 0; i < 5; i++) {
      paper
        ..lineTo(start + dir * 5, top + (i + .5) * height / 5)
        ..lineTo(start, top + (i + 1) * height / 5);
    }
    paper
      ..lineTo(here, top + height)
      ..close();
    canvas.drawShadow(paper, p.shadow.withValues(alpha: .5), 3, false);
    canvas.drawPath(paper, Paint()..color = p.surface);
    // Heures : imprimées sur le papier, plus pâles ensuite
    final every = size.width < 760 ? 6.0 : 3.0;
    for (var h = DayRibbon._from + 3; h < DayRibbon._to; h += every) {
      final at = x(h);
      if ((at - here).abs() < roll + 26) continue;
      word('${(h.round() % 24).toString().padLeft(2, '0')}:00', at, mid - 5, p.inkSecondary);
    }
    // Commandes du jour
    final mark = Paint()..color = p.isDark ? p.primary : const Color(0xFF2F55B8);
    for (final o in orders) {
      if (o <= now) canvas.drawCircle(Offset(x(o), mid + 11), 3.2, mark);
    }
    // Le rouleau, à l'heure qu'il est
    final c = Offset(here + dir * roll * .55, mid);
    canvas.drawCircle(c.translate(0, 3), roll, Paint()..color = p.shadow.withValues(alpha: .16));
    canvas.drawCircle(c, roll, Paint()..color = p.accent);
    canvas.drawCircle(
      c,
      roll - 3.5,
      Paint()
        ..color = const Color(0x80FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    if (clock != null) word(clock!, c.dx, c.dy, const Color(0xFF17223F), strong: true);
  }

  @override
  bool shouldRepaint(_RibbonPainter o) => o.now != now || o.clock != clock || o.orders.length != orders.length || o.rtl != rtl || o.p != p;
}
