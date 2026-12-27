import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/i18n.dart';
import '../core/download.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';
import 'month_export.dart';
import 'subscription_screen.dart';
import '../ui/trend.dart';

/// Bilan du mois : résultat (ventes, achats, frais, salaires), TVA, part des ingrédients dans le prix.
class ManagementScreen extends StatefulWidget {
  const ManagementScreen({super.key});

  @override
  State<ManagementScreen> createState() => _ManagementScreenState();
}

class _ManagementScreenState extends State<ManagementScreen> {
  String _month = currentMonth();

  Future<void> _export() async {
    final api = SessionScope.api(context);
    final bytes = await api.bytes('/api/exports/accounting', {'month': _month});
    final name = 'mhasbi-comptabilite-$_month.zip';
    if (downloadFile(bytes, name, 'application/zip')) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{0} enregistré dans vos téléchargements.', [name]))));
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/zip', name: name)],
        fileNameOverrides: [name],
        subject: tr('Comptabilité {0}', [monthLabel(_month)]),
        text: tr('Journaux d\'achats, de ventes et de charges, TVA et pièces justificatives de {0}.', [monthLabel(_month)]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final isCurrent = _month == currentMonth();
    final label = monthLabel(_month);
    return Scaffold(
      body: Loader<Json>(
        key: ValueKey(_month),
        load: () async => await api.get('/api/reports/month', {'month': _month}) as Json,
        builder: (context, report, reload) => _Report(
          report: report,
          inProgress: isCurrent,
          header: HeaderBlock(
            header: PageHeader(
              title: tr('Bilan du mois'),
              subtitle: tr('Résultat calculé avec les documents validés'),
              actions: [
                MoreMenu(
                  label: tr('Exporter'),
                  items: [
                    MoreItem(Symbols.table_chart_rounded, tr('Activité du mois (Excel)'), () => exportMonth(context, _month, report)),
                    if (SessionScope.of(context).me?.has('exports') ?? true)
                      MoreItem(Symbols.ios_share_rounded, tr('Exporter le mois (ZIP)'), _export)
                    else if (SessionScope.of(context).me?.locked('exports') ?? false)
                      MoreItem(Symbols.lock_rounded, tr('Exporter le mois (ZIP)'), () => openFeature(context, 'exports', const SizedBox())),
                  ],
                ),
              ],
            ),
            children: [
              PeriodSwitcher(
                label: label[0].toUpperCase() + label.substring(1),
                prevLabel: tr('Mois précédent'),
                nextLabel: tr('Mois suivant'),
                onPrev: () => setState(() => _month = shiftMonth(_month, -1)),
                onNext: isCurrent ? null : () => setState(() => _month = shiftMonth(_month, 1)),
                current: isCurrent,
                currentLabel: tr('Mois en cours'),
                backLabel: tr('Revenir au mois en cours'),
                onCurrent: () => setState(() => _month = currentMonth()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Report extends StatelessWidget {
  const _Report({required this.report, required this.inProgress, required this.header});

  final Json report;
  final bool inProgress;
  final Widget header;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final income = report['incomeStatement'] as Json;
    final cogs = income['costOfGoodsSold'] as Json;
    final overhead = (income['overhead'] as List).cast<Json>();
    final vat = report['vat'] as Json;
    final material = report['materialCost'] as Json;
    final articles = (material['articles'] as List).cast<Json>();
    final comparison = report['comparison'] as Json;
    final previous = comparison['previousMonth'] as Json;
    final lastYear = comparison['sameMonthLastYear'] as Json?;
    final suppliers = ((report['purchasesBySupplier'] as List?) ?? const []).cast<Json>();
    final result = income['result'] as int;
    final revenue = income['revenueExclTax'] as int;
    final salaries = income['salaries'] as Json?;
    final vatDue = vat['due'] as int;

    // Du chiffre d'affaires au résultat : chaque ligne avec une barre à l'échelle des ventes
    final steps = <(String, String?, int, bool)>[
      // Ventes nettes des remises partenaires (argent jamais encaissé)
      (tr('Ventes HT'), ((income['partnerDiscounts'] as int?) ?? 0) > 0 ? tr('après remises partenaires {0} TTC', [dt(income['partnerDiscounts'] as int)]) : null, revenue, true),
      (
        tr('Marchandises utilisées'),
        [
          tr('ventes {0}', [dt(cogs['sales'] as int)]),
          if ((cogs['losses'] as int) != 0) tr('pertes {0}', [dt(cogs['losses'] as int)]),
          if ((cogs['inventory'] as int) != 0) tr('inventaire {0}', [dt(cogs['inventory'] as int)]),
        ].join(' · '),
        -(cogs['total'] as int),
        false,
      ),
      (tr('Marge brute'), income['grossMarginRate'] == null ? null : tr('Taux {0}', [percent(income['grossMarginRate'] as num)]), income['grossMargin'] as int, true),
      for (final o in overhead)
        (
          trServer(o['category'] as String?),
          o['category'] == 'Salaires'
              ? [
                  if (salaries?['employerCost'] != null) tr('coût pour l\'établissement, CNSS et taxes comprises'),
                  if (((salaries?['pending'] as int?) ?? 0) > 0) tr('dont {0} pas encore versés', [dt(salaries!['pending'] as int)]),
                ].join(' · ')
              : null,
          -(o['amount'] as int),
          false,
        ),
      (tr('Résultat'), null, result, true),
    ];
    final scale = [revenue, for (final s in steps) s.$3.abs()].reduce((a, b) => a > b ? a : b);

    Widget step((String, String?, int, bool) s) {
      final (label, sub, amount, total) = s;
      final color = !total ? Charts.orange : (amount < 0 ? Charts.pink : (label == tr('Résultat') ? Charts.green : (label == tr('Marge brute') ? Charts.teal : Charts.blue)));
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: TypeScale.plex(total ? 15 : 14, weight: total ? FontWeight.w600 : FontWeight.w500)),
                      if (sub != null && sub.isNotEmpty) Text(sub, style: TypeScale.small),
                    ],
                  ),
                ),
                Amount(amount, size: total ? 17 : 15, color: amount < 0 && total ? p.dangerInk : null),
              ],
            ),
            const SizedBox(height: Space.xxs),
            LevelGauge(value: scale == 0 ? 0 : amount.abs() / scale, color: color, height: total ? 8 : 5),
          ],
        ),
      );
    }

    Widget line(String label, Widget value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xxs),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: bold ? TypeScale.plex(14, weight: FontWeight.w600) : TypeScale.small),
          ),
          value,
        ],
      ),
    );

    // Sur 100 DT vendus : marchandises, salaires, autres frais, et ce qui reste
    final goods = cogs['total'] as int;
    final wages = overhead.where((o) => o['category'] == 'Salaires').fold<int>(0, (t, o) => t + (o['amount'] as int));
    final other = overhead.fold<int>(0, (t, o) => t + (o['amount'] as int)) - wages;
    final whereItGoes = revenue <= 0
        ? null
        : BentoPanel(
            title: tr('Où va l\'argent de vos ventes ?'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (result >= 0 && goods >= 0 && other >= 0)
                  DonutChart(
                    slices: [
                      Slice(tr('Marchandises'), goods, Charts.orange),
                      if (wages > 0) Slice(tr('Salaires'), wages, Charts.blue),
                      if (other > 0) Slice(tr('Autres frais'), other, Charts.pink),
                      Slice(tr('Il vous reste'), result, Charts.green),
                    ],
                    center: amountShort(revenue),
                    centerLabel: currency,
                    format: dtShort,
                    semantics: tr('Où va l\'argent de vos ventes ?'),
                  )
                else
                  RankBars(
                    color: Charts.orange,
                    format: dtShort,
                    rows: [(tr('Ventes HT'), revenue, Charts.blue), (tr('Marchandises'), goods, null), (tr('Salaires'), wages, null), (tr('Autres frais'), other, Charts.pink)],
                  ),
                Verdict(
                  result >= 0
                      ? tr('Sur 100 DT vendus hors taxe, il vous reste {0} DT.', [(result * 100 / revenue).round()])
                      : tr('Vous dépensez plus que vous ne vendez : il manque {0}.', [dtShort(-result)]),
                  good: result >= 0,
                ),
              ],
            ),
          );

    return PageBody(
      children: [
        header,
        KpiStrip(
          items: [
            Kpi(
              label: inProgress ? tr('Résultat de gestion (en cours)') : tr('Résultat de gestion'),
              money: result,
              icon: result < 0 ? Trend.down : Trend.up,
              big: true,
              tone: result < 0 ? PillTone.danger : PillTone.success,
              note: tr('Mois précédent : {0}', [dt(previous['result'] as int)]),
            ),
            Kpi(label: tr('Ventes HT'), money: revenue, icon: Symbols.point_of_sale_rounded, note: tr('Mois précédent : {0}', [dt(previous['revenueExclTax'] as int)])),
            Kpi(
              label: tr('Marge brute'),
              money: income['grossMargin'] as int,
              icon: Symbols.savings_rounded,
              note: income['grossMarginRate'] == null ? null : tr('Taux {0}', [percent(income['grossMarginRate'] as num)]),
            ),
            Kpi(
              label: vatDue >= 0 ? tr('TVA à payer') : tr('Crédit de TVA'),
              money: vatDue.abs(),
              icon: Symbols.account_balance_rounded,
              tone: vatDue > 0 ? PillTone.warning : PillTone.neutral,
              note: tr('collectée {0}', [dt(vat['collected'] as int)]),
            ),
          ],
        ),
        Notice(
          tr(
            'Résultat de gestion : les marchandises comptent quand elles sont utilisées (ventes, pertes). La page Comptabilité les compte le jour de la facture : son résultat peut donc être un peu différent. Les salaires sont comptés pareil dans les deux pages.',
          ),
          tone: Tone.info,
          icon: Symbols.info_rounded,
        ),
        TwoPane(
          main: [
            if (whereItGoes != null) ...[whereItGoes, const SizedBox(height: Space.l)],
            Text(tr('Des ventes au résultat'), style: TypeScale.h2),
            const SizedBox(height: Space.s),
            Surface(
              child: Column(
                children: [
                  for (var i = 0; i < steps.length; i++) ...[if (steps[i].$4 && i > 0) const Divider(height: Space.m), step(steps[i])],
                ],
              ),
            ),
            const SizedBox(height: Space.l),
            Text(
              (trade.hasRecipes ? tr('Ingrédients : {0} du prix de vente', [percent(material['rate'] as num?)]) : tr('Achats : {0} du prix de vente', [percent(material['rate'] as num?)])),
              style: TypeScale.h2,
            ),
            const SizedBox(height: Space.xxs),
            Text(
              (trade.hasRecipes ? tr('Au-delà de 35 %, l\'article rapporte peu : revoyez son prix ou sa recette.') : tr('Part du prix de vente qui sert à racheter les articles vendus.')),
              style: TypeScale.small,
            ),
            const SizedBox(height: Space.s),
            if (articles.isEmpty)
              EmptyState(title: tr('Aucune vente ce mois-ci.'), art: EmptyArt.cup, compact: true)
            else
              Surface(
                padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
                child: Column(
                  children: [
                    for (var i = 0; i < articles.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      Builder(
                        builder: (context) {
                          final a = articles[i];
                          final rate = ((a['costRate'] as num?) ?? 0).toDouble();
                          final high = rate > 35;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: Space.s),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(a['article'] as String, style: TypeScale.plex(15, weight: FontWeight.w600)),
                                          Text(
                                            (trade.hasRecipes
                                                ? tr('Ingrédients {0} · prix {1} HT · {2} vendus', [dt(a['recipeCost'] as int), dt(a['salePriceExclTax'] as int), a['quantitySold']])
                                                : tr('Achat {0} · prix {1} HT · {2} vendus', [dt(a['recipeCost'] as int), dt(a['salePriceExclTax'] as int), a['quantitySold']])),
                                            style: TypeScale.small,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: Space.s),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        high
                                            ? StatusPill(percent(a['costRate'] as num?), tone: PillTone.warning, dense: true)
                                            : Text(percent(a['costRate'] as num?), style: TypeScale.plex(15, weight: FontWeight.w600)),
                                        Text(tr('marge {0}', [dt(a['margin'] as int)]), style: TypeScale.small),
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: Space.xs),
                                LevelGauge(value: rate / 100, color: high ? Charts.orange : Charts.green, marker: 0.35),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
          ],
          side: [
            SideCard(
              title: tr('Comparaison'),
              icon: Symbols.compare_arrows_rounded,
              children: [
                BarChart(
                  values: [
                    if (lastYear != null && (lastYear['revenueExclTax'] as int) != 0) (lastYear['revenueExclTax'] as int).toDouble(),
                    (previous['revenueExclTax'] as int).toDouble(),
                    revenue.toDouble(),
                  ],
                  labels: [if (lastYear != null && (lastYear['revenueExclTax'] as int) != 0) tr('Il y a 1 an'), tr('Mois préc.'), inProgress ? tr('En cours') : tr('Ce mois')],
                  highlight: lastYear != null && (lastYear['revenueExclTax'] as int) != 0 ? 2 : 1,
                  format: (v) => dt(v.round()),
                  height: 110,
                  semantics: tr('Ventes HT : {0} ce mois, {1} le mois précédent.', [dt(revenue), dt(previous['revenueExclTax'] as int)]),
                ),
                const SizedBox(height: Space.s),
                Text(tr('Mois précédent'), style: TypeScale.plex(13, weight: FontWeight.w600)),
                line(tr('Ventes HT'), Amount(previous['revenueExclTax'] as int, size: 14)),
                line(tr('Résultat'), Amount(previous['result'] as int, size: 14)),
                if (lastYear != null && (lastYear['revenueExclTax'] as int) != 0) ...[
                  const SizedBox(height: Space.xs),
                  Text(tr('Même mois l\'an dernier'), style: TypeScale.plex(13, weight: FontWeight.w600)),
                  line(tr('Ventes HT'), Amount(lastYear['revenueExclTax'] as int, size: 14)),
                  line(tr('Résultat'), Amount(lastYear['result'] as int, size: 14)),
                ],
              ],
            ),
            SideCard(
              title: 'TVA',
              icon: Symbols.account_balance_rounded,
              tone: vatDue > 0 ? PillTone.warning : PillTone.success,
              children: [
                line(tr('TVA collectée'), Amount(vat['collected'] as int, size: 14)),
                line(tr('TVA déductible'), Amount(-(vat['deductible'] as int), size: 14)),
                const Divider(),
                line(vatDue >= 0 ? tr('TVA à payer') : tr('Crédit de TVA'), Amount(vatDue.abs(), size: 15), bold: true),
              ],
            ),
            if (suppliers.isNotEmpty)
              SideCard(
                title: tr('Achats par fournisseur'),
                icon: Symbols.local_shipping_rounded,
                children: [
                  for (final s in suppliers.take(5)) ...[
                    line(tr('{0} · {1} facture(s)', [s['supplier'], s['count']]), Amount(s['amount'] as int, size: 14)),
                    LevelGauge(value: (s['amount'] as int) / math.max(1, suppliers.fold<int>(0, (m, x) => math.max(m, x['amount'] as int))), color: Charts.teal, height: 5),
                    const SizedBox(height: Space.xs),
                  ],
                ],
              ),
            InfoHint(report['notice'] as String, icon: Symbols.info_rounded),
          ],
        ),
      ],
    );
  }
}
