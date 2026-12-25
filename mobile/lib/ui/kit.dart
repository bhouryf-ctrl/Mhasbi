import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import 'hero.dart';
import 'tokens.dart';

/// Composants du design system de Mhasbi (cartes de chiffres, montants, motif zellige, états vides,
/// squelettes de chargement, survols, animations). Toutes les valeurs viennent de tokens.dart.

// ---------------------------------------------------------------------------------------------
// Montants
// ---------------------------------------------------------------------------------------------

/// « 7 348,639 DT » : le nombre en grand (Bricolage, chiffres tabulaires), « DT » plus petit et plus léger.
class Amount extends StatelessWidget {
  const Amount(this.millimes, {super.key, this.size = 40, this.color, this.sign = false, this.whole = false});

  final int millimes;
  final double size;
  final Color? color;
  final bool sign;

  /// Sans les millimes quand le montant tombe juste (« 59 DT »).
  final bool whole;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final ink = color ?? p.ink;
    final text = whole && millimes % 1000 == 0 ? '${ltr('${millimes ~/ 1000}')} $currency' : dt(millimes, sign: sign);
    final cut = text.lastIndexOf(' ');
    final number = cut < 0 ? text : text.substring(0, cut);
    final unit = cut < 0 ? '' : text.substring(cut + 1);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: number,
              style: TypeScale.bricolage(size).copyWith(color: ink),
            ),
            TextSpan(
              text: ' $unit',
              style: TypeScale.plex(size * 0.42).copyWith(color: p.inkSecondary),
            ),
          ],
        ),
        maxLines: 1,
      ),
    );
  }
}

/// Le chiffre principal d'une page (un seul) : « DT » plus petit et discret, jamais coupé sur deux lignes.
class MainAmount extends StatelessWidget {
  const MainAmount(this.millimes, {super.key, this.color});

  final int millimes;
  final Color? color;

  @override
  Widget build(BuildContext context) => CountUp(value: millimes, builder: (_, v) => Amount(v.round(), size: TypeScale.display.fontSize!, color: color));
}

/// Chiffre secondaire : libellé, montant ou texte, précision ; cliquable si [onTap].
class FigureBlock extends StatelessWidget {
  const FigureBlock({super.key, required this.label, this.amount, this.value, this.note, this.color, this.onTap});

  final String label;
  final int? amount;
  final String? value;
  final String? note;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: TypeScale.table.copyWith(color: p.inkSecondary)),
        const SizedBox(height: Space.xxs),
        amount != null ? Amount(amount!, size: 24, color: color) : Text(value ?? '—', style: TypeScale.kpi.copyWith(color: color)),
        if (note != null) ...[const SizedBox(height: Space.xxs), Text(note!, style: TypeScale.small)],
      ],
    );
    return onTap == null ? content : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(Radii.field), child: content);
  }
}

/// Chiffre qui compte jusqu'à sa valeur à l'affichage (300–600 ms), immédiat si les animations sont réduites.
class CountUp extends StatelessWidget {
  const CountUp({super.key, required this.value, required this.builder});

  final num value;
  final Widget Function(BuildContext context, num value) builder;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return builder(context, value);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: Motion.count,
      curve: Motion.curve,
      builder: (context, v, _) => builder(context, value is int ? v.round() : v),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Surfaces
// ---------------------------------------------------------------------------------------------

/// Carte de base : surface blanche, coins 14 px, bordure fine. Cliquable : élévation sm → md et
/// légère montée de 2 px au survol, échelle 0,98 à l'appui.
class Surface extends StatefulWidget {
  const Surface({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(Space.m),
    this.color,
    this.border,
    this.radius = Radii.card,
    this.elevated = false,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? border;
  final double radius;

  /// Ombre douce permanente (carte mise en avant).
  final bool elevated;
  final String? semanticLabel;

  @override
  State<Surface> createState() => _SurfaceState();
}

class _SurfaceState extends State<Surface> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final clickable = widget.onTap != null;
    final lift = clickable && _hover && !Motion.reduced(context);
    final shadows = widget.elevated || lift ? (lift ? Shadows.md : Shadows.sm) : const <BoxShadow>[];
    Widget card = AnimatedContainer(
      duration: Motion.of(context, Motion.hover),
      curve: Motion.curve,
      transform: Matrix4.translationValues(0, lift ? -2 : 0, 0),
      decoration: BoxDecoration(
        color: widget.color ?? p.surface,
        borderRadius: BorderRadius.circular(widget.radius),
        border: Border.all(color: widget.border ?? p.border),
        boxShadow: shadows,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(widget.radius),
          onTap: widget.onTap,
          onHover: clickable ? (h) => setState(() => _hover = h) : null,
          onHighlightChanged: clickable ? (d) => setState(() => _down = d) : null,
          child: Padding(padding: widget.padding, child: widget.child),
        ),
      ),
    );
    if (clickable) {
      card = AnimatedScale(scale: _down && !Motion.reduced(context) ? 0.98 : 1, duration: Motion.of(context, Motion.hover), child: card);
    }
    return Semantics(button: clickable, label: widget.semanticLabel, child: card);
  }
}

