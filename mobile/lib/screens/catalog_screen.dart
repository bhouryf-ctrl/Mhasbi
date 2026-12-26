import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/article_image.dart';
import '../ui/widgets.dart';
import 'dish_options.dart';
import 'stock_screen.dart' show ProductThumb;

/// « Carte et prix » : les articles vendus (prix, TVA, recette, photo, menu public)
/// et les seuils d'alerte des produits du stock.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  var _loader = GlobalKey<LoaderState<(List<Article>, List<Product>)>>();
  bool _products = false;

  void _reload() => setState(() => _loader = GlobalKey());

  Future<void> _edit(Article? article, List<Article> all, List<Product> products) async {
    final changed = await Navigator.push<Article>(
      context,
      MaterialPageRoute(
        builder: (_) => ArticleEditor(article: article, products: products, categories: _categories(all)),
      ),
    );
    if (changed != null) _reload();
  }

  static List<String> _categories(List<Article> all) => {
    for (final a in all)
      if (a.category != null) a.category!,
  }.toList()..sort();

  String _query = '';
  String? _category;
  String _filter = 'all';
  String _sort = 'category';
  bool _grid = false;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final me = SessionScope.of(context).me;
    final transforms = me?.transformsProducts ?? true;
    final title = trade['listTitle'];
    return Scaffold(
      body: Loader<(List<Article>, List<Product>)>(
        key: _loader,
        load: () async {
          final r = await Future.wait([api.get('/api/articles'), api.get('/api/products')]);
          return ((r[0] as List).cast<Json>().map(Article.fromJson).toList(), (r[1] as List).cast<Json>().map(Product.fromJson).toList());
        },
        builder: (context, data, reload) {
          final (articles, products) = data;
          final hidden = articles.where((a) => !a.visibleOnMenu).length;
          final noRecipe = articles.where((a) => a.recipe.isEmpty).toList();
          final noPhoto = articles.where((a) => !a.hasPhoto).toList();
          final low = products.where((p) => p.belowThreshold).toList();
          final categories = _categories(articles);
          final prices = [for (final a in articles) a.salePrice]..sort();
          return PageBody(
            children: [
              PageHeader(
                title: title,
                subtitle: trade['listSub'],
                actions: [
                  GuideTarget(
                    'catalog.new',
                    child: FilledButton.icon(onPressed: () => _edit(null, articles, products), icon: const Icon(Symbols.add_rounded, size: 20), label: Text(trade['addItem'])),
                  ),
                ],
              ),
              KpiStrip(
                items: [
                  Kpi(
                    label: tr('Articles'),
                    value: ltr('${articles.length}'),
                    icon: Symbols.restaurant_menu_rounded,
                    big: true,
                    note: tr('{0} catégorie(s)', [categories.length]),
                    selected: !_products && _filter == 'all',
                    onTap: () => setState(() => (_products = false, _filter = 'all')),
                  ),
                  Kpi(
                    label: tr('En ligne pour les clients'),
                    value: ltr('${articles.length - hidden}'),
                    icon: Symbols.qr_code_2_rounded,
                    tone: hidden > 0 ? PillTone.warning : PillTone.success,
                    note: hidden > 0 ? tr('{0} masqué(s)', [hidden]) : tr('tout est affiché'),
                    selected: !_products && _filter == 'hidden',
                    onTap: hidden == 0 ? null : () => setState(() => (_products = false, _filter = _filter == 'hidden' ? 'all' : 'hidden')),
                  ),
                  Kpi(
                    label: transforms ? tr('Sans recette') : tr('Stock non suivi'),
                    value: ltr('${noRecipe.length}'),
                    icon: Symbols.receipt_rounded,
                    tone: noRecipe.isEmpty ? PillTone.success : PillTone.accent,
                    note: noRecipe.isEmpty ? tr('le stock suit chaque vente') : tr('le stock ne baisse pas à la vente'),
                    selected: !_products && _filter == 'recipe',
                    onTap: noRecipe.isEmpty ? null : () => setState(() => (_products = false, _filter = _filter == 'recipe' ? 'all' : 'recipe')),
                  ),
                  Kpi(
                    label: tr('Prix'),
                    value: prices.isEmpty ? '—' : ltr('${dt(prices.first)} – ${dt(prices.last)}'),
                    icon: Symbols.sell_rounded,
                    note: prices.isEmpty ? null : tr('du moins cher au plus cher'),
                  ),
                ],
              ),
              TwoPane(
                main: [
                  Wrap(
                    spacing: Space.xs,
                    runSpacing: Space.xs,
                    children: [
                      FilterPill(label: tr('Articles vendus'), icon: Symbols.restaurant_menu_rounded, count: articles.length, selected: !_products, onTap: () => setState(() => _products = false)),
                      FilterPill(label: tr('Seuils du stock'), icon: Symbols.inventory_2_rounded, count: products.length, selected: _products, onTap: () => setState(() => _products = true)),
                    ],
                  ),
                  const SizedBox(height: Space.s),
                  if (_products) ..._productList(products) else ..._articleList(articles, products, categories),
                ],
                side: [
                  if (_products)
                    SideCard(
                      title: tr('Sous le seuil'),
                      icon: Symbols.warning_amber_rounded,
                      tone: low.isEmpty ? PillTone.success : PillTone.warning,
                      children: [
                        if (low.isEmpty) Text(tr('Tout est au-dessus du seuil.'), style: TypeScale.small),
                        for (final p in low.take(6)) _sideRow(p.name, p.display, () => _editThreshold(p)),
                      ],
                    )
                  else ...[
                    SideCard(
                      title: tr('À compléter'),
                      icon: Symbols.checklist_rounded,
                      tone: noRecipe.isEmpty && noPhoto.isEmpty ? PillTone.success : PillTone.accent,
                      children: [
                        if (noRecipe.isEmpty && noPhoto.isEmpty)
                          Text((trade.hasRecipes ? tr('Tous vos articles ont une recette et votre photo.') : tr('Tous vos articles ont un stock suivi et votre photo.')), style: TypeScale.small),
                        if (noRecipe.isNotEmpty) ...[
                          Text(transforms ? tr('Sans recette') : tr('Stock non suivi'), style: TypeScale.plex(13, weight: FontWeight.w600)),
                          for (final a in noRecipe.take(4)) _sideRow(a.name, dt(a.salePrice), () => _edit(a, articles, products)),
                          const SizedBox(height: Space.xs),
                        ],
                        if (noPhoto.isNotEmpty) ...[
                          Text(tr('Sans votre photo'), style: TypeScale.plex(13, weight: FontWeight.w600)),
                          for (final a in noPhoto.take(4)) _sideRow(a.name, dt(a.salePrice), () => _edit(a, articles, products)),
                        ],
                      ],
                    ),
                    InfoHint(
                      (trade.hasRecipes
                          ? tr('La recette dit ce qui sort du stock à chaque vente. Sans elle, le stock et le contrôle anti-fuite ne voient pas cet article.')
                          : tr('Activez le suivi du stock de chaque article. Sans lui, le contrôle anti-fuite ne voit pas cet article.')),
                      icon: Symbols.lightbulb_rounded,
                    ),
                  ],
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _sideRow(String label, String value, VoidCallback onTap) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(Radii.field),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TypeScale.plex(14), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          Text(value, style: TypeScale.small),
        ],
      ),
    ),
  );

  Widget _thumb(Article a, double size) => ClipRRect(
    borderRadius: BorderRadius.circular(Radii.field),
    child: SizedBox.square(
      dimension: size,
      child: ArticleImage(articleId: a.id, name: a.name, category: a.category, hasPhoto: a.hasPhoto, iconSize: size * 0.5),
    ),
  );

  List<Widget> _pills(Article a) => [
    if (!a.visibleOnMenu) StatusPill(tr('masqué en ligne'), tone: PillTone.warning, dense: true),
    if (a.recipe.isEmpty) StatusPill(SessionScope.of(context).me?.transformsProducts ?? true ? tr('sans recette') : tr('stock non suivi'), tone: PillTone.accent, dense: true),
  ];

  List<Widget> _articleList(List<Article> all, List<Product> products, List<String> categories) {
    final q = _query.toLowerCase();
    final shown = all.where((a) {
      if (q.isNotEmpty && !a.name.toLowerCase().contains(q) && !(a.category ?? '').toLowerCase().contains(q)) return false;
      if (_category != null && (a.category ?? '') != _category) return false;
      return switch (_filter) {
        'hidden' => !a.visibleOnMenu,
        'recipe' => a.recipe.isEmpty,
        _ => true,
      };
    }).toList();
    shown.sort(
      (a, b) => switch (_sort) {
        'name' => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        'price' => b.salePrice.compareTo(a.salePrice),
        _ => (a.category ?? '~').compareTo(b.category ?? '~'),
      },
    );
    final toolbar = ListToolbar(
      hint: tr('Rechercher un article'),
      onSearch: (v) => setState(() => _query = v.trim()),
      filters: [
        FilterPill(label: tr('Toutes'), count: all.length, selected: _category == null, onTap: () => setState(() => _category = null)),
        for (final c in categories)
          FilterPill(label: trServer(c), count: all.where((a) => a.category == c).length, selected: _category == c, onTap: () => setState(() => _category = _category == c ? null : c)),
      ],
      sorts: [('category', tr('Catégorie')), ('name', tr('Nom')), ('price', tr('Prix'))],
      sort: _sort,
      onSort: (v) => setState(() => _sort = v),
      grid: _grid,
      onGrid: (v) => setState(() => _grid = v),
    );
    if (all.isEmpty) {
      return [
        EmptyState(
          title: tr('Aucun article pour l\'instant'),
          message: (trade.hasRecipes ? tr('Ajoutez vos articles : nom, prix et, si besoin, la recette.') : tr('Ajoutez vos articles : nom, prix et stock.')),
          art: EmptyArt.cup,
          action: trade['addItem'],
          onAction: () => _edit(null, all, products),
        ),
      ];
    }
    if (shown.isEmpty) return [toolbar, EmptyState(title: tr('Aucun article trouvé.'), art: EmptyArt.notebook, compact: true)];
    if (_grid) {
      return [
        toolbar,
        ResponsiveGrid(
          phone: 2,
          tablet: 3,
          desktop: 3,
          children: [
            for (final a in shown)
              Surface(
                onTap: () => _edit(a, all, products),
                padding: const EdgeInsets.all(Space.s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: 4 / 3,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(Radii.field),
                        child: ArticleImage(articleId: a.id, name: a.name, category: a.category, hasPhoto: a.hasPhoto, iconSize: 36),
                      ),
                    ),
                    const SizedBox(height: Space.s),
                    Text(a.name, style: TypeScale.h3, maxLines: 2, overflow: TextOverflow.ellipsis),
                    Text(trServer(a.category ?? tr('Sans catégorie')), style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: Space.xs),
                    Amount(a.salePrice, size: 20),
                    if (_pills(a).isNotEmpty) ...[const SizedBox(height: Space.xs), Wrap(spacing: Space.xxs, runSpacing: Space.xxs, children: _pills(a))],
                  ],
                ),
              ),
          ],
        ),
      ];
    }
    Widget row(Article a) => InkWell(
      borderRadius: BorderRadius.circular(Radii.field),
      onTap: () => _edit(a, all, products),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.s),
        child: Row(
          children: [
            _thumb(a, 48),
            const SizedBox(width: Space.s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    a.name,
                    style: TypeScale.plex(15, weight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    [
                      tr('TVA {0} %', [a.vatRate]),
                      if (a.recipe.isNotEmpty) trade.hasRecipes ? tr('{0} ingrédient(s)', [a.recipe.length]) : tr('Stock suivi'),
                    ].join(' · '),
                    style: TypeScale.small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (_pills(a).isNotEmpty) ...[const SizedBox(height: Space.xxs), Wrap(spacing: Space.xxs, runSpacing: Space.xxs, children: _pills(a))],
                ],
              ),
            ),
            const SizedBox(width: Space.s),
            Amount(a.salePrice, size: 16),
            const SizedBox(width: Space.xxs),
            Icon(Symbols.chevron_right_rounded, size: 20, color: Palette.current.inkMuted),
          ],
        ),
      ),
    );
    Widget block(List<Article> list) => Surface(
      padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xxs),
      child: Column(
        children: [
          for (var i = 0; i < list.length; i++) ...[if (i > 0) const Divider(height: 1), row(list[i])],
        ],
      ),
    );
    if (_sort != 'category') return [toolbar, block(shown)];
    final byCategory = <String, List<Article>>{};
    for (final a in shown) {
      byCategory.putIfAbsent(a.category ?? tr('Sans catégorie'), () => []).add(a);
    }
    return [
      toolbar,
      for (final e in byCategory.entries) ...[
        Padding(
          padding: const EdgeInsets.only(top: Space.s, bottom: Space.xs),
          child: Text('${trServer(e.key)} · ${e.value.length}', style: TypeScale.h3),
        ),
        block(e.value),
      ],
    ];
  }

  List<Widget> _productList(List<Product> products) {
    final q = _query.toLowerCase();
    final shown = products.where((p) => p.name.toLowerCase().contains(q)).toList();
    return [
      InfoHint(tr('Une alerte « Stock bas » apparaît sur l\'accueil quand un produit passe sous son seuil.'), icon: Symbols.notifications_none_rounded),
      ListToolbar(hint: tr('Rechercher un produit'), onSearch: (v) => setState(() => _query = v.trim())),
      if (shown.isEmpty)
        EmptyState(title: tr('Aucun produit trouvé.'), art: EmptyArt.notebook, compact: true)
      else
        Surface(
          padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xxs),
          child: Column(
            children: [
              for (var i = 0; i < shown.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                InkWell(
                  borderRadius: BorderRadius.circular(Radii.field),
                  onTap: () => _editThreshold(shown[i]),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.s),
                    child: Row(
                      children: [
                        ProductThumb(shown[i].name, size: 40),
                        const SizedBox(width: Space.s),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                shown[i].name,
                                style: TypeScale.plex(15, weight: FontWeight.w600),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(tr('En stock : {0}', [shown[i].display]), style: TypeScale.small),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              shown[i].minThreshold == 0 ? tr('Pas de seuil') : quantity(shown[i].minThreshold, shown[i].unit),
                              style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: shown[i].belowThreshold ? Palette.current.dangerInk : null),
                            ),
                            if (shown[i].belowThreshold) StatusPill(tr('Sous le seuil'), tone: PillTone.accent, dense: true) else Text(tr('seuil'), style: TypeScale.small),
                          ],
                        ),
                        const SizedBox(width: Space.xxs),
                        Icon(Symbols.edit_rounded, size: 18, color: Palette.current.inkMuted),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
    ];
  }

  Future<void> _editThreshold(Product p) async {
    final input = TextEditingController(text: p.minThreshold == 0 ? '' : countText(p.minThreshold, p.unit));
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Seuil d\'alerte : {0}', [p.name])),
        content: TextField(
          controller: input,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
          decoration: InputDecoration(labelText: tr('Alerter sous'), suffixText: countUnit(p.unit), helperText: tr('Laissez vide pour ne pas être alerté.')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () async {
              final value = input.text.trim().isEmpty ? 0 : parseCount(input.text, p.unit);
              if (value == null) return;
              try {
                await SessionScope.api(context).patch('/api/products/${p.id}', {'minThreshold': value});
                if (context.mounted) Navigator.pop(context, true);
              } catch (e) {
                if (context.mounted) showError(context, e);
              }
            },
            child: Text(tr('Enregistrer')),
          ),
        ],
      ),
    );
    if (saved == true) {
      if (mounted) showDone(context, tr('Seuil enregistré.'));
      _reload();
    }
  }
}

