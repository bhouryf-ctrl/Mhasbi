import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'invoice_line_sheet.dart';
import 'invoice_photo.dart';
import 'pay_sheet.dart';
import 'scan_screen.dart';
import 'shelf_parts.dart';
import 'suppliers_screen.dart';

/// Vérification d'une facture lue par l'application, un point douteux à la fois, ou saisie à la main ;
/// puis la facture enregistrée, avec ce qui est entré en stock.
class InvoiceScreen extends StatefulWidget {
  const InvoiceScreen({super.key, required this.invoiceId});

  final int invoiceId;

  @override
  State<InvoiceScreen> createState() => _InvoiceScreenState();
}

/// Ce qui est demandé : le calcul d'une ligne, une lecture incertaine, le produit du stock.
enum _Ask { sum, doubt, item }

class _Point {
  _Point(this.ask, this.line, {this.text, this.done = false}) : before = line == null ? null : InvoiceLine.fromJson(line.toJson());

  final _Ask ask;

  /// null : l'en-tête de la facture
  InvoiceLine? line;
  final String? text;

  /// La ligne avant la réponse, pour « Modifier »
  final InvoiceLine? before;
  bool done;

  /// Choix en cours pour le produit
  int? product;
  bool untracked = false;
}

class _InvoiceScreenState extends State<InvoiceScreen> {
  Invoice? _invoice;
  List<Product> _products = [];
  List<Supplier> _suppliers = [];
  List<Category> _categories = [];
  bool _failed = false;
  Timer? _poll;
  late final Draft _draft = Draft(_api.storage, draftKey(context, 'invoice-${widget.invoiceId}'));

  // --- Saisie
  int? _supplierId;
  String _kind = 'goods';
  int? _categoryId;
  String? _issuedOn;
  String? _dueDate;

  /// Échéance pas encore choisie (saisie à la main)
  bool _dueMissing = false;

  /// Payée à la livraison : le mode ; null : à payer
  String? _paidWith;
  final _number = TextEditingController();
  final _paper = TextEditingController();
  final _stamp = TextEditingController();

  /// HT sans ligne, et TVA quand les taux des lignes ne sont pas connus
  final _excl = TextEditingController();
  final _tax = TextEditingController();
  final _pack = TextEditingController();
  List<InvoiceLine> _lines = [];
  List<_Point> _points = [];
  bool _manual = false;
  bool _open = false;
  bool _touched = false;
  bool _resumed = false;

