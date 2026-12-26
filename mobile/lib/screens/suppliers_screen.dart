import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'invoice_screen.dart';
import 'pay_sheet.dart';
import 'scan_screen.dart';
import 'shelf_parts.dart';

/// Fournisseurs : ce qu'il faut payer, par échéance, puis chaque fournisseur avec ce qui lui est dû.
class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

typedef _Data = ({List<Supplier> suppliers, Map<int, Json> totals, List<Invoice> due});

int _days(Invoice i) => i.dueOn == null ? 999 : DateTime.parse(i.dueOn!).difference(DateTime.parse(isoDate(businessToday()))).inDays;

/// « demain », « dans 6 jours », « 3 jours de retard »
String _when(Invoice i) => switch (_days(i)) {
  999 => tr('sans échéance'),
  -1 => tr('1 jour de retard'),
  < 0 && final d => tr('{0} jours de retard', [-d]),
  0 => tr('aujourd\'hui'),
  1 => tr('demain'),
  final d => tr('dans {0} jours', [d]),
};

class _SuppliersScreenState extends State<SuppliersScreen> {
  final _loader = GlobalKey<BandLoaderState<_Data>>();
  String _query = '';

  Future<void> _reload() async => _loader.currentState?.reload();

  Future<_Data> _load() async {
    final api = SessionScope.api(context);
    final r = await Future.wait([
      api.get('/api/suppliers'),
      api.get('/api/suppliers/balances'),
      api.get('/api/invoices', {'unpaid': '1'}),
    ]);
    return (
      suppliers: [for (final s in (r[0] as List).cast<Json>()) Supplier.fromJson(s)],
      totals: {for (final b in (r[1] as List).cast<Json>()) b['supplierId'] as int: b},
      due: [for (final i in (r[2] as List).cast<Json>()) Invoice.fromJson(i)],
    );
  }

  Future<void> _go(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    await _reload();
  }

  Future<void> _new() async {
    final s = await editSupplier(context, null);
    if (s == null) return;
    if (mounted) showDone(context, tr('Fournisseur ajouté'));
    await _reload();
  }

  void _pay(Invoice i) => payInvoice(context, i, onChanged: _reload);

  void _pick(List<Invoice> due) => openSheet<void>(
    context,
    title: tr('Quelle facture payer ?'),
    builder: (c) => Lines(
      children: [
        for (final i in due)
          Line(
            title: i.supplierName,
            subWidget: Text('${_dueText(i)}, ${_when(i)}', style: Txt.muted.copyWith(color: i.overdue ? Palette.current.dangerInk : null)),
            value: dt(i.remaining),
            arrow: false,
            onTap: () {
              Navigator.pop(c);
              _pay(i);
            },
          ),
      ],
    ),
  );

  static String _dueText(Invoice i) => i.dueOn == null ? tr('Sans échéance') : dayMonth(i.dueOn!);

