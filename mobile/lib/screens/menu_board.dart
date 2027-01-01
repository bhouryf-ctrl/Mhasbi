import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/illustrations.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/product_card.dart';
import '../ui/tokens.dart';
import 'menu_spy.dart';
import 'service_kit.dart';

/// La carte à toucher, commune à la caisse et à la prise de commande : catégories qui suivent le défilement,
/// une petite touche par article (le plus possible à l'écran), et le ticket en cours ([bar] sur téléphone, [aside] à droite sur grand écran).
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

  /// Affichage choisi, gardé sur l'appareil : grandes photos, ou touches compactes (au départ)
  static const _viewKey = 'menu-view';
  bool _photos = false;
  Set<int> _drawn = const {};

  @override
  void initState() {
    super.initState();
    _drawn = Illustrations.repeated(widget.articles);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final saved = await SessionScope.api(context).storage.read(_viewKey);
      if (mounted && saved == 'photos') setState(() => _photos = true);
    });
  }

  @override
  void didUpdateWidget(MenuBoard old) {
    super.didUpdateWidget(old);
    if (!identical(old.articles, widget.articles)) _drawn = Illustrations.repeated(widget.articles);
  }

  void _switchView() {
    setState(() => _photos = !_photos);
    SessionScope.api(context).storage.write(_viewKey, _photos ? 'photos' : 'compact');
    if (_spy.scroll.hasClients) _spy.scroll.jumpTo(0);
  }

  List<BandAction> get _actions => [
    ...widget.actions,
    _photos
        ? BandAction(icon: Symbols.view_list_rounded, label: tr('Compact'), onTap: _switchView)
        : BandAction(icon: Symbols.grid_view_rounded, label: tr('Photos'), onTap: _switchView),
  ];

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
    // Tablette : les catégories passent au-dessus, la place va aux articles
    final beside = width >= 1200;
    final keys = [?widget.notice, ..._sections(width)];
    if (!wide) {
      return BandPage(
        title: widget.title,
        sub: widget.sub,
        actions: _actions,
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
      actions: _actions,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (beside)
            SizedBox(
              width: 104.0 + side,
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: side - 4, top: 8),
                child: _categories(narrow: true),
              ),
            ),
          Expanded(
            child: Column(
              children: [
                Padding(padding: EdgeInsetsDirectional.fromSTEB(beside ? 14 : side, 12, 18, 4), child: beside ? _searchField(always: true) : _strip()),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _spy.scroll,
                    padding: EdgeInsetsDirectional.fromSTEB(beside ? 14 : side, 8, 18, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, k) in keys.indexed) ...[if (i > 0) const SizedBox(height: 18), k],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: (width >= 1200 ? 340.0 : 280.0) + side,
            child: Padding(padding: EdgeInsetsDirectional.fromSTEB(0, 12, side, 24), child: widget.aside),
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
      return CategoryRail(options: choices, value: _searching ? null : (known ? active : choices.first.key), axis: axis, narrow: narrow, slim: axis == Axis.horizontal, onPick: _goTo);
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
      hintText: tr('Chercher un article'),
      prefixIcon: const Icon(Symbols.search_rounded, size: 22),
      suffixIcon: always && !_searching ? null : IconButton(tooltip: tr('Fermer la recherche'), icon: const Icon(Symbols.close_rounded, size: 22), onPressed: () => _search(false)),
    ),
  );

  Widget _searchButton() {
    final p = Palette.current;
    return IconButton.outlined(
      tooltip: tr('Chercher un article'),
      style: IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        backgroundColor: p.surface,
        side: BorderSide(color: p.pageLine),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
      ),
      onPressed: () => _search(true),
      icon: const Icon(Symbols.search_rounded, size: 22),
    );
  }

  /// Téléphone : bande fixe en haut de l'écran.
  Widget _strip() => _filter.searching
      ? _searchField()
      : Row(
          children: [
            _searchButton(),
            const SizedBox(width: 8),
            Expanded(
              child: ClipRect(
                clipper: const _SideClip(),
                child: _categories(axis: Axis.horizontal),
              ),
            ),
          ],
        );

  /// Chaque catégorie : son nom sur une ligne basse, puis ses articles en dessous, jamais mêlés à ceux d'une autre.
  List<Widget> _sections(double width) {
    if (_searching) return [_keys(width, _filter.pick(widget.articles))];
    final goal = _goal, best = _best(width, goal);
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (goal.isNotEmpty) ...[
            CategoryTitle(label: tr('Objectif du jour'), icon: Symbols.flag_rounded, end: '${_reached(goal)} %'),
            const SizedBox(height: 4),
            _keys(width, goal, goal: true),
            const SizedBox(height: 9),
          ],
          if (best.isNotEmpty) ...[
            CategoryTitle(label: tr('Les plus vendus'), icon: Symbols.star_rounded),
            const SizedBox(height: 4),
            _keys(width, best),
            const SizedBox(height: 9),
          ],
          for (final (i, c) in _choices.indexed)
            Padding(
              key: _spy.keyOf(c.key!),
              padding: EdgeInsets.only(top: i == 0 ? 0 : 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CategoryTitle(category: c.key!, label: c.label),
                  const SizedBox(height: 4),
                  _keys(width, widget.articles.where((a) => MenuFilter.categoryOf(a) == c.key).toList()),
                ],
              ),
            ),
        ],
      ),
    ];
  }

  /// Articles de l'objectif du jour validé, dans l'ordre choisi par le gérant
  List<Json> get _goal => widget.articles.where((a) => a['goal'] != null).toList()..sort((a, b) => ((a['goal'] as Json)['place'] as int).compareTo((b['goal'] as Json)['place'] as int));

  static int _reached(List<Json> goal) {
    var sold = 0, target = 0;
    for (final g in goal.map((a) => a['goal'] as Json)) {
      final t = g['target'] as int;
      target += t;
      sold += (g['sold'] as int).clamp(0, t);
    }
    return target == 0 ? 0 : (sold * 100 / target).floor();
  }

  /// Les plus vendus, en plus de leur place habituelle : rien ne bouge dans la carte. Inutile sur une petite carte, déjà toute à l'écran.
  /// Ceux de l'objectif sont déjà au-dessus : une seule rangée complète alors la carte.
  List<Json> _best(double width, List<Json> goal) {
    if (widget.articles.length <= 15) return const [];
    final top = widget.articles.where((a) => a['top'] != null && a['goal'] == null).toList()..sort((a, b) => (a['top'] as int).compareTo(b['top'] as int));
    return top.length < 3 ? const [] : top.take(width >= 1200 ? 5 : (goal.isEmpty ? 6 : 3)).toList();
  }

  Widget _keys(double width, List<Json> shown, {bool goal = false}) => TileGrid(
    count: shown.length,
    phone: ProductCard.densePerRow(width),
    minWidth: _photos ? ProductCard.photoWidth : ProductCard.denseWidth,
    gap: _photos ? 8 : 5,
    height: _photos ? ProductCard.photoHeight(context) : ProductCard.denseHeight(context),
    apart: true,
    builder: (_, i) => ProductCard(
      article: shown[i],
      dense: !_photos,
      cover: _photos,
      drawn: _drawn.contains(shown[i]['id']),
      goal: goal,
      count: widget.counts[shown[i]['id']] ?? 0,
      onAdd: () => widget.onAdd(shown[i]),
      onRemove: () => widget.onRemove(shown[i]),
    ),
  );
}

/// Coupe la bande sur les côtés seulement : l'ombre des cartes reste entière.
class _SideClip extends CustomClipper<Rect> {
  const _SideClip();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-4, -12, size.width + 20, size.height + 12);

  @override
  bool shouldReclip(_SideClip old) => false;
}