/// Échelle 0,98 à l'appui, pour un bouton ou une tuile.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child});

  final Widget child;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => setState(() => _down = true),
    onPointerUp: (_) => setState(() => _down = false),
    onPointerCancel: (_) => setState(() => _down = false),
    child: AnimatedScale(scale: _down && !Motion.reduced(context) ? 0.98 : 1, duration: Motion.of(context, Motion.hover), child: widget.child),
  );
}

// ---------------------------------------------------------------------------------------------
// Pilules d'état et variations
// ---------------------------------------------------------------------------------------------

enum PillTone { neutral, primary, accent, success, warning, danger, terracotta }

/// Pilule de statut (Juste, Écart, En retard, Présent…) : fond « soft », texte de la couleur forte.
class StatusPill extends StatelessWidget {
  const StatusPill(this.text, {super.key, this.tone = PillTone.neutral, this.icon, this.dense = false});

  final String text;
  final PillTone tone;
  final IconData? icon;
  final bool dense;

  static (Color, Color) colors(PillTone tone) {
    final p = Palette.current;
    return switch (tone) {
      PillTone.neutral => (p.surfaceAlt, p.inkSecondary),
      PillTone.primary => (p.primarySoft, p.isDark ? p.primary : p.primaryHover),
      PillTone.accent => (p.accentSoft, p.accentInk),
      PillTone.success => (p.successSoft, p.successInk),
      PillTone.warning => (p.warningSoft, p.warningInk),
      PillTone.danger => (p.dangerSoft, p.dangerInk),
      PillTone.terracotta => (p.terracottaSoft, p.terracottaInk),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = colors(tone);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? Space.xs : 10, vertical: dense ? 2 : Space.xxs),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Radii.pill),
        border: tone == PillTone.neutral ? Border.all(color: Palette.current.border) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: Space.xxs)],
          Text(
            text,
            style: TypeScale.plex(dense ? 12 : 13, weight: FontWeight.w600).copyWith(color: fg, height: 1.2),
          ),
        ],
      ),
    );
  }
}

/// Variation colorée avec flèche (« ▲ 12 % ») : verte si c'est une bonne nouvelle, rouge sinon.
class DeltaPill extends StatelessWidget {
  const DeltaPill(this.percent, {super.key, this.upIsGood = true});

  final double percent;
  final bool upIsGood;

  @override
  Widget build(BuildContext context) {
    final up = percent >= 0;
    final good = up == upIsGood;
    final rounded = percent.abs() >= 10 ? percent.abs().round().toString() : percent.abs().toStringAsFixed(1).replaceAll('.', ',');
    return StatusPill(
      ltr('$rounded %'),
      tone: percent == 0 ? PillTone.neutral : (good ? PillTone.success : PillTone.danger),
      icon: percent == 0 ? Symbols.trending_flat_rounded : (up ? Symbols.trending_up_rounded : Symbols.trending_down_rounded),
      dense: true,
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Mini-courbe et carte de chiffre (KPI)
// ---------------------------------------------------------------------------------------------

/// Mini-courbe sur quelques jours (aire dégradée sous la ligne, dernier point marqué).
class Sparkline extends StatelessWidget {
  const Sparkline(this.values, {super.key, this.color, this.height = 36});

  final List<num> values;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: CustomPaint(painter: _SparkPainter(values, color ?? Palette.current.accent, Directionality.of(context) == TextDirection.rtl)),
  );
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color, this.rtl);

  final List<num> values;
  final Color color;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final maxV = values.map((v) => v.toDouble()).reduce(math.max);
    final minV = values.map((v) => v.toDouble()).reduce(math.min);
    final span = (maxV - minV).abs() < 1e-9 ? 1.0 : maxV - minV;
    final pts = <Offset>[
      for (var i = 0; i < values.length; i++) Offset((rtl ? values.length - 1 - i : i) * size.width / (values.length - 1), size.height - 3 - (values[i].toDouble() - minV) / span * (size.height - 8)),
    ];
    final line = smoothPath(pts);
    final area = Path.from(line)
      ..lineTo(pts.last.dx, size.height)
      ..lineTo(pts.first.dx, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0)]).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(pts.last, 3.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.values != values || old.color != color;
}

