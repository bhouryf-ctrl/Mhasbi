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
import '../ui/widgets.dart';
import 'article_form.dart';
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

  Future<void> _open(Article? article, _Data data) async {
    final saved = await openSheet<Article>(
      context,
      title: article?.name ?? trade['addItem'],
      builder: (_) => ArticleForm(article: article, products: data.$2, categories: _categories(data.$1), draft: article == null ? _draft : null, onPhoto: _reload),
    );
    if (!mounted) return;
    if (article == null) {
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
        actions: [BandAction(icon: Symbols.add_rounded, label: trade['addItem'], primary: true, guideId: 'catalog.new', onTap: () => _open(null, data))],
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
            ..._cards(data),
            ..._toComplete(data),
          ],
        ],
      );
    },
  );

  List<Widget> _cards(_Data data) {
    final shown = data.$1.where((a) => matches('${a.name} ${a.category ?? ''}', _search.text)).toList();
    if (shown.isEmpty) return [Text(tr('Aucun article trouvé'), style: Txt.body.copyWith(color: Palette.current.inkSecondary))];
    final groups = <String, List<Article>>{};
    for (final a in shown) {
      groups.putIfAbsent(a.category ?? '', () => []).add(a);
    }
    final keys = groups.keys.toList();
    if (MediaQuery.sizeOf(context).width < 900 || keys.length == 1) {
      final biggest = keys.reduce((a, b) => groups[b]!.length > groups[a]!.length ? b : a);
      return [
        for (final k in [biggest, ...keys.where((k) => k != biggest)]) _card(k, groups[k]!, data),
      ];
    }
    // Deux colonnes : la plus longue catégorie à gauche, chaque suivante dans la colonne la plus courte
    keys.sort((a, b) => groups[b]!.length.compareTo(groups[a]!.length));
    final left = <Widget>[], right = <Widget>[];
    var l = 0, r = 0;
    for (final k in keys) {
      final n = groups[k]!.length + 1;
      if (l <= r) {
        left.add(_card(k, groups[k]!, data));
        l += n;
      } else {
        right.add(_card(k, groups[k]!, data));
        r += n;
      }
    }
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 115, child: Stack2(children: left)),
          const SizedBox(width: 18),
          Expanded(flex: 100, child: Stack2(children: right)),
        ],
      ),
    ];
  }

  Widget _card(String category, List<Article> list, _Data data) => Panel(
    title: category.isEmpty ? tr('Sans catégorie') : trServer(category),
    gap: 4,
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
    children: [
      Lines(children: [for (final a in list) _row(a, data)]),
    ],
  );

  Widget _row(Article a, _Data data) {
    final p = Palette.current;
    return Row(
      key: ValueKey(a.id),
      children: [
        Expanded(
          child: Semantics(
            button: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _open(a, data),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 68),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox.square(
                        dimension: 44,
                        child: ArticleImage(articleId: a.id, name: a.name, category: a.category, hasPhoto: a.hasPhoto, iconSize: 22),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(a.name, style: Txt.strong),
                          Text(_economy(a, data.$2), style: Txt.muted),
                          if (!a.visibleOnMenu) Text(tr('Masqué en ligne'), style: Txt.muted.copyWith(color: p.warningInk)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        _PriceCell(article: a, onSave: (text) => _setPrice(a, text)),
      ],
    );
  }

  String _economy(Article a, List<Product> products) {
    if (a.recipe.isEmpty) return trade.hasRecipes ? tr('Recette à compléter') : tr('Stock non suivi');
    final cost = recipeCost([for (final r in a.recipe) (r['productId'] as int, r['quantity'] as int)], products, byWeight: a.soldByWeight);
    if (cost == null) return tr('Coût inconnu');
    final width = MediaQuery.sizeOf(context).width;
    final margin = '${tr('Marge')} ${marginText(a.salePrice, cost, a.vatRate)}';
    return width < 600 || (width >= 900 && width < 1280) ? margin : '${tr('Coût')} ${dtPlain(cost)}   $margin';
  }

  /// Ce qui manque sur la carte, en bas de page.
  List<Widget> _toComplete(_Data data) {
    final noRecipe = data.$1.where((a) => a.recipe.isEmpty).toList();
    final hidden = data.$1.where((a) => !a.visibleOnMenu).toList();
    final noPhoto = data.$1.where((a) => !a.hasPhoto).toList();
    MoreLine line(IconData icon, String label, List<Article> list) => MoreLine(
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
