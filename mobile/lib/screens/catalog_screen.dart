import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/article_image.dart';
import '../ui/widgets.dart';

/// « Carte et prix » : les articles vendus (prix, TVA, recette, photo, menu public)
/// et les seuils d'alerte des produits du stock.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  var _loader = GlobalKey<LoaderState<(List<Article>, List<Product>)>>();
  final _search = TextEditingController();
  bool _products = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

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

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final me = SessionScope.of(context).me;
    return Loader<(List<Article>, List<Product>)>(
      key: _loader,
      load: () async {
        final r = await Future.wait([api.get('/api/articles'), api.get('/api/products')]);
        return ((r[0] as List).cast<Json>().map(Article.fromJson).toList(), (r[1] as List).cast<Json>().map(Product.fromJson).toList());
      },
      builder: (context, data, reload) {
        final (articles, products) = data;
        final q = _search.text.trim().toLowerCase();
        return Scaffold(
          appBar: AppBar(title: Text(me?.transformsProducts ?? true ? tr('Carte et prix') : tr('Articles et prix'))),
          floatingActionButton: _products ? null : GuideTarget('catalog.new', child: FloatingActionButton.extended(onPressed: () => _edit(null, articles, products), icon: const Icon(Symbols.add_rounded), label: Text(tr('Nouvel article')))),
          body: ScreenList(
            bottom: 96,
            children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, icon: const Icon(Symbols.restaurant_menu_rounded), label: Text(tr('Articles vendus'))),
                  ButtonSegment(value: true, icon: const Icon(Symbols.inventory_2_rounded), label: Text(tr('Seuils du stock'))),
                ],
                selected: {_products},
                onSelectionChanged: (s) => setState(() => _products = s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(prefixIcon: const Icon(Symbols.search_rounded), labelText: tr('Rechercher')),
              ),
              if (_products)
                ..._productList(products.where((p) => p.name.toLowerCase().contains(q)).toList())
              else
                ..._articleList(articles.where((a) => q.isEmpty || a.name.toLowerCase().contains(q) || (a.category ?? '').toLowerCase().contains(q)).toList(), articles, products),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _articleList(List<Article> shown, List<Article> all, List<Product> products) {
    if (all.isEmpty) {
      return [const SizedBox(height: 12), Notice(tr('Aucun article pour l\'instant. Ajoutez ce que vous vendez : nom, prix et, si besoin, la recette.'), tone: Tone.info, icon: Symbols.info_rounded)];
    }
    final byCategory = <String, List<Article>>{};
    for (final a in shown) {
      byCategory.putIfAbsent(a.category ?? tr('Sans catégorie'), () => []).add(a);
    }
    final keys = byCategory.keys.toList()..sort();
    return [
      for (final k in keys) ...[
        SectionTitle('${trServer(k)} · ${byCategory[k]!.length}'),
        RowsCard(
          children: [
            for (final a in byCategory[k]!)
              InfoRow(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox.square(
                    dimension: 44,
                    child: ArticleImage(articleId: a.id, name: a.name, category: a.category, hasPhoto: a.hasPhoto, iconSize: 24),
                  ),
                ),
                label: a.name,
                sub: [
                  tr('TVA {0} %', [a.vatRate]),
                  if (a.recipe.isNotEmpty) tr('{0} ingrédient(s)', [a.recipe.length]),
                  if (!a.visibleOnMenu) tr('masqué du menu'),
                ].join(' · '),
                value: dt(a.salePrice),
                onTap: () => _edit(a, all, products),
              ),
          ],
        ),
      ],
      if (shown.isEmpty) RowsCard(empty: tr('Aucun article trouvé.'), children: const []),
    ];
  }

  List<Widget> _productList(List<Product> products) => [
    const SizedBox(height: 12),
    Notice(tr('Une alerte « Stock bas » apparaît sur l\'accueil quand un produit passe sous son seuil.'), tone: Tone.info, icon: Symbols.notifications_none_rounded),
    RowsCard(
      empty: tr('Aucun produit trouvé.'),
      children: [
        for (final p in products)
          InfoRow(
            label: p.name,
            sub: tr('En stock : {0}', [p.display]),
            value: p.minThreshold == 0 ? tr('Pas de seuil') : quantity(p.minThreshold, p.unit),
            valueSub: tr('seuil'),
            valueColor: p.belowThreshold ? AppColors.danger : null,
            onTap: () => _editThreshold(p),
          ),
      ],
    ),
  ];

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
  late final List<_RecipeLine> _recipe = [for (final r in widget.article?.recipe ?? const <Json>[]) _RecipeLine(r['productId'] as int, r['quantity'] as int)];

  @override
  void dispose() {
    for (final c in [_name, _category, _price, _description]) {
      c.dispose();
    }
    for (final l in _recipe) {
      l.quantity.dispose();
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

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final body = <String, Object?>{
      'name': _name.text.trim(),
      'category': _category.text.trim(),
      'salePrice': parseDt(_price.text),
      'vatRate': _vat,
      'description': _description.text.trim(),
      'visibleOnMenu': _visible,
      'recipe': [
        for (final l in _recipe)
          if (l.productId != null && (int.tryParse(l.quantity.text) ?? 0) > 0) {'productId': l.productId, 'quantity': int.parse(l.quantity.text)},
      ],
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
    final transforms = SessionScope.of(context).me?.transformsProducts ?? true;
    final price = parseDt(_price.text) ?? 0;
    final cost = _cost;
    // Marge sur le prix hors taxes
    final priceExclTax = price / (1 + _vat / 100);
    return Scaffold(
      appBar: AppBar(title: Text(a == null ? tr('Nouvel article') : a.name)),
      body: Form(
        key: _form,
        child: ScreenList(
          bottom: 40,
          children: [
            if (a != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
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
            SectionTitle(tr('Article')),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: tr('Nom')),
              validator: (v) => (v ?? '').trim().isEmpty ? tr('Nom obligatoire') : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _category,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: tr('Catégorie')),
            ),
            if (widget.categories.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final c in widget.categories) ChoiceChip(label: Text(trServer(c)), selected: _category.text == c, onSelected: (_) => setState(() => _category.text = c))],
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
            const SizedBox(height: 10),
            TextFormField(
              controller: _description,
              maxLines: 2,
              decoration: InputDecoration(labelText: tr('Description (menu public)')),
            ),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _visible, onChanged: (v) => setState(() => _visible = v), title: Text(tr('Visible sur le menu public'))),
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
              OutlinedButton.icon(onPressed: () => setState(() => _recipe.add(_RecipeLine(null, 0))), icon: const Icon(Symbols.add_rounded), label: Text(tr('Ajouter un ingrédient'))),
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
            ],
            const SizedBox(height: 20),
            ActionButton(label: a == null ? tr('Créer l\'article') : tr('Enregistrer'), icon: Symbols.check_rounded, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
