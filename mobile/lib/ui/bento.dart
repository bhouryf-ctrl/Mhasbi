import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import 'kit.dart';
import 'tokens.dart';

/// Grille « bento » commune aux tableaux de bord des espaces : 12 colonnes sur ordinateur, 2 sur tablette,
/// 1 sur téléphone ; tuiles de même hauteur sur une ligne, entrée en scène décalée, cartes de section.

/// Une tuile de la grille : identifiant, largeur sur 12 colonnes, contenu.
typedef BentoTile = ({String id, int span, Widget child});

/// Nombre de colonnes de la grille pour la largeur de l'écran.
int bentoColumns(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  return width >= 1100 ? 12 : (width >= 640 ? 2 : 1);
}

/// Range les tuiles sur 12 colonnes (ordinateur), 2 (tablette) ou 1 (téléphone) ;
/// les tuiles d'une même ligne prennent la même hauteur.
class Bento extends StatelessWidget {
  const Bento({super.key, required this.columns, required this.tiles});

  final int columns;
  final List<BentoTile> tiles;

  @override
  Widget build(BuildContext context) {
    const gap = Space.m;
    final rows = <List<BentoTile>>[];
    var used = 0;
    for (final t in tiles) {
      final span = columns == 12 ? t.span : (columns == 2 ? (t.span >= 8 ? 2 : 1) : 1);
      if (rows.isEmpty || used + span > columns) {
        rows.add([]);
        used = 0;
      }
      rows.last.add((id: t.id, span: span, child: t.child));
      used += span;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, r) in rows.indexed) ...[
          if (i > 0) const SizedBox(height: gap),
          if (columns == 1) r.single.child else EqualRow(columns: columns, gap: gap, spans: [for (final t in r) t.span], children: [for (final t in r) t.child]),
        ],
      ],
    );
  }
}

/// Rangée de tuiles de même hauteur : chaque tuile est mesurée librement, puis toutes reprennent
/// la hauteur de la plus grande (sans passer par les hauteurs « intrinsèques », que les graphiques ne savent pas donner).
class EqualRow extends MultiChildRenderObjectWidget {
  const EqualRow({super.key, required this.columns, required this.gap, required this.spans, required super.children});

  final int columns;
  final double gap;
  final List<int> spans;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderEqualRow(columns, gap, spans, Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, RenderEqualRow renderObject) => renderObject
    ..columns = columns
    ..gap = gap
    ..spans = spans
    ..direction = Directionality.of(context);
}

class EqualRowData extends ContainerBoxParentData<RenderBox> {}

class RenderEqualRow extends RenderBox with ContainerRenderObjectMixin<RenderBox, EqualRowData>, RenderBoxContainerDefaultsMixin<RenderBox, EqualRowData> {
  RenderEqualRow(this._columns, this._gap, this._spans, this._direction);

  int _columns;
  set columns(int v) {
    _columns = v;
    markNeedsLayout();
  }

  double _gap;
  set gap(double v) {
    _gap = v;
    markNeedsLayout();
  }

  List<int> _spans;
  set spans(List<int> v) {
    _spans = v;
    markNeedsLayout();
  }

  TextDirection _direction;
  set direction(TextDirection v) {
    _direction = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! EqualRowData) child.parentData = EqualRowData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final unit = (width - _gap * (_columns - 1)) / _columns;
    final kids = <RenderBox>[];
    var c = firstChild;
    while (c != null) {
      kids.add(c);
      c = (c.parentData as EqualRowData).nextSibling;
    }
    double w(int i) => unit * _spans[i] + _gap * (_spans[i] - 1);
    var tallest = 0.0;
    for (final (i, k) in kids.indexed) {
      k.layout(BoxConstraints(minWidth: w(i), maxWidth: w(i)), parentUsesSize: true);
      tallest = math.max(tallest, k.size.height);
    }
    var x = 0.0;
    for (final (i, k) in kids.indexed) {
      k.layout(BoxConstraints.tightFor(width: w(i), height: tallest), parentUsesSize: true);
      final dx = _direction == TextDirection.rtl ? width - x - w(i) : x;
      (k.parentData as EqualRowData).offset = Offset(dx, 0);
      x += w(i) + _gap;
    }
    size = constraints.constrain(Size(width, tallest));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}

/// Entrée en scène : fondu, légère montée et mise à l'échelle, décalée de 45 ms par bloc (moins de 900 ms en tout).
class Enter extends StatelessWidget {
  const Enter({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    final delay = math.min(index, 10) * 45;
    final total = delay + 420;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      builder: (context, v, child) {
        final t = Motion.curve.transform(((v * total - delay) / 420).clamp(0, 1).toDouble());
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 14 * (1 - t)),
            child: Transform.scale(scale: 0.985 + 0.015 * t, child: child),
          ),
        );
      },
      child: child,
    );
  }
}

/// État vide positif : une icône menthe, un titre, une phrase.
class BentoPositive extends StatelessWidget {
  const BentoPositive({super.key, required this.icon, required this.title, required this.text});

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Container(
      padding: const EdgeInsets.all(Space.s),
      decoration: BoxDecoration(color: p.successSoft, borderRadius: BorderRadius.circular(Radii.card - 4)),
      child: Row(
        children: [
          Icon(icon, color: p.successInk, size: 28),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TypeScale.plex(15, weight: FontWeight.w700).copyWith(color: p.successInk),
                ),
                Text(text, style: TypeScale.small.copyWith(color: p.ink)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Carte de section : titre, élément à droite, contenu ; cliquable si [onTap].
class BentoPanel extends StatelessWidget {
  const BentoPanel({super.key, required this.title, required this.child, this.trailing, this.icon, this.onTap});

  final String title;
  final Widget child;
  final Widget? trailing;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Surface(
      onTap: onTap,
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(Radii.field)),
                  child: Icon(icon, size: 17, color: p.accentInk),
                ),
                const SizedBox(width: Space.xs),
              ],
              Expanded(
                child: Semantics(header: true, child: Text(title, style: TypeScale.h3)),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: Space.s),
          child,
        ],
      ),
    );
  }
}

