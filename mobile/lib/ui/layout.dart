import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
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
  const PageBody({super.key, required this.children, this.bottom = Space.xl, this.controller, this.top = Space.l});

  final List<Widget> children;
  final double bottom;
  final double top;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final side = box.maxWidth > Breakpoints.content + 2 * Space.l ? (box.maxWidth - Breakpoints.content) / 2 : (box.maxWidth >= Breakpoints.tablet ? Space.l : Space.m);
      return ListView(controller: controller, physics: const AlwaysScrollableScrollPhysics(), padding: EdgeInsets.fromLTRB(side, top, side, bottom), children: children);
    },
  );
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
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border))),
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
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(width: 2, color: i == selected ? strong : Colors.transparent))),
                      child: Text(label, style: TypeScale.table.copyWith(fontWeight: i == selected ? FontWeight.w600 : FontWeight.w400, color: i == selected ? strong : p.inkSecondary)),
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
  const ResponsiveGrid({super.key, required this.children, this.phone = 2, this.tablet = 3, this.desktop = 4, this.gap = Space.s});

  final List<Widget> children;
  final int phone;
  final int tablet;
  final int desktop;
  final double gap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      var cols = w >= 860 ? desktop : (w >= 520 ? tablet : phone);
      cols = math.max(1, math.min(cols, children.length));
      final cell = (w - gap * (cols - 1)) / cols;
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i += cols) {
        final slice = children.sublist(i, math.min(i + cols, children.length));
        rows.add(
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < cols; j++) ...[if (j > 0) SizedBox(width: gap), SizedBox(width: cell, child: j < slice.length ? slice[j] : const SizedBox())],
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

/// Bande de 3 ou 4 indicateurs sous l'en-tête.
class KpiStrip extends StatelessWidget {
  const KpiStrip({super.key, required this.items});

  final List<Widget> items;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.m, bottom: Space.m),
    child: ResponsiveGrid(phone: 2, tablet: items.length > 3 ? 2 : 3, desktop: items.length, children: items),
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

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final (soft, ink) = StatusPill.colors(tone);
    final colored = tone != PillTone.neutral;
    return Surface(
      onTap: onTap,
      color: selected ? soft : null,
      border: selected ? ink.withValues(alpha: 0.6) : null,
      padding: const EdgeInsets.all(Space.m),
      semanticLabel: label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: colored ? soft : p.surfaceAlt, borderRadius: BorderRadius.circular(Radii.field)),
                  child: Icon(icon, size: 18, color: colored ? ink : p.inkSecondary),
                ),
                const SizedBox(width: Space.xs),
              ],
              Expanded(
                child: Text(label.toUpperCase(), style: TypeScale.label, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
              if (onTap != null) Icon(Symbols.filter_list_rounded, size: 16, color: selected ? ink : p.inkMuted),
            ],
          ),
          const SizedBox(height: Space.s),
          if (money != null)
            CountUp(
              value: money!,
              builder: (context, v) => Amount(v.round(), size: big ? 30 : 24, color: colored ? ink : null),
            )
          else
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(value ?? '—', maxLines: 1, style: TypeScale.bricolage(big ? 30 : 24, weight: 700).copyWith(color: colored ? ink : p.ink)),
            ),
          if (note != null) ...[const SizedBox(height: Space.xxs), Text(note!, style: TypeScale.small, maxLines: 2, overflow: TextOverflow.ellipsis)],
          if (child != null) ...[const SizedBox(height: Space.xs), child!],
        ],
      ),
    );
  }
}

/// Tuile d'action : icône dans une pastille colorée, titre, sous-titre d'une ligne, flèche.
class ActionCard extends StatefulWidget {
  const ActionCard({super.key, required this.icon, required this.title, this.sub, required this.onTap, this.tone = PillTone.primary, this.voice = false, this.locked = false, this.guideId});

  final IconData icon;
  final String title;
  final String? sub;
  final VoidCallback? onTap;
  final PillTone tone;

