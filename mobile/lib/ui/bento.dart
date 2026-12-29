import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import 'band.dart';
import 'kit.dart';
import 'layout.dart';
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
    final gap = columns == 12 ? 18.0 : 14.0;
    // Téléphone : les chiffres vont par deux, le reste prend toute la largeur
    final phone = columns == 1;
    final cols = phone ? 2 : columns;
    bool stat(Widget w) => w is BentoStat || w is HuedStat || (w is Enter && stat(w.child));
    final rows = <List<BentoTile>>[];
    var used = 0;
    for (final t in tiles) {
      final span = phone ? (stat(t.child) ? 1 : 2) : (columns == 12 ? t.span : (t.span >= 8 ? 2 : 1));
      if (rows.isEmpty || used + span > cols) {
        rows.add([]);
        used = 0;
      }
      rows.last.add((id: t.id, span: span, child: t.child));
      used += span;
    }
    // Une rangée incomplète : sa dernière tuile prend la place qui reste, sauf une bande de chiffres
    for (final r in rows) {
      final free = cols - r.fold<int>(0, (a, t) => a + t.span);
      if (free > 0 && (phone || !stat(r.last.child))) r.last = (id: r.last.id, span: r.last.span + free, child: r.last.child);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, r) in rows.indexed) ...[
          if (i > 0) SizedBox(height: phone && r.every((t) => stat(t.child)) ? Space.m : gap),
          EqualRow(
            columns: cols,
            gap: phone ? Space.s : gap,
            spans: [for (final t in r) t.span],
            children: [for (final (j, t) in r.indexed) FigureEdge(first: j == 0, child: t.child)],
          ),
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Row(
        children: [
          Icon(icon, color: p.successInk, size: 24),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TypeScale.plex(15, weight: FontWeight.w600).copyWith(color: p.successInk),
                ),
                Text(text, style: TypeScale.small),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Bloc de page : une carte, le titre, un élément à droite, le contenu ; cliquable si [onTap].
class BentoPanel extends StatelessWidget {
  const BentoPanel({super.key, required this.title, required this.child, this.trailing, this.icon, this.onTap, this.tone = BlockTone.plain});

  final String title;
  final Widget child;
  final BlockTone tone;
  final Widget? trailing;

  /// Gardée pour les écrans qui la donnent encore ; le titre suffit, elle n'est plus dessinée.
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      child: CardBox(
        onTap: onTap,
        tone: tone,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(header: true, child: Text(tied(title), style: TypeScale.h2)),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: Space.s),
            child,
          ],
        ),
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
        style: TypeScale.plex(12, weight: FontWeight.w600).copyWith(color: p.terracottaInk),
      ),
    );
  }
}

/// En-tête d'un tableau de bord : titre, phrase, et la part atteinte s'il y en a une.
class SpaceHero extends StatelessWidget implements BandHeader {
  const SpaceHero({super.key, required this.title, required this.sentence, this.share, this.extra = const [], this.shortcuts, this.ring});

  /// Boutons du bandeau ; null : les raccourcis de l'espace en cours.
  final List<BandAction>? shortcuts;
  final (double, String)? ring;

  final String title;
  final String sentence;
  /// Actions propres à cette page, en tuiles avec les raccourcis ([BandAction.primary] : la grande).
  final List<BandAction> extra;

  /// Part atteinte (paie réglée, mois dernier…), écrite avec son pourcentage.
  final ShareGauge? share;

  @override
  Widget band(BuildContext context) => PageBand(title: title, sub: sentence, actions: [...shortcuts ?? ShellScope.of(context)?.shortcuts ?? const [], ...extra], home: true, ring: ring);

  @override
  Widget? get below => share == null
      ? null
      : Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.only(bottom: Space.m),
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: share),
          ),
        );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      PageHeader(title: title, subtitle: sentence, actions: [for (final a in extra) TextButton.icon(onPressed: a.onTap, icon: Icon(a.icon), label: Text(a.label))]),
      if (share != null)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: share),
        ),
    ],
  );
}

/// Chiffre clé d'une tuile : libellé, nombre, note ; cliquable.
class BentoStat extends StatelessWidget {
  const BentoStat({super.key, required this.icon, required this.label, required this.value, this.note, this.onTap, this.alert = false, this.tone, this.noteColor});