  void _open(Invoice i, _Data data) => openSheet<void>(
    context,
    title: i.number == null ? tr('Facture sans numéro') : tr('Facture {0}', [ltr(i.number!)]),
    builder: (c) {
      final p = Palette.current;
      final supplier = data.suppliers.where((s) => s.id == i.supplier?.id).firstOrNull;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(i.supplierName, style: Txt.body.copyWith(color: p.inkSecondary)),
          Text(dt(i.remaining > 0 ? i.remaining : i.totalInclTax), style: Txt.big),
          Text(i.remaining > 0 ? '${tr('À payer le')} ${_dueText(i)}, ${_when(i)}' : tr('Payée'), style: Txt.body.copyWith(color: i.remaining > 0 && i.overdue ? p.dangerInk : null)),
          const SizedBox(height: 14),
          if (i.issuedOn != null) Pair(tr('Date de la facture'), dayMonth(i.issuedOn!)),
          Pair(tr('Total'), dt(i.totalInclTax)),
          Pair(tr('Déjà payé'), dt((i.totalInclTax ?? 0) - i.remaining)),
          for (final x in i.payments) _payment(c, i, x),
          const SizedBox(height: 14),
          _two([
            if (supplier != null)
              OutlinedButton(
                onPressed: () {
                  Navigator.pop(c);
                  _supplier(supplier, data);
                },
                child: Text(tr('Voir le fournisseur')),
              ),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(c);
                _go(InvoiceScreen(invoiceId: i.id));
              },
              child: Text(tr('Voir la facture')),
            ),
          ]),
          if (i.remaining > 0 && i.validated) ...[
            const SizedBox(height: 10),
            FilledButton(
              onPressed: () {
                Navigator.pop(c);
                _pay(i);
              },
              child: Text(tr('Payer')),
            ),
          ],
        ],
      );
    },
  );

  /// Un paiement déjà fait, avec son annulation.
  Widget _payment(BuildContext sheet, Invoice i, Json x) => Row(
    children: [
      Expanded(child: Text('${dayMonth(x['paidOn'] as String)}, ${x['fromDrawer'] == true ? tr('Espèces du tiroir') : paymentMethods[x['method']] ?? ''}', style: Txt.muted)),
      Text(dt(x['amount'] as int), style: Txt.body),
      IconButton(
        tooltip: '${tr('Annuler ce paiement')} : ${dt(x['amount'] as int)}',
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        icon: const Icon(Symbols.undo_rounded, size: 22),
        onPressed: () async {
          try {
            await SessionScope.api(context).delete('/api/invoices/${i.id}/payments/${x['id']}');
            if (sheet.mounted) Navigator.pop(sheet);
            if (mounted) showDone(context, tr('Paiement annulé'));
            await _reload();
          } catch (e) {
            if (mounted) showError(context, e);
          }
        },
      ),
    ],
  );

  static Widget _two(List<Widget> buttons) => Row(
    children: [
      for (final (i, b) in buttons.indexed) ...[if (i > 0) const SizedBox(width: 10), Expanded(child: b)],
    ],
  );

  void _supplier(Supplier s, _Data data) => openSheet<void>(
    context,
    title: s.name,
    builder: (c) => _SupplierSheet(
      supplier: s,
      totals: data.totals[s.id],
      onOpen: (i) {
        Navigator.pop(c);
        i.validated ? _open(i, data) : _go(InvoiceScreen(invoiceId: i.id));
      },
      onPay: (i) {
        Navigator.pop(c);
        _pay(i);
      },
      onEdit: () async {
        Navigator.pop(c);
        if (await editSupplier(context, s) != null) await _reload();
      },
    ),
  );

  @override
  Widget build(BuildContext context) => BandLoader<_Data>(
    key: _loader,
    title: tr('Fournisseurs'),
    load: _load,
    builder: (context, data, reload) {
      final due = data.due;
      final width = MediaQuery.sizeOf(context).width;
      return BandPage(
        title: tr('Fournisseurs'),
        onRefresh: _reload,
        actions: [
          if (due.isNotEmpty) BandAction(icon: Symbols.payments_rounded, label: tr('Payer'), primary: true, onTap: () => _pick(due)),
          BandAction(icon: Symbols.receipt_long_rounded, label: tr('Ajouter une facture'), primary: due.isEmpty, onTap: () => _go(const ScanScreen())),
        ],
        children: [
          if (width >= Breakpoints.desktop)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 8, child: _calendar(data)),
                const SizedBox(width: 18),
                Expanded(flex: 5, child: _all(data, width)),
              ],
            )
          else ...[
            _calendar(data),
            _all(data, width),
          ],
        ],
      );
    },
  );

  /// À payer : en retard, cette semaine, plus tard.
  Widget _calendar(_Data data) {
    final p = Palette.current;
    final groups = [
      (
        tr('En retard'),
        [
          for (final i in data.due)
            if (_days(i) < 0) i,
        ],
        true,
      ),
      (
        tr('Cette semaine'),
        [
          for (final i in data.due)
            if (_days(i) >= 0 && _days(i) <= 7) i,
        ],
        false,
      ),
      (
        tr('Plus tard'),
        [
          for (final i in data.due)
            if (_days(i) > 7) i,
        ],
        false,
      ),
    ];
    return Panel(
      title: tr('À payer'),
      trailing: Text(dt(data.due.fold<int>(0, (a, i) => a + i.remaining)), style: Txt.mid),
      children: [
        if (data.due.isEmpty)
          Row(
            children: [
              Icon(Symbols.check_circle_rounded, size: 22, color: p.successInk),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tr('Toutes les factures sont payées'), style: Txt.strong.copyWith(color: p.successInk)),
              ),
            ],
          ),
        for (final (title, list, late) in groups)
          if (list.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Divider(height: 1, color: p.border),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(title, style: Txt.h3.copyWith(color: late ? p.dangerInk : p.inkSecondary)),
                    ),
                    Text(dt(list.fold<int>(0, (a, i) => a + i.remaining)), style: Txt.body.copyWith(color: p.inkSecondary)),
                  ],
                ),
                for (final i in list) _due(i, data, late),
              ],
            ),
      ],
    );
  }

  Widget _due(Invoice i, _Data data, bool late) {
    final p = Palette.current;
    final parts = i.dueOn == null ? ('–', '') : _dayAndMonth(i.dueOn!);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: () => _open(i, data),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 72,
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                  decoration: BoxDecoration(color: late ? p.danger.withValues(alpha: .1) : p.primarySoft, borderRadius: BorderRadius.circular(10)),
                  child: Column(
                    children: [
                      Text(
                        parts.$1,
                        style: Txt.strong.copyWith(fontSize: 20, fontWeight: FontWeight.w700, height: 1.15, color: late ? p.dangerInk : null),
                      ),
                      Text(
                        parts.$2,
                        textAlign: TextAlign.center,
                        style: Txt.muted.copyWith(fontSize: 13, height: 1.15, color: late ? p.dangerInk : null),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(i.supplierName, style: Txt.strong),
                      Text([_when(i), if (i.paidAmount > 0) tr('payée en partie')].join(', '), style: Txt.muted.copyWith(color: late ? p.dangerInk : null)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(dt(i.remaining), style: Txt.strong),
                const SizedBox(width: 4),
                Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded, size: 22, color: p.inkSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _all(_Data data, double width) {
    final suppliers = [
      for (final s in data.suppliers)
        if (matches(s.name, _query)) s,
    ]..sort((a, b) => (data.totals[b.id]?['due'] as int? ?? 0).compareTo(data.totals[a.id]?['due'] as int? ?? 0));
    final columns = width >= Breakpoints.tablet && width < Breakpoints.desktop ? 3 : 1;
    Widget card(Supplier s) {
      final t = data.totals[s.id];
      final due = t?['due'] as int? ?? 0, next = t?['nextDue'] as String?;
      final sub = due == 0 || next == null ? tr('Rien à payer') : '${(t?['overdue'] as int? ?? 0) > 0 ? tr('En retard depuis le') : tr('À payer le')} ${dayMonth(next)}';
      final amount = Text(dt(due), style: Txt.mid.copyWith(fontSize: columns == 1 ? 18 : 20));
      return Semantics(
        button: true,
        child: Material(
          color: Palette.current.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.card),
            side: BorderSide(color: Palette.current.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _supplier(s, data),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: columns == 1
                  ? Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.name, style: Txt.strong),
                              Text(sub, style: Txt.muted),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        amount,
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, style: Txt.strong),
                        amount,
                        Text(sub, style: Txt.muted),
                      ],
                    ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(header: true, child: Text(tr('Par fournisseur'), style: Txt.h2)),
            ),
            GuideTarget(
              'suppliers.new',
              child: Quiet(tr('Nouveau'), icon: Symbols.add_rounded, onTap: _new),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (data.suppliers.length >= 10) ...[SearchBox(label: tr('Chercher un fournisseur'), onChanged: (v) => setState(() => _query = v)), const SizedBox(height: 10)],
        if (suppliers.isEmpty) Text(data.suppliers.isEmpty ? tr('Aucun fournisseur') : tr('Aucun fournisseur trouvé'), style: Txt.body.copyWith(color: Palette.current.inkSecondary)),
        for (var i = 0; i < suppliers.length; i += columns)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
            child: columns == 1
                ? card(suppliers[i])
                : IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var j = i; j < i + columns; j++) ...[if (j > i) const SizedBox(width: 10), Expanded(child: j < suppliers.length ? card(suppliers[j]) : const SizedBox.shrink())],
                      ],
                    ),
                  ),
          ),
      ],
    );
  }
}

