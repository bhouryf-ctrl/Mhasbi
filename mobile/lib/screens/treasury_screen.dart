import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/document_widgets.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';
import 'bank_statement_screen.dart';
import 'cash_forecast.dart';
import 'closure_screen.dart';

/// Trésorerie : soldes caisse et banque, échéancier, écarts de caisse, mouvements.
class TreasuryScreen extends StatefulWidget {
  const TreasuryScreen({super.key});

  @override
  State<TreasuryScreen> createState() => _TreasuryScreenState();
}

class _TreasuryScreenState extends State<TreasuryScreen> {
  String _account = 'all';
  bool _allMovements = false;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final p = Palette.current;
    return Scaffold(
      appBar: Navigator.canPop(context) ? AppBar(toolbarHeight: 48) : null,
      body: Loader<Json>(
        load: () async => await api.get('/api/treasury') as Json,
        builder: (context, data, reload) {
          final balances = data['balances'] as Json;
          final opening = data['opening'] as Json;
          final schedule = (data['schedule'] as List).cast<Json>().map(Due.fromJson).toList();
          final gaps = (data['cashGaps'] as List).cast<Json>();
          final movements = (data['movements'] as List).cast<Json>();
          final overdue = data['overdue'] as int;
          final due30 = data['dueWithin30Days'] as int;
          final cash = balances['cash'] as int;
          final bank = balances['bank'] as int;
          final configured = (opening['cash'] as int) != 0 || (opening['bank'] as int) != 0;
          // Soldes de départ : réservés au propriétaire
          final owner = SessionScope.of(context).me?.isOwner ?? false;
          final wrongGaps = gaps.where((g) => (g['gap'] as int) != 0).toList();
          final gapTotal = gaps.fold(0, (sum, g) => sum + (g['gap'] as int));
          final shownMoves = movements.where((m) => _account == 'all' || m['account'] == _account).toList();

          Future<void> pay(Due d) async {
            final paid = await showPaymentSheet(
              context,
              title: d.label,
              amount: d.amount,
              send: (body) => d.type == 'invoice' ? api.post('/api/invoices/${d.id}/payment', body) : api.patch('/api/expenses/${d.id}', body),
            );
            if (paid) reload();
          }

          final narrow = MediaQuery.sizeOf(context).width < Breakpoints.tablet;

          Widget dueRow(Due d) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.s),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: d.overdue ? p.dangerSoft : p.warningSoft, borderRadius: BorderRadius.circular(Radii.field)),
                  child: Icon(d.type == 'invoice' ? Symbols.receipt_long_rounded : Symbols.payments_rounded, size: 20, color: d.overdue ? p.dangerInk : p.warningInk),
                ),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.label,
                        style: TypeScale.plex(15, weight: FontWeight.w600),
                        maxLines: narrow ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        d.overdue ? tr('En retard depuis le {0}', [date(d.dueDate, long: !narrow)]) : tr('Échéance le {0}', [date(d.dueDate, long: !narrow)]),
                        style: TypeScale.small.copyWith(color: d.overdue ? p.dangerInk : null),
                      ),
                      // Sur téléphone : montant et bouton sous le nom
                      if (narrow) ...[
                        const SizedBox(height: Space.xs),
                        Row(
                          children: [
                            Amount(d.amount, size: 15),
                            const Spacer(),
                            OutlinedButton(onPressed: () => pay(d), child: Text(tr('Payer'))),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (!narrow) ...[const SizedBox(width: Space.s), Amount(d.amount, size: 15), const SizedBox(width: Space.s), OutlinedButton(onPressed: () => pay(d), child: Text(tr('Payer')))],
              ],
            ),
          );

          Widget moveRow(Json m) {
            final amount = m['amount'] as int;
            final inCash = m['account'] == 'cash';
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.s),
              child: Row(
                children: [
                  Icon(amount > 0 ? Symbols.south_west_rounded : Symbols.north_east_rounded, size: 20, color: amount > 0 ? p.success : p.inkMuted),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m['label'] as String,
                          style: TypeScale.plex(14, weight: FontWeight.w500),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(narrow ? '${date(m['date'] as String)} · ${inCash ? tr('Caisse') : tr('Banque')}' : date(m['date'] as String), style: TypeScale.small),
                      ],
                    ),
                  ),
                  if (!narrow) ...[StatusPill(inCash ? tr('Caisse') : tr('Banque'), tone: inCash ? PillTone.accent : PillTone.primary, dense: true), const SizedBox(width: Space.s)],
                  SizedBox(
                    width: narrow ? 104 : 110,
                    child: Text(
                      dt(amount, sign: true),
                      textAlign: TextAlign.end,
                      style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: amount > 0 ? p.successInk : null),
                    ),
                  ),
                ],
              ),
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

          return PageBody(
            children: [
              PageHeader(
                title: tr('Banque et caisse'),
                subtitle: tr('Ce qu\'il y a en caisse et à la banque, et ce qu\'il reste à payer'),
                actions: [
                  OutlinedButton.icon(
                    icon: const Icon(Symbols.rule_rounded, size: 18),
                    label: Text(tr('Relevé de la banque')),
                    onPressed: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => const BankStatementScreen()));
                      reload();
                    },
                  ),
                  if (owner)
                    OutlinedButton.icon(
                      icon: const Icon(Symbols.tune_rounded, size: 18),
                      label: Text(tr('Soldes de départ')),
                      onPressed: () async {
                        if (await _TreasurySheets._openingSheet(context, opening)) reload();
                      },
                    ),
                  GuideTarget(
                    'treasury.movement',
                    child: FilledButton.icon(
                      icon: const Icon(Symbols.swap_horiz_rounded, size: 20),
                      label: Text(tr('Mouvement')),
                      onPressed: () async {
                        if (await _TreasurySheets._transferSheet(context)) reload();
                      },
                    ),
                  ),
                ],
              ),
              if (!configured && owner)
                Notice(
                  tr('Saisissez vos soldes de départ (caisse et banque) pour des soldes justes.'),
                  tone: Tone.info,
                  icon: Symbols.tune_rounded,
                  onTap: () async {
                    if (await _TreasurySheets._openingSheet(context, opening)) reload();
                  },
                ),
              KpiStrip(
                items: [
                  Kpi(
                    label: tr('Disponible'),
                    money: balances['total'] as int,
                    icon: Symbols.account_balance_wallet_rounded,
                    big: true,
                    note: tr('au {0}', [date(balances['asOf'] as String, long: true)]),
                  ),
                  Kpi(
                    label: tr('Caisse'),
                    money: cash,
                    icon: Symbols.point_of_sale_rounded,
                    tone: cash < 0 ? PillTone.danger : PillTone.neutral,
                    note: cash < 0 ? tr('Solde négatif : vérifiez') : tr('espèces'),
                    selected: _account == 'cash',
                    onTap: () => setState(() => _account = _account == 'cash' ? 'all' : 'cash'),
                  ),
                  Kpi(
                    label: tr('Banque'),
                    money: bank,
                    icon: Symbols.account_balance_rounded,
                    note: tr('compte bancaire'),
                    selected: _account == 'bank',
                    onTap: () => setState(() => _account = _account == 'bank' ? 'all' : 'bank'),
                  ),
                  Kpi(
                    label: tr('À payer · 30 jours'),
                    money: due30,
                    icon: Symbols.schedule_rounded,
                    tone: overdue > 0 ? PillTone.danger : (due30 > 0 ? PillTone.warning : PillTone.success),
                    note: overdue > 0 ? tr('Dont {0} en retard', [dt(overdue)]) : tr('rien en retard'),
                  ),
                ],
              ),
              TwoPane(
                main: [
                  // Elle montre les salaires : pour le propriétaire
                  if (owner) ...[
                    Text(tr('Argent prévu'), style: TypeScale.h2),
                    const SizedBox(height: Space.s),
                    const CashForecastCard(),
                    const SizedBox(height: Space.l),
                  ],
                  if (_BalanceCurve.points(balances['total'] as int, movements).$1.length > 1) ...[
                    _BalanceCurve(total: balances['total'] as int, movements: movements),
                    const SizedBox(height: Space.l),
                  ],
                  Text(tr('À payer dans les 30 jours'), style: TypeScale.h2),
                  const SizedBox(height: Space.s),
                  if (schedule.isEmpty) EmptyState(title: tr('Rien à payer dans les 30 jours.'), art: EmptyArt.register, compact: true) else list([for (final d in schedule) dueRow(d)]),
                  const SizedBox(height: Space.l),
                  Text(tr('Derniers mouvements'), style: TypeScale.h2),
                  const SizedBox(height: Space.s),
                  Wrap(
                    children: [
                      FilterPill(label: tr('Tous'), count: movements.length, selected: _account == 'all', onTap: () => setState(() => _account = 'all')),
                      FilterPill(
                        label: tr('Caisse'),
                        icon: Symbols.point_of_sale_rounded,
                        count: movements.where((m) => m['account'] == 'cash').length,
                        selected: _account == 'cash',
                        onTap: () => setState(() => _account = 'cash'),
                      ),
                      FilterPill(
                        label: tr('Banque'),
                        icon: Symbols.account_balance_rounded,
                        count: movements.where((m) => m['account'] == 'bank').length,
                        selected: _account == 'bank',
                        onTap: () => setState(() => _account = 'bank'),
                      ),
                    ],
                  ),
                  const SizedBox(height: Space.s),
                  if (shownMoves.isEmpty)
                    EmptyState(title: tr('Aucun mouvement.'), art: EmptyArt.notebook, compact: true)
                  else ...[
                    list([for (final m in shownMoves.take(_allMovements ? shownMoves.length : 15)) moveRow(m)]),
                    if (!_allMovements && shownMoves.length > 15)
                      Align(
                        child: TextButton(onPressed: () => setState(() => _allMovements = true), child: Text(tr('Voir les {0} mouvements', [shownMoves.length]))),
                      ),
                  ],
                ],
                side: [
                  if (data['partners'] is Json)
                    SideCard(
                      title: tr('Remises partenaires'),
                      icon: Symbols.handshake_rounded,
                      tone: PillTone.accent,
                      children: [
                        Text(
                          tr('Ce mois : {0} de remises sur {1} passages. Retirées de la caisse attendue : pas comptées comme un écart.', [
                            dt((data['partners'] as Json)['discount'] as int),
                            (data['partners'] as Json)['count'],
                          ]),
                          style: TypeScale.small,
                        ),
                        if (((data['partners'] as Json)['toCollect'] as int) > 0) ...[
                          const SizedBox(height: Space.xs),
                          Text(tr('À encaisser auprès des partenaires : {0}', [dt((data['partners'] as Json)['toCollect'] as int)]), style: TypeScale.plex(14, weight: FontWeight.w600)),
                        ],
                      ],
                    ),
                  if (cash > 0 && bank > 0)
                    SideCard(
                      title: tr('Répartition'),
                      icon: Symbols.donut_large_rounded,
                      children: [
                        Center(child: DonutChart(size: 130, slices: [Slice(tr('Caisse'), cash.toDouble(), Charts.main), Slice(tr('Banque'), bank.toDouble(), Charts.curve)])),
                      ],
                    ),
                  SideCard(
                    title: tr('Contrôle de caisse · 30 jours'),
                    icon: Symbols.fact_check_rounded,
                    tone: wrongGaps.isEmpty ? PillTone.success : PillTone.danger,
                    children: [
                      if (gaps.isEmpty)
                        Text(tr('Aucun comptage. Comptez la caisse au moment de la clôture pour suivre les écarts.'), style: TypeScale.small)
                      else ...[
                        Text(
                          wrongGaps.isEmpty
                              ? tr('{0} comptage(s), tous justes.', [gaps.length])
                              : tr('{0} écart(s) sur {1} comptage(s), total {2}', [wrongGaps.length, gaps.length, dt(gapTotal, sign: true)]),
                          style: TypeScale.small,
                        ),
                        const SizedBox(height: Space.xs),
                        for (final g in [...wrongGaps, ...gaps.where((g) => (g['gap'] as int) == 0)].take(6))
                          InkWell(
                            borderRadius: BorderRadius.circular(Radii.field),
                            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClosureScreen(closureId: g['closureId'] as int))),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: Space.xs),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(date(g['date'] as String, weekday: true), style: TypeScale.plex(14, weight: FontWeight.w500)),
                                        Text(tr('Caisse {0} · compté {1}', [g['register'], dt(g['counted'] as int)]), style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                                      ],
                                    ),
                                  ),
                                  (g['gap'] as int) == 0
                                      ? StatusPill(tr('Juste'), tone: PillTone.success, dense: true)
                                      : StatusPill(dt(g['gap'] as int, sign: true), tone: PillTone.danger, dense: true),
                                ],
                              ),
                            ),
                          ),
                      ],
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

