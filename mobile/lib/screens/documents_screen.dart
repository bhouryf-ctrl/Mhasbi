import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'closure_screen.dart';
import 'invoice_screen.dart';

export 'closure_screen.dart';
export 'invoice_screen.dart';

/// Factures et clôtures, les documents à vérifier en premier.
class DocumentsScreen extends StatelessWidget {
  const DocumentsScreen({super.key, this.onlyToVerify = false});

  final bool onlyToVerify;

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: Text(onlyToVerify ? 'À vérifier' : 'Documents'),
            bottom: const TabBar(tabs: [Tab(text: 'Factures'), Tab(text: 'Clôtures')]),
          ),
          body: TabBarView(children: [
            _InvoiceList(onlyToVerify: onlyToVerify),
            _ClosureList(onlyToVerify: onlyToVerify),
          ]),
        ),
      );
}

Widget statusBadge(String status) => switch (status) {
      'reading' => const Badge2('Lecture…'),
      'to_verify' => const Badge2('À vérifier', tone: Tone.warn),
      _ => const Badge2('Validé', tone: Tone.ok),
    };

class _InvoiceList extends StatelessWidget {
  const _InvoiceList({required this.onlyToVerify});

  final bool onlyToVerify;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<List<Invoice>>(
      load: () async => ((await api.get('/api/invoices', onlyToVerify ? {'status': 'to_verify'} : null)) as List)
          .cast<Json>()
          .map(Invoice.fromJson)
          .toList(),
      builder: (context, invoices, reload) {
        invoices.sort((a, b) => _rank(a.status) != _rank(b.status) ? _rank(a.status).compareTo(_rank(b.status)) : (b.issuedOn ?? '').compareTo(a.issuedOn ?? ''));
        Future<void> open(Invoice i) async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => InvoiceScreen(invoiceId: i.id)));
          reload();
        }

        if (isWide(context)) {
          return ScreenList(children: [
            SortableTable<Invoice>(
              rows: invoices,
              empty: onlyToVerify ? 'Aucune facture à vérifier.' : 'Aucune facture. Ajoutez votre première facture fournisseur.',
              onTap: open,
              columns: [
                TableCol('État', cell: (i) => statusBadge(i.status), sortKey: (i) => _rank(i.status)),
                TableCol('Date', cell: (i) => Text(date(i.issuedOn)), sortKey: (i) => i.issuedOn ?? ''),
                TableCol('Fournisseur', cell: (i) => Text(i.supplierName), sortKey: (i) => i.supplierName.toLowerCase()),
                TableCol('Numéro', cell: (i) => Text(i.number ?? '—'), sortKey: (i) => i.number ?? ''),
                TableCol('Montant TTC', numeric: true, cell: (i) => Text(dt(i.totalInclTax)), sortKey: (i) => i.totalInclTax ?? 0),
                TableCol('Paiement',
                    cell: (i) => Text(!i.validated ? '—' : (i.paid ? 'Payée' : (i.dueDate == null ? 'À payer' : 'Échéance ${date(i.dueDate)}'))),
                    sortKey: (i) => !i.validated ? 2 : (i.paid ? 1 : 0)),
              ],
            ),
          ]);
        }
        return ScreenList(children: [
          RowsCard(empty: onlyToVerify ? 'Aucune facture à vérifier.' : 'Aucune facture. Scannez votre première facture fournisseur.', children: [
            for (final i in invoices)
              InfoRow(
                label: i.supplierName,
                sub: [if (i.number != null) 'n° ${i.number}', date(i.issuedOn), if (i.kind == 'overhead') 'frais généraux'].join(' · '),
                value: dt(i.totalInclTax),
                leading: statusBadge(i.status),
                valueSub: i.validated ? (i.paid ? 'Payée' : (i.dueDate == null ? 'À payer' : 'Échéance ${date(i.dueDate)}')) : null,
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => InvoiceScreen(invoiceId: i.id)));
                  reload();
                },
              ),
          ]),
        ]);
      },
    );
  }
}

class _ClosureList extends StatelessWidget {
  const _ClosureList({required this.onlyToVerify});

  final bool onlyToVerify;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<List<Closure>>(
      load: () async => ((await api.get('/api/closures', onlyToVerify ? {'status': 'to_verify'} : null)) as List)
          .cast<Json>()
          .map(Closure.fromJson)
          .toList(),
      builder: (context, closures, reload) {
        closures.sort((a, b) => _rank(a.status) != _rank(b.status) ? _rank(a.status).compareTo(_rank(b.status)) : (b.businessDate ?? '').compareTo(a.businessDate ?? ''));
        Future<void> open(Closure c) async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => ClosureScreen(closureId: c.id)));
          reload();
        }

        if (isWide(context)) {
          return ScreenList(children: [
            SortableTable<Closure>(
              rows: closures,
              empty: onlyToVerify ? 'Aucune clôture à vérifier.' : 'Aucune clôture. Ajoutez le ticket Z de ce soir.',
              onTap: open,
              columns: [
                TableCol('État', cell: (c) => statusBadge(c.status), sortKey: (c) => _rank(c.status)),
                TableCol('Journée', cell: (c) => Text(date(c.businessDate, weekday: true)), sortKey: (c) => c.businessDate ?? ''),
                TableCol('Caisse', cell: (c) => Text(c.register), sortKey: (c) => c.register),
                TableCol('Encaissé', numeric: true, cell: (c) => Text(dt(c.totalCollected)), sortKey: (c) => c.totalCollected ?? 0),
                TableCol('Écart de caisse', numeric: true,
                    cell: (c) => Text(c.cashGap == null ? '—' : dt(c.cashGap, sign: true), style: TextStyle(color: (c.cashGap ?? 0) < 0 ? AppColors.danger : null)),
                    sortKey: (c) => c.cashGap ?? 0),
              ],
            ),
          ]);
        }
        return ScreenList(children: [
          RowsCard(empty: onlyToVerify ? 'Aucune clôture à vérifier.' : 'Aucune clôture. Scannez le ticket Z de ce soir.', children: [
            for (final c in closures)
              InfoRow(
                label: date(c.businessDate, weekday: true),
                sub: 'Caisse ${c.register}',
                value: dt(c.totalCollected),
                valueSub: c.cashGap != null && c.cashGap != 0 ? 'Écart ${dt(c.cashGap, sign: true)}' : null,
                leading: statusBadge(c.status),
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => ClosureScreen(closureId: c.id)));
                  reload();
                },
              ),
          ]),
        ]);
      },
    );
  }
}

int _rank(String status) => switch (status) { 'to_verify' => 0, 'reading' => 1, _ => 2 };
