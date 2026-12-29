import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import 'band.dart';
import 'kit.dart';
import 'tokens.dart';

/// Structure des écrans internes : en-tête riche, bande d'indicateurs, tuiles d'action en grille,
/// mise en page deux colonnes, barre de liste (recherche, filtres, tri, liste / grille), jauges,
/// panneau de détail latéral, parcours en étapes, et cibles de guidage (Pastrami).

// ---------------------------------------------------------------------------------------------
// Cibles de guidage
// ---------------------------------------------------------------------------------------------

/// Registre des éléments qu'on peut montrer à l'utilisateur (identifiant stable → clé du widget).
abstract final class GuideRegistry {
  static final Map<String, GlobalKey> _keys = {};

  /// Fonction appelée quand un élément apparaît (Pastrami attend parfois qu'un écran s'ouvre).
  static final ValueNotifier<int> changes = ValueNotifier(0);

  static GlobalKey keyFor(String id) => _keys.putIfAbsent(id, () => GlobalKey(debugLabel: 'guide:$id'));

  /// Contexte de l'élément s'il est à l'écran.
  static BuildContext? contextOf(String id) {
    final c = _keys[id]?.currentContext;
    return c != null && c.mounted ? c : null;
  }

  static Iterable<String> get visible => _keys.entries.where((e) => e.value.currentContext != null).map((e) => e.key);
}

/// Barres collantes du bas à l'écran (validation, total…) : la boule de Pastrami se décale au-dessus.
class BottomBarPresence extends StatefulWidget {
  const BottomBarPresence({super.key, required this.child});

  static final ValueNotifier<int> count = ValueNotifier(0);

  final Widget child;

  @override
  State<BottomBarPresence> createState() => _BottomBarPresenceState();
}

class _BottomBarPresenceState extends State<BottomBarPresence> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => BottomBarPresence.count.value++);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => BottomBarPresence.count.value--);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Enveloppe un élément montrable par le guide : `GuideTarget('stock.inventory', child: …)`.
class GuideTarget extends StatelessWidget {
  const GuideTarget(this.id, {super.key, required this.child});

  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) => KeyedSubtree(key: GuideRegistry.keyFor(id), child: child);
}

// ---------------------------------------------------------------------------------------------
// Page
// ---------------------------------------------------------------------------------------------

/// Corps de page défilant, sur toute la largeur utile (1200 px au plus).
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.bottom = Space.xl, this.controller, this.top});

  final List<Widget> children;
  final double bottom;
  final double? top;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final (band, rest) = PageFrame.split(context, children);
      final m = PageFrame.margins(context, box.maxWidth, bottom: bottom, top: top);
      final sides = EdgeInsets.only(left: m.left, right: m.right);
      return PageFrame(
        child: ListView(
          controller: controller,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(bottom: m.bottom),
          children: [
            ?band,
            SizedBox(height: band == null ? m.top : Space.s),
            for (final c in rest) Padding(key: c.key == null ? null : ValueKey(c.key), padding: sides, child: c),
          ],
        ),
      );
    },
  );
}

/// Un en-tête qui se dessine en bandeau quand il ouvre la page.
abstract interface class BandHeader {
  Widget? band(BuildContext context);

  /// Ce qui reste sous le bandeau ; null : rien.
  Widget? get below;
}

/// Un en-tête suivi de ses réglages (période, filtres), passés d'un bloc à la page.
class HeaderBlock extends StatelessWidget implements BandHeader {
  const HeaderBlock({super.key, required this.header, required this.children});

  final PageHeader header;
  final List<Widget> children;

  @override
  Widget? band(BuildContext context) => header.band(context);

  @override
  Widget get below => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, ...children]);
}

/// Une page qui n'a pas de barre au-dessus : son en-tête devient le bandeau bleu nuit, sur toute la largeur.
class PageFrame extends InheritedWidget {
  const PageFrame({super.key, required super.child});

  /// Le bandeau s'il y en a un, et le reste de la page.
  static (Widget?, List<Widget>) split(BuildContext context, List<Widget> children) {
    if (children.isEmpty || !_bare(context)) return (null, children);
    final first = children.first;
    if (first is! BandHeader) return (null, children);
    final header = first as BandHeader;
    final band = header.band(context);
    if (band == null) return (null, children);
    return (band, [?header.below, ...children.skip(1)]);
  }