/// Courbe lissée passant par les points (Catmull-Rom → Bézier).
Path smoothPath(List<Offset> pts) {
  final path = Path()..moveTo(pts.first.dx, pts.first.dy);
  for (var i = 0; i < pts.length - 1; i++) {
    final p0 = i == 0 ? pts[i] : pts[i - 1];
    final p1 = pts[i];
    final p2 = pts[i + 1];
    final p3 = i + 2 < pts.length ? pts[i + 2] : p2;
    final c1 = p1 + (p2 - p0) / 6;
    final c2 = p2 - (p3 - p1) / 6;
    path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
  }
  return path;
}

/// Carte de chiffre : étiquette, gros chiffre, variation, mini-courbe sur 7 jours.
/// [accent] : carte safran (ex. « Stock bas »), avec une liste courte sous le chiffre.
class KpiCard extends StatelessWidget {
  const KpiCard({
    super.key,
    required this.label,
    required this.value,
    this.money = false,
    this.icon,
    this.delta,
    this.upIsGood = true,
    this.spark,
    this.note,
    this.onTap,
    this.accent = false,
    this.items = const [],
    this.tone,
  });

  final String label;
  final num value;

  /// Valeur en millimes, affichée « 1 234,500 DT ».
  final bool money;
  final IconData? icon;
  final double? delta;
  final bool upIsGood;
  final List<num>? spark;
  final String? note;
  final VoidCallback? onTap;
  final bool accent;

  /// Lignes courtes sous le chiffre (carte safran).
  final List<String> items;

