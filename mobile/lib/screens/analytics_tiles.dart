import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';
import 'decision_board.dart';
import '../ui/trend.dart';

/// Vue d'ensemble des ventes, avec les mêmes tuiles et graphiques que l'accueil :
/// bandeau avec anneau, chiffres clés, courbe des 12 mois, carte des jours forts, meilleurs articles, anneau des catégories.
class SalesOverviewBoard extends StatelessWidget {
  const SalesOverviewBoard({super.key, required this.data, this.onOpen});

  final Json data;

  /// Ouvre une autre vue des analyses depuis le bloc « Pour décider ».
  final void Function(String view)? onOpen;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final s = data['summary'] as Json;
    final months = (data['months'] as List).cast<Json>();
    final trend = (s['trend'] as num?)?.toDouble();
    final weekdays = (data['weekdays'] as List).cast<Json>();
    final cats = (data['categories'] as List).cast<Json>();
    final articles = (data['articles'] as List).cast<Json>();
    final best = weekdays.reduce((a, b) => (a['average'] as int) >= (b['average'] as int) ? a : b);
    final mtd = s['monthToDate'] as int, previous = s['previousMonth'] as int;
    final up = articles.where((a) => a['status'] == 'up' && (a['monthToDate'] as int) >= (a['weighed'] == true ? 5000 : 5)).toList()
      ..sort((a, b) => ((b['trend'] as num?) ?? 0).compareTo((a['trend'] as num?) ?? 0));
    final down = articles.where((a) => a['status'] == 'down' && (a['previousMonthToDate'] as int) >= 10).toList()..sort((a, b) => ((a['trend'] as num?) ?? 0).compareTo((b['trend'] as num?) ?? 0));
    final monthName = trServer(months.last['label'] as String);
    final tone = trend == null || trend >= 0 ? p.success : p.danger;
    final sentence = [
      tr('{0} vendus du 1er au {1}', [dt(mtd), '${s['dayOfMonth']}']),
      if (trend != null) tr('{0} par rapport aux mêmes jours du mois dernier', [ltr('${trend >= 0 ? '+' : ''}${decimal(trend)} %')]),
      if (s['projection'] != null) tr('au rythme actuel, le mois finira vers {0}', [dtShort(s['projection'] as int)]),
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SpaceHero(
          title: tr('Ventes de {0}', [monthName]),
          sentence: '$sentence.',
          share: previous <= 0 ? null : ShareGauge(value: mtd / previous, label: tr('du mois dernier'), semantics: tr('{0} % du mois dernier déjà atteint', ['${(100 * mtd / previous).round()}'])),
        ),
        Bento(
          columns: bentoColumns(context),
          tiles: [
            (
              id: 'mtd',
              span: 3,
              child: HuedStat(index: 0, stat: BentoStat(
                icon: Symbols.payments_rounded,
                label: tr('Ce mois-ci'),
                value: dtShort(mtd),
                note: trend == null ? tr('Du 1er au {0}', ['${s['dayOfMonth']}']) : tr('{0} sur un mois', [ltr('${trend >= 0 ? '+' : ''}${decimal(trend)} %')]),
                noteColor: trend == null ? null : tone,
              )),
            ),
            (
              id: 'projection',
              span: 3,
              child: HuedStat(index: 1, stat: BentoStat(icon: Symbols.flag_rounded, label: tr('Fin de mois prévue'), value: dtShort((s['projection'] as int?) ?? 0), note: tr('Mois dernier : {0}', [dtShort(previous)]))),
            ),
            (
              id: 'average',
              span: 3,
              child: HuedStat(index: 2, stat: BentoStat(icon: Symbols.calendar_today_rounded, label: tr('Moyenne par jour'), value: dtShort(s['averageDay'] as int), note: tr('Sur {0} jours de vente', ['${s['openDays']}']))),
            ),
            (
              id: 'best',
              span: 3,
              child: HuedStat(index: 3, stat: BentoStat(icon: Symbols.star_rounded, label: tr('Meilleur jour'), value: capitalize(trServer(best['label'] as String)), note: tr('{0} en moyenne', [dtShort(best['average'] as int)]))),
            ),
            (id: 'months', span: 8, child: _MonthsTile(months: months)),
            (id: 'cats', span: 4, child: _CategoryTile(cats: cats)),
            (id: 'top', span: 4, child: _TopTile(articles: articles)),
            (id: 'weekdays', span: 4, child: _WeekdayTile(weekdays: weekdays, best: best)),
            (id: 'heat', span: 4, child: SalesHeatTile(days: (data['days'] as List? ?? const []).cast<Json>(), asOf: (data['asOf'] ?? data['date']) as String)),
            if (up.isNotEmpty) (id: 'up', span: 6, child: _MovesTile(title: tr('Qu\'est-ce qui se vend mieux ?'), icon: Trend.up, items: up.take(5).toList())),
            if (down.isNotEmpty) (id: 'down', span: 6, child: _MovesTile(title: tr('Qu\'est-ce qui se vend moins ?'), icon: Trend.down, items: down.take(5).toList())),
          ],
        ),
        const SizedBox(height: Space.m),
        InsightStrip(
          items: [
            if (trend != null)
              (trend >= 0 ? Trend.up : Trend.down, trend >= 0 ? tr('Les ventes montent de {0} % par rapport aux mêmes jours du mois dernier.', [decimal(trend.abs())]) : tr('Les ventes baissent de {0} % par rapport aux mêmes jours du mois dernier.', [decimal(trend.abs())])),
            (Symbols.star_rounded, tr('Le {0} est votre meilleur jour : {1} en moyenne.', [(best['label'] as String).toLowerCase(), dtShort(best['average'] as int)])),
            if (up.isNotEmpty) (Symbols.rocket_launch_rounded, tr('{0} progresse le plus : +{1} % ce mois-ci.', [up.first['name'], decimal((up.first['trend'] as num?) ?? 0, digits: 0)])),
            if (down.isNotEmpty) (Symbols.campaign_rounded, tr('{0} recule le plus : {1} % ce mois-ci.', [down.first['name'], decimal((down.first['trend'] as num?) ?? 0, digits: 0)])),
          ],
        ),
        if (onOpen != null) DecisionBoard(onOpen: onOpen!, asOf: (data['asOf'] ?? data['date']) as String),
      ],
    );
  }
}

String capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

class _MonthsTile extends StatelessWidget {
  const _MonthsTile({required this.months});

  final List<Json> months;

  @override
  Widget build(BuildContext context) {
    final values = [for (final m in months) (m['revenue'] as int).toDouble()];
    final last = months.length - 1;
    var top = 0;
    for (var i = 0; i < last; i++) {
      if (values[i] > values[top]) top = i;
    }
    final projection = months.last['projection'] as int?;
    return BentoPanel(
      title: tr('Vendez-vous plus qu\'avant ?'),
      icon: Symbols.show_chart_rounded,
      trailing: Text(tr('ventes par mois'), style: TypeScale.small),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TrendChart(
            values: values,
            compare: [for (var i = 0; i <= last; i++) i == last && projection != null ? projection.toDouble() : null],
            labels: [for (final m in months) trServer(m['label'] as String)],
            format: dtShort,
            valueLabel: tr('Vendu'),
            compareLabel: tr('Fin de mois prévue'),
            annotations: {if (values[top] > 0) top: tr('Record')},
            height: 200,
            semantics: tr('Chiffre d\'affaires par mois'),
          ),
          if (projection != null && last > 0 && values[last - 1] > 0)
            Verdict(
              projection >= values[last - 1]
                  ? tr('Au rythme actuel, le mois finira à {0} : {1} de plus que le mois dernier.', [dtShort(projection), dtShort(projection - values[last - 1])])
                  : tr('Au rythme actuel, le mois finira à {0} : {1} de moins que le mois dernier.', [dtShort(projection), dtShort(values[last - 1] - projection)]),
              good: projection >= values[last - 1],
            ),
        ],
      ),
    );
  }
}

/// Carte des jours forts : 7 jours × 5 semaines, comme sur l'accueil.
class SalesHeatTile extends StatelessWidget {
  const SalesHeatTile({super.key, required this.days, required this.asOf});