  /// Page d'un écran sans barre, pas encore dans une autre page (ni dans une feuille).
  static bool _bare(BuildContext context) {
    final scaffold = Scaffold.maybeOf(context);
    return scaffold != null && scaffold.widget.appBar == null && Scrollable.maybeOf(context) == null && context.getInheritedWidgetOfExactType<PageFrame>() == null;
  }

  /// Pendant le chargement, ou si la page ne s'ouvre pas : le bandeau est déjà là, avec le retour.
  static Widget waiting(BuildContext context, Widget child) {
    if (!_bare(context)) return child;
    final id = ModalRoute.of(context)?.settings.name;
    return Column(
      children: [
        PageBand(title: ShellScope.of(context)?.titleOf(id) ?? ''),
        Expanded(child: child),
      ],
    );
  }

  /// Marges du contenu : toute la largeur, et centré quand la page a une largeur maximale.
  static EdgeInsets margins(BuildContext context, double width, {double max = Breakpoints.content, double bottom = Space.xl, double? top}) {
    final side = width >= Breakpoints.tablet ? Space.l : Space.m;
    final spare = width - max - 2 * side;
    final above = top ?? (width >= Breakpoints.tablet ? Space.l : Space.m);
    if (spare <= 0) return EdgeInsets.fromLTRB(side, above, side, bottom);
    return EdgeInsets.fromLTRB(side + spare / 2, above, side + spare / 2, bottom);
  }

  @override
  bool updateShouldNotify(PageFrame old) => false;
}

/// Onglets d'une page : du texte, un trait bleu nuit sous l'onglet ouvert.
class PageTabs extends StatelessWidget {
  const PageTabs({super.key, required this.labels, required this.selected, required this.onSelect});

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final strong = p.isDark ? p.ink : p.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.pageLine)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (i, label) in labels.indexed)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: Space.l),
                child: Semantics(
                  button: true,
                  selected: i == selected,
                  child: InkWell(
                    onTap: () => onSelect(i),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(width: 2, color: i == selected ? strong : Colors.transparent)),
                      ),
                      child: Text(
                        label,
                        style: TypeScale.table.copyWith(fontWeight: i == selected ? FontWeight.w600 : FontWeight.w400, color: i == selected ? strong : p.inkSecondary),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Onglets dans un bandeau gris, celui qui est ouvert en blanc ; sur téléphone ils défilent.
class SegmentTabs extends StatelessWidget {
  const SegmentTabs({super.key, required this.items, required this.selected, required this.onSelect});

  /// Identifiant, dessin, libellé.
  final List<(int, IconData, String)> items;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: p.isDark ? p.surfaceAlt : p.border, borderRadius: BorderRadius.circular(Radii.card)),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (id, icon, label) in items)
                Semantics(
                  button: true,
                  selected: id == selected,
                  child: Material(
                    color: id == selected ? p.surface : Colors.transparent,
                    elevation: id == selected && !p.isDark ? 1 : 0,
                    shadowColor: p.shadow.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(Radii.field),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(Radii.field),
                      onTap: () => onSelect(id),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(horizontal: Space.s),
                        child: Row(
                          children: [
                            Icon(icon, size: 18, fill: id == selected ? 1 : 0, color: id == selected ? p.primary : p.inkSecondary),
                            const SizedBox(width: Space.xs),
                            Text(label, style: TypeScale.table.copyWith(color: id == selected ? p.ink : p.inkSecondary, fontWeight: id == selected ? FontWeight.w600 : null)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bouton « Plus d'actions » (menu).
class MoreMenu extends StatelessWidget {
  const MoreMenu({super.key, required this.items, this.label});

  final List<MoreItem> items;
  final String? label;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    alignmentOffset: const Offset(0, 4),
    menuChildren: [
      for (final i in items)
        MenuItemButton(
          leadingIcon: Icon(i.icon, size: 20),
          onPressed: i.onTap,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: Space.m),
            child: Text(i.label),
          ),
        ),
    ],
    builder: (context, menu, _) =>
        OutlinedButton.icon(onPressed: () => menu.isOpen ? menu.close() : menu.open(), icon: const Icon(Symbols.more_horiz_rounded, size: 20), label: Text(label ?? tr('Plus'))),
  );
}

class MoreItem {
  const MoreItem(this.icon, this.label, this.onTap);

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
}

/// Grille responsive : [columns] colonnes selon la largeur, cases de même largeur.
class ResponsiveGrid extends StatelessWidget {
  const ResponsiveGrid({super.key, required this.children, this.phone = 2, this.tablet = 3, this.desktop = 4, this.gap = Space.s, this.fill = false});

  final List<Widget> children;
  final int phone;
  final int tablet;
  final int desktop;
  final double gap;

  /// Garder la largeur des colonnes même s'il y a moins de cases que de colonnes.
  final bool fill;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      var cols = w >= 860 ? desktop : (w >= 520 ? tablet : phone);
      if (!fill) cols = math.max(1, math.min(cols, children.length));
      final cell = (w - gap * (cols - 1)) / cols;
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i += cols) {
        final slice = children.sublist(i, math.min(i + cols, children.length));
        rows.add(
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < cols; j++) ...[
                  if (j > 0) SizedBox(width: gap),
                  SizedBox(
                    width: cell,
                    child: j < slice.length ? FigureEdge(first: j == 0, child: slice[j]) : const SizedBox(),
                  ),
                ],
              ],
            ),
          ),
        );
      }
      return Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[if (i > 0) SizedBox(height: gap), rows[i]],
        ],
      );
    },
  );
}

