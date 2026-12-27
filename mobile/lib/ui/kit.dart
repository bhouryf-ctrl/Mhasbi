import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import 'band.dart';
import 'layout.dart';
import 'toast.dart';
import 'tokens.dart';
import 'trend.dart';

/// Composants du design system de Mhasbi (cartes de chiffres, montants, motif zellige, états vides,
/// squelettes de chargement, survols, animations). Toutes les valeurs viennent de tokens.dart.

// ---------------------------------------------------------------------------------------------
// Montants
// ---------------------------------------------------------------------------------------------

/// « 7 348,639 DT » : le nombre en grand (Bricolage, chiffres tabulaires), « DT » plus petit et plus léger.
class Amount extends StatelessWidget {
  const Amount(this.millimes, {super.key, this.size = 40, this.color, this.sign = false, this.whole = false, this.unitColor});

  /// Couleur de « DT » sur un fond de couleur.
  final Color? unitColor;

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
              style: TypeScale.plex(size * 0.42).copyWith(color: unitColor ?? p.inkSecondary),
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
  const MainAmount(this.millimes, {super.key, this.color, this.unitColor});

  final Color? unitColor;

  final int millimes;
  final Color? color;

  @override
  Widget build(BuildContext context) => CountUp(
    value: millimes,
    builder: (_, v) => Amount(v.round(), size: TypeScale.display.fontSize!, color: color, unitColor: unitColor),
  );
}

/// Un nombre et son unité : « DT » plus petit et discret.
class FigureText extends StatelessWidget {
  const FigureText(this.value, {super.key, this.color, this.size = 24});

  final String value;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final unit = value.endsWith(' $currency');
    final style = size == 24 ? TypeScale.kpi : TypeScale.bricolage(size);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: unit ? value.substring(0, value.length - currency.length - 1) : value,
            style: style.copyWith(color: color ?? p.ink),
          ),
          if (unit)
            TextSpan(
              text: ' $currency',
              style: TypeScale.plex(size * 0.5).copyWith(color: p.inkSecondary),
            ),
        ],
      ),
    );
  }
}

/// Rang d'un chiffre clé dans sa rangée : il donne la couleur de sa pastille d'icône.
class HueScope extends InheritedWidget {
  const HueScope({super.key, required this.index, required super.child});

  final int index;

  static int of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<HueScope>()?.index ?? 0;

  @override
  bool updateShouldNotify(HueScope old) => old.index != index;
}

/// Pastille ronde et colorée d'un chiffre clé.
class IconDisc extends StatelessWidget {
  const IconDisc(this.icon, {super.key, this.size = 44, this.index});

  final IconData icon;
  final double size;
  final int? index;

  /// Fond d'une carte de chiffre : la couleur de son rang, très diluée.
  static Color tint(int index) {
    final p = Palette.current;
    return Color.alphaBlend(_hues[index % _hues.length].withValues(alpha: p.isDark ? .16 : .11), p.surface);
  }

  /// Dans l'ordre des graphiques.
  static const _hues = [Color(0xFF2F56B5), Color(0xFFB87A00), Color(0xFFB0365F), Color(0xFF1F7D5B), Color(0xFF7A5BC7), Color(0xFFB0561D)];

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final hue = _hues[(index ?? HueScope.of(context)) % _hues.length];
    final ink = p.isDark ? Color.lerp(hue, Colors.white, .45)! : hue;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: p.isDark ? ink.withValues(alpha: .2) : hue),
        child: Icon(icon, size: size * .52, fill: 1, color: p.isDark ? ink : Colors.white),
      ),
    );
  }
}

/// Chiffre d'une page ou d'une bande d'indicateurs : libellé, valeur, précision, sans cadre.
/// Un filet au début le sépare du chiffre d'avant ; choisi comme filtre, le filet devient bleu nuit.
class FigureBlock extends StatelessWidget {
  const FigureBlock({
    super.key,
    required this.label,
    this.amount,
    this.value,
    this.note,
    this.color,
    this.onTap,
    this.selected = false,
    this.rule = false,
    this.trailing,
    this.child,
    this.noteColor,
    this.icon,
  });

  /// Dessin dans une pastille de couleur, devant le chiffre.
  final IconData? icon;

  final String label;
  final int? amount;
  final String? value;
  final String? note;
  final Color? color;
  final Color? noteColor;
  final VoidCallback? onTap;
  final bool selected;

