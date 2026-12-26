import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/document_widgets.dart';
import '../ui/widgets.dart';

/// Vérification d'une facture fournisseur lue par l'application, puis validation (entrée en stock).
class InvoiceScreen extends StatefulWidget {
  const InvoiceScreen({super.key, required this.invoiceId});

  final int invoiceId;

  @override
  State<InvoiceScreen> createState() => _InvoiceScreenState();
}

class _InvoiceScreenState extends State<InvoiceScreen> {
  Invoice? _invoice;
  List<Product> _products = [];
  List<Supplier> _suppliers = [];
  List<Category> _categories = [];
  Object? _error;
  Timer? _poll;

  // Brouillon modifiable
  int? _supplierId;
  String _kind = 'goods';
  int? _categoryId;
  String? _issuedOn;
  String? _dueDate;
  String? _payMethod;
  String? _paidOn;
  final _number = TextEditingController();
  final _exclTax = TextEditingController();
  final _tax = TextEditingController();
  final _stamp = TextEditingController();
  final _inclTax = TextEditingController();
  List<InvoiceLine> _lines = [];
  final _form = GlobalKey<FormState>();

  Api get _api => SessionScope.api(context);
  String get _path => '/api/invoices/${widget.invoiceId}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    for (final c in [_number, _exclTax, _tax, _stamp, _inclTax]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([_api.get(_path), _api.get('/api/products'), _api.get('/api/suppliers'), _api.get('/api/expense-categories')]);
      _products = (results[1] as List).cast<Json>().map(Product.fromJson).toList();
      _suppliers = (results[2] as List).cast<Json>().map(Supplier.fromJson).toList();
      _categories = (results[3] as List).cast<Json>().map(Category.fromJson).where((c) => !c.goods).toList();
      _apply(Invoice.fromJson(results[0] as Json));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _apply(Invoice invoice) {
    if (!mounted) return;
    setState(() {
      _invoice = invoice;
      _error = null;
      _supplierId = invoice.supplier?.id;
      _kind = invoice.kind;
      _categoryId = invoice.category?.id;
      _issuedOn = invoice.issuedOn;
      _dueDate = invoice.dueDate;
      _payMethod = invoice.paymentMethod;
      _paidOn = invoice.paidOn;
      _number.text = invoice.number ?? '';
      _exclTax.text = dtInput(invoice.totalExclTax);
      _tax.text = dtInput(invoice.totalTax);
      _stamp.text = dtInput(invoice.stampDuty);
      _inclTax.text = dtInput(invoice.totalInclTax);
      _lines = invoice.lines;
    });
    // Lecture en cours par le service : on interroge le serveur jusqu'au résultat
    _poll?.cancel();
    if (invoice.reading) {
      _poll = Timer(const Duration(seconds: 3), () async {
        try {
          _apply(Invoice.fromJson(await _api.get(_path) as Json));
        } catch (_) {}
      });
    }
  }

  Json _draft() => {
    'supplierId': _supplierId,
    'kind': _kind,
    'categoryId': _kind == 'overhead' ? _categoryId : null,
    'number': _number.text.trim().isEmpty ? null : _number.text.trim(),
    'issuedOn': _issuedOn,
    'dueDate': _dueDate,
    'totalExclTax': parseDt(_exclTax.text),
    'totalTax': parseDt(_tax.text),
    'stampDuty': parseDt(_stamp.text) ?? 0,
    'totalInclTax': parseDt(_inclTax.text),
    'lines': _lines.map((l) => l.toJson()).toList(),
    if (_payMethod != null) ...{'paymentMethod': _payMethod, 'paidOn': _paidOn} else 'paid': false,
  };

  Future<void> _readAgain() async => _apply(Invoice.fromJson(await _api.post('$_path/read') as Json));

  Future<void> _save() async {
    if (!_form.currentState!.validate()) throw ApiException(0, [tr('Corrigez les champs signalés en rouge.')]);
    _apply(Invoice.fromJson(await _api.put(_path, _draft()) as Json));
  }

  /// Montants qui ne se recoupent pas ou produit reçu à 0,000 : le serveur demande une confirmation.
  List<String> get _warnings => _invoice?.warnings ?? const [];

