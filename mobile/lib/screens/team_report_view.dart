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
import '../ui/trend.dart';

/// Analyses, « Équipe et prévision » : produits et équipe pour 100 DT vendus, ventes par heure travaillée,
/// ventes attendues jour par jour et fiabilité de cette prévision.
class TeamReportView extends StatelessWidget {
  const TeamReportView({super.key});

  @override
  Widget build(BuildContext context) => Loader<Json>(load: () async => await SessionScope.api(context).get('/api/analytics/team') as Json, builder: (context, d, _) => _build(context, d));

  Widget _build(BuildContext context, Json d) {
    final p = Palette.current;
    final weeks = (d['weeks'] as List).cast<Json>();
    final forecast = (d['forecast'] as List).cast<Json>();
    final weekdays = (d['weekdays'] as List).cast<Json>();
    final accuracy = d['accuracy'] as Json;
    final past = (accuracy['days'] as List).cast<Json>();
    final missing = (d['missingSalaries'] as List).cast<String>();
    final limit = d['primeLimit'] as num;
    final seesPay = d['seesPay'] == true;

    // La marge : le propriétaire voit produits + équipe ; le gérant, les produits seulement
    final field = seesPay && weeks.any((w) => w['primePercent'] != null) ? 'primePercent' : 'materialPercent';
    final prime = field == 'primePercent';
    final costs = [for (final w in weeks) (w[field] as num?)?.toDouble()];
    final lastCost = weeks.lastWhere((w) => w[field] != null, orElse: () => const {})[field] as num?;
    final perHour = [for (final w in weeks) (w['salesPerHour'] as int?)?.toDouble()];
    final lastHour = weeks.lastWhere((w) => w['salesPerHour'] != null, orElse: () => const {})['salesPerHour'] as int?;
    final ranked = weekdays.where((w) => w['salesPerHour'] != null).toList()..sort((a, b) => (a['salesPerHour'] as int).compareTo(b['salesPerHour'] as int));
    final known = forecast.where((f) => f['revenue'] != null).toList();
    final next7 = forecast.take(7).fold<int>(0, (s, f) => s + (f['revenue'] as int? ?? 0));
    final best = known.isEmpty ? null : known.reduce((a, b) => (b['revenue'] as int) > (a['revenue'] as int) ? b : a);
    final error = accuracy['errorPercent'] as num?;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (missing.isNotEmpty) Notice(tr('Salaire à saisir pour un coût juste : {0}', [missing.join(', ')]), tone: Tone.info, icon: Symbols.payments_rounded),
        KpiStrip(
          items: [
            Kpi(
              label: prime ? tr('Produits et équipe') : tr('Coût des produits'),
              value: lastCost == null ? '–' : percent(lastCost),
              icon: Symbols.pie_chart_rounded,
              tone: lastCost == null || !prime ? PillTone.neutral : (lastCost > limit ? PillTone.warning : PillTone.success),
              note: prime ? tr('des ventes hors taxe ; repère : moins de {0}', [percent(limit)]) : tr('des ventes hors taxe'),
            ),
            Kpi(label: tr('Ventes par heure travaillée'), money: lastHour, value: lastHour == null ? '–' : null, icon: Symbols.schedule_rounded, note: tr('dernière semaine complète')),
            Kpi(
              label: tr('Ventes prévues · 7 jours'),
              money: known.isEmpty ? null : next7,
              value: known.isEmpty ? '–' : null,
              icon: Trend.up,
              note: error == null ? tr('d\'après les mêmes jours passés') : tr('écart moyen constaté : {0}', [percent(error)]),
            ),
          ],
        ),
        ResponsiveGrid(
          phone: 1,
          tablet: 1,
          desktop: 2,
          children: [
            _tile(
              prime ? tr('Que coûtent vos produits et votre équipe ?') : tr('Que coûtent vos produits ?'),
              lastCost == null
                  ? (trade.hasRecipes ? tr('Il faut des recettes et un planning pour ce calcul.') : tr('Il faut un stock suivi et un planning pour ce calcul.'))
                  : prime && lastCost > limit
                  ? tr('Au-dessus du repère : revoyez les heures des jours calmes ou le prix des articles les plus chers à produire.')
                  : prime
                  ? tr('Sur 100 DT vendus hors taxe, il reste {0} DT pour le loyer, les charges et vous.', [(100 - lastCost).round()])
                  : tr('Part des ventes qui part en marchandises.'),
              costs.whereType<double>().length < 2
                  ? null
                  : TrendChart(
                      values: costs,
                      compare: prime ? [for (final _ in weeks) limit.toDouble()] : null,
                      compareLabel: prime ? tr('Repère') : null,
                      valueLabel: prime ? tr('Produits et équipe') : tr('Produits'),
                      labels: [for (final w in weeks) date(w['weekStart'] as String)],
                      tips: [
                        for (final w in weeks)
                          [
                            tr('Semaine du {0}', [date(w['weekStart'] as String)]),
                            if (w['materialPercent'] != null) tr('produits {0}', [percent(w['materialPercent'] as num)]),
                            if (w['staffPercent'] != null) tr('équipe {0}', [percent(w['staffPercent'] as num)]),
                          ].join(' · '),
                      ],
                      format: (v) => percent(v),
                      color: prime && (lastCost ?? 0) > limit ? p.warning : null,
                    ),
              good: lastCost == null || !prime ? null : lastCost <= limit,
            ),
            _tile(
              tr('Quel jour l\'équipe vend-elle le plus ?'),
              ranked.length < 2
                  ? tr('Il faut un planning et des ventes sur les mêmes jours.')
                  : tr('Le {0} est votre jour le plus creux ({1} par heure), le {2} le plus fort ({3}).', [
                      _day(ranked.first['weekday'] as int),
                      dt(ranked.first['salesPerHour'] as int),
                      _day(ranked.last['weekday'] as int),
                      dt(ranked.last['salesPerHour'] as int),
                    ]),
              ranked.length < 2
                  ? null
                  : BarChart(
                      values: [for (final w in weekdays) (w['salesPerHour'] as int? ?? 0).toDouble()],
                      labels: [for (final w in weekdays) shortDay(w['weekday'] as int)],
                      highlight: weekdays.indexWhere((w) => w['weekday'] == ranked.first['weekday']),
                      semantics: tr('Ventes par heure travaillée, jour par jour.'),
                    ),
              extra: perHour.whereType<double>().length < 2 ? null : _trend(perHour, p),
            ),
            _tile(
              tr('Combien allez-vous vendre ?'),
              best == null
                  ? tr('Pas encore assez de ventes passées pour prévoir.')
                  : tr('Jour le plus fort : {0}, environ {1}. Prévoyez l\'équipe et le stock.', [date(best['date'] as String, weekday: true), dt(best['revenue'] as int)]),
              best == null
                  ? null
                  : BarChart(
                      values: [for (final f in forecast) (f['revenue'] as int? ?? 0).toDouble()],
                      labels: [for (final f in forecast) DateTime.parse(f['date'] as String).day.toString()],
                      tips: [for (final f in forecast) date(f['date'] as String, weekday: true)],
                      highlight: forecast.indexOf(best),
                      semantics: tr('Ventes attendues sur 14 jours.'),
                    ),
            ),
            _tile(
              tr('Peut-on se fier à la prévision ?'),
              error == null
                  ? tr('Il faut au moins 5 jours de ventes à comparer.')
                  : error <= 15
                  ? tr('Prévision fiable : {0} d\'écart en moyenne.', [percent(error)])
                  : tr('Prévision à prendre avec prudence : {0} d\'écart en moyenne.', [percent(error)]),
              past.length < 2
                  ? null
                  : TrendChart(
                      values: [for (final x in past) (x['actual'] as int).toDouble()],
                      compare: [for (final x in past) (x['expected'] as int).toDouble()],
                      valueLabel: tr('Vendu'),
                      compareLabel: tr('Prévu'),
                      labels: [for (final x in past) date(x['date'] as String)],
                      tips: [for (final x in past) date(x['date'] as String, weekday: true)],
                    ),
              good: error == null ? null : error <= 15,
            ),
          ],
        ),
      ],
    );
  }

  Widget _trend(List<double?> v, Palette p) {
    final k = v.whereType<double>().toList();
    final change = k.first <= 0 ? 0.0 : (k.last - k.first) / k.first * 100;
    return Text(
      change.abs() < 3
          ? tr('Stable depuis {0} semaines.', [k.length])
          : change > 0
          ? tr('En hausse de {0} en {1} semaines.', [percent(change), k.length])
          : tr('En baisse de {0} en {1} semaines.', [percent(-change), k.length]),
      style: TypeScale.small.copyWith(color: change <= -3 ? p.dangerInk : (change >= 3 ? p.successInk : null)),
    );
  }

  static String _day(int n) => [tr('lundi'), tr('mardi'), tr('mercredi'), tr('jeudi'), tr('vendredi'), tr('samedi'), tr('dimanche')][n - 1];

  Widget _tile(String title, String text, Widget? chart, {Widget? extra, bool? good}) => BentoPanel(
    title: title,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Hauteur fixe : la grille mesure ses cases avant de dessiner les courbes
        if (chart != null)
          SizedBox(
            height: 184,
            child: Align(alignment: Alignment.bottomCenter, child: chart),
          ),
        Verdict(text, good: good),
        if (extra != null) ...[const SizedBox(height: Space.xs), extra],
      ],
    ),
  );
}
