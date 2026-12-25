import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';
import '../ui/trend.dart';

/// Argent disponible prévu à 30 et 60 jours : courbe, point bas, et d'où viennent les entrées et les sorties.
class CashForecastCard extends StatefulWidget {
  const CashForecastCard({super.key});

  @override
  State<CashForecastCard> createState() => _CashForecastCardState();
}

class _CashForecastCardState extends State<CashForecastCard> {
  bool _sixty = false;

  static Map<String, (String, IconData)> get _kinds => {
    'sales': (tr('Ventes prévues'), Symbols.point_of_sale_rounded),
    'fees': (tr('Commission sur les cartes'), Symbols.credit_card_rounded),
    'purchases': (tr('Achats de marchandises'), Symbols.shopping_cart_rounded),
    'due': (tr('Factures et charges déjà notées'), Symbols.receipt_long_rounded),
    'recurring': (tr('Charges de chaque mois'), Symbols.event_repeat_rounded),
    'salaries': (tr('Salaires'), Symbols.badge_rounded),
    'social': (tr('CNSS (estimation)'), Symbols.account_balance_rounded),
    'other': (tr('Autres dépenses, au rythme habituel'), Symbols.payments_rounded),
  };

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<Json>(load: () async => await api.get('/api/treasury/forecast') as Json, builder: (context, f, _) => _content(context, f));
  }

  Widget _content(BuildContext context, Json f) {
    final p = Palette.current;
    final curve = (f['curve'] as List).cast<Json>();
    final shown = _sixty ? curve : curve.take(31).toList();
    final totals = f[_sixty ? 'totals60' : 'totals30'];
    final map = totals is Json ? totals : const <String, dynamic>{};
    final low = shown.reduce((a, b) => (b['balance'] as int) < (a['balance'] as int) ? b : a);
    final negative = shown.where((d) => (d['balance'] as int) < 0).firstOrNull;
    final end = shown.last['balance'] as int;
    final unknown = f['unknownDays'] as int;
    final noSales = (map['sales'] as int? ?? 0) == 0;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Space.s,
            runSpacing: Space.xs,
            children: [
              Text(_sixty ? tr('Dans 60 jours : {0}', [dt(end)]) : tr('Dans 30 jours : {0}', [dt(end)]), style: TypeScale.h2.copyWith(color: end < 0 ? p.dangerInk : null)),
              Wrap(
                spacing: Space.xs,
                children: [
                  FilterPill(label: tr('30 jours'), selected: !_sixty, onTap: () => setState(() => _sixty = false)),
                  FilterPill(label: tr('60 jours'), selected: _sixty, onTap: () => setState(() => _sixty = true)),
                ],
              ),
            ],
          ),
          const SizedBox(height: Space.xs),
          if (negative != null)
            Notice(
              tr('L\'argent pourrait manquer à partir du {0}. Décalez un paiement ou réduisez les achats avant cette date.', [date(negative['date'] as String, long: true)]),
              tone: Tone.danger,
              icon: Trend.down,
            )
          else
            Text(tr('Au plus bas : {0} le {1}', [dt(low['balance'] as int), date(low['date'] as String, long: true)]), style: TypeScale.small),
          const SizedBox(height: Space.s),
          TrendChart(
            values: [for (final d in shown) (d['balance'] as int).toDouble()],
            labels: [for (final d in shown) date(d['date'] as String)],
            tips: [for (final d in shown) date(d['date'] as String, weekday: true)],
            labelEvery: _sixty ? 12 : 6,
            valueLabel: tr('Argent disponible'),
            annotations: {0: tr('Aujourd\'hui')},
            height: 170,
            color: negative != null ? p.danger : null,
            semantics: tr('Trésorerie prévisionnelle : de {0} aujourd\'hui à {1}.', [dt(f['start'] as int), dt(end)]),
          ),
          const SizedBox(height: Space.s),
          for (final e in _kinds.entries)
            if ((map[e.key] as int? ?? 0) != 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Icon(e.value.$2, size: 18, color: p.inkMuted),
                    const SizedBox(width: Space.s),
                    Expanded(child: Text(e.value.$1, style: TypeScale.plex(14))),
                    Text(
                      dt(map[e.key] as int, sign: true),
                      style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: (map[e.key] as int) > 0 ? p.successInk : null),
                    ),
                  ],
                ),
              ),
          const SizedBox(height: Space.xs),
          if (noSales)
            Notice(tr('Pas encore assez de ventes pour prévoir : seules les sorties sont comptées.'), tone: Tone.info, icon: Symbols.info_rounded)
          else if (unknown > 0)
            Notice(tr('{0} jour(s) sans passé comparable (Ramadan, par exemple) : comptés comme un jour moyen.', [unknown]), tone: Tone.info, icon: Symbols.info_rounded),
          Text(tr('Estimation. TVA et impôts pas encore notés dans les dépenses ne sont pas comptés.'), style: TypeScale.small),
        ],
      ),
    );
  }
}
