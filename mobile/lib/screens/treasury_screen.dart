import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/document_widgets.dart';
import '../ui/widgets.dart';
import 'closure_screen.dart';

/// Trésorerie : soldes caisse et banque, échéancier, écarts de caisse, mouvements.
class TreasuryScreen extends StatelessWidget {
  const TreasuryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Trésorerie'))),
      body: Loader<Json>(
        load: () async => await api.get('/api/treasury') as Json,
        builder: (context, data, reload) {
          final balances = data['balances'] as Json;
          final opening = data['opening'] as Json;
          final schedule = (data['schedule'] as List).cast<Json>().map(Due.fromJson).toList();
          final gaps = (data['cashGaps'] as List).cast<Json>();
          final movements = (data['movements'] as List).cast<Json>();
          final overdue = data['overdue'] as int;
          final cash = balances['cash'] as int;
          final configured = (opening['cash'] as int) != 0 || (opening['bank'] as int) != 0;
          // Soldes de départ : réservés au propriétaire
          final owner = SessionScope.of(context).me?.isOwner ?? false;

          return ScreenList(
            children: [
              if (!configured && owner)
                Notice(
                  tr('Saisissez vos soldes de départ (caisse et banque) pour des soldes justes.'),
                  tone: Tone.info,
                  icon: Symbols.tune_rounded,
                  onTap: () async {
                    if (await _openingSheet(context, opening)) reload();
                  },
                ),
              StatCard(label: tr('Disponible'), value: dt(balances['total'] as int), note: tr('au {0}', [date(balances['asOf'] as String, long: true)])),
              Row(
                children: [
                  Expanded(
                    child: StatCard(compact: true, label: tr('Caisse'), value: dt(cash), noteColor: AppColors.danger, note: cash < 0 ? tr('Solde négatif : vérifiez') : null),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: StatCard(compact: true, label: tr('Banque'), value: dt(balances['bank'] as int)),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: GuideTarget('treasury.movement', child: OutlinedButton.icon(
                      icon: const Icon(Symbols.swap_horiz_rounded),
                      label: Text(tr('Mouvement')),
                      onPressed: () async {
                        if (await _transferSheet(context)) reload();
                      },
                    )),
                  ),
                  if (owner) const SizedBox(width: 10),
                  if (owner)
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Symbols.tune_rounded),
                        label: Text(tr('Soldes de départ')),
                        onPressed: () async {
                          if (await _openingSheet(context, opening)) reload();
                        },
                      ),
                    ),
                ],
              ),
              SectionTitle(tr('À payer · 30 jours · {0}', [dt(data['dueWithin30Days'] as int)])),
              if (overdue > 0) Notice(tr('Dont {0} en retard', [dt(overdue)]), tone: Tone.danger, icon: Symbols.schedule_rounded),
              RowsCard(
                empty: tr('Rien à payer dans les 30 jours.'),
                children: [
                  for (final d in schedule)
                    InfoRow(
                      label: d.label,
                      sub: d.overdue ? tr('En retard depuis le {0}', [date(d.dueDate, long: true)]) : tr('Échéance le {0}', [date(d.dueDate, long: true)]),
                      value: dt(d.amount),
                      valueSub: tr('Payer'),
                      valueColor: d.overdue ? AppColors.danger : null,
                      onTap: () async {
                        final paid = await showPaymentSheet(
                          context,
                          title: d.label,
                          amount: d.amount,
                          send: (body) => d.type == 'invoice' ? api.post('/api/invoices/${d.id}/payment', body) : api.patch('/api/expenses/${d.id}', body),
                        );
                        if (paid) reload();
                      },
                    ),
                ],
              ),
              SectionTitle(tr('Contrôle de caisse · 30 jours')),
              RowsCard(
                empty: tr('Aucun comptage. Comptez la caisse au moment de la clôture pour suivre les écarts.'),
                children: [
                  for (final g in gaps)
                    InfoRow(
                      label: date(g['date'] as String, weekday: true),
                      sub: tr('Caisse {0} · compté {1}', [g['register'], dt(g['counted'] as int)]),
                      value: (g['gap'] as int) == 0 ? tr('Juste') : dt(g['gap'] as int, sign: true),
                      valueColor: (g['gap'] as int) == 0 ? AppColors.ok : AppColors.danger,
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClosureScreen(closureId: g['closureId'] as int))),
                    ),
                ],
              ),
              SectionTitle(tr('Derniers mouvements')),
              RowsCard(
                empty: tr('Aucun mouvement.'),
                children: [
                  for (final m in movements)
                    InfoRow(
                      label: m['label'] as String,
                      sub: '${date(m['date'] as String)} · ${m['account'] == 'cash' ? tr('Caisse') : tr('Banque')}',
                      value: dt(m['amount'] as int, sign: true),
                      valueColor: (m['amount'] as int) > 0 ? AppColors.ok : null,
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  static Future<bool> _openingSheet(BuildContext context, Json opening) async {
    final cash = TextEditingController(text: dtInput(opening['cash'] as int));
    final bank = TextEditingController(text: dtInput(opening['bank'] as int));
    var startsOn = opening['startsOn'] as String?;
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Soldes de départ'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              Text(tr('Ce que contenaient la caisse et le compte bancaire le soir de cette date.'), style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 16),
              DateField(label: tr('Au soir du'), value: startsOn, onChanged: (v) => setState(() => startsOn = v)),
              const SizedBox(height: 10),
              MoneyField(controller: cash, label: tr('Espèces en caisse')),
              const SizedBox(height: 10),
              MoneyField(controller: bank, label: tr('Solde bancaire')),
              const SizedBox(height: 16),
              ActionButton(
                label: tr('Enregistrer'),
                onPressed: () async {
                  await SessionScope.api(context).put('/api/treasury/opening', {'cash': parseDt(cash.text) ?? 0, 'bank': parseDt(bank.text) ?? 0, 'startsOn': startsOn});
                  if (context.mounted) Navigator.pop(context, true);
                },
              ),
            ],
          ),
        ),
      ),
    );
    return done == true;
  }

  /// Dépôt d'espèces en banque, retrait, apport du gérant, frais bancaires…
  static Future<bool> _transferSheet(BuildContext context) async {
    final presets = {
      tr('Dépôt des espèces à la banque'): ('cash', 'bank'),
      tr('Retrait au distributeur'): ('bank', 'cash'),
      tr('Apport du gérant'): (null, 'bank'),
      tr('Prélèvement du gérant'): ('cash', null),
    };
    var label = presets.keys.first;
    final amount = TextEditingController();
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Mouvement de trésorerie'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              RadioGroup<String>(
                groupValue: label,
                onChanged: (v) => setState(() => label = v!),
                child: Column(
                  children: [for (final p in presets.keys) RadioListTile<String>(dense: true, contentPadding: EdgeInsets.zero, value: p, title: Text(p))],
                ),
              ),
              const SizedBox(height: 8),
              MoneyField(controller: amount, label: tr('Montant')),
              const SizedBox(height: 16),
              ActionButton(
                label: tr('Enregistrer'),
                onPressed: () async {
                  final value = parseDt(amount.text);
                  if (value == null || value <= 0) throw ApiException(0, [tr('Indiquez un montant positif.')]);
                  final (from, to) = presets[label]!;
                  await SessionScope.api(context).post('/api/treasury/transfers', {'from': from, 'to': to, 'amount': value, 'label': label});
                  if (context.mounted) Navigator.pop(context, true);
                },
              ),
            ],
          ),
        ),
      ),
    );
    return done == true;
  }
}
