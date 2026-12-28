import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import 'band_tiles.dart';
import 'layout.dart';
import 'page_bar.dart';
import 'pastrami.dart';
import 'space_dock.dart' show DockScope;
import 'tokens.dart';

/// Ce que le bandeau demande à l'application : ouvrir le menu (téléphone, tablette) et le nom d'une page du menu.
class ShellScope extends InheritedWidget {
  const ShellScope({super.key, required this.openMenu, required this.titleOf, this.shortcuts = const [], required super.child});

  /// null : pas de menu à ouvrir (ordinateur)
  final VoidCallback? openMenu;
  final String? Function(String? id) titleOf;

  /// Raccourcis de l'espace en cours, dans le bandeau de son tableau de bord.
  final List<BandAction> shortcuts;

  static ShellScope? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ShellScope>();

  @override
  bool updateShouldNotify(ShellScope old) =>
      (openMenu == null) != (old.openMenu == null) || shortcuts.length != old.shortcuts.length || (shortcuts.isNotEmpty && shortcuts.first.label != old.shortcuts.first.label);
}

/// Un bouton du bandeau. Un seul par page est [primary] (safran). [guideId] : identifiant que Pastrami peut montrer.
class BandAction {
  const BandAction({required this.icon, required this.label, required this.onTap, this.primary = false, this.guideId, this.sub});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final String? guideId;

  /// Précision sous le nom, sur la grande tuile d'un tableau de bord seulement.
  final String? sub;
}

/// Bandeau bleu nuit d'une page : titre, boutons, Pastrami au bout de la ligne du titre.
/// Téléphone, et tableaux de bord : titre puis boutons ; ailleurs, à partir de 900 px : une seule ligne de 80 px.
class PageBand extends StatelessWidget {
  const PageBand({super.key, required this.title, this.sub, this.actions = const [], this.others = const [], this.home = false, this.onBack, this.ring});

  /// Part atteinte (objectif du jour), en anneau à côté du titre : part et libellé.
  final (double, String)? ring;

  final String title;
  final String? sub;
  final List<BandAction> actions;

  /// Boutons déjà construits (écrans pas encore repris) ; leurs couleurs suivent le bandeau.
  final List<Widget> others;

  /// Tableau de bord : les raccourcis en tuiles ([BandTiles]).
  final bool home;

  /// Remplace le retour habituel (sous-page tenue par l'écran lui-même)
  final VoidCallback? onBack;

  static const _light = Color(0xFFFFFFFF);
  static const _pill = Color(0x1FFFFFFF);
  static const _pillEdge = Color(0x33FFFFFF);
  static const _onGold = Color(0xFF1F1B16);

