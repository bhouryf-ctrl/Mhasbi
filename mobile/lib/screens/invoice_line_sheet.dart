import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'invoice_photo.dart';
import 'shelf_parts.dart';

/// Taux de TVA d'une facture tunisienne
const vatRates = [0, 7, 13, 19];

/// Quantité saisie (sans unité de stock) : « 2 », « 1,5 ».
double? readNumber(String text) {
  final s = text.replaceAll(RegExp(r'\s| | '), '').replaceAll(',', '.');
  return RegExp(r'^\d+(\.\d*)?$').hasMatch(s) ? double.parse(s) : null;
}

String showNumber(double v) => decimal(v, digits: 3).replaceAll(RegExp(r'\s| | '), '');

/// Ajoute une ligne à la facture ou corrige [line]. Renvoie la ligne enregistrée, `false` si elle est supprimée, null sinon.
Future<Object?> editInvoiceLine(
  BuildContext context, {
  InvoiceLine? line,
  required List<Product> products,
  required ValueChanged<Product> onCreated,
  required bool goods,
  int? vatRate,
  bool vatNeeded = true,
  ({String path, int count})? photo,
}) => openSheet<Object>(
  context,
  title: line == null ? tr('Ajouter une ligne') : line.designation,
  builder: (_) => _LineForm(line: line, products: products, onCreated: onCreated, goods: goods, vatRate: vatRate, vatNeeded: vatNeeded, photo: photo),
);

/// Crée un produit du stock depuis une facture.
Future<Product?> createProduct(BuildContext context, String name) => openSheet<Product>(
  context,
  title: tr('Nouveau produit'),
  builder: (_) => _ProductForm(name: name),
);

class _LineForm extends StatefulWidget {
  const _LineForm({required this.line, required this.products, required this.onCreated, required this.goods, required this.vatRate, required this.vatNeeded, required this.photo});

  final InvoiceLine? line;
  final List<Product> products;
  final ValueChanged<Product> onCreated;
  final bool goods;
  final int? vatRate;
  final bool vatNeeded;
  final ({String path, int count})? photo;

  @override
  State<_LineForm> createState() => _LineFormState();
}

const _untracked = -1, _create = -2;

class _LineFormState extends State<_LineForm> {
  late List<Product> _products = widget.products;
  late int? _choice = widget.line == null ? null : (!widget.line!.tracked ? _untracked : widget.line!.productId);
  late final _label = TextEditingController(text: widget.line?.designation);
  late final _quantity = TextEditingController(text: widget.line == null ? '' : showNumber(widget.line!.quantity));
  late final _price = TextEditingController(text: widget.line == null ? '' : dtInput(widget.line!.unitPrice));
  final _pack = TextEditingController();
  final _zero = TextEditingController(text: dtPlain(0));
  bool _packed = false;
  late bool _free = widget.line != null && widget.line!.total == 0 && widget.line!.unitPrice == 0 && widget.line!.quantity > 0;
  late int? _vat = widget.line?.vatRate ?? widget.vatRate;

  /// Champ à corriger et sa raison
  (String, String)? _wrong;

  Product? get _product => _products.where((p) => p.id == _choice).firstOrNull;

  /// Une unité telle qu'elle s'écrit : 1 kg, 1 l ou 1 unité
  static double _one(Product p) => p.unit == 'u' ? 1 : 1000;

  @override
  void initState() {
    super.initState();
    final p = _product, c = widget.line?.conversion;
    if (p != null && c != null && c != _one(p)) {
      _packed = true;
      _pack.text = countText(c.round(), p.unit);
    }
  }

