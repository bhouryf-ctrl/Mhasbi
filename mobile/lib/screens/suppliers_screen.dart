import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'invoice_screen.dart';

/// Fournisseurs : total acheté, reste à payer et factures de chacun ; création et correction.
class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

/// Chiffres d'un fournisseur, calculés à partir de ses factures validées.
class _Totals {
  int bought = 0;
  int due = 0;
  int overdue = 0;
  String? last;
  final invoices = <Invoice>[];
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  var _loader = GlobalKey<LoaderState<(List<Supplier>, List<Invoice>)>>();

  void _reload() => setState(() => _loader = GlobalKey());

  static Map<int, _Totals> _totals(List<Invoice> invoices) {
    final today = isoDate(DateTime.now());
    final out = <int, _Totals>{};
    for (final i in invoices) {
      final s = i.supplier;
      if (s == null) continue;
      final t = out.putIfAbsent(s.id, _Totals.new)..invoices.add(i);
      if (!i.validated) continue;
      final amount = i.totalInclTax ?? 0;
      t.bought += amount;
      if (!i.paid) {
        t.due += amount;
        if (i.dueDate != null && i.dueDate!.compareTo(today) < 0) t.overdue += amount;
      }
      final day = i.issuedOn;
      if (day != null && (t.last == null || day.compareTo(t.last!) > 0)) t.last = day;
    }
    return out;
  }

  Future<void> _edit(Supplier? supplier) async {
    final changed = await showSupplierForm(context, supplier);
    if (changed) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Fournisseurs'))),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => _edit(null), icon: const Icon(Symbols.add_rounded), label: Text(tr('Nouveau fournisseur'))),
      body: Loader<(List<Supplier>, List<Invoice>)>(
        key: _loader,
        load: () async {
          final r = await Future.wait([api.get('/api/suppliers'), api.get('/api/invoices')]);
          return ((r[0] as List).cast<Json>().map(Supplier.fromJson).toList(), (r[1] as List).cast<Json>().map(Invoice.fromJson).toList());
        },
        builder: (context, data, reload) {
          final (suppliers, invoices) = data;
          final totals = _totals(invoices);
          final due = totals.values.fold(0, (sum, t) => sum + t.due);
          final overdue = totals.values.fold(0, (sum, t) => sum + t.overdue);
          return ScreenList(
            bottom: 96,
            children: [
              Row(
                children: [
                  Expanded(
                    child: StatCard(compact: true, label: tr('Reste à payer'), value: dt(due), note: tr('{0} fournisseur(s)', [suppliers.length])),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatCard(
                      compact: true,
                      label: tr('En retard'),
                      value: dt(overdue),
                      note: overdue > 0 ? tr('échéance dépassée') : tr('rien en retard'),
                      noteColor: overdue > 0 ? AppColors.danger : AppColors.ok,
                    ),
                  ),
                ],
              ),
              SectionTitle(tr('Vos fournisseurs')),
              RowsCard(
                empty: tr('Aucun fournisseur. Ils se créent aussi en vérifiant une facture.'),
                children: [
                  for (final s in suppliers)
                    InfoRow(
                      leading: CircleAvatar(
                        radius: 18,
                        backgroundColor: AppColors.accentSoft,
                        child: Text(
                          s.name.substring(0, 1).toUpperCase(),
                          style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.w700),
                        ),
                      ),
                      label: s.name,
                      sub: [
                        tr('{0} facture(s)', [totals[s.id]?.invoices.length ?? 0]),
                        if (totals[s.id]?.last != null) tr('dernière le {0}', [date(totals[s.id]!.last!)]),
                      ].join(' · '),
                      value: dt(totals[s.id]?.bought ?? 0),
                      valueSub: (totals[s.id]?.due ?? 0) > 0 ? tr('{0} à payer', [dt(totals[s.id]!.due)]) : tr('acheté'),
                      valueColor: (totals[s.id]?.overdue ?? 0) > 0 ? AppColors.danger : null,
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => _SupplierScreen(supplier: s, totals: totals[s.id] ?? _Totals()),
                          ),
                        );
                        _reload();
                      },
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SupplierScreen extends StatefulWidget {
  const _SupplierScreen({required this.supplier, required this.totals});

  final Supplier supplier;
  final _Totals totals;

  @override
  State<_SupplierScreen> createState() => _SupplierScreenState();
}

class _SupplierScreenState extends State<_SupplierScreen> {
  late Supplier _supplier = widget.supplier;

  @override
  Widget build(BuildContext context) {
    final t = widget.totals;
    final invoices = [...t.invoices]..sort((a, b) => (b.issuedOn ?? '').compareTo(a.issuedOn ?? ''));
    return Scaffold(
      appBar: AppBar(
        title: Text(_supplier.name),
        actions: [
          IconButton(
            tooltip: tr('Modifier'),
            icon: const Icon(Symbols.edit_rounded),
            onPressed: () async {
              final changed = await showSupplierForm(context, _supplier);
              if (!changed || !context.mounted) return;
              final all = (await SessionScope.api(context).get('/api/suppliers') as List).cast<Json>().map(Supplier.fromJson);
              setState(() => _supplier = all.firstWhere((s) => s.id == _supplier.id, orElse: () => _supplier));
            },
          ),
        ],
      ),
      body: ScreenList(
        children: [
          if (_supplier.taxId != null)
            RowsCard(
              children: [InfoRow(label: tr('Matricule fiscal'), value: _supplier.taxId)],
            ),
          Row(
            children: [
              Expanded(
                child: StatCard(compact: true, label: tr('Total acheté'), value: dt(t.bought), note: tr('{0} facture(s)', [invoices.length])),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatCard(
                  compact: true,
                  label: tr('Reste à payer'),
                  value: dt(t.due),
                  note: t.overdue > 0 ? tr('dont {0} en retard', [dt(t.overdue)]) : tr('rien en retard'),
                  noteColor: t.overdue > 0 ? AppColors.danger : AppColors.ok,
                ),
              ),
            ],
          ),
          SectionTitle(tr('Factures')),
          RowsCard(
            empty: tr('Aucune facture pour ce fournisseur.'),
            children: [
              for (final i in invoices)
                InfoRow(
                  label: i.number == null ? tr('Facture sans numéro') : tr('Facture {0}', [i.number]),
                  sub: [
                    if (i.issuedOn != null) date(i.issuedOn!),
                    if (!i.validated) tr('à vérifier') else if (i.paid) tr('payée') else if (i.dueDate != null) tr('échéance {0}', [date(i.dueDate!)]) else tr('à payer'),
                  ].join(' · '),
                  value: dt(i.totalInclTax),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => InvoiceScreen(invoiceId: i.id))),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Création ou correction d'un fournisseur (nom et matricule fiscal). Renvoie vrai si enregistré.
Future<bool> showSupplierForm(BuildContext context, Supplier? supplier) async {
  final name = TextEditingController(text: supplier?.name);
  final taxId = TextEditingController(text: supplier?.taxId);
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(supplier == null ? tr('Nouveau fournisseur') : tr('Modifier le fournisseur')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: tr('Nom')),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: taxId,
            decoration: InputDecoration(labelText: tr('Matricule fiscal (facultatif)')),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: () async {
            final body = {'name': name.text.trim(), 'taxId': taxId.text.trim().isEmpty ? null : taxId.text.trim()};
            try {
              final api = SessionScope.api(context);
              supplier == null ? await api.post('/api/suppliers', body) : await api.patch('/api/suppliers/${supplier.id}', body);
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
  return saved == true;
}
