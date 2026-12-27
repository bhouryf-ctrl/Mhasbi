import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/night.dart';
import '../ui/widgets.dart';
import 'decisions_view.dart';

/// Un montant au dinar près : « 14 579 DT ».
String dtWhole(int millimes) => '${decimal((millimes / 1000).round(), digits: 0)} $currency'.replaceAll(' ', '\u00a0');

/// Les cinq produits qui rapportent le plus sur un mois (« 2026-11 »).
class ProfitableProducts extends StatelessWidget {
  const ProfitableProducts({super.key, required this.month});

  final String month;

  @override
  Widget build(BuildContext context) => Loader<Json>(
    skeleton: const Padding(
      padding: EdgeInsets.all(Space.l),
      child: Center(child: CircularProgressIndicator()),
    ),
    load: () async => await SessionScope.api(context).get('/api/reports/profit', {'month': month}) as Json,
    builder: (context, r, reload) => ProfitRanking(report: r),
  );
}

/// Le classement lui-même, d'après le rapport des marges du mois : les montants et l'ordre viennent du serveur.
class ProfitRanking extends StatelessWidget {
  const ProfitRanking({super.key, required this.report});

  final Json report;

  @override
  Widget build(BuildContext context) {
    final r = report;
    if (r['noRecipe'] == true) {
      return Text(trade.hasRecipes ? tr('Ajoutez les recettes de vos produits pour savoir lesquels rapportent le plus.') : tr('Suivez le stock de vos articles pour savoir lesquels rapportent le plus.'), style: TypeScale.body);
    }
    final all = (r['products'] as List).cast<Json>();
    // Un produit peut coûter plus qu'il ne rapporte une fois les charges payées
    final known = all.where((x) => x['netMargin'] != null).toList();
    if (known.isEmpty) return Text(tr('Aucune marge à montrer pour ce mois.'), style: TypeScale.body);
    final top = known.where((x) => (x['netMargin'] as int) > 0).take(5).toList();
    final losing = known.where((x) => (x['netMargin'] as int) < 0).toList();
    // Le plus vendu n'est pas toujours celui qui rapporte le plus
    final pieces = known.where((x) => x['soldByWeight'] != true).toList()..sort((a, b) => (b['quantity'] as int).compareTo(a['quantity'] as int));
    final rank = pieces.isEmpty ? 0 : known.indexOf(pieces.first) + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final x in top) _line(context, x, top.first['netMargin'] as int),
        if (losing.isNotEmpty)
          Verdict(tr('Après salaires et charges, vous perdez de l\'argent sur : {0}.', [losing.reversed.take(3).map((x) => x['name']).join(', ')]), good: false)
        else if (rank > top.length)
          Verdict(tr('{0} est le produit le plus vendu, mais seulement le n° {1} pour ce qu\'il rapporte.', [pieces.first['name'], rank])),
        const SizedBox(height: Space.xxs),
        Text(tr('Ce qui vous reste après la TVA, l\'achat du produit, les salaires et les charges. Touchez un produit pour voir le calcul.'), style: TypeScale.small),
      ],
    );
  }

  static Widget _line(BuildContext context, Json x, int best) {
    final net = x['netMargin'] as int;
    final perSale = x['netPerSale'] as int?;
    final rate = x['netRate'] as num?;
    final strong = TypeScale.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]);
    return InkWell(
      onTap: () => showExactMargin(context, x),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(x['name'] as String, style: TypeScale.body)),
                const SizedBox(width: Space.s),
                Text(dtWhole(net), style: strong),
                Icon(Symbols.chevron_right_rounded, size: 20, color: Palette.current.inkMuted),
              ],
            ),
            const SizedBox(height: 4),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: (net / best).clamp(0.01, 1.0),
                child: Container(
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Charts.blue,
                    borderRadius: BorderRadiusDirectional.horizontal(end: Radius.circular(4)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              [
                if (perSale != null) tr('{0} par vente', [dt(perSale)]),
                if (rate != null) tr('marge exacte {0} %', [decimal(rate, digits: 0)]),
                if (x['estimated'] == true) tr('estimée'),
              ].join(' · '),
              style: TypeScale.small,
            ),
          ],
        ),
      ),
    );
  }
}