  @override
  void dispose() {
    for (final c in [_label, _quantity, _price, _pack, _zero]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _choose(int? v) async {
    if (v == _create) {
      final created = await createProduct(context, _label.text.trim());
      if (created == null || !mounted) return setState(() {});
      widget.onCreated(created);
      setState(() {
        _products = [..._products, created];
        _choice = created.id;
      });
    } else {
      setState(() => _choice = v);
    }
    final p = _product;
    if (p == null) return;
    setState(() {
      if (_label.text.trim().isEmpty) _label.text = p.name;
      final cost = p.unitCost;
      if (_price.text.isEmpty && cost != null) _price.text = dtInput((cost * _one(p)).round());
    });
  }

  int? get _unitPrice => _free ? 0 : parseDt(_price.text);

  int? get _total {
    final q = readNumber(_quantity.text), p = _unitPrice;
    return q == null || q <= 0 || p == null ? null : (q * p).round();
  }

  void _save() {
    final q = readNumber(_quantity.text), price = _unitPrice, p = _product;
    final pack = p == null || !_packed ? null : readAmount(_pack.text, p.unit).$1;
    setState(
      () => _wrong = widget.goods && _choice == null
          ? ('product', tr('Choisissez un produit.'))
          : (_choice == _untracked || !widget.goods) && _label.text.trim().isEmpty
          ? ('label', tr('Écrivez la désignation.'))
          : q == null || q <= 0
          ? ('quantity', tr('Quantité à saisir'))
          : price == null || (price <= 0 && !_free)
          ? ('price', tr('Prix à saisir'))
          : p != null && _packed && (pack == null || pack <= 0)
          ? ('pack', tr('Nombre à saisir'))
          : widget.vatNeeded && _vat == null && !_free
          ? ('vat', tr('Choisissez le taux de TVA écrit sur la facture.'))
          : null,
    );
    if (_wrong != null) return;
    Navigator.pop(
      context,
      InvoiceLine(
        designation: _label.text.trim().isEmpty ? p!.name : _label.text.trim(),
        quantity: q!,
        unit: widget.line?.unit,
        unitPrice: price!,
        total: (q * price).round(),
        productId: p?.id,
        conversion: p == null ? null : (_packed ? pack!.toDouble() : _one(p)),
        tracked: widget.goods ? p != null : widget.line?.tracked ?? true,
        vatRate: _vat,
      ),
    );
  }

  String? _error(String field) => _wrong?.$1 == field ? _wrong!.$2 : null;

  @override
  Widget build(BuildContext context) {
    final p = _product, line = widget.line, total = _total;
    final stack = <Widget>[
      if (widget.photo != null) InvoicePhoto(path: widget.photo!.path, count: widget.photo!.count, strip: true),
      if (widget.goods)
        PickField<int>(
          label: tr('Produit'),
          hint: line == null ? tr('Choisir') : tr('À choisir'),
          options: [for (final x in _products) (x.id, x.name), (_untracked, tr('Autre, sans stock')), (_create, tr('Nouveau produit'))],
          value: _choice,
          onPick: _choose,
        ),
      if (_error('product') != null) Problem(_error('product')!),
      if (!widget.goods || _choice == _untracked || line != null) Field(label: tr('Désignation'), controller: _label, error: _error('label')),
      if (p != null) Seg<bool>(options: [(false, tr('À l\'unité')), (true, tr('Par paquet'))], value: _packed, onPick: (v) => setState(() => _packed = v)),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Field(
              label: _packed && p != null ? tr('Nombre de paquets') : tr('Quantité'),
              controller: _quantity,
              decimal: true,
              unit: _packed || p == null ? null : countUnit(p.unit),
              error: _error('quantity'),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _free
                ? Field(key: const ValueKey('free'), label: tr('Prix unitaire HT'), controller: _zero, enabled: false, unit: currency)
                : Field(
                    label: _packed && p != null ? tr('Prix du paquet HT') : tr('Prix unitaire HT'),
                    controller: _price,
                    decimal: true,
                    unit: currency,
                    error: _error('price'),
                    onChanged: (_) => setState(() {}),
                  ),
          ),
        ],
      ),
      if (_packed && p != null) Field(label: tr('Combien dans un paquet ?'), controller: _pack, decimal: true, unit: countUnit(p.unit), error: _error('pack')),
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: PickField<int>(label: 'TVA', hint: tr('Choisir'), options: [for (final v in vatRates) (v, '$v %')], value: _vat, onPick: (v) => setState(() => _vat = v)),
          ),
          const SizedBox(width: 10),
          Choices<bool>(options: [(true, tr('Offert'))], value: _free ? true : null, onPick: (_) => setState(() => _free = !_free)),
        ],
      ),
      if (_error('vat') != null) Problem(_error('vat')!),
      Pair(tr('Total'), total == null ? '–' : dt(total), strong: true),
      Row(
        children: [
          if (line != null) ...[
            Expanded(
              child: OutlinedButton.icon(onPressed: () => Navigator.pop(context, false), icon: const Icon(Symbols.delete_rounded, size: 20), label: Text(tr('Supprimer'))),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: FilledButton(onPressed: _save, child: Text(line == null ? tr('Ajouter') : tr('Enregistrer'))),
          ),
        ],
      ),
    ];
    return Stack2(gap: 14, children: stack);
  }
}

class _ProductForm extends StatefulWidget {
  const _ProductForm({required this.name});

  final String name;

  @override
  State<_ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<_ProductForm> {
  late final _name = TextEditingController(text: widget.name);
  final _min = TextEditingController();
  String _unit = 'u';
  String? _nameError;
  String? _minError;

  @override
  void dispose() {
    _name.dispose();
    _min.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final (min, wrong) = readAmount(_min.text, _unit);
    setState(() {
      _nameError = _name.text.trim().isEmpty ? tr('Écrivez le nom du produit.') : null;
      _minError = wrong;
    });
    if (_nameError != null || _minError != null) return;
    final api = SessionScope.api(context);
    var product = await api.post('/api/products', {'name': _name.text.trim(), 'unit': _unit}) as Json;
    if ((min ?? 0) > 0) product = await api.patch('/api/products/${product['id']}', {'minThreshold': min}) as Json;
    if (mounted) Navigator.pop(context, Product.fromJson(product));
  }

  @override
  Widget build(BuildContext context) => Stack2(
    gap: 14,
    children: [
      Field(label: tr('Nom'), controller: _name, error: _nameError),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: PickField<String>(label: tr('Unité'), options: [('u', tr('unités')), ('g', tr('kg')), ('ml', tr('litres'))], value: _unit, onPick: (v) => setState(() => _unit = v ?? 'u')),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Field(label: tr('Minimum'), controller: _min, decimal: true, unit: countUnit(_unit), error: _minError),
          ),
        ],
      ),
      ActionButton(label: tr('Créer'), onPressed: _save),
    ],
  );
}