  /// Bas du dernier bandeau dessiné : les messages se posent juste dessous.
  static final _keys = <GlobalKey>[];
  static double bottomOf(BuildContext context) {
    final safe = MediaQuery.maybePaddingOf(context)?.top ?? 0;
    for (final key in _keys.reversed) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      if (!(ModalRoute.of(key.currentContext!)?.isCurrent ?? true)) continue;
      final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
      return bottom < safe ? safe : bottom;
    }
    return safe;
  }

  static TextStyle _title(bool wide) => TypeScale.plex(wide ? 24 : 22).copyWith(color: _light, height: 1.2, fontWeight: FontWeight.w700);

  /// Retour, ou menu quand la page est la première (téléphone, tablette).
  static Widget? _lead(BuildContext context, VoidCallback? onBack) {
    if (onBack != null || showsBack(context)) {
      return IconButton(tooltip: MaterialLocalizations.of(context).backButtonTooltip, onPressed: onBack ?? () => Navigator.maybePop(context), icon: const Icon(Symbols.arrow_back_rounded, size: 24));
    }
    final menu = ShellScope.of(context)?.openMenu;
    if (menu == null) return null;
    return IconButton(tooltip: tr('Menu'), onPressed: menu, icon: const Icon(Symbols.menu_rounded, size: 24));
  }

  /// Boutons ordinaires posés dans le bandeau : pastilles claires, le bouton plein devient safran.
  static ThemeData theme(BuildContext context) {
    final p = Palette.current;
    ButtonStyle pill(Color back, Color ink, Color edge) => ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 13)),
      backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? _pill : back),
      foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? const Color(0x99FFFFFF) : ink),
      iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? const Color(0x99FFFFFF) : ink),
      side: WidgetStateProperty.resolveWith((s) => BorderSide(color: s.contains(WidgetState.disabled) ? Colors.transparent : edge)),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      textStyle: WidgetStatePropertyAll(TypeScale.plex(15, weight: FontWeight.w600).copyWith(color: null, height: 1.15)),
      elevation: const WidgetStatePropertyAll(0),
      overlayColor: WidgetStatePropertyAll(ink.withValues(alpha: 0.12)),
    );
    final light = pill(_pill, _light, _pillEdge);
    return Theme.of(context).copyWith(
      filledButtonTheme: FilledButtonThemeData(style: pill(p.accent, _onGold, p.accent)),
      outlinedButtonTheme: OutlinedButtonThemeData(style: light),
      textButtonTheme: TextButtonThemeData(style: light),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: _light, minimumSize: const Size(44, 44)),
      ),
      iconTheme: const IconThemeData(color: _light, size: 22),
    );
  }

  @override
  Widget build(BuildContext context) => _BandFrame(
    child: Builder(
      builder: (context) {
        final p = Palette.current;
        final width = MediaQuery.sizeOf(context).width;
        final phone = width < Breakpoints.tablet;
        final wide = width >= 900;
        final row = wide && !home;
        final side = phone ? 14.0 : (width >= Breakpoints.desktop ? Space.l : 20.0);
        final lead = _lead(context, onBack);
        final head = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(header: true, child: Text(title, style: _title(wide))),
            if (sub != null)
              Text(
                sub!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TypeScale.plex(14).copyWith(color: const Color(0xFFD3D9E8)),
              ),
          ],
        );
        const help = _BandHelp();
        // Trois boutons sur un téléphone : seul le premier garde son icône, tout tient sur deux lignes au plus
        final tight = phone;
        final bare = tight && actions.length > 2;
        Widget pill(BandAction a) {
          final button = Semantics(
            button: true,
            child: Material(
              color: a.primary ? p.accent : _pill,
              shape: StadiumBorder(side: BorderSide(color: a.primary ? p.accent : _pillEdge)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: a.onTap,
                child: Opacity(
                  opacity: a.onTap == null ? 0.6 : 1,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: EdgeInsets.symmetric(horizontal: tight ? 10 : 13, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (!bare || a.primary) ...[Icon(a.icon, size: 20, color: a.primary ? _onGold : _light), SizedBox(width: tight ? 5 : 6)],
                        Flexible(
                          child: Text(
                            a.label,
                            style: TypeScale.plex(tight ? 14 : 15, weight: FontWeight.w600).copyWith(color: a.primary ? _onGold : _light, height: 1.15),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          return a.guideId == null ? button : GuideTarget(a.guideId!, child: button);
        }

        final Widget? pills;
        if (actions.isEmpty && others.isEmpty) {
          pills = null;
        } else if (home) {
          pills = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BandTiles(actions: actions),
              for (final o in others)
                Padding(
                  padding: const EdgeInsets.only(top: Space.xs),
                  child: o,
                ),
            ],
          );
        } else {
          pills = Wrap(spacing: Space.xs, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [for (final a in actions) pill(a), ...others]);
        }
        return Container(
          width: double.infinity,
          constraints: BoxConstraints(minHeight: wide ? 80 : 0),
          padding: EdgeInsetsDirectional.fromSTEB(lead == null ? side : side - 10, wide ? 14 : 8, side - 5, wide ? 14 : 12),
          child: row
              ? Row(
                  children: [
                    if (lead != null) ...[lead, const SizedBox(width: Space.xxs)],
                    Expanded(child: head),
                    if (pills != null) ...[
                      const SizedBox(width: Space.m),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: width * 0.55),
                        child: pills,
                      ),
                    ],
                    const SizedBox(width: Space.xs),
                    help,
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        children: [
                          if (lead != null) ...[lead, const SizedBox(width: 2)],
                          Expanded(child: head),
                          if (ring != null) _Ring(share: ring!.$1, label: ring!.$2),
                          help,
                        ],
                      ),
                    ),
                    if (pills != null)
                      Padding(
                        padding: EdgeInsetsDirectional.only(start: lead == null ? 0 : 10, end: 5, top: Space.xs),
                        child: pills,
                      ),
                  ],
                ),
        );
      },
    ),
  );
}