  /// Action à la voix : pastille micro mise en valeur, onde au survol.
  final bool voice;
  final bool locked;
  final String? guideId;

  @override
  State<ActionCard> createState() => _ActionCardState();
}

class _ActionCardState extends State<ActionCard> with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  void _hover(bool on) {
    if (!widget.voice || Motion.reduced(context)) return;
    on
        ? _wave.repeat()
        : (_wave
            ..stop()
            ..value = 0);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final (soft, ink) = StatusPill.colors(widget.tone);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final pastille = SizedBox(
      width: 48,
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.voice)
            AnimatedBuilder(
              animation: _wave,
              builder: (context, _) => CustomPaint(size: const Size(48, 48), painter: _WavePainter(_wave.value, ink)),
            ),
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: widget.voice ? p.accent : soft,
              borderRadius: BorderRadius.circular(Radii.card),
            ),
            child: Icon(widget.locked ? Symbols.lock_rounded : widget.icon, size: 24, color: widget.voice ? const Color(0xFF1F1B16) : ink),
          ),
        ],
      ),
    );
    final card = MouseRegion(
      onEnter: (_) => _hover(true),
      onExit: (_) => _hover(false),
      child: Surface(
        onTap: widget.onTap,
        padding: const EdgeInsets.all(Space.m),
        semanticLabel: widget.title,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                pastille,
                const Spacer(),
                Icon(rtl ? Symbols.arrow_back_rounded : Symbols.arrow_forward_rounded, size: 20, color: p.inkMuted),
              ],
            ),
            const SizedBox(height: Space.s),
            Text(widget.title, style: TypeScale.h3.copyWith(fontSize: 15), maxLines: 2, overflow: TextOverflow.ellipsis),
            if (widget.sub != null) Text(widget.sub!, style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
    return widget.guideId == null ? card : GuideTarget(widget.guideId!, child: card);
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.t, this.color);

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (t == 0) return;
    final c = size.center(Offset.zero);
    for (final k in [0.0, 0.5]) {
      final v = (t + k) % 1;
      canvas.drawCircle(
        c,
        22 + v * 12,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color.withValues(alpha: (1 - v) * 0.5),
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.t != t;
}

/// Grille de tuiles d'action : 2 par ligne sur téléphone, jusqu'à 4 sur ordinateur.
class ActionGrid extends StatelessWidget {
  const ActionGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.m, bottom: Space.m),
    child: ResponsiveGrid(phone: 2, tablet: children.length >= 4 ? 4 : children.length, desktop: math.min(4, children.length), children: children),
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
          const SizedBox(width: Space.l),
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
    final (soft, ink) = StatusPill.colors(tone);
    return Padding(
      padding: const EdgeInsets.only(top: Space.m),
      child: Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(Radii.field)),
                    child: Icon(icon, size: 18, color: ink),
                  ),
                  const SizedBox(width: Space.xs),
                ],
                Expanded(child: Text(title, style: TypeScale.h3)),
              ],
            ),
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
    return Container(
      margin: const EdgeInsets.only(bottom: Space.s),
      padding: const EdgeInsets.all(Space.s),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: p.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(color: p.primarySoft, shape: BoxShape.circle),
            child: Icon(icon, size: 16, color: p.isDark ? p.primary : p.primaryHover),
          ),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) Text(title!, style: TypeScale.plex(14, weight: FontWeight.w600)),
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
        shape: StadiumBorder(side: BorderSide(color: selected ? Colors.transparent : p.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: Space.xxs)],
                Text(
                  label,
                  style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: fg, height: 1.2),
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

/// Jauge circulaire (fiabilité, progression) avec le pourcentage au centre.
class RingGauge extends StatelessWidget {
  const RingGauge({super.key, required this.value, this.size = 96, this.color, this.label, this.stroke = 9});

