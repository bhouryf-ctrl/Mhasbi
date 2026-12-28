import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/product_card.dart';
import '../ui/tokens.dart';
import 'menu_spy.dart';
import 'service_kit.dart';

/// La carte à toucher, commune à la caisse et à la prise de commande : catégories qui suivent le défilement,
/// une carte par article, et le ticket en cours ([bar] sur téléphone, [aside] à droite sur grand écran).
class MenuBoard extends StatefulWidget {
  const MenuBoard({
    super.key,
    required this.title,
    required this.articles,
    required this.counts,
    required this.onAdd,
    required this.onRemove,
    required this.bar,
    required this.aside,
    this.sub,
    this.actions = const [],
    this.notice,
    this.onRefresh,
  });

  final String title;
  final String? sub;
  final List<BandAction> actions;
  final List<Json> articles;

  /// Déjà choisis, par article
  final Map<int, int> counts;
  final ValueChanged<Json> onAdd;
  final ValueChanged<Json> onRemove;
  final Widget bar;
  final Widget aside;

  /// Message au-dessus des articles
  final Widget? notice;
  final Future<void> Function()? onRefresh;

  @override
  State<MenuBoard> createState() => _MenuBoardState();
}

class _MenuBoardState extends State<MenuBoard> {
  final _filter = MenuFilter();
  final _spy = MenuSpy();

  @override
  void dispose() {
    _filter.dispose();
    _spy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final keys = [?widget.notice, ..._sections(width)];
    if (!wide) {
      return BandPage(
        title: widget.title,
        sub: widget.sub,
        actions: widget.actions,
        onRefresh: widget.onRefresh,
        controller: _spy.scroll,
        pinned: _strip(),
        bar: widget.bar,
        children: keys,
      );
    }
    final side = width >= Breakpoints.desktop ? Space.l : 20.0;
    return BandPage(
      title: widget.title,
        sub: widget.sub,
      actions: widget.actions,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: (width >= 1280 ? 208.0 : 104.0) + side,
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: side - 4, top: 16),
              child: _rail(narrow: width < 1280),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              controller: _spy.scroll,
              padding: const EdgeInsetsDirectional.fromSTEB(14, 20, 18, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, k) in keys.indexed) ...[if (i > 0) const SizedBox(height: 18), k],
                ],
              ),
            ),
          ),
          SizedBox(
            width: (width >= 1200 ? 340.0 : 280.0) + side,
            child: Padding(padding: EdgeInsetsDirectional.fromSTEB(0, 20, side, 24), child: widget.aside),
          ),
        ],
      ),
    );
  }

  // ---- Catégories : elles suivent le défilement des articles

  bool get _searching => _filter.search.text.trim().isNotEmpty;

  List<CategoryChoice> get _choices => [for (final c in MenuFilter.categories(widget.articles)) (key: c, label: trServer(c), count: widget.articles.where((a) => MenuFilter.categoryOf(a) == c).length)];

  Widget _categories({Axis axis = Axis.vertical, bool narrow = false}) => ValueListenableBuilder<String?>(
    valueListenable: _spy.active,
    builder: (context, active, _) {
      final choices = _choices;
      final known = choices.any((c) => c.key == active);
      return CategoryRail(options: choices, value: _searching ? null : (known ? active : choices.first.key), axis: axis, narrow: narrow, onPick: _goTo);
    },
  );

  /// Une catégorie touchée : la recherche se ferme et la page va à ses articles.
  void _goTo(String? category) {
    if (_filter.searching || _searching) setState(_filter.reset);
    final still = MediaQuery.disableAnimationsOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && category != null) _spy.jump(category, still: still);
    });
  }

  void _search(bool open) {
    setState(() => open ? _filter.searching = true : _filter.reset());
    if (_spy.scroll.hasClients) _spy.scroll.jumpTo(0);
  }

  /// [always] : champ toujours affiché, sans croix tant qu'il est vide
  Widget _searchField({bool always = false}) => TextField(
    controller: _filter.search,
    autofocus: !always,
    onChanged: (_) {
      setState(() {});
      if (_spy.scroll.hasClients) _spy.scroll.jumpTo(0);
    },
    decoration: InputDecoration(
      hintText: tr('Chercher'),
      prefixIcon: const Icon(Symbols.search_rounded, size: 22),
      suffixIcon: always && !_searching ? null : IconButton(tooltip: tr('Fermer la recherche'), icon: const Icon(Symbols.close_rounded, size: 22), onPressed: () => _search(false)),
    ),
  );

  Widget _searchButton() {
    final p = Palette.current;
    return IconButton.outlined(
      tooltip: tr('Chercher un article'),
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: p.surface,
        side: BorderSide(color: p.pageLine),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
      ),
      onPressed: () => _search(true),
      icon: const Icon(Symbols.search_rounded, size: 22),
    );
  }

  /// Ordinateur et tablette : colonne fixe à côté des articles.
  Widget _rail({required bool narrow}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(padding: const EdgeInsets.all(4), child: narrow ? _searchButton() : _searchField(always: true)),
      const SizedBox(height: 4),
      Expanded(child: _categories(narrow: narrow)),
    ],
  );

  /// Téléphone : bande fixe en haut de l'écran.
  Widget _strip() => _filter.searching
      ? _searchField()
      : Row(
          children: [
            _searchButton(),
            const SizedBox(width: 10),
            Expanded(
              child: ClipRect(
                clipper: const _SideClip(),
                child: _categories(axis: Axis.horizontal),
              ),
            ),
          ],
        );

  List<Widget> _sections(double width) {
    final narrowSearch = _filter.searching && width >= 900 && width < 1280;
    if (_searching) return [if (narrowSearch) _searchField(), _keys(width, _filter.pick(widget.articles), sub: true)];
    return [
      if (narrowSearch) _searchField(),
      for (final c in _choices)
        Column(
          key: _spy.keyOf(c.key!),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text(c.label, style: Txt.h2)),
            const SizedBox(height: 8),
            // Dessinée à part : le défilement la déplace sans la redessiner
            RepaintBoundary(child: _keys(width, widget.articles.where((a) => MenuFilter.categoryOf(a) == c.key).toList())),
          ],
        ),
    ];
  }

  /// [sub] : la catégorie sous le nom, utile seulement dans les résultats d'une recherche.
  Widget _keys(double width, List<Json> shown, {bool sub = false}) {
    return TileGrid(
      count: shown.length,
      phone: width < 340 ? 1 : 2,
      minWidth: ProductCard.minWidth,
      gap: width >= 900 ? 10 : 8,
      height: ProductCard.heightOf(context),
      builder: (_, i) => ProductCard(
        article: shown[i],
        count: widget.counts[shown[i]['id']] ?? 0,
        sub: sub ? trServer(MenuFilter.categoryOf(shown[i])) : null,
        onAdd: () => widget.onAdd(shown[i]),
        onRemove: () => widget.onRemove(shown[i]),
      ),
    );
  }
}

/// Coupe la bande sur les côtés seulement : l'ombre des cartes reste entière.
class _SideClip extends CustomClipper<Rect> {
  const _SideClip();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-4, -12, size.width + 20, size.height + 12);

  @override
  bool shouldReclip(_SideClip old) => false;
}