/// Rangée d'indicateurs sous l'en-tête : une carte pâle par chiffre, bleue ou jaune.
class KpiStrip extends StatelessWidget {
  const KpiStrip({super.key, required this.items, this.bottom = Space.m});

  final double bottom;
  final List<Widget> items;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: bottom),
    child: ResponsiveGrid(
      phone: 2,
      tablet: items.length > 3 ? 2 : 3,
      desktop: items.length > 5 ? 3 : items.length,
      children: [
        for (final (i, w) in items.indexed)
          HueScope(
            index: i,
            child: CardBox(
              padding: EdgeInsets.all(TypeScale.phone ? Space.s : Space.m),
              color: IconDisc.tint(i),
              selected: w is Kpi && w.selected,
              child: FigureEdge(first: true, child: w),
            ),
          ),
      ],
    ),
  );
}

/// Indicateur de la bande : étiquette, chiffre, note ; cliquable (filtre) et coloré selon le ton.
class Kpi extends StatelessWidget {
  const Kpi({super.key, required this.label, this.value, this.money, this.icon, this.note, this.tone = PillTone.neutral, this.onTap, this.selected = false, this.big = false, this.child});

  final String label;
  final String? value;

  /// Montant en millimes (affiché avec [Amount]).
  final int? money;
  final IconData? icon;
  final String? note;
  final PillTone tone;
  final VoidCallback? onTap;
  final bool selected;
  final bool big;

  /// Contenu sous le chiffre (mini-graphique, barre).
  final Widget? child;

  /// Les tons d'état colorent le chiffre ; les autres restent à l'encre.
  static Color? inkOf(PillTone tone) => switch (tone) {
    PillTone.neutral || PillTone.primary || PillTone.accent => null,
    _ => StatusPill.colors(tone).$2,
  };

  @override
  Widget build(BuildContext context) => FigureBlock(rule: true, icon: icon, label: label, amount: money, value: value, note: note, color: inkOf(tone), onTap: onTap, selected: selected, child: child);
}

/// Action de la page : un bouton simple, avec sa précision au survol.
class ActionCard extends StatelessWidget {
  const ActionCard({super.key, required this.icon, required this.title, this.sub, required this.onTap, this.tone = PillTone.primary, this.voice = false, this.locked = false, this.guideId});

  final IconData icon;
  final String title;
  final String? sub;
  final VoidCallback? onTap;
  final PillTone tone;

  /// Action à la voix.
  final bool voice;
  final bool locked;
  final String? guideId;

  @override
  Widget build(BuildContext context) {
    final button = OutlinedButton.icon(onPressed: onTap, icon: Icon(locked ? Symbols.lock_rounded : icon, size: 20), label: Text(title));
    final card = sub == null ? button : Tooltip(message: sub!, child: button);
    return guideId == null ? card : GuideTarget(guideId!, child: card);
  }
}