  Future<void> _validate() async {
    await _save();
    var confirmed = false;
    if (_warnings.isNotEmpty) {
      if (!mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Les montants ne se recoupent pas')),
          content: SingleChildScrollView(child: Text([..._warnings, tr('Le stock et la dette suivront ces montants. Valider quand même ?')].join('\n\n'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Corriger'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Valider quand même'))),
          ],
        ),
      );
      if (go != true) return;
      confirmed = true;
    }
    final validated = Invoice.fromJson(await _api.post('$_path/validate', {if (confirmed) 'confirm': true}) as Json);
    _apply(validated);
    if (mounted) {
      showDone(context, validated.kind == 'goods' ? tr('Facture validée : le stock est à jour.') : tr('Facture validée : charge enregistrée.'));
    }
  }

  Future<void> _newSupplier() async {
    final name = TextEditingController(text: _invoice?.readSupplierName ?? '');
    final taxId = TextEditingController();
    final created = await showDialog<Supplier>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Nouveau fournisseur')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: InputDecoration(labelText: tr('Nom')),
              autofocus: true,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: taxId,
              decoration: InputDecoration(labelText: tr('Matricule fiscal (facultatif)')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
          FilledButton(
            onPressed: () async {
              try {
                final json = await _api.post('/api/suppliers', {'name': name.text.trim(), 'taxId': taxId.text.trim().isEmpty ? null : taxId.text.trim()});
                if (context.mounted) Navigator.pop(context, Supplier.fromJson(json as Json));
              } catch (e) {
                if (context.mounted) showError(context, e);
              }
            },
            child: Text(tr('Créer')),
          ),
        ],
      ),
    );
    if (created != null) setState(() => (_suppliers = [..._suppliers, created], _supplierId = created.id));
  }

  /// Crée un produit du stock depuis une ligne de facture (ex. : gobelets absents du catalogue).
  Future<Product?> _newProduct(String suggestion) async {
    final name = TextEditingController(text: suggestion);
    var unit = 'u';
    final created = await showDialog<Product>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(tr('Nouveau produit')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: name,
                autofocus: true,
                decoration: InputDecoration(labelText: tr('Nom du produit')),
              ),
              const SizedBox(height: 12),
              Text(tr('Suivi en'), style: TextStyle(color: AppColors.muted)),
              Wrap(
                spacing: 8,
                children: [
                  for (final entry in {'u': tr('unités'), 'g': 'grammes', 'ml': 'millilitres'}.entries)
                    ChoiceChip(label: Text(entry.value), selected: unit == entry.key, onSelected: (_) => setState(() => unit = entry.key)),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () async {
                try {
                  final json = await _api.post('/api/products', {'name': name.text.trim(), 'unit': unit});
                  if (context.mounted) Navigator.pop(context, Product.fromJson(json as Json));
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
              child: Text(tr('Créer')),
            ),
          ],
        ),
      ),
    );
    if (created != null) setState(() => _products = [..._products, created]);
    return created;
  }

  bool _flag(String field) => _invoice?.issues.any((i) => i.field == field || i.field.startsWith('$field.')) ?? false;

  @override
  Widget build(BuildContext context) {
    final invoice = _invoice;
    return Scaffold(
      appBar: PageBar(
        title: Text(invoice?.validated ?? false ? tr('Facture') : tr('Vérifier la facture')),
        actions: [
          if (invoice != null)
            DeleteDocumentButton(
              path: _path,
              validated: invoice.validated,
              title: invoice.validated ? tr('Annuler cette facture ?') : tr('Supprimer cette facture ?'),
              done: invoice.validated ? tr('Facture annulée : le stock est remis à jour.') : tr('Facture supprimée.'),
            ),
          if (invoice != null && invoice.validated) ReopenDocumentButton(path: _path, title: tr('Rouvrir cette facture ?'), reopened: (json) => _apply(Invoice.fromJson(json))),
        ],
      ),
      body: switch ((invoice, _error)) {
        (null, null) => const Center(child: CircularProgressIndicator()),
        (null, final error?) => Center(child: Text(error is ApiException ? '$error' : tr('Facture introuvable.'))),
        (final invoice?, _) when invoice.reading => const _Reading(),
        (final invoice?, _) when invoice.validated => WithPages(basePath: _path, count: invoice.pageCount, child: _validatedView(invoice)),
        (final invoice?, _) => WithPages(basePath: _path, count: invoice.pageCount, child: _editView(invoice)),
      },
    );
  }

  Widget _validatedView(Invoice invoice) => ScreenList(
    children: [
      PagesStrip(basePath: _path, count: invoice.pageCount),
      const SizedBox(height: 12),
      RowsCard(
        children: [
          InfoRow(
            label: invoice.supplierName,
            sub: invoice.number == null ? null : 'n° ${invoice.number}',
            leading: Badge2(tr('Validée'), tone: Tone.ok),
          ),
          InfoRow(label: tr('Date'), value: date(invoice.issuedOn, long: true)),
          InfoRow(label: tr('Nature'), value: invoice.kind == 'goods' ? tr('Marchandises') : tr('Frais généraux · {0}', [invoice.category?.name ?? ''])),
          InfoRow(label: tr('Total HT'), value: dt(invoice.totalExclTax)),
          InfoRow(label: 'TVA', value: dt(invoice.totalTax)),
          if (invoice.stampDuty > 0) InfoRow(label: tr('Timbre fiscal'), value: dt(invoice.stampDuty)),
          InfoRow(label: tr('Total TTC'), value: dt(invoice.totalInclTax), bold: true),
        ],
      ),
      SectionTitle(tr('Paiement')),
      RowsCard(
        children: [
          invoice.paid
              ? InfoRow(
                  label: tr('Payée le {0}', [date(invoice.paidOn, long: true)]),
                  sub: paymentMethods[invoice.paymentMethod],
                  leading: Icon(Symbols.check_circle_rounded, color: AppColors.ok),
                )
              : InfoRow(
                  label: tr('À payer'),
                  sub: invoice.dueDate == null ? tr('Sans échéance') : tr('Échéance : {0}', [date(invoice.dueDate, long: true)]),
                  leading: Icon(Symbols.schedule_rounded, color: AppColors.warn),
                ),
        ],
      ),
      ActionButton(
        label: invoice.paid ? tr('Modifier le paiement') : tr('Enregistrer le paiement'),
        secondary: invoice.paid,
        icon: Symbols.payments_rounded,
        onPressed: () async {
          await showPaymentSheet(
            context,
            title: invoice.title,
            amount: invoice.totalInclTax,
            paid: invoice.paid,
            send: (body) async => _apply(Invoice.fromJson(await _api.post('$_path/payment', body) as Json)),
          );
        },
      ),
      if (invoice.lines.isNotEmpty) ...[
        SectionTitle(tr('Lignes')),
        RowsCard(
          children: [
            for (final l in invoice.lines)
              InfoRow(
                label: l.designation,
                sub: tr('{0} × {1}{2}', [decimal(l.quantity, digits: 3), dt(l.unitPrice), l.productId == null ? '' : ' → ${_productName(l.productId)}']),
                value: dt(l.total),
              ),
          ],
        ),
      ],
    ],
  );

  String _productName(int? id) => _products.where((p) => p.id == id).firstOrNull?.name ?? '';

  Widget _editView(Invoice invoice) => Form(
    key: _form,
    child: ScreenList(
      bottom: 120,
      children: [
        PagesStrip(basePath: _path, count: invoice.pageCount),
        if (invoice.pageCount > 0) const SizedBox(height: 12),
        ReadingFailedBox(error: invoice.readingError, onRetry: _readAgain),
        if (invoice.readingError == null) IssuesBox(issues: invoice.issues),
        SectionTitle(tr('Fournisseur')),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: _supplierId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tr('Fournisseur'),
                  helperText: _supplierId == null && invoice.readSupplierName != null ? tr('Lu sur la facture : {0}', [invoice.readSupplierName]) : null,
                  fillColor: _flag('supplier') ? AppColors.warnSoft : null,
                ),
                items: [
                  for (final s in _suppliers)
                    DropdownMenuItem(
                      value: s.id,
                      child: Text(s.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => _supplierId = v),
              ),
            ),
            IconButton(tooltip: tr('Nouveau fournisseur'), icon: const Icon(Symbols.add_business_rounded), onPressed: _newSupplier),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: _number,
                decoration: InputDecoration(labelText: tr('N° de facture'), fillColor: _flag('number') ? AppColors.warnSoft : null),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DateField(label: tr('Date'), value: _issuedOn, highlight: _flag('issuedOn'), onChanged: (v) => setState(() => _issuedOn = v)),
            ),
          ],
        ),
        SectionTitle(tr('Nature')),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'goods', label: Text(tr('Marchandises'))),
            ButtonSegment(value: 'overhead', label: Text(tr('Frais généraux'))),
          ],
          selected: {_kind},
          onSelectionChanged: (s) => setState(() => _kind = s.first),
        ),
        const SizedBox(height: 6),
        Text(
          _kind == 'goods' ? tr('Produits revendus ou transformés : ils entrent en stock.') : tr('Électricité, loyer, entretien… : enregistré en charge, sans effet sur le stock.'),
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        if (_kind == 'overhead') ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<int>(
            initialValue: _categoryId,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr('Catégorie de charge')),
            items: [for (final c in _categories) DropdownMenuItem(value: c.id, child: Text(c.name))],
            onChanged: (v) => setState(() => _categoryId = v),
            validator: (v) => v == null ? tr('Choisissez une catégorie') : null,
          ),
        ],
        SectionTitle(
          tr('Lignes ({0})', [_lines.length]),
          trailing: TextButton.icon(
            icon: const Icon(Symbols.add_rounded, size: 20),
            label: Text(tr('Ajouter')),
            onPressed: () => setState(() => _lines = [..._lines, InvoiceLine(designation: '')]),
          ),
        ),
        for (var i = 0; i < _lines.length; i++)
          _LineEditor(
            key: ObjectKey(_lines[i]),
            line: _lines[i],
            index: i,
            products: _kind == 'goods' ? _products : const [],
            issues: invoice.issues.where((issue) => issue.line == i).toList(),
            onChanged: () => setState(() {}),
            onCreateProduct: _newProduct,
            onRemove: () => setState(() => _lines = [..._lines]..removeAt(i)),
          ),
        SectionTitle(tr('Totaux')),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: MoneyField(controller: _exclTax, label: tr('Total HT'), highlight: _flag('totalExclTax')),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: MoneyField(controller: _tax, label: 'TVA', highlight: _flag('totalTax')),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: MoneyField(controller: _stamp, label: tr('Timbre'), required: false, highlight: _flag('stampDuty')),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: MoneyField(controller: _inclTax, label: tr('Total TTC'), highlight: _flag('totalInclTax') || _flag('total')),
                    ),
                  ],
                ),
                _LinesTotalHint(lines: _lines, exclTax: parseDt(_exclTax.text)),
              ],
            ),
          ),
        ),
        SectionTitle(tr('Paiement')),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PaymentEditor(method: _payMethod, paidOn: _paidOn, onChanged: (m, d) => setState(() => (_payMethod = m, _paidOn = d))),
                if (_payMethod == null) DateField(label: tr('Échéance'), value: _dueDate, clearable: true, onChanged: (v) => setState(() => _dueDate = v)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        ActionButton(
          label: tr('Enregistrer le brouillon'),
          secondary: true,
          onPressed: () async {
            await _save();
            if (mounted) showDone(context, tr('Brouillon enregistré.'));
          },
        ),
        const SizedBox(height: 10),
        ActionButton(label: _kind == 'goods' ? tr('Valider et entrer en stock') : tr('Valider la facture'), icon: Symbols.check_rounded, onPressed: _validate),
      ],
    ),
  );
}