  /// Couleur du chiffre quand il signale quelque chose (retard, à vérifier).
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final bg = accent ? p.accentSoft : p.surface;
    final border = accent ? p.accent.withValues(alpha: 0.55) : p.border;
    return Surface(
      onTap: onTap,
      color: bg,
      border: border,
      padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.s),
      semanticLabel: label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: accent ? p.accent.withValues(alpha: 0.25) : p.surfaceAlt, borderRadius: BorderRadius.circular(Radii.field)),
                  child: Icon(icon, size: 20, color: accent ? p.accentInk : (tone ?? p.inkSecondary)),
                ),
                const SizedBox(width: Space.xs),
              ],
              Expanded(child: Text(label.toUpperCase(), style: TypeScale.label, maxLines: 2)),
              if (delta != null) DeltaPill(delta!, upIsGood: upIsGood),
            ],
          ),
          const SizedBox(height: Space.s),
          CountUp(
            value: value,
            builder: (context, v) => money
                ? Amount(v.round(), size: 30, color: tone)
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(ltr('${v.round()}'), style: TypeScale.kpi.copyWith(color: tone ?? p.ink)),
                  ),
          ),
          if (note != null) ...[const SizedBox(height: Space.xxs), Text(note!, style: TypeScale.small, maxLines: 2, overflow: TextOverflow.ellipsis)],
          if (items.isNotEmpty) ...[
            const SizedBox(height: Space.xs),
            for (final i in items.take(3))
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: Space.xs),
                    Expanded(
                      child: Text(
                        i,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TypeScale.plex(13, weight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (spark != null && spark!.length > 1) ...[const SizedBox(height: Space.xs), Sparkline(spark!, height: 32)] else const SizedBox(height: Space.xxs),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Motif zellige — réservé aux documents générés à partager (4 % au plus)
// ---------------------------------------------------------------------------------------------

/// Motif géométrique inspiré des carreaux tunisiens (étoiles à huit branches), très discret.
class Zellige extends StatelessWidget {
  const Zellige({super.key, this.color, this.opacity = 0.05, this.cell = 36, this.child});

  final Color? color;
  final double opacity;
  final double cell;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _ZelligePainter((color ?? Palette.current.ink).withValues(alpha: opacity), cell),
    child: child,
  );
}

class _ZelligePainter extends CustomPainter {
  _ZelligePainter(this.color, this.cell);

  final Color color;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final r = cell * 0.34;
    for (var y = 0.0; y < size.height + cell; y += cell) {
      for (var x = 0.0; x < size.width + cell; x += cell) {
        final c = Offset(x, y);
        // Étoile à huit branches : deux carrés croisés
        for (final a in [0.0, math.pi / 4]) {
          final path = Path();
          for (var k = 0; k < 4; k++) {
            final t = a + k * math.pi / 2;
            final pt = c + Offset(math.cos(t), math.sin(t)) * r;
            k == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
          }
          path.close();
          canvas.drawPath(path, paint);
        }
        // Petit losange entre les étoiles
        final d = c + Offset(cell / 2, cell / 2);
        final s = cell * 0.1;
        canvas.drawPath(
          Path()
            ..moveTo(d.dx, d.dy - s)
            ..lineTo(d.dx + s, d.dy)
            ..lineTo(d.dx, d.dy + s)
            ..lineTo(d.dx - s, d.dy)
            ..close(),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ZelligePainter old) => old.color != color || old.cell != cell;
}

// ---------------------------------------------------------------------------------------------
// États vides
// ---------------------------------------------------------------------------------------------

enum EmptyArt { cup, notebook, register }

/// État vide : illustration au trait (tasse, carnet, caisse), phrase utile, action.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, this.message, this.art = EmptyArt.notebook, this.action, this.onAction, this.compact = false});

  final String title;
  final String? message;
  final EmptyArt art;
  final String? action;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.card),
      child: Container(
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: p.border),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: Space.l, vertical: compact ? Space.l : Space.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: compact ? 56 : 80,
                height: compact ? 56 : 80,
                child: CustomPaint(painter: _ArtPainter(art, p.isDark ? p.primary : p.primary, p.accent)),
              ),
              SizedBox(height: compact ? Space.s : Space.m),
              Text(title, textAlign: TextAlign.center, style: TypeScale.h3),
              if (message != null) ...[const SizedBox(height: Space.xxs), Text(message!, textAlign: TextAlign.center, style: TypeScale.small)],
              if (action != null && onAction != null) ...[
                const SizedBox(height: Space.m),
                FilledButton.icon(onPressed: onAction, icon: const Icon(Symbols.add_rounded, size: 20), label: Text(action!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.art, this.ink, this.accent);

  final EmptyArt art;
  final Color ink;
  final Color accent;

  @override
  void paint(Canvas canvas, Size s) {
    final pen = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = s.width / 36
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final dot = Paint()..color = accent;
    final w = s.width, h = s.height;
    switch (art) {
      case EmptyArt.cup:
        // Tasse sur sa soucoupe, vapeur safran
        final cup = Path()
          ..moveTo(w * .2, h * .42)
          ..lineTo(w * .7, h * .42)
          ..lineTo(w * .64, h * .74)
          ..quadraticBezierTo(w * .45, h * .8, w * .26, h * .74)
          ..close();
        canvas.drawPath(cup, pen);
        canvas.drawArc(Rect.fromLTWH(w * .62, h * .48, w * .2, h * .16), -math.pi / 2, math.pi, false, pen);
        canvas.drawLine(Offset(w * .12, h * .86), Offset(w * .82, h * .86), pen);
        final steam = Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = pen.strokeWidth
          ..strokeCap = StrokeCap.round;
        for (final x in [.36, .5]) {
          canvas.drawPath(
            Path()
              ..moveTo(w * x, h * .34)
              ..quadraticBezierTo(w * (x - .06), h * .26, w * x, h * .2)
              ..quadraticBezierTo(w * (x + .06), h * .14, w * x, h * .08),
            steam,
          );
        }
      case EmptyArt.notebook:
        // Carnet à spirale, lignes, coin safran
        final r = RRect.fromLTRBR(w * .22, h * .1, w * .8, h * .9, Radius.circular(w * .06));
        canvas.drawRRect(r, pen);
        for (var i = 0; i < 4; i++) {
          canvas.drawLine(Offset(w * .36, h * (.32 + i * .14)), Offset(w * .7, h * (.32 + i * .14)), pen..color = ink.withValues(alpha: i == 0 ? 1 : .55));
        }
        pen.color = ink;
        for (var i = 0; i < 5; i++) {
          canvas.drawCircle(Offset(w * .22, h * (.2 + i * .15)), w * .03, dot);
        }
      case EmptyArt.register:
        // Caisse enregistreuse et ticket
        canvas.drawRRect(RRect.fromLTRBR(w * .14, h * .46, w * .86, h * .86, Radius.circular(w * .05)), pen);
        canvas.drawRRect(RRect.fromLTRBR(w * .26, h * .24, w * .74, h * .46, Radius.circular(w * .03)), pen);
        canvas.drawLine(Offset(w * .34, h * .1), Offset(w * .34, h * .24), pen);
        canvas.drawLine(Offset(w * .34, h * .1), Offset(w * .58, h * .1), pen);
        canvas.drawLine(Offset(w * .58, h * .1), Offset(w * .58, h * .24), pen);
        for (var i = 0; i < 3; i++) {
          for (var j = 0; j < 2; j++) {
            canvas.drawCircle(Offset(w * (.32 + i * .18), h * (.6 + j * .12)), w * .028, i == 2 && j == 1 ? dot : (Paint()..color = ink));
          }
        }
    }
  }

  @override
  bool shouldRepaint(_ArtPainter old) => old.art != art || old.ink != ink;
}

// ---------------------------------------------------------------------------------------------
// Squelettes de chargement
// ---------------------------------------------------------------------------------------------

/// Reflet chaud qui passe sur les squelettes ; immobile si les animations sont réduites.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});

  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Motion.reduced(context) ? _c.stop() : _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (rect) => LinearGradient(begin: Alignment(-1.5 + 3 * _c.value, 0), end: Alignment(-0.5 + 3 * _c.value, 0), colors: [p.border, p.surfaceAlt, p.border]).createShader(rect),
        child: child,
      ),
      child: widget.child,
    );
  }
}