/// Le calcul de la marge exacte d'un produit : du prix payé par le client à ce qui reste au propriétaire.
void showExactMargin(BuildContext context, Json product) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
      child: ExactMargin(product: product),
    ),
  ),
);

class ExactMargin extends StatelessWidget {
  const ExactMargin({super.key, required this.product});

  final Json product;

  @override
  Widget build(BuildContext context) {
    final x = product;
    final quantity = x['quantity'] as int;
    // Au poids, « une vente » n'a pas de sens : on montre le mois entier
    final each = x['soldByWeight'] != true && quantity > 0;
    int part(int total) => each ? (total / quantity).round() : total;
    final gross = x['revenueInclTax'] as int, net = x['revenueExclTax'] as int;
    final price = part(gross), left = part(x['netMargin'] as int);
    final cost = part(x['cost'] as int), wages = part(x['wages'] as int), other = part(x['otherCharges'] as int);
    // La TVA prend l'arrondi : les lignes font toujours le prix
    final vat = gross == net ? 0 : price - cost - wages - other - left;
    final lost = left < 0;
    final rows = [(tr('Achat du produit'), cost, Charts.gold), (tr('Salaires'), wages, Charts.blue), (tr('Loyer et autres charges'), other, Charts.sky), if (vat != 0) (tr('TVA'), vat, Charts.mist)];
    final amount = TypeScale.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]);
    Widget line(String label, int value, Color? color, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          if (color != null) ...[
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
            ),
            const SizedBox(width: Space.s),
          ],
          Expanded(child: Text(label, style: style ?? TypeScale.body)),
          Text(dt(value), style: style ?? amount),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(x['name'] as String, style: TypeScale.h2),
        const SizedBox(height: Space.xs),
        line(each ? tr('Prix payé par le client') : tr('Ventes du mois'), price, null),
        if (!lost && price > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 28,
                child: Row(
                  spacing: 2,
                  children: [
                    for (final (_, value, color) in [...rows, ('', left, Charts.night)])
                      if (value > 0)
                        Expanded(
                          flex: value,
                          child: ColoredBox(color: color, child: const SizedBox.expand()),
                        ),
                  ],
                ),
              ),
            ),
          ),
        for (final (label, value, color) in rows) line(label, -value, color),
        const Divider(),
        line(
          lost ? tr('Il vous manque') : tr('Il vous reste'),
          left.abs(),
          lost ? Charts.red : Charts.night,
          style: TypeScale.h2.copyWith(color: lost ? Palette.current.dangerInk : null, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        const SizedBox(height: Space.xs),
        Text(
          [
            if (each) tr('{0} ventes dans le mois, soit {1} pour vous.', [quantity, dtWhole(x['netMargin'] as int)]),
            tr('Les salaires et les charges du mois sont partagés entre les produits selon leur part dans les ventes.'),
            if (x['estimated'] == true) tr('Le coût d\'achat est estimé : ajoutez la recette pour un chiffre sûr.'),
          ].join(' '),
          style: TypeScale.small,
        ),
      ],
    );
  }
}

/// Ce que le propriétaire veut savoir en premier : combien il a gagné, comment gagner plus, ce qui rapporte.
class EarningsBoard extends StatelessWidget {
  const EarningsBoard({super.key, required this.month, required this.onOpen, this.joined = true});

  /// Mois du dernier jour de vente (« 2026-12 »).
  final String month;

  /// Ouvre une autre vue des analyses.
  final void Function(String view) onOpen;

  /// Rien entre le bandeau et ce bloc : le bleu nuit se prolonge.
  final bool joined;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    // Un bloc qui manque ne cache pas les autres
    Future<Json?> soft(Future<dynamic> f) async {
      try {
        return await f as Json?;
      } catch (_) {
        return null;
      }
    }

