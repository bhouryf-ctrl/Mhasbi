import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/heat_calendar.dart';
import '../ui/night.dart';
import '../ui/widgets.dart';
import 'earnings_board.dart';

/// Tableaux des ventes comme dans le classeur Excel d'un restaurant : quantités vendues par produit,
/// rangées par catégorie : une carte par catégorie avec sa courbe, un calendrier des ventes, puis le tableau complet par jour d'un mois, par mois, ou par jour de la semaine
/// (tous les lundis de l'année et leur moyenne). En tête : chiffre d'affaires, part cuisine et part boissons.
class SalesTableView extends StatefulWidget {
  const SalesTableView({super.key});

  @override
  State<SalesTableView> createState() => _SalesTableViewState();
}

class _SalesTableViewState extends State<SalesTableView> {
  String _view = 'month';
  String? _month;
  int _weekday = DateTime.now().weekday;
  String _family = '';

  bool _byQuantity = false;
  int _families = 0;

  /// Catégories ouvertes sur leurs articles ; toutes fermées au départ, pour voir l'essentiel.
  final _open = <String>{};

  /// Mois ouvert sur son détail dans la vue « 12 mois ».
  String? _openMonth;

  /// Jour ouvert dans le calendrier, et sa liste entière ou seulement les plus vendus.
  String? _openDay;
  bool _wholeDay = false;

  /// Le tableau complet, une colonne par jour, reste fermé tant qu'on ne le demande pas.
  bool _full = false;

  /// Un mois compte six chiffres, un jour quatre : les colonnes suivent.
  double get _cellWidth => _view == 'year' ? 74 : 58;
  static const _rowHeight = 38.0;
  static const _weekdays = ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'];