/// Les actions de la page, sur une ligne qui passe à la suivante.
class ActionGrid extends StatelessWidget {
  const ActionGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Space.xs),
    // Téléphone : une seule ligne qui défile, pour que la liste en dessous reste visible.
    child: TypeScale.phone
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: Space.xs, children: children),
          )
        : Wrap(spacing: Space.xs, runSpacing: Space.xs, children: children),
  );
}

/// Deux colonnes sur ordinateur (contenu ~2/3, contexte ~1/3), une seule sur téléphone (contexte dessous).
class TwoPane extends StatelessWidget {
  const TwoPane({super.key, required this.main, required this.side, this.sideFirstOnPhone = false});

  final List<Widget> main;
  final List<Widget> side;
  final bool sideFirstOnPhone;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < 900 || side.isEmpty) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: sideFirstOnPhone ? [...side, ...main] : [...main, ...side]);
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: main),
          ),
          const SizedBox(width: Space.xxl),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: side),
          ),
        ],
      );
    },
  );
}

/// Carte du panneau de contexte : titre iconé, contenu.
class SideCard extends StatelessWidget {
  const SideCard({super.key, required this.title, this.icon, this.tone = PillTone.primary, required this.children, this.action});

  final String title;
  final IconData? icon;
  final PillTone tone;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Space.m, bottom: Space.xs),
      child: CardBox(
        // Le contexte de la page se détache en jaune
        tone: BlockTone.sun,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text(title, style: TypeScale.h3)),
            const SizedBox(height: Space.s),
            ...children,
            if (action != null) ...[const SizedBox(height: Space.s), action!],
          ],
        ),
      ),
    );
  }
}

/// Encart informatif discret (remplace les bandeaux jaunes).
class InfoHint extends StatelessWidget {
  const InfoHint(this.text, {super.key, this.icon = Symbols.info_rounded, this.title});

  final String text;
  final String? title;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: p.inkSecondary),
          const SizedBox(width: Space.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) Text(title!, style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
                Text(text, style: TypeScale.small),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Listes : barre d'outils, pilules, jauges
// ---------------------------------------------------------------------------------------------

/// Pilule de filtre.
class FilterPill extends StatelessWidget {
  const FilterPill({super.key, required this.label, required this.selected, required this.onTap, this.icon, this.count});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final fg = selected ? p.onPrimary : p.ink;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: Space.xs),
      child: Material(
        color: selected ? (p.isDark ? p.primary : p.primary) : p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.field),
          side: BorderSide(color: selected ? p.primary : p.borderStrong),
        ),
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.xxs),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: Space.xxs)],
                Text(
                  label,
                  style: TypeScale.table.copyWith(color: fg, fontWeight: FontWeight.w500),
                ),
                if (count != null) ...[
                  const SizedBox(width: Space.xxs),
                  Text(
                    ltr('$count'),
                    style: TypeScale.plex(12, weight: FontWeight.w600).copyWith(color: selected ? fg.withValues(alpha: 0.75) : p.inkMuted, height: 1.2),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Recherche + tri + bascule liste / grille, puis filtres en pilules.
class ListToolbar extends StatelessWidget {
  const ListToolbar({super.key, required this.onSearch, this.hint, this.filters = const [], this.sorts = const [], this.sort, this.onSort, this.grid, this.onGrid, this.searchController});

  final ValueChanged<String> onSearch;
  final String? hint;
  final List<Widget> filters;
  final List<(String, String)> sorts;
  final String? sort;
  final ValueChanged<String>? onSort;
  final bool? grid;
  final ValueChanged<bool>? onGrid;
  final TextEditingController? searchController;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: searchController,
                onChanged: onSearch,
                decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Symbols.search_rounded, size: 20), hintText: hint ?? tr('Rechercher')),
              ),
            ),
            if (sorts.isNotEmpty) ...[
              const SizedBox(width: Space.xs),
              MenuAnchor(
                menuChildren: [
                  for (final (key, label) in sorts)
                    MenuItemButton(leadingIcon: Icon(key == sort ? Symbols.check_rounded : Symbols.sort_rounded, size: 18), onPressed: () => onSort?.call(key), child: Text(label)),
                ],
                builder: (context, menu, _) =>
                    IconButton.outlined(tooltip: tr('Trier'), onPressed: () => menu.isOpen ? menu.close() : menu.open(), icon: const Icon(Symbols.swap_vert_rounded, size: 20)),
              ),
            ],
            if (grid != null) ...[
              const SizedBox(width: Space.xs),
              Container(
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(Radii.field),
                  border: Border.all(color: p.borderStrong),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (g, icon, label) in [(false, Symbols.view_list_rounded, tr('Liste')), (true, Symbols.grid_view_rounded, tr('Grille'))])
                      IconButton(
                        tooltip: label,
                        isSelected: grid == g,
                        style: IconButton.styleFrom(
                          backgroundColor: grid == g ? p.primarySoft : null,
                          foregroundColor: grid == g ? (p.isDark ? p.primary : p.primaryHover) : p.inkSecondary,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field - 1)),
                        ),
                        onPressed: () => onGrid?.call(g),
                        icon: Icon(icon, size: 20),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
        if (filters.isNotEmpty) ...[
          const SizedBox(height: Space.s),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: filters),
          ),
        ],
        const SizedBox(height: Space.s),
      ],
    );
  }
}