class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, this.width, this.height = 14, this.radius = Radii.field});

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(color: Palette.current.border, borderRadius: BorderRadius.circular(radius)),
  );
}

/// Page en cours de chargement : en-tête et cartes en squelette, au lieu d'un rond qui tourne sur une page vide.
class PageSkeleton extends StatelessWidget {
  const PageSkeleton({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: tr('Chargement…'),
    child: LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= Breakpoints.desktop - 200 ? 4 : (box.maxWidth >= Breakpoints.tablet ? 2 : 1);
        final side = box.maxWidth > Breakpoints.content + 32 ? (box.maxWidth - Breakpoints.content) / 2 : Space.m;
        Widget card(double h) => Container(
          height: h,
          decoration: BoxDecoration(
            color: Palette.current.surface,
            borderRadius: BorderRadius.circular(Radii.card),
            border: Border.all(color: Palette.current.border),
          ),
          padding: const EdgeInsets.all(Space.m),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonBox(width: 90, height: 12),
              SizedBox(height: Space.s),
              SkeletonBox(width: 150, height: 28),
              Spacer(),
              SkeletonBox(height: 10),
            ],
          ),
        );
        return Shimmer(
          child: ListView(
            // Posé dans une page qui défile (accueil) : la hauteur n'est pas bornée, la liste prend la sienne
            shrinkWrap: !box.hasBoundedHeight,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(side, Space.l, side, Space.l),
            children: [
              const SkeletonBox(width: 220, height: 28),
              const SizedBox(height: Space.xs),
              const SkeletonBox(width: 160, height: 14),
              const SizedBox(height: Space.l),
              Wrap(
                spacing: Space.m,
                runSpacing: Space.m,
                children: [for (var i = 0; i < cols; i++) SizedBox(width: (box.maxWidth - 2 * side - (cols - 1) * Space.m) / cols, child: card(132))],
              ),
              const SizedBox(height: Space.m),
              card(220),
            ],
          ),
        );
      },
    ),
  );
}

// ---------------------------------------------------------------------------------------------
// En-tête de page
// ---------------------------------------------------------------------------------------------

