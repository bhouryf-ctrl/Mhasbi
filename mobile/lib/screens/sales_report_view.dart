import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// « Comparer et agir » : les pistes chiffrées pour vendre plus, puis la comparaison d'un jour, d'une semaine,
/// d'un mois ou d'une année avec la période d'avant, la moyenne des 4 précédentes ou une date choisie.
class SalesReportView extends StatefulWidget {
  const SalesReportView({super.key});

  @override
  State<SalesReportView> createState() => _SalesReportViewState();
}

class _SalesReportViewState extends State<SalesReportView> {
  String _period = 'day';
  String? _date;
  String _against = 'previous';
  String? _other;
  String _products = 'down';

  Map<String, String> get _query => {
    'period': _period,
    'date': ?_date,
    'against': _against,
    if (_against == 'date') 'other': ?_other,
  };

  String get _previousLabel => switch (_period) {
    'week' => tr('Semaine d\'avant'),
    'month' => tr('Mois d\'avant'),
    'year' => tr('Année d\'avant'),
    _ => tr('Même jour, semaine d\'avant'),
  };

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(tr('Pistes pour vendre plus')),
        Loader<Json>(
          load: () async => await api.get('/api/analytics/levers') as Json,
          builder: (context, data, reload) {
            final levers = (data['levers'] as List).cast<Json>();
            if (levers.isEmpty) return Notice(tr('Pas encore assez de ventes pour proposer des pistes.'), tone: Tone.info);
            return Column(children: [for (final l in levers) _lever(l)]);
          },
        ),
        SectionTitle(tr('Comparer')),
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'day', label: Text(tr('Jour'))),
                ButtonSegment(value: 'week', label: Text(tr('Semaine'))),
                ButtonSegment(value: 'month', label: Text(tr('Mois'))),
                ButtonSegment(value: 'year', label: Text(tr('Année'))),
              ],
              selected: {_period},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _period = s.first),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final d = await pickDate(context, _date);
                if (d != null) setState(() => _date = d);
              },
              icon: const Icon(Symbols.calendar_month_rounded),
              label: Text(_date == null ? tr('Dernier jour de vente') : date(_date, long: true)),
            ),
          ],
        ),
        const SizedBox(height: Space.xs),
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(tr('comparé à :'), style: TypeScale.small),
            FilterPill(label: _previousLabel, selected: _against == 'previous', onTap: () => setState(() => _against = 'previous')),
            FilterPill(label: tr('Moyenne des 4 précédents'), selected: _against == 'average', onTap: () => setState(() => _against = 'average')),
            FilterPill(
              label: _against == 'date' && _other != null ? date(_other, long: true) : tr('Une autre date…'),
              icon: Symbols.event_rounded,
              selected: _against == 'date',
              onTap: () async {
                final d = await pickDate(context, _other ?? _date);
                if (d != null) setState(() => [_other = d, _against = 'date']);
              },
            ),
          ],
        ),
        const SizedBox(height: Space.s),
        Loader<Json>(
          key: ValueKey(_query.toString()),
          load: () async => await api.get('/api/analytics/compare', _query) as Json,
          builder: (context, data, reload) => _comparison(data),
        ),
      ],
    );
  }

  Widget _lever(Json l) {
    final tone = switch (l['tone']) {
      'ok' => Tone.ok,
      'warn' => Tone.warn,
      _ => Tone.info,
    };
    final icon = switch (l['kind']) {
      'month' => Symbols.flag_rounded,
      'falling' => Symbols.trending_down_rounded,
      'rising' => Symbols.trending_up_rounded,
      'weekday' => Symbols.calendar_view_week_rounded,
      _ => Symbols.add_shopping_cart_rounded,
    };
    final items = ((l['items'] as List?) ?? const []).cast<Json>();
    final color = switch (tone) {
      Tone.ok => AppColors.ok,
      Tone.warn => AppColors.warn,
      _ => AppColors.accent,
    };
    return Card(
      margin: const EdgeInsets.only(bottom: Space.s),
      child: Padding(
        padding: const EdgeInsets.all(Space.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: color),
                const SizedBox(width: Space.s),
                Expanded(child: Text(l['title'] as String, style: TypeScale.h3)),
              ],
            ),
            const SizedBox(height: Space.xs),
            Text(l['text'] as String, style: TypeScale.body),
            if (items.isNotEmpty) ...[
              const SizedBox(height: Space.xs),
              for (final i in items)
                InfoRow(
                  label: i['name'] as String,
                  sub: tr('{0} vendus contre {1} les 4 semaines d\'avant', ['${i['quantityA']}', '${i['quantityB']}']),
                  value: dt(i['difference'] as int, sign: true),
                  valueColor: (i['difference'] as int) < 0 ? AppColors.danger : AppColors.ok,
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _comparison(Json data) {
    final a = data['a'] as Json;
    final b = data['b'] as Json;
    String pct(int x, int y) => y > 0 ? '${x >= y ? '+' : ''}${decimal((x - y) / y * 100)} %' : '—';
    Color tint(int x, int y) => x >= y ? AppColors.ok : AppColors.danger;
    final products = (data['products'] as List).cast<Json>();
    final shown = switch (_products) {
      'up' => products.where((p) => (p['difference'] as int) > 0).toList(),
      'down' => (products.where((p) => (p['difference'] as int) < 0).toList()),
      _ => products,
    };
    Widget tile(Widget w) => SizedBox(width: 260, child: w);
    final ra = a['revenue'] as int, rb = b['revenue'] as int;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: Space.s,
          runSpacing: Space.s,
          children: [
            tile(StatCard(label: a['label'] as String, value: dt(ra), note: tr('{0} par jour de vente', [dt(a['perDay'] as int)]))),
            tile(StatCard(label: b['label'] as String, value: dt(rb), note: tr('{0} par jour de vente', [dt(b['perDay'] as int)]))),
            tile(StatCard(label: tr('Écart'), value: dt(ra - rb, sign: true), note: pct(ra, rb), noteColor: tint(ra, rb))),
          ],
        ),
        const SizedBox(height: Space.s),
        RowsCard(
          children: [
            for (final (key, label) in [('food', tr('Cuisine')), ('drinks', tr('Boissons')), ('other', tr('Autres'))])
              if ((a[key] as int) + (b[key] as int) > 0)
                InfoRow(
                  label: label,
                  sub: tr('{0} contre {1}', [dt(a[key] as int), dt(b[key] as int)]) +
                      (key == 'other' ? '' : ' · ${tr('{0} % du chiffre contre {1} %', [decimal((a['${key}Share'] ?? 0) as num), decimal((b['${key}Share'] ?? 0) as num)])}'),
                  value: dt((a[key] as int) - (b[key] as int), sign: true),
                  valueSub: pct(a[key] as int, b[key] as int),
                  valueColor: tint(a[key] as int, b[key] as int),
                ),
          ],
        ),
        SectionTitle(tr('Par catégorie')),
        RowsCard(
          empty: tr('Aucune vente sur ces périodes.'),
          children: [
            for (final c in (data['categories'] as List).cast<Json>())
              InfoRow(
                label: c['name'] as String,
                sub: tr('{0} contre {1} · {2} vendus contre {3}', [dt(c['amountA'] as int), dt(c['amountB'] as int), '${c['quantityA']}', '${c['quantityB']}']),
                value: dt((c['amountA'] as int) - (c['amountB'] as int), sign: true),
                valueSub: pct(c['amountA'] as int, c['amountB'] as int),
                valueColor: tint(c['amountA'] as int, c['amountB'] as int),
              ),
          ],
        ),
        SectionTitle(tr('Produit par produit')),
        Wrap(
          spacing: Space.xs,
          children: [
            FilterPill(label: tr('En baisse'), icon: Symbols.trending_down_rounded, selected: _products == 'down', onTap: () => setState(() => _products = 'down')),
            FilterPill(label: tr('En hausse'), icon: Symbols.trending_up_rounded, selected: _products == 'up', onTap: () => setState(() => _products = 'up')),
            FilterPill(label: tr('Tous'), selected: _products == 'all', onTap: () => setState(() => _products = 'all')),
          ],
        ),
        const SizedBox(height: Space.xs),
        RowsCard(
          empty: tr('Rien à afficher.'),
          children: [
            for (final p in shown.take(40))
              InfoRow(
                label: p['name'] as String,
                sub: tr('{0} · {1} vendus contre {2}', [p['category'] as String, '${p['quantityA']}', '${p['quantityB']}']),
                value: dt(p['difference'] as int, sign: true),
                valueSub: tr('{0} contre {1}', [dt(p['amountA'] as int), dt(p['amountB'] as int)]),
                valueColor: tint(p['amountA'] as int, p['amountB'] as int),
              ),
          ],
        ),
        if (shown.length > 40) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text(tr('Les 40 plus gros écarts sont affichés.'), style: TypeScale.small)),
      ],
    );
  }
}
