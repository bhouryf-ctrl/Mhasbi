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

/// « Types et saisons » : les ventes de chaque catégorie et ce qui se vend
/// plus l'été ou l'hiver, pour préparer le stock avant chaque saison.
class SalesTypesView extends StatefulWidget {
  const SalesTypesView({super.key});

  @override
  State<SalesTypesView> createState() => _SalesTypesViewState();
}

class _SalesTypesViewState extends State<SalesTypesView> {
  String _family = 'Cuisine';
  String? _type;

  static String season(String? key) => switch (key) {
    'winter' => tr('l\'hiver'),
    'spring' => tr('le printemps'),
    'summer' => tr('l\'été'),
    'autumn' => tr('l\'automne'),
    _ => '',
  };

  static const _monthLetters = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<Json>(load: () async => await api.get('/api/analytics/seasons') as Json, builder: (context, data, reload) => _board(data));
  }

  Widget _board(Json data) {
    final p = Palette.current;
    final seasons = (data['seasons'] as List).cast<Json>();
    final families = (data['families'] as List).cast<Json>()..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));
    final allTypes = (data['types'] as List).cast<Json>();
    if (allTypes.isEmpty) return Notice(tr('Pas encore de ventes sur les 12 derniers mois.'), tone: Tone.info);
    if (!families.any((f) => f['name'] == _family)) _family = families.first['name'] as String;
    // Sans familles (épicerie, boutique…) : toutes les catégories ensemble
    bool shown(Json x) => !trade.splitsByFamily || x['family'] == _family;
    final types = allTypes.where(shown).toList();
    final type = types.firstWhere((t) => t['name'] == _type, orElse: () => types.first);
    final best = seasons.reduce((a, b) => (a['perDay'] as int) >= (b['perDay'] as int) ? a : b);
    final summer = (data['summer'] as List).cast<Json>().where(shown).take(8).toList();
    final winter = (data['winter'] as List).cast<Json>().where(shown).take(8).toList();
    final maxType = types.fold<int>(1, (m, t) => math.max(m, t['amount'] as int));
    final familyLabel = trade.splitsByFamily ? trade.family(_family) : tr('Toutes les catégories');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('Les 12 derniers mois (du {0} au {1}) ; les saisons sont comparées en moyenne par jour de vente', [date(data['from'] as String, long: true), date(data['to'] as String, long: true)]),
          style: TypeScale.small,
        ),
        const SizedBox(height: Space.s),
        Bento(
          columns: bentoColumns(context),
          tiles: [
            for (final s in seasons)
              (
                id: 'season-${s['key']}',
                span: 3,
                child: HuedStat(index: switch (s['key']) { 'winter' => 0, 'spring' => 3, 'summer' => 5, _ => 2 }, stat: BentoStat(
                  icon: switch (s['key']) {
                    'winter' => Symbols.ac_unit_rounded,
                    'spring' => Symbols.local_florist_rounded,
                    'summer' => Symbols.sunny_rounded,
                    _ => Symbols.eco_rounded,
                  },
                  label: trServer(s['label'] as String),
                  value: dtShort(s['perDay'] as int),
                  note: s == best ? tr('par jour · la meilleure saison') : tr('par jour de vente · {0} jours', ['${s['days']}']),
                  tone: s == best ? p.success : null,
                )),
              ),
          ],
        ),
        const SizedBox(height: Space.m),
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          children: [
            for (final f in trade.splitsByFamily ? families : const <Json>[])
              FilterPill(
                label: '${trade.family(f['name'] as String)} · ${decimal(f['share'] as num)} %',
                icon: switch (f['name']) {
                  'Cuisine' => Symbols.restaurant_rounded,
                  'Boissons' => Symbols.local_bar_rounded,
                  _ => Symbols.category_rounded,
                },
                selected: _family == f['name'],
                onTap: () => setState(() => [_family = f['name'] as String, _type = null]),
              ),
          ],
        ),
        const SizedBox(height: Space.m),
        Bento(
          columns: bentoColumns(context),
          tiles: [
            (
              id: 'donut',
              span: 4,
              child: CategoryShares(title: tr('Qu\'est-ce qui se vend : {0}', [familyLabel]), trailing: tr('12 mois'), entries: [for (final t in types) (trServer(t['name'] as String), t['amount'] as int)]),
            ),
            (
              id: 'types',
              span: 8,
              child: BentoPanel(
                title: tr('Détail : {0}', [familyLabel]),
                icon: Symbols.category_rounded,
                trailing: Text(tr('touchez un type pour le détail'), style: TypeScale.small),
                child: Column(
                  children: [
                    for (final (i, t) in types.take(12).indexed)
                      InkWell(
                        borderRadius: BorderRadius.circular(Radii.field),
                        onTap: () => setState(() => _type = t['name'] as String),
                        child: Container(
                          decoration: t == type ? BoxDecoration(color: p.accentSoft.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(Radii.field)) : null,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: GaugeRow(
                            rank: i + 1,
                            name: trServer(t['name'] as String),
                            value: dt(t['amount'] as int),
                            ratio: (t['amount'] as int) / maxType,
                            sub: [
                              tr('{0} % de la {1}', [decimal(t['familyShare'] as num), familyLabel]),
                              tr('{0} vendus', ['${t['quantity']}']),
                              if (t['peak'] != null) tr('surtout {0}', [season(t['peak'] as String)]),
                            ].join(' · '),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            (id: 'months', span: 8, child: _typeMonths(type)),
            (id: 'typeTop', span: 4, child: _typeProducts(type)),
            (
              id: 'summer',
              span: 6,
              child: _seasonList(tr('Que préparer pour l\'été ?'), Symbols.sunny_rounded, summer, 'summer', 'winter', tr('Avant l\'été : augmenter le stock de ces produits.')),
            ),
            (
              id: 'winter',
              span: 6,
              child: _seasonList(tr('Que préparer pour l\'hiver ?'), Symbols.ac_unit_rounded, winter, 'winter', 'summer', tr('Avant l\'hiver : augmenter le stock de ces produits.')),
            ),
          ],
        ),
      ],
    );
  }

  static String _dinars(num millimes) => '${decimal(millimes / 1000, digits: 0)} ${lang.isStandard ? 'د.ت' : 'DT'}';

  Widget _typeMonths(Json t) {
    final months = (t['months'] as List).map((v) => v == null ? 0.0 : (v as num).toDouble()).toList();
    var top = 0;
    for (var i = 1; i < 12; i++) {
      if (months[i] > months[top]) top = i;
    }
    final s = t['seasons'] as Json;
    final peak = t['peak'] as String?;
    final text = peak == null
        ? tr('Se vend à peu près pareil toute l\'année : {0} par jour l\'été, {1} l\'hiver.', [_dinars((s['summer'] ?? 0) as int), _dinars((s['winter'] ?? 0) as int)])
        : tr('Se vend surtout {0} : {1} par jour, contre {2} {3}. Prévoyez plus de stock avant.', [
            season(peak),
            _dinars((s[peak] ?? 0) as int),
            _dinars((s[peak == 'winter' ? 'summer' : 'winter'] ?? 0) as int),
            season(peak == 'winter' ? 'summer' : 'winter'),
          ]);
    return BentoPanel(
      title: tr('Quand se vend « {0} » ?', [trServer(t['name'] as String)]),
      icon: Symbols.bar_chart_rounded,
      trailing: Text(tr('par jour de vente'), style: TypeScale.small),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BarChart(
            values: months,
            // Téléphone : un mois sur deux est écrit, dont le meilleur
            labels: [for (final (i, m) in _monthLetters.indexed) TypeScale.phone && i.isOdd != top.isOdd ? '' : trServer(m)],
            tips: [for (final m in _monthLetters) trServer(m)],
            highlight: top,
            format: dtShort,
            height: TypeScale.phone ? 180 : 230,
             semantics: tr('Ventes de {0} mois par mois', [trServer(t['name'] as String)])),
          Verdict(text),
        ],
      ),
    );
  }

  Widget _typeProducts(Json t) {
    final products = (t['products'] as List).cast<Json>();
    final max = products.fold<int>(1, (m, x) => math.max(m, x['amount'] as int));
    return BentoPanel(
      title: tr('Lesquels se vendent le plus ?'),
      icon: Symbols.local_cafe_rounded,
      trailing: Text(tr('{0} produits', ['${t['count']}']), style: TypeScale.small),
      child: Column(
        children: [
          for (final (i, x) in products.take(6).indexed)
            GaugeRow(
              rank: i + 1,
              name: x['name'] as String,
              value: dtShort(x['amount'] as int),
              ratio: (x['amount'] as int) / max,
              sub: [
                tr('{0} vendus', [qtyOf(x, x['quantity'] as num)]),
                if (x['peak'] != null) tr('surtout {0}', [season(x['peak'] as String)]),
              ].join(' · '),
            ),
        ],
      ),
    );
  }

  Widget _seasonList(String title, IconData icon, List<Json> items, String strong, String weak, String advice) {
    final p = Palette.current;
    String q(num? v) => decimal(v ?? 0, digits: 1);
    final max = items.fold<double>(1, (m, x) => math.max(m, ((x[strong] ?? 0) as num).toDouble()));
    return BentoPanel(
      title: title,
      icon: icon,
      child: items.isEmpty
          ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Pas de différence nette entre l\'été et l\'hiver'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, x) in items.indexed)
                  GaugeRow(
                    rank: i + 1,
                    name: x['name'] as String,
                    value: x['ratio'] == null ? (strong == 'summer' ? tr('l\'été seulement') : tr('l\'hiver seulement')) : '×${decimal(x['ratio'] as num, digits: 1)}',
                    valueColor: strong == 'summer' ? p.accentInk : AppColors.accent,
                    ratio: ((x[strong] ?? 0) as num) / max,
                    color: strong == 'summer' ? Charts.orange : Charts.blue,
                    sub: tr('{0} · {1} par jour {2}, {3} {4}', [trServer(x['category'] as String), q(x[strong] as num?), season(strong), q(x[weak] as num?), season(weak)]),
                  ),
                Verdict(advice),
              ],
            ),
    );
  }
}