/// En-tête de page : titre, une phrase d'aide si nécessaire, l'action principale à droite (dessous sur téléphone).
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.actions = const [], this.crumbs = const [], this.pills});

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final List<String> crumbs;

  /// Les vues de la page (Analyses), en attendant leur passage dans le menu.
  final HeroPills? pills;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= Breakpoints.tablet;
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (crumbs.isNotEmpty) Text(crumbs.join('  ›  '), style: TypeScale.small),
        Semantics(header: true, child: Text(title, style: TypeScale.h1)),
        if (subtitle != null) ...[
          const SizedBox(height: Space.xxs),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Text(subtitle!, style: TypeScale.body.copyWith(color: Palette.current.inkSecondary)),
          ),
        ],
      ],
    );
    final buttons = Wrap(spacing: Space.xs, runSpacing: Space.xs, children: actions);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: texts),
                if (actions.isNotEmpty) ...[const SizedBox(width: Space.l), buttons],
              ],
            )
          else ...[
            texts,
            if (actions.isNotEmpty) ...[const SizedBox(height: Space.m), buttons],
          ],
          if (pills != null) ...[const SizedBox(height: Space.m), pills!],
        ],
      ),
    );
  }
}

/// Grosse tuile iconée (raccourci, action principale).
class ActionTile extends StatelessWidget {
  const ActionTile({super.key, required this.icon, required this.label, this.sub, required this.onTap, this.color, this.highlight = false});

  final IconData icon;
  final String label;
  final String? sub;
  final VoidCallback? onTap;
  final Color? color;

  /// Mise en valeur (fond safran doux).
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final c = color ?? (p.isDark ? p.primary : p.primary);
    return Surface(
      onTap: onTap,
      color: highlight ? p.accentSoft : null,
      border: highlight ? p.accent.withValues(alpha: 0.5) : null,
      padding: const EdgeInsets.all(Space.m),
      semanticLabel: label,
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: highlight ? p.accent.withValues(alpha: 0.28) : c.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(Radii.field + 4)),
            child: Icon(icon, size: 24, color: highlight ? p.accentInk : c),
          ),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TypeScale.h3.copyWith(fontSize: 15), maxLines: 2, overflow: TextOverflow.ellipsis),
                if (sub != null) Text(sub!, style: TypeScale.small, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Avatar à initiales, couleur stable selon le nom.
class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar(this.name, {super.key, this.size = 36});

  final String name;
  final double size;

  static String initials(String name) {
    final clean = name.replaceAll(RegExp(r'\(.*?\)'), ' ').trim();
    final parts = clean.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return (parts.length == 1 ? parts.first.characters.take(2).toString() : '${parts.first.characters.first}${parts.last.characters.first}').toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final hues = [p.primary, p.terracotta, p.success, p.accent, p.primaryHover];
    final c = hues[name.codeUnits.fold<int>(0, (a, b) => a + b) % hues.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.withValues(alpha: p.isDark ? 0.3 : 0.16),
        shape: BoxShape.circle,
      ),
      child: Text(
        initials(name),
        style: TypeScale.plex(size * 0.38, weight: FontWeight.w600).copyWith(color: p.isDark ? p.ink : c, height: 1),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Validation animée
// ---------------------------------------------------------------------------------------------

/// Coche animée au centre de l'écran (service validé, commande envoyée), puis message en bas.
Future<void> showSuccess(BuildContext context, String message) async {
  HapticFeedback.mediumImpact();
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay != null && !Motion.reduced(context)) {
    final entry = OverlayEntry(
      builder: (_) => const IgnorePointer(child: Center(child: _SuccessCheck())),
    );
    overlay.insert(entry);
    Future.delayed(const Duration(milliseconds: 900), entry.remove);
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(Symbols.check_circle_rounded, color: Palette.current.isDark ? Palette.current.success : const Color(0xFF7FD6B1), size: 20),
            const SizedBox(width: Space.xs),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
}

class _SuccessCheck extends StatefulWidget {
  const _SuccessCheck();

  @override
  State<_SuccessCheck> createState() => _SuccessCheckState();
}

class _SuccessCheckState extends State<_SuccessCheck> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 820))..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) {
      final t = _c.value;
      final scale = Curves.easeOutBack.transform((t * 1.6).clamp(0, 1));
      final fade = t < 0.75 ? 1.0 : (1 - (t - 0.75) / 0.25);
      return Opacity(
        opacity: fade.clamp(0, 1),
        child: Transform.scale(
          scale: 0.6 + 0.4 * scale,
          child: Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(color: Palette.current.success, shape: BoxShape.circle, boxShadow: Shadows.lg),
            child: CustomPaint(painter: _CheckPainter(((t - 0.15) / 0.45).clamp(0, 1))),
          ),
        ),
      );
    },
  );
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size s) {
    final path = Path()
      ..moveTo(s.width * .28, s.height * .52)
      ..lineTo(s.width * .44, s.height * .67)
      ..lineTo(s.width * .73, s.height * .37);
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * progress),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.progress != progress;
}

