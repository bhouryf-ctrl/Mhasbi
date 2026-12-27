import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/list_table.dart';
import '../ui/widgets.dart';
import 'earnings_board.dart';

/// « Marges » : ce que rapporte chaque produit, chaque jour et chaque famille (cuisine, boissons, autres),
/// et ce qui reste du mois une fois les charges payées.
class ProfitView extends StatefulWidget {
  const ProfitView({super.key});

  @override
  State<ProfitView> createState() => _ProfitViewState();
}

class _ProfitViewState extends State<ProfitView> {
  String _month = currentMonth();
  String _by = 'products';
  String? _family;

  static String family(String f) => trade.family(f);

  Widget _line(String label, int? amount, {bool bold = false, String? sub}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: bold ? const TextStyle(fontWeight: FontWeight.w600) : null),
              if (sub != null) Text(sub, style: TypeScale.small),
            ],
          ),
        ),
        Text(
          amount == null ? '—' : dt(amount),
          style: TextStyle(fontWeight: bold ? FontWeight.w600 : FontWeight.w500, color: (amount ?? 0) < 0 ? Theme.of(context).colorScheme.error : null),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(tooltip: tr('Mois précédent'), onPressed: () => setState(() => _month = shiftMonth(_month, -1)), icon: const Icon(Symbols.chevron_left_rounded)),
            Text(monthLabel(_month), style: TypeScale.h2),
            IconButton(tooltip: tr('Mois suivant'), onPressed: _month == currentMonth() ? null : () => setState(() => _month = shiftMonth(_month, 1)), icon: const Icon(Symbols.chevron_right_rounded)),
          ],
        ),
        Loader<Json>(
          key: ValueKey(_month),
          load: () async => await api.get('/api/reports/profit', {'month': _month}) as Json,
          builder: (context, r, reload) {
            final m = r['month'] as Json;
            final families = (r['families'] as List).cast<Json>();
            final products = (r['products'] as List).cast<Json>().where((p) => _family == null || p['family'] == _family).toList();
            final days = (r['days'] as List).cast<Json>().reversed.toList();
            final projected = m['projectedResult'] as int?;
            // Aucune recette : pas de marge ni de résultat (ils seraient faux)
            if (r['noRecipe'] == true) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final w in (r['warnings'] as List? ?? const []).cast<String>())
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: Notice(trServer(w), tone: Tone.info),
                    ),
                  Surface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(tr('Le mois'), style: TypeScale.h2),
                        const SizedBox(height: Space.xs),
                        _line(tr('Ventes (hors TVA)'), m['revenueExclTax'] as int),
                        _line(tr('Charges du mois'), -(m['charges'] as int), sub: tr('Loyer, salaires, électricité, factures de frais…')),
                        const Divider(),
                        Text((trade.hasRecipes ? tr('Vos produits les plus vendus, à mettre en recette :') : tr('Vos produits les plus vendus, à suivre en stock :')), style: const TextStyle(fontWeight: FontWeight.w600)),
                        for (final n in (r['topWithoutRecipe'] as List).cast<String>()) Text('• $n'),
                      ],
                    ),
                  ),
                ],
              );
            }
            final result = m['result'] as int;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Ce qui rend les chiffres moins sûrs, en premier
                for (final w in (r['warnings'] as List? ?? const []).cast<String>())
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: Notice(trServer(w), tone: Tone.warn),
                  ),
                _figures(r),
                SectionTitle(tr('Le détail')),
                // Le mois : gain des produits − pertes − charges = ce qui reste
                Surface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(tr('Le mois'), style: TypeScale.h2),
                      const SizedBox(height: Space.xs),
                      _line(tr('Ventes (hors TVA)'), m['revenueExclTax'] as int),
                      _line(tr('Coût des produits vendus'), -(m['cost'] as int)),
                      _line(tr('Marge sur les produits'), m['productMargin'] as int, bold: true),
                      if ((m['losses'] as int) != 0) _line(tr('Pertes et écarts d\'inventaire'), -(m['losses'] as int)),
                      _line(tr('Charges du mois'), -(m['charges'] as int), sub: tr('Loyer, salaires, électricité, factures de frais…')),
                      const Divider(),
                      _line(
                        r['current'] == true ? (result >= 0 ? tr('Il reste pour l\'instant') : tr('Il manque pour l\'instant')) : (result >= 0 ? tr('Il reste') : tr('Il manque')),
                        result,
                        bold: true,
                      ),
                      if (projected != null)
                        _line(
                          tr('Solde prévu en fin de mois'),
                          projected,
                          bold: true,
                          sub: tr('Si vous continuez au même rythme pendant {0} jours de vente.', [m['expectedOpenDays']]),
                        ),
                      if ((m['openDays'] as int) > 0) ...[
                        const SizedBox(height: Space.xs),
                        Text(
                          m['breakEvenSalesPerDay'] != null
                              ? tr('Pour payer les charges, il faut vendre environ {0} hors TVA par jour de vente (soit {1} de marge). Vous êtes à {2} par jour.', [
                                  dt(m['breakEvenSalesPerDay'] as int),
                                  dt(m['breakEvenPerDay'] as int),
                                  dt(m['salesPerDay'] as int),
                                ])
                              : tr('Pour payer les charges, il faut faire environ {0} de marge par jour de vente.', [dt(m['breakEvenPerDay'] as int)]),
                          style: TypeScale.small,
                        ),
                      ],
                    ],
                  ),
                ),
                if ((m['chargesDetail'] as List).isNotEmpty) ...[
                  const SizedBox(height: Space.s),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(tr('Détail des charges')),
                    children: [for (final c in (m['chargesDetail'] as List).cast<Json>()) _line(trServer(c['category'] as String), c['amount'] as int)],
                  ),
                ],
                const SizedBox(height: Space.m),
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  children: [
                    FilterPill(label: tr('Par produit'), icon: Symbols.local_cafe_rounded, selected: _by == 'products', onTap: () => setState(() => _by = 'products')),
                    FilterPill(label: tr('Par jour'), icon: Symbols.today_rounded, selected: _by == 'days', onTap: () => setState(() => _by = 'days')),
                    if (trade.splitsByFamily) FilterPill(label: tr('Par famille'), icon: Symbols.category_rounded, selected: _by == 'families', onTap: () => setState(() => _by = 'families')),
                  ],
                ),
                const SizedBox(height: Space.s),
                if (_by == 'families')
                  Surface(
                    child: Column(
                      children: [
                        for (final f in families)
                          _line(
                            family(f['family'] as String),
                            f['margin'] as int,
                            bold: true,
                            sub: tr('Ventes {0} · coût {1} · marge {2} %', [dt(f['revenueExclTax'] as int), dt(f['cost'] as int), f['marginRate'] ?? '—']),
                          ),
                        if (families.isEmpty) Text(tr('Aucune vente ce mois-ci.'), style: TypeScale.small),
                      ],
                    ),
                  )
                else if (_by == 'days')
                  Surface(
                    child: Column(
                      children: [
                        for (final d in days)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(date(d['date'] as String, weekday: true), style: const TextStyle(fontWeight: FontWeight.w600)),
                                      Text(tr('Ventes {0} · marge {1}', [dt(d['revenueExclTax'] as int), dt(d['margin'] as int)]), style: TypeScale.small),
                                    ],
                                  ),
                                ),
                                StatusPill(tr('{0} après charges', [dt(d['afterCharges'] as int)]), tone: (d['afterCharges'] as int) >= 0 ? PillTone.success : PillTone.danger, dense: true),
                              ],
                            ),
                          ),
                        if (days.isEmpty) Text(tr('Aucune vente ce mois-ci.'), style: TypeScale.small),
                      ],
                    ),
                  )
                else ...[
                  if (families.length > 1 && trade.splitsByFamily)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: Wrap(
                        spacing: Space.xs,
                        children: [
                          FilterPill(label: tr('Tout'), selected: _family == null, onTap: () => setState(() => _family = null)),
                          for (final f in families) FilterPill(label: family(f['family'] as String), selected: _family == f['family'], onTap: () => setState(() => _family = f['family'] as String)),
                        ],
                      ),
                    ),
                  if (products.isEmpty) Notice(tr('Aucune vente ce mois-ci.'), tone: Tone.info) else _productTable(products),
                ],
                if ((r['withoutRecipe'] as List).isNotEmpty) ...[
                  const SizedBox(height: Space.s),
                  Notice((trade.hasRecipes ? tr('Sans recette, marge estimée : {0}. Ajoutez leur recette pour un chiffre sûr.', [(r['withoutRecipe'] as List).join(', ')]) : tr('Stock non suivi, marge estimée : {0}. Activez leur suivi pour un chiffre sûr.', [(r['withoutRecipe'] as List).join(', ')])), tone: Tone.info),
                ],
                const SizedBox(height: Space.s),
                Text(trServer(r['notice'] as String), style: TypeScale.small),
              ],
            );
          },
        ),
      ],
    );
  }

  /// Les réponses d'abord : ce qui reste, si les charges sont payées, les jours et les articles qui rapportent.
  Widget _figures(Json r) {
    final p = Palette.current;
    final m = r['month'] as Json;
    final revenue = m['revenueExclTax'] as int, cost = m['cost'] as int, losses = m['losses'] as int, charges = m['charges'] as int, result = m['result'] as int;
    if (revenue <= 0) return const SizedBox.shrink();
    final current = r['current'] == true;
    final need = m['breakEvenSalesPerDay'] as int?;
    final perDay = (m['salesPerDay'] as int?) ?? 0;
    final days = (r['days'] as List).cast<Json>();
    final winning = days.where((d) => (d['afterCharges'] as int) >= 0).length;
    final known = (r['products'] as List).cast<Json>().where((x) => ((x['margin'] as int?) ?? 0) > 0).toList()..sort((a, b) => (b['margin'] as int).compareTo(a['margin'] as int));
    final margin = known.fold<int>(0, (t, x) => t + (x['margin'] as int));
    final top = known.take(8).toList();
    return Bento(
      columns: bentoColumns(context),
      tiles: [
        (id: 'sales', span: 3, child: HuedStat(index: 0, stat: BentoStat(icon: Symbols.payments_rounded, label: tr('Ventes (hors TVA)'), value: dtShort(revenue)))),
        (id: 'margin', span: 3, child: HuedStat(index: 4, stat: BentoStat(icon: Symbols.savings_rounded, label: tr('Marge sur les produits'), value: dtShort(m['productMargin'] as int), note: tr('après achat des marchandises')))),
        (id: 'charges', span: 3, child: HuedStat(index: 2, stat: BentoStat(icon: Symbols.receipt_long_rounded, label: tr('Charges du mois'), value: dtShort(charges), note: tr('loyer, salaires, électricité…')))),
        (
          id: 'result',
          span: 3,
          child: HuedStat(
            index: result >= 0 ? 1 : 3,
            stat: BentoStat(
              icon: Symbols.account_balance_wallet_rounded,
              label: result >= 0 ? (current ? tr('Il reste pour l\'instant') : tr('Il reste')) : (current ? tr('Il manque pour l\'instant') : tr('Il manque')),
              value: dtShort(result.abs()),
              tone: result >= 0 ? p.successInk : p.dangerInk,
              note: m['projectedResult'] == null ? null : tr('fin de mois prévue : {0}', [dtShort(m['projectedResult'] as int)]),
            ),
          ),
        ),
        (
          id: 'where',
          span: 6,
          child: BentoPanel(
            title: tr('Que reste-t-il quand vous vendez ?'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (result >= 0 && losses >= 0)
                  DonutChart(
                    slices: [
                      Slice(tr('Marchandises'), cost, Charts.gold),
                      Slice(tr('Charges'), charges, Charts.blue),
                      if (losses > 0) Slice(tr('Pertes'), losses, Charts.red),
                      Slice(tr('Il vous reste'), result, Charts.night),
                    ],
                    center: amountShort(revenue),
                    centerLabel: currency,
                    format: dtShort,
                    semantics: tr('Que reste-t-il quand vous vendez ?'),
                  )
                else
                  RankBars(color: Charts.gold, format: dtShort, rows: [(tr('Ventes'), revenue, Charts.blue), (tr('Marchandises'), cost, null), (tr('Charges'), charges, null), if (losses != 0) (tr('Pertes'), losses, Charts.red)]),
                Verdict(
                  result >= 0
                      ? tr('Sur 100 DT vendus hors taxe, il vous reste {0} DT.', [(result * 100 / revenue).round()])
                      : tr('Vous dépensez plus que vous ne vendez : il manque {0}.', [dtShort(-result)]),
                  good: result >= 0,
                ),
              ],
            ),
          ),
        ),
        if (need != null && need > 0)
          (
            id: 'need',
            span: 6,
            child: BentoPanel(
              title: tr('Vendez-vous assez pour payer les charges ?'),
              trailing: Text(tr('par jour de vente'), style: TypeScale.small),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RankBars(color: Charts.blue, label: 130, format: dtShort, rows: [(tr('Il faut vendre'), need, Charts.gold), (tr('Vous vendez'), perDay, perDay >= need ? Charts.night : Charts.red)], semantics: tr('Vendez-vous assez pour payer les charges ?')),
                  Verdict(
                    perDay >= need
                        ? tr('Oui : dès {0} vendus dans la journée, le reste est pour vous.', [dtShort(need)])
                        : tr('Pas encore : il manque {0} de ventes par jour.', [dtShort(need - perDay)]),
                    good: perDay >= need,
                  ),
                ],
              ),
            ),
          ),
        if (top.isNotEmpty)
          (
            id: 'top',
            span: 6,
            child: BentoPanel(
              title: tr('Quels articles vous font gagner le plus ?'),
              trailing: Text(tr('marge du mois'), style: TypeScale.small),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RankBars(color: Charts.night, label: 140, format: dtShort, rows: [for (final x in top) (x['name'] as String, x['margin'] as int, null)], semantics: tr('Quels articles vous font gagner le plus ?')),
                  if (known.length > top.length) Verdict(tr('Ces {0} articles apportent {1} % de votre marge.', [top.length, (top.fold<int>(0, (t, x) => t + (x['margin'] as int)) * 100 / margin).round()])),
                ],
              ),
            ),
          ),
        if (days.length > 1)
          (
            id: 'days',
            span: 6,
            child: BentoPanel(
              title: tr('Quels jours gagnez-vous de l\'argent ?'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TrendChart(
                    values: [for (final d in days) (d['margin'] as int).toDouble()],
                    compare: [for (final d in days) ((d['margin'] as int) - (d['afterCharges'] as int)).toDouble()],
                    labels: [for (final d in days) ltr('${DateTime.parse(d['date'] as String).day}')],
                    tips: [for (final d in days) date(d['date'] as String, weekday: true)],
                    valueLabel: tr('Marge'),
                    compareLabel: tr('Charges du jour'),
                    format: dtShort,
                    color: Charts.night,
                    height: 190,
                    semantics: tr('Quels jours gagnez-vous de l\'argent ?'),
                  ),
                  Verdict(tr('{0} jours sur {1} ont payé leurs charges : la courbe passe au-dessus du pointillé.', [winning, days.length]), good: winning * 2 >= days.length),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _productTable(List<Json> products) {
    String amount(int? v) => v == null ? '—' : dt(v);
    final name = ListColumn<Json>(
      tr('Article'),
      flex: 4,
      sort: (x) => (x['name'] as String).toLowerCase(),
      cell: (x) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(x['name'] as String, maxLines: 2, overflow: TextOverflow.ellipsis, style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
          if (x['estimated'] == true) Text(trade.hasRecipes ? tr('sans recette : marge estimée') : tr('stock non suivi : marge estimée'), style: TypeScale.small),
        ],
      ),
    );
    final total = ListColumn<Json>(
      tr('Marge du mois'),
      flex: 3,
      end: true,
      sort: (x) => x['margin'] as int?,
      cell: (x) => Text(amount(x['margin'] as int?), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600, color: ((x['margin'] as int?) ?? 0) < 0 ? Palette.current.dangerInk : null)),
    );
    final rate = ListColumn<Json>(
      tr('Taux'),
      flex: 2,
      end: true,
      sort: (x) => x['marginRate'] as num?,
      cell: (x) {
        final v = x['marginRate'] as num?;
        return v == null ? Text('—', style: TypeScale.small) : StatusPill(percent(v), tone: v >= 65 ? PillTone.success : (v >= 50 ? PillTone.warning : PillTone.danger), dense: true);
      },
    );
    final net = ListColumn<Json>(
      tr('Marge exacte'),
      flex: 3,
      end: true,
      sort: (x) => x['netMargin'] as int?,
      cell: (x) => Text(amount(x['netMargin'] as int?), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600, color: ((x['netMargin'] as int?) ?? 0) < 0 ? Palette.current.dangerInk : null)),
    );
    return ListTable<Json>(
      key: ValueKey('$_month $_family'),
      rows: products,
      pageSize: 12,
      columns: [
        name,
        ListColumn(tr('Vendus'), flex: 2, end: true, sort: (x) => x['quantity'] as num, cell: (x) => Text(x['soldByWeight'] == true ? tr('au poids') : ltr('${x['quantity']}'), style: TypeScale.table)),
        ListColumn(tr('Marge par vente'), flex: 2, end: true, sort: (x) => x['marginPerSale'] as int?, cell: (x) => Text(amount(x['marginPerSale'] as int?), style: TypeScale.table)),
        rate,
        total,
        net,
      ],
      compact: [name, total, net],
      onTap: (x) => x['netMargin'] == null ? null : showExactMargin(context, x),
    );
  }
}