/// Création ou modification d'un article : nom, catégorie, prix TTC, TVA, menu public,
/// recette (produits sortis du stock à chaque vente) et photo.
class ArticleEditor extends StatefulWidget {
  const ArticleEditor({super.key, this.article, required this.products, this.categories = const [], this.initialName, this.initialPrice});

  final Article? article;
  final List<Product> products;
  final List<String> categories;

  /// Nom proposé à la création (par exemple le libellé lu sur le ticket de caisse).
  final String? initialName;

  /// Prix proposé à la création, en millimes.
  final int? initialPrice;

  @override
  State<ArticleEditor> createState() => _ArticleEditorState();
}

class _RecipeLine {
  _RecipeLine(this.productId, int quantity) : quantity = TextEditingController(text: quantity == 0 ? '' : '$quantity');

  int? productId;
  final TextEditingController quantity;
}

class _ArticleEditorState extends State<ArticleEditor> {
  final _form = GlobalKey<FormState>();
  late Article? _article = widget.article;
  late final _name = TextEditingController(text: widget.article?.name ?? widget.initialName);
  late final _category = TextEditingController(text: widget.article?.category);
  late final _price = TextEditingController(text: dtInput(widget.article?.salePrice ?? widget.initialPrice));
  late final _description = TextEditingController(text: widget.article?.description);