  /// Vient d'être enregistrée : le titre et le résultat le disent
  bool _justSaved = false;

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
    if (_invoice?.toVerify ?? false) _draft.flush(_state);
    for (final c in [_number, _paper, _stamp, _excl, _tax, _pack]) {
      c.dispose();
    }
    super.dispose();
  }

  // --- Chargement et brouillon

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _failed = false);
    try {
      final r = await Future.wait([_api.get(_path), _api.get('/api/products'), _api.get('/api/suppliers'), _api.get('/api/expense-categories')]);
      if (!mounted) return;
      _products = [for (final p in (r[1] as List).cast<Json>()) Product.fromJson(p)];
      _suppliers = [for (final s in (r[2] as List).cast<Json>()) Supplier.fromJson(s)];
      _categories = [
        for (final c in (r[3] as List).cast<Json>().map(Category.fromJson))
          if (!c.goods) c,
      ];
      await _apply(Invoice.fromJson(r[0] as Json));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _apply(Invoice i, {bool fresh = false}) async {
    if (!mounted) return;
    _fill(i);
    // Lecture en cours : on interroge le serveur jusqu'au résultat
    _poll?.cancel();
    if (i.reading) {
      _poll = Timer(const Duration(seconds: 3), () async {
        try {
          await _apply(Invoice.fromJson(await _api.get(_path) as Json));
        } catch (_) {
          if (mounted) await _apply(i);
        }
      });
    } else if (i.toVerify && !fresh) {
      final d = await _draft.read();
      if (d != null && mounted) setState(() => _restore(d));
    }
  }

  void _fill(Invoice i) => setState(() {
    _invoice = i;
    _supplierId = i.supplier?.id;
    _kind = i.kind;
    _categoryId = i.category?.id;
    _issuedOn = i.issuedOn;
    _dueDate = i.dueDate;
    _paidWith = i.payments.isEmpty ? i.paymentMethod : null;
    _number.text = i.number ?? '';
    _paper.text = dtInput(i.totalInclTax);
    _stamp.text = dtInput(i.stampDuty);
    _excl.text = dtInput(i.totalExclTax);
    _tax.text = dtInput(i.totalTax);
    _lines = i.lines;
    _manual = i.toVerify && (i.readingError != null || (i.lines.isEmpty && i.totalInclTax == null));
    if (_manual && i.stampDuty == 0 && i.lines.isEmpty) _stamp.text = dtInput(1000);
    _dueMissing = _manual && i.dueDate == null && _paidWith == null;
    _open = false;
    _touched = false;
    _resumed = false;
    _guessRate(i);
    _points = _manual || !i.toVerify ? [] : _find(i);
  });

  /// Une seule TVA sur la facture lue : son taux se déduit des totaux.
  void _guessRate(Invoice i) {
    final ht = i.totalExclTax ?? 0, tax = i.totalTax;
    if (ht <= 0 || tax == null || _lines.any((l) => l.vatRate != null)) return;
    for (final rate in vatRates) {
      if ((ht * rate / 100 - tax).abs() <= 10) {
        for (final l in _lines) {
          l.vatRate = rate;
        }
        return;
      }
    }
  }

  List<_Point> _find(Invoice i) {
    final header = {
      for (final x in i.issues)
        if (x.line == null && x.message.contains('lecture incertaine')) x.message,
    };
    return [
      if (header.isNotEmpty) _Point(_Ask.doubt, null, text: header.map(trServer).join('\n')),
      for (final (n, l) in _lines.indexed) ...[
        if (!_close((l.quantity * l.unitPrice).round(), l.total) && l.quantity > 0)
          _Point(_Ask.sum, l)
        else if (i.issues.any((x) => x.line == n && x.message.contains('lecture incertaine')))
          _Point(_Ask.doubt, l, text: i.issues.where((x) => x.line == n && x.message.contains('lecture incertaine')).map((x) => trServer(x.message)).join('\n')),
        if (_kind == 'goods' && _needsProduct(l)) _Point(_Ask.item, l),
      ],
    ];
  }

  static bool _needsProduct(InvoiceLine l) => l.tracked && (l.productId == null || (l.conversion ?? 0) <= 0);

  /// Même tolérance que le serveur : 10 millimes ou un demi pour cent
  static bool _close(int a, int b) => (a - b).abs() <= ((b.abs() * .005).round() < 10 ? 10 : (b.abs() * .005).round());

  Json _state() => {
    'supplierId': _supplierId,
    'kind': _kind,
    'categoryId': _categoryId,
    'issuedOn': _issuedOn,
    'dueDate': _dueDate,
    'dueMissing': _dueMissing,
    'paidWith': _paidWith,
    'number': _number.text,
    'paper': _paper.text,
    'stamp': _stamp.text,
    'excl': _excl.text,
    'tax': _tax.text,
    'manual': _manual,
    'lines': [for (final l in _lines) l.toJson()],
    'points': [
      for (final p in _points) {'ask': p.ask.name, 'line': p.line == null ? null : _lines.indexOf(p.line!), 'text': p.text, 'done': p.done, 'before': p.before?.toJson()},
    ],
  };

  void _restore(Json d) {
    _supplierId = d['supplierId'] as int?;
    _kind = d['kind'] as String? ?? 'goods';
    _categoryId = d['categoryId'] as int?;
    _issuedOn = d['issuedOn'] as String?;
    _dueDate = d['dueDate'] as String?;
    _dueMissing = d['dueMissing'] == true;
    _paidWith = d['paidWith'] as String?;
    _number.text = d['number'] as String? ?? '';
    _paper.text = d['paper'] as String? ?? '';
    _stamp.text = d['stamp'] as String? ?? '';
    _excl.text = d['excl'] as String? ?? '';
    _tax.text = d['tax'] as String? ?? '';
    _manual = d['manual'] == true;
    _lines = [for (final l in (d['lines'] as List? ?? const []).cast<Json>()) InvoiceLine.fromJson(l)];
    _points = [];
    for (final p in (d['points'] as List? ?? const []).cast<Json>()) {
      final n = p['line'] as int?;
      if (n != null && (n < 0 || n >= _lines.length)) continue;
      // « Modifier » doit rendre la ligne lue, pas celle déjà corrigée
      final now = n == null ? null : _lines[n];
      final point = _Point(_Ask.values.byName(p['ask'] as String), p['before'] == null ? now : InvoiceLine.fromJson(p['before'] as Json), text: p['text'] as String?, done: p['done'] == true)
        ..line = now;
      _points.add(point);
    }
    _touched = true;
    _resumed = true;
  }

  /// Chaque changement est gardé sur l'appareil.
  void _edit(VoidCallback change) {
    setState(() {
      change();
      _touched = true;
    });
    _draft.save(_state);
  }

  void _restart() {
    unawaited(_draft.clear());
    final i = _invoice!;
    unawaited(() async {
      try {
        await _apply(Invoice.fromJson(await _api.get(_path) as Json), fresh: true);
      } catch (_) {
        await _apply(i, fresh: true);
      }
      if (mounted) showDone(context, tr('Brouillon effacé'));
    }());
  }

  // --- Calculs

  int get _ht => _lines.isEmpty ? (parseDt(_excl.text) ?? 0) : _lines.fold(0, (a, l) => a + l.total);

  /// Lignes payantes sans taux de TVA
  bool get _rated => _lines.isNotEmpty && _lines.every((l) => l.vatRate != null || l.total == 0);

  /// La TVA lue sur la facture sert tant que les taux des lignes ne sont pas tous connus.
  bool get _taxTyped => !_rated && (_lines.isEmpty || !_manual);

  Map<int, int> get _vatByRate {
    final base = <int, int>{};
    for (final l in _lines) {
      if (l.vatRate != null && l.total > 0) base.update(l.vatRate!, (v) => v + l.total, ifAbsent: () => l.total);
    }
    return {for (final rate in base.keys.toList()..sort()) rate: (base[rate]! * rate / 100).round()};
  }

  int get _vat => _taxTyped ? (parseDt(_tax.text) ?? 0) : _vatByRate.values.fold(0, (a, v) => a + v);
  int get _total => _ht + _vat + (parseDt(_stamp.text) ?? 0);
  int? get _paperTotal => parseDt(_paper.text);

  /// Écart avec le total écrit, au-delà d'un arrondi de 10 millimes
  int get _gap {
    final p = _paperTotal;
    return p == null || (_total - p).abs() <= 10 ? 0 : _total - p;
  }

  String? get _missing {
    final left = _points.where((p) => !p.done).length;
    if (left > 0) return left == 1 ? tr('1 point à vérifier') : tr('{0} points à vérifier', [left]);
    if ((_paperTotal ?? 0) <= 0) return tr('Total à saisir');
    if (_supplierId == null) return tr('Fournisseur à choisir');
    if (_number.text.trim().isEmpty) return tr('Numéro à saisir');
    if (_issuedOn == null) return tr('Date à choisir');
    if (_kind == 'overhead' && _categoryId == null) return tr('Catégorie à choisir');
    if (_dueMissing) return tr('Échéance à choisir');
    if (_lines.isEmpty && _kind == 'goods') return tr('Aucune ligne');
    if (_kind == 'goods' && _lines.any(_needsProduct)) return tr('Produit à choisir');
    if (_manual && _lines.isNotEmpty && !_rated) return tr('TVA à choisir');
    if (_stamp.text.trim().isNotEmpty && parseDt(_stamp.text) == null) return tr('Timbre à corriger');
    return null;
  }

  // --- Enregistrement

  Json _body({required int incl}) => {
    'supplierId': _supplierId,
    'kind': _kind,
    'categoryId': _kind == 'overhead' ? _categoryId : null,
    'number': _number.text.trim().isEmpty ? null : _number.text.trim(),
    'issuedOn': _issuedOn,
    'dueDate': _dueDate,
    'totalExclTax': _ht,
    'totalTax': _vat,
    'stampDuty': parseDt(_stamp.text) ?? 0,
    'totalInclTax': incl,
    'lines': [for (final l in _lines) l.toJson()],
    if (_paidWith != null) ...{'paymentMethod': _paidWith, 'paidOn': _issuedOn} else if (_invoice!.payments.isEmpty && _invoice!.paid) 'paid': false,
  };

  Future<void> _saveDraft() async {
    final saved = Invoice.fromJson(await _api.put(_path, _body(incl: _paperTotal ?? _total)) as Json);
    await _draft.clear();
    if (!mounted) return;
    setState(() {
      _invoice = saved;
      _touched = false;
      _resumed = false;
    });
    showDone(context, tr('Brouillon enregistré.'));
  }

  Future<void> _validate() async {
    if (_gap != 0) {
      final go = await confirmSheet(
        context,
        title: tr('Total différent du papier'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Pair(tr('Calculé'), dt(_total)),
            Pair(tr('Sur la facture'), dt(_paperTotal)),
            Divider(height: 14, color: Palette.current.border),
            Pair(tr('Écart'), dt(_gap, sign: true), strong: true),
          ],
        ),
        ok: tr('Enregistrer quand même'),
        cancel: tr('Corriger'),
      );
      if (!go || !mounted) return;
    }
    final saved = Invoice.fromJson(await _api.put(_path, _body(incl: _total)) as Json);
    if (saved.warnings.isNotEmpty) {
      if (!mounted) return;
      final go = await confirmSheet(context, title: tr('À confirmer'), text: saved.warnings.join('\n\n'), ok: tr('Enregistrer quand même'), cancel: tr('Corriger'));
      if (!go) return;
    }
    final done = Invoice.fromJson(await _api.post('$_path/validate', {if (saved.warnings.isNotEmpty) 'confirm': true}) as Json);
    await _draft.clear();
    _justSaved = true;
    await _refreshProducts();
    await _apply(done);
  }

  Future<void> _refreshProducts() async {
    try {
      final r = await _api.get('/api/products') as List;
      _products = [for (final p in r.cast<Json>()) Product.fromJson(p)];
    } catch (_) {}
  }

  Future<void> _reopen() async {
    try {
      final r = Invoice.fromJson(await _api.post('$_path/reopen', const <String, dynamic>{}) as Json);
      await _draft.clear();
      await _apply(r, fresh: true);
      if (!mounted) return;
      setState(() {
        _justSaved = false;
        _open = true;
      });
      showDone(context, tr('Enregistrement annulé. La facture est à vérifier.'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _delete() async {
    final validated = _invoice!.validated;
    final go = await confirmSheet(
      context,
      title: tr('Supprimer cette facture ?'),
      text: validated ? tr('La photo et la saisie seront supprimées. Son effet sur le stock et les comptes sera annulé.') : tr('La photo et la saisie seront supprimées. Le stock ne change pas.'),
      ok: tr('Supprimer'),
      danger: true,
    );
    if (!go || !mounted) return;
    try {
      await _api.delete(_path);
      await _draft.clear();
      if (!mounted) return;
      _invoice = null;
      showDone(context, tr('Facture supprimée'));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _readAgain() async => _apply(Invoice.fromJson(await _api.post('$_path/read', const <String, dynamic>{}) as Json), fresh: true);

  // --- En-tête et lignes

  Future<void> _newSupplier() async {
    final s = await editSupplier(context, null, name: _invoice?.readSupplierName);
    if (s == null) return;
    _edit(() {
      _suppliers = [..._suppliers, s];
      _supplierId = s.id;
    });
  }

  Future<void> _headSheet() => openSheet<void>(
    context,
    title: tr('Facture'),
    builder: (c) => StatefulBuilder(
      builder: (c, redraw) => Stack2(
        gap: 14,
        children: [
          ..._headFields(redraw),
          Field(label: tr('Total écrit sur la facture'), controller: _paper, decimal: true, unit: currency, onChanged: (_) => _edit(() {})),
          FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('Enregistrer'))),
        ],
      ),
    ),
  );

  int? get _dueDays {
    if (_paidWith != null) return 0;
    if (_dueDate == null || _issuedOn == null) return null;
    final d = DateTime.parse(_dueDate!).difference(DateTime.parse(_issuedOn!)).inDays;
    return const [7, 15, 30, 60].contains(d) ? d : -1;
  }

  void _setDue(int? days) {
    _dueMissing = false;
    _paidWith = days == 0 ? 'cash' : null;
    final from = _issuedOn == null ? businessToday() : DateTime.parse(_issuedOn!);
    if (days == 0) {
      _dueDate = null;
    } else if (days == -1) {
      _dueDate ??= isoDate(from.add(const Duration(days: 45)));
      if (_dueDays != -1) _dueDate = isoDate(from.add(const Duration(days: 45)));
    } else if (days != null) {
      _dueDate = isoDate(DateTime(from.year, from.month, from.day + days));
    }
  }

  List<Widget> _headFields(StateSetter redraw) {
    void edit(VoidCallback f) {
      _edit(f);
      redraw(() {});
    }

    return [
      PickField<int>(
        label: tr('Fournisseur'),
        hint: _invoice?.readSupplierName == null ? tr('Choisir') : tr('Lu : {0}', [_invoice!.readSupplierName]),
        options: [for (final s in _suppliers) (s.id, s.name), (-1, tr('Nouveau fournisseur'))],
        value: _supplierId,
        onPick: (v) async {
          if (v == -1) {
            await _newSupplier();
            redraw(() {});
          } else {
            edit(() => _supplierId = v);
          }
        },
      ),
      Field(label: tr('Numéro'), controller: _number, onChanged: (_) => edit(() {})),
      DateField(
        label: tr('Date de la facture'),
        value: _issuedOn,
        onChanged: (v) => edit(() {
          final days = _dueDays;
          _issuedOn = v;
          if (days != null && days > 0) _setDue(days);
        }),
      ),
      PickField<int>(
        label: tr('Échéance'),
        hint: _dueMissing ? tr('Choisir') : tr('30 jours, comme d\'habitude'),
        options: [
          (0, tr('Payée à la livraison')),
          for (final d in const [7, 15, 30, 60]) (d, tr('{0} jours', [d])),
          (-1, tr('Autre date')),
        ],
        value: _dueDays,
        onPick: (v) => edit(() => _setDue(v)),
      ),
      if (_dueDays == -1) DateField(label: tr('À payer le'), value: _dueDate, onChanged: (v) => edit(() => _dueDate = v)),
      if (_paidWith != null) Choices<String>(options: [for (final m in paymentMethods.entries) (m.key, m.value)], value: _paidWith, onPick: (v) => edit(() => _paidWith = v)),
      Seg<String>(options: [('goods', tr('Marchandises')), ('overhead', tr('Frais généraux'))], value: _kind, onPick: (v) => edit(() => _kind = v)),
      if (_kind == 'overhead')
        PickField<int>(label: tr('Catégorie de charge'), hint: tr('Choisir'), options: [for (final c in _categories) (c.id, c.name)], value: _categoryId, onPick: (v) => edit(() => _categoryId = v)),
    ];
  }

  Future<void> _editLine(InvoiceLine? line) async {
    final r = await editInvoiceLine(
      context,
      line: line,
      products: _products,
      onCreated: (p) => _products = [..._products, p],
      goods: _kind == 'goods',
      vatRate: _lines.lastOrNull?.vatRate,
      vatNeeded: _manual || _rated,
      photo: _manual && _invoice!.pageCount > 0 && MediaQuery.sizeOf(context).width < Breakpoints.desktop ? (path: _path, count: _invoice!.pageCount) : null,
    );
    if (r == null || !mounted) return;
    if (r is InvoiceLine) {
      _edit(() {
        if (line == null) {
          _lines.add(r);
          return;
        }
        _lines[_lines.indexOf(line)] = r;
        for (final p in _points.where((p) => p.line == line)) {
          p
            ..line = r
            ..done = p.ask != _Ask.item || !_needsProduct(r) || p.done;
        }
      });
    } else if (line != null) {
      final at = _lines.indexOf(line), points = [..._points];
      _edit(() {
        _lines.remove(line);
        _points = [
          for (final p in _points)
            if (p.line != line) p,
        ];
      });
      showDone(
        context,
        tr('Ligne supprimée'),
        onUndo: () {
          if (!mounted) return;
          _edit(() {
            _lines.insert(at > _lines.length ? _lines.length : at, line);
            _points = points;
          });
        },
      );
    }
  }

  // --- Écran

  void _photoSheet() => openSheet<void>(
    context,
    title: tr('Photo de la facture'),
    builder: (c) => InvoicePhoto(path: _path, count: _invoice!.pageCount, height: MediaQuery.sizeOf(c).height * .6),
  );

  @override
  Widget build(BuildContext context) {
    final i = _invoice;
    if (i == null || i.reading) {
      return BandPage(
        title: tr('Vérification de la facture'),
        children: [
          Solo(
            child: _failed
                ? Blank(
                    icon: Symbols.cloud_alert_rounded,
                    title: tr('Chargement impossible'),
                    text: tr('Vos données sont intactes.'),
                    action: FilledButton.icon(onPressed: _load, icon: const Icon(Symbols.refresh_rounded, size: 20), label: Text(tr('Réessayer'))),
                  )
                : i == null
                ? const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : Blank(
                    icon: Symbols.document_scanner_rounded,
                    title: tr('Lecture en cours'),
                    text: tr('Vous pouvez quitter : la facture vous attendra dans « À vérifier ».'),
                    action: const SizedBox(width: 200, child: LinearProgressIndicator()),
                  ),
          ),
        ],
      );
    }
    return i.validated ? _result(i) : _check(i);
  }

  Widget _check(Invoice i) {
    final desktop = MediaQuery.sizeOf(context).width >= Breakpoints.desktop;
    final missing = _missing;
    final current = _points.where((p) => !p.done).firstOrNull;
    final main = Stack2(
      children: [
        if (_resumed) DraftNote(text: tr('Brouillon gardé'), onRestart: _restart),
        if (i.readingError != null) _unread(i.readingError!),
        if (_manual)
          Panel(
            gap: 14,
            children: [
              Field(label: tr('Total écrit sur la facture'), controller: _paper, decimal: true, unit: currency, onChanged: (_) => _edit(() {})),
              ..._headFields((_) {}),
            ],
          )
        else
          _head(),
        for (final (n, p) in _points.indexed)
          if (p.done) _solved(p) else if (p == current) _point(p, n),
        _allLines(current),
        if (_touched)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: 300,
              child: ActionButton(label: tr('Enregistrer le brouillon'), secondary: true, onPressed: _saveDraft),
            ),
          ),
      ],
    );
    return BandPage(
      title: _manual ? tr('Saisie de la facture') : tr('Vérification de la facture'),
      actions: [
        if (i.pageCount > 0 && !_manual && !desktop) BandAction(icon: Symbols.image_rounded, label: tr('Voir la photo'), onTap: _photoSheet),
        BandAction(icon: Symbols.delete_rounded, label: tr('Supprimer'), onTap: _delete),
      ],
      bar: FootBar(
        lead: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(missing ?? tr('Total'), style: Txt.muted, maxLines: 2),
            Text(dt(_total), style: Txt.mid),
          ],
        ),
        children: [ActionButton(label: tr('Valider la facture'), onPressed: missing == null ? _validate : null)],
      ),
      children: [
        if (i.pageCount > 0 && desktop)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 85,
                child: InvoicePhoto(path: _path, count: i.pageCount, height: (MediaQuery.sizeOf(context).height - 290).clamp(420, 748)),
              ),
              const SizedBox(width: 18),
              Expanded(flex: 100, child: main),
            ],
          )
        else ...[
          if (i.pageCount > 0 && _manual) InvoicePhoto(path: _path, count: i.pageCount, strip: true),
          if (desktop) ConstrainedBox(constraints: const BoxConstraints(maxWidth: 860), child: main) else main,
        ],
      ],
    );
  }

  Widget _unread(String error) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Note(switch (error) {
        'unreadable' => tr('Photo illisible. Écrivez les informations, ou reprenez la photo.'),
        'file' => tr('Photo introuvable. Écrivez les informations, ou reprenez la photo.'),
        'limit' => tr('Photos du mois épuisées. Écrivez les informations.'),
        _ => tr('La lecture n\'a pas répondu. Relisez dans un moment, ou écrivez les informations.'),
      }, mood: Mood.warn),
      if (error != 'file' && error != 'limit') ...[const SizedBox(height: 10), ActionButton(label: tr('Relire la photo'), icon: Symbols.refresh_rounded, secondary: true, onPressed: _readAgain)],
    ],
  );

  Widget _head() {
    final p = Palette.current;
    final supplier = _suppliers.where((s) => s.id == _supplierId).firstOrNull?.name;
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 14,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(supplier ?? _invoice!.readSupplierName ?? tr('Fournisseur à choisir'), style: Txt.strong),
                  if (supplier == null && _invoice!.readSupplierName != null) Text(tr('Fournisseur à choisir'), style: Txt.body.copyWith(color: p.dangerInk)),
                  Text([_number.text.isEmpty ? tr('Numéro à saisir') : ltr(_number.text), _issuedOn == null ? tr('Date à choisir') : _numeric(_issuedOn!)].join(', '), style: Txt.muted),
                  Text(_dueText(), style: Txt.muted),
                  if (_kind == 'overhead') Text(tr('Frais généraux'), style: Txt.muted),
                ],
              ),
            ),
            Quiet(tr('Modifier'), onTap: _headSheet),
          ],
        ),
      ],
    );
  }

  /// « 24/12/2026 », comme sur la facture
  static String _numeric(String iso) => ltr(iso.split('-').reversed.join('/'));

  String _dueText() {
    if (_paidWith != null) return tr('Payée à la livraison');
    if (_dueDate != null) return '${tr('À payer le')} ${dayMonth(_dueDate!)}';
    if (_issuedOn == null) return tr('Échéance à choisir');
    final d = DateTime.parse(_issuedOn!);
    return '${tr('À payer le')} ${dayMonth(isoDate(DateTime(d.year, d.month, d.day + 30)))}';
  }

  // --- Points à vérifier

  Widget _solved(_Point p) {
    final l = p.line;
    final text = switch (p.ask) {
      _Ask.sum => '${showNumber(l!.quantity).replaceAll('.', ',')} × ${dtPlain(l.unitPrice)}',
      _Ask.doubt => tr('vérifié'),
      _Ask.item => !l!.tracked ? tr('hors stock') : '${_entry(l)} ${tr('en stock')}',
    };
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      children: [
        Row(
          children: [
            Icon(Symbols.check_circle_rounded, size: 22, color: Palette.current.successInk),
            const SizedBox(width: 10),
            Expanded(
              child: Text('${l?.designation ?? tr('En-tête')} : $text', style: Txt.body.copyWith(fontWeight: FontWeight.w500)),
            ),
            Quiet(
              tr('Modifier'),
              onTap: () => _edit(() {
                p.done = false;
                if (p.ask == _Ask.sum) {
                  l!
                    ..quantity = p.before!.quantity
                    ..unitPrice = p.before!.unitPrice
                    ..total = p.before!.total;
                }
                p
                  ..product = null
                  ..untracked = false;
              }),
            ),
          ],
        ),
      ],
    );
  }

  /// Quantité qui entre en stock pour une ligne.
  String _entry(InvoiceLine l) {
    final p = _products.where((p) => p.id == l.productId).firstOrNull;
    return p == null || l.conversion == null ? '' : amountOf(l.quantity * l.conversion!, p.unit);
  }

  Widget _point(_Point p, int n) {
    final c = Palette.current, l = p.line;
    final top = Row(
      children: [
        Text(tr('À vérifier : {0} sur {1}', [n + 1, _points.length]), style: Txt.strong.copyWith(fontSize: 14, color: c.accentInk)),
        const SizedBox(width: 12),
        if (l != null)
          Expanded(
            child: Text(
              l.designation,
              textAlign: TextAlign.end,
              style: Txt.body.copyWith(color: c.inkSecondary),
            ),
          ),
      ],
    );
    final title = Txt.h2.copyWith(fontSize: 19, height: 1.4);
    return Container(
      key: ValueKey('point-$n'),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: c.borderStrong),
      ),
      child: Panel(
        gap: 14,
        children: [
          top,
          ...switch (p.ask) {
            _Ask.doubt => [
              Text(p.text ?? '', style: title),
              FilledButton(onPressed: () => _edit(() => p.done = true), child: Text(tr('C\'est juste'))),
              Quiet(
                tr('Modifier'),
                icon: Symbols.edit_rounded,
                onTap: () async {
                  if (l != null) return _editLine(l);
                  await _headSheet();
                  _edit(() => p.done = true);
                },
              ),
            ],
            _Ask.sum => _sum(p, title),
            _Ask.item => _item(p, title),
          },
        ],
      ),
    );
  }

  List<Widget> _sum(_Point p, TextStyle title) {
    final l = p.line!, q = showNumber(l.quantity).replaceAll('.', ',');
    final computed = (l.quantity * l.unitPrice).round();
    Widget option(int total, int unitPrice) {
      final gap = _paperTotal == null ? null : _totalWith(l, total) - _paperTotal!;
      final right = gap != null && gap.abs() <= 10;
      return _Option(
        onTap: () => _edit(() {
          l
            ..unitPrice = unitPrice
            ..total = total;
          p.done = true;
        }),
        child: LayoutBuilder(
          builder: (context, box) {
            final amount = Text(dtPlain(total), style: Txt.strong.copyWith(fontSize: 18));
            final how = Text('$q × ${dtPlain(unitPrice)}', style: Txt.muted);
            final note = gap == null
                ? null
                : Text.rich(
                    TextSpan(
                      children: [
                        if (right)
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsetsDirectional.only(end: 4),
                              child: Icon(Symbols.check_rounded, size: 18, color: Palette.current.successInk),
                            ),
                          ),
                        TextSpan(text: right ? tr('Tombe juste avec le total du papier') : tr('Écart avec le papier : {0}, TVA comprise', [dt(gap, sign: true)])),
                      ],
                    ),
                    textAlign: box.maxWidth >= 440 ? TextAlign.end : TextAlign.start,
                    style: Txt.muted.copyWith(fontWeight: FontWeight.w500, color: right ? Palette.current.successInk : null),
                  );
            if (box.maxWidth >= 440) {
              return Row(
                children: [
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [amount, how]),
                  const SizedBox(width: 12),
                  Expanded(child: note ?? const SizedBox.shrink()),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: amount),
                    how,
                  ],
                ),
                if (note != null) ...[const SizedBox(height: 4), note],
              ],
            );
          },
        ),
      );
    }

    return [
      Text(tr('{0} × {1} = {2}. La facture dit {3}. Lequel est juste ?', [q, dtPlain(l.unitPrice), dtPlain(computed), dtPlain(l.total)]), style: title),
      option(l.total, (l.total / l.quantity).round()),
      option(computed, l.unitPrice),
      Center(
        child: Quiet(tr('Corriger la quantité ou le prix'), icon: Symbols.edit_rounded, onTap: () => _editLine(l)),
      ),
    ];
  }

  /// Total de la facture si cette ligne valait [value].
  int _totalWith(InvoiceLine line, int value) {
    final before = line.total;
    line.total = value;
    final t = _total;
    line.total = before;
    return t;
  }

  List<Widget> _item(_Point p, TextStyle title) {
    final l = p.line!;
    final id = p.product ?? l.productId;
    final chosen = _products.where((x) => x.id == id).firstOrNull;
    void choose(int? v) => _edit(() {
      p
        ..product = v
        ..untracked = false;
      final x = _products.where((x) => x.id == v).firstOrNull;
      _pack.text = x == null ? '' : countText((l.conversion ?? (x.unit == 'u' ? 1 : 1000)).round(), x.unit);
    });

    final question = Text(tr('{0} : quel produit du stock ?', [l.designation]), style: title);
    if (p.untracked || chosen != null) {
      final (base, wrong) = chosen == null ? (null, null) : readAmount(_pack.text, chosen.unit);
      final fine = p.untracked || (base ?? 0) > 0;
      return [
        question,
        Row(
          children: [
            if (chosen != null) ProductThumb(chosen.name, size: 44) else const Icon(Symbols.block_rounded, size: 28),
            const SizedBox(width: 12),
            Expanded(child: Text(chosen?.name ?? tr('Ne pas suivre en stock'), style: Txt.strong)),
            Quiet(
              tr('Changer'),
              onTap: () => _edit(() {
                p
                  ..product = null
                  ..untracked = false;
                l.productId = null;
              }),
            ),
          ],
        ),
        if (chosen != null) ...[
          Text(tr('Combien dans un paquet ?'), style: title),
          Field(label: tr('Dans un paquet'), controller: _pack, decimal: true, unit: countUnit(chosen.unit), error: wrong, onChanged: (_) => setState(() {})),
          Text(
            '${tr('Entrée en stock')} : ${showNumber(l.quantity).replaceAll('.', ',')} × ${base == null ? '?' : amountOf(base, chosen.unit)} = ${amountOf((base ?? 0) * l.quantity, chosen.unit)}',
            style: Txt.body,
          ),
        ],
        FilledButton(
          onPressed: !fine
              ? null
              : () => _edit(() {
                  l
                    ..productId = p.untracked ? null : chosen!.id
                    ..conversion = p.untracked ? null : base!.toDouble()
                    ..tracked = !p.untracked;
                  p.done = true;
                }),
          child: Text(tr('Confirmer')),
        ),
      ];
    }
    final guess = _guess(l.designation);
    return [
      question,
      if (guess != null)
        _Option(
          onTap: () => choose(guess.id),
          child: Row(
            children: [
              ProductThumb(guess.name, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(guess.name, style: Txt.strong.copyWith(fontSize: 18)),
                    Text('${tr('En stock')} : ${amountOf(guess.quantity, guess.unit)}', style: Txt.muted),
                  ],
                ),
              ),
              Tag(tr('Proposé')),
            ],
          ),
        ),
      PickField<int>(
        label: guess == null ? tr('Produit') : tr('Autre produit'),
        hint: tr('Choisir'),
        options: [
          for (final x in _products)
            if (x.id != guess?.id) (x.id, x.name),
        ],
        value: null,
        onPick: choose,
      ),
      Wrap(
        spacing: 4,
        children: [
          Quiet(
            tr('Nouveau produit'),
            icon: Symbols.add_rounded,
            onTap: () async {
              final created = await createProduct(context, l.designation);
              if (created == null || !mounted) return;
              _products = [..._products, created];
              choose(created.id);
            },
          ),
          Quiet(tr('Ne pas suivre en stock'), onTap: () => _edit(() => p.untracked = true)),
        ],
      ),
    ];
  }

  /// Produit du stock dont le nom partage un mot avec la ligne.
  Product? _guess(String designation) {
    final words = plain(designation).split(RegExp('[^a-z0-9]+')).where((w) => w.length >= 4).map((w) => w.endsWith('s') ? w.substring(0, w.length - 1) : w).toList();
    Product? best;
    var score = 0;
    for (final p in _products) {
      final name = plain(p.name);
      final n = words.where(name.contains).length;
      if (n > score) (best, score) = (p, n);
    }
    return best;
  }

  // --- Lignes et totaux

  Widget _allLines(_Point? current) {
    final p = Palette.current;
    final folded = current != null && !_manual;
    final show = !folded || _open;
    final muted = Txt.body.copyWith(color: p.inkSecondary);
    Widget total(String label, String value) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 34),
      child: Row(
        children: [
          Expanded(child: Text(label, style: muted)),
          Text(value, style: Txt.body),
        ],
      ),
    );
    Widget input(String label, TextEditingController c, {String? error}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: muted)),
          SizedBox(
            width: 140,
            child: Semantics(
              label: label,
              child: TextField(
                controller: c,
                textAlign: TextAlign.end,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: Txt.body,
                onChanged: (_) => _edit(() {}),
                decoration: InputDecoration(isDense: true, suffixText: currency),
              ),
            ),
          ),
        ],
      ),
    );
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      children: [
        if (folded)
          Semantics(
            button: true,
            expanded: show,
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    Expanded(child: Text(tr('Toute la facture'), style: Txt.h2)),
                    Text(_lines.length == 1 ? tr('1 ligne') : tr('{0} lignes', [_lines.length]), style: muted),
                    const SizedBox(width: 6),
                    Icon(show ? Symbols.expand_less_rounded : Symbols.expand_more_rounded, size: 22),
                  ],
                ),
              ),
            ),
          )
        else
          Semantics(header: true, child: Text(tr('Lignes'), style: Txt.h2)),
        if (show) ...[
          if (_lines.isNotEmpty)
            Lines(
              children: [
                for (final l in _lines)
                  Line(
                    title: l.designation,
                    sub: [
                      '${showNumber(l.quantity).replaceAll('.', ',')} × ${dtPlain(l.unitPrice)}',
                      if (_kind == 'goods' && !l.tracked) tr('hors stock') else if (_kind == 'goods' && _entry(l).isNotEmpty) _entry(l),
                    ].join(', '),
                    trailing: l.total == 0 && l.unitPrice == 0 ? Tag(tr('Offert')) : null,
                    value: dtPlain(l.total),
                    onTap: () => _editLine(l),
                  ),
              ],
            ),
          OutlinedButton.icon(onPressed: () => _editLine(null), icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Ajouter une ligne'))),
          Column(
            children: [
              if (_lines.isEmpty) input(tr('Total HT'), _excl) else total(tr('Total HT'), dt(_ht)),
              if (_taxTyped)
                input('TVA', _tax)
              else ...[
                for (final v in _vatByRate.entries) total('TVA ${ltr('${v.key} %')}', dt(v.value)),
                if (!_rated)
                  Row(
                    children: [
                      Expanded(child: Text('TVA', style: muted)),
                      SizedBox(
                        width: 160,
                        child: PickField<int>(
                          label: tr('Taux des lignes'),
                          hint: tr('Choisir'),
                          options: [for (final v in vatRates) (v, '$v %')],
                          value: null,
                          onPick: (v) => _edit(() {
                            for (final l in _lines.where((l) => l.vatRate == null)) {
                              l.vatRate = v;
                            }
                          }),
                        ),
                      ),
                    ],
                  ),
              ],
              input(tr('Timbre'), _stamp),
              if (_stamp.text.trim().isNotEmpty && parseDt(_stamp.text) == null) Problem(tr('Écrivez seulement un nombre.')),
              Divider(height: 14, color: p.border),
              Row(
                children: [
                  Expanded(
                    child: Text(tr('Total'), style: Txt.strong.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
                  ),
                  Text(dt(_total), style: Txt.strong.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
                ],
              ),
            ],
          ),
          if (_paperTotal != null && current == null && _total > 0)
            _gap != 0
                ? Note(tr('La facture dit {0}. Écart : {1}', [dt(_paperTotal), dt(_gap, sign: true)]), mood: Mood.warn)
                : Row(
                    children: [
                      Icon(Symbols.check_rounded, size: 18, color: p.successInk),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(tr('Identique au total du papier'), style: Txt.strong.copyWith(color: p.successInk)),
                      ),
                    ],
                  ),
        ],
      ],
    );
  }

  // --- Facture enregistrée

  Widget _result(Invoice i) {
    final p = Palette.current;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final entered = <int, double>{};
    for (final l in i.lines) {
      if (l.productId != null && l.conversion != null) entered.update(l.productId!, (v) => v + l.quantity * l.conversion!, ifAbsent: () => l.quantity * l.conversion!);
    }
    final left = Stack2(
      children: [
        Panel(
          children: [
            Row(
              children: [
                Icon(Symbols.check_circle_rounded, size: 22, color: p.successInk),
                const SizedBox(width: 8),
                Expanded(
                  child: Text([i.supplierName, if (i.number != null) ltr(i.number!)].join(', '), style: Txt.strong.copyWith(color: p.successInk)),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(dt(i.totalInclTax), style: Txt.big),
                if (i.paid)
                  Text(
                    [
                      tr('Payée le {0}', [dayMonth(i.paidOn!)]),
                      if (i.payments.isEmpty && i.paymentMethod != null) paymentMethods[i.paymentMethod]!,
                    ].join(', '),
                    style: Txt.body,
                  )
                else ...[
                  Text(i.dueOn == null ? tr('À payer') : '${tr('À payer le')} ${dayMonth(i.dueOn!)}', style: Txt.body.copyWith(color: i.overdue ? p.dangerInk : null)),
                  if (i.paidAmount > 0) Text('${tr('Reste à payer')} : ${dt(i.remaining)}', style: Txt.strong),
                ],
              ],
            ),
            if (!i.paid)
              FilledButton.icon(
                onPressed: () => payInvoice(context, i, onChanged: _load),
                icon: const Icon(Symbols.payments_rounded, size: 20),
                label: Text(tr('Payer')),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SuppliersScreen())),
                  icon: const Icon(Symbols.event_rounded, size: 20),
                  label: Text(tr('Voir les échéances')),
                ),
                Quiet(tr('Annuler l\'enregistrement'), icon: Symbols.undo_rounded, onTap: _reopen),
              ],
            ),
          ],
        ),
        if (i.payments.isNotEmpty || i.paid)
          Panel(
            title: tr('Paiements'),
            gap: 6,
            children: [
              Lines(
                children: [
                  for (final x in i.payments)
                    _payment(i, x['id'] as int, x['paidOn'] as String, x['fromDrawer'] == true ? tr('Espèces du tiroir') : paymentMethods[x['method']] ?? '', x['amount'] as int),
                  if (i.payments.isEmpty) _payment(i, 0, i.paidOn!, paymentMethods[i.paymentMethod] ?? '', i.totalInclTax ?? 0),
                ],
              ),
            ],
          ),
      ],
    );
    final right = Stack2(
      children: [
        if (i.kind == 'goods')
          Panel(
            title: tr('Entré en stock'),
            gap: 6,
            children: [
              if (entered.isEmpty)
                Text(tr('Aucun produit suivi en stock'), style: Txt.body.copyWith(color: p.inkSecondary))
              else
                Lines(
                  children: [
                    for (final e in entered.entries)
                      if (_products.where((x) => x.id == e.key).firstOrNull case final x?)
                        Line(
                          title: x.name,
                          sub: '${tr('En stock')} : ${amountOf(x.quantity, x.unit)}',
                          lead: ProductThumb(x.name, size: 44),
                          trailing: Text(signedAmount(e.value, x.unit), style: Txt.strong.copyWith(color: p.successInk)),
                        ),
                  ],
                ),
            ],
          ),
        Panel(
          title: tr('Lignes'),
          gap: 6,
          children: [
            Lines(
              children: [for (final l in i.lines) Line(title: l.designation, sub: '${showNumber(l.quantity).replaceAll('.', ',')} × ${dtPlain(l.unitPrice)}', value: dtPlain(l.total))],
            ),
            if (i.kind == 'overhead') Pair(tr('Frais généraux'), i.category?.name ?? ''),
            Pair(tr('Date de la facture'), i.issuedOn == null ? '–' : date(i.issuedOn!, long: true)),
            Pair(tr('Total HT'), dt(i.totalExclTax)),
            Pair('TVA', dt(i.totalTax)),
            if (i.stampDuty > 0) Pair(tr('Timbre'), dt(i.stampDuty)),
            Pair(tr('Total'), dt(i.totalInclTax), strong: true),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Quiet(tr('Supprimer la facture'), icon: Symbols.delete_rounded, onTap: _delete),
        ),
      ],
    );
    return BandPage(
      title: _justSaved ? tr('Facture enregistrée') : tr('Facture'),
      onRefresh: _load,
      actions: [
        BandAction(
          icon: Symbols.add_a_photo_rounded,
          label: tr('Ajouter une facture'),
          primary: true,
          onTap: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const ScanScreen())),
        ),
        if (i.pageCount > 0) BandAction(icon: Symbols.image_rounded, label: tr('Voir la photo'), onTap: _photoSheet),
      ],
      children: [
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              const SizedBox(width: 18),
              Expanded(child: right),
            ],
          )
        else ...[
          left,
          right,
        ],
      ],
    );
  }

  Widget _payment(Invoice i, int id, String on, String way, int amount) => Line(
    title: dt(amount),
    sub: '${date(on)}, $way',
    trailing: IconButton(
      tooltip: '${tr('Annuler ce paiement')} : ${dt(amount)}',
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      icon: const Icon(Symbols.undo_rounded, size: 22),
      onPressed: () async {
        try {
          await _api.delete('$_path/payments/$id');
          if (mounted) showDone(context, tr('Paiement annulé'));
          await _load();
        } catch (e) {
          if (mounted) showError(context, e);
        }
      },
    ),
  );
}

/// Réponse proposée : une carte à toucher.
class _Option extends StatelessWidget {
  const _Option({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Material(
      color: Palette.current.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: Palette.current.borderStrong),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), child: child),
        ),
      ),
    ),
  );
}
