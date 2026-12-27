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
import 'decision_board.dart';
import '../ui/trend.dart';

/// « Comparer et agir » : les pistes chiffrées pour vendre plus, puis la comparaison d'un jour, d'une semaine,
/// d'un mois ou d'une année avec la période d'avant, la moyenne des 4 précédentes ou une date choisie.
class SalesReportView extends StatefulWidget {
  const SalesReportView({super.key, this.asOf});

  /// Dernier jour de vente connu.
  final String? asOf;

  @override
  State<SalesReportView> createState() => _SalesReportViewState();
}

class _SalesReportViewState extends State<SalesReportView> {
  String _period = 'day';
  String? _date;
  String _against = 'previous';
  String? _other;
  String _products = 'down';
  bool _all = false;

  Map<String, String> get _query => {'period': _period, 'date': ?(_date ?? _finished), 'against': _against, if (_against == 'date') 'other': ?_other};

  /// Sans date choisie : la veille si la journée est en cours, sinon le dernier jour de vente.
  String? get _finished => DecisionBoard.finishedDay(widget.asOf);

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
        SectionTitle(tr('Avez-vous mieux vendu ?')),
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
              label: Text(_date == null ? (_finished == null ? tr('Dernier jour de vente') : tr('Jusqu\'à hier')) : date(_date, long: true)),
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
        Loader<Json>(key: ValueKey(_query.toString()), load: () async => await api.get('/api/analytics/compare', _query) as Json, builder: (context, data, reload) => _comparison(data)),
        SectionTitle(tr('Comment vendre plus ?')),
        Loader<Json>(
          load: () async => await api.get('/api/analytics/levers') as Json,
          builder: (context, data, reload) {
            // Deux par deux, les plus hautes ensemble
            const order = ['month', 'weekday', 'falling', 'rising'];
            int rank(Json l) => order.contains(l['kind']) ? order.indexOf(l['kind'] as String) : order.length;
            final levers = (data['levers'] as List).cast<Json>()..sort((a, b) => rank(a).compareTo(rank(b)));
            if (levers.isEmpty) return Notice(tr('Pas encore assez de ventes pour proposer des pistes.'), tone: Tone.info);
            return Bento(columns: bentoColumns(context), tiles: [for (final (i, l) in levers.indexed) (id: 'lever$i', span: i == levers.length - 1 && levers.length.isOdd ? 12 : 6, child: _lever(l))]);
          },
        ),
      ],
    );
  }

  Widget _lever(Json l) {
    final p = Palette.current;
    final color = switch (l['tone']) {
      'ok' => Charts.green,
      'warn' => Charts.pink,
      _ => p.accent,
    };
    final icon = switch (l['kind']) {
      'month' => Symbols.flag_rounded,
      'falling' => Trend.down,
      'rising' => Trend.up,
      'weekday' => Symbols.calendar_view_week_rounded,
      _ => Symbols.add_shopping_cart_rounded,
    };
    final text = Text(trServer(l['text'] as String), style: TypeScale.small.copyWith(fontSize: 13.5));
    final Widget body = switch (l['kind']) {
      'month' => () {
        final f = l['figures'] as Json;
        final goal = math.max(1, f['goal'] as int);
        final ratio = (f['monthToDate'] as int) / goal;
        return Row(
          children: [
            SizedBox(
              width: 120,
              child: ShareGauge(value: ratio, label: tr('de l\'objectif'), semantics: tr('{0} % de l\'objectif du mois', ['${(ratio * 100).round()}'])),
            ),
            const SizedBox(width: Space.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('{0} par jour à vendre', [dtShort(f['neededPerDay'] as int)]), style: TypeScale.bricolage(20, weight: 700).copyWith(color: p.accentInk)),
                  Text(tr('pendant les {0} jours qui restent', ['${f['remainingDays']}']), style: TypeScale.small),
                  const SizedBox(height: Space.xs),
                  text,
                ],
              ),
            ),
          ],
        );
      }(),
      'falling' || 'rising' => () {
        final items = ((l['items'] as List?) ?? const []).cast<Json>();
        final max = items.fold<int>(1, (m, i) => math.max(m, (i['difference'] as int).abs()));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            text,
            const SizedBox(height: Space.xs),
            for (final (k, i) in items.indexed)
              GaugeRow(
                rank: k + 1,
                name: i['name'] as String,
                value: dt(i['difference'] as int, sign: true),
                valueColor: (i['difference'] as int) < 0 ? AppColors.danger : AppColors.ok,
                ratio: (i['difference'] as int).abs() / max,
                color: color,
                sub: tr('{0} vendus contre {1} les 4 semaines d\'avant', ['${i['quantityA']}', '${i['quantityB']}']),
              ),
          ],
        );
      }(),
      'weekday' => () {
        final days = ((l['weekdays'] as List?) ?? const []).cast<Json>()..sort((a, b) => (a['day'] as int).compareTo(b['day'] as int));
        var low = 0;
        for (var i = 1; i < days.length; i++) {
          if ((days[i]['average'] as int) < (days[low]['average'] as int)) low = i;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BarChart(
              values: [for (final d in days) (d['average'] as int).toDouble()],
              labels: [for (final d in days) shortDayOf(d['label'] as String)],
              highlight: low,
              format: dtShort,
              height: 150,
              semantics: tr('Moyenne de chaque jour de la semaine'),
            ),
            const SizedBox(height: Space.xs),
            text,
          ],
        );
      }(),
      _ => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BentoPositive(icon: Symbols.add_shopping_cart_rounded, title: tr('+{0} par mois', [dtShort(l['impact'] as int)]), text: tr('si l\'équipe propose systématiquement')),
          const SizedBox(height: Space.s),
          text,
        ],
      ),
    };
    return BentoPanel(title: trServer(l['title'] as String), icon: icon, child: body);
  }

  static const _shortMonths = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];

  Widget _comparison(Json data) {
    final p = Palette.current;
    final a = data['a'] as Json;
    final b = data['b'] as Json;
    String pct(int x, int y) => y > 0 ? '${x >= y ? '+' : ''}${decimal((x - y) / y * 100)} %' : '—';
    Color tint(int x, int y) => x >= y ? AppColors.ok : AppColors.danger;
    final ra = a['revenue'] as int, rb = b['revenue'] as int;
    final series = data['series'] as Json?;
    final categories = (data['categories'] as List).cast<Json>();
    final products = (data['products'] as List).cast<Json>();
    final shown = switch (_products) {
      'up' => products.where((p) => (p['difference'] as int) > 0).toList(),
      'down' => products.where((p) => (p['difference'] as int) < 0).toList(),
      _ => products,
    };
    final colors = Charts.series;

    Widget trendTile() {
      final from = DateTime.parse(a['from'] as String), to = DateTime.parse(a['to'] as String);
      final byMonth = series!['unit'] == 'month';
      final len = byMonth ? to.month : to.difference(from).inDays + 1;
      final va = (series['a'] as List).cast<int>(), vb = (series['b'] as List).cast<int>();
      final n = math.max(va.length, vb.length);
      final labels = [for (var i = 0; i < n; i++) byMonth ? _shortMonths[i % 12] : (_period == 'week' ? shortDays()[i % 7] : '${i + 1}')];
      return BentoPanel(
        title: byMonth ? tr('Quel mois a fait la différence ?') : tr('Quel jour a fait la différence ?'),
        icon: Symbols.show_chart_rounded,
        trailing: Text(tr('trait plein : {0}', [trServer(a['label'] as String)]), style: TypeScale.small),
        child: TrendChart(
          values: [for (var i = 0; i < n; i++) i < len && i < va.length ? va[i].toDouble() : null],
          compare: [for (var i = 0; i < n; i++) i < len && i < vb.length ? vb[i].toDouble() : null],
          labels: labels,
          format: dtShort,
          valueLabel: trServer(a['label'] as String),
          compareLabel: trServer(b['label'] as String),
          height: 200,
          semantics: tr('{0} comparé à {1}', [trServer(a['label'] as String), trServer(b['label'] as String)]),
        ),
      );
    }

    Widget familiesTile() {
      List<Slice> slices(Json side) => [
        Slice(trade['food'], side['food'] as int, colors[0]),
        Slice(tr('Boissons'), side['drinks'] as int, colors[1 % colors.length]),
        if ((side['other'] as int) > 0) Slice(tr('Autres'), side['other'] as int, p.borderStrong),
      ];
      Widget row(String key, String label) => Padding(
        padding: const EdgeInsets.only(top: Space.xs),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: TypeScale.plex(14, weight: FontWeight.w600)),
            ),
            Text(dt((a[key] as int) - (b[key] as int), sign: true), style: TypeScale.number.copyWith(fontSize: 13, color: tint(a[key] as int, b[key] as int))),
            SizedBox(
              width: 64,
              child: Text(pct(a[key] as int, b[key] as int), textAlign: TextAlign.right, style: TypeScale.small),
            ),
          ],
        ),
      );
      return BentoPanel(
        title: tr('Qu\'avez-vous vendu ?'),
        icon: Symbols.restaurant_rounded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(trServer(a['label'] as String), style: TypeScale.small),
            const SizedBox(height: 4),
            SegmentBar(slices: slices(a), legend: false),
            const SizedBox(height: Space.s),
            Text(trServer(b['label'] as String), style: TypeScale.small),
            const SizedBox(height: 4),
            SegmentBar(slices: slices(b)),
            const SizedBox(height: Space.xs),
            row('food', trade['food']),
            row('drinks', tr('Boissons')),
          ],
        ),
      );
    }

    Widget categoriesTile() {
      final top = categories.take(8).toList();
      final max = top.fold<int>(1, (m, c) => math.max(m, math.max(c['amountA'] as int, c['amountB'] as int)));
      return BentoPanel(
        title: tr('Quelles catégories montent ou baissent ?'),
        icon: Symbols.category_rounded,
        child: top.isEmpty
            ? EmptyState(compact: true, art: EmptyArt.cup, title: tr('Aucune vente sur ces périodes'))
            : Column(
                children: [
                  for (final (i, c) in top.indexed)
                    GaugeRow(
                      rank: i + 1,
                      name: c['name'] as String,
                      value: dt((c['amountA'] as int) - (c['amountB'] as int), sign: true),
                      valueColor: tint(c['amountA'] as int, c['amountB'] as int),
                      ratio: (c['amountA'] as int) / max,
                      sub: tr('{0} contre {1} · {2}', [dt(c['amountA'] as int), dt(c['amountB'] as int), pct(c['amountA'] as int, c['amountB'] as int)]),
                    ),
                ],
              ),
      );
    }

    Widget productsTile() {
      final list = shown.take(_all ? 60 : 8).toList();
      final max = list.fold<int>(1, (m, x) => math.max(m, (x['difference'] as int).abs()));
      return BentoPanel(
        title: tr('Quels produits expliquent l\'écart ?'),
        icon: Symbols.local_cafe_rounded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              children: [
                FilterPill(label: tr('En baisse'), icon: Trend.down, selected: _products == 'down', onTap: () => setState(() => _products = 'down')),
                FilterPill(label: tr('En hausse'), icon: Trend.up, selected: _products == 'up', onTap: () => setState(() => _products = 'up')),
                FilterPill(label: tr('Tous'), selected: _products == 'all', onTap: () => setState(() => _products = 'all')),
              ],
            ),
            const SizedBox(height: Space.xs),
            if (list.isEmpty) EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Rien à afficher')),
            for (final (i, x) in list.indexed)
              GaugeRow(
                rank: i + 1,
                name: x['name'] as String,
                value: dt(x['difference'] as int, sign: true),
                valueColor: tint(x['amountA'] as int, x['amountB'] as int),
                ratio: (x['difference'] as int).abs() / max,
                color: (x['difference'] as int) < 0 ? Charts.pink : Charts.green,
                sub: tr('{0} vendus contre {1} · {2}', ['${x['quantityA']}', '${x['quantityB']}', trServer(x['category'] as String)]),
              ),
            if (shown.length > list.length || _all)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(onPressed: () => setState(() => _all = !_all), child: Text(_all ? tr('Voir moins') : tr('Voir les {0} produits', ['${math.min(shown.length, 60)}']))),
              ),
          ],
        ),
      );
    }

    final mover = products.where((x) => ra >= rb ? (x['difference'] as int) > 0 : (x['difference'] as int) < 0).firstOrNull;
    final board = Bento(
      columns: bentoColumns(context),
      tiles: [
        (
          id: 'a',
          span: 4,
          child: HuedStat(index: 0, stat: BentoStat(
            icon: Symbols.today_rounded,
            label: trServer(a['label'] as String),
            value: dtShort(ra),
            note: (a['toVerify'] as int? ?? 0) > 0
                ? tr('{0} par jour de vente · dont {1} à vérifier', [dtShort(a['perDay'] as int), dtShort(a['toVerify'] as int)])
                : tr('{0} par jour de vente', [dtShort(a['perDay'] as int)]),
          )),
        ),
        (
          id: 'b',
          span: 4,
          child: HuedStat(index: 4, stat: BentoStat(icon: Symbols.history_rounded, label: trServer(b['label'] as String), value: dtShort(rb), note: tr('{0} par jour de vente', [dtShort(b['perDay'] as int)]), tone: p.inkSecondary)),
        ),
        (
          id: 'gap',
          span: 4,
          child: HuedStat(index: ra >= rb ? 1 : 3, stat: BentoStat(
            icon: ra >= rb ? Trend.up : Trend.down,
            label: tr('Écart'),
            value: '${ra >= rb ? '+' : '−'}${dtShort((ra - rb).abs())}',
            note: pct(ra, rb),
            tone: ra >= rb ? p.success : p.danger,
          )),
        ),
        if (series != null) (id: 'trend', span: trade.splitsByFamily ? 8 : 12, child: trendTile()),
        if (trade.splitsByFamily) (id: 'families', span: series != null ? 4 : 12, child: familiesTile()),
        (id: 'cats', span: 6, child: categoriesTile()),
        (id: 'products', span: 6, child: productsTile()),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ra > 0 || rb > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.m),
            child: Verdict(
              [
                ra >= rb ? tr('Vous avez vendu {0} de plus.', [dtShort(ra - rb)]) : tr('Vous avez vendu {0} de moins.', [dtShort(rb - ra)]),
                if (mover != null) tr('« {0} » compte le plus dans cet écart : {1}.', [mover['name'], '${(mover['difference'] as int) >= 0 ? '+' : '−'}${dtShort((mover['difference'] as int).abs())}']),
              ].join(' '),
              good: ra >= rb,
            ),
          ),
        board,
      ],
    );
  }
}