  late int _vat = widget.article?.vatRate ?? 19;
  late bool _visible = widget.article?.visibleOnMenu ?? true;
  late bool _byWeight = widget.article?.soldByWeight ?? false;
  late final _options = [for (final g in widget.article?.options ?? const <Json>[]) OptionGroup.fromJson(g)];

  /// Commerce qui revend : chaque vente retire un article du stock
  late bool _stocked = widget.article == null || widget.article!.recipe.isNotEmpty;
  final _inStock = TextEditingController();
  final _unitCost = TextEditingController();
  late String? _station = widget.article?.station;
  late final List<_RecipeLine> _recipe = [for (final r in widget.article?.recipe ?? const <Json>[]) _RecipeLine(r['productId'] as int, r['quantity'] as int)];

  @override
  void dispose() {
    for (final c in [_name, _category, _price, _description, _inStock, _unitCost]) {
      c.dispose();
    }
    for (final l in _recipe) {
      l.quantity.dispose();
    }
    for (final g in _options) {
      g.dispose();
    }
    super.dispose();
  }

  Product? _product(int? id) => widget.products.where((p) => p.id == id).firstOrNull;

  /// Coût des ingrédients d'une portion, au coût moyen du stock (null si un coût manque).
  int? get _cost {
    var total = 0.0;
    for (final l in _recipe) {
      final p = _product(l.productId);
      final q = int.tryParse(l.quantity.text) ?? 0;
      if (p == null || q == 0) continue;
      if (p.quantity <= 0) return null;
      total += p.value / p.quantity * q;
    }
    return total.round();
  }