/// Bandeau à hauteur fixe d'un écran à titre simple ([PageBar]) : retour ou menu, titre, actions, Pastrami.
class BandBar extends StatelessWidget {
  const BandBar({super.key, required this.title, this.actions = const []});

  final Widget title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => _BandFrame(
    below: Space.xs,
    child: Builder(
      builder: (context) {
        final width = MediaQuery.sizeOf(context).width;
        final side = width < Breakpoints.tablet ? 14.0 : (width >= Breakpoints.desktop ? Space.l : 20.0);
        final lead = PageBand._lead(context, null);
        return SizedBox(
          height: 64,
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: lead == null ? side : side - 10, end: side - 5),
            child: Row(
              children: [
                if (lead != null) ...[lead, const SizedBox(width: 2)],
                Expanded(
                  // Un titre long passe sur deux lignes, un peu plus petit, au lieu d'être coupé
                  child: DefaultTextStyle.merge(
                    style: PageBand._title(width >= 900),
                    child: Semantics(
                      header: true,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: title),
                      ),
                    ),
                  ),
                ),
                ...actions,
                const _BandHelp(),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Anneau d'objectif : la part atteinte en moutarde.
class _Ring extends StatelessWidget {
  const _Ring({required this.share, required this.label});

  final double share;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final percent = '${(share * 100).round()} %';
    return Semantics(
      label: '$percent $label',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: Space.xs, end: Space.xxs),
        child: SizedBox.square(
          dimension: 76,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CircularProgressIndicator(value: share.clamp(0, 1).toDouble(), strokeWidth: 8, strokeCap: StrokeCap.round, color: p.accent, backgroundColor: p.nightBar.withValues(alpha: 0.45)),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      percent,
                      textDirection: TextDirection.ltr,
                      style: TypeScale.plex(16, weight: FontWeight.w600).copyWith(color: PageBand._light, height: 1.1),
                    ),
                    Text(label, style: TypeScale.plex(13).copyWith(color: p.nightInk, height: 1.1)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pastrami au bout de la ligne du titre, quand il n'est pas déjà à côté du dock (téléphone, page avec une barre d'action).
class _BandHelp extends StatelessWidget {
  const _BandHelp();

  @override
  Widget build(BuildContext context) => DockScope.helpShown(context)
      ? const SizedBox(width: Space.xs)
      : PastramiHelp(
          builder: (context, open, news) => IconButton(
            tooltip: tr('Demander à Pastrami'),
            onPressed: open,
            icon: ExcludeSemantics(child: PastramiFace(size: 36, still: true, tip: news)),
          ),
        );
}

/// Fond bleu nuit, jusque sous la barre d'état du téléphone, et les couleurs des boutons posés dessus.
class _BandFrame extends StatefulWidget {
  const _BandFrame({required this.child, this.below = 0});

  /// Espace sous le bandeau, sur ordinateur, quand la page colle à lui.
  final double below;

  final Widget child;

  @override
  State<_BandFrame> createState() => _BandFrameState();
}

class _BandFrameState extends State<_BandFrame> {
  final _key = GlobalKey(debugLabel: 'bandeau');

  @override
  void initState() {
    super.initState();
    PageBand._keys.add(_key);
  }

  @override
  void dispose() {
    PageBand._keys.remove(_key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Ordinateur : un grand bloc arrondi, posé dans la page ; ailleurs, toute la largeur
    final block = MediaQuery.sizeOf(context).width >= Breakpoints.desktop;
    final band = Material(
      key: _key,
      color: Palette.current.hero,
      borderRadius: block ? BorderRadius.circular(Radii.hero) : null,
      child: SafeArea(
        bottom: false,
        child: Theme(data: PageBand.theme(context), child: widget.child),
      ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: block ? Padding(padding: EdgeInsets.fromLTRB(Space.l, Space.m, Space.l, widget.below), child: band) : band,
    );
  }
}

/// Page entière : bandeau, contenu qui défile avec lui, barre d'action fixe en bas s'il y en a une.
class BandPage extends StatelessWidget {
  const BandPage({
    super.key,
    required this.title,
    this.sub,
    this.actions = const [],
    this.home = false,
    this.ring,
    this.onBack,
    this.children,
    this.body,
    this.pinned,
    this.bar,
    this.onRefresh,
    this.controller,
    this.maxWidth = Breakpoints.content,
  }) : assert((children == null) != (body == null));

  final String title;
  final String? sub;
  final List<BandAction> actions;
  final bool home;
  final (double, String)? ring;
  final VoidCallback? onBack;

  /// Contenu : des blocs empilés, 14 px entre eux (18 px sur ordinateur).
  final List<Widget>? children;

  /// Contenu qui gère sa hauteur (deux colonnes fixes, plan de salle) : le bandeau reste alors en place.
  final Widget? body;

  /// Reste en haut de l'écran quand le bandeau est passé (catégories de la caisse sur téléphone).
  final Widget? pinned;

  /// Barre d'action toujours visible (total, « Enregistrer »).
  final Widget? bar;
  final Future<void> Function()? onRefresh;
  final ScrollController? controller;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final desktop = width >= Breakpoints.desktop;
    final side = width < Breakpoints.tablet ? 14.0 : (desktop ? Space.l : 20.0);
    final band = PageBand(title: title, sub: sub, actions: actions, home: home, onBack: onBack, ring: ring);
    final gap = desktop ? 18.0 : 14.0;
    Widget page;
    if (body != null) {
      page = Column(
        children: [
          band,
          Expanded(child: body!),
        ],
      );
    } else {
      final content = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Padding(
            padding: EdgeInsets.fromLTRB(side, pinned != null ? 4 : (desktop ? 20 : 14), side, desktop ? 40 : 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, c) in children!.indexed) ...[if (i > 0) SizedBox(height: gap), c],
              ],
            ),
          ),
        ),
      );
      if (pinned != null) {
        final top = MediaQuery.paddingOf(context).top;
        page = CustomScrollView(
          controller: controller,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // La barre d'état du téléphone garde son fond : la zone fixe se pose dessous
            PinnedHeaderSliver(
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle.light,
                child: Container(height: top, color: Palette.current.hero),
              ),
            ),
            SliverToBoxAdapter(
              child: MediaQuery.removePadding(context: context, removeTop: true, child: band),
            ),
            PinnedHeaderSliver(
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Padding(padding: EdgeInsets.fromLTRB(side, 10, side, 8), child: pinned),
              ),
            ),
            SliverToBoxAdapter(child: content),
          ],
        );
      } else {
        page = SingleChildScrollView(
          controller: controller,
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [band, content]),
        );
      }
      if (onRefresh != null) page = RefreshIndicator(onRefresh: onRefresh!, child: page);
    }
    return Scaffold(
      body: page,
      bottomNavigationBar: bar == null ? null : StickyBar(child: bar!),
    );
  }
}
