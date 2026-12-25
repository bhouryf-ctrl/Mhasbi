import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';
import 'analytics_tiles.dart';
import 'decisions_view.dart';
import 'menu_calendar_views.dart';
import 'team_goals_screen.dart';
import 'profit_view.dart';
import 'sales_report_view.dart';
import 'sales_table_view.dart';
import 'sales_types_view.dart';
import 'team_report_view.dart';

/// Espace « Analyses » : les ventes produit par produit sur un an, la tendance du mois,
/// la moyenne de chaque jour de la semaine et les objectifs du jour à donner aux serveurs.
class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key, this.initialView = 'overview'});

  final String initialView;

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  late String _view = widget.initialView;
  String _category = '';
  String _sort = 'amount';
  String _search = '';
  final _loader = GlobalKey<LoaderState<Json>>();

  /// Les vues, en pastilles dans le bandeau bleu.
  List<HeroShortcut> _views(bool money) => [
    (id: 'overview', icon: Symbols.monitoring_rounded, label: tr('Vue d\'ensemble'), short: tr('Vue d\'ensemble')),
    if (money) (id: 'decisions', icon: Symbols.task_alt_rounded, label: tr('Décisions à confirmer'), short: tr('Décisions')),
    (id: 'products', icon: Symbols.trending_up_rounded, label: tr('Produits'), short: tr('Produits')),
    (id: 'goals', icon: Symbols.flag_rounded, label: tr('Objectifs du jour'), short: tr('Objectifs')),
    (id: 'types', icon: Symbols.sunny_rounded, label: tr('Types et saisons'), short: tr('Saisons')),
    if (money) (id: 'profit', icon: Symbols.savings_rounded, label: tr('Marges'), short: tr('Marges')),
    if (money) (id: 'matrix', icon: Symbols.grid_view_rounded, label: tr('Classement de la carte'), short: tr('Carte')),
    if (money) (id: 'team', icon: Symbols.groups_rounded, label: tr('Équipe et prévision'), short: tr('Équipe')),
    (id: 'calendar', icon: Symbols.calendar_month_rounded, label: tr('Calendrier tunisien'), short: tr('Calendrier')),
    (id: 'report', icon: Symbols.compare_arrows_rounded, label: tr('Comparer et agir'), short: tr('Comparer')),
    (id: 'table', icon: Symbols.table_chart_rounded, label: tr('Tableaux des ventes'), short: tr('Tableaux')),
  ];

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final me = SessionScope.of(context).me;
    return Scaffold(
      appBar: Navigator.canPop(context) ? AppBar(toolbarHeight: 48) : null,
      body: SafeArea(
        bottom: false,
        child: Loader<Json>(
          key: _loader,
          load: () async => await api.get('/api/analytics/sales') as Json,
          builder: (context, data, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ScreenList(
              children: [
                PageHeader(
                  title: tr('Analyses des ventes'),
                  subtitle: tr('Ce qui se vend, quand, et ce que cela rapporte'),
                  pills: HeroPills(items: _views(me?.canSeeMoney ?? true), selected: _view, onSelect: (v) => setState(() => _view = v)),
                  actions: [
                    if (me?.canManage ?? false)
                      TextButton.icon(onPressed: () => _import(reload), icon: const Icon(Symbols.upload_file_rounded), label: Text(tr('Importer un historique'))),
                  ],
                ),
                const SizedBox(height: Space.m),
                if (data['asOf'] != null && data['asOf'] != isoDate(DateTime.now()) && !(data['months'] as List).every((m) => (m as Json)['revenue'] == 0))
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: Notice(tr('Pas de vente depuis plus d\'un mois : les analyses s\'arrêtent au dernier jour de vente, le {0}.', [date(data['asOf'] as String, long: true)]), tone: Tone.info),
                  ),
                if ((data['months'] as List).every((m) => (m as Json)['revenue'] == 0)) ...[
                  Notice(
                    tr('Aucune vente enregistrée pour l\'instant. Les ventes comptées chaque jour apparaissent ici ; vous pouvez aussi importer un historique Excel (Date, Produit, Catégorie, Quantité, Prix TTC).'),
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
                    'table' => [const SalesTableView()],
                    'report' => [const SalesReportView()],
                    'types' => [const SalesTypesView()],
                    'matrix' => [const MenuMatrixView()],
                    'profit' => [const ProfitView()],
                    'decisions' => [const DecisionsBoard()],
                    'team' => [const TeamReportView()],
                    'calendar' => [const TunisianCalendarView()],
                    _ => [SalesOverviewBoard(data: data, onOpen: (v) => setState(() => _view = v))],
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
        content: Row(children: [const CircularProgressIndicator(), const SizedBox(width: Space.m), Expanded(child: Text(tr('Import en cours… cela peut prendre une ou deux minutes.')))]),
      ),
    );
    try {
      final type = f.name.toLowerCase().endsWith('.csv') ? 'text/csv' : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      final r = await api.upload('/api/analytics/import', [UploadPage(f.name, bytes, type)], const {}, 'file') as Json;
      if (!mounted) return;
      Navigator.of(context).pop();
      await showSuccess(context, tr('{0} journées importées ({1} → {2}) : {3} de ventes, {4} produits ajoutés à la carte.', ['${r['days']}', date(r['from'] as String), date(r['to'] as String), dt(r['revenue'] as int), '${r['created']}']));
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
    list.sort((a, b) => switch (_sort) {
      'up' => ((b['trend'] as num?) ?? -999).compareTo((a['trend'] as num?) ?? -999),
      'down' => ((a['trend'] as num?) ?? 999).compareTo((b['trend'] as num?) ?? 999),
      'qty' => (b['yearQuantity'] as num).compareTo(a['yearQuantity'] as num),
      _ => (b['yearAmount'] as int).compareTo(a['yearAmount'] as int),
    });
    return [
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
              for (final c in cats) DropdownMenuItem(value: c, child: Text(c)),
            ],
            onChanged: (v) => setState(() => _category = v ?? ''),
          ),
        ],
      ),
      const SizedBox(height: Space.s),
      Text(tr('{0} produits · touchez une ligne pour voir ses 12 mois', ['${list.length}']), style: TextStyle(color: AppColors.muted)),
      const SizedBox(height: Space.xs),
      RowsCard(
        empty: tr('Aucun produit.'),
        children: [
          for (final a in list.take(150))
            InfoRow(
              label: a['name'] as String,
              sub: tr('{0} · {1} vendus en 12 mois · {2} par jour', [a['category'] as String, qtyOf(a, a['yearQuantity'] as num), qtyOf(a, a['perDay'] as num)]),
              value: dt(a['yearAmount'] as int),
              valueSub: _trendText(a),
              valueColor: null,
              onTap: () => _productDetail(a, months),
            ),
        ],
      ),
    ];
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
            Text(a['category'] as String, style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: Space.m),
            TrendChart(
              values: [for (final v in q) v.toDouble()],
              labels: [for (final m in months) m['label'] as String],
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

  String? _trendText(Json a) {
    final t = (a['trend'] as num?)?.toDouble();
    if (t == null) return a['monthToDate'] == 0 ? null : tr('Nouveau ce mois-ci');
    return tr('{0} ce mois-ci', ['${t >= 0 ? '+' : ''}${decimal(t, digits: 0)} %']);
  }

}
