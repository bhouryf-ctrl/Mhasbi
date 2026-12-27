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
    final known = all.where((x) => ((x['margin'] as int?) ?? 0) > 0).toList();
    if (known.isEmpty) return Text(tr('Aucune marge à montrer pour ce mois.'), style: TypeScale.body);
    final top = known.take(5).toList();
    final margin = known.fold<int>(0, (t, x) => t + (x['margin'] as int));
    final share = (top.fold<int>(0, (t, x) => t + (x['margin'] as int)) * 100 / margin).round();
    // Le plus vendu n'est pas toujours celui qui rapporte le plus
    final pieces = known.where((x) => x['soldByWeight'] != true).toList()..sort((a, b) => (b['quantity'] as int).compareTo(a['quantity'] as int));
    final rank = pieces.isEmpty ? 0 : known.indexOf(pieces.first) + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final x in top) _line(x, top.first['margin'] as int),
        if (known.length > top.length)
          Verdict(rank > top.length ? tr('{0} est le produit le plus vendu, mais seulement le n° {1} pour ce qu\'il rapporte.', [pieces.first['name'], rank]) : tr('Ces {0} articles apportent {1} % de votre marge.', [top.length, share])),
        const SizedBox(height: Space.xxs),
        Text(tr('Marge : prix de vente hors TVA moins le coût du produit.'), style: TypeScale.small),
      ],
    );
  }

  static Widget _line(Json x, int best) {
    final margin = x['margin'] as int;
    final perSale = x['marginPerSale'] as int?;
    final rate = x['marginRate'] as num?;
    final strong = TypeScale.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(x['name'] as String, style: TypeScale.body)),
              const SizedBox(width: Space.s),
              Text(dtWhole(margin), style: strong),
            ],
          ),
          const SizedBox(height: 4),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(
              widthFactor: (margin / best).clamp(0.01, 1.0),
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
              if (rate != null) tr('marge {0} %', [decimal(rate, digits: 0)]),
              if (x['estimated'] == true) tr('estimée'),
            ].join(' · '),
            style: TypeScale.small,
          ),
        ],
      ),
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
              DecisionsTile(
                title: tr('Comment gagner plus ?'),
                intro: gain > 0 ? tr('Ces idées peuvent rapporter environ {0} de plus par semaine :', [dtWhole(gain)]) : null,
                decisions: ideas,
                onOpen: (s) => openDecision(context, s),
              ),
              const SizedBox(height: Space.m),
            ],
            if (now != null) ...[
              BentoPanel(
                title: tr('Quels produits rapportent le plus ?'),
                trailing: Text(tr('marge du mois'), style: TypeScale.small),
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