  final List<Json> days;
  final String asOf;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.parse(asOf);
    final byDate = {for (final d in days) d['date'] as String: (d['revenue'] as int).toDouble()};
    final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    final weeks = [for (var w = 4; w >= 0; w--) monday.subtract(Duration(days: 7 * w))];
    final values = [
      for (var wd = 0; wd < 7; wd++) [for (final w in weeks) w.add(Duration(days: wd)).isAfter(now) ? null : (byDate[isoDate(w.add(Duration(days: wd)))] ?? 0)],
    ];
    String? best;
    var bestAvg = 0.0;
    for (var wd = 0; wd < 7; wd++) {
      final vs = values[wd].whereType<double>().where((v) => v > 0).toList();
      if (vs.isEmpty) continue;
      final avg = vs.reduce((a, b) => a + b) / vs.length;
      if (avg > bestAvg) (bestAvg, best) = (avg, longDays()[wd]);
    }
    return BentoPanel(
      title: tr('Quelles semaines ont le mieux marché ?'),
      icon: Symbols.grid_view_rounded,
      trailing: Text(tr('5 semaines'), style: TypeScale.small),
      child: best == null
          ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Pas encore assez de jours'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HeatGrid(
                  rows: [for (final d in shortDays()) d.replaceAll('.', '')],
                  columns: [for (var w = 4; w >= 1; w--) ltr('S-$w'), tr('En cours')],
                  values: values,
                  highlight: (now.weekday - 1, 4),
                  format: dtShort,
                ),
                Verdict(tr('Plus la case est foncée, plus le jour a vendu. Le {0} ressort le plus.', [best.toLowerCase()])),
              ],
            ),
    );
  }
}

/// Barres proportionnelles, comme les « Meilleurs articles » de l'accueil.
class GaugeRow extends StatelessWidget {
  const GaugeRow({super.key, required this.rank, required this.name, required this.value, required this.ratio, this.sub, this.color, this.valueColor});

  final int rank;
  final String name;
  final String value;
  final double ratio;
  final String? sub;
  final Color? color;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(ltr('$rank'), style: TypeScale.h3.copyWith(color: p.inkSecondary)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TypeScale.plex(14, weight: FontWeight.w600),
                      ),
                    ),
                    Text(value, style: TypeScale.number.copyWith(fontSize: 13, color: valueColor)),
                  ],
                ),
                if (sub != null) Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TypeScale.small.copyWith(fontSize: 13)),
                const SizedBox(height: 4),
                ThresholdGauge(value: ratio.clamp(0, 1).toDouble(), height: 8, color: color ?? Charts.rank),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopTile extends StatelessWidget {
  const _TopTile({required this.articles});

  final List<Json> articles;

  @override
  Widget build(BuildContext context) {
    int month(Json a) => (a['amounts'] as List).isEmpty ? 0 : ((a['amounts'] as List).last as int);
    final top = [...articles.where((a) => month(a) > 0)]..sort((a, b) => month(b).compareTo(month(a)));
    final shown = top.take(5).toList();
    final max = shown.isEmpty ? 1 : math.max(1, month(shown.first));
    return BentoPanel(
      title: tr('Quels articles rapportent le plus ?'),
      icon: Symbols.local_cafe_rounded,
      trailing: Text(tr('ce mois-ci'), style: TypeScale.small),
      child: shown.isEmpty
          ? EmptyState(compact: true, art: EmptyArt.register, title: tr('Aucune vente ce mois-ci'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, a) in shown.indexed)
                  GaugeRow(rank: i + 1, name: a['name'] as String, value: dtShort(month(a)), ratio: month(a) / max, sub: tr('{0} vendus', [qtyOf(a, a['monthToDate'] as num)])),
                Verdict(tr('Ces {0} articles font {1} % des ventes du mois : ne les laissez jamais manquer.', [shown.length, (shown.fold<int>(0, (t, a) => t + month(a)) * 100 / math.max(1, top.fold<int>(0, (t, a) => t + month(a)))).round()])),
              ],
            ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.cats});

  final List<Json> cats;

  @override
  Widget build(BuildContext context) {
    final entries = [for (final c in cats) (trServer(c['name'] as String), (c['amounts'] as List).fold<int>(0, (t, v) => t + (v as int)))].where((e) => e.$2 > 0).toList()..sort((a, b) => b.$2.compareTo(a.$2));
    return CategoryShares(title: tr('D\'où viennent vos ventes ?'), trailing: tr('12 mois'), entries: entries);
  }
}