/// Petit rebond quand la valeur change (compteur du comptage des ventes).
class Bump extends StatefulWidget {
  const Bump({super.key, required this.value, required this.child});

  final Object value;
  final Widget child;

  @override
  State<Bump> createState() => _BumpState();
}

class _BumpState extends State<Bump> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));

  @override
  void didUpdateWidget(Bump old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !Motion.reduced(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) => Transform.scale(scale: 1 + 0.22 * math.sin(_c.value * math.pi), child: child),
    child: widget.child,
  );
}

/// Sélecteur de période (jour, semaine ou mois) : centré sous le titre de la page, avec des flèches
/// légendées, la période en gros et un retour rapide à la période en cours.
class PeriodSwitcher extends StatelessWidget {
  const PeriodSwitcher({
    super.key,
    required this.label,
    required this.onPrev,
    required this.onNext,
    this.current = false,
    this.currentLabel,
    this.onCurrent,
    this.backLabel,
    this.prevLabel,
    this.nextLabel,
    this.onTapLabel,
  });

  final String label;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  /// La période affichée est celle en cours (badge « Aujourd'hui », « Cette semaine »…).
  final bool current;
  final String? currentLabel;

  /// Revenir à la période en cours (bouton affiché quand on n'y est pas).
  final VoidCallback? onCurrent;
  final String? backLabel;
  final String? prevLabel;
  final String? nextLabel;

  /// Toucher la période (choisir une date, un mois…).
  final VoidCallback? onTapLabel;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    Widget arrow(IconData icon, String? text, VoidCallback? onTap, {bool after = false}) {
      final style = TextButton.styleFrom(
        foregroundColor: p.primary,
        disabledForegroundColor: p.inkMuted.withValues(alpha: 0.5),
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.symmetric(horizontal: wide && text != null ? 14 : 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.pill)),
        textStyle: TypeScale.plex(14, weight: FontWeight.w600),
      );
      final ic = Icon(icon, size: 22);
      if (!wide || text == null) return TextButton(onPressed: onTap, style: style, child: ic);
      return TextButton(
        onPressed: onTap,
        style: style,
        child: Row(mainAxisSize: MainAxisSize.min, children: after ? [Text(text), const SizedBox(width: 4), ic] : [ic, const SizedBox(width: 4), Text(text)]),
      );
    }

    final middle = InkWell(
      borderRadius: BorderRadius.circular(Radii.field),
      onTap: onTapLabel,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TypeScale.h3.copyWith(fontSize: 17, color: p.ink),
                  ),
                ),
                if (onTapLabel != null) ...[const SizedBox(width: 6), Icon(Symbols.calendar_month_rounded, size: 18, color: p.inkSecondary)],
              ],
            ),
            if (current && currentLabel != null)
              Text(
                currentLabel!,
                style: TypeScale.small.copyWith(color: p.successInk, fontWeight: FontWeight.w600),
              )
            else if (!current && onCurrent != null && backLabel != null)
              GestureDetector(
                onTap: onCurrent,
                child: Text(
                  backLabel!,
                  style: TypeScale.small.copyWith(color: p.primary, fontWeight: FontWeight.w600, decoration: TextDecoration.underline),
                ),
              ),
          ],
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(top: Space.s, bottom: Space.xs),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: p.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Radii.pill),
                side: BorderSide(color: p.border),
              ),
              shadows: Shadows.sm,
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  arrow(Symbols.chevron_left_rounded, prevLabel, onPrev),
                  Expanded(child: Center(child: middle)),
                  arrow(Symbols.chevron_right_rounded, nextLabel, onNext, after: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
