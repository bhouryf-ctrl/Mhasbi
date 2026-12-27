import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';
import 'analytics_tiles.dart';
import '../ui/trend.dart';

/// « Pour décider » : le résumé en graphiques de ce qu'il faut faire maintenant, tiré des pistes,
/// de la comparaison avec la semaine d'avant et des saisons. Chaque tuile ouvre l'analyse détaillée.
class DecisionBoard extends StatelessWidget {
  const DecisionBoard({super.key, required this.onOpen, required this.asOf});

  /// Dernier jour de vente connu.
  final String asOf;

  /// La journée en cours n'est pas finie : on compare jusqu'à la veille, sinon la semaine paraît toujours en baisse.
  static String? finishedDay(String? asOf) {
    final now = DateTime.now();
    return asOf == isoDate(now) ? isoDate(DateTime(now.year, now.month, now.day - 1)) : null;
  }

  /// Ouvre une vue des analyses : 'report' (comparer et agir) ou 'types' (types et saisons).
  final void Function(String view) onOpen;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<List<Json>>(
      load: () async => [
        for (final r in await Future.wait([
          api.get('/api/analytics/levers'),
          api.get('/api/analytics/compare', {'period': 'week', 'date': ?finishedDay(asOf)}),
          api.get('/api/analytics/seasons'),
        ]))
          r as Json,
      ],
      builder: (context, d, reload) => _board(context, d[0], d[1], d[2]),
    );
  }

  Widget _more(String view, String label) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(onPressed: () => onOpen(view), icon: const Icon(Symbols.arrow_forward_rounded, size: 18), label: Text(label)),
  );

  Widget _board(BuildContext context, Json levers, Json week, Json seasons) {
    final p = Palette.current;
    final list = (levers['levers'] as List).cast<Json>();
    Json? lever(String kind) => list.where((l) => l['kind'] == kind).firstOrNull;
    final tiles = <BentoTile>[];

    // 1. Objectif du mois
    final month = lever('month');
    if (month != null) {
      final f = month['figures'] as Json;
      final ratio = (f['monthToDate'] as int) / math.max(1, f['goal'] as int);
      final projected = (f['projection'] as int?) ?? 0;
      final reached = projected >= (f['goal'] as int);
      tiles.add((
        id: 'goal',
        span: 4,
        child: BentoPanel(
          title: tr('Objectif du mois'),
          icon: Symbols.flag_rounded,
          trailing: Text(dtShort(f['goal'] as int), style: TypeScale.small),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 110,
                    child: ShareGauge(value: ratio, color: reached ? Charts.good : Charts.main, semantics: tr('{0} % de l\'objectif du mois', ['${(ratio * 100).round()}'])),
                  ),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Vendre {0} par jour', [dtShort(f['neededPerDay'] as int)]), style: TypeScale.bricolage(18, weight: 700).copyWith(color: p.accentInk)),
                        Text(tr('pendant les {0} jours qui restent', ['${f['remainingDays']}']), style: TypeScale.small),
                        const SizedBox(height: 4),
                        Text(
                          reached ? tr('Au rythme actuel : objectif atteint') : tr('Au rythme actuel : {0}', [dtShort(projected)]),
                          style: TypeScale.small.copyWith(color: reached ? AppColors.ok : AppColors.danger, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              _more('report', tr('Comparaisons et conseils')),
            ],
          ),
        ),
      ));
    }

    // 2. Cette semaine contre la semaine d'avant
    final a = week['a'] as Json, b = week['b'] as Json;
    final ra = a['revenue'] as int, rb = b['revenue'] as int;
    final series = week['series'] as Json?;
    final before = DateTime.parse(asOf).difference(DateTime.parse(a['to'] as String)).inDays > 0 && DateTime.parse(asOf).weekday == DateTime.monday;
    final days = DateTime.parse(a['to'] as String).difference(DateTime.parse(a['from'] as String)).inDays + 1;
    tiles.add((
      id: 'week',
      span: 4,
      child: BentoPanel(
        title: before ? tr('La semaine dernière a-t-elle mieux marché ?') : tr('Cette semaine marche-t-elle mieux ?'),
        icon: ra >= rb ? Trend.up : Trend.down,
        trailing: Text(
          rb > 0 ? ltr('${ra >= rb ? '+' : ''}${decimal((ra - rb) / rb * 100)} %') : '—',
          style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: ra >= rb ? AppColors.ok : AppColors.danger),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Même période des deux côtés (les mêmes jours de la semaine), dite en clair
            Text(tr('{0} contre {1} la semaine d\'avant, sur les mêmes {2} jours finis', [dtShort(ra), dtShort(rb), days]), style: TypeScale.small),
            if ((a['toVerify'] as int? ?? 0) > 0) Text(tr('dont {0} à vérifier, pas encore compté sur l\'Accueil', [dtShort(a['toVerify'] as int)]), style: TypeScale.small),
            if (series != null)
              TrendChart(
                values: [for (var i = 0; i < 7; i++) i < days && i < (series['a'] as List).length ? ((series['a'] as List)[i] as int).toDouble() : null],
                compare: [for (var i = 0; i < 7; i++) i < days && i < (series['b'] as List).length ? ((series['b'] as List)[i] as int).toDouble() : null],
                labels: [for (final d in shortDays()) d.replaceAll('.', '')],
                format: dtShort,
                valueLabel: tr('Cette semaine'),
                compareLabel: tr('Semaine d\'avant'),
                height: 110,
                semantics: tr('Cette semaine comparée à la semaine d\'avant'),
              ),
            _more('report', tr('Comparer les jours')),
          ],
        ),
      ),
    ));

    // 3. Produits à relancer
    final falling = lever('falling');
    if (falling != null) {
      final items = ((falling['items'] as List?) ?? const []).cast<Json>().take(3).toList();
      final max = items.fold<int>(1, (m, i) => math.max(m, (i['difference'] as int).abs()));
      tiles.add((
        id: 'falling',
        span: 4,
        child: BentoPanel(
          title: tr('Quels produits relancer ?'),
          icon: Symbols.campaign_rounded,
          trailing: Text(dtShort(falling['impact'] as int), style: TypeScale.small.copyWith(color: AppColors.danger)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (k, i) in items.indexed)
                GaugeRow(
                  rank: k + 1,
                  name: i['name'] as String,
                  value: dtShort(i['difference'] as int),
                  valueColor: AppColors.danger,
                  ratio: (i['difference'] as int).abs() / max,
                  color: Charts.pink,
                  sub: tr('{0} vendus contre {1}', ['${i['quantityA']}', '${i['quantityB']}']),
                ),
              _more('report', tr('Voir les pistes')),
            ],
          ),
        ),
      ));
    }

    // 4. Jour à renforcer
    final weekday = lever('weekday');
    if (weekday != null) {
      final ds = ((weekday['weekdays'] as List?) ?? const []).cast<Json>()..sort((x, y) => (x['day'] as int).compareTo(y['day'] as int));
      var low = 0;
      for (var i = 1; i < ds.length; i++) {
        if ((ds[i]['average'] as int) < (ds[low]['average'] as int)) low = i;
      }
      tiles.add((
        id: 'weekday',
        span: 4,
        child: BentoPanel(
          title: tr('Jour à renforcer : {0}', [ds.isEmpty ? '' : trServer(ds[low]['label'] as String)]),
          icon: Symbols.calendar_view_week_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BentoPositive(
                icon: Symbols.calendar_view_week_rounded,
                title: tr('+{0} par mois', [dtShort(weekday['impact'] as int)]),
                text: tr('si ce jour vendait comme la moyenne : {0} aujourd\'hui', [dtShort(ds.isEmpty ? 0 : ds[low]['average'] as int)]),
              ),
              Text(tr('Formule du midi, soirée à thème ou offre partenaire ce jour-là.'), style: TypeScale.small),
              _more('report', tr('Voir les pistes')),
            ],
          ),
        ),
      ));
    }

    // 5. Stock de la saison qui vient
    final m = DateTime.parse(seasons['to'] as String).month;
    final summerSoon = m >= 3 && m <= 8;
    final soon = ((seasons[summerSoon ? 'summer' : 'winter'] as List?) ?? const []).cast<Json>().take(4).toList();
    if (soon.isNotEmpty) {
      final key = summerSoon ? 'summer' : 'winter', other = summerSoon ? 'winter' : 'summer';
      final max = soon.fold<double>(1, (x, i) => math.max(x, ((i[key] ?? 0) as num).toDouble()));
      tiles.add((
        id: 'season',
        span: 4,
        child: BentoPanel(
          title: summerSoon ? tr('Stock : préparer l\'été') : tr('Stock : la saison d\'hiver'),
          icon: summerSoon ? Symbols.sunny_rounded : Symbols.ac_unit_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(summerSoon ? tr('Ces produits se vendent bien plus l\'été :') : tr('Ces produits se vendent bien plus l\'hiver :'), style: TypeScale.small),
              for (final (k, i) in soon.indexed)
                GaugeRow(
                  rank: k + 1,
                  name: i['name'] as String,
                  value: i['ratio'] == null ? tr('saison seulement') : '×${decimal(i['ratio'] as num, digits: 1)}',
                  ratio: ((i[key] ?? 0) as num) / max,
                  color: summerSoon ? Charts.orange : Charts.blue,
                  sub: tr('{0} par jour contre {1}', [decimal((i[key] ?? 0) as num, digits: 1), decimal((i[other] ?? 0) as num, digits: 1)]),
                ),
              _more('types', tr('Types et saisons')),
            ],
          ),
        ),
      ));
    }

    // 6. Vendre plus à chaque table
    final basket = lever('basket');
    if (basket != null) {
      final families = (seasons['families'] as List).cast<Json>();
      int share(String name) => ((families.where((f) => f['name'] == name).firstOrNull?['amount']) ?? 0) as int;
      tiles.add((
        id: 'basket',
        span: 4,
        child: BentoPanel(
          title: tr('Vendre plus à chaque client'),
          icon: Symbols.add_shopping_cart_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BentoPositive(icon: Symbols.add_shopping_cart_rounded, title: tr('+{0} par mois', [dtShort(basket['impact'] as int)]), text: trServer(basket['title'] as String)),
              if (trade.splitsByFamily) ...[
              const SizedBox(height: Space.s),
              Text(tr('Part de chaque famille (12 mois)'), style: TypeScale.small),
              const SizedBox(height: 4),
              SegmentBar(
                slices: [
                  Slice(trade['food'], share('Cuisine'), Charts.series[0]),
                  Slice(tr('Boissons'), share('Boissons'), Charts.series[1 % Charts.series.length]),
                  if (share('Autres') > 0) Slice(tr('Autres'), share('Autres'), p.borderStrong),
                ],
              ),
              ],
              _more('types', tr('Voir par type')),
            ],
          ),
        ),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(tr('Que faire maintenant ?')),
        Bento(columns: bentoColumns(context), tiles: tiles),
      ],
    );
  }
}