/// Jour et mois séparés, pour la case de date : (« 28 », « décembre »).
(String, String) _dayAndMonth(String iso) {
  final text = dayMonth(iso);
  final cut = text.indexOf(' ');
  return cut < 0 ? (text, '') : (text.substring(0, cut), text.substring(cut + 1));
}

/// Ce qui est dû, le prochain paiement, toutes les factures ; appeler, payer, modifier.
class _SupplierSheet extends StatefulWidget {
  const _SupplierSheet({required this.supplier, required this.totals, required this.onOpen, required this.onPay, required this.onEdit});

  final Supplier supplier;
  final Json? totals;
  final ValueChanged<Invoice> onOpen;
  final ValueChanged<Invoice> onPay;
  final VoidCallback onEdit;

  @override
  State<_SupplierSheet> createState() => _SupplierSheetState();
}

class _SupplierSheetState extends State<_SupplierSheet> {
  late final Future<List<Invoice>> _invoices = () async {
    final r = await SessionScope.api(context).get('/api/invoices', {'supplier': '${widget.supplier.id}'}) as List;
    final all = [for (final i in r.cast<Json>()) Invoice.fromJson(i)];
    bool open(Invoice i) => i.validated && i.remaining > 0;
    return [...all.where(open).toList()..sort((a, b) => _days(a).compareTo(_days(b))), ...all.where((i) => !open(i))];
  }();