  final double value;
  final double size;
  final Color? color;
  final String? label;
  final double stroke;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final v = value.clamp(0, 1).toDouble();
    final c = color ?? (v >= 0.7 ? p.success : (v >= 0.4 ? p.accent : p.danger));
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: v),
      duration: Motion.of(context, Motion.count),
      curve: Motion.curve,
      builder: (context, t, _) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(t, c, p.surfaceAlt, stroke),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(ltr('${(t * 100).round()} %'), style: TypeScale.bricolage(size * 0.22, weight: 700)),
                if (label != null) Text(label!, style: TypeScale.small.copyWith(fontSize: 11)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.v, this.color, this.track, this.stroke);

  final double v;
  final Color color;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, base..color = track);
    if (v > 0) canvas.drawArc(r, -math.pi / 2, math.pi * 2 * v, false, base..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.v != v || old.color != color;
}

/// Part d'un graphique (anneau, barre segmentée).
class Slice {
  const Slice(this.label, this.value, this.color);

  final String label;
  final num value;
  final Color color;
}

/// Graphique en anneau avec légende.
class DonutChart extends StatelessWidget {
  const DonutChart({super.key, required this.slices, this.size = 140, this.center});

  final List<Slice> slices;
  final double size;
  final Widget? center;

  @override
  Widget build(BuildContext context) {
    final total = slices.fold<num>(0, (a, s) => a + s.value);
    final ring = TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.of(context, Motion.count),
      curve: Motion.curve,
      builder: (context, t, _) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _DonutPainter(slices, total, t, Palette.current.surfaceAlt),
          child: Center(child: center),
        ),
      ),
    );
    return Wrap(
      spacing: Space.l,
      runSpacing: Space.m,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ring,
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final s in slices)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: s.color, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: Space.xs),
                      Expanded(
                        child: Text(s.label, style: TypeScale.plex(13), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      Text(ltr(total == 0 ? '0 %' : '${(s.value * 100 / total).round()} %'), style: TypeScale.number.copyWith(fontSize: 13)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.slices, this.total, this.t, this.track);

  final List<Slice> slices;
  final num total;
  final double t;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 18.0;
    final r = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(r, 0, math.pi * 2, false, paint..color = track);
    if (total <= 0) return;
    var start = -math.pi / 2;
    for (final s in slices) {
      final sweep = math.pi * 2 * (s.value / total) * t;
      if (sweep > 0) canvas.drawArc(r, start, math.max(0, sweep - 0.02), false, paint..color = s.color);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => old.t != t || old.total != total;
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
          LevelGauge(value: ratio(expected), color: p.primary.withValues(alpha: 0.55), height: 7),
          const SizedBox(height: 2),
          LevelGauge(value: ratio(actual), color: p.terracotta, height: 7),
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
  if (has(['charbon', 'chicha', 'jirak', 'tabac', 'mo3assel', 'narguil', 'foil', 'aluminium'])) return Kind('chicha', tr('Chicha'), Symbols.local_fire_department_rounded, PillTone.terracotta);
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
    final (soft, ink) = StatusPill.colors(kind.tone);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(size * 0.3)),
      child: Icon(kind.icon, size: size * 0.55, color: ink),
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
                  color: i <= current ? p.accent : p.border,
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
                            style: TypeScale.plex(13, weight: FontWeight.w700).copyWith(color: i == current ? p.onPrimary : p.inkSecondary, height: 1),
                          ),
                  ),
                  if (!compact || i == current) ...[
                    const SizedBox(width: Space.xs),
                    Text(
                      steps[i],
                      style: TypeScale.plex(13, weight: i == current ? FontWeight.w700 : FontWeight.w500).copyWith(color: i == current ? p.ink : p.inkSecondary),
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
          boxShadow: Shadows.md,
        ),
        child: SafeArea(
          top: false,
          child: Center(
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
    final (soft, ink) = StatusPill.colors(tone);
    return Surface(
      onTap: onTap,
      color: selected ? soft : null,
      border: selected ? ink : null,
      padding: const EdgeInsets.all(Space.l),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: selected ? p.surface : soft, shape: BoxShape.circle),
            child: Icon(icon, size: 34, color: ink),
          ),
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
