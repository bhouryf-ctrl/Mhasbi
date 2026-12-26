import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/widgets.dart';
import 'closure_screen.dart';
import 'invoice_screen.dart';
import 'scan_screen.dart';
import 'shelf_parts.dart';

export 'closure_screen.dart';
export 'invoice_screen.dart';

/// Factures et clôtures, les documents à vérifier en premier.
class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key, this.onlyToVerify = false});

  final bool onlyToVerify;

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

StatusPill _statusPill(String status) => switch (status) {
  'reading' => StatusPill(tr('Lecture…'), dense: true),
  'to_verify' => StatusPill(tr('À vérifier'), tone: PillTone.warning, dense: true),
  _ => StatusPill(tr('Validée'), tone: PillTone.success, dense: true),
};

class _DocumentsScreenState extends State<DocumentsScreen> {
  bool _closures = false;
  late String _filter = widget.onlyToVerify ? 'to_verify' : 'all';
  String _sort = 'date';
  String _query = '';
  int _invoicePages = 1;
  int _closurePages = 1;
  bool _moreInvoices = false;
  bool _moreClosures = false;

  /// Totaux du serveur, sur tous les documents et pas seulement ceux déjà affichés
  Json _totals = const {};
  int _sum(String key) => _totals[key] as int? ?? 0;

  void _show({required bool closures, required String filter}) => setState(() {
    _closures = closures;
    _filter = filter;
  });