  @override
  Widget build(BuildContext context) {
    final s = widget.supplier, t = widget.totals;
    final next = t?['nextDue'] as String?;
    return FutureBuilder<List<Invoice>>(
      future: _invoices,
      builder: (context, r) {
        final first = r.data?.where((i) => i.validated && i.remaining > 0).firstOrNull;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('Vous devez'), style: Txt.body.copyWith(color: Palette.current.inkSecondary)),
            Text(dt(t?['due'] as int? ?? 0), style: Txt.big),
            if (next != null) Text('${tr('Prochain paiement le')} ${dayMonth(next)}', style: Txt.body),
            const SizedBox(height: 14),
            if (r.hasError)
              Text(tr('Chargement impossible'), style: Txt.body)
            else if (!r.hasData)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (r.data!.isEmpty)
              Text(tr('Aucune facture'), style: Txt.body.copyWith(color: Palette.current.inkSecondary))
            else
              Lines(
                children: [
                  for (final i in r.data!)
                    Line(
                      title: i.number == null ? tr('Sans numéro') : ltr(i.number!),
                      sub: !i.validated
                          ? tr('À vérifier')
                          : i.remaining > 0
                          ? '${i.dueOn == null ? tr('Sans échéance') : dayMonth(i.dueOn!)}, ${_when(i)}'
                          : tr('Payée'),
                      value: dt(i.remaining > 0 ? i.remaining : i.totalInclTax),
                      onTap: () => widget.onOpen(i),
                    ),
                ],
              ),
            const SizedBox(height: 14),
            Pair(tr('Total acheté'), dt(t?['bought'] as int? ?? 0)),
            if (s.phone != null) Pair(tr('Téléphone'), ltr(s.phone!)),
            if (s.taxId != null) Pair(tr('Matricule fiscal'), ltr(s.taxId!)),
            const SizedBox(height: 14),
            _SuppliersScreenState._two([
              if (s.phone != null)
                OutlinedButton.icon(
                  onPressed: () => launchUrl(Uri(scheme: 'tel', path: s.phone!.replaceAll(' ', ''))),
                  icon: const Icon(Symbols.call_rounded, size: 20),
                  label: Text(tr('Appeler')),
                ),
              OutlinedButton.icon(onPressed: widget.onEdit, icon: const Icon(Symbols.edit_rounded, size: 20), label: Text(tr('Modifier'))),
            ]),
            if (first != null) ...[const SizedBox(height: 10), FilledButton(onPressed: () => widget.onPay(first), child: Text(tr('Payer')))],
          ],
        );
      },
    );
  }
}