/// Anneau des catégories, comme sur l'accueil : les 5 premières, le reste en « Autres ».
class CategoryShares extends StatelessWidget {
  const CategoryShares({super.key, required this.title, required this.entries, this.trailing});

  final String title;
  final String? trailing;
  final List<(String, int)> entries;

  @override
  Widget build(BuildContext context) {
    final main = entries.take(5).toList();
    final rest = entries.skip(5).fold<int>(0, (s, e) => s + e.$2);
    final total = entries.fold<int>(0, (s, e) => s + e.$2);
    return BentoPanel(
      title: title,
      icon: Symbols.donut_large_rounded,
      trailing: trailing == null ? null : Text(trailing!, style: TypeScale.small),
      child: entries.isEmpty
          ? EmptyState(compact: true, art: EmptyArt.cup, title: tr('Pas encore de ventes à répartir'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DonutChart(
                  slices: [for (final (i, e) in main.indexed) Slice(e.$1, e.$2, Charts.series[i]), if (rest > 0) Slice(tr('Autres'), rest, Palette.current.data)],
                  center: amountShort(total),
                  centerLabel: currency,
                  format: dtShort,
                  semantics: title,
                ),
                if (total > 0 && entries.length > 1) Verdict(tr('Sur 100 DT vendus, {0} DT viennent de « {1} ».', [(main.first.$2 * 100 / total).round(), main.first.$1])),
              ],
            ),
    );
  }
}

class _WeekdayTile extends StatelessWidget {
  const _WeekdayTile({required this.weekdays, required this.best});

  final List<Json> weekdays;
  final Json best;

  @override
  Widget build(BuildContext context) => BentoPanel(
    title: tr('Quel jour vend le mieux ?'),
    icon: Symbols.bar_chart_rounded,
    trailing: Text(tr('moyenne sur 8 semaines'), style: TypeScale.small),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BarChart(
          values: [for (final w in weekdays) (w['average'] as int).toDouble()],
          labels: [for (final w in weekdays) shortDayOf(w['label'] as String)],
          highlight: weekdays.indexOf(best),
          format: dtShort,
          height: 196,
          color: Charts.green,
          semantics: tr('Ventes moyennes par jour de la semaine'),
        ),
        if (_low case final low? when low != best)
          Verdict(tr('Un {0} rapporte {1} de plus qu\'un {2}. Renforcez l\'équipe ce jour-là.', [(best['label'] as String).toLowerCase(), dtShort((best['average'] as int) - (low['average'] as int)), (low['label'] as String).toLowerCase()])),
      ],
    ),
  );

  /// Le jour ouvert le plus calme.
  Json? get _low {
    final open = weekdays.where((w) => (w['average'] as int) > 0).toList();
    return open.isEmpty ? null : open.reduce((a, b) => (a['average'] as int) <= (b['average'] as int) ? a : b);
  }
}

class _MovesTile extends StatelessWidget {
  const _MovesTile({required this.title, required this.icon, required this.items});

  final String title;
  final IconData icon;
  final List<Json> items;

  @override
  Widget build(BuildContext context) {
    final max = items.fold<double>(1, (m, a) => math.max(m, ((a['trend'] as num?) ?? 0).abs().toDouble()));
    return BentoPanel(
      title: title,
      icon: icon,
      trailing: Text(tr('mêmes jours du mois dernier'), style: TypeScale.small),
      child: Column(
        children: [
          for (final (i, a) in items.indexed)
            GaugeRow(
              rank: i + 1,
              name: a['name'] as String,
              value: ltr('${((a['trend'] as num?) ?? 0) >= 0 ? '+' : ''}${decimal((a['trend'] as num?) ?? 0, digits: 0)} %'),
              valueColor: ((a['trend'] as num?) ?? 0) >= 0 ? AppColors.ok : AppColors.danger,
              ratio: ((a['trend'] as num?) ?? 0).abs() / max,
              color: ((a['trend'] as num?) ?? 0) >= 0 ? Charts.green : Charts.pink,
              sub: tr('{0} vendus contre {1}', [qtyOf(a, a['monthToDate'] as num), qtyOf(a, a['previousMonthToDate'] as num)]),
            ),
        ],
      ),
    );
  }
}