  /// Dessinée en couleur, devant le chiffre.
  final IconData icon;
  final String label;
  final String value;
  final String? note;
  final VoidCallback? onTap;
  final bool alert;
  final Color? tone;

  /// Vert ou rouge quand la précision est une évolution.
  final Color? noteColor;

  @override
  Widget build(BuildContext context) => CardBox(
    onTap: onTap,
    color: IconDisc.tint(HueScope.of(context)),
    child: FigureBlock(icon: icon, label: label, value: value, note: note, noteColor: noteColor, color: tone ?? (alert ? Palette.current.warningInk : null)),
  );
}

/// Bande de constats au bas d'un tableau de bord : une phrase par constat, avec un dessin de couleur.
class InsightStrip extends StatelessWidget {
  const InsightStrip({super.key, required this.items});

  final List<(IconData, String)> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return CardBox(
      child: LayoutBuilder(
        builder: (context, box) {
          final columns = box.maxWidth >= 900 ? items.length : (box.maxWidth >= 560 ? 2 : 1);
          final width = (box.maxWidth - Space.l * (columns - 1)) / columns;
          return Wrap(
            spacing: Space.l,
            runSpacing: Space.m,
            children: [
              for (final (i, (icon, text)) in items.indexed)
                SizedBox(
                  width: width,
                  child: Row(
                    children: [
                      IconDisc(icon, size: 30, index: i),
                      const SizedBox(width: Space.s),
                      Expanded(child: Text(text, style: TypeScale.table)),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Garde la ponctuation et les guillemets avec leur mot en fin de ligne.
String tied(String s) => s.replaceAllMapped(RegExp(r' ([?!:;»])'), (m) => '\u00a0${m[1]}').replaceAll('« ', '«\u00a0');

/// Conclusion d'un graphique, en une phrase : vert ce qui va bien, orange ce qui est à regarder.
class Verdict extends StatelessWidget {
  const Verdict(this.text, {super.key, this.good});

  final String text;

  /// Vrai : bonne nouvelle ; faux : à regarder ; nul : simple constat.
  final bool? good;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final (soft, ink, icon) = switch (good) {
      true => (p.successSoft, p.successInk, Symbols.check_circle_rounded),
      false => (p.warningSoft, p.warningInk, Symbols.priority_high_rounded),
      _ => (p.primarySoft, p.isDark ? p.ink : p.primary, Symbols.lightbulb_rounded),
    };
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: DecoratedBox(
        decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(Radii.field)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.xs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, fill: 1, color: ink),
              const SizedBox(width: Space.xs),
              Expanded(child: Text(tied(text), style: TypeScale.table.copyWith(color: ink, fontWeight: FontWeight.w500))),
            ],
          ),
        ),
      ),
    );
  }
}

/// Un chiffre clé et le rang qui donne sa couleur.
class HuedStat extends StatelessWidget {
  const HuedStat({super.key, required this.index, required this.stat});

  final int index;
  final BentoStat stat;

  @override
  Widget build(BuildContext context) => HueScope(index: index, child: stat);
}

/// Mise en page commune d'un tableau de bord d'espace : en-tête puis grille, centrés sur 1280 px.
class SpaceBoard extends StatelessWidget {
  const SpaceBoard({super.key, required this.hero, required this.tiles, this.top});

  final Widget hero;

  /// Bloc pleine largeur sous l'en-tête, hors de la grille (sa hauteur ne se calcule pas d'avance).
  final Widget? top;
  final List<BentoTile> tiles;

  /// Chaque chiffre clé prend la couleur de son rang.
  static Widget _hued(int i, Widget child) => child is BentoStat ? HuedStat(index: i, stat: child) : child;

  @override
  Widget build(BuildContext context) {
    var i = 0;
    return PageBody(
      children: [
        hero,
        if (top != null) ...[top!, const SizedBox(height: Space.m)],
        Bento(
          columns: bentoColumns(context),
          tiles: [for (final t in tiles) (id: t.id, span: t.span, child: Enter(index: i, child: _hued(i++, t.child)))],
        ),
      ],
    );
  }
}
