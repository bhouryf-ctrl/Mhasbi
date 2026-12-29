/// Pièces communes aux écrans des achats et du stock : chargement sous le bandeau, quantités, tuiles de produits,
/// deux colonnes sur ordinateur.
library;

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/illustrations.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';

// ---------------------------------------------------------------------------------------------
// Pages
// ---------------------------------------------------------------------------------------------

/// Charge la page en gardant son bandeau : squelette, puis contenu, ou « Chargement impossible ».
/// Les écrans d'achats et de stock sont réservés au gérant et au propriétaire.
class BandLoader<T> extends StatefulWidget {
  const BandLoader({super.key, required this.title, required this.load, required this.builder});

  final String title;
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;

  @override
  State<BandLoader<T>> createState() => BandLoaderState<T>();
}

class BandLoaderState<T> extends State<BandLoader<T>> {
  T? data;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    if (_failed) setState(() => _failed = false);
    try {
      final d = await widget.load();
      if (mounted) setState(() => (data = d, _failed = false));
    } catch (e) {
      if (!mounted) return;
      // Une page déjà affichée le reste : l'actualisation ratée est seulement signalée
      if (data != null) {
        showError(context, e);
      } else {
        setState(() => _failed = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!(SessionScope.of(context).me?.canManage ?? true)) {
      return BandPage(
        title: widget.title,
        children: [
          Solo(
            child: Blank(
              icon: Symbols.lock_rounded,
              title: tr('Réservé au gérant'),
              action: Navigator.canPop(context) ? OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('Revenir'))) : null,
            ),
          ),
        ],
      );
    }
    if (data != null) return widget.builder(context, data as T, reload);
    return BandPage(
      title: widget.title,
      children: _failed
          ? [
              Solo(
                child: Blank(
                  icon: Symbols.cloud_alert_rounded,
                  title: tr('Chargement impossible'),
                  text: tr('Vos données sont intactes.'),
                  action: FilledButton.icon(onPressed: reload, icon: const Icon(Symbols.refresh_rounded, size: 20), label: Text(tr('Réessayer'))),
                ),
              ),
            ]
          : [const _Waiting()],
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      label: tr('Chargement…'),
      child: Panel(
        children: [
          for (var i = 0; i < 5; i++)
            Container(
              height: 44,
              decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(Radii.field)),
            ),
        ],
      ),
    );
  }
}

/// Une carte seule sur la page, pas plus large qu'il ne faut.
class Solo extends StatelessWidget {
  const Solo({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Panel(children: [child]),
    ),
  );
}

/// Ce qui sert moins souvent, en bas de page : une ligne par geste.
class MorePanel extends StatelessWidget {
  const MorePanel({super.key, required this.items});

  final List<MoreLine> items;

  @override
  Widget build(BuildContext context) => Panel(
    padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xxs),
    children: [Lines(children: items)],
  );
}

class MoreLine extends StatelessWidget {
  const MoreLine(this.icon, this.label, this.onTap, {super.key, this.guideId, this.locked = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? guideId;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final line = Line(
      title: label,
      lead: Icon(icon, size: 24, color: Palette.current.inkSecondary),
      trailing: locked ? Icon(Symbols.lock_rounded, size: 20, color: Palette.current.inkSecondary) : null,
      onTap: onTap,
    );
    return guideId == null ? line : GuideTarget(guideId!, child: line);
  }
}

/// Deux colonnes à partir de 1024 px, la seconde suit le défilement ; en dessous, l'une sous l'autre (ou la première seule).
class SideBySide extends StatefulWidget {
  const SideBySide({super.key, required this.main, required this.side, this.flex = (135, 100), this.sideOnPhone = true, this.follow = true});

  final Widget main;
  final Widget side;
  final (int, int) flex;
  final bool sideOnPhone;
  final bool follow;

  @override
  State<SideBySide> createState() => _SideBySideState();
}

class _SideBySideState extends State<SideBySide> {
  final _row = GlobalKey();
  final _side = GlobalKey();

  /// Descend la seconde colonne avec la page, sans dépasser la première.
  double _shift(BuildContext context) {
    final row = _row.currentContext?.findRenderObject(), side = _side.currentContext?.findRenderObject(), view = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (row is! RenderBox || side is! RenderBox || view is! RenderBox || !row.hasSize || !side.hasSize || !view.hasSize || !row.attached) return 0;
    final top = row.localToGlobal(Offset.zero, ancestor: view).dy;
    final room = row.size.height - side.size.height;
    return room <= 0 ? 0 : (18 - top).clamp(0, room).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= Breakpoints.desktop;
    if (!wide) return widget.sideOnPhone ? Stack2(children: [widget.main, widget.side]) : widget.main;
    final position = Scrollable.maybeOf(context)?.position;
    Widget side = KeyedSubtree(key: _side, child: widget.side);
    if (widget.follow && position != null) {
      side = AnimatedBuilder(
        animation: position,
        builder: (_, child) => Transform.translate(offset: Offset(0, _shift(context)), child: child),
        child: side,
      );
    }
    return Row(
      key: _row,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: widget.flex.$1, child: widget.main),
        const SizedBox(width: 18),
        Expanded(flex: widget.flex.$2, child: side),
      ],
    );
  }
}