class _Reading extends StatelessWidget {
  const _Reading();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text(tr('Lecture du document en cours…'), style: TextStyle(fontWeight: FontWeight.w600)),
          SizedBox(height: 4),
          Text(
            tr('Vous pouvez quitter cet écran : le document vous attendra dans « À vérifier ».'),
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted),
          ),
        ],
      ),
    ),
  );
}

/// Somme des lignes comparée au total HT, pour repérer une ligne oubliée.
class _LinesTotalHint extends StatelessWidget {
  const _LinesTotalHint({required this.lines, required this.exclTax});

  final List<InvoiceLine> lines;
  final int? exclTax;

  @override
  Widget build(BuildContext context) {
    if (lines.isEmpty || exclTax == null) return const SizedBox.shrink();
    final sum = lines.fold<int>(0, (s, l) => s + l.total);
    final gap = exclTax! - sum;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        gap.abs() <= 10 ? tr('Somme des lignes : {0} ✓', [dt(sum)]) : tr('Somme des lignes : {0}, soit {1} d\'écart avec le total HT', [dt(sum), dt(gap.abs())]),
        style: TextStyle(color: gap.abs() <= 10 ? AppColors.ok : AppColors.warn, fontSize: 13),
      ),
    );
  }
}

/// Une ligne de facture : désignation, quantités, prix et rattachement à un produit du stock.
class _LineEditor extends StatefulWidget {
  const _LineEditor({
    super.key,
    required this.line,
    required this.index,
    required this.products,
    required this.issues,
    required this.onChanged,
    required this.onCreateProduct,
    required this.onRemove,
  });