/// Jauge horizontale de niveau (0 à 1), couleur selon le ton.
class LevelGauge extends StatelessWidget {
  const LevelGauge({super.key, required this.value, required this.color, this.height = 6, this.marker});

  final double value;
  final Color color;
  final double height;

  /// Repère (seuil) entre 0 et 1.
  final double? marker;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return LayoutBuilder(
      builder: (context, box) => SizedBox(
        height: height + 4,
        child: Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            Container(
              height: height,
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(Radii.pill),
                border: Border.all(color: p.border, width: 0.5),
              ),
            ),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: value.clamp(0, 1).toDouble()),
              duration: Motion.of(context, Motion.count),
              curve: Motion.curve,
              builder: (context, v, _) => Container(
                width: math.max(height, box.maxWidth * v),
                height: height,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(Radii.pill)),
              ),
            ),
            if (marker != null)
              PositionedDirectional(
                start: (box.maxWidth * marker!.clamp(0, 1)) - 1,
                child: Container(width: 2, height: height + 4, color: p.ink.withValues(alpha: 0.35)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Part atteinte (fiabilité, objectif) : le pourcentage, puis une barre.
class ShareGauge extends StatelessWidget {
  const ShareGauge({super.key, required this.value, this.label, this.color, this.semantics});

  final double value;

  /// Ce que mesure le pourcentage (« de l'objectif »).
  final String? label;
  final Color? color;
  final String? semantics;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      label: semantics,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: Space.xs,
            children: [
              Text(ltr('${(value * 100).round()} %'), style: TypeScale.kpi),
              if (label != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(label!, style: TypeScale.small),
                ),
            ],
          ),
          const SizedBox(height: Space.xxs),
          LevelGauge(value: value, color: color ?? (p.isDark ? p.primary : const Color(0xFF2F55B8)), height: 6),
        ],
      ),
    );
  }
}

/// Part d'un graphique (anneau, barre segmentée).
class Slice {
  const Slice(this.label, this.value, this.color);

  final String label;
  final num value;
  final Color color;
}

/// Répartition : une barre par part, de la plus grande à la plus petite, chacune dans sa couleur.
class ShareBars extends StatelessWidget {
  const ShareBars({super.key, required this.slices, this.format, this.total});

  final List<Slice> slices;

  /// Valeur écrite avant le pourcentage (montant).
  final String Function(num value)? format;

  /// Ligne du total, sous les barres.
  final (String, String)? total;

