import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/trend.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/night.dart';
import '../ui/pieces.dart' show Choices, openSheet;
import '../ui/widgets.dart';
import 'earnings_board.dart';
import 'purchase_order_screen.dart';
import 'shelf_parts.dart' show amountOf;

/// « Prochains jours » : l'objectif de chaque jour, les quantités à préparer, l'équipe, et ce qu'il faut commander.
class ForecastView extends StatefulWidget {
  const ForecastView({super.key, this.joined = true});

  /// Rien entre le bandeau et ce bloc : le bleu nuit se prolonge.
  final bool joined;

  @override
  State<ForecastView> createState() => _ForecastViewState();
}

class _ForecastViewState extends State<ForecastView> {
  final _loader = GlobalKey<LoaderState<Json>>();

  /// Jours de ventes que le stock doit tenir ; demain, pour ceux qui sont livrés le jour même.
  int _cover = 1;

  static const _strong = TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]);

  @override
  Widget build(BuildContext context) => Loader<Json>(
    key: _loader,
    load: () async => await SessionScope.api(context).get('/api/analytics/forecast', {'days': '7', 'cover': '$_cover'}) as Json,
    builder: (context, r, reload) {
      final days = (r['days'] as List).cast<Json>();
      final next = days.skip(1).toList();
      final known = next.where((d) => d['target'] != null).toList();
      if (known.isEmpty) return Notice(tr('Il faut au moins une semaine de ventes pour prévoir les prochains jours.'), tone: Tone.info);
      final total = known.fold<int>(0, (t, d) => t + (d['target'] as int));
      final best = known.reduce((a, b) => (b['target'] as int) > (a['target'] as int) ? b : a);
      final products = (r['products'] as List).cast<Json>();
      final missing = products.where((p) => (p['missing'] as int) > 0).toList();
      final error = r['errorPercent'] as num?;
      final ask = days.where((d) => d['needsEstimate'] == true).firstOrNull;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NightHero(
            above: widget.joined ? NightHero.gap(context) + Space.m : 0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NightFigure(
                  label: tr('Ventes attendues sur 7 jours'),
                  money: total,
                  note: error == null ? tr('D\'après les mêmes jours passés.') : tr('Les prévisions passées se trompaient de {0} en moyenne.', [ltr(percent(error))]),
                ),
                if (known.length > 2) ...[
                  const SizedBox(height: Space.m),
                  TrendChart(
                    onNight: true,
                    values: [for (final d in next) (d['target'] as int? ?? 0).toDouble()],
                    compare: [for (final d in next) (d['usual'] as int?)?.toDouble()],
                    labels: [for (final d in next) shortDay(DateTime.parse(d['date'] as String).weekday)],
                    tips: [for (final d in next) date(d['date'] as String, weekday: true)],
                    valueLabel: tr('Attendu'),
                    compareLabel: tr('D\'habitude'),
                    format: dtShort,
                    height: 150,
                    semantics: tr('Ventes attendues, jour par jour'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: Space.s),
          BlueTiles(
            tiles: [
              (icon: Trend.up, label: tr('Le plus fort : {0}', [date(best['date'] as String, weekday: true)]), value: dtWhole(best['target'] as int), note: null, onTap: () => _open(best)),
              (icon: Symbols.shopping_cart_rounded, label: _coverLabel, value: tr('{0} à commander', [missing.length]), note: null, onTap: missing.isEmpty ? null : _order),
            ],
          ),
          const SizedBox(height: Space.m),
          if (ask != null) ...[
            Verdict(tr('{0} : pas de chiffres de l\'an dernier. Touchez ce jour pour dire combien de monde vous attendez.', [_eventName(ask)]), good: false),
            const SizedBox(height: Space.m),
          ],
          _todayPanel(days.first, r['soldToday'] as int),
          const SizedBox(height: Space.m),
          BentoPanel(
            title: tr('Que prévoir chaque jour ?'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final d in next) _dayLine(d),
                const SizedBox(height: Space.xxs),
                Text(tr('Touchez un jour pour voir les quantités à préparer et changer l\'objectif.'), style: TypeScale.small),
              ],
            ),
          ),
          const SizedBox(height: Space.m),
          _stockPanel(products, missing),
        ],
      );
    },
  );

  String get _coverLabel => _cover == 1 ? tr('Pour tenir jusqu\'à demain') : tr('Pour tenir {0} jours', [_cover]);

  static String _eventName(Json d) => trServer(d['event'] as String);

  /// L'écart avec l'habitude, en pourcentage ; nul quand il ne dit rien.
  static int? _gap(Json d) {
    final usual = d['usual'] as int? ?? 0, target = d['target'] as int?;
    if (usual <= 0 || target == null) return null;
    final gap = ((target - usual) * 100 / usual).round();
    return gap == 0 ? null : gap;
  }

  static String _why(Json d) {
    final gap = _gap(d);
    final guests = d['guests'] as int;
    return [
      if (d['event'] != null) _eventName(d),
      if (guests > 0) tr('{0} personnes réservées', [guests]),
      if (d['reason'] == 'goal') tr('objectif fixé'),
      if (gap != null) tr('{0} face à l\'habitude', [ltr('${gap > 0 ? '+' : '−'}${gap.abs()} %')]) else if (d['event'] == null && guests == 0) tr('comme d\'habitude'),
    ].join(' · ');
  }

  Widget _dayLine(Json d) {
    final target = d['target'] as int?;
    return InkWell(
      onTap: target == null && d['usual'] == null ? null : () => _open(d),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(date(d['date'] as String, weekday: true), style: TypeScale.body.merge(_strong)),
                  Text(_why(d), style: TypeScale.small),
                  if (d['needsStaff'] == true) Text(tr('Prévoyez du renfort : {0} personnes au planning, {1} d\'habitude.', [d['staff'], d['usualStaff']]), style: TypeScale.small.copyWith(color: Palette.current.warningInk, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            const SizedBox(width: Space.s),
            Text(target == null ? '–' : (target == 0 ? tr('fermé') : dtWhole(target)), style: TypeScale.body.merge(_strong)),
            Icon(Symbols.chevron_right_rounded, size: 20, color: Palette.current.inkMuted),
          ],
        ),
      ),
    );
  }

  /// Aujourd'hui : ce qui est déjà vendu face à l'objectif.
  Widget _todayPanel(Json d, int sold) {
    final target = d['target'] as int? ?? 0;
    if (target <= 0) return const SizedBox.shrink();
    final left = target - sold;
    return BentoPanel(
      title: tr('Où en êtes-vous aujourd\'hui ?'),
      onTap: () => _open(d),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(tr('Vendu : {0}', [dtWhole(sold)]), style: TypeScale.body.merge(_strong))),
              Text(tr('Objectif : {0}', [dtWhole(target)]), style: TypeScale.body),
            ],
          ),
          const SizedBox(height: Space.xs),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(value: (sold / target).clamp(0.0, 1.0), minHeight: 10, color: Charts.blue, backgroundColor: Palette.current.border),
          ),
          const SizedBox(height: Space.xs),
          Text(left > 0 ? tr('Il reste {0} à vendre.', [dtWhole(left)]) : tr('Objectif atteint, avec {0} de plus.', [dtWhole(-left)]), style: TypeScale.small),
        ],
      ),
    );
  }

  Widget _stockPanel(List<Json> products, List<Json> missing) {
    final canOrder = SessionScope.of(context).me?.has('purchase_order') ?? true;
    return BentoPanel(
      title: tr('Que faut-il commander ?'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Choices<int>(
            options: [
              for (final n in const [1, 3, 7]) (n, n == 1 ? tr('Demain') : tr('{0} jours', [n])),
            ],
            value: _cover,
            onPick: (n) {
              setState(() => _cover = n);
              unawaited(_loader.currentState?.reload());
            },
          ),
          const SizedBox(height: Space.xs),
          if (products.isEmpty)
            Text(trade.hasRecipes ? tr('Ajoutez les recettes de vos produits pour savoir quoi commander.') : tr('Suivez le stock de vos articles pour savoir quoi commander.'), style: TypeScale.body)
          else if (missing.isEmpty)
            Verdict(tr('Votre stock suffit.'), good: true)
          else ...[
            for (final p in missing.take(8)) _productLine(p),
            if (missing.length > 8) Text(tr('Et {0} autres produits dans la commande.', [missing.length - 8]), style: TypeScale.small),
            const SizedBox(height: Space.s),
            if (canOrder) FilledButton.icon(onPressed: _order, icon: const Icon(Symbols.shopping_cart_rounded, size: 20), label: Text(tr('Préparer la commande'))),
          ],
          const SizedBox(height: Space.xs),
          Text(tr('Seuil prévu : ce que ces jours vont consommer, plus votre réserve minimum.'), style: TypeScale.small),
        ],
      ),
    );
  }

  Widget _productLine(Json p) {
    final unit = p['unit'] as String, runs = p['runsOut'] as String?, ordered = p['ordered'] as int;
    final today = _loader.currentState == null ? null : isoDate(DateTime.now());
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p['product'] as String, style: TypeScale.body.merge(_strong)),
                Text(tr('Reste {0}, seuil prévu {1}', [amountOf(p['inStock'] as int, unit), amountOf(p['forecastThreshold'] as int, unit)]), style: TypeScale.small),
                if (ordered > 0) Text(tr('Déjà commandé : {0}', [amountOf(ordered, unit)]), style: TypeScale.small),
                Text(
                  runs == null ? tr('Passe sous votre réserve') : (runs == today ? tr('Manque dès aujourd\'hui') : tr('Manque {0}', [date(runs, weekday: true)])),
                  style: TypeScale.small.copyWith(color: runs == null ? Palette.current.warningInk : Palette.current.dangerInk, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.s),
          Text(amountOf(p['missing'] as int, unit), style: TypeScale.body.merge(_strong)),
        ],
      ),
    );
  }

  Future<void> _order() async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PurchaseOrderScreen(days: _cover, withForecast: true)));
    if (mounted) await _loader.currentState?.reload();
  }

  Future<void> _open(Json day) async {
    final saved = await openSheet<bool>(context, title: date(day['date'] as String, weekday: true), builder: (_) => _DaySheet(day: day));
    if (saved == true && mounted) await _loader.currentState?.reload();
  }
}

