import 'package:flutter/services.dart';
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
import 'dish_options.dart';
import 'fixed_menu_form.dart';
import 'invoice_line_sheet.dart' show vatRates;
import 'shelf_parts.dart';

/// Coût d'une vente au prix d'achat moyen ; null si le prix d'un produit n'est pas connu.
/// Au poids, la recette vaut pour 1 g et le prix pour 1 kg.
int? recipeCost(Iterable<(int, int)> recipe, List<Product> products, {bool byWeight = false}) {
  var total = 0.0;
  for (final (id, quantity) in recipe) {
    final cost = products.where((p) => p.id == id).firstOrNull?.unitCost;
    if (cost == null) return null;
    total += cost * quantity;
  }
  return (total * (byWeight ? 1000 : 1)).round();
}

/// Marge du produit : (prix hors taxe − coût) ÷ prix hors taxe.
String marginText(int price, int cost, int vatRate) {
  final net = price / (1 + vatRate / 100);
  return net <= 0 ? '–' : '${decimal((net - cost) / net * 100, digits: 0)}\u00a0%';
}

/// Montant écrit : (millimes, null) ou (null, raison).
(int?, String?) readPrice(String text) {
  final s = text.replaceAll(RegExp(r'\s'), '');
  if (s.isEmpty) return (null, null);
  if (s.startsWith('-') || s.startsWith('−')) return (null, tr('Un nombre négatif n\'est pas possible.'));
  if (!RegExp(r'^\d+([.,]\d*)?$').hasMatch(s)) return (null, tr('Écrivez seulement un nombre.'));
  final v = parseDt(s);
  return v == null || v <= 0 ? (null, null) : (v, null);
}

/// Prix dix fois au-dessus ou au-dessous de l'ancien : sans doute une virgule oubliée.
bool oddPrice(int price, int? old) => old == null || old == 0 ? trade.hasRecipes && price >= 200000 : price >= old * 10 || price <= old / 10;

/// « 3,800 DT ? » : le prix confirmé, ou null pour revenir.
Future<int?> askPrice(BuildContext context, String name, int price, int? old) {
  final guess = [
    price / 1000,
    price / 100,
    price / 10,
    price * 10.0,
    price * 1000.0,
  ].map((v) => v.round()).where((v) => v > 0 && (old != null && old > 0 ? !oddPrice(v, old) : v >= 500 && v < 50000)).firstOrNull;
  return openSheet<int>(
    context,
    title: '$name : ${dt(guess ?? price)} ?',
    builder: (c) => Stack2(
      children: [
        if (old != null && old > 0) Text('${tr('Prix actuel')} : ${dt(old)}', style: Txt.body),
        if (guess != null) FilledButton(onPressed: () => Navigator.pop(c, guess), child: Text('${tr('Oui')}, ${dt(guess)}')),
        OutlinedButton(onPressed: () => Navigator.pop(c, price), child: Text(guess == null ? dt(price) : '${tr('Non')}, ${dt(price)}')),
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Revenir'))),
      ],
    ),
  );
}

/// La fiche d'un article en pleine page, ouverte depuis la clôture. Rend l'article enregistré.
class ArticleEditor extends StatelessWidget {
  const ArticleEditor({super.key, this.article, required this.products, this.categories = const [], this.initialName, this.initialPrice});

  final Article? article;
  final List<Product> products;
  final List<String> categories;

  /// Nom proposé à la création (par exemple le libellé lu sur le ticket de caisse).
  final String? initialName;

  /// Prix proposé à la création, en millimes.
  final int? initialPrice;

  @override
  Widget build(BuildContext context) => BandPage(
    title: article?.name ?? trade['addItem'],
    children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Panel(
            children: [ArticleForm(article: article, products: products, categories: categories, initialName: initialName, initialPrice: initialPrice)],
          ),
        ),
      ),
    ],
  );
}

/// Nom, prix, catégorie, recette, coût et marge ; puis les autres réglages, repliés.
class ArticleForm extends StatefulWidget {
  const ArticleForm({super.key, this.article, required this.products, this.categories = const [], this.initialName, this.initialPrice, this.draft, this.onPhoto});