/// Barre du bas : ce qui est prêt à gauche, un ou deux boutons à droite ; sur deux lignes quand la place manque.
class FootBar extends StatelessWidget {
  const FootBar({super.key, required this.lead, required this.children});

  final Widget lead;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
      final narrow = box.maxWidth < (children.length > 1 ? 350 : 250) * scale;
      if (narrow) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            lead,
            const SizedBox(height: 8),
            Row(
              children: [
                for (final (i, b) in children.indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: b)],
              ],
            ),
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: lead),
          for (final b in children) ...[const SizedBox(width: 10), IntrinsicWidth(child: b)],
        ],
      );
    },
  );
}

/// Un brouillon par compte et par établissement.
String draftKey(BuildContext context, String name) {
  final me = SessionScope.of(context).me;
  return 'draft-$name-${me?.email}-${me?.cafe}';
}

/// Blocs empilés, à l'écart habituel de la page.
class Stack2 extends StatelessWidget {
  const Stack2({super.key, required this.children, this.gap});

  final List<Widget> children;
  final double? gap;

  @override
  Widget build(BuildContext context) {
    final space = gap ?? (MediaQuery.sizeOf(context).width >= Breakpoints.desktop ? 18.0 : 14.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in children.indexed) ...[if (i > 0) SizedBox(height: space), c],
      ],
    );
  }
}

/// « 29 décembre » : le jour et le mois en entier, sans l'année.
String dayMonth(String iso) {
  final text = date(iso, long: true);
  final cut = text.lastIndexOf(' ');
  return cut < 0 ? text : text.substring(0, cut);
}

/// Nombre à côté d'un titre : « À commander 3 ».
class CountTitle extends StatelessWidget {
  const CountTitle(this.title, this.count, {super.key});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text.rich(
      TextSpan(
        text: title,
        children: [
          TextSpan(
            text: '  $count',
            style: TextStyle(fontWeight: FontWeight.w500, color: Palette.current.inkSecondary),
          ),
        ],
      ),
      style: Txt.h2,
    ),
  );
}

/// Bouton discret : le texte seul, 44 px de haut.
class Quiet extends StatelessWidget {
  const Quiet(this.label, {super.key, required this.onTap, this.icon});

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 10)),
    onPressed: onTap,
    child: icon == null
        ? Text(label)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 6),
              Flexible(child: Text(label)),
            ],
          ),
  );
}

/// Message d'erreur sous une saisie.
class Problem extends StatelessWidget {
  const Problem(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          Icon(Symbols.error_rounded, size: 18, color: p.danger),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: Txt.body.copyWith(color: p.dangerInk)),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Quantités
// ---------------------------------------------------------------------------------------------

/// Quantité lisible, au singulier quand il y en a une : « 1 unité », « 2,5 kg ».
String amountOf(num q, String unit) => unit == 'u' && !lang.isArabic && q.abs() < 2 ? '${decimal(q, digits: 2)} ${tr('unité')}' : quantity(q, unit);

/// Avec son signe, pour un mouvement ou un écart : « −1,2 kg ».
String signedAmount(num q, String unit) => q > 0 ? '+${amountOf(q, unit)}' : amountOf(q, unit);

/// Sans accents ni majuscules, pour chercher.
String plain(String s) {
  const from = 'àâäáãéèêëíìîïóòôöõúùûüçñ', to = 'aaaaaeeeeiiiiooooouuuucn';
  return s.toLowerCase().split('').map((c) => from.contains(c) ? to[from.indexOf(c)] : c).join();
}

bool matches(String name, String query) => query.trim().isEmpty || plain(name).contains(plain(query.trim()));

/// Quantité saisie (kg, l ou unités) en unité de base ; sinon la raison. Vide : (null, null).
(int?, String?) readAmount(String text, String unit) {
  final s = text.replaceAll(RegExp(r'\s| | '), '');
  if (s.isEmpty) return (null, null);
  if (s.startsWith(RegExp('[-−]'))) return (null, tr('Un nombre négatif n\'est pas possible.'));
  if (!RegExp(r'^\d+([.,]\d*)?$').hasMatch(s)) return (null, tr('Écrivez seulement un nombre.'));
  final v = double.parse(s.replaceAll(',', '.'));
  if (unit == 'u' && v != v.roundToDouble()) return (null, tr('Écrivez un nombre entier.'));
  return v > 1000000 ? (null, tr('Nombre trop grand.')) : (parseCount(s, unit), null);
}

/// Pas des boutons − et + : 100 g, sinon 1 litre ou 1 unité.
int stepOf(String unit) => unit == 'g' ? 100 : (unit == 'ml' ? 1000 : 1);

/// Quantité entre un bouton − et un bouton +.
class Stepper2 extends StatelessWidget {
  const Stepper2({super.key, required this.controller, required this.unit, required this.label, required this.onStep, this.onChanged, this.width, this.focusNode, this.tight = false});