  /// Objectif et prévision du mois en cours ; nuls tant qu'on ne les sait pas.
  Json? _goal;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadGoal());
  }

  Future<void> _loadGoal() async {
    if (!mounted || !_seesMoney) return;
    try {
      final r = await SessionScope.api(context).get('/api/analytics/levers') as Json;
      final figures = (r['levers'] as List).cast<Json>().where((l) => l['kind'] == 'month').firstOrNull?['figures'] as Json?;
      if (mounted) setState(() => _goal = figures);
    } catch (_) {
      // Sans prévision, la page montre le reste
    }
  }

  Map<String, String> get _query => {'view': _view, if (_view == 'month' && _month != null) 'month': _month!, if (_view == 'weekday') 'weekday': '$_weekday'};

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final tabs = ViewTabs<String>(
              items: [('month', tr('Un mois')), ('year', tr('12 mois')), ('weekday', tr('Un jour'))],
              selected: _view,
              onSelect: (v) => setState(() => _view = v),
            );
            final choice = Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                if (_view == 'month' && _month != null) ...[
                  IconButton(onPressed: () => setState(() => _month = shiftMonth(_month!, -1)), icon: const Icon(Symbols.chevron_left_rounded), tooltip: tr('Mois précédent')),
                  Flexible(child: Text(monthLabel(_month!), maxLines: 1, overflow: TextOverflow.ellipsis, style: TypeScale.h3)),
                  IconButton(
                    onPressed: _month!.compareTo(currentMonth()) >= 0 ? null : () => setState(() => _month = shiftMonth(_month!, 1)),
                    icon: const Icon(Symbols.chevron_right_rounded),
                    tooltip: tr('Mois suivant'),
                  ),
                ],
                if (_view == 'weekday')
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: Space.xs),
                    child: DropdownButton<int>(
                      value: _weekday,
                      underline: const SizedBox.shrink(),
                      style: TypeScale.h3,
                      items: [for (var i = 1; i <= 7; i++) DropdownMenuItem(value: i, child: Text(tr(_weekdays[i - 1])))],
                      onChanged: (v) => setState(() => _weekday = v ?? _weekday),
                    ),
                  ),
                    ],
                  ),
                ),
                Tooltip(
                  message: tr('Exporter pour Excel'),
                  child: OutlinedButton.icon(
                    onPressed: _export,
                    style: OutlinedButton.styleFrom(backgroundColor: Palette.current.surface, side: BorderSide(color: Palette.current.border)),
                    icon: const Icon(Symbols.download_rounded, size: 20),
                    label: const Text('Excel'),
                  ),
                ),
              ],
            );
            return box.maxWidth >= 760
                ? Row(
                    children: [
                      SizedBox(width: 360, child: tabs),
                      const SizedBox(width: Space.m),
                      Expanded(child: choice),
                    ],
                  )
                : Column(children: [tabs, const SizedBox(height: Space.xs), choice]);
          },
        ),
        const SizedBox(height: Space.s),
        Loader<Json>(key: ValueKey('${_query}_$_families'), load: () async => await api.get('/api/analytics/table', _query) as Json, builder: (context, data, reload) => _table(data)),
      ],
    );
  }

  Widget _table(Json data) {
    final columns = (data['columns'] as List).cast<Json>();
    // Mois montré par défaut : celui du dernier jour de vente (le serveur le choisit)
    if (_view == 'month' && _month == null && columns.isNotEmpty) {
      final month = (columns.first['key'] as String).substring(0, 7);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _month == null) setState(() => _month = month);
      });
    }
    final r = data['revenue'] as Json;
    final groups = (data['groups'] as List).cast<Json>().where((g) => _family.isEmpty || g['family'] == _family).toList();
    List<int> ints(Object? v) => (v as List).map((e) => (e as num).toInt()).toList();
    final total = r['total'] as int;

    final headers = [for (final c in columns) trServer(c['label'] as String)];
    final sales = ints(r['all']);
    var top = 0;
    for (var i = 1; i < sales.length; i++) {
      if (sales[i] > sales[top]) top = i;
    }
    final average = r['average'] as int;
    // Prévision et objectif : seulement pour le mois en cours, quand les analyses les connaissent
    final now = _view == 'month' && _month == currentMonth() ? _goal : null;
    final planned = (now?['projection'] as num?)?.toInt(), goal = (now?['goal'] as num?)?.toInt();
    // Le jour (ou le mois) en cours n'est pas fini : il ne compte ni dans les statuts ni dans les courbes
    final running = _view == 'year' ? currentMonth() : isoDate(businessToday());
    var done = columns.where((c) => (c['key'] as String).compareTo(running) < 0).length;
    while (done > 1 && sales[done - 1] == 0) {
      done--;
    }
    final keys = {
      for (final g in groups)
        for (final c in (g['categories'] as List).cast<Json>()) _keyOf(g, c),
    };
    final allOpen = keys.isNotEmpty && _open.containsAll(keys);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BlueTiles(
          tiles: [
            (
              icon: Symbols.payments_rounded,
              label: switch (_view) {
                'year' => tr('Ventes sur 12 mois'),
                'weekday' => tr('Ventes de ce jour sur 12 mois'),
                _ => tr('Ventes du mois'),
              },
              value: dtWhole(total),
              note: _view == 'year' ? null : tr('Jours ouverts : {0}', ['${r['openColumns']}']),
              onTap: null,
            ),
            if (total > 0) ...[
              (icon: Symbols.emoji_events_rounded, label: _view == 'year' ? tr('Meilleur mois') : tr('Meilleur jour'), value: dtWhole(sales[top]), note: headers[top], onTap: null),
              (icon: Symbols.equalizer_rounded, label: _view == 'year' ? tr('Moyenne par mois') : tr('Moyenne par jour'), value: dtWhole(average), note: null, onTap: null),
              if (planned != null && goal != null)
                (icon: Symbols.event_upcoming_rounded, label: tr('Prévu fin du mois'), value: dtWhole(planned), note: '${tr('Objectif')} : ${dtWhole(goal)}', onTap: null)
              else if (trade.splitsByFamily)
                (icon: Symbols.restaurant_rounded, label: trade['food'], value: dtWhole(r['foodTotal'] as int), note: ltr('${((r['foodTotal'] as int) * 100 / total).round()} %'), onTap: null),
            ],
          ],
        ),
        const SizedBox(height: Space.m),
        if (total > 0)
          _pair(
            3,
            2,
            sales.length < 2
                ? null
                : BentoPanel(
                    title: _view == 'year' ? tr('Ventes de chaque mois') : tr('Ventes de chaque jour'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TrendChart(
                          // Les jours sans vente (fermés ou à venir) ne sont pas tracés
                          values: [for (final v in sales) v == 0 ? null : v.toDouble()],
                          compare: [for (final _ in sales) average.toDouble()],
                          labels: headers,
                          format: dtShort,
                          valueLabel: tr('Vendu'),
                          compareLabel: tr('Moyenne'),
                          annotations: {top: '${headers[top]} : ${dtWhole(sales[top])}'},
                          unfinished: columns.isNotEmpty && sales.last > 0 && (columns.last['key'] as String).compareTo(running) >= 0,
                          height: TypeScale.phone ? 170 : 230,
                          semantics: tr('Chiffre d\'affaires TTC'),
                        ),
                        const SizedBox(height: Space.xs),
                        Text(tr('Trait pointillé : la moyenne.'), style: TypeScale.small),
                      ],
                    ),
                  ),
            trade.splitsByFamily ? _familyShare(r) : null,
          ),
        if (_view != 'year' && total > 0) ...[
          SectionTitle(_view == 'weekday' ? tr('Date par date') : tr('Jour par jour')),
          _calendar(columns, r, (data['groups'] as List).cast<Json>(), sales, average, top, running),
          const SizedBox(height: Space.m),
        ],
        if (_view == 'year' && total > 0) ...[
          SectionTitle(tr('Mois par mois')),
          Text(tr('Du plus récent au plus ancien. Touchez un mois pour voir son détail.'), style: TypeScale.small),
          const SizedBox(height: Space.xs),
          _months(columns, r, (data['groups'] as List).cast<Json>(), sales, top, done),
          const SizedBox(height: Space.m),
        ],
        SectionTitle(
          tr('Ce qui se vend'),
          trailing: keys.isEmpty
              ? null
              : TextButton.icon(
                  onPressed: () => setState(() => _byQuantity = !_byQuantity),
                  icon: const Icon(Symbols.swap_vert_rounded),
                  label: Text(_byQuantity ? tr('Classer par montant') : tr('Classer par quantité')),
                ),
        ),
        Text(
          switch (_view) {
            'year' => tr('Flèches : les 3 derniers mois finis face aux 3 mois d\'avant.'),
            'weekday' => tr('Flèches : les 4 dernières dates face aux 4 d\'avant.'),
            _ => tr('Flèches : les 7 derniers jours finis face aux 7 jours d\'avant.'),
          },
          style: TypeScale.small,
        ),
        const SizedBox(height: Space.s),
        if (trade.splitsByFamily) ...[
          Wrap(
            runSpacing: Space.xs,
            children: [
              for (final f in ['', 'Cuisine', 'Boissons', 'Autres'])
                if (f.isEmpty || (data['groups'] as List).any((g) => (g as Json)['family'] == f)) FilterPill(label: f.isEmpty ? tr('Tout') : trade.family(f), selected: _family == f, onTap: () => setState(() => _family = f)),
            ],
          ),
          const SizedBox(height: Space.s),
        ],
        _cards(groups, done),
        Wrap(
          spacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (keys.isNotEmpty)
              TextButton.icon(
                onPressed: () => setState(() => allOpen ? _open.clear() : _open.addAll(keys)),
                icon: Icon(allOpen ? Symbols.unfold_less_rounded : Symbols.unfold_more_rounded),
                label: Text(allOpen ? tr('Fermer tout') : tr('Voir tous les articles')),
              ),
            if (trade.splitsByFamily && (SessionScope.of(context).me?.isOwner ?? false))
              TextButton.icon(
                onPressed: () async {
                  final changed = await showDialog<bool>(context: context, builder: (_) => const _CategoryFamiliesDialog());
                  if (changed == true && mounted) setState(() => _families++);
                },
                icon: const Icon(Symbols.category_rounded),
                label: Text(tr('Familles des catégories')),
              ),
          ],
        ),
        if (_view == 'month' && _month != null && total > 0 && _seesMoney) ...[
          BentoPanel(
            title: tr('Quels produits rapportent le plus ?'),
            trailing: Text(tr('marge du mois'), style: TypeScale.small),
            child: ProfitableProducts(key: ValueKey('profit_${_month}_$_families'), month: _month!),
          ),
          const SizedBox(height: Space.m),
        ],
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => setState(() => _full = !_full),
            icon: Icon(_full ? Symbols.expand_less_rounded : Symbols.table_chart_rounded),
            label: Text(_full ? tr('Fermer le tableau complet') : tr('Voir le tableau complet')),
          ),
        ),
        if (_full) ...[
          const SizedBox(height: Space.xs),
          _legend(),
          const SizedBox(height: Space.xs),
          Text(
            _view == 'weekday'
                ? tr('Chaque {0} des 12 derniers mois ; la moyenne compte les jours de vente ({1}).', [tr(_weekdays[_weekday - 1]).toLowerCase(), '${r['openColumns']}'])
                : (_view == 'year' ? tr('Moyenne sur {0} mois de vente.', ['${r['openColumns']}']) : tr('Moyenne sur {0} jours de vente.', ['${r['openColumns']}'])),
            style: TypeScale.small,
          ),
          const SizedBox(height: Space.xs),
          _grid(r, groups, headers, sales, done),
        ],
      ],
    );
  }

  /// Deux blocs côte à côte quand la place le permet, l'un sous l'autre sinon.
  Widget _pair(int a, int b, Widget? left, Widget? right) => LayoutBuilder(
    builder: (context, box) {
      final both = [?left, ?right];
      if (both.isEmpty) return const SizedBox.shrink();
      if (both.length == 2 && box.maxWidth >= 860) {
        return Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: EqualRow(columns: a + b, gap: Space.m, spans: [a, b], children: both),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final w in both) Padding(padding: const EdgeInsets.only(bottom: Space.m), child: w)],
      );
    },
  );

  /// Les ventes par famille, en anneau.
  Widget _familyShare(Json r) {
    final total = r['total'] as int, food = r['foodTotal'] as int, drinks = r['drinksTotal'] as int;
    final parts = [Slice(trade['food'], food, Charts.blue), Slice(tr('Boissons'), drinks, Charts.gold), Slice(tr('Autres'), total - food - drinks, Charts.night)].where((s) => s.value > 0).toList()
      ..sort((x, y) => y.value.compareTo(x.value));
    return BentoPanel(
      title: tr('Ventes par famille'),
      child: DonutChart(
        slices: parts,
        center: ltr('${(parts.first.value * 100 / total).round()} %'),
        centerLabel: parts.first.label.toLowerCase(),
        format: (v) => dtWhole(v.round()),
        semantics: tr('Ventes par famille'),
      ),
    );
  }

  // Couleurs pleines des statuts, avec un texte foncé dessus
  static const _up = Color(0xFF9DBBF5), _flat = Color(0xFFE6ECFA), _down = Color(0xFFF7F9FE), _ink = Color(0xFF14203F);

  static Color? _level(num value, num reference) => reference <= 0 || value <= 0 ? null : (value >= reference * 1.05 ? _up : (value <= reference * 0.95 ? _down : _flat));

  Widget _legend() => Wrap(
    spacing: Space.s,
    runSpacing: Space.xxs,
    children: [
      for (final (color, label) in [(_up, tr('Au-dessus de la moyenne')), (_flat, tr('Dans la moyenne')), (_down, tr('En dessous'))])
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: color,
                border: Border.all(color: AppColors.line),
              ),
            ),
            const SizedBox(width: Space.xxs),
            Text(label, style: TypeScale.small),
          ],
        ),
    ],
  );

  /// Évolution des dernières périodes finies face aux précédentes, en pour cent ; nulle quand le recul manque.
  int? _change(List<int> values, int done) {
    final k = switch (_view) {
      'year' => 3,
      'weekday' => 4,
      _ => 7,
    };
    if (done < 2 * k) return null;
    final last = values.sublist(done - k, done).fold<int>(0, (a, b) => a + b);
    final before = values.sublist(done - 2 * k, done - k).fold<int>(0, (a, b) => a + b);
    if (before == 0) return null;
    // Arrondi comme à l'écran, pour que le statut suive le chiffre affiché
    return ((last / before - 1) * 100).round();
  }

  static String _keyOf(Json group, Json category) => '${group['family']}/${category['name']}';

  void _toggle(String key) => setState(() => _open.contains(key) ? _open.remove(key) : _open.add(key));

  bool get _seesMoney => SessionScope.of(context).me?.canSeeMoney ?? false;

  // ---- Les mois : une ligne par mois, du plus récent au plus ancien ----

  static String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  Widget _months(List<Json> columns, Json r, List<Json> groups, List<int> sales, int top, int done) {
    final p = Palette.current;
    List<int> ints(Object? v) => (v as List).map((e) => (e as num).toInt()).toList();
    final food = ints(r['food']), drinks = ints(r['drinks']);
    final families = trade.splitsByFamily;
    // Les mois d'avant l'ouverture n'ont rien à montrer
    final first = sales.indexWhere((v) => v > 0);
    String key(int i) => columns[i]['key'] as String;
    String money(int v) => '${_money(v)} $currency'.replaceAll(' ', '\u00a0');
    int? change(int i) => i <= first || i >= done || sales[i - 1] == 0 ? null : ((sales[i] / sales[i - 1] - 1) * 100).round();
    TextStyle figure({bool strong = false}) => TypeScale.body.copyWith(fontWeight: strong ? FontWeight.w600 : FontWeight.w400, fontFeatures: const [FontFeature.tabularFigures()]);

    Widget bar(int i) => LayoutBuilder(
      builder: (context, box) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: Container(
          width: box.maxWidth * sales[i] / sales[top],
          height: 8,
          decoration: BoxDecoration(
            color: i == top ? Charts.gold : Charts.blue.withValues(alpha: i < done ? 1 : 0.45),
            borderRadius: const BorderRadiusDirectional.horizontal(end: Radius.circular(4)),
          ),
        ),
      ),
    );

    Widget evolution(int i) {
      final c = change(i);
      final running = i >= done;
      return Center(
        child: Text(
          running ? tr('En cours') : (c == null ? '–' : '${c > 0 ? '▲ ' : (c < 0 ? '▼ ' : '')}${decimal(c.abs(), digits: 0)}\u00a0%'),
          textDirection: running ? null : TextDirection.ltr,
          style: TypeScale.table.copyWith(color: c == null || c == 0 ? AppColors.muted : (c > 0 ? p.successInk : p.dangerInk), fontWeight: FontWeight.w600),
        ),
      );
    }

    Widget name(int i) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(_capital(monthLabel(key(i))), maxLines: 1, overflow: TextOverflow.ellipsis, style: figure(strong: true)),
        ),
        Icon(_openMonth == key(i) ? Symbols.expand_less_rounded : Symbols.expand_more_rounded, size: 18, color: AppColors.muted),
      ],
    );

    Widget detail(int i) {
      final items = [
        for (final g in groups)
          for (final c in (g['categories'] as List).cast<Json>())
            for (final a in (c['items'] as List).cast<Json>())
              if (a['weighed'] != true && ((a['values'] as List)[i] as num) > 0) (name: a['name'] as String, sold: ((a['values'] as List)[i] as num).toInt()),
      ]..sort((a, b) => b.sold.compareTo(a.sold));
      Widget pair(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(child: Text(label, style: TypeScale.body)),
            const SizedBox(width: Space.s),
            Text(value, style: figure(strong: true)),
          ],
        ),
      );
      final split = [
        if (families) ...[
          Text(tr('D\'où viennent les ventes'), style: TypeScale.small),
          const SizedBox(height: Space.xs),
          DonutChart(
            slices: [
              if (food[i] > 0) Slice(trade['food'], food[i], Charts.blue),
              if (drinks[i] > 0) Slice(tr('Boissons'), drinks[i], Charts.gold),
              if (sales[i] - food[i] - drinks[i] > 0) Slice(tr('Autres'), sales[i] - food[i] - drinks[i], Charts.sky),
            ],
            center: amountShort(sales[i]),
            centerLabel: currency,
            format: dtShort,
            semantics: tr('D\'où viennent les ventes'),
          ),
        ],
      ];
      final best = [
        if (items.isNotEmpty) ...[Text(tr('Les plus vendus du mois'), style: TypeScale.small), for (final a in items.take(5)) pair(a.name, decimal(a.sold, digits: 0))],
      ];
      return Container(
        color: p.surfaceAlt,
        padding: const EdgeInsets.all(Space.s),
        child: LayoutBuilder(
          builder: (context, box) {
            Widget column(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (box.maxWidth >= 640 && split.isNotEmpty)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: column(split)),
                      const SizedBox(width: Space.xl),
                      Expanded(child: column(best)),
                    ],
                  )
                else ...[
                  column(split),
                  if (split.isNotEmpty) const SizedBox(height: Space.s),
                  column(best),
                ],
                if (_seesMoney) ...[const SizedBox(height: Space.s), Text(tr('Les plus rentables du mois'), style: TypeScale.small), ProfitableProducts(key: ValueKey('profit_${key(i)}_$_families'), month: key(i))],
                const SizedBox(height: Space.xs),
                TextButton.icon(
                  onPressed: () => setState(() {
                    _month = key(i);
                    _view = 'month';
                  }),
                  icon: const Icon(Symbols.calendar_month_rounded),
                  label: Text(tr('Voir ce mois jour par jour')),
                ),
              ],
            );
          },
        ),
      );
    }

    final last = done - 1;
    final move = last < 0 ? null : change(last);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 760;
        Widget end(double width, String text, {bool strong = false, bool small = false}) => SizedBox(
          width: width,
          child: Text(
            text,
            textAlign: TextAlign.end,
            style: small ? TypeScale.small.copyWith(fontWeight: FontWeight.w600) : figure(strong: strong),
          ),
        );
        Widget head(String text) => Text(text, style: TypeScale.small.copyWith(fontWeight: FontWeight.w600));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CardBox(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    color: p.surfaceAlt,
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsetsDirectional.only(start: Space.s),
                    child: Row(
                      children: [
                        if (wide) ...[
                          SizedBox(width: 170, child: head(tr('Mois'))),
                          const Expanded(child: SizedBox.shrink()),
                          end(130, tr('Ventes'), small: true),
                          if (families) ...[end(130, trade['food'], small: true), end(120, tr('Boissons'), small: true)],
                          const SizedBox(width: Space.m),
                        ] else ...[
                          Expanded(child: head(tr('Mois'))),
                          head(tr('Ventes')),
                          const SizedBox(width: Space.s),
                        ],
                        SizedBox(
                          width: wide ? 150 : 84,
                          child: Text(
                            tr('Face au mois d\'avant'),
                            textAlign: TextAlign.center,
                            style: TypeScale.small.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (var i = sales.length - 1; i >= first; i--) ...[
                    const Divider(height: 1),
                    Semantics(
                      button: true,
                      expanded: _openMonth == key(i),
                      child: InkWell(
                        onTap: () => setState(() => _openMonth = _openMonth == key(i) ? null : key(i)),
                        child: SizedBox(
                          height: wide ? 46 : 58,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(width: Space.s),
                              if (wide) ...[
                                SizedBox(
                                  width: 170,
                                  child: Align(alignment: AlignmentDirectional.centerStart, child: name(i)),
                                ),
                                Expanded(child: bar(i)),
                                Center(child: end(130, money(sales[i]), strong: true)),
                                if (families) ...[Center(child: end(130, money(food[i]))), Center(child: end(120, money(drinks[i])))],
                                const SizedBox(width: Space.m),
                              ] else ...[
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Align(alignment: AlignmentDirectional.centerStart, child: name(i)),
                                          ),
                                          Text(money(sales[i]), style: figure(strong: true)),
                                        ],
                                      ),
                                      const SizedBox(height: Space.xxs),
                                      SizedBox(height: 8, child: bar(i)),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: Space.s),
                              ],
                              SizedBox(width: wide ? 150 : 84, child: evolution(i)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_openMonth == key(i)) detail(i),
                  ],
                  Container(
                    color: AppColors.accentSoft,
                    padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.s),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: Space.m,
                      children: [
                        Text(tr('Total : {0}', [money(r['total'] as int)]), style: figure(strong: true)),
                        Text(tr('Moyenne : {0} par mois', [money(r['average'] as int)]), style: figure()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (move != null)
              Verdict(switch (move) {
                > 0 => tr('{0} : {1}, soit {2} de plus que le mois d\'avant.', [_capital(monthLabel(key(last))), money(sales[last]), '$move\u00a0%']),
                < 0 => tr('{0} : {1}, soit {2} de moins que le mois d\'avant.', [_capital(monthLabel(key(last))), money(sales[last]), '${-move}\u00a0%']),
                _ => tr('{0} : {1}, comme le mois d\'avant.', [_capital(monthLabel(key(last))), money(sales[last])]),
              }, good: move >= 5 ? true : (move <= -5 ? false : null)),
          ],
        );
      },
    );
  }

  // ---- Les cartes : ce qui se vend, du plus fort au plus faible ----

  /// Dessin d'une catégorie, d'après son nom.
  static IconData _icon(String category) {
    final name = category.toLowerCase();
    bool has(String words) => RegExp(words).hasMatch(name);
    if (has('viennois|croissant')) return Symbols.bakery_dining_rounded;
    if (has('dessert|glace')) return Symbols.icecream_rounded;
    if (has('p[âa]tisserie|g[âa]teau')) return Symbols.cake_rounded;
    if (has('pizza|p[âa]tes')) return Symbols.local_pizza_rounded;
    if (has('poisson|fruits de mer')) return Symbols.set_meal_rounded;
    if (has('viande|grillade')) return Symbols.kebab_dining_rounded;
    if (has('entr[ée]e|salade')) return Symbols.tapas_rounded;
    if (has('^plats?\\b')) return Symbols.restaurant_rounded;
    if (has('sandwich|burger|sal[ée]s')) return Symbols.lunch_dining_rounded;
    if (has('^pains?\\b')) return Symbols.breakfast_dining_rounded;
    if (has('chicha|narguil')) return Symbols.vaping_rooms_rounded;
    if (has('^th[ée]s?\\b|infusion')) return Symbols.emoji_food_beverage_rounded;
    if (has('caf[ée]|chaude')) return Symbols.coffee_rounded;
    if (has('^jus\\b|fruit')) return Symbols.nutrition_rounded;
    if (has('boisson|soda|\\beaux?\\b')) return Symbols.local_drink_rounded;
    if (has('hygi[èe]ne|entretien')) return Symbols.cleaning_services_rounded;
    if (has('[ée]picerie|cr[èe]merie')) return Symbols.grocery_rounded;
    return Symbols.category_rounded;
  }

  static String _dinars(int v) => '${_money(v)} $currency'.replaceAll(' ', '\u00a0');

  static List<int> _values(Json x) => (x['values'] as List).map((e) => (e as num).toInt()).toList();

  /// Évolution en une pastille : bleu plein en hausse, bleu pâle sinon ; rien quand le recul manque.
  Widget _move(Json x, int done) {
    final change = _change(_values(x), done);
    if (change == null) return const SizedBox.shrink();
    final up = change >= 5;
    final dark = Palette.current.isDark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: up ? Charts.blue : (dark ? Palette.current.primarySoft : const Color(0xFFE4ECFC)), borderRadius: BorderRadius.circular(20)),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '${change > 0 ? '▲ ' : (change < 0 ? '▼ ' : '')}${decimal(change.abs(), digits: 0)}\u00a0%',
          textDirection: TextDirection.ltr,
          maxLines: 1,
          style: TypeScale.small.copyWith(color: up || dark ? Colors.white : const Color(0xFF14203F), fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Widget _cards(List<Json> groups, int done) {
    int of(Json x) => _byQuantity ? (x['total'] as num).toInt() : (x['amount'] as num).toInt();
    // Les grammes d'un article au poids se comparent en kilos aux pièces des autres
    num rank(Json x) => _byQuantity && x['weighed'] == true ? of(x) / 1000 : of(x);
    final categories = <({String key, Json row, List<Json> items})>[
      for (final g in groups)
        for (final c in (g['categories'] as List).cast<Json>())
          (
            key: _keyOf(g, c),
            row: {...c, 'amount': (c['items'] as List).cast<Json>().fold<int>(0, (n, i) => n + (i['amount'] as num).toInt())},
            items: [...(c['items'] as List).cast<Json>()]..sort((a, b) => rank(b).compareTo(rank(a))),
          ),
    ]..sort((a, b) => rank(b.row).compareTo(rank(a.row)));
    if (categories.isEmpty) return CardBox(child: Text(tr('Aucune vente'), style: TypeScale.body));
    final all = categories.fold<int>(0, (n, c) => n + (c.row['amount'] as int));
    final p = Palette.current;
    String qty(Json x) => x['weighed'] == true ? qtyOf(x, x['total'] as num) : decimal(x['total'] as num, digits: 0);
    String average(Json x) => x['weighed'] == true ? qtyOf(x, x['average'] as num) : decimal(x['average'] as num);
    String part(int v) => all <= 0 ? '' : ltr(v > 0 && v * 1000 < all ? '< ${decimal(0.1)}\u00a0%' : '${decimal(v / all * 100, digits: v * 100 < all ? 1 : 0)}\u00a0%');
    String pace(Json x) => _view == 'year' ? tr('{0} par mois', [average(x)]) : tr('{0} par jour', [average(x)]);

    Widget icon(Json row, {required bool strong}) => Container(
      width: strong ? 44 : 36,
      height: strong ? 44 : 36,
      decoration: BoxDecoration(color: strong ? Charts.blue : (p.isDark ? p.primarySoft : const Color(0xFFE4ECFC)), borderRadius: BorderRadius.circular(strong ? 14 : 12)),
      child: Icon(_icon(row['name'] as String), size: strong ? 23 : 20, fill: 1, color: strong || p.isDark ? Colors.white : Charts.blue),
    );
    Widget amount(int v, double size) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Text(_dinars(v), maxLines: 1, style: TypeScale.plex(size, weight: FontWeight.w700).copyWith(color: p.ink, height: 1.2, fontFeatures: const [FontFeature.tabularFigures()])),
    );
    Widget name(Json row) => Text(trServer(row['name'] as String), maxLines: 2, overflow: TextOverflow.ellipsis, style: TypeScale.h3.copyWith(height: 1.25));
    Widget arrow(String key) => Icon(_open.contains(key) ? Symbols.expand_less_rounded : Symbols.expand_more_rounded, size: 20, color: AppColors.muted);
    Widget curve(Json row, double height) => ExcludeSemantics(child: Sparkline(_values(row).take(done).toList(), color: Charts.main, height: height));
    String under(Json row) => '${tr('{0} vendus', [qty(row)])} · ${part(row['amount'] as int)}';

    /// Toute la largeur du téléphone : la courbe à côté du nom.
    Widget large(({String key, Json row, List<Json> items}) c) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            icon(c.row, strong: true),
            const SizedBox(width: Space.s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  name(c.row),
                  Text(under(c.row), style: TypeScale.small),
                ],
              ),
            ),
            const SizedBox(width: Space.s),
            SizedBox(width: 92, child: curve(c.row, 34)),
          ],
        ),
        const SizedBox(height: Space.xs),
        Row(
          children: [
            Expanded(child: amount(c.row['amount'] as int, 26)),
            const SizedBox(width: Space.xs),
            _move(c.row, done),
            const SizedBox(width: Space.xxs),
            arrow(c.key),
          ],
        ),
      ],
    );

    /// Une case de la grille.
    Widget small(({String key, Json row, List<Json> items}) c, {required bool strong, required bool withCurve}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            icon(c.row, strong: strong),
            const SizedBox(width: Space.xxs),
            Expanded(
              child: Align(alignment: AlignmentDirectional.centerEnd, child: _move(c.row, done)),
            ),
            arrow(c.key),
          ],
        ),
        const SizedBox(height: Space.xs),
        name(c.row),
        const SizedBox(height: 2),
        amount(c.row['amount'] as int, withCurve ? 24 : 20),
        Text(under(c.row), style: TypeScale.small),
        if (withCurve) ...[const SizedBox(height: Space.xs), curve(c.row, 32)],
      ],
    );

    Widget card(({String key, Json row, List<Json> items}) c, Widget child) => Semantics(
      button: true,
      expanded: _open.contains(c.key),
      child: CardBox(padding: const EdgeInsets.all(14), selected: _open.contains(c.key), onTap: () => _toggle(c.key), child: child),
    );

    Widget articles(({String key, Json row, List<Json> items}) c) => CardBox(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: name(c.row)),
              const SizedBox(width: Space.s),
              Text(pace(c.row), style: TypeScale.small),
            ],
          ),
          for (final i in c.items) ...[
            const Divider(height: Space.m),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(i['name'] as String, maxLines: 2, overflow: TextOverflow.ellipsis, style: TypeScale.body),
                      Text('${tr('{0} vendus', [qty(i)])} · ${pace(i)}', style: TypeScale.small),
                    ],
                  ),
                ),
                const SizedBox(width: Space.s),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _dinars((i['amount'] as num).toInt()),
                      style: TypeScale.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                    Text(part((i['amount'] as num).toInt()), style: TypeScale.small),
                  ],
                ),
                const SizedBox(width: Space.xs),
                SizedBox(
                  width: 66,
                  child: Align(alignment: AlignmentDirectional.centerEnd, child: _move(i, done)),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, box) {
        final phone = box.maxWidth < 560;
        final columns = phone ? 2 : (box.maxWidth >= 960 ? 4 : 3);
        // Sur un téléphone : les premières en grand, les autres deux par deux, sans case seule à la fin
        final big = !phone ? 0 : (categories.length <= 4 ? categories.length : (categories.length.isOdd ? 3 : 2));
        final rows = <Widget>[
          for (final c in categories.take(big)) ...[card(c, large(c)), if (_open.contains(c.key)) articles(c)],
        ];
        for (var i = big; i < categories.length; i += columns) {
          final line = categories.sublist(i, i + columns > categories.length ? categories.length : i + columns);
          rows
            ..add(
              EqualRow(
                columns: columns,
                gap: Space.s,
                spans: [for (final _ in line) 1],
                children: [for (final c in line) card(c, small(c, strong: !phone, withCurve: !phone))],
              ),
            )
            ..addAll([
              for (final c in line)
                if (_open.contains(c.key)) articles(c),
            ]);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, w) in rows.indexed) ...[if (i > 0) const SizedBox(height: Space.s), w],
          ],
        );
      },
    );
  }

  // ---- Le calendrier : une case par jour, à toucher pour voir ce qui s'est vendu ----

  Widget _calendar(List<Json> columns, Json r, List<Json> groups, List<int> sales, int average, int top, String running) {
    final month = _view == 'month';
    String key(int i) => columns[i]['key'] as String;
    HeatDay day(int i) => (
      key: key(i),
      label: month ? '${DateTime.parse(key(i)).day}' : trServer(columns[i]['label'] as String),
      value: sales[i],
      amount: _money(sales[i]).replaceAll(' ', '\u202f'),
      spoken: sales[i] > 0 ? '${date(key(i), weekday: true)}, ${_dinars(sales[i])}' : date(key(i), weekday: true),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 860;
        final asked = _openDay == null ? -1 : [for (var i = 0; i < columns.length; i++) key(i)].indexOf(_openDay!);
        // Sur un grand écran, la place du détail est déjà là : le meilleur jour s'y montre
        final open = asked >= 0 ? asked : (wide ? top : -1);
        final calendar = HeatCalendar(
          days: [
            // Mois : dans l'ordre du calendrier ; un jour sur 12 mois : le plus récent d'abord
            if (month)
              for (var i = 0; i < columns.length; i++) day(i)
            else
              for (var i = columns.length - 1; i >= 0; i--)
                if (sales[i] > 0) day(i),
          ],
          heads: month ? [for (var i = 1; i <= 7; i++) shortDay(i)] : null,
          lead: month && columns.isNotEmpty ? DateTime.parse(key(0)).weekday - 1 : 0,
          columns: month ? 7 : (box.maxWidth < 560 ? 5 : 8),
          running: running,
          selected: open < 0 ? null : key(open),
          onTap: (k) => setState(() {
            _openDay = _openDay == k ? null : k;
            _wholeDay = false;
          }),
        );
        final detail = open < 0 ? Text(tr('Touchez un jour pour voir ce qui s\'est vendu.'), style: TypeScale.small) : _day(key(open), open, r, groups, sales[open], average);
        return CardBox(
          padding: EdgeInsets.all(wide ? Space.l : Space.s),
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: calendar),
                    const SizedBox(width: Space.xl),
                    Expanded(flex: 2, child: detail),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    calendar,
                    SizedBox(height: open < 0 ? Space.xs : Space.m),
                    detail,
                  ],
                ),
        );
      },
    );
  }

  /// Ce qui s'est vendu un jour : le montant face à la moyenne, puis les articles du plus au moins vendu.
  Widget _day(String iso, int i, Json r, List<Json> groups, int sold, int average) {
    final p = Palette.current;
    final items = [
      for (final g in groups)
        for (final c in (g['categories'] as List).cast<Json>())
          for (final a in (c['items'] as List).cast<Json>())
            if (_values(a)[i] > 0) (name: a['name'] as String, order: a['weighed'] == true ? _values(a)[i] / 1000 : _values(a)[i], qty: qtyOf(a, _values(a)[i])),
    ]..sort((a, b) => b.order.compareTo(a.order));
    final gap = average > 0 ? ((sold / average - 1) * 100).round() : 0;
    int of(String key) => ((r[key] as List)[i] as num).toInt();
    final food = of('food'), drinks = of('drinks');
    final shown = _wholeDay ? items : items.take(8).toList();
    Widget pair(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TypeScale.body)),
          const SizedBox(width: Space.s),
          Text(
            value,
            style: TypeScale.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ],
      ),
    );
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_capital(date(iso, long: true, weekday: true)), style: TypeScale.small),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(_dinars(sold), style: TypeScale.plex(26, weight: FontWeight.w700).copyWith(color: p.ink)),
            ),
            if (average > 0)
              Text(switch (gap) {
                > 0 => tr('{0} de plus que la moyenne', [ltr('$gap\u00a0%')]),
                < 0 => tr('{0} de moins que la moyenne', [ltr('${-gap}\u00a0%')]),
                _ => tr('Dans la moyenne'),
              }, style: TypeScale.small),
            if (trade.splitsByFamily) ...[
              const Divider(height: Space.m),
              if (food > 0) pair(trade['food'], _dinars(food)),
              if (drinks > 0) pair(tr('Boissons'), _dinars(drinks)),
              if (sold - food - drinks > 0) pair(tr('Autres'), _dinars(sold - food - drinks)),
            ],
            if (items.isNotEmpty) ...[
              const Divider(height: Space.m),
              Text(tr('Quantités vendues ce jour'), style: TypeScale.small),
              for (final a in shown) pair(a.name, a.qty),
              if (items.length > shown.length)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(onPressed: () => setState(() => _wholeDay = true), child: Text(tr('Voir les {0} autres', ['${items.length - shown.length}']))),
                ),
            ],
          ],
        ),
      ),
    );
  }

  // ---- Le tableau : une colonne par jour, mois ou date, le total en premier ----

  Widget _grid(Json r, List<Json> groups, List<String> headers, List<int> sales, int done) {
    List<int> ints(Object? v) => (v as List).map((e) => (e as num).toInt()).toList();
    final total = r['total'] as int, average = r['average'] as int;
    String share(int part) => total > 0 ? '${decimal(part / total * 100, digits: 0)} %' : '';
    List<String> pcts(Object? v) => (v as List).map((e) => e == null ? '' : '${decimal(e as num, digits: 0)} %').toList();
    // Les jours à venir restent hors du tableau
    var shown = sales.length;
    while (shown > 1 && sales[shown - 1] == 0) {
      shown--;
    }
    _Row money(String label, String key, String sum) => _Row(label, ints(r[key]).map(_money).toList(), _money(r[sum] as int), '', _Kind.item);
    // Sur un téléphone, la moyenne passe au bout : les premiers jours se voient sans défiler
    final narrow = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    final rows = <_Row>[
      _Row(tr('Ventes en dinars'), sales.map(_money).toList(), _money(total), _money(average), _Kind.revenue),
      if (trade.splitsByFamily) ...[
        money(trade['food'], 'food', 'foodTotal'),
        _Row(tr('Part : {0}', [trade['food']]), pcts(r['foodShare']), share(r['foodTotal'] as int), '', _Kind.sub),
        money(tr('Boissons'), 'drinks', 'drinksTotal'),
        _Row(tr('Part : {0}', [tr('Boissons')]), pcts(r['drinksShare']), share(r['drinksTotal'] as int), '', _Kind.sub),
      ],
      _Row(tr('Quantités'), const [], '', '', _Kind.section),
    ];
    for (final g in groups) {
      for (final c in (g['categories'] as List).cast<Json>()) {
        final key = _keyOf(g, c);
        rows.add(_Row(trServer(c['name'] as String), [for (final v in ints(c['values'])) '$v'], decimal(c['total'] as num, digits: 0), decimal(c['average'] as num), _Kind.category, key: key));
        if (!_open.contains(key)) continue;
        for (final i in (c['items'] as List).cast<Json>()) {
          final weighed = i['weighed'] == true;
          rows.add(
            _Row(
              i['name'] as String,
              [for (final n in ints(i['values'])) n == 0 ? '0' : (weighed ? qtyOf(i, n) : '$n')],
              weighed ? qtyOf(i, i['total'] as num) : decimal(i['total'] as num, digits: 0),
              weighed ? qtyOf(i, i['average'] as num) : decimal(i['average'] as num),
              _Kind.item,
            ),
          );
        }
      }
    }
    // Mois : le plus récent d'abord, il se voit sans défiler
    final order = [for (var i = 0; i < shown; i++) _view == 'year' ? shown - 1 - i : i];
    return LayoutBuilder(
      builder: (context, box) => CardBox(
        padding: EdgeInsets.zero,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: narrow ? 122 : 220,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _cell(tr('Produit'), _Kind.header, name: true),
                  for (final row in rows)
                    InkWell(
                      onTap: row.key == null ? null : () => _toggle(row.key!),
                      child: _cell(row.label, row.kind, name: true, open: row.key == null ? null : _open.contains(row.key)),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Scrollbar(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _cell(tr('Total'), _Kind.header, wide: true),
                          if (!narrow) _cell(tr('Moyenne'), _Kind.header, wide: true),
                          for (final i in order) _cell(headers[i].replaceFirst(' ', '\n'), _Kind.header),
                          if (narrow) _cell(tr('Moyenne'), _Kind.header, wide: true),
                        ],
                      ),
                      for (final row in rows)
                        Row(
                          children: [
                            _cell(row.total, row.kind, wide: true),
                            if (!narrow) _cell(row.average, row.kind, wide: true),
                            for (final i in order)
                              _cell(
                                i < row.values.length ? row.values[i] : '',
                                row.kind,
                                // La période en cours reste sans couleur : elle n'est pas finie
                                fill: row.kind == _Kind.revenue && i < done ? _level(sales[i], average) : null,
                              ),
                            if (narrow) _cell(row.average, row.kind, wide: true),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cell(String text, _Kind kind, {bool name = false, bool wide = false, bool? open, Color? fill}) {
    final p = Palette.current;
    final header = kind == _Kind.header;
    final bg = fill ?? (header || kind == _Kind.section || wide ? p.surfaceAlt : null);
    final bold = wide && kind != _Kind.sub || header || kind == _Kind.section || kind == _Kind.category || kind == _Kind.revenue;
    final side = BorderSide(color: AppColors.line, width: 1);
    return Container(
      width: name ? null : (wide ? 82 : _cellWidth),
      height: header ? 48 : _rowHeight,
      alignment: name ? AlignmentDirectional.centerStart : (header ? Alignment.center : AlignmentDirectional.centerEnd),
      padding: EdgeInsetsDirectional.only(start: name && (kind == _Kind.item || kind == _Kind.sub) ? Space.m : Space.xs, end: Space.xs),
      decoration: BoxDecoration(
        color: bg,
        border: BorderDirectional(bottom: side, end: kind == _Kind.section && !name ? BorderSide.none : side),
      ),
      child: Row(
        mainAxisSize: name ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (open != null) Icon(open ? Symbols.arrow_drop_down_rounded : Symbols.arrow_right_rounded, size: 20, color: AppColors.text),
          Flexible(
            child: Text(
              text == '0' ? '·' : text,
              maxLines: header ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              textAlign: header && !name ? TextAlign.center : null,
              style: TypeScale.small.copyWith(
                color: fill != null ? _ink : (text == '0' ? AppColors.faint : (kind == _Kind.sub ? AppColors.muted : AppColors.text)),
                fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Montants en dinars sans millimes : un tableau se lit mieux ainsi
  static String _money(int millimes) => millimes == 0 ? '0' : decimal(millimes / 1000, digits: 0);

  Future<void> _export() async {
    final api = SessionScope.api(context);
    try {
      final bytes = await api.bytes('/api/analytics/table', {..._query, 'format': 'csv'});
      final name =
          'mhasbi-ventes-${_view == 'month'
              ? (_month ?? 'mois')
              : _view == 'year'
              ? '12-mois'
              : _weekdays[_weekday - 1].toLowerCase()}.csv';
      if (downloadFile(bytes, name, 'text/csv')) {
        if (mounted) showDone(context, tr('{0} enregistré dans vos téléchargements.', [name]));
        return;
      }
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'text/csv', name: name)],
          fileNameOverrides: [name],
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }
}

enum _Kind { header, revenue, section, sub, category, item }

class _Row {
  _Row(this.label, this.values, this.total, this.average, this.kind, {this.key});

  final String label;
  final List<String> values;
  final String total;
  final String average;
  final _Kind kind;
  final String? key;
}

/// Le propriétaire range chaque catégorie de la carte dans Cuisine, Boissons ou Autres
/// (sinon elle est reconnue d'après son nom).
class _CategoryFamiliesDialog extends StatefulWidget {
  const _CategoryFamiliesDialog();

  @override
  State<_CategoryFamiliesDialog> createState() => _CategoryFamiliesDialogState();
}

class _CategoryFamiliesDialogState extends State<_CategoryFamiliesDialog> {
  Json? _data;
  bool _changed = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_data == null) _load();
  }

  Future<void> _load() async {
    try {
      final d = await SessionScope.api(context).get('/api/article-categories') as Json;
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _set(String category, String? family) async {
    try {
      final d = await SessionScope.api(context).put('/api/article-categories/family', {'category': category, 'family': family}) as Json;
      if (!mounted) return;
      setState(() {
        _data = d;
        _changed = true;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = ((_data?['categories'] as List?) ?? const []).cast<Json>();
    final families = ((_data?['families'] as List?) ?? const ['Cuisine', 'Boissons', 'Autres']).cast<String>();
    return AlertDialog(
      title: Text(tr('Familles des catégories')),
      content: SizedBox(
        width: 460,
        child: _data == null && _error == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                shrinkWrap: true,
                children: [
                  Text(tr('Choisissez la famille de chaque catégorie. « Auto » la reconnaît d\'après son nom.'), style: TypeScale.small),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_error!, style: TypeScale.small.copyWith(color: AppColors.danger)),
                    ),
                  if (rows.isEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(tr('Aucune catégorie.'))),
                  for (final r in rows)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Expanded(child: Text(trServer(r['category'] as String))),
                          DropdownButton<String>(
                            value: r['chosen'] == true ? r['family'] as String : '',
                            underline: const SizedBox.shrink(),
                            items: [
                              DropdownMenuItem(value: '', child: Text(tr('Auto ({0})', [trade.family(r['guessed'] as String)]))),
                              for (final f in families) DropdownMenuItem(value: f, child: Text(trade.family(f))),
                            ],
                            onChanged: (v) => _set(r['category'] as String, v == null || v.isEmpty ? null : v),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context, _changed), child: Text(tr('Fermer')))],
    );
  }
}