  @override
  Widget build(BuildContext context) {
    final sum = slices.fold<num>(0, (a, s) => a + math.max(0, s.value));
    final top = slices.fold<num>(0, (a, s) => math.max(a, s.value));
    final rows = [...slices]..sort((a, b) => b.value.compareTo(a.value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(s.label, style: TypeScale.table, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    if (format != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: Space.s),
                        child: Text(format!(s.value), style: TypeScale.number),
                      ),
                    SizedBox(
                      width: 44,
                      child: Text(ltr(sum == 0 ? '0 %' : '${(s.value * 100 / sum).round()} %'), textAlign: TextAlign.right, style: TypeScale.small),
                    ),
                  ],
                ),
                const SizedBox(height: Space.xxs),
                LevelGauge(value: top == 0 ? 0 : s.value / top, color: s.color, height: 8),
              ],
            ),
          ),
        if (total case (final label, final value)) ...[
          const Divider(height: Space.m),
          Row(
            children: [
              Expanded(
                child: Text(label, style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
              ),
              Text(value, style: TypeScale.number.copyWith(fontWeight: FontWeight.w600)),
            ],
          ),
        ],
      ],
    );
  }
}

/// Barre segmentée (répartition caisse / banque, part des ingrédients).
class SegmentBar extends StatelessWidget {
  const SegmentBar({super.key, required this.slices, this.height = 12, this.legend = true});

  final List<Slice> slices;
  final double height;
  final bool legend;