/// Un jour à venir : l'objectif à fixer, le monde attendu, l'équipe et les quantités à préparer.
class _DaySheet extends StatefulWidget {
  const _DaySheet({required this.day});

  final Json day;

  @override
  State<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends State<_DaySheet> {
  late final _amount = TextEditingController(text: _start > 0 ? '${(_start / 1000).round()}' : '');
  bool _saving = false;
  bool _all = false;
  String? _error;

  Json get _d => widget.day;
  int get _start => _d['target'] as int? ?? 0;
  int get _expected => _d['expected'] as int? ?? 0;
  int? get _typed => int.tryParse(_amount.text.trim());

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save(int? dinars) async {
    if (dinars != null && (dinars <= 0 || dinars > 1000000)) return setState(() => _error = tr('Écrivez un montant en dinars.'));
    setState(() => _saving = true);
    try {
      await SessionScope.api(context).put('/api/analytics/forecast/goal', {'date': _d['date'], 'revenueTarget': dinars == null ? null : dinars * 1000});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final low = _d['low'] as int?, high = _d['high'] as int?, last = _d['lastYear'] as num?;
    final typed = _typed ?? 0;
    // Les plats suivent le montant écrit, avant même d'enregistrer
    final scale = _start > 0 && typed > 0 && typed != (_start / 1000).round() ? typed * 1000 / _start : 1.0;
    final customers = _d['customers'] as int?, staff = _d['staff'] as int, usualStaff = _d['usualStaff'] as int?;
    final dishes = (_d['dishes'] as List).cast<Json>();
    final food = dishes.where((x) => x['family'] == 'Cuisine').toList();
    final first = trade.splitsByFamily && food.isNotEmpty ? food : dishes;
    final shown = _all ? dishes : first.take(10).toList();
    final change = last == null ? null : ((last - 1) * 100).round();
    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TypeScale.body)),
          const SizedBox(width: Space.s),
          Text(value, style: TypeScale.body.merge(_ForecastViewState._strong)),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_d['event'] != null)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.xs),
            child: Verdict(
              change == null
                  ? tr('{0} : pas de chiffres de l\'an dernier. Donnez votre estimation.', [_ForecastViewState._eventName(_d)])
                  : change.abs() < 10
                  ? tr('{0} : l\'an dernier, une journée comme les autres.', [_ForecastViewState._eventName(_d)])
                  : tr('{0} : l\'an dernier, {1} face à l\'habitude.', [_ForecastViewState._eventName(_d), ltr('${change > 0 ? '+' : '−'}${change.abs()} %')]),
              good: change == null ? false : null,
            ),
          ),
        if (_expected > 0) line(tr('Prévision'), low == null || high == null ? dtWhole(_expected) : tr('{0} à {1}', [decimal((low / 1000).round(), digits: 0), dtWhole(high)])),
        if ((_d['guests'] as int) > 0) line(tr('Déjà réservé'), tr('{0} personnes', [_d['guests']])),
        if (customers != null) line(tr('Clients attendus'), tr('environ {0}', [(customers * scale).round()])),
        if (staff > 0) line(tr('Au planning'), usualStaff == null ? tr('{0} personnes', [staff]) : tr('{0} personnes, {1} d\'habitude', [staff, usualStaff])),
        const SizedBox(height: Space.s),
        Text(tr('Votre objectif'), style: TypeScale.h2),
        const SizedBox(height: Space.xs),
        TextField(
          controller: _amount,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (_) => setState(() => _error = null),
          decoration: InputDecoration(labelText: tr('Ventes du jour'), suffixText: currency, errorText: _error),
        ),
        const SizedBox(height: Space.xs),
        if (_expected > 0)
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final (label, times) in [(tr('Prévision'), 1.0), (ltr('+20 %'), 1.2), (ltr('+50 %'), 1.5), (tr('Le double'), 2.0)])
                FilterPill(
                  label: label,
                  selected: _typed == (_expected * times / 1000).round(),
                  onTap: () => setState(() {
                    _error = null;
                    _amount.text = '${(_expected * times / 1000).round()}';
                  }),
                ),
            ],
          ),
        const SizedBox(height: Space.s),
        FilledButton(onPressed: _saving ? null : () => _save(_typed ?? 0), child: Text(tr('Enregistrer l\'objectif'))),
        if (_d['goal'] != null) TextButton(onPressed: _saving ? null : () => _save(null), child: Text(tr('Retirer l\'objectif et suivre la prévision'))),
        Text(tr('L\'équipe voit cet objectif, et la commande proposée le suit.'), style: TypeScale.small),
        if (shown.isNotEmpty) ...[
          const SizedBox(height: Space.m),
          Text(trade.hasRecipes ? tr('À préparer') : tr('À prévoir en rayon'), style: TypeScale.h2),
          const SizedBox(height: Space.xxs),
          for (final x in shown) line(x['name'] as String, ltr('${((x['quantity'] as int) * scale).round()}')),
          if (dishes.length > shown.length) TextButton(onPressed: () => setState(() => _all = true), child: Text(tr('Voir les {0} articles', [dishes.length]))),
        ],
      ],
    );
  }
}