  /// Filet au début du bloc (bande d'indicateurs).
  final bool rule;
  final Widget? trailing;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final money = amount == null && (value?.endsWith(' $currency') ?? false);
    final Widget figure = amount != null
        ? CountUp(
            value: amount!,
            builder: (_, v) => Amount(v.round(), size: 24, color: color),
          )
        : (money
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: FigureText(value!, color: color),
                )
              : FigureText(value ?? '—', color: color));
    Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: icon != null && TypeScale.phone ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            if (icon != null && TypeScale.phone) ...[IconDisc(icon!, size: 30), const SizedBox(width: Space.xs)],
            Expanded(
              child: Text(
                label,
                style: TypeScale.table.copyWith(color: selected ? p.ink : p.inkSecondary, fontWeight: selected ? FontWeight.w600 : null),
              ),
            ),
            ?trailing,
          ],
        ),
        const SizedBox(height: Space.xxs),
        figure,
        if (note != null) ...[const SizedBox(height: Space.xxs), Text(note!, style: TypeScale.small.copyWith(color: noteColor))],
        if (child != null) ...[const SizedBox(height: Space.xs), child!],
      ],
    );
    if (icon != null && !TypeScale.phone) {
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconDisc(icon!),
          const SizedBox(width: Space.s),
          Expanded(child: content),
        ],
      );
    }
    if (rule && FigureEdge.of(context)) {
      content = Padding(
        padding: const EdgeInsetsDirectional.only(end: Space.xs, top: Space.xxs, bottom: Space.xxs),
        child: content,
      );
    } else if (rule) {
      content = Container(
        padding: const EdgeInsetsDirectional.only(start: Space.m, end: Space.xs, top: Space.xxs, bottom: Space.xxs),
        decoration: BoxDecoration(
          border: BorderDirectional(
            start: BorderSide(color: selected ? p.primary : p.border, width: selected ? 2 : 1),
          ),
        ),
        child: content,
      );
    }
    return Semantics(
      button: onTap != null,
      selected: onTap != null && selected,
      child: onTap == null ? content : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(Radii.field), child: content),
    );
  }
}

/// Première colonne d'une bande d'indicateurs : sans filet, le chiffre s'aligne sur le titre de la page.
class FigureEdge extends InheritedWidget {
  const FigureEdge({super.key, required this.first, required super.child});

  final bool first;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<FigureEdge>()?.first ?? false;

  @override
  bool updateShouldNotify(FigureEdge oldWidget) => first != oldWidget.first;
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

/// Zone de contenu. Simple : un filet au-dessus, sans cadre. Cliquable, colorée ou mise en avant : un cadre fin.
/// Couleur d'un bloc : pâle, jaune (l'argent) ou rose (les achats, ce qui attend).
enum BlockTone { plain, sun, rose }

/// Carte posée sur la page. Dans une autre carte, elle ne se redessine pas : un filet suffit.
class CardBox extends StatelessWidget {
  const CardBox({super.key, required this.child, this.padding = const EdgeInsets.all(Space.m), this.tone = BlockTone.plain, this.onTap, this.rule = true, this.selected = false, this.color});

  /// Remplace la couleur du ton.
  final Color? color;

  /// Choisie comme filtre : contour bleu nuit.
  final bool selected;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final BlockTone tone;
  final VoidCallback? onTap;

  /// Filet au-dessus quand le bloc est déjà dans une carte.
  final bool rule;