  /// Quantité en rayon : pièces, ou grammes pour un article vendu au poids (saisi en kilos)
  int? get _startQuantity {
    final text = _inStock.text.trim().replaceAll(',', '.');
    if (text.isEmpty) return null;
    return _byWeight ? ((double.tryParse(text) ?? 0) * 1000).round() : int.tryParse(text);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final transforms = SessionScope.of(context).me?.transformsProducts ?? true;
    final body = <String, Object?>{
      'name': _name.text.trim(),
      'category': _category.text.trim(),
      'salePrice': parseDt(_price.text),
      'vatRate': _vat,
      'description': _description.text.trim(),
      'visibleOnMenu': _visible,
      'soldByWeight': _byWeight,
      'options': [for (final g in _options) ?g.body],
      'station': _station,
      if (transforms)
        'recipe': [
          for (final l in _recipe)
            if (l.productId != null && (int.tryParse(l.quantity.text) ?? 0) > 0) {'productId': l.productId, 'quantity': int.parse(l.quantity.text)},
        ]
      else
        'stock': _stocked ? {'quantity': ?_startQuantity, 'unitCost': ?parseDt(_unitCost.text)} : null,
    };
    final api = SessionScope.api(context);
    final json = _article == null ? await api.post('/api/articles', body) : await api.patch('/api/articles/${_article!.id}', body);
    final saved = Article.fromJson(json as Json);
    if (!mounted) return;
    showDone(context, _article == null ? tr('Article créé.') : tr('Article enregistré.'));
    Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final a = _article;
    // Les catégories déjà créées d'abord, puis celles du métier, à toucher si elles conviennent
    final suggestions = {...widget.categories, ...trade.list('categories')};
    final transforms = SessionScope.of(context).me?.transformsProducts ?? true;
    final price = parseDt(_price.text) ?? 0;
    final cost = _cost;
    // Marge sur le prix hors taxes
    final priceExclTax = price / (1 + _vat / 100);
    return Scaffold(
      appBar: PageBar(title: Text(a == null ? trade['addItem'] : a.name)),
      body: Form(
        key: _form,
        child: ScreenList(
          bottom: 40,
          children: [
            if (a != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(Radii.card),
                child: SizedBox(
                  height: 170,
                  child: ArticleImage(articleId: a.id, name: a.name, category: a.category, hasPhoto: a.hasPhoto, iconSize: 64),
                ),
              ),
              const SizedBox(height: 8),
              ArticlePhotoActions(
                articleId: a.id,
                hasPhoto: a.hasPhoto,
                onChanged: () async {
                  final all = (await SessionScope.api(context).get('/api/articles') as List).cast<Json>().map(Article.fromJson);
                  if (mounted) setState(() => _article = all.firstWhere((x) => x.id == a.id, orElse: () => a));
                },
              ),
            ],
            SectionTitle(trade['itemTitle']),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: tr('Nom'), hintText: trade['exampleItem'].isEmpty ? null : tr('Ex. : {0}', [trade['exampleItem']])),
              validator: (v) => (v ?? '').trim().isEmpty ? tr('Nom obligatoire') : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _category,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: tr('Catégorie')),
            ),
            if (suggestions.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final c in suggestions) ChoiceChip(label: Text(trServer(c)), selected: _category.text == c, onSelected: (_) => setState(() => _category.text = c))],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: MoneyField(controller: _price, label: tr('Prix de vente TTC'), onChanged: (_) => setState(() {})),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 110,
                  child: DropdownButtonFormField<int>(
                    initialValue: [0, 7, 13, 19].contains(_vat) ? _vat : null,
                    decoration: InputDecoration(labelText: tr('TVA')),
                    items: [
                      for (final r in [0, 7, 13, 19]) DropdownMenuItem(value: r, child: Text('$r %')),
                    ],
                    onChanged: (v) => setState(() => _vat = v ?? _vat),
                  ),
                ),
              ],
            ),
            if (widget.article != null && _vat != widget.article!.vatRate) ...[
              const SizedBox(height: 6),
              Text(
                widget.article!.vatRate == 0
                    ? tr('Les ventes à 0 % pas encore déclarées prendront aussi ce taux.')
                    : tr('Ce taux vaut pour les ventes du mois en cours et les suivantes. Les mois passés gardent le leur.'),
                style: TypeScale.small,
              ),
            ],
            const SizedBox(height: 10),
            TextFormField(
              controller: _description,
              maxLines: 2,
              decoration: InputDecoration(labelText: tr('Description (montrée aux clients)')),
            ),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _visible, onChanged: (v) => setState(() => _visible = v), title: Text(tr('Visible en ligne par les clients'))),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _byWeight,
              onChanged: (v) => setState(() => _byWeight = v),
              title: Text(tr('Vendu au poids')),
              subtitle: Text(
                (trade.hasRecipes
                    ? tr('Le prix de vente est au kilo ; la caisse demande les grammes. La recette est pour 1 g vendu.')
                    : tr('Le prix de vente est au kilo ; la caisse demande les grammes.')),
              ),
            ),
            if (!_byWeight) ...[
              SectionTitle(tr('Options à la commande')),
              OptionsEditor(groups: _options),
              if (SessionScope.of(context).me?.tablesExist ?? false) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: _station,
                  decoration: InputDecoration(labelText: tr('Lieu de préparation')),
                  items: [
                    DropdownMenuItem(
                      value: null,
                      child: Text(a?.defaultStation == null ? tr('D\'après la catégorie') : tr('D\'après la catégorie ({0})', [trade[a!.defaultStation == 'bar' ? 'bar' : 'kitchen']])),
                    ),
                    DropdownMenuItem(value: 'kitchen', child: Text(trade['kitchen'])),
                    DropdownMenuItem(value: 'bar', child: Text(trade['bar'])),
                    DropdownMenuItem(value: 'none', child: Text(tr('Rien à préparer'))),
                  ],
                  onChanged: (v) => setState(() => _station = v),
                ),
              ],
            ],
            if (transforms) ...[
              SectionTitle(tr('Recette (pour une portion)')),
              Text(tr('Ces quantités sortent du stock à chaque vente de l\'article.'), style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 8),
              for (final (i, l) in _recipe.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: l.productId,
                          isExpanded: true,
                          decoration: InputDecoration(labelText: tr('Produit')),
                          items: [
                            for (final p in widget.products)
                              DropdownMenuItem(
                                value: p.id,
                                child: Text(p.name, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: (v) => setState(() => l.productId = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 110,
                        child: TextFormField(
                          controller: l.quantity,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(labelText: tr('Quantité'), suffixText: unitLabels[_product(l.productId)?.unit]),
                        ),
                      ),
                      IconButton(tooltip: tr('Retirer'), icon: const Icon(Symbols.close_rounded), onPressed: () => setState(() => _recipe.removeAt(i).quantity.dispose())),
                    ],
                  ),
                ),
              OutlinedButton.icon(onPressed: () => setState(() => _recipe.add(_RecipeLine(null, 0))), icon: const Icon(Symbols.add_rounded), label: Text(trade['addIngredient'])),
              if (_recipe.isNotEmpty && price > 0) ...[
                const SizedBox(height: 10),
                RowsCard(
                  children: [
                    InfoRow(label: tr('Coût des ingrédients'), value: cost == null ? '—' : dt(cost)),
                    if (cost != null && priceExclTax > 0)
                      InfoRow(
                        label: tr('Marge sur le prix HT'),
                        value: percent((priceExclTax - cost) / priceExclTax * 100),
                        valueColor: cost > priceExclTax * .4 ? AppColors.warn : AppColors.ok,
                        bold: true,
                      ),
                  ],
                ),
              ],
            ] else ...[
              SectionTitle(tr('Stock')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Suivre le stock de cet article')),
                subtitle: Text(tr('Chaque vente retire ce qui est vendu du stock.')),
                value: _stocked,
                onChanged: (v) => setState(() => _stocked = v),
              ),
              if (_stocked && _recipe.isEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _inStock,
                        keyboardType: TextInputType.numberWithOptions(decimal: _byWeight),
                        decoration: InputDecoration(labelText: _byWeight ? tr('En stock aujourd\'hui (kg)') : tr('En stock aujourd\'hui')),
                        validator: (v) => (v ?? '').trim().isNotEmpty && (_startQuantity ?? -1) < 0 ? tr('Nombre attendu') : null,
                      ),
                    ),
                    const SizedBox(width: Space.s),
                    Expanded(
                      child: MoneyField(controller: _unitCost, label: _byWeight ? tr('Prix d\'achat au kilo') : tr('Prix d\'achat'), required: false),
                    ),
                  ],
                ),
              ],
              if (_recipe.isNotEmpty && _product(_recipe.first.productId) != null)
                Text(tr('Produit du stock : {0}', [_product(_recipe.first.productId)!.name]), style: TextStyle(color: AppColors.muted)),
            ],
            const SizedBox(height: 20),
            ActionButton(label: a == null ? tr('Créer l\'article') : tr('Enregistrer'), icon: Symbols.check_rounded, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