  final Article? article;
  final List<Product> products;
  final List<String> categories;
  final String? initialName;
  final int? initialPrice;

  /// Article nouveau : gardé sur l'appareil tant qu'il n'est pas enregistré
  final Draft? draft;
  final VoidCallback? onPhoto;

  @override
  State<ArticleForm> createState() => _ArticleFormState();
}

class _Ingredient {
  _Ingredient(this.product, String quantity) : quantity = TextEditingController(text: quantity);

  final int product;
  final TextEditingController quantity;
  final focus = FocusNode();

  int? get value {
    final v = int.tryParse(quantity.text.trim());
    return v != null && v > 0 ? v : null;
  }

  void dispose() {
    quantity.dispose();
    focus.dispose();
  }
}

class _ArticleFormState extends State<ArticleForm> {
  late Article? _article = widget.article;
  late final _name = TextEditingController(text: _article?.name ?? widget.initialName);
  late final _shortName = TextEditingController(text: _article?.shortName);
  late final _category = TextEditingController(text: _article?.category);
  late final _price = TextEditingController(text: dtInput(_article?.salePrice ?? widget.initialPrice));
  late final _description = TextEditingController(text: _article?.description);
  final _inStock = TextEditingController();
  final _unitCost = TextEditingController();
  final _nameFocus = FocusNode();
  final _priceFocus = FocusNode();
  late int _vat = _article?.vatRate ?? 19;
  late bool _visible = _article?.visibleOnMenu ?? true;
  late bool _byWeight = _article?.soldByWeight ?? false;
  late String? _station = _article?.station;
  late final List<OptionGroup> _options = [for (final g in _article?.options ?? const <Json>[]) OptionGroup.fromJson(g)];
  late List<_Ingredient> _recipe = [for (final r in _article?.recipe ?? const <Json>[]) _Ingredient(r['productId'] as int, '${r['quantity']}')];

  /// Commerce qui revend : chaque vente retire un article du stock
  late bool _stocked = _article == null || _article!.recipe.isNotEmpty;

  /// La catégorie s'écrit à la main
  bool _otherCategory = false;
  bool _more = false;
  bool _tried = false;

  /// Prix inhabituel déjà confirmé
  int? _sure;