  @override
  Widget build(BuildContext context) {
    final total = slices.fold<num>(0, (a, s) => a + math.max(0, s.value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(Radii.pill),
          child: SizedBox(
            height: height,
            child: Row(
              children: [
                if (total <= 0) Expanded(child: Container(color: Palette.current.surfaceAlt)),
                for (final s in slices)
                  if (s.value > 0)
                    Expanded(
                      flex: math.max(1, (s.value * 1000 / total).round()),
                      child: Container(color: s.color),
                    ),
              ],
            ),
          ),
        ),
        if (legend) ...[
          const SizedBox(height: Space.xs),
          Wrap(
            spacing: Space.m,
            runSpacing: Space.xxs,
            children: [
              for (final s in slices)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: s.color, borderRadius: BorderRadius.circular(3)),
                    ),
                    const SizedBox(width: Space.xxs),
                    Text(s.label, style: TypeScale.small),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Barres « attendu / réel » côte à côte (écarts).
class CompareBars extends StatelessWidget {
  const CompareBars({super.key, required this.label, required this.expected, required this.actual, required this.max, this.valueText});

  final String label;
  final num expected;
  final num actual;
  final num max;
  final String? valueText;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    double ratio(num v) => max <= 0 ? 0 : (v / max).clamp(0, 1).toDouble();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TypeScale.plex(14, weight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (valueText != null) Text(valueText!, style: TypeScale.number.copyWith(color: p.terracottaInk)),
            ],
          ),
          const SizedBox(height: Space.xxs),
          LevelGauge(value: ratio(expected), color: p.data, height: 7),
          const SizedBox(height: 2),
          LevelGauge(value: ratio(actual), color: const Color(0xFFF5BD1F), height: 7),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Catégories de produits (pastille et icône)
// ---------------------------------------------------------------------------------------------

class Kind {
  const Kind(this.key, this.label, this.icon, this.tone);

  final String key;
  final String label;
  final IconData icon;
  final PillTone tone;
}

/// Catégorie devinée d'après le nom du produit (affichage seulement).
Kind productKind(String name) {
  final n = name.toLowerCase();
  bool has(List<String> words) => words.any(n.contains);
  // D'abord les noms qui en cachent un autre : « agneau » contient « eau », « fruits de mer » n'est pas un fruit
  if (has(['agneau', 'poulet', 'viande', 'bœuf', 'boeuf', 'veau', 'dinde', 'merguez', 'escalope'])) return Kind('viande', tr('Viandes'), Symbols.kebab_dining_rounded, PillTone.terracotta);
  if (has(['poisson', 'fruits de mer', 'crevette', 'calamar']) || n.split(' ').contains('thon')) return Kind('poisson', tr('Poissons'), Symbols.set_meal_rounded, PillTone.primary);
  if (has(['œuf', 'oeuf'])) return Kind('oeuf', tr('Œufs'), Symbols.egg_alt_rounded, PillTone.accent);
  if (has(['légume', 'legume', 'tomate', 'oignon', 'pomme de terre', 'pommes de terre', 'carotte', 'poivron'])) return Kind('legume', tr('Légumes'), Symbols.nutrition_rounded, PillTone.success);
  if (has(['charbon', 'chicha', 'jirak', 'tabac', 'mo3assel', 'narguil', 'foil', 'aluminium'])) {
    return Kind('chicha', tr('Charbon et accessoires'), Symbols.local_fire_department_rounded, PillTone.terracotta);
  }
  if (has(['café', 'cafe', 'expresso', 'espresso', 'capucin', 'grain', 'nescaf'])) return Kind('cafe', tr('Café'), Symbols.coffee_rounded, PillTone.accent);
  if (has(['thé', 'the ', 'menthe', 'verveine', 'tisane', 'infusion']) || n == 'thé' || n.startsWith('the')) return Kind('the', tr('Thé'), Symbols.eco_rounded, PillTone.success);
  if (has(['lait', 'crème', 'creme', 'chantilly', 'yaourt', 'beurre', 'fromage'])) return Kind('lait', tr('Lait et crème'), Symbols.water_drop_rounded, PillTone.primary);
  if (has(['croissant', 'gâteau', 'gateau', 'pâtisserie', 'patisserie', 'cake', 'pain', 'chocolat', 'biscuit', 'crêpe', 'crepe', 'brioche', 'baklawa', 'farine'])) {
    return Kind('patisserie', tr('Pâtisserie'), Symbols.bakery_dining_rounded, PillTone.terracotta);
  }
  if (has(['orange', 'citron', 'fraise', 'banane', 'pomme', 'fruit', 'jus', 'mangue', 'ananas', 'kiwi'])) return Kind('fruit', tr('Fruits et jus'), Symbols.nutrition_rounded, PillTone.success);
  if (has(['eau', 'soda', 'coca', 'boga', 'fanta', 'sprite', 'bière', 'biere', 'limonade', 'canette', 'bouteille', 'sirop', 'apla', 'safia', 'schweppes'])) {
    return Kind('boisson', tr('Boissons'), Symbols.local_drink_rounded, PillTone.primary);
  }
  if (has(['sucre', 'sel', 'épice', 'epice', 'miel', 'confiture', 'huile', 'noisette', 'amande', 'pignon', 'cacao'])) return Kind('epicerie', tr('Épicerie'), Symbols.grain_rounded, PillTone.accent);
  if (has(['verre', 'tasse', 'gobelet', 'paille', 'serviette', 'cuill', 'assiette', 'emballage', 'sac', 'couvercle'])) {
    return Kind('materiel', tr('Matériel'), Symbols.local_bar_rounded, PillTone.neutral);
  }
  return Kind('autre', tr('Autres'), Symbols.inventory_2_rounded, PillTone.neutral);
}

/// Pastille colorée d'une catégorie.
class KindDot extends StatelessWidget {
  const KindDot(this.kind, {super.key, this.size = 40});

  final Kind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return SizedBox.square(
      dimension: size,
      child: Icon(kind.icon, size: size * 0.6, color: p.inkSecondary),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Panneau de détail et parcours en étapes
// ---------------------------------------------------------------------------------------------

/// Ouvre un détail : panneau à droite sur ordinateur (sans quitter la liste), feuille du bas sur téléphone.
Future<T?> showSidePanel<T>(BuildContext context, {required String title, required WidgetBuilder builder, String? subtitle}) {
  final wide = MediaQuery.sizeOf(context).width >= Breakpoints.desktop;
  Widget head(BuildContext c) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.s, Space.xs),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TypeScale.h2, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (subtitle != null) Text(subtitle, style: TypeScale.small),
            ],
          ),
        ),
        IconButton(tooltip: tr('Fermer'), onPressed: () => Navigator.pop(c), icon: const Icon(Symbols.close_rounded)),
      ],
    ),
  );
  if (!wide) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        maxChildSize: 0.95,
        builder: (c, scroll) => Column(
          children: [
            head(c),
            Expanded(
              child: PrimaryScrollController(controller: scroll, child: builder(c)),
            ),
          ],
        ),
      ),
    );
  }
  final rtl = Directionality.of(context) == TextDirection.rtl;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr('Fermer'),
    barrierColor: Colors.black.withValues(alpha: 0.18),
    transitionDuration: Motion.of(context, Motion.open),
    pageBuilder: (c, _, _) => Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Material(
        color: Palette.current.surface,
        elevation: 0,
        child: Container(
          width: 460,
          height: double.infinity,
          decoration: BoxDecoration(
            border: BorderDirectional(start: BorderSide(color: Palette.current.border)),
            boxShadow: Shadows.lg,
          ),
          child: SafeArea(
            child: Column(
              children: [
                head(c),
                const Divider(height: 1),
                Expanded(child: builder(c)),
              ],
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (c, a, _, child) => SlideTransition(
      position: Tween(begin: Offset(rtl ? -0.15 : 0.15, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Motion.curve)),
      child: FadeTransition(opacity: a, child: child),
    ),
  );
}

/// En-tête d'un parcours en étapes : cercles numérotés reliés, étape en cours mise en avant.
class StepHeader extends StatelessWidget {
  const StepHeader({super.key, required this.steps, required this.current, this.onTap});

  final List<String> steps;
  final int current;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final compact = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: Row(
        children: [
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0)
              Expanded(
                child: AnimatedContainer(
                  duration: Motion.of(context, Motion.open),
                  height: 2,
                  margin: const EdgeInsets.symmetric(horizontal: Space.xxs),
                  color: i <= current ? p.primary : p.border,
                ),
              ),
            InkWell(
              borderRadius: BorderRadius.circular(Radii.pill),
              onTap: onTap == null || i >= current ? null : () => onTap!(i),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: Motion.of(context, Motion.open),
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < current ? p.success : (i == current ? p.primary : p.surface),
                      border: Border.all(color: i <= current ? Colors.transparent : p.borderStrong),
                    ),
                    child: i < current
                        ? Icon(Symbols.check_rounded, size: 16, color: p.onPrimary)
                        : Text(
                            ltr('${i + 1}'),
                            style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: i == current ? p.onPrimary : p.inkSecondary, height: 1),
                          ),
                  ),
                  if (!compact || i == current) ...[
                    const SizedBox(width: Space.xs),
                    Text(
                      steps[i],
                      style: TypeScale.plex(13, weight: i == current ? FontWeight.w600 : FontWeight.w500).copyWith(color: i == current ? p.ink : p.inkSecondary),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Barre d'action collante en bas de l'écran.
class StickyBar extends StatelessWidget {
  const StickyBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return BottomBarPresence(
      child: Container(
        decoration: BoxDecoration(
          color: p.surface,
          border: Border(top: BorderSide(color: p.border)),
        ),
        child: SafeArea(
          top: false,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Breakpoints.content),
              child: Padding(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s), child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Grande carte de choix (Matin / Soir, Facture / Clôture).
class ChoiceCard extends StatelessWidget {
  const ChoiceCard({super.key, required this.icon, required this.title, this.sub, required this.selected, required this.onTap, this.tone = PillTone.primary});

  final IconData icon;
  final String title;
  final String? sub;
  final bool selected;
  final VoidCallback onTap;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final ink = selected ? (p.isDark ? p.ink : p.primary) : p.inkSecondary;
    return Surface(
      onTap: onTap,
      color: selected ? p.primarySoft : null,
      border: selected ? p.primary : null,
      padding: const EdgeInsets.all(Space.l),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 32, color: ink),
          const SizedBox(height: Space.s),
          Text(title, textAlign: TextAlign.center, style: TypeScale.h2.copyWith(fontSize: 18)),
          if (sub != null) Text(sub!, textAlign: TextAlign.center, style: TypeScale.small),
          const SizedBox(height: Space.xs),
          Icon(selected ? Symbols.radio_button_checked_rounded : Symbols.radio_button_unchecked_rounded, color: selected ? ink : p.inkMuted),
        ],
      ),
    );
  }
}

/// « il y a 3 jours », « aujourd'hui », « hier ».
String sinceDays(String? iso) {
  if (iso == null) return tr('jamais');
  final d = DateTime.tryParse(iso);
  if (d == null) return '';
  final today = DateTime.now();
  final days = DateTime(today.year, today.month, today.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  return switch (days) {
    <= 0 => tr('aujourd\'hui'),
    1 => tr('hier'),
    _ => tr('il y a {0} jours', [days]),
  };
}

/// Heure « HH:MM » de maintenant.
String nowTime() {
  final n = DateTime.now();
  return ltr('${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}');
}