  /// Déjà dans une carte, une feuille ou une fenêtre.
  static bool inside(BuildContext context) =>
      context.getInheritedWidgetOfExactType<InCard>() != null || context.findAncestorWidgetOfExactType<Dialog>() != null || context.findAncestorWidgetOfExactType<BottomSheet>() != null;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    if (inside(context)) {
      final inner = padding.resolve(Directionality.of(context));
      final flat = Container(
        width: double.infinity,
        padding: EdgeInsets.only(top: rule ? inner.top : 0, bottom: inner.bottom),
        decoration: rule
            ? BoxDecoration(
                border: Border(top: BorderSide(color: p.border)),
              )
            : null,
        child: child,
      );
      return onTap == null ? flat : InkWell(onTap: onTap, child: flat);
    }
    final (back, line) = switch (tone) {
      BlockTone.plain => (p.surface, p.border),
      BlockTone.sun => (p.sun, p.sunLine),
      BlockTone.rose => (p.rose, p.roseLine),
    };
    return InCard(
      child: Material(
        color: color ?? back,
        elevation: p.isDark ? 0 : Shadows.card,
        shadowColor: p.shadow.withValues(alpha: 0.28),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.card),
          side: BorderSide(color: selected ? p.primary : line, width: selected ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: DividerTheme(
          data: DividerTheme.of(context).copyWith(color: line),
          child: InkWell(
            onTap: onTap,
            child: Container(width: double.infinity, padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Repère posé par une carte pour ce qu'elle contient.
class InCard extends InheritedWidget {
  const InCard({super.key, required super.child});

  @override
  bool updateShouldNotify(InCard old) => false;
}

class Surface extends StatelessWidget {
  const Surface({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(Space.m), this.color, this.border, this.radius = Radii.card, this.framed = false, this.semanticLabel});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? border;
  final double radius;

  /// Garde le cadre même sans action (choix, aperçu).
  final bool framed;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final open = onTap == null && color == null && border == null && !framed;
    if (open) {
      // Deux blocs de suite ne se touchent pas
      final gap = CardBox.inside(context) ? 0.0 : Space.s;
      return Semantics(
        label: semanticLabel,
        child: Padding(
          padding: EdgeInsets.only(bottom: gap),
          child: CardBox(padding: padding, child: child),
        ),
      );
    }
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(color: border ?? p.border),
    );
    return Semantics(
      button: onTap != null,
      label: semanticLabel,
      child: Material(
        color: color ?? p.surface,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InCard(
          child: InkWell(
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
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
      icon: percent == 0 ? Trend.flat : (up ? Trend.up : Trend.down),
      dense: true,
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Mini-courbe et carte de chiffre (KPI)
// ---------------------------------------------------------------------------------------------

/// Mini-courbe sur quelques jours (aire dégradée sous la ligne, dernier point marqué).
class Sparkline extends StatelessWidget {
  const Sparkline(this.values, {super.key, this.color, this.height = 36, this.area = true});

  final List<num> values;
  final Color? color;
  final double height;

  /// Teinte sous la ligne.
  final bool area;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: CustomPaint(painter: _SparkPainter(values, area, color ?? Palette.current.primary, Directionality.of(context) == TextDirection.rtl)),
  );
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.fill, this.color, this.rtl);

  final List<num> values;
  final bool fill;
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
    if (fill) {
      canvas.drawPath(
        area,
        Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0)]).createShader(Offset.zero & size),
      );
    }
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

/// Chiffre clé avec sa variation et sa petite courbe.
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

  /// Lignes courtes sous le chiffre.
  final List<String> items;

  /// Couleur du chiffre quand il signale quelque chose (retard, à vérifier).
  final Color? tone;

  @override
  Widget build(BuildContext context) => FigureBlock(
    rule: true,
    icon: icon,
    label: label,
    amount: money ? value.round() : null,
    value: money ? null : ltr('${value.round()}'),
    color: tone,
    note: note,
    onTap: onTap,
    trailing: delta == null ? null : DeltaPill(delta!, upIsGood: upIsGood),
    child: items.isEmpty && (spark?.length ?? 0) < 2
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final i in items.take(3)) Text(i, maxLines: 1, overflow: TextOverflow.ellipsis, style: TypeScale.small),
              if ((spark?.length ?? 0) > 1) Sparkline(spark!, height: 32),
            ],
          ),
  );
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
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: Space.m, vertical: compact ? Space.m : Space.xl),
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
            if (action != null && onAction != null) ...[const SizedBox(height: Space.m), FilledButton.icon(onPressed: onAction, icon: const Icon(Symbols.add_rounded, size: 20), label: Text(action!))],
          ],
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
          decoration: BoxDecoration(color: Palette.current.surface, borderRadius: BorderRadius.circular(Radii.card)),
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
class PageHeader extends StatelessWidget implements BandHeader {
  const PageHeader({super.key, required this.title, this.subtitle, this.actions = const [], this.section = false});

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  /// Sous une page qui a déjà son titre : taille de section.
  final bool section;

  @override
  Widget? band(BuildContext context) => section ? null : PageBand(title: title, sub: subtitle, others: actions);

  @override
  Widget? get below => null;

  @override
  Widget build(BuildContext context) {
    // Trois boutons à côté du titre ne tiennent que sur un écran large.
    final wide = MediaQuery.sizeOf(context).width >= (actions.length > 2 ? 960 : Breakpoints.tablet);
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(header: true, child: Text(title, style: TypeScale.h2)),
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
        ],
      ),
    );
  }
}

/// Action secondaire : icône, libellé, précision, dans un cadre fin.
class ActionTile extends StatelessWidget {
  const ActionTile({super.key, required this.icon, required this.label, this.sub, required this.onTap, this.color, this.highlight = false});

  final IconData icon;
  final String label;
  final String? sub;
  final VoidCallback? onTap;
  final Color? color;

  /// Action la plus attendue : libellé en gras.
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Surface(
      framed: true,
      onTap: onTap,
      radius: Radii.field,
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
      semanticLabel: label,
      child: Row(
        children: [
          Icon(icon, size: 24, color: color ?? (p.isDark ? p.ink : p.primary)),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TypeScale.table.copyWith(fontWeight: highlight ? FontWeight.w600 : FontWeight.w500),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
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

/// Coche animée au centre de l'écran (service validé, commande envoyée), puis message sous le bandeau.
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
  Toast.show(context, message);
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
    final strong = p.isDark ? p.ink : p.primary;
    Widget arrow(IconData icon, String? text, VoidCallback? onTap) => IconButton(onPressed: onTap, tooltip: text, color: strong, icon: Icon(icon, size: 24));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.xs,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              arrow(Symbols.chevron_left_rounded, prevLabel, onPrev),
              Flexible(
                child: InkWell(
                  borderRadius: BorderRadius.circular(Radii.field),
                  onTap: onTapLabel,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: Text(label, style: TypeScale.h3)),
                        if (onTapLabel != null) ...[const SizedBox(width: Space.xs), Icon(Symbols.calendar_month_rounded, size: 20, color: p.inkSecondary)],
                      ],
                    ),
                  ),
                ),
              ),
              arrow(Symbols.chevron_right_rounded, nextLabel, onNext),
            ],
          ),
          if (current && currentLabel != null)
            Text(currentLabel!, style: TypeScale.small)
          else if (!current && onCurrent != null && backLabel != null)
            TextButton(onPressed: onCurrent, child: Text(backLabel!)),
        ],
      ),
    );
  }
}