  @override
  void initState() {
    super.initState();
    if (widget.draft == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final d = await widget.draft!.read();
      if (!mounted) return;
      if (d == null) return _nameFocus.requestFocus();
      setState(() {
        _name.text = d['name'] as String? ?? '';
        _shortName.text = d['shortName'] as String? ?? '';
        _price.text = d['price'] as String? ?? '';
        _category.text = d['category'] as String? ?? '';
        _description.text = d['description'] as String? ?? '';
        _inStock.text = d['inStock'] as String? ?? '';
        _unitCost.text = d['unitCost'] as String? ?? '';
        _vat = d['vat'] as int? ?? 19;
        _visible = d['visible'] != false;
        _byWeight = d['byWeight'] == true;
        _stocked = d['stocked'] != false;
        _station = d['station'] as String?;
        _recipe = [
          for (final r in (d['recipe'] as List? ?? const []).cast<List>())
            if (_product(r[0] as int) != null) _Ingredient(r[0] as int, r[1] as String),
        ];
        _options.addAll([for (final g in (d['options'] as List? ?? const []).cast<Json>()) OptionGroup.fromJson(g)]);
      });
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _shortName, _category, _price, _description, _inStock, _unitCost]) {
      c.dispose();
    }
    for (final i in _recipe) {
      i.dispose();
    }
    for (final g in _options) {
      g.dispose();
    }
    _nameFocus.dispose();
    _priceFocus.dispose();
    super.dispose();
  }

  Product? _product(int id) => widget.products.where((p) => p.id == id).firstOrNull;

  void _edit([VoidCallback? change]) {
    setState(() => change?.call());
    if (widget.draft == null) return;
    // Rien d'écrit : pas de brouillon
    if (_name.text.trim().isEmpty && _price.text.trim().isEmpty && _recipe.isEmpty) {
      widget.draft!.clear();
      return;
    }
    // Lu tout de suite : la fiche peut être fermée avant l'écriture
    final state = {
      'name': _name.text,
      'shortName': _shortName.text,
      'price': _price.text,
      'category': _category.text,
      'description': _description.text,
      'inStock': _inStock.text,
      'unitCost': _unitCost.text,
      'vat': _vat,
      'visible': _visible,
      'byWeight': _byWeight,
      'stocked': _stocked,
      'station': _station,
      'recipe': [
        for (final i in _recipe) [i.product, i.quantity.text],
      ],
      'options': [for (final g in _options) ?g.body],
    };
    widget.draft!.save(() => state);
  }

  /// Quantité en rayon : pièces, ou grammes pour un article vendu au poids (saisi en kilos)
  int? get _startQuantity {
    final text = _inStock.text.trim().replaceAll(',', '.');
    if (text.isEmpty) return null;
    return _byWeight ? ((double.tryParse(text) ?? -1) * 1000).round() : int.tryParse(text) ?? -1;
  }

  Future<void> _save() async {
    setState(() => _tried = true);
    final (price, _) = readPrice(_price.text);
    if (_name.text.trim().isEmpty) return _nameFocus.requestFocus();
    if (price == null) return _priceFocus.requestFocus();
    if (trade.hasRecipes) {
      final bad = _recipe.where((i) => i.value == null).firstOrNull;
      if (bad != null) return bad.focus.requestFocus();
    } else if ((_startQuantity ?? 0) < 0) {
      return;
    }
    if (price != _sure && oddPrice(price, _article?.salePrice)) {
      final sure = await askPrice(context, _name.text.trim(), price, _article?.salePrice);
      if (sure == null || !mounted) return;
      _sure = sure;
      _price.text = dtInput(sure);
    }
    final transforms = SessionScope.of(context).me?.transformsProducts ?? true;
    final body = <String, Object?>{
      'name': _name.text.trim(),
      'shortName': _shortName.text.trim(),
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
          for (final i in _recipe) {'productId': i.product, 'quantity': i.value},
        ]
      else
        'stock': _stocked ? {'quantity': ?_startQuantity, 'unitCost': ?parseDt(_unitCost.text)} : null,
    };
    final api = SessionScope.api(context);
    final json = _article == null ? await api.post('/api/articles', body) : await api.patch('/api/articles/${_article!.id}', body);
    await widget.draft?.clear();
    if (mounted) Navigator.pop(context, Article.fromJson(json as Json));
  }

  @override
  Widget build(BuildContext context) {
    final transforms = SessionScope.of(context).me?.transformsProducts ?? true;
    final (price, wrong) = readPrice(_price.text);
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final name = Field(label: tr('Nom'), controller: _name, focusNode: _nameFocus, error: _tried && _name.text.trim().isEmpty ? tr('Nom à saisir') : null, onChanged: (_) => _edit());
    final priceField = Field(
      label: _byWeight ? tr('Prix au kilo') : tr('Prix'),
      controller: _price,
      focusNode: _priceFocus,
      decimal: true,
      unit: currency,
      error: _tried && price == null ? wrong ?? tr('Prix à saisir') : null,
      onChanged: (_) => _edit(),
    );
    return Stack2(
      gap: 16,
      children: [
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: name),
              const SizedBox(width: 12),
              SizedBox(width: 160, child: priceField),
            ],
          )
        else ...[
          name,
          priceField,
        ],
        _categories(),
        if (transforms) _recipePart() else _stockPart(),
        if (_recipe.isNotEmpty) _economy(price),
        _settings(),
        ActionButton(label: tr('Enregistrer'), onPressed: _save),
      ],
    );
  }

  Widget _label(String text) => Text(text, style: Txt.body.copyWith(fontSize: 14, fontWeight: FontWeight.w500));

  Widget _categories() {
    // Les catégories déjà créées d'abord, puis celles du métier
    final all = {...widget.categories, ...trade.list('categories'), if (!_otherCategory && _category.text.isNotEmpty) _category.text};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(tr('Catégorie')),
        const SizedBox(height: 8),
        Choices<String>(
          options: [for (final c in all) (c, trServer(c)), ('', tr('Autre'))],
          value: _otherCategory ? '' : _category.text,
          onPick: (v) => _edit(() {
            _otherCategory = v.isEmpty;
            _category.text = v;
          }),
        ),
        if (_otherCategory) ...[const SizedBox(height: 10), Field(label: tr('Nom de la catégorie'), controller: _category, autofocus: true, onChanged: (_) => _edit())],
      ],
    );
  }

  Widget _recipePart() {
    final p = Palette.current;
    final rest = widget.products.where((x) => !_recipe.any((i) => i.product == x.id)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text(_byWeight ? tr('Recette pour 1 g vendu') : tr('Recette'), style: Txt.strong)),
        for (final i in _recipe)
          if (_product(i.product) case final x?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(x.name, style: Txt.body.copyWith(fontWeight: FontWeight.w500)),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 130,
                    child: Semantics(
                      label: '${tr('Quantité')} : ${x.name}',
                      child: TextField(
                        controller: i.quantity,
                        focusNode: i.focus,
                        textAlign: TextAlign.end,
                        keyboardType: TextInputType.number,
                        style: Txt.body,
                        onChanged: (_) => _edit(),
                        decoration: InputDecoration(
                          suffixText: unitLabels[x.unit],
                          enabledBorder: _tried && i.value == null
                              ? OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(Radii.field),
                                  borderSide: BorderSide(color: p.dangerInk, width: 1.5),
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '${tr('Enlever')} : ${x.name}',
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                    icon: const Icon(Symbols.close_rounded, size: 22),
                    onPressed: () => _edit(() => _recipe.remove(i)),
                  ),
                ],
              ),
            ),
        if (_tried && _recipe.any((i) => i.value == null)) ...[const SizedBox(height: 6), Problem(tr('Quantité à saisir'))],
        const SizedBox(height: 10),
        PickField<int>(
          label: tr('Ajouter un produit du stock'),
          hint: tr('Choisir'),
          options: [for (final x in rest) (x.id, x.name)],
          value: null,
          onPick: (id) {
            if (id == null) return;
            final added = _Ingredient(id, _product(id)?.unit == 'u' ? '1' : '');
            _edit(() => _recipe.add(added));
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) added.focus.requestFocus();
            });
          },
        ),
      ],
    );
  }

  Widget _stockPart() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('Suivre le stock de cet article'), style: Txt.body),
        value: _stocked,
        onChanged: (v) => _edit(() => _stocked = v),
      ),
      if (_stocked && _recipe.isEmpty)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Field(
                label: tr('En stock aujourd\'hui'),
                controller: _inStock,
                decimal: _byWeight,
                whole: !_byWeight,
                unit: _byWeight ? 'kg' : null,
                error: _tried && (_startQuantity ?? 0) < 0 ? tr('Écrivez seulement un nombre.') : null,
                onChanged: (_) => _edit(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Field(label: _byWeight ? tr('Prix d\'achat au kilo') : tr('Prix d\'achat'), controller: _unitCost, decimal: true, unit: currency, onChanged: (_) => _edit()),
            ),
          ],
        ),
      if (_stocked && _recipe.isNotEmpty && _product(_recipe.first.product) != null) Pair(tr('Produit du stock'), _product(_recipe.first.product)!.name),
    ],
  );

  Widget _economy(int? price) {
    final full = _recipe.every((i) => i.value != null);
    final cost = full ? recipeCost(_recipe.map((i) => (i.product, i.value!)), widget.products, byWeight: _byWeight) : null;
    final net = price == null ? null : price / (1 + _vat / 100);
    return Column(children: [Pair(tr('Coût'), cost == null ? '–' : dt(cost)), Pair(tr('Marge'), cost == null || net == null ? '–' : '${marginText(price!, cost, _vat)}, ${dt((net - cost).round())}')]);
  }

  Widget _settings() {
    final a = _article;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _more,
          child: InkWell(
            onTap: () => setState(() => _more = !_more),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr('Autres réglages'), style: Txt.strong),
                        Text(['TVA ${ltr('$_vat %')}', _visible ? tr('Visible en ligne') : tr('Masqué en ligne')].join(', '), style: Txt.muted),
                      ],
                    ),
                  ),
                  Icon(_more ? Symbols.expand_less_rounded : Symbols.expand_more_rounded, size: 22),
                ],
              ),
            ),
          ),
        ),
        if (_more) ...[
          const SizedBox(height: 8),
          Stack2(
            gap: 14,
            children: [
              if (a != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.card),
                  child: SizedBox(
                    height: 150,
                    child: ArticleImage(articleId: a.id, name: a.name, category: a.category, hasPhoto: a.hasPhoto, iconSize: 56),
                  ),
                ),
                ArticlePhotoActions(
                  articleId: a.id,
                  hasPhoto: a.hasPhoto,
                  onChanged: () async {
                    final all = (await SessionScope.api(context).get('/api/articles') as List).cast<Json>().map(Article.fromJson);
                    if (mounted) setState(() => _article = all.firstWhere((x) => x.id == a.id, orElse: () => a));
                    widget.onPhoto?.call();
                  },
                ),
              ],
              PickField<int>(label: 'TVA', options: [for (final r in vatRates) (r, '$r %')], value: _vat, onPick: (v) => _edit(() => _vat = v ?? _vat)),
              if (a != null && _vat != a.vatRate)
                Note(
                  a.vatRate == 0
                      ? tr('Les ventes à 0 % pas encore déclarées prendront aussi ce taux.')
                      : tr('Ce taux vaut pour les ventes du mois en cours et les suivantes. Les mois passés gardent le leur.'),
                ),
              Field(label: tr('Nom court pour la caisse'), controller: _shortName, input: [LengthLimitingTextInputFormatter(24)], help: tr('Le ticket et la carte des clients gardent le nom complet.'), onChanged: (_) => _edit()),
              Field(label: tr('Description pour les clients'), controller: _description, lines: 2, onChanged: (_) => _edit()),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _visible,
                onChanged: (v) => _edit(() => _visible = v),
                title: Text(tr('Visible en ligne par les clients'), style: Txt.body),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _byWeight,
                onChanged: (v) => _edit(() => _byWeight = v),
                title: Text(tr('Vendu au poids'), style: Txt.body),
                subtitle: Text(tr('Prix au kilo, la caisse demande les grammes.'), style: Txt.muted),
              ),
              if (!_byWeight) ...[
                _label(tr('Options à la commande')),
                OptionsEditor(groups: _options),
                if (SessionScope.of(context).me?.tablesExist ?? false)
                  PickField<String>(
                    label: tr('Lieu de préparation'),
                    options: [
                      ('', a?.defaultStation == null ? tr('D\'après la catégorie') : tr('D\'après la catégorie ({0})', [trade[a!.defaultStation == 'bar' ? 'bar' : 'kitchen']])),
                      ('kitchen', trade['kitchen']),
                      ('bar', trade['bar']),
                      ('none', tr('Rien à préparer')),
                    ],
                    value: _station ?? '',
                    onPick: (v) => _edit(() => _station = v == null || v.isEmpty ? null : v),
                  ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

/// Ouvre la fiche d'un article depuis une autre page. true : elle a été enregistrée.
Future<bool> openArticle(BuildContext context, int id) async {
  final api = SessionScope.api(context);
  try {
    final r = await Future.wait([api.get('/api/articles'), api.get('/api/products')]);
    final articles = (r[0] as List).cast<Json>().map(Article.fromJson).toList();
    final article = articles.where((a) => a.id == id).firstOrNull;
    if (article == null || !context.mounted) return false;
    final saved = await openSheet<Article>(
      context,
      title: article.name,
      builder: (_) => isFixedMenu(article) ? FixedMenuForm(menu: article, articles: articles) : ArticleForm(
        article: article,
        products: [for (final p in (r[1] as List).cast<Json>()) Product.fromJson(p)],
        categories: {
          for (final a in articles)
            if (a.category != null) a.category!,
        }.toList()..sort(),
      ),
    );
    if (saved != null && context.mounted) showDone(context, tr('Article modifié : {0}', [saved.name]));
    return saved != null;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}