  final InvoiceLine line;
  final int index;
  final List<Product> products;
  final List<Issue> issues;
  final VoidCallback onChanged;
  final Future<Product?> Function(String suggestion) onCreateProduct;
  final VoidCallback onRemove;

  @override
  State<_LineEditor> createState() => _LineEditorState();
}

const _newProductId = -1;

class _LineEditorState extends State<_LineEditor> {
  int _resets = 0;
  late final _designation = TextEditingController(text: widget.line.designation);
  late final _quantity = TextEditingController(text: decimal(widget.line.quantity, digits: 3));
  late final _unitPrice = TextEditingController(text: dtInput(widget.line.unitPrice));
  late final _total = TextEditingController(text: dtInput(widget.line.total));
  late final _conversion = TextEditingController(text: widget.line.conversion == null ? '' : decimal(widget.line.conversion!, digits: 3).replaceAll(' ', ''));

  @override
  void dispose() {
    for (final c in [_designation, _quantity, _unitPrice, _total, _conversion]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _flag(String field) => widget.issues.any((i) => i.field.endsWith('.$field'));

  static double? _num(String text) => double.tryParse(text.replaceAll(RegExp(r'[\s ]'), '').replaceAll(',', '.'));

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final product = widget.products.where((p) => p.id == line.productId).firstOrNull;
    final base = product == null || line.conversion == null ? null : line.quantity * line.conversion!;
    return Card(
      color: widget.issues.isEmpty ? null : AppColors.warnSoft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _designation,
                    decoration: InputDecoration(labelText: tr('Ligne {0}', [widget.index + 1]), filled: false, border: InputBorder.none),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    onChanged: (v) => line.designation = v,
                    validator: (v) => (v ?? '').trim().isEmpty ? tr('Désignation obligatoire') : null,
                  ),
                ),
                IconButton(tooltip: tr('Supprimer la ligne'), icon: const Icon(Symbols.delete_rounded), onPressed: widget.onRemove),
              ],
            ),
            for (final issue in widget.issues)
              Padding(
                padding: const EdgeInsets.only(bottom: 6, right: 8),
                child: Text(issue.message, style: TextStyle(color: AppColors.warn, fontSize: 13)),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _quantity,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
                          decoration: InputDecoration(labelText: tr('Qté'), fillColor: _flag('quantity') ? AppColors.warnSoft : null),
                          onChanged: (v) {
                            line.quantity = _num(v) ?? 0;
                            widget.onChanged();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: MoneyField(controller: _unitPrice, label: tr('Prix unit. HT'), highlight: _flag('unitPrice'), onChanged: (v) => line.unitPrice = parseDt(v) ?? 0),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: MoneyField(
                          controller: _total,
                          label: tr('Total HT'),
                          highlight: _flag('total'),
                          onChanged: (v) {
                            line.total = parseDt(v) ?? 0;
                            widget.onChanged();
                          },
                        ),
                      ),
                    ],
                  ),
                  if (widget.products.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int?>(
                      key: ValueKey('product-${line.productId}-${widget.products.length}-$_resets'),
                      initialValue: line.productId,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('Produit du stock'), fillColor: _flag('product') ? AppColors.warnSoft : null),
                      items: [
                        DropdownMenuItem(value: null, child: Text(tr('Choisir…'))),
                        for (final p in widget.products) DropdownMenuItem(value: p.id, child: Text(p.name)),
                        DropdownMenuItem(
                          value: _newProductId,
                          child: Text(tr('+ Nouveau produit…'), style: TextStyle(color: AppColors.accent)),
                        ),
                      ],
                      validator: (v) => v == null ? tr('Associez un produit du stock') : null,
                      onChanged: (v) async {
                        if (v == _newProductId) {
                          final created = await widget.onCreateProduct(line.designation);
                          // Création annulée : la liste revient sur le choix précédent
                          setState(() => (line.productId = created?.id ?? line.productId, _resets++));
                        } else {
                          setState(() => line.productId = v);
                        }
                        widget.onChanged();
                      },
                    ),
                    if (product != null) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _conversion,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
                        decoration: InputDecoration(
                          labelText: tr('Contenu d\'une unité facturée'),
                          suffixText: unitLabels[product.unit],
                          helperText: base == null
                              ? switch (product.unit) {
                                  'g' => tr('Ex. : 1000 pour un paquet de 1 kg'),
                                  'ml' => tr('Ex. : 700 pour une bouteille de 70 cl'),
                                  _ => tr('Ex. : 50 pour un lot de 50'),
                                }
                              : tr('Entrée en stock : {0}', [quantity(base, product.unit)]),
                          fillColor: _flag('conversion') ? AppColors.warnSoft : null,
                        ),
                        onChanged: (v) => setState(() {
                          line.conversion = _num(v);
                          widget.onChanged();
                        }),
                        validator: (v) => (_num(v ?? '') ?? 0) > 0 ? null : tr('Indiquez le contenu (g, ml ou unités)'),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
