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
  const _Totals() : invoices = 0, bought = 0, due = 0, overdue = 0, nextDue = null, last = null;

  _Totals.fromJson(Json j)
    : invoices = j['invoices'] as int,
      bought = j['bought'] as int,
      due = j['due'] as int,
      overdue = j['overdue'] as int,
      nextDue = j['nextDue'] as String?,
      last = j['last'] as String?;

  /// Factures validées
  final int invoices;
  final int bought;
  final int due;
  final int overdue;

  /// Échéance la plus ancienne parmi les factures à payer
  final String? nextDue;
  final String? last;
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  var _loader = GlobalKey<LoaderState<(List<Supplier>, Map<int, _Totals>)>>();

  void _reload() => setState(() => _loader = GlobalKey());

  Future<void> _edit(Supplier? supplier) async {
    final changed = await showSupplierForm(context, supplier);
    if (changed) _reload();
  }

  String _query = '';
  String _filter = 'all';
  String _sort = 'bought';

  Future<void> _open(Supplier s, _Totals t) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _SupplierScreen(supplier: s, totals: t),
      ),
    );
    _reload();
  }

  Widget _status(_Totals t) {
    if (t.overdue > 0) return StatusPill(tr('En retard'), tone: PillTone.danger, dense: true);
    if (t.due > 0) return StatusPill(tr('{0} à payer', [dt(t.due)]), tone: PillTone.warning, dense: true);
    return StatusPill(tr('À jour'), tone: PillTone.success, dense: true);
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: backBar(context),
      body: Loader<(List<Supplier>, Map<int, _Totals>)>(
        key: _loader,
        load: () async {
          final r = await Future.wait([api.get('/api/suppliers'), api.get('/api/suppliers/balances')]);
          return ((r[0] as List).cast<Json>().map(Supplier.fromJson).toList(), {for (final b in (r[1] as List).cast<Json>()) b['supplierId'] as int: _Totals.fromJson(b)});
        },
        builder: (context, data, reload) {
          final (suppliers, totals) = data;
          _Totals of(Supplier s) => totals[s.id] ?? const _Totals();
          final due = totals.values.fold(0, (sum, t) => sum + t.due);
          final overdue = totals.values.fold(0, (sum, t) => sum + t.overdue);
          final bought = totals.values.fold(0, (sum, t) => sum + t.bought);
          final q = _query.toLowerCase();
          final shown = suppliers.where((s) {
            if (q.isNotEmpty && !s.name.toLowerCase().contains(q)) return false;
            return switch (_filter) {
              'due' => of(s).due > 0,
              'late' => of(s).overdue > 0,
              _ => true,
            };
          }).toList();
          shown.sort(
            (a, b) => switch (_sort) {
              'name' => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              'due' => of(b).due.compareTo(of(a).due),
              _ => of(b).bought.compareTo(of(a).bought),
            },
          );
          final toPay = suppliers.where((s) => of(s).due > 0).toList()..sort((a, b) => (of(a).nextDue ?? '9999').compareTo(of(b).nextDue ?? '9999'));

          Widget row(Supplier s) {
            final t = of(s);
            return InkWell(
              borderRadius: BorderRadius.circular(Radii.field),
              onTap: () => _open(s, t),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.s),
                child: Row(
                  children: [
                    if (!TypeScale.phone) ...[InitialsAvatar(s.name, size: 40), const SizedBox(width: Space.s)],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.name,
                            style: TypeScale.plex(15, weight: FontWeight.w600),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            [
                              tr('{0} facture(s)', [t.invoices]),
                              if (t.last != null) tr('dernière le {0}', [date(t.last!)]),
                            ].join(' · '),
                            style: TypeScale.small,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: Space.s),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Amount(t.bought, size: 15), const SizedBox(height: 2), _status(t)]),
                    const SizedBox(width: Space.xxs),
                    Icon(Symbols.chevron_right_rounded, size: 20, color: Palette.current.inkMuted),
                  ],
                ),
              ),
            );
          }

          return PageBody(
            children: [
              PageHeader(
                title: tr('Fournisseurs'),
                subtitle: tr('Achats, factures et reste à payer de chacun'),
                actions: [
                  GuideTarget(
                    'suppliers.new',
                    child: FilledButton.icon(onPressed: () => _edit(null), icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Nouveau fournisseur'))),
                  ),
                ],
              ),
              KpiStrip(
                items: [
                  Kpi(
                    label: tr('Reste à payer'),
                    money: due,
                    icon: Symbols.schedule_rounded,
                    big: true,
                    tone: due > 0 ? PillTone.warning : PillTone.success,
                    note: tr('{0} fournisseur(s) concerné(s)', [toPay.length]),
                    selected: _filter == 'due',
                    onTap: () => setState(() => _filter = _filter == 'due' ? 'all' : 'due'),
                  ),
                  Kpi(
                    label: tr('En retard'),
                    money: overdue,
                    icon: Symbols.warning_amber_rounded,
                    tone: overdue > 0 ? PillTone.danger : PillTone.success,
                    note: overdue > 0 ? tr('échéance dépassée') : tr('rien en retard'),
                    selected: _filter == 'late',
                    onTap: () => setState(() => _filter = _filter == 'late' ? 'all' : 'late'),
                  ),
                  Kpi(label: tr('Acheté au total'), money: bought, icon: Symbols.local_shipping_rounded, note: tr('factures validées')),
                  Kpi(
                    label: tr('Fournisseurs'),
                    value: ltr('${suppliers.length}'),
                    icon: Symbols.storefront_rounded,
                    note: tr('{0} facture(s)', [totals.values.fold<int>(0, (sum, t) => sum + t.invoices)]),
                  ),
                ],
              ),
              TwoPane(
                main: [
                  Text(tr('Vos fournisseurs'), style: TypeScale.h2),
                  const SizedBox(height: Space.s),
                  ListToolbar(
                    hint: tr('Rechercher un fournisseur'),
                    onSearch: (v) => setState(() => _query = v.trim()),
                    filters: [
                      FilterPill(label: tr('Tous'), count: suppliers.length, selected: _filter == 'all', onTap: () => setState(() => _filter = 'all')),
                      FilterPill(
                        label: tr('À payer'),
                        icon: Symbols.schedule_rounded,
                        count: toPay.length,
                        selected: _filter == 'due',
                        onTap: () => setState(() => _filter = 'due'),
                      ),
                      FilterPill(
                        label: tr('En retard'),
                        icon: Symbols.warning_amber_rounded,
                        count: suppliers.where((s) => of(s).overdue > 0).length,
                        selected: _filter == 'late',
                        onTap: () => setState(() => _filter = 'late'),
                      ),
                    ],
                    sorts: [('bought', tr('Montant acheté')), ('due', tr('Reste à payer')), ('name', tr('Nom'))],
                    sort: _sort,
                    onSort: (v) => setState(() => _sort = v),
                  ),
                  if (shown.isEmpty)
                    EmptyState(
                      title: suppliers.isEmpty ? tr('Aucun fournisseur') : tr('Aucun fournisseur ne correspond.'),
                      message: suppliers.isEmpty ? tr('Ils se créent aussi en vérifiant une facture.') : null,
                      art: EmptyArt.notebook,
                      compact: true,
                    )
                  else
                    Surface(
                      padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xxs),
                      child: Column(
                        children: [
                          for (var i = 0; i < shown.length; i++) ...[if (i > 0) const Divider(height: 1), row(shown[i])],
                        ],
                      ),
                    ),
                ],
                side: [
                  SideCard(
                    title: tr('À payer en premier'),
                    icon: Symbols.schedule_rounded,
                    tone: toPay.isEmpty ? PillTone.success : PillTone.warning,
                    children: [
                      if (toPay.isEmpty) Text(tr('Tout est réglé.'), style: TypeScale.small),
                      for (final s in toPay.take(5))
                        InkWell(
                          onTap: () => _open(s, of(s)),
                          borderRadius: BorderRadius.circular(Radii.field),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: Space.xs),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s.name,
                                    style: TypeScale.plex(14, weight: FontWeight.w600),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Amount(of(s).due, size: 14, color: of(s).overdue > 0 ? Palette.current.dangerInk : null),
                              ],
                            ),
                          ),
                        ),
                    ],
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
  late final Future<List<Invoice>> _invoices = _load();

  /// Toutes les factures du fournisseur, à vérifier comprises
  Future<List<Invoice>> _load() async =>
      (await SessionScope.api(context).get('/api/invoices', {'supplier': '${widget.supplier.id}'}) as List).cast<Json>().map(Invoice.fromJson).toList();

  @override
  Widget build(BuildContext context) {
    final t = widget.totals;
    return Scaffold(
      appBar: PageBar(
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
                child: StatCard(compact: true, label: tr('Total acheté'), value: dt(t.bought), note: tr('{0} facture(s)', [t.invoices])),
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
          FutureBuilder<List<Invoice>>(
            future: _invoices,
            builder: (context, snapshot) => snapshot.hasError
                ? Notice('${snapshot.error}', tone: Tone.danger)
                : !snapshot.hasData
                ? const Center(child: CircularProgressIndicator())
                : RowsCard(
                    empty: tr('Aucune facture pour ce fournisseur.'),
                    children: [
                      for (final i in snapshot.data!)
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
