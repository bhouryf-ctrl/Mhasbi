import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/article_image.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/product_card.dart';
import '../ui/widgets.dart';
import 'article_form.dart';
import 'fixed_menu_form.dart';
import 'price_rules_screen.dart';
import 'service_kit.dart' show TileGrid;
import 'shelf_parts.dart';

export 'article_form.dart' show ArticleEditor;

/// « Carte et prix » : les articles vendus par catégorie, leur coût, leur marge, et le prix modifiable dans la ligne.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

typedef _Data = (List<Article>, List<Product>);

class _CatalogScreenState extends State<CatalogScreen> {
  final _loader = GlobalKey<BandLoaderState<_Data>>();
  final _search = TextEditingController();
  late final Draft _draft = Draft(SessionScope.api(context).storage, draftKey(context, 'article-new'));

  /// Article commencé puis laissé
  Json? _pending;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _readDraft());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _readDraft() async {
    if (!mounted) return;
    final d = await _draft.read();
    if (mounted) setState(() => _pending = d);
  }

  Future<void> _reload() async => _loader.currentState?.reload();

  Future<_Data> _load() async {
    final api = SessionScope.api(context);
    final r = await Future.wait([api.get('/api/articles'), api.get('/api/products')]);
    return ((r[0] as List).cast<Json>().map(Article.fromJson).toList(), (r[1] as List).cast<Json>().map(Product.fromJson).toList());
  }

  static List<String> _categories(List<Article> all) => {
    for (final a in all)
      if (a.category != null) a.category!,
  }.toList()..sort();

  Future<void> _open(Article? article, _Data data, {bool menu = false}) async {
    menu = menu || isFixedMenu(article);
    final saved = await openSheet<Article>(
      context,
      title: article?.name ?? (menu ? tr('Menu à prix fixe') : trade['addItem']),
      builder: (_) => menu
          ? FixedMenuForm(menu: article, articles: data.$1, onPhoto: _reload)
          : ArticleForm(article: article, products: data.$2, categories: _categories(data.$1), draft: article == null ? _draft : null, onPhoto: _reload),
    );
    if (!mounted) return;
    if (article == null && !menu) {
      // La dernière frappe est écrite un instant après
      await Future<void>.delayed(const Duration(milliseconds: 350));
      await _readDraft();
    }
    if (saved == null) return;
    await _reload();
    if (!mounted) return;
    showDone(context, article == null ? tr('Article ajouté : {0}', [saved.name]) : tr('Article modifié : {0}', [saved.name]), onUndo: article == null ? null : () => _restore(article));
  }

  /// « Annuler » : l'article reprend ses valeurs d'avant.
  Future<void> _restore(Article a) async {
    try {
      await SessionScope.api(context).patch('/api/articles/${a.id}', {
        'name': a.name,
        'category': a.category ?? '',
        'salePrice': a.salePrice,
        'vatRate': a.vatRate,
        'description': a.description ?? '',
        'visibleOnMenu': a.visibleOnMenu,
        'soldByWeight': a.soldByWeight,
        'options': a.options,
        'station': a.station,
        'recipe': [
          for (final r in a.recipe) {'productId': r['productId'], 'quantity': r['quantity']},
        ],
      });
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _dropDraft() {
    final kept = _pending!;
    setState(() => _pending = null);
    _draft.clear();
    showDone(
      context,
      tr('Brouillon supprimé'),
      onUndo: () {
        if (!mounted) return;
        setState(() => _pending = kept);
        _draft
          ..save(() => kept)
          ..flush(() => kept);
      },
    );
  }

  /// Prix saisi dans la ligne. false : la ligne reprend l'ancien prix.
  Future<bool> _setPrice(Article a, String text) async {
    final (value, wrong) = readPrice(text);
    if (value == null) {
      showDone(context, '${tr('Prix non modifié.')} ${wrong ?? tr('Écrivez un montant.')}');
      return false;
    }
    if (value == a.salePrice) return false;
    var price = value;
    if (oddPrice(value, a.salePrice)) {
      final sure = await askPrice(context, a.name, value, a.salePrice);
      if (sure == null || !mounted) return false;
      price = sure;
    }
    return _patchPrice(a, price, undo: a.salePrice);
  }

  Future<bool> _patchPrice(Article a, int price, {int? undo}) async {
    try {
      await SessionScope.api(context).patch('/api/articles/${a.id}', {'salePrice': price});
      if (!mounted) return true;
      if (undo != null) showDone(context, '${a.name} : ${dtPlain(undo)} → ${dt(price)}', onUndo: () => _patchPrice(a, undo));
      await _reload();
      return true;
    } catch (e) {
      if (mounted) showError(context, e);
      return false;
    }
  }

  // ---- Disponible ou grisé

  /// L'interrupteur d'un article : grisé partout où il se commande, ou remis en vente.
  Future<void> _switch(Article a, bool on) async {
    if (on) return _setState(a, 'available', undo: a.outByStock ? null : (a.backTomorrow ? 'today' : 'off'));
    final state = await openSheet<String>(
      context,
      title: tr('{0} : indisponible', [a.name]),
      builder: (c) => Lines(
        children: [
          Line(lead: const Icon(Symbols.today_rounded, size: 24), title: tr('Aujourd\'hui seulement'), sub: tr('Il revient tout seul demain.'), onTap: () => Navigator.pop(c, 'today')),
          Line(lead: const Icon(Symbols.block_rounded, size: 24), title: tr('Jusqu\'à ce que je le remette'), sub: tr('Vous le remettez en vente ici.'), onTap: () => Navigator.pop(c, 'off')),
        ],
      ),
    );
    if (state != null && mounted) await _setState(a, state, undo: 'available');
  }

  Future<void> _setState(Article a, String state, {String? undo}) async {
    try {
      final api = SessionScope.api(context);
      final now = Article.fromJson(await api.put('/api/articles/${a.id}/availability', {'state': state}) as Json);
      if (!mounted) return;
      showDone(
        context,
        state == 'available' ? [tr('{0} : de nouveau en vente.', [a.name]), if (now.keptOnSale) tr('Pensez à corriger le stock : {0}.', [now.missing.join(', ')])].join(' ') : tr('{0} : grisé sur la carte', [a.name]),
        onUndo: undo == null ? null : () => _setState(a, undo),
      );
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  static List<Article> _short(List<Article> all) => all.where((a) => a.missing.isNotEmpty && !a.keptOnSale).toList();

  /// Le propriétaire laisse le stock griser les articles ; avant d'allumer, il voit lesquels le seraient tout de suite.
  Future<void> _auto(bool on, List<Article> all) async {
    final short = _short(all);
    if (on && short.isNotEmpty) {
      final sure = await confirmSheet(
        context,
        title: tr('Griser d\'après le stock ?'),
        text: tr('D\'après votre stock, ces articles seraient grisés tout de suite :'),
        content: Lines(children: [for (final a in short) Line(title: a.name, sub: tr('Il manque : {0}', [a.missing.join(', ')]))]),
        ok: tr('Griser'),
      );
      if (!sure || !mounted) return;
    }
    final session = SessionScope.of(context);
    try {
      await session.api.patch('/api/settings', {'stockHidesArticles': on});
      await session.refreshMe();
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Widget? _availability(_Data data) {
    final me = SessionScope.of(context).me;
    final out = data.$1.where((a) => a.unavailable).toList();
    final owner = me?.isOwner ?? false;
    if (!owner && out.isEmpty) return null;
    final auto = me?.stockHidesArticles ?? false;
    final short = _short(data.$1);
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xxs),
      children: [
        Lines(
          children: [
            if (owner)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: auto,
                onChanged: (v) => _auto(v, data.$1),
                title: Text(tr('Griser quand le stock est vide'), style: Txt.body.copyWith(fontWeight: FontWeight.w500)),
                subtitle: Text(
                  !auto && short.isNotEmpty ? tr('Stock vide aujourd\'hui : {0}', [short.map((a) => a.name).join(', ')]) : tr('L\'article revient tout seul quand le stock est rempli.'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Txt.muted,
                ),
              ),
            if (out.isNotEmpty) _list(Symbols.block_rounded, tr('Indisponibles'), out, data),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => BandLoader<_Data>(
    key: _loader,
    title: trade['listTitle'],
    load: _load,
    builder: (context, data, reload) {
      final (articles, products) = data;
      final draftName = (_pending?['name'] as String? ?? '').trim();
      return BandPage(
        title: trade['listTitle'],
        onRefresh: reload,
        actions: [
          BandAction(icon: Symbols.add_rounded, label: trade['addItem'], primary: true, guideId: 'catalog.new', onTap: () => _open(null, data)),
          if (trade.list('courses').isNotEmpty) BandAction(icon: Symbols.restaurant_menu_rounded, label: tr('Menu à prix fixe'), onTap: () => _open(null, data, menu: true)),
          BandAction(
            icon: Symbols.schedule_rounded,
            label: tr('Prix selon l\'heure'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PriceRulesScreen())),
          ),
        ],
        children: [
          if (_pending != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Note(draftName.isEmpty ? tr('Article en cours') : '${tr('Article en cours')} : $draftName', action: tr('Reprendre'), onAction: () => _open(null, data)),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Quiet(tr('Supprimer'), onTap: _dropDraft),
                ),
              ],
            ),
          if (articles.isEmpty)
            Solo(
              child: Blank(icon: Symbols.menu_book_rounded, title: tr('Aucun article')),
            )
          else ...[
            SearchBox(label: tr('Chercher un article'), controller: _search, onChanged: (_) => setState(() {})),
            ?_availability(data),
            ..._cards(data),
            ..._toComplete(data),
          ],
        ],
      );
    },
  );

  String? _category;

  static String _keyOf(Article a) => a.category ?? '';
  static String _titleOf(String category) => category.isEmpty ? tr('Sans catégorie') : trServer(category);

  List<Widget> _cards(_Data data) {
    final all = data.$1;
    final keys = {for (final a in all) _keyOf(a)}.toList();
    final searching = _search.text.trim().isNotEmpty;
    final category = searching || !keys.contains(_category) ? null : _category;
    final shown = all.where((a) => (category == null || _keyOf(a) == category) && matches('${a.name} ${a.category ?? ''}', _search.text)).toList();
    final groups = <String, List<Article>>{};
    for (final a in shown) {
      groups.putIfAbsent(_keyOf(a), () => []).add(a);
    }
    return [
      if (!searching && keys.length > 1)
        CategoryCards(
          options: [(key: null, label: tr('Tout'), count: all.length), for (final k in keys) (key: k, label: _titleOf(k), count: all.where((a) => _keyOf(a) == k).length)],
          value: category,
          onPick: (k) => setState(() => _category = k),
        ),
      if (shown.isEmpty) Text(tr('Aucun article trouvé'), style: Txt.body.copyWith(color: Palette.current.inkSecondary)),
      for (final MapEntry(key: k, value: list) in groups.entries)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(header: true, child: Text(_titleOf(k), style: Txt.mid)),
            ),
            TileGrid(count: list.length, phone: 1, minWidth: 262, gap: 12, height: 146, builder: (_, i) => _tile(list[i], data)),
          ],
        ),
    ];
  }

  /// Une carte : photo, nom, marge ; le prix se corrige sur place, le reste ouvre la fiche.
  Widget _tile(Article a, _Data data) {
    final p = Palette.current;
    return Material(
      key: ValueKey(a.id),
      color: p.surface,
      elevation: p.isDark ? 0 : Shadows.card,
      shadowColor: p.shadow.withValues(alpha: 0.28),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(a, data),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Greyed(
                      out: a.unavailable,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox.square(
                          dimension: 64,
                          child: ArticleImage(articleId: a.id, name: a.name, category: a.category, hasPhoto: a.hasPhoto, iconSize: 28),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Flexible(
                            child: Text(a.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Txt.strong.copyWith(height: 1.2, color: a.unavailable ? p.inkSecondary : null)),
                          ),
                          const SizedBox(height: 2),
                          _tileNote(a, data.$2),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  _PriceCell(article: a, onSave: (text) => _setPrice(a, text)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      a.unavailable ? tr('Indisponible') : (a.visibleOnMenu ? tr('Disponible') : tr('Masqué en ligne')),
                      maxLines: 2,
                      textAlign: TextAlign.end,
                      style: Txt.muted.copyWith(height: 1.15, color: a.unavailable || !a.visibleOnMenu ? p.warningInk : null),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Semantics(
                    label: '${tr('Disponible')} : ${a.name}',
                    child: Switch(value: !a.unavailable, onChanged: (v) => _switch(a, v)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Sous le nom : pourquoi l'article est grisé, ce qui manque en stock, sinon sa marge.
  Widget _tileNote(Article a, List<Product> products) {
    final (text, warn) = a.outByStock || (!a.unavailable && a.missing.isNotEmpty)
        ? (tr('Stock vide : {0}', [a.missing.join(', ')]), true)
        : a.unavailable
        ? (a.backTomorrow ? tr('Il revient demain') : tr('Jusqu\'à ce que vous le remettiez'), true)
        : (_economy(a, products), false);
    return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.muted.copyWith(color: warn ? Palette.current.warningInk : null));
  }

  String _economy(Article a, List<Product> products) {
    if (isFixedMenu(a)) return tr('Menu à prix fixe');
    if (a.recipe.isEmpty) return trade.hasRecipes ? tr('Recette à compléter') : tr('Stock non suivi');
    final cost = recipeCost([for (final r in a.recipe) (r['productId'] as int, r['quantity'] as int)], products, byWeight: a.soldByWeight);
    if (cost == null) return tr('Coût inconnu');
    return '${tr('Marge')} ${marginText(a.salePrice, cost, a.vatRate)}';
  }

  /// « Indisponibles : 3 », qui ouvre la liste.
  MoreLine _list(IconData icon, String label, List<Article> list, _Data data) => MoreLine(
    icon,
    '$label : ${list.length}',
    () => openSheet<void>(
      context,
      title: label,
      builder: (sheet) => Lines(
        children: [
          for (final a in list)
            Line(
              title: a.name,
              value: dt(a.salePrice),
              onTap: () {
                Navigator.pop(sheet);
                _open(a, data);
              },
            ),
        ],
      ),
    ),
  );

  /// Ce qui manque sur la carte, en bas de page.
  List<Widget> _toComplete(_Data data) {
    final noRecipe = data.$1.where((a) => a.recipe.isEmpty && !isFixedMenu(a)).toList();
    final hidden = data.$1.where((a) => !a.visibleOnMenu).toList();
    final noPhoto = data.$1.where((a) => !a.hasPhoto).toList();
    MoreLine line(IconData icon, String label, List<Article> list) => _list(icon, label, list, data);
    final items = [
      if (noRecipe.isNotEmpty) line(Symbols.receipt_long_rounded, trade.hasRecipes ? tr('Recettes à compléter') : tr('Stock non suivi'), noRecipe),
      if (hidden.isNotEmpty) line(Symbols.visibility_off_rounded, tr('Masqués en ligne'), hidden),
      if (noPhoto.isNotEmpty) line(Symbols.image_rounded, tr('Sans votre photo'), noPhoto),
    ];
    return [if (items.isNotEmpty) MorePanel(items: items)];
  }
}

/// Prix dans la ligne : enregistré en quittant le champ ou avec Entrée.
class _PriceCell extends StatefulWidget {
  const _PriceCell({required this.article, required this.onSave});

  final Article article;
  final Future<bool> Function(String text) onSave;

  @override
  State<_PriceCell> createState() => _PriceCellState();
}

class _PriceCellState extends State<_PriceCell> {
  late final _text = TextEditingController(text: dtPlain(widget.article.salePrice));
  late final _focus = FocusNode()..addListener(_moved);
  bool _busy = false;

  void _moved() {
    if (_focus.hasFocus) {
      _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    } else {
      _save();
    }
  }

  @override
  void didUpdateWidget(_PriceCell old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && !_busy) _text.text = dtPlain(widget.article.salePrice);
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _text.text == dtPlain(widget.article.salePrice)) return;
    _busy = true;
    await widget.onSave(_text.text);
    _busy = false;
    if (mounted && !_focus.hasFocus) _text.text = dtPlain(widget.article.salePrice);
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return SizedBox(
      width: (MediaQuery.sizeOf(context).width < 360 ? 98 : 112) * (scale < 1 ? 1 : scale.clamp(1, 1.35)),
      child: Semantics(
        label: '${tr('Prix')} : ${widget.article.name}',
        child: TextField(
          controller: _text,
          focusNode: _focus,
          textAlign: TextAlign.end,
          textDirection: TextDirection.ltr,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.done,
          style: Txt.strong,
          decoration: InputDecoration(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            suffixText: widget.article.soldByWeight ? ' $currency/kg' : '  $currency',
            suffixStyle: Txt.muted,
          ),
        ),
      ),
    );
  }
}