  String get _title => widget.onlyToVerify ? tr('À vérifier') : tr('Factures et documents');

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final status = widget.onlyToVerify ? {'status': 'to_verify'} : null;
    return BandLoader<(List<Invoice>, List<Closure>)>(
      key: ValueKey('$_invoicePages-$_closurePages'),
      title: _title,
      load: () async {
        final (invoices, moreInvoices) = await fetchPages(api, '/api/invoices', status, _invoicePages);
        final (closures, moreClosures) = await fetchPages(api, '/api/closures', status, _closurePages);
        _totals = await api.get('/api/documents/totals') as Json;
        _moreInvoices = moreInvoices;
        _moreClosures = moreClosures;
        return (invoices.map(Invoice.fromJson).toList(), closures.map(Closure.fromJson).toList());
      },
      builder: (context, data, reload) => _build(context, data.$1, data.$2, reload),
    );
  }

  Widget _build(BuildContext context, List<Invoice> invoices, List<Closure> closures, Future<void> Function() reload) {
    final p = Palette.current;
    final narrow = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    final toVerifyInvoices = invoices.where((i) => i.toVerify).toList();
    final toVerifyClosures = closures.where((c) => c.status == 'to_verify').toList();
    final unpaid = invoices.where((i) => i.validated && !i.paid).toList();
    final overdue = invoices.where((i) => i.overdue).toList();
    final withGap = closures.where((c) => (c.cashGap ?? 0) != 0).toList();
    // Ce qui manque et ce qui est en trop restent séparés : l'un n'efface pas l'autre
    final (missing, surplus) = (_sum('cashMissing'), _sum('cashSurplus'));
    final waiting = _sum('invoicesToVerify') + _sum('closuresToVerify');
    final q = _query.trim().toLowerCase();

    Future<void> openInvoice(Invoice i) async {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => InvoiceScreen(invoiceId: i.id)));
      reload();
    }

    Future<void> openClosure(Closure c) async {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ClosureScreen(closureId: c.id)));
      reload();
    }

    Future<void> scan(DocKind kind) async {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ScanScreen(initialKind: kind)));
      reload();
    }

    // Factures filtrées, cherchées et triées
    final shownInvoices = invoices.where((i) {
      final keep = switch (_filter) {
        'to_verify' => i.toVerify,
        'unpaid' => i.validated && !i.paid,
        'overdue' => i.overdue,
        'paid' => i.paid,
        _ => true,
      };
      return keep && (q.isEmpty || i.supplierName.toLowerCase().contains(q) || (i.number ?? '').toLowerCase().contains(q));
    }).toList();
    shownInvoices.sort(
      (a, b) => switch (_sort) {
        'amount' => (b.totalInclTax ?? 0).compareTo(a.totalInclTax ?? 0),
        'supplier' => a.supplierName.toLowerCase().compareTo(b.supplierName.toLowerCase()),
        _ => _rank(a.status) != _rank(b.status) ? _rank(a.status).compareTo(_rank(b.status)) : (b.issuedOn ?? '').compareTo(a.issuedOn ?? ''),
      },
    );
    final shownClosures = closures.where((c) {
      final keep = switch (_filter) {
        'to_verify' => c.status == 'to_verify',
        'gap' => (c.cashGap ?? 0) != 0,
        _ => true,
      };
      return keep && (q.isEmpty || c.register.toLowerCase().contains(q) || date(c.businessDate, weekday: true).toLowerCase().contains(q));
    }).toList();
    shownClosures.sort(
      (a, b) => switch (_sort) {
        'amount' => (b.totalCollected ?? 0).compareTo(a.totalCollected ?? 0),
        _ => _rank(a.status) != _rank(b.status) ? _rank(a.status).compareTo(_rank(b.status)) : (b.businessDate ?? '').compareTo(a.businessDate ?? ''),
      },
    );

    Widget iconBox(IconData icon, PillTone tone) {
      final (bg, fg) = switch (tone) {
        PillTone.warning => (p.warningSoft, p.warningInk),
        PillTone.danger => (p.dangerSoft, p.dangerInk),
        _ => (p.primarySoft, p.primary),
      };
      return Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.field)),
        child: Icon(icon, size: 20, color: fg),
      );
    }

    String payment(Invoice i) => !i.validated ? '' : (i.paid ? tr('Payée') : (i.dueOn == null ? tr('À payer') : tr('Échéance {0}', [date(i.dueOn)])));

    Widget row({required Widget leading, required String title, required String sub, required List<Widget> pills, required Widget amount, required VoidCallback onTap}) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.field),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.s),
        child: Row(
          children: [
            leading,
            const SizedBox(width: Space.s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TypeScale.plex(15, weight: FontWeight.w600),
                    maxLines: narrow ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(sub, style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (narrow && pills.isNotEmpty) ...[const SizedBox(height: Space.xxs), Wrap(spacing: Space.xs, runSpacing: Space.xxs, children: pills)],
                ],
              ),
            ),
            if (!narrow)
              for (final pill in pills) ...[const SizedBox(width: Space.xs), pill],
            const SizedBox(width: Space.s),
            SizedBox(
              width: narrow ? 96 : 120,
              child: Align(alignment: AlignmentDirectional.centerEnd, child: amount),
            ),
            if (!narrow) ...[const SizedBox(width: Space.xs), Icon(Symbols.chevron_right_rounded, size: 20, color: p.inkMuted)],
          ],
        ),
      ),
    );

    Widget invoiceRow(Invoice i) {
      final late = i.overdue;
      return row(
        leading: iconBox(i.kind == 'overhead' ? Symbols.payments_rounded : Symbols.receipt_long_rounded, i.toVerify ? PillTone.warning : (late ? PillTone.danger : PillTone.primary)),
        title: i.supplierName,
        sub: [if (i.number != null) 'n° ${i.number}', date(i.issuedOn), if (i.kind == 'overhead') tr('frais généraux')].join(' · '),
        pills: [
          // Sur téléphone : une seule étiquette (le paiement une fois validée)
          if (!narrow || !i.validated) _statusPill(i.status),
          if (i.validated) StatusPill(late ? tr('En retard') : payment(i), tone: late ? PillTone.danger : (i.paid ? PillTone.neutral : PillTone.accent), dense: true),
        ],
        // Payée en partie : le reste à payer
        amount: i.paidAmount > 0 && !i.paid
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Amount(i.remaining, size: 15),
                  Text(tr('sur {0}', [dt(i.totalInclTax)]), style: TypeScale.small),
                ],
              )
            : Amount(i.totalInclTax ?? 0, size: 15),
        onTap: () => openInvoice(i),
      );
    }

    Widget closureRow(Closure c) {
      final gap = c.cashGap ?? 0;
      return row(
        leading: iconBox(Symbols.point_of_sale_rounded, c.status == 'to_verify' ? PillTone.warning : (gap < 0 ? PillTone.danger : PillTone.primary)),
        title: date(c.businessDate, weekday: true),
        sub: tr('Caisse {0}', [c.register]),
        pills: [
          if (!narrow || c.status != 'validated' || c.cashGap == null) _statusPill(c.status),
          if (c.cashGap != null)
            StatusPill(gap == 0 ? tr('Caisse juste') : tr('Écart {0}', [dt(gap, sign: true)]), tone: gap == 0 ? PillTone.success : (gap < 0 ? PillTone.danger : PillTone.warning), dense: true),
        ],
        amount: Amount(c.totalCollected ?? 0, size: 15),
        onTap: () => openClosure(c),
      );
    }

    Widget list(List<Widget> rows) => Surface(
      padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xxs),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[if (i > 0) const Divider(height: 1), rows[i]],
        ],
      ),
    );

    final filters = _closures
        ? [('all', tr('Toutes'), closures.length), ('to_verify', tr('À vérifier'), toVerifyClosures.length), ('gap', tr('Avec écart'), withGap.length)]
        : [
            ('all', tr('Toutes'), invoices.length),
            ('to_verify', tr('À vérifier'), toVerifyInvoices.length),
            ('unpaid', tr('À payer'), unpaid.length),
            ('overdue', tr('En retard'), overdue.length),
            ('paid', tr('Payées'), invoices.where((i) => i.paid).length),
          ];

    final toCheck = [
      for (final i in toVerifyInvoices) (i.supplierName, date(i.issuedOn), Symbols.receipt_long_rounded, () => openInvoice(i)),
      for (final c in toVerifyClosures) (date(c.businessDate, weekday: true), tr('Caisse {0}', [c.register]), Symbols.point_of_sale_rounded, () => openClosure(c)),
    ];

    return BandPage(
      title: _title,
      onRefresh: reload,
      actions: [
        BandAction(icon: Symbols.add_a_photo_rounded, label: tr('Ajouter une facture'), primary: true, onTap: () => scan(DocKind.invoice)),
        BandAction(icon: Symbols.point_of_sale_rounded, label: tr('Ticket de caisse'), onTap: () => scan(DocKind.closure)),
      ],
      children: [
        KpiStrip(
          items: [
            Kpi(
              label: tr('À vérifier'),
              value: '$waiting',
              icon: Symbols.fact_check_rounded,
              tone: waiting == 0 ? PillTone.success : PillTone.warning,
              note: tr('Factures {0} · Clôtures {1}', [_sum('invoicesToVerify'), _sum('closuresToVerify')]),
              selected: _filter == 'to_verify',
              onTap: () => _show(closures: toVerifyInvoices.isEmpty && toVerifyClosures.isNotEmpty, filter: 'to_verify'),
            ),
            Kpi(
              label: tr('Factures à payer'),
              money: _sum('unpaid'),
              icon: Symbols.payments_rounded,
              note: tr('{0} factures', [_sum('unpaidCount')]),
              selected: !_closures && _filter == 'unpaid',
              onTap: () => _show(closures: false, filter: 'unpaid'),
            ),
            Kpi(
              label: tr('En retard'),
              value: '${_sum('overdueCount')}',
              icon: Symbols.schedule_rounded,
              tone: _sum('overdueCount') == 0 ? PillTone.neutral : PillTone.danger,
              note: _sum('overdueCount') == 0 ? tr('Aucun retard') : tr('factures à payer'),
              selected: !_closures && _filter == 'overdue',
              onTap: () => _show(closures: false, filter: 'overdue'),
            ),
            Kpi(
              label: tr('Écarts de caisse'),
              money: missing > 0 ? -missing : surplus,
              icon: Symbols.point_of_sale_rounded,
              tone: missing > 0 ? PillTone.danger : PillTone.neutral,
              note: missing > 0 && surplus > 0 ? tr('manque ; en trop ailleurs : {0}', [dt(surplus)]) : _sum('gapCount') == 1 ? tr('1 clôture') : tr('{0} clôtures', [_sum('gapCount')]),
              selected: _closures && _filter == 'gap',
              onTap: () => _show(closures: true, filter: 'gap'),
            ),
          ],
        ),
        TwoPane(
          main: [
            Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              children: [
                FilterPill(
                  label: tr('Factures'),
                  icon: Symbols.receipt_long_rounded,
                  count: invoices.length,
                  selected: !_closures,
                  onTap: () => _show(closures: false, filter: 'all'),
                ),
                FilterPill(
                  label: tr('Clôtures'),
                  icon: Symbols.point_of_sale_rounded,
                  count: closures.length,
                  selected: _closures,
                  onTap: () => _show(closures: true, filter: 'all'),
                ),
              ],
            ),
            const SizedBox(height: Space.s),
            ListToolbar(
              hint: _closures ? tr('Rechercher une caisse ou un jour') : tr('Rechercher un fournisseur ou un numéro'),
              onSearch: (v) => setState(() => _query = v),
              filters: [for (final (key, label, count) in filters) FilterPill(label: label, count: count, selected: _filter == key, onTap: () => setState(() => _filter = key))],
              sorts: [('date', tr('À vérifier, puis les plus récents')), ('amount', tr('Montant')), if (!_closures) ('supplier', tr('Fournisseur'))],
              sort: _sort,
              onSort: (v) => setState(() => _sort = v),
            ),
            const SizedBox(height: Space.s),
            if (_closures ? shownClosures.isEmpty : shownInvoices.isEmpty)
              EmptyState(
                title: _closures
                    ? (closures.isEmpty ? tr('Aucune clôture. Ajoutez le bordereau de clôture de ce soir.') : tr('Aucune clôture ici.'))
                    : (invoices.isEmpty ? tr('Aucune facture. Ajoutez votre première facture fournisseur.') : tr('Aucune facture ici.')),
                art: EmptyArt.notebook,
                compact: true,
              )
            else
              list(_closures ? [for (final c in shownClosures) closureRow(c)] : [for (final i in shownInvoices) invoiceRow(i)]),
            if (_closures ? _moreClosures : _moreInvoices) _MoreButton(onTap: () => setState(() => _closures ? _closurePages++ : _invoicePages++)),
          ],
          side: [
            SideCard(
              title: tr('À vérifier en premier'),
              icon: Symbols.fact_check_rounded,
              tone: toCheck.isEmpty ? PillTone.success : PillTone.warning,
              children: [
                if (toCheck.isEmpty)
                  Text(tr('Tout est vérifié.'), style: TypeScale.small)
                else
                  for (final (title, sub, icon, onTap) in toCheck.take(6))
                    InkWell(
                      onTap: onTap,
                      borderRadius: BorderRadius.circular(Radii.field),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Space.xs, horizontal: Space.xxs),
                        child: Row(
                          children: [
                            Icon(icon, size: 18, color: p.warningInk),
                            const SizedBox(width: Space.s),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    style: TypeScale.plex(14, weight: FontWeight.w500),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(sub, style: TypeScale.small),
                                ],
                              ),
                            ),
                            Icon(Symbols.chevron_right_rounded, size: 18, color: p.inkMuted),
                          ],
                        ),
                      ),
                    ),
                if (toCheck.length > 6) Text(tr('et {0} autres', [toCheck.length - 6]), style: TypeScale.small),
              ],
            ),
            InfoHint(tr('Une facture validée met le stock à jour et apparaît dans Banque et caisse. Une clôture validée compte les ventes du jour.'), icon: Symbols.lightbulb_rounded),
          ],
        ),
      ],
    );
  }
}

int _rank(String status) => switch (status) {
  'to_verify' => 0,
  'reading' => 1,
  _ => 2,
};

/// Les listes arrivent par pages de 50 (les plus récents d'abord) : charge les [pages] premières.
/// Renvoie aussi s'il en reste de plus anciens.
Future<(List<Json>, bool)> fetchPages(Api api, String path, Map<String, String>? query, int pages) async {
  final items = <Json>[];
  var last = 0;
  for (var page = 1; page <= pages; page++) {
    final batch = ((await api.get(path, {...?query, 'page': '$page'})) as List).cast<Json>();
    items.addAll(batch);
    last = batch.length;
    if (last < 50) break;
  }
  return (items, last == 50);
}

class _MoreButton extends StatelessWidget {
  const _MoreButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Center(
      child: OutlinedButton.icon(icon: const Icon(Symbols.history_rounded), label: Text(tr('Afficher les plus anciens')), onPressed: onTap),
    ),
  );
}
