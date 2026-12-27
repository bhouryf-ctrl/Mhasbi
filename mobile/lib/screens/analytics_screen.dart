import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart' show BandAction;
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/list_table.dart';
import '../ui/trend.dart';
import '../ui/widgets.dart';
import 'analytics_tiles.dart';
import 'decisions_view.dart';
import 'earnings_board.dart';
import 'forecast_view.dart';
import 'menu_calendar_views.dart';
import 'team_goals_screen.dart';
import 'profit_view.dart';
import 'sales_report_view.dart';
import 'sales_table_view.dart';
import 'sales_types_view.dart';
import 'server_sales_view.dart';
import 'team_report_view.dart';
import 'home_shell.dart';

/// Espace « Analyses » : les ventes produit par produit sur un an, la tendance du mois,
/// la moyenne de chaque jour de la semaine et les objectifs du jour à donner aux serveurs.
class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key, this.initialView = 'overview'});

  final String initialView;

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  String get _view => widget.initialView;
  String _category = '';
  String _sort = 'amount';
  String _search = '';
  final _loader = GlobalKey<LoaderState<Json>>();

  /// Titre et phrase de la vue ouverte ; les autres vues sont dans le menu Analyses.
  (String, String) get _head => switch (_view) {
    'products' => (tr('Produits et tendances'), tr('Chaque produit mois par mois')),
    'goals' => (tr('Objectifs du jour'), tr('Ventes attendues par personne')),
    'types' => (tr('Types et saisons'), tr('Ventes par type d\'article, été et hiver')),
    'profit' => (tr('Marges'), tr('Marge réelle par article')),
    'matrix' => (tr('Classement des articles'), tr('Les articles à garder, à pousser ou à revoir')),
    'team' => (tr('Équipe et prévision'), tr('Marge, ventes par heure, ventes attendues')),
    'forecast' => (tr('Prochains jours'), tr('Objectif, quantités à préparer et stock à commander')),
    'servers' => (tr('Ventes par serveur'), tr('D\'après les tables affectées à chacun')),
    'calendar' => (tr('Calendrier tunisien'), tr('Les fêtes et saisons qui changent vos ventes')),
    'report' => (tr('Comparaisons et conseils'), tr('Comparer les jours, semaines, mois, années ; pistes pour vendre plus')),
    'table' => (tr('Tableaux des ventes'), tr('Jour par jour, mois par mois, par jour de la semaine')),
    'decisions' => (tr('Décisions à confirmer'), tr('Propositions de Mhasbi')),
    _ => (tr('Analyses des ventes'), tr('Ce qui se vend, quand, et ce que cela rapporte')),
  };

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final me = SessionScope.of(context).me;
    final imports = [
      if (me?.canManage ?? false) TextButton.icon(onPressed: () => _import(_loader.currentState!.reload), icon: const Icon(Symbols.upload_file_rounded), label: Text(tr('Importer un historique'))),
    ];
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Loader<Json>(
          key: _loader,
          load: () async => await api.get('/api/analytics/sales') as Json,
          builder: (context, data, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ScreenList(
              children: [
                // Vue d'ensemble : les raccourcis de l'espace ; ailleurs, le bouton de la page
                if (_view == 'overview') SpaceHero(title: _head.$1, sentence: _head.$2, extra: [if (me?.canManage ?? false) BandAction(icon: Symbols.upload_file_rounded, label: tr('Importer'), onTap: () => _import(reload))]) else PageHeader(title: _head.$1, subtitle: _head.$2, actions: imports),
                const SizedBox(height: Space.m),
                if (data['asOf'] != null && data['asOf'] != isoDate(DateTime.now()) && !(data['months'] as List).every((m) => (m as Json)['revenue'] == 0))
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: Notice(tr('Pas de vente depuis plus d\'un mois : les analyses s\'arrêtent au dernier jour de vente, le {0}.', [date(data['asOf'] as String, long: true)]), tone: Tone.info),
                  ),
                if ((data['months'] as List).every((m) => (m as Json)['revenue'] == 0)) ...[
                  Notice(
                    tr(
                      'Aucune vente enregistrée pour l\'instant. Les ventes comptées chaque jour apparaissent ici ; vous pouvez aussi importer un historique Excel (Date, Produit, Catégorie, Quantité, Prix TTC).',
                    ),
                    tone: Tone.info,
                  ),
                  if (me?.canManage ?? false) ...[
                    const SizedBox(height: Space.m),
                    Center(
                      child: FilledButton.icon(onPressed: () => _import(reload), icon: const Icon(Symbols.upload_file_rounded), label: Text(tr('Importer un historique des ventes'))),
                    ),
                  ],
                ] else
                  ...switch (_view) {
                    'products' => _products(data),
                    'goals' => [const TeamGoalsPanel()],
                    'table' => [SalesTableView(joined: !(data['asOf'] != null && data['asOf'] != isoDate(DateTime.now())))],
                    'report' => [SalesReportView(asOf: data['asOf'] as String?)],
                    'types' => [const SalesTypesView()],
                    'matrix' => [const MenuMatrixView()],
                    'profit' => [const ProfitView()],
                    'decisions' => [const DecisionsBoard()],
                    'team' => [const TeamReportView()],
                    'forecast' => [ForecastView(joined: data['asOf'] == null || data['asOf'] == isoDate(DateTime.now()))],
                    'servers' => [const ServerSalesView()],
                    'calendar' => [const TunisianCalendarView()],
                    _ => [
                      if (me?.canSeeMoney ?? false)
                        EarningsBoard(
                          month: (data['asOf'] as String? ?? isoDate(DateTime.now())).substring(0, 7),
                          joined: data['asOf'] == null || data['asOf'] == isoDate(DateTime.now()),
                          onOpen: (v) => HomeShell.open(context, 'analytics_$v'),
                        ),
                      SalesOverviewBoard(data: data, onOpen: (v) => HomeShell.open(context, 'analytics_$v')),
                    ],
                  },
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _import(Future<void> Function() reload) async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['xlsx', 'csv']);
    final f = files.firstOrNull;
    if (f == null || !mounted) return;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    final api = SessionScope.api(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: Space.m),
            Expanded(child: Text(tr('Import en cours… cela peut prendre une ou deux minutes.'))),
          ],
        ),
      ),
    );
    try {
      final type = f.name.toLowerCase().endsWith('.csv') ? 'text/csv' : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      final r = await api.upload('/api/analytics/import', [UploadPage(f.name, bytes, type)], const {}, 'file') as Json;
      if (!mounted) return;
      Navigator.of(context).pop();
      await showSuccess(
        context,
        tr('{0} journées importées ({1} → {2}) : {3} de ventes, {4} articles ajoutés.', [
          '${r['days']}',
          date(r['from'] as String),
          date(r['to'] as String),
          dt(r['revenue'] as int),
          '${r['created']}',
        ]),
      );
      await reload();
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      showError(context, e);
    }
  }

  // ---------- Produits ----------

  List<Widget> _products(Json data) {
    final months = (data['months'] as List).cast<Json>();
    final all = (data['articles'] as List).cast<Json>();
    final cats = {for (final a in all) a['category'] as String}.toList()..sort();
    var list = all.where((a) => (_category.isEmpty || a['category'] == _category) && (_search.isEmpty || (a['name'] as String).toLowerCase().contains(_search.toLowerCase()))).toList();
    list.sort(
      (a, b) => switch (_sort) {
        'up' => ((b['trend'] as num?) ?? -999).compareTo((a['trend'] as num?) ?? -999),
        'down' => ((a['trend'] as num?) ?? 999).compareTo((b['trend'] as num?) ?? 999),
        'qty' => (b['yearQuantity'] as num).compareTo(a['yearQuantity'] as num),
        _ => (b['yearAmount'] as int).compareTo(a['yearAmount'] as int),
      },
    );
    final max = all.fold<int>(1, (m, a) => (a['yearAmount'] as int) > m ? a['yearAmount'] as int : m);
    return [
      _productFigures(all),
      SectionTitle(tr('Tous les produits')),
      TextField(
        decoration: InputDecoration(prefixIcon: const Icon(Symbols.search_rounded), hintText: tr('Chercher un produit')),
        onChanged: (v) => setState(() => _search = v.trim()),
      ),
      const SizedBox(height: Space.s),
      Wrap(
        spacing: Space.xs,
        runSpacing: Space.xs,
        children: [
          for (final (id, label) in [('amount', tr('Chiffre')), ('qty', tr('Quantité')), ('up', tr('En hausse')), ('down', tr('En baisse'))])
            FilterPill(label: label, selected: _sort == id, onTap: () => setState(() => _sort = id)),
          DropdownButton<String>(
            value: _category,
            underline: const SizedBox(),
            items: [
              DropdownMenuItem(value: '', child: Text(tr('Toutes les catégories'))),
              for (final c in cats) DropdownMenuItem(value: c, child: Text(trServer(c))),
            ],
            onChanged: (v) => setState(() => _category = v ?? ''),
          ),
        ],
      ),
      const SizedBox(height: Space.s),
      Text(tr('{0} produits · touchez une ligne pour voir ses 12 mois', ['${list.length}']), style: TextStyle(color: AppColors.muted)),
      const SizedBox(height: Space.xs),
      if (list.isEmpty) Notice(tr('Aucun produit.'), tone: Tone.info) else _productTable(list, max, months),
    ];
  }

  /// Ce que disent les 12 mois : ce qui fait le chiffre, ce qui monte, ce qui baisse.
  Widget _productFigures(List<Json> all) {
    final sold = all.where((a) => (a['yearAmount'] as int) > 0).toList()..sort((a, b) => (b['yearAmount'] as int).compareTo(a['yearAmount'] as int));
    if (sold.isEmpty) return const SizedBox.shrink();
    num trend(Json a) => (a['trend'] as num?) ?? 0;
    // Assez de ventes pour que le pourcentage veuille dire quelque chose
    bool enough(Json a, String key) => (a[key] as num) >= (a['weighed'] == true ? 5000 : 10);
    final up = sold.where((a) => trend(a) >= 1 && enough(a, 'monthToDate')).toList()..sort((a, b) => trend(b).compareTo(trend(a)));
    final down = sold.where((a) => trend(a) <= -1 && enough(a, 'previousMonthToDate')).toList()..sort((a, b) => trend(a).compareTo(trend(b)));
    final total = sold.fold<int>(0, (t, a) => t + (a['yearAmount'] as int));
    var few = 0, sum = 0;
    while (few < sold.length && sum < total * .8) {
      sum += sold[few++]['yearAmount'] as int;
    }
    String pct(num v) => ltr('${v >= 0 ? '+' : ''}${decimal(v, digits: 0)} %');
    final p = Palette.current;
    return Bento(
      columns: bentoColumns(context),
      tiles: [
        (id: 'first', span: 3, child: HuedStat(index: 0, stat: BentoStat(icon: Symbols.trophy_rounded, label: tr('N° 1 : {0}', [sold.first['name']]), value: dtShort(sold.first['yearAmount'] as int), note: tr('{0} % de vos ventes', [decimal(sold.first['share'] as num)])))),
        (id: 'count', span: 3, child: HuedStat(index: 2, stat: BentoStat(icon: Symbols.restaurant_menu_rounded, label: tr('Produits vendus'), value: ltr('${sold.length}'), note: tr('{0} en hausse, {1} en baisse', [up.length, down.length])))),
        if (up.isNotEmpty)
          (id: 'up', span: 3, child: HuedStat(index: 1, stat: BentoStat(icon: Trend.up, label: tr('Monte le plus : {0}', [up.first['name']]), value: pct(trend(up.first)), note: tr('ce mois-ci'), tone: p.successInk))),
        if (down.isNotEmpty)
          (id: 'down', span: 3, child: HuedStat(index: 3, stat: BentoStat(icon: Trend.down, label: tr('Baisse le plus : {0}', [down.first['name']]), value: pct(trend(down.first)), note: tr('ce mois-ci'), tone: p.dangerInk))),
        (
          id: 'rank',
          span: 6,
          child: BentoPanel(
            title: tr('Quels produits font votre chiffre ?'),
            trailing: Text(tr('12 mois'), style: TypeScale.small),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RankBars(color: Charts.rank, label: 140, format: dtShort, rows: [for (final a in sold.take(8)) (a['name'] as String, a['yearAmount'] as int, null)], semantics: tr('Quels produits font votre chiffre ?')),
                if (sold.length > few) Verdict(tr('{0} produits sur {1} font 80 % de vos ventes : surveillez d\'abord leur stock.', [few, sold.length])),
              ],
            ),
          ),
        ),
        if (up.isNotEmpty || down.isNotEmpty)
          (
            id: 'moves',
            span: 6,
            child: BentoPanel(
              title: tr('Qu\'est-ce qui monte, qu\'est-ce qui baisse ?'),
              trailing: Text(tr('mêmes jours du mois dernier'), style: TypeScale.small),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RankBars(
                    color: Charts.night,
                    label: 140,
                    format: pct,
                    rows: [for (final a in up.take(4)) (a['name'] as String, trend(a), Charts.night), for (final a in down.take(4)) (a['name'] as String, trend(a), Charts.red)],
                    semantics: tr('Qu\'est-ce qui monte, qu\'est-ce qui baisse ?'),
                  ),
                  if (down.isNotEmpty) Verdict(tr('« {0} » recule : vérifiez le prix, le stock ou la place sur la carte.', [down.first['name']]), good: false),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _productTable(List<Json> list, int max, List<Json> months) {
    Widget name(Json a) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(a['name'] as String, maxLines: 2, overflow: TextOverflow.ellipsis, style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
        Text(trServer(a['category'] as String), style: TypeScale.small),
      ],
    );
    Widget pill(Json a) {
      final t = (a['trend'] as num?)?.toDouble();
      if (t == null) return a['monthToDate'] == 0 ? Text('—', style: TypeScale.small) : StatusPill(tr('Nouveau'), tone: PillTone.primary, dense: true);
      return StatusPill(ltr(ltr('${t >= 0 ? '+' : ''}${decimal(t, digits: 0)} %')), tone: t.abs() < 1 ? PillTone.neutral : (t > 0 ? PillTone.success : PillTone.danger), dense: true);
    }
    final product = ListColumn<Json>(tr('Produit'), flex: 4, cell: name, sort: (a) => (a['name'] as String).toLowerCase());
    return ListTable<Json>(
      key: ValueKey('$_sort $_category $_search'),
      rows: list,
      pageSize: 12,
      onTap: (a) => _productDetail(a, months),
      columns: [
        product,
        ListColumn(
          tr('Ventes des 12 derniers mois'),
          flex: 3,
          cell: (a) => SizedBox(width: 150, child: Semantics(label: tr('Ventes des 12 derniers mois'), child: Sparkline((a['quantities'] as List).cast<num>(), height: 32, area: false))),
        ),
        ListColumn(
          tr('Chiffre'),
          flex: 4,
          sort: (a) => a['yearAmount'] as int,
          cell: (a) => Row(
            children: [
              Expanded(child: ThresholdGauge(value: (a['yearAmount'] as int) / max, color: Charts.rank)),
              const SizedBox(width: Space.s),
              SizedBox(width: 92, child: Align(alignment: AlignmentDirectional.centerEnd, child: Text(dtShort(a['yearAmount'] as int), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)))),
            ],
          ),
        ),
        ListColumn(tr('Vendus'), flex: 2, end: true, sort: (a) => a['yearQuantity'] as num, cell: (a) => Text(qtyOf(a, a['yearQuantity'] as num), style: TypeScale.table)),
        ListColumn(tr('Par jour'), flex: 2, end: true, sort: (a) => a['perDay'] as num, cell: (a) => Text(qtyOf(a, a['perDay'] as num), style: TypeScale.table)),
        ListColumn(tr('Ce mois-ci'), flex: 2, end: true, sort: (a) => a['trend'] as num?, cell: pill),
      ],
      compact: [
        product,
        ListColumn(tr('Chiffre'), flex: 3, end: true, sort: (a) => a['yearAmount'] as int, cell: (a) => Text(dtShort(a['yearAmount'] as int), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600))),
        ListColumn(tr('Ce mois-ci'), flex: 3, end: true, sort: (a) => a['trend'] as num?, cell: pill),
      ],
    );
  }

  void _productDetail(Json a, List<Json> months) {
    final q = (a['quantities'] as List).cast<num>();
    final best = q.isEmpty ? 0 : q.indexOf(q.reduce((x, y) => x > y ? x : y));
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(a['name'] as String, style: Theme.of(context).textTheme.titleLarge),
            Text(trServer(a['category'] as String), style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: Space.m),
            TrendChart(
              values: [for (final v in q) v.toDouble()],
              labels: [for (final m in months) trServer(m['label'] as String)],
              format: (v) => a['weighed'] == true ? qtyOf(a, v) : decimal(v, digits: 0),
              valueLabel: tr('Vendus'),
              annotations: {best: tr('Meilleur mois')},
              height: 180,
            ),
            const SizedBox(height: Space.m),
            InfoRow(label: tr('Ce mois-ci'), value: qtyOf(a, a['monthToDate'] as num), valueSub: tr('Mêmes jours du mois dernier : {0}', [qtyOf(a, a['previousMonthToDate'] as num)])),
            InfoRow(label: tr('Tendance'), value: _trendText(a) ?? '—'),
            InfoRow(label: tr('Part du chiffre d\'affaires'), value: '${decimal(a['share'] as num)} %'),
            InfoRow(label: tr('Vendus par jour en moyenne'), value: qtyOf(a, a['perDay'] as num)),
          ],
        ),
      ),
    );
  }

  // ---------- Objectifs du jour ----------

  // ---------- Petits éléments ----------

  static String? _trendText(Json a) {
    final t = (a['trend'] as num?)?.toDouble();
    if (t == null) return a['monthToDate'] == 0 ? null : tr('Nouveau ce mois-ci');
    return tr('{0} ce mois-ci', [ltr('${t >= 0 ? '+' : ''}${decimal(t, digits: 0)} %')]);
  }
}
