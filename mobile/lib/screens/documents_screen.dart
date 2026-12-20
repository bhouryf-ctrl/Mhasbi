import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/i18n.dart';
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
        title: Text(onlyToVerify ? tr('À vérifier') : tr('Documents')),
        bottom: TabBar(
          tabs: [
            Tab(text: tr('Factures')),
            Tab(text: tr('Clôtures')),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          _InvoiceList(onlyToVerify: onlyToVerify),
          _ClosureList(onlyToVerify: onlyToVerify),
        ],
      ),
    ),
  );
}

Widget statusBadge(String status) => switch (status) {
  'reading' => Badge2(tr('Lecture…')),
  'to_verify' => Badge2(tr('À vérifier'), tone: Tone.warn),
  _ => Badge2(tr('Validée'), tone: Tone.ok),
};

class _InvoiceList extends StatefulWidget {
  const _InvoiceList({required this.onlyToVerify});

  final bool onlyToVerify;

  @override
  State<_InvoiceList> createState() => _InvoiceListState();
}

class _InvoiceListState extends State<_InvoiceList> {
  int _pages = 1;
  bool _hasMore = false;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final onlyToVerify = widget.onlyToVerify;
    return Loader<List<Invoice>>(
      key: ValueKey(_pages),
      load: () async {
        final (items, more) = await fetchPages(api, '/api/invoices', onlyToVerify ? {'status': 'to_verify'} : null, _pages);
        _hasMore = more;
        return items.map(Invoice.fromJson).toList();
      },
      builder: (context, invoices, reload) {
        invoices.sort((a, b) => _rank(a.status) != _rank(b.status) ? _rank(a.status).compareTo(_rank(b.status)) : (b.issuedOn ?? '').compareTo(a.issuedOn ?? ''));
        Future<void> open(Invoice i) async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => InvoiceScreen(invoiceId: i.id)));
          reload();
        }

        if (isWide(context)) {
          return ScreenList(
            children: [
              SortableTable<Invoice>(
                rows: invoices,
                empty: onlyToVerify ? tr('Aucune facture à vérifier.') : tr('Aucune facture. Ajoutez votre première facture fournisseur.'),
                onTap: open,
                columns: [
                  TableCol(tr('État'), cell: (i) => statusBadge(i.status), sortKey: (i) => _rank(i.status)),
                  TableCol(tr('Date'), cell: (i) => Text(date(i.issuedOn)), sortKey: (i) => i.issuedOn ?? ''),
                  TableCol(tr('Fournisseur'), cell: (i) => Text(i.supplierName), sortKey: (i) => i.supplierName.toLowerCase()),
                  TableCol(tr('Numéro'), cell: (i) => Text(i.number ?? '—'), sortKey: (i) => i.number ?? ''),
                  TableCol(tr('Montant TTC'), numeric: true, cell: (i) => Text(dt(i.totalInclTax)), sortKey: (i) => i.totalInclTax ?? 0),
                  TableCol(
                    tr('Paiement'),
                    cell: (i) => Text(!i.validated ? '—' : (i.paid ? tr('Payée') : (i.dueDate == null ? tr('À payer') : tr('Échéance {0}', [date(i.dueDate)])))),
                    sortKey: (i) => !i.validated ? 2 : (i.paid ? 1 : 0),
                  ),
                ],
              ),
              if (_hasMore) _MoreButton(onTap: () => setState(() => _pages++)),
            ],
          );
        }
        return ScreenList(
          children: [
            RowsCard(
              empty: onlyToVerify ? tr('Aucune facture à vérifier.') : tr('Aucune facture. Scannez votre première facture fournisseur.'),
              children: [
                for (final i in invoices)
                  InfoRow(
                    label: i.supplierName,
                    sub: [if (i.number != null) 'n° ${i.number}', date(i.issuedOn), if (i.kind == 'overhead') tr('frais généraux')].join(' · '),
                    value: dt(i.totalInclTax),
                    leading: statusBadge(i.status),
                    valueSub: i.validated ? (i.paid ? tr('Payée') : (i.dueDate == null ? tr('À payer') : tr('Échéance {0}', [date(i.dueDate)]))) : null,
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => InvoiceScreen(invoiceId: i.id)));
                      reload();
                    },
                  ),
              ],
            ),
            if (_hasMore) _MoreButton(onTap: () => setState(() => _pages++)),
          ],
        );
      },
    );
  }
}

class _ClosureList extends StatefulWidget {
  const _ClosureList({required this.onlyToVerify});

  final bool onlyToVerify;

  @override
  State<_ClosureList> createState() => _ClosureListState();
}

class _ClosureListState extends State<_ClosureList> {
  int _pages = 1;
  bool _hasMore = false;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final onlyToVerify = widget.onlyToVerify;
    return Loader<List<Closure>>(
      key: ValueKey(_pages),
      load: () async {
        final (items, more) = await fetchPages(api, '/api/closures', onlyToVerify ? {'status': 'to_verify'} : null, _pages);
        _hasMore = more;
        return items.map(Closure.fromJson).toList();
      },
      builder: (context, closures, reload) {
        closures.sort((a, b) => _rank(a.status) != _rank(b.status) ? _rank(a.status).compareTo(_rank(b.status)) : (b.businessDate ?? '').compareTo(a.businessDate ?? ''));
        Future<void> open(Closure c) async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => ClosureScreen(closureId: c.id)));
          reload();
        }

        if (isWide(context)) {
          return ScreenList(
            children: [
              SortableTable<Closure>(
                rows: closures,
                empty: onlyToVerify ? tr('Aucune clôture à vérifier.') : tr('Aucune clôture. Ajoutez le bordereau de clôture de ce soir.'),
                onTap: open,
                columns: [
                  TableCol(tr('État'), cell: (c) => statusBadge(c.status), sortKey: (c) => _rank(c.status)),
                  TableCol(tr('Journée'), cell: (c) => Text(date(c.businessDate, weekday: true)), sortKey: (c) => c.businessDate ?? ''),
                  TableCol(tr('Caisse'), cell: (c) => Text(c.register), sortKey: (c) => c.register),
                  TableCol(tr('Encaissé'), numeric: true, cell: (c) => Text(dt(c.totalCollected)), sortKey: (c) => c.totalCollected ?? 0),
                  TableCol(
                    tr('Écart de caisse'),
                    numeric: true,
                    cell: (c) => Text(c.cashGap == null ? '—' : dt(c.cashGap, sign: true), style: TextStyle(color: (c.cashGap ?? 0) < 0 ? AppColors.danger : null)),
                    sortKey: (c) => c.cashGap ?? 0,
                  ),
                ],
              ),
              if (_hasMore) _MoreButton(onTap: () => setState(() => _pages++)),
            ],
          );
        }
        return ScreenList(
          children: [
            RowsCard(
              empty: onlyToVerify ? tr('Aucune clôture à vérifier.') : tr('Aucune clôture. Scannez le bordereau de clôture de ce soir.'),
              children: [
                for (final c in closures)
                  InfoRow(
                    label: date(c.businessDate, weekday: true),
                    sub: tr('Caisse {0}', [c.register]),
                    value: dt(c.totalCollected),
                    valueSub: c.cashGap != null && c.cashGap != 0 ? tr('Écart {0}', [dt(c.cashGap, sign: true)]) : null,
                    leading: statusBadge(c.status),
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => ClosureScreen(closureId: c.id)));
                      reload();
                    },
                  ),
              ],
            ),
            if (_hasMore) _MoreButton(onTap: () => setState(() => _pages++)),
          ],
        );
      },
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