/// Nouveau fournisseur, ou correction de sa fiche. Renvoie la fiche enregistrée, null si rien n'a changé.
Future<Supplier?> editSupplier(BuildContext context, Supplier? supplier, {String? name}) => openSheet<Supplier>(
  context,
  title: supplier == null ? tr('Nouveau fournisseur') : tr('Modifier le fournisseur'),
  builder: (_) => _SupplierForm(supplier: supplier, name: name),
);

class _SupplierForm extends StatefulWidget {
  const _SupplierForm({this.supplier, this.name});

  final Supplier? supplier;
  final String? name;

  @override
  State<_SupplierForm> createState() => _SupplierFormState();
}

class _SupplierFormState extends State<_SupplierForm> {
  late final _name = TextEditingController(text: widget.supplier?.name ?? widget.name);
  late final _phone = TextEditingController(text: widget.supplier?.phone);
  late final _taxId = TextEditingController(text: widget.supplier?.taxId);
  String? _nameError;
  String? _phoneError;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _taxId.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final api = SessionScope.api(context);
    final name = _name.text.trim(), phone = _phone.text.trim(), taxId = _taxId.text.trim();
    final digits = phone.replaceAll(RegExp(r'\D'), '').length;
    setState(() {
      _nameError = name.isEmpty ? tr('Écrivez le nom du fournisseur.') : null;
      _phoneError = phone.isNotEmpty && digits < 8 ? tr('Écrivez les 8 chiffres du numéro.') : null;
    });
    if (_nameError != null || _phoneError != null) return;
    final known = [for (final s in (await api.get('/api/suppliers') as List).cast<Json>()) Supplier.fromJson(s)];
    if (!mounted) return;
    if (known.any((s) => s.id != widget.supplier?.id && plain(s.name) == plain(name))) {
      return setState(() => _nameError = tr('Ce fournisseur existe déjà.'));
    }
    final body = {'name': name, 'phone': phone.isEmpty ? null : phone, 'taxId': taxId.isEmpty ? null : taxId};
    final r = widget.supplier == null ? await api.post('/api/suppliers', body) : await api.patch('/api/suppliers/${widget.supplier!.id}', body);
    if (mounted) Navigator.pop(context, Supplier.fromJson(r as Json));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Field(label: tr('Nom'), controller: _name, error: _nameError, autofocus: true),
      const SizedBox(height: 14),
      Field(label: tr('Téléphone'), controller: _phone, error: _phoneError, whole: true),
      if (widget.supplier != null) ...[const SizedBox(height: 14), Field(label: tr('Matricule fiscal'), controller: _taxId)],
      const SizedBox(height: 14),
      ActionButton(label: widget.supplier == null ? tr('Ajouter') : tr('Enregistrer'), onPressed: _save),
    ],
  );
}
