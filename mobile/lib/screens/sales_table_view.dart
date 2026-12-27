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
import '../ui/night.dart';
import '../ui/widgets.dart';
import 'earnings_board.dart';

/// Tableaux des ventes comme dans le classeur Excel d'un restaurant : quantités vendues par produit,
/// rangées par catégorie : une liste avec statut et tendance, puis le détail par jour d'un mois, par mois, ou par jour de la semaine
/// (tous les lundis de l'année et leur moyenne). En tête : chiffre d'affaires, part cuisine et part boissons.
class SalesTableView extends StatefulWidget {
  const SalesTableView({super.key, this.joined = true});

  /// Rien entre le bandeau et ce tableau : le bleu nuit se prolonge.
  final bool joined;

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

  /// Un mois compte six chiffres, un jour quatre : les colonnes suivent.
  double get _cellWidth => _view == 'year' ? 74 : 58;
  static const _rowHeight = 38.0;
  static const _weekdays = ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'];

  Map<String, String> get _query => {'view': _view, if (_view == 'month' && _month != null) 'month': _month!, if (_view == 'weekday') 'weekday': '$_weekday'};

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NightHero(
          above: widget.joined ? NightHero.gap(context) + Space.m : 0,
          last: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: NightTabs<String>(
                  items: [('month', tr('Un mois')), ('year', tr('12 mois')), ('weekday', tr('Un jour'))],
                  selected: _view,
                  onSelect: (v) => setState(() => _view = v),
                ),
              ),
              const SizedBox(height: Space.xs),
              Row(
                children: [
                  if (_view == 'month' && _month != null) ...[
                    IconButton(onPressed: () => setState(() => _month = shiftMonth(_month!, -1)), icon: const Icon(Symbols.chevron_left_rounded), tooltip: tr('Mois précédent')),
                    Flexible(
                      child: Text(monthLabel(_month!), maxLines: 1, overflow: TextOverflow.ellipsis, style: TypeScale.h3.copyWith(color: Colors.white)),
                    ),
                    IconButton(
                      onPressed: _month!.compareTo(currentMonth()) >= 0 ? null : () => setState(() => _month = shiftMonth(_month!, 1)),
                      icon: const Icon(Symbols.chevron_right_rounded),
                      tooltip: tr('Mois suivant'),
                    ),
                  ],
                  if (_view == 'weekday')
                    DropdownButton<int>(
                      value: _weekday,
                      underline: const SizedBox.shrink(),
                      dropdownColor: Palette.current.hero,
                      iconEnabledColor: Colors.white,
                      style: TypeScale.h3.copyWith(color: Colors.white),
                      items: [for (var i = 1; i <= 7; i++) DropdownMenuItem(value: i, child: Text(tr(_weekdays[i - 1])))],
                      onChanged: (v) => setState(() => _weekday = v ?? _weekday),
                    ),
                  const Spacer(),
                  IconButton(onPressed: _export, icon: const Icon(Symbols.download_rounded), tooltip: tr('Exporter pour Excel')),
                ],
              ),
            ],
          ),
        ),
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
        NightHero(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NightFigure(
                label: switch (_view) {
                  'year' => tr('Ventes sur 12 mois'),
                  'weekday' => tr('Ventes de ce jour sur 12 mois'),
                  _ => tr('Ventes du mois'),
                },
                money: total,
              ),
              if (sales.length > 1 && total > 0) ...[
                const SizedBox(height: Space.m),
                TrendChart(
                  onNight: true,
                  // Les jours sans vente (fermés ou à venir) ne sont pas tracés
                  values: [for (final v in sales) v == 0 ? null : v.toDouble()],
                  compare: [for (final _ in sales) average.toDouble()],
                  labels: headers,
                  format: dtShort,
                  valueLabel: tr('Vendu'),
                  compareLabel: tr('Moyenne'),
                  unfinished: columns.isNotEmpty && sales.last > 0 && (columns.last['key'] as String).compareTo(running) >= 0,
                  height: 150,
                  semantics: tr('Chiffre d\'affaires TTC'),
                ),
                const SizedBox(height: Space.xs),
                Text(tr('Trait pointillé : la moyenne.'), style: TypeScale.small.copyWith(color: NightFigure.soft)),
              ],
            ],
          ),
        ),
        const SizedBox(height: Space.s),
        if (total > 0) ...[
          BlueTiles(
            tiles: [
              (
                icon: Symbols.emoji_events_rounded,
                label: switch (_view) {
                  'year' => tr('Meilleur mois : {0}', [headers[top]]),
                  _ => tr('Meilleur jour : {0}', [headers[top]]),
                },
                value: dtWhole(sales[top]),
                note: null,
                onTap: null,
              ),
              (icon: Symbols.equalizer_rounded, label: _view == 'year' ? tr('Moyenne par mois') : tr('Moyenne par jour'), value: dtWhole(average), note: null, onTap: null),
            ],
          ),
          const SizedBox(height: Space.m),
        ],
        if (_view == 'month' && _month != null && total > 0 && _seesMoney) ...[
          BentoPanel(
            title: tr('Quels produits rapportent le plus ?'),
            trailing: Text(tr('marge du mois'), style: TypeScale.small),
            child: ProfitableProducts(key: ValueKey('profit_${_month}_$_families'), month: _month!),
          ),
          const SizedBox(height: Space.m),
        ],
        if (_view == 'year' && total > 0) ...[
          SectionTitle(tr('Mois par mois')),
          Text(tr('Du plus récent au plus ancien. Touchez un mois pour voir son détail.'), style: TypeScale.small),
          const SizedBox(height: Space.xs),
          _months(columns, r, (data['groups'] as List).cast<Json>(), sales, top, done),
          const SizedBox(height: Space.m),
        ],
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final f in ['', 'Cuisine', 'Boissons', 'Autres'])
              if (f.isEmpty || trade.splitsByFamily && (data['groups'] as List).any((g) => (g as Json)['family'] == f)) FilterPill(label: f.isEmpty ? tr('Tout') : trade.family(f), selected: _family == f, onTap: () => setState(() => _family = f)),
            if (trade.splitsByFamily && (SessionScope.of(context).me?.isOwner ?? false))
              TextButton.icon(
                onPressed: () async {
                  final changed = await showDialog<bool>(context: context, builder: (_) => const _CategoryFamiliesDialog());
                  if (changed == true && mounted) setState(() => _families++);
                },
                icon: const Icon(Symbols.category_rounded),
                label: Text(tr('Familles des catégories')),
              ),
            if (keys.isNotEmpty)
              TextButton.icon(
                onPressed: () => setState(() => allOpen ? _open.clear() : _open.addAll(keys)),
                icon: Icon(allOpen ? Symbols.unfold_less_rounded : Symbols.unfold_more_rounded),
                label: Text(allOpen ? tr('Fermer tout') : tr('Voir tous les articles')),
              ),
          ],
        ),
        const SizedBox(height: Space.xs),
        SectionTitle(tr('Ce qui se vend')),
        Text(
          [
            tr('Touchez une catégorie pour voir ses articles.'),
            switch (_view) {
              'year' => tr('Statut : les 3 derniers mois finis face aux 3 mois d\'avant.'),
              'weekday' => tr('Statut : les 4 dernières dates face aux 4 d\'avant.'),
              _ => tr('Statut : les 7 derniers jours finis face aux 7 jours d\'avant.'),
            },
          ].join(' '),
          style: TypeScale.small,
        ),
        const SizedBox(height: Space.xs),
        _summary(groups, done),
        const SizedBox(height: Space.m),
        SectionTitle(switch (_view) {
          'year' => tr('Quantités par mois'),
          'weekday' => tr('Date par date'),
          _ => tr('Jour par jour'),
        }),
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
    );
  }

  // Couleurs pleines des statuts, avec un texte foncé dessus
  static const _up = Color(0xFF9DBBF5), _flat = Color(0xFFE6ECFA), _down = Color(0xFFFFE08A), _ink = Color(0xFF14203F);

  static Color? _level(num value, num reference) => reference <= 0 || value <= 0 ? null : (value >= reference * 1.05 ? _up : (value <= reference * 0.95 ? _down : _flat));

  Widget _legend() => Wrap(
    spacing: Space.s,
    runSpacing: Space.xxs,
    children: [
      for (final (color, label) in [(_up, tr('Au-dessus de la moyenne')), (_flat, tr('Dans la moyenne')), (_down, tr('En dessous'))])
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 12, height: 12, color: color),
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

  static Color _familyColor(String family) => switch (family) {
    'Cuisine' => Charts.blue,
    'Boissons' => Charts.gold,
    _ => Charts.sky,
  };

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
    String money(int v) => '${_money(v)} ${lang.isStandard ? 'د.ت' : 'DT'}'.replaceAll(' ', '\u00a0');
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

  // ---- La liste : ce qui se vend, du plus fort au plus faible ----

  Widget _summary(List<Json> groups, int done) {
    int of(Json x) => _byQuantity ? (x['total'] as num).toInt() : (x['amount'] as num).toInt();
    // Les grammes d'un article au poids se comparent en kilos aux pièces des autres
    num rank(Json x) => _byQuantity && x['weighed'] == true ? of(x) / 1000 : of(x);
    final categories = <({String key, String family, Json row, List<Json> items})>[
      for (final g in groups)
        for (final c in (g['categories'] as List).cast<Json>())
          (
            key: _keyOf(g, c),
            family: g['family'] as String,
            row: {...c, 'amount': (c['items'] as List).cast<Json>().fold<int>(0, (n, i) => n + (i['amount'] as num).toInt())},
            items: [...(c['items'] as List).cast<Json>()]..sort((a, b) => rank(b).compareTo(rank(a))),
          ),
    ]..sort((a, b) => rank(b.row).compareTo(rank(a.row)));
    final all = categories.fold<int>(0, (n, c) => n + (c.row['amount'] as int));
    final pieces = categories.fold<int>(0, (n, c) => n + (c.row['total'] as num).toInt());
    final p = Palette.current;
    final families = trade.splitsByFamily;

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 760;
        Widget end(double width, Widget child) => SizedBox(
          width: width,
          child: Align(alignment: AlignmentDirectional.centerEnd, child: child),
        );
        Widget line({required Widget name, String rank = '', String family = '', Widget? status, required Widget amount, Widget? qty, Widget? average, Widget? part, Widget? trend, double height = 46}) => SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                SizedBox(
                  width: 40,
                  child: Center(child: Text(rank, style: TypeScale.small)),
                )
              else
                const SizedBox(width: Space.s),
              Expanded(
                child: Align(alignment: AlignmentDirectional.centerStart, child: name),
              ),
              if (wide && families)
                SizedBox(
                  width: 92,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(family, style: TypeScale.small),
                  ),
                ),
              SizedBox(width: wide ? 124 : 92, child: status),
              end(wide ? 116 : 96, amount),
              if (wide) SizedBox(width: 130, child: Center(child: trend)),
              if (wide) end(76, qty ?? const SizedBox.shrink()),
              if (wide) end(80, average ?? const SizedBox.shrink()),
              if (wide) end(62, part ?? const SizedBox.shrink()),
              SizedBox(width: wide ? Space.m : Space.s),
            ],
          ),
        );
        Widget head(String label, {bool? quantity}) {
          final on = quantity == _byQuantity;
          final text = Text(
            label,
            maxLines: 1,
            style: TypeScale.small.copyWith(fontWeight: FontWeight.w600, color: on ? p.ink : AppColors.muted),
          );
          if (quantity == null) return text;
          return InkWell(
            onTap: () => setState(() => _byQuantity = quantity),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: text),
                  if (on) Icon(Symbols.arrow_downward_rounded, size: 14, color: p.ink),
                ],
              ),
            ),
          );
        }

        Widget number(String text, {bool strong = false, bool muted = false}) => Text(
          text,
          maxLines: 1,
          style: TypeScale.body.copyWith(fontWeight: strong ? FontWeight.w600 : FontWeight.w400, color: muted ? AppColors.muted : AppColors.text, fontFeatures: const [FontFeature.tabularFigures()]),
        );
        String money(int v) => v == 0 ? '–' : '${_money(v)} ${lang.isStandard ? 'د.ت' : 'DT'}'.replaceAll(' ', '\u00a0');
        String part(int v) => all > 0 ? '${decimal(v / all * 100, digits: 0)}\u00a0%' : '';
        String qty(Json x) => x['weighed'] == true ? qtyOf(x, x['total'] as num) : decimal(x['total'] as num, digits: 0);
        String average(Json x) => x['weighed'] == true ? qtyOf(x, x['average'] as num) : decimal(x['average'] as num);
        // Sur un téléphone, la quantité se lit sous le montant
        Widget amount(Json x, {bool strong = false}) => wide
            ? number(money((x['amount'] as num).toInt()), strong: strong)
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  number(money((x['amount'] as num).toInt()), strong: strong),
                  Text(tr('{0} vendus', [qty(x)]), maxLines: 1, style: TypeScale.small),
                ],
              );
        List<int> values(Json x) => (x['values'] as List).map((e) => (e as num).toInt()).toList();
        Widget status(Json x) {
          final change = _change(values(x), done);
          final (color, label) = change == null
              ? (p.surfaceAlt, tr('Peu de recul'))
              : change >= 5
              ? (_up, tr('En hausse'))
              : change <= -5
              ? (_down, tr('En baisse'))
              : (_flat, tr('Stable'));
          final ink = change == null ? AppColors.muted : _ink;
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 0.5),
            color: color,
            alignment: Alignment.center,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  style: TypeScale.small.copyWith(color: ink, fontWeight: FontWeight.w600),
                ),
                if (change != null)
                  Text(
                    '${change > 0 ? '+' : ''}${decimal(change, digits: 0)}\u00a0%'.replaceFirst('-', '−'),
                    textDirection: TextDirection.ltr,
                    style: TypeScale.small.copyWith(color: ink),
                  ),
              ],
            ),
          );
        }

        Widget trend(Json x) {
          final v = values(x).take(done).toList();
          return ExcludeSemantics(
            child: CustomPaint(
              size: const Size(106, 24),
              painter: _DotLine(v.length > 10 ? v.sublist(v.length - 10) : v, Charts.blue, rtl: Directionality.of(context) == TextDirection.rtl),
            ),
          );
        }

        Widget tag(String family) => Container(
          width: 4,
          height: 22,
          margin: const EdgeInsetsDirectional.only(end: Space.xs),
          color: _familyColor(family),
        );

        return CardBox(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: p.surfaceAlt,
                child: line(
                  rank: '#',
                  name: head(tr('Catégorie')),
                  family: tr('Famille'),
                  status: Center(child: head(tr('Statut'))),
                  amount: head(tr('Ventes'), quantity: false),
                  trend: head(tr('Tendance')),
                  part: head(tr('Part')),
                  qty: head(tr('Vendus'), quantity: true),
                  average: head(_view == 'year' ? tr('Par mois') : tr('Par jour')),
                ),
              ),
              for (final (n, c) in categories.indexed) ...[
                const Divider(height: 1),
                Semantics(
                  button: true,
                  expanded: _open.contains(c.key),
                  child: InkWell(
                    onTap: () => _toggle(c.key),
                    child: line(
                      rank: '${n + 1}',
                      height: wide ? 46 : 54,
                      name: Row(
                        children: [
                          tag(c.family),
                          Flexible(
                            child: Text(
                              trServer(c.row['name'] as String),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TypeScale.body.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          Icon(_open.contains(c.key) ? Symbols.expand_less_rounded : Symbols.expand_more_rounded, size: 18, color: AppColors.muted),
                        ],
                      ),
                      family: trade.family(c.family),
                      status: status(c.row),
                      amount: amount(c.row, strong: true),
                      trend: trend(c.row),
                      part: number(part(c.row['amount'] as int), muted: true),
                      qty: number(qty(c.row)),
                      average: number(average(c.row)),
                    ),
                  ),
                ),
                if (_open.contains(c.key))
                  for (final i in c.items) ...[
                    const Divider(height: 1),
                    line(
                      height: wide ? 46 : 54,
                      name: Padding(
                        padding: const EdgeInsetsDirectional.only(start: 12),
                        child: Text(i['name'] as String, maxLines: 2, overflow: TextOverflow.ellipsis, style: TypeScale.body),
                      ),
                      status: status(i),
                      amount: amount(i),
                      trend: trend(i),
                      part: number(part((i['amount'] as num).toInt()), muted: true),
                      qty: number(qty(i)),
                      average: number(average(i)),
                    ),
                  ],
              ],
              ColoredBox(
                color: AppColors.accentSoft,
                child: line(
                  name: Text(tr('Total'), style: TypeScale.body.copyWith(fontWeight: FontWeight.w600)),
                  amount: number(money(all), strong: true),
                  qty: number(decimal(pieces, digits: 0), strong: true),
                ),
              ),
            ],
          ),
        );
      },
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

/// Petite courbe à points d'une ligne du tableau.
class _DotLine extends CustomPainter {
  _DotLine(this.values, this.color, {required this.rtl});

  final List<int> values;
  final Color color;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final low = values.reduce((a, b) => a < b ? a : b), high = values.reduce((a, b) => a > b ? a : b);
    const r = 2.4;
    Offset at(int i) {
      final x = r + (size.width - 2 * r) * i / (values.length - 1);
      final y = high == low ? size.height / 2 : r + (size.height - 2 * r) * (high - values[i]) / (high - low);
      return Offset(rtl ? size.width - x : x, y);
    }

    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    for (var i = 0; i < values.length; i++) {
      canvas.drawCircle(at(i), r, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_DotLine old) => old.values != values || old.color != color || old.rtl != rtl;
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