class BentoCount extends StatelessWidget {
  const BentoCount(this.n, {super.key});

  final int n;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: p.terracottaSoft, borderRadius: BorderRadius.circular(Radii.pill)),
      child: Text(
        ltr('$n'),
        style: TypeScale.plex(12, weight: FontWeight.w700).copyWith(color: p.terracottaInk),
      ),
    );
  }
}

/// En-tête d'un espace (RH, Réservations, Configuration) : bandeau bleu nuit, lueur de la couleur de l'espace,
/// titre, phrase tirée des chiffres et pastilles d'actions rapides.
class SpaceHero extends StatelessWidget {
  const SpaceHero({super.key, required this.icon, required this.title, required this.sentence, this.glow, this.actions = const [], this.side});

  final IconData icon;
  final String title;
  final String sentence;
  final Color? glow;
  final List<(IconData, String, VoidCallback)> actions;

  /// Élément à droite (anneau, gros chiffre).
  final Widget? side;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final light = (glow ?? p.accent).withValues(alpha: 0.38);
    const onHero = Color(0xFFFFFFFF), onHeroSoft = Color(0xD9FFFFFF);
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(icon, size: 22, color: glow ?? p.accent),
            const SizedBox(width: Space.xs),
            Flexible(
              child: Semantics(
                header: true,
                child: Text(title, style: TypeScale.bricolage(narrow ? 24 : 32, weight: 700).copyWith(color: onHero, letterSpacing: -0.4)),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.xs),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Text(sentence, style: TypeScale.plex(narrow ? 14 : 16).copyWith(color: onHeroSoft, height: 1.4)),
        ),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: Space.m),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final (i, a) in actions.indexed)
                Material(
                  color: i == 0 ? (glow ?? p.accent) : const Color(0x1FFFFFFF),
                  shape: StadiumBorder(side: BorderSide(color: i == 0 ? (glow ?? p.accent) : const Color(0x40FFFFFF))),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: a.$3,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(a.$1, size: 18, color: i == 0 ? const Color(0xFF1F1B16) : onHero),
                          const SizedBox(width: 6),
                          Text(
                            a.$2,
                            style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: i == 0 ? const Color(0xFF1F1B16) : onHero),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.hero),
      child: DecoratedBox(
        decoration: BoxDecoration(color: p.hero, boxShadow: Shadows.lg),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(center: const AlignmentDirectional(0.95, -1.2).resolve(Directionality.of(context)), radius: 1.3, colors: [light, light.withValues(alpha: 0)]),
          ),
          child: Padding(
            padding: EdgeInsets.all(narrow ? Space.m : Space.l + 4),
            child: side == null || narrow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      texts,
                      if (side != null) ...[const SizedBox(height: Space.m), Center(child: side)],
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: texts),
                      const SizedBox(width: Space.l),
                      side!,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Chiffre clé d'une tuile : libellé, gros nombre, note ; cliquable.
class BentoStat extends StatelessWidget {
  const BentoStat({super.key, required this.icon, required this.label, required this.value, this.note, this.onTap, this.alert = false, this.tone});

  final IconData icon;
  final String label;
  final String value;
  final String? note;
  final VoidCallback? onTap;
  final bool alert;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final c = tone ?? (alert ? p.terracotta : p.accentInk);
    return Surface(
      onTap: onTap,
      semanticLabel: '$label : $value${note == null ? '' : ', $note'}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(Radii.field)),
                child: Icon(icon, size: 17, color: c),
              ),
              const SizedBox(width: Space.xs),
              Expanded(
                child: Text(label.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TypeScale.label),
              ),
            ],
          ),
          const SizedBox(height: Space.s),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(value, style: TypeScale.bricolage(34, weight: 700).copyWith(color: alert ? p.terracottaInk : null, letterSpacing: -0.5)),
          ),
          if (note != null) Text(note!, style: TypeScale.small),
        ],
      ),
    );
  }
}

/// Mise en page commune d'un tableau de bord d'espace : en-tête puis grille, centrés sur 1280 px.
class SpaceBoard extends StatelessWidget {
  const SpaceBoard({super.key, required this.hero, required this.tiles, this.top});

  final Widget hero;

  /// Bloc pleine largeur sous l'en-tête, hors de la grille (sa hauteur ne se calcule pas d'avance).
  final Widget? top;
  final List<BentoTile> tiles;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    var i = 0;
    return ListView(
      padding: EdgeInsets.fromLTRB(wide ? Space.l : Space.m, wide ? Space.l : Space.s, wide ? Space.l : Space.m, Space.xl),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1280),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Enter(index: i++, child: hero),
                const SizedBox(height: Space.m),
                if (top != null) ...[top!, const SizedBox(height: Space.m)],
                Bento(
                  columns: bentoColumns(context),
                  tiles: [for (final t in tiles) (id: t.id, span: t.span, child: Enter(index: i++, child: t.child))],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
