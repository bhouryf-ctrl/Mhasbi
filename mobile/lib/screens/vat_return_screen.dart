import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Déclaration mensuelle de TVA préparée : collectée par taux, déductible, crédit reporté,
/// à payer ou à reporter, date limite, articles vendus à 0 %. À vérifier avec le comptable.
class VatReturnScreen extends StatefulWidget {
  const VatReturnScreen({super.key});

  @override
  State<VatReturnScreen> createState() => _VatReturnScreenState();
}

class _VatReturnScreenState extends State<VatReturnScreen> {
  // Par défaut le mois dernier : c'est lui que l'on déclare
  String _month = shiftMonth(currentMonth(), -1);
  int _version = 0;

  Future<void> _setRegime(String regime) async {
    try {
      await SessionScope.api(context).patch('/api/settings', {'taxRegime': regime});
      if (mounted) setState(() => _version++);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// « Mois déclaré » : les chiffres déposés sont gardés, le mois ne change plus
  Future<void> _declare() async {
    final ref = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Marquer le mois comme déclaré')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Les chiffres de ce mois seront gardés tels quels. Ses ventes, factures et charges ne pourront plus changer : une erreur se corrigera sur le mois en cours.')),
            const SizedBox(height: Space.s),
            TextField(
              controller: ref,
              decoration: InputDecoration(labelText: tr('Référence du dépôt (facultatif)')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Oui, mois déclaré'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await SessionScope.api(context).post('/api/reports/vat-return/declare', {'month': _month, 'reference': ref.text.trim()});
      if (mounted) setState(() => _version++);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _setRate(int rate) async {
    final all = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('TVA à {0} %', ['$rate'])),
        content: Text(tr('Donner aussi ce taux aux articles qui sont encore à 0 % ?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Seulement les nouveaux'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Oui, à tous'))),
        ],
      ),
    );
    if (all == null || !mounted) return;
    try {
      await SessionScope.api(context).patch('/api/settings', {'salesVatRate': rate, 'applyVatToZero': all});
      if (mounted) setState(() => _version++);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: PageBar(title: Text(tr('Déclaration de TVA'))),
      body: Loader<Json>(
        key: ValueKey('$_month-$_version'),
        load: () async => await api.get('/api/reports/vat-return', {'month': _month}) as Json,
        builder: (context, r, reload) => ListView(
          padding: const EdgeInsets.all(Space.m),
          children: [
            PeriodSwitcher(
              label: monthLabel(_month)[0].toUpperCase() + monthLabel(_month).substring(1),
              prevLabel: tr('Mois précédent'),
              nextLabel: tr('Mois suivant'),
              onPrev: () => setState(() => _month = shiftMonth(_month, -1)),
              onNext: _month == currentMonth() ? null : () => setState(() => _month = shiftMonth(_month, 1)),
              current: _month == currentMonth(),
              currentLabel: tr('Mois en cours'),
            ),
            _regime(r['regime'] as String, r['salesVatRate'] as int?),
            const SizedBox(height: Space.s),
            if (r['applicable'] != true)
              Notice(trServer(r['message'] as String), tone: Tone.info)
            else ...[
              for (final w in (r['warnings'] as List).cast<String>())
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Notice(trServer(w), tone: Tone.warn),
                ),
              CardBox(
                tone: BlockTone.sun,
                child: ResponsiveGrid(
                  phone: 2,
                  tablet: 4,
                  desktop: 4,
                  children: [
                    StatCard(label: tr('TVA collectée'), value: dt(r['collected'] as int), compact: true),
                    StatCard(label: tr('TVA déductible'), value: dt(r['deductible'] as int), compact: true),
                    StatCard(label: tr('Crédit du mois d\'avant'), value: dt(r['carriedCredit'] as int), compact: true),
                    (r['toPay'] as int) > 0
                        ? StatCard(label: tr('À payer'), value: dt(r['toPay'] as int), compact: true)
                        : StatCard(label: tr('Crédit à reporter'), value: dt(r['creditToCarry'] as int), compact: true),
                  ],
                ),
              ),
              const SizedBox(height: Space.m),
              SectionTitle(tr('Ventes par taux de TVA')),
              Surface(
                child: Column(
                  children: [
                    for (final l in (r['byRate'] as List).cast<Json>())
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 56,
                              child: Text(ltr('${l['rate']} %'), style: const TextStyle(fontWeight: FontWeight.w600)),
                            ),
                            Expanded(
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                spacing: Space.m,
                                children: [
                                  Text(tr('Base HT {0}', [dt(l['baseExclTax'] as int)])),
                                  Text(tr('TVA {0}', [dt(l['vat'] as int)])),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    if ((r['byRate'] as List).isEmpty) Text(tr('Aucune vente validée ce mois-ci.'), style: TypeScale.small),
                  ],
                ),
              ),
              const SizedBox(height: Space.m),
              SectionTitle(tr('TVA déductible')),
              Text(tr('Factures d\'achat : {0} · Charges : {1}', [dt((r['deductibleDetail'] as Json)['invoices'] as int), dt((r['deductibleDetail'] as Json)['expenses'] as int)])),
              if ((r['zeroRated'] as List).isNotEmpty) ...[
                const SizedBox(height: Space.m),
                SectionTitle(tr('Articles vendus à 0 %')),
                for (final z in (r['zeroRated'] as List).cast<Json>()) Text('• ${z['name']} : ${dt(z['amount'] as int)}'),
              ],
              const SizedBox(height: Space.m),
              Notice(
                tr('À déposer au plus tard le {0} (personne physique) ou le {1} (société).', [
                  date((r['deadline'] as Json)['individual'] as String),
                  date((r['deadline'] as Json)['company'] as String),
                ]),
                tone: Tone.info,
              ),
              const SizedBox(height: Space.s),
              Text(trServer(r['notice'] as String), style: TypeScale.small),
              const SizedBox(height: Space.m),
              if (r['declared'] != null)
                Notice(
                  tr('Mois déclaré le {0}{1} : ses chiffres ne changent plus.', [
                    date(((r['declared'] as Json)['declaredAt'] as String).substring(0, 10)),
                    (r['declared'] as Json)['reference'] == null ? '' : tr(' (référence {0})', [(r['declared'] as Json)['reference']]),
                  ]),
                  tone: Tone.ok,
                )
              else if ((SessionScope.of(context).me?.isOwner ?? false) && _month.compareTo(currentMonth()) < 0)
                FilledButton.icon(onPressed: _declare, icon: const Icon(Symbols.lock_rounded), label: Text(tr('Marquer le mois comme déclaré'))),
            ],
          ],
        ),
      ),
    );
  }

  Widget _regime(String current, int? rate) => Surface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Votre régime fiscal'), style: TypeScale.h2),
        const SizedBox(height: Space.xs),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'real', label: Text(tr('Réel'))),
            ButtonSegment(value: 'flat', label: Text(tr('Forfaitaire'))),
          ],
          selected: {if (current == 'real' || current == 'flat') current},
          emptySelectionAllowed: true,
          onSelectionChanged: (s) => s.isEmpty ? null : _setRegime(s.first),
        ),
        if (current == 'real') ...[
          const SizedBox(height: Space.m),
          Text(tr('Taux de TVA de vos ventes'), style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(tr('Donné à chaque nouvel article. À confirmer avec votre comptable.'), style: TypeScale.small),
          const SizedBox(height: Space.xs),
          SegmentedButton<int>(
            segments: [
              for (final t in const [7, 13, 19]) ButtonSegment(value: t, label: Text(ltr('$t %'))),
            ],
            selected: {?rate},
            emptySelectionAllowed: true,
            onSelectionChanged: (s) => s.isEmpty ? null : _setRate(s.first),
          ),
        ],
      ],
    ),
  );
}