/// Fenêtres : soldes de départ, mouvement de trésorerie.
abstract final class _TreasurySheets {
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

/// Courbe du solde (caisse + banque) à la fin de chaque jour, sur les 30 derniers jours couverts par les mouvements.
class _BalanceCurve extends StatelessWidget {
  const _BalanceCurve({required this.total, required this.movements});

  final int total;
  final List<Json> movements;

  /// Solde d'un jour = solde d'aujourd'hui moins les mouvements arrivés après ce jour.
  static (List<double>, List<String>) points(int total, List<Json> movements) {
    if (movements.isEmpty) return (const [], const []);
    final oldest = movements.map((m) => m['date'] as String).reduce((a, c) => a.compareTo(c) < 0 ? a : c);
    final now = DateTime.now();
    final values = <double>[];
    final days = <String>[];
    for (var k = 29; k >= 0; k--) {
      final day = isoDate(now.subtract(Duration(days: k)));
      if (day.compareTo(oldest) < 0) continue;
      final after = movements.where((m) => (m['date'] as String).compareTo(day) > 0).fold<int>(0, (s, m) => s + (m['amount'] as int));
      values.add((total - after).toDouble());
      days.add(day);
    }
    return (values, days);
  }

  @override
  Widget build(BuildContext context) {
    final (values, days) = points(total, movements);
    final step = (days.length / 5).ceil().clamp(1, 30);
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Évolution du solde'), style: TypeScale.h3),
          Text(tr('Caisse et banque, à la fin de chaque jour, depuis le {0}', [date(days.first)]), style: TypeScale.small),
          const SizedBox(height: Space.s),
          TrendChart(
            values: values,
            labels: [for (final d in days) date(d)],
            labelEvery: step,
            tips: [for (final d in days) date(d, weekday: true)],
            format: (v) => dt(v.round()),
            valueLabel: tr('Solde'),
            annotations: {values.length - 1: tr('Aujourd\'hui')},
            height: 170,
            semantics: tr('Solde passé de {0} à {1} depuis le {2}.', [dt(values.first.round()), dt(values.last.round()), date(days.first)]),
          ),
        ],
      ),
    );
  }
}