  final TextEditingController controller;
  final String unit;
  final String label;

  /// −1 ou +1
  final ValueChanged<int> onStep;
  final ValueChanged<String>? onChanged;
  final double? width;
  final FocusNode? focusNode;

  /// Place comptée (« 19 × 30 » dans une ligne de téléphone) : boutons plus étroits, l'unité rétrécit au besoin
  final bool tight;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final unitText = Text(unit, style: Txt.body.copyWith(fontSize: 15, color: p.inkSecondary));
    Widget button(IconData icon, String tip, int by) => IconButton(
      tooltip: tip,
      onPressed: () => onStep(by),
      style: IconButton.styleFrom(minimumSize: Size(tight ? 40 : 48, 48), padding: tight ? EdgeInsets.zero : null, shape: const RoundedRectangleBorder(), foregroundColor: p.isDark ? p.ink : p.primary),
      icon: Icon(icon, size: 22),
    );
    return Container(
      width: width,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(Radii.field),
        border: Border.all(color: p.borderStrong),
      ),
      child: Row(
        children: [
          button(Symbols.remove_rounded, '${tr('Enlever')} : $label', -1),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Semantics(
                    label: label,
                    child: IntrinsicWidth(
                      child: TextField(
                        controller: controller,
                        focusNode: focusNode,
                        onChanged: onChanged,
                        textAlign: TextAlign.center,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
                        style: Txt.strong,
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                          constraints: BoxConstraints(minWidth: tight ? 16 : 32),
                        ),
                      ),
                    ),
                  ),
                ),
                if (tight) Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: unitText)) else unitText,
              ],
            ),
          ),
          button(Symbols.add_rounded, '${tr('Ajouter')} : $label', 1),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Produits
// ---------------------------------------------------------------------------------------------

/// Vignette d'un produit du stock : sa photo d'illustration quand il y en a une, sinon la pastille de sa catégorie.
class ProductThumb extends StatelessWidget {
  const ProductThumb(this.name, {super.key, this.size = 40});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final key = Illustrations.product(name);
    final dot = KindDot(productKind(name), size: size);
    if (key == null) return dot;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.22),
      child: SizedBox(
        width: size,
        height: size,
        child: Image.network(Illustrations.url(SessionScope.api(context).baseUrl, key), fit: BoxFit.cover, errorBuilder: (_, _, _) => dot),
      ),
    );
  }
}

/// Champ de recherche, dès que la liste devient longue.
class SearchBox extends StatelessWidget {
  const SearchBox({super.key, required this.label, required this.onChanged, this.controller});

  final String label;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: TextField(
      controller: controller,
      onChanged: onChanged,
      style: Txt.body,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: label,
        prefixIcon: Icon(Symbols.search_rounded, size: 22, color: Palette.current.inkSecondary),
      ),
    ),
  );
}

/// Produits en tuiles avec leur photo : trois par ligne sur téléphone, plus sur un écran large.
class ProductTiles extends StatelessWidget {
  const ProductTiles({super.key, required this.products, required this.onTap, this.selected, this.big = false});

  final List<Product> products;
  final ValueChanged<Product> onTap;

  /// Produits cochés ; null : un appui choisit et continue
  final Set<int>? selected;
  final bool big;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final large = big && MediaQuery.sizeOf(context).width >= Breakpoints.tablet;
      final gap = large ? 12.0 : 8.0;
      final columns = large ? ((box.maxWidth + gap) / (150 + gap)).floor().clamp(3, 10) : 3;
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < products.length; i += columns)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = i; j < i + columns && j < products.length; j++) ...[if (j > i) SizedBox(width: gap), SizedBox(width: width - .01, child: _tile(products[j], large))],
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _tile(Product p, bool large) {
    final c = Palette.current;
    final on = selected?.contains(p.id) ?? false;
    final strong = c.isDark ? c.ink : c.primary;
    return Semantics(
      button: true,
      selected: selected == null ? null : on,
      child: Material(
        color: on ? c.primarySoft : c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.card),
          side: BorderSide(color: on ? strong : c.border, width: on ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onTap(p),
          child: Stack(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: large ? 140 : 104, minWidth: double.infinity),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: large ? 10 : 6, vertical: large ? 16 : 10),
                  child: Column(
                    children: [
                      ProductThumb(p.name, size: large ? 72 : 52),
                      const SizedBox(height: 8),
                      Text(
                        p.name,
                        textAlign: TextAlign.center,
                        style: Txt.body.copyWith(fontSize: large ? 15 : 14, height: 1.25, fontWeight: on ? FontWeight.w600 : FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
              if (selected != null)
                PositionedDirectional(
                  top: 6,
                  end: 6,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle),
                    child: Icon(Symbols.check_circle_rounded, size: 22, fill: on ? 1 : 0, color: on ? strong : c.data),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