    return Loader<List<Json?>>(
      key: ValueKey('earnings_$month'),
      load: () => Future.wait([
        soft(api.get('/api/reports/profit', {'month': month})),
        soft(api.get('/api/reports/profit', {'month': shiftMonth(month, -1)})),
        soft(api.get('/api/analytics/decisions')),
      ]),
      builder: (context, data, reload) {
        final [now, before, decisions] = data;
        final ideas = ((decisions?['decisions'] as List?) ?? const []).cast<Json>();
        final gain = ideas.fold<int>(0, (t, d) => t + (d['gain'] as int));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (now != null) ..._gained(context, now, before),
            if (decisions != null) ...[
              DecisionsTile(title: tr('Comment gagner plus ?'), intro: gain > 0 ? tr('Ces idées peuvent rapporter environ {0} de plus par semaine :', [dtWhole(gain)]) : null, decisions: ideas, onOpen: (s) => openDecision(context, s)),
              const SizedBox(height: Space.m),
            ],
            if (now != null) ...[
              BentoPanel(
                title: tr('Quels produits rapportent le plus ?'),
                trailing: Text(tr('après charges'), style: TypeScale.small),
                child: ProfitRanking(report: now),
              ),
              const SizedBox(height: Space.m),
            ],
          ],
        );
      },
    );
  }

  List<Widget> _gained(BuildContext context, Json now, Json? before) {
    final m = now['month'] as Json;
    final result = m['result'] as int?;
    final projected = m['projectedResult'] as int?;
    final previous = (before?['month'] as Json?)?['result'] as int?;
    final days = (now['days'] as List).cast<Json>();
    final name = monthLabel(month).split(' ').first;
    final lost = result != null && result < 0;
    // Sans aucune recette, le coût des produits est inconnu : pas de gain inventé
    if (result == null) {
      return [
        NightHero(
          above: joined ? NightHero.gap(context) + Space.m : 0,
          child: NightFigure(
            label: tr('Ventes du mois'),
            money: m['revenueExclTax'] as int,
            note: trade.hasRecipes ? tr('Ajoutez les recettes de vos produits pour voir combien vous gagnez.') : tr('Suivez le stock de vos articles pour voir combien vous gagnez.'),
          ),
        ),
        const SizedBox(height: Space.m),
      ];
    }
    return [
      NightHero(
        above: joined ? NightHero.gap(context) + Space.m : 0,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NightFigure(
              label: lost ? tr('Il vous manque en {0}', [name]) : tr('Vous avez gagné en {0}', [name]),
              money: result.abs(),
              note: now['current'] == true ? tr('Après marchandises, salaires et charges déjà saisies.') : tr('Après marchandises, salaires et charges.'),
            ),
            if (days.length > 1) ...[
              const SizedBox(height: Space.m),
              TrendChart(
                onNight: true,
                values: [for (final d in days) (d['margin'] as int).toDouble()],
                compare: [for (final d in days) ((d['margin'] as int) - (d['afterCharges'] as int)).toDouble()],
                labels: [for (final d in days) ltr('${DateTime.parse(d['date'] as String).day}')],
                tips: [for (final d in days) date(d['date'] as String, weekday: true)],
                valueLabel: tr('Marge'),
                compareLabel: tr('Charges du jour'),
                format: dtShort,
                height: 150,
                semantics: tr('Quels jours gagnez-vous de l\'argent ?'),
              ),
              const SizedBox(height: Space.xs),
              Text(tr('Au-dessus du trait pointillé, la journée a payé ses charges.'), style: TypeScale.small.copyWith(color: NightFigure.soft)),
            ],
          ],
        ),
      ),
      const SizedBox(height: Space.s),
      BlueTiles(
        tiles: [
          if (projected != null) (icon: Symbols.flag_rounded, label: tr('Gain prévu en fin de mois'), value: dtWhole(projected), note: null, onTap: () => onOpen('profit')),
          (icon: Symbols.history_rounded, label: tr('Gain du mois dernier'), value: previous == null ? '–' : dtWhole(previous), note: null, onTap: () => onOpen('profit')),
        ],
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(onPressed: () => onOpen('profit'), icon: const Icon(Symbols.savings_rounded), label: Text(tr('Voir où part l\'argent'))),
      ),
      const SizedBox(height: Space.xs),
    ];
  }
}
