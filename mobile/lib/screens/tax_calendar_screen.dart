import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'hr_screen.dart' show openHtmlDocument;

/// Impôts et échéances : calendrier des déclarations, retenues à la source du mois (loyer, honoraires,
/// grosses factures), TCL et acomptes provisionnels. Dates et taux habituels, à vérifier avec le comptable.
class TaxCalendarScreen extends StatefulWidget {
  const TaxCalendarScreen({super.key});

  @override
  State<TaxCalendarScreen> createState() => _TaxCalendarScreenState();
}

class _TaxCalendarScreenState extends State<TaxCalendarScreen> {
  String _month = shiftMonth(currentMonth(), -1);
  int _version = 0;

  Future<void> _patch(Json body) async {
    try {
      await SessionScope.api(context).patch('/api/settings', body);
      if (mounted) setState(() => _version++);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _lastYearTax(int? current) async {
    final c = TextEditingController(text: current == null ? '' : (current / 1000).toStringAsFixed(3));
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Impôt de l\'an passé')),
        content: TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: tr('Montant en DT (donné par votre comptable)')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('Enregistrer'))),
        ],
      ),
    );
    if (v == null) return;
    final n = double.tryParse(v.replaceAll(',', '.').replaceAll(' ', ''));
    await _patch({'lastYearTax': n == null || n <= 0 ? null : (n * 1000).round()});
  }

  Future<void> _categoryRate(Json c) async {
    final rate = await showDialog<double>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(tr('Retenue sur « {0} »', [trServer(c['name'] as String?)])),
        children: [
          for (final r in const [0.0, 1.0, 3.0, 10.0, 15.0])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, r),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(r == 0 ? tr('Aucune') : '${r.toStringAsFixed(0)} %')),
            ),
        ],
      ),
    );
    if (rate == null || !mounted) return;
    try {
      await SessionScope.api(context).patch('/api/expense-categories/${c['id']}', {'withholdingRate': rate == 0 ? null : rate});
      if (mounted) setState(() => _version++);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _certificate(int id) async {
    try {
      final bytes = await SessionScope.api(context).bytes('/api/expenses/$id/withholding-certificate');
      await openHtmlDocument(bytes, 'certificat-retenue-$id.html');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  String _deadline(Json d) => d['date'] != null ? date(d['date'] as String) : tr('{0} (personne physique) ou {1} (société)', [date(d['individual'] as String), date(d['company'] as String)]);

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: PageBar(title: Text(tr('Impôts et échéances'))),
      body: Loader<List<Json>>(
        key: ValueKey('$_month-$_version'),
        load: () async => [
          await api.get('/api/reports/tax-calendar') as Json,
          await api.get('/api/reports/withholding', {'month': _month}) as Json,
          {'list': await api.get('/api/expense-categories')},
        ],
        builder: (context, data, reload) {
          final cal = data[0];
          final w = data[1];
          final tcl = w['tcl'] as Json;
          final advances = cal['advances'] as Json;
          final categories = ((data[2]['list'] as List?) ?? const []).cast<Json>();
          return ListView(
            padding: const EdgeInsets.all(Space.m),
            children: [
              Notice(trServer(cal['notice'] as String), tone: Tone.info),
              const SizedBox(height: Space.s),
              for (final m in (cal['warnings'] as List).cast<String>())
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Notice(trServer(m), tone: Tone.warn),
                ),
              Text(tr('Vous êtes'), style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'individual', label: Text(tr('Personne physique'))),
                  ButtonSegment(value: 'company', label: Text(tr('Société'))),
                ],
                selected: {if (cal['legalForm'] != null) cal['legalForm'] as String},
                emptySelectionAllowed: true,
                onSelectionChanged: (s) => s.isEmpty ? null : _patch({'legalForm': s.first}),
              ),
              const SizedBox(height: Space.m),
              SectionTitle(tr('Acomptes provisionnels {0}', [advances['year']])),
              RowsCard(
                children: [
                  InfoRow(
                    label: tr('Impôt de l\'an passé'),
                    value: cal['lastYearTax'] == null ? tr('à indiquer') : dt(cal['lastYearTax'] as int),
                    sub: advances['each'] == null ? null : tr('3 acomptes de {0} (30 %)', [dt(advances['each'] as int)]),
                    onTap: () => _lastYearTax(cal['lastYearTax'] as int?),
                  ),
                ],
              ),
              const SizedBox(height: Space.m),
              SectionTitle(tr('Prochaines échéances')),
              RowsCard(
                children: [
                  for (final e in (cal['events'] as List).cast<Json>().take(14))
                    InfoRow(
                      leading: Icon(switch (e['kind']) {
                        'cnss' => Symbols.groups_rounded,
                        'advance_tax' => Symbols.account_balance_rounded,
                        'annual' => Symbols.event_note_rounded,
                        _ => Symbols.receipt_long_rounded,
                      }),
                      label: trServer(e['label'] as String),
                      value: date(e['date'] as String),
                      valueSub: e['amount'] == null ? null : dt(e['amount'] as int),
                    ),
                ],
              ),
              const SizedBox(height: Space.m),
              SectionTitle(
                tr('Retenues à la source de {0}', [monthLabel(_month)]),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(tooltip: tr('Mois précédent'), onPressed: () => setState(() => _month = shiftMonth(_month, -1)), icon: const Icon(Symbols.chevron_left_rounded)),
                    IconButton(
                      tooltip: tr('Mois suivant'),
                      onPressed: _month == currentMonth() ? null : () => setState(() => _month = shiftMonth(_month, 1)),
                      icon: const Icon(Symbols.chevron_right_rounded),
                    ),
                  ],
                ),
              ),
              Text(tr('À déclarer et verser avant le {0}.', [_deadline(w['deadline'] as Json)]), style: TypeScale.small),
              const SizedBox(height: Space.s),
              if ((w['items'] as List).isEmpty) Text(tr('Aucune retenue gardée sur les paiements de ce mois.'), style: TypeScale.small),
              if ((w['items'] as List).isNotEmpty)
                RowsCard(
                  children: [
                    for (final i in (w['items'] as List).cast<Json>())
                      InfoRow(
                        label: trServer(i['label'] as String),
                        sub: tr('{0} · payé {1} sur {2}', [trServer(i['category'] as String?), dt(i['net'] as int), dt(i['gross'] as int)]),
                        value: dt(i['withholding'] as int),
                        valueSub: tr('{0} % · certificat', [i['rate']]),
                        onTap: () => _certificate(i['expenseId'] as int),
                      ),
                    if ((w['items'] as List).isNotEmpty) InfoRow(label: tr('Total retenu'), value: dt(w['total'] as int), bold: true),
                  ],
                ),
              if ((w['bigInvoices'] as List).isNotEmpty) ...[
                const SizedBox(height: Space.s),
                Notice(
                  tr('{0} facture(s) d\'au moins 1 000 DT TTC : retenez 1 % ({1}) en payant le fournisseur, et remettez-lui un certificat.', [
                    (w['bigInvoices'] as List).length,
                    dt(w['bigInvoicesTotal'] as int),
                  ]),
                  tone: Tone.warn,
                ),
                RowsCard(
                  children: [
                    for (final i in (w['bigInvoices'] as List).cast<Json>())
                      InfoRow(label: '${i['supplier'] ?? ''} · ${i['number'] ?? ''}', sub: date(i['issuedOn'] as String?), value: dt(i['withholding'] as int), valueSub: dt(i['gross'] as int)),
                  ],
                ),
              ],
              const SizedBox(height: Space.m),
              SectionTitle(tr('Retenue gardée sur chaque paiement')),
              Text(tr('Au régime réel, ce pourcentage est retenu sur chaque paiement de la catégorie et reversé à l\'État. Touchez pour changer.'), style: TypeScale.small),
              RowsCard(
                children: [
                  for (final c in categories.where((c) => c['withholdingRate'] != null || RegExp('loyer|honoraire|comptable|avocat', caseSensitive: false).hasMatch(c['name'] as String? ?? '')))
                    InfoRow(label: trServer(c['name'] as String), value: c['withholdingRate'] == null ? tr('aucune') : '${c['withholdingRate']} %', onTap: () => _categoryRate(c)),
                ],
              ),
              const SizedBox(height: Space.m),
              SectionTitle(tr('TCL de {0}', [monthLabel(_month)])),
              if (tcl['applies'] == true)
                RowsCard(
                  children: [
                    InfoRow(label: tr('0,2 % des ventes TTC ({0})', [dt(tcl['sales'] as int)]), value: dt(tcl['amount'] as int), bold: true),
                  ],
                )
              else
                Text(tr('Au régime forfaitaire, la TCL est comprise dans l\'impôt forfaitaire (à vérifier avec votre comptable).'), style: TypeScale.small),
              const SizedBox(height: Space.s),
              Text(trServer(w['notice'] as String), style: TypeScale.small),
            ],
          );
        },
      ),
    );
  }
}
