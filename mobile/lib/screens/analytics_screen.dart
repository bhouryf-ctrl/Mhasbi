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
import 'sales_report_view.dart';
import 'sales_table_view.dart';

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
                SectionTitle(
                  tr('Analyses des ventes'),
                  trailing: (me?.canManage ?? false)
                      ? TextButton.icon(onPressed: () => _import(reload), icon: const Icon(Symbols.upload_file_rounded), label: Text(tr('Importer un historique')))
                      : null,
                ),
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  children: [
                    FilterPill(label: tr('Vue d\'ensemble'), icon: Symbols.monitoring_rounded, selected: _view == 'overview', onTap: () => setState(() => _view = 'overview')),
                    FilterPill(label: tr('Produits'), icon: Symbols.trending_up_rounded, selected: _view == 'products', onTap: () => setState(() => _view = 'products')),
                    FilterPill(label: tr('Objectifs du jour'), icon: Symbols.flag_rounded, selected: _view == 'goals', onTap: () => setState(() => _view = 'goals')),
                    FilterPill(label: tr('Comparer et agir'), icon: Symbols.compare_arrows_rounded, selected: _view == 'report', onTap: () => setState(() => _view = 'report')),
                    FilterPill(label: tr('Tableaux des ventes'), icon: Symbols.table_chart_rounded, selected: _view == 'table', onTap: () => setState(() => _view = 'table')),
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
                    'goals' => _goals(data),
                    'table' => [const SalesTableView()],
                    'report' => [const SalesReportView()],
                    _ => _overview(data),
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

  // ---------- Vue d'ensemble ----------

  List<Widget> _overview(Json data) {
    final s = data['summary'] as Json;
    final months = (data['months'] as List).cast<Json>();
    final trend = (s['trend'] as num?)?.toDouble();
    final weekdays = (data['weekdays'] as List).cast<Json>();
    final cats = (data['categories'] as List).cast<Json>();
    final articles = (data['articles'] as List).cast<Json>();
    final up = articles.where((a) => a['status'] == 'up').toList()..sort((a, b) => ((b['trend'] as num?) ?? 0).compareTo((a['trend'] as num?) ?? 0));
    final down = articles.where((a) => a['status'] == 'down' && (a['previousMonthToDate'] as int) >= 10).toList()..sort((a, b) => ((a['trend'] as num?) ?? 0).compareTo((b['trend'] as num?) ?? 0));
    final best = weekdays.reduce((a, b) => (a['average'] as int) >= (b['average'] as int) ? a : b);
    return [
      Wrap(
        spacing: Space.s,
        runSpacing: Space.s,
        children: [
          _tile(StatCard(
            label: tr('Ce mois-ci (jusqu\'au {0})', ['${s['dayOfMonth']}']),
            value: dt(s['monthToDate'] as int),
            note: trend == null ? null : tr('{0} par rapport aux mêmes jours du mois dernier', ['${trend >= 0 ? '+' : ''}${decimal(trend)} %']),
            noteColor: trend == null ? null : (trend >= 0 ? AppColors.ok : AppColors.danger),
          )),
          _tile(StatCard(label: tr('Fin de mois prévue'), value: dt(s['projection'] as int?), note: tr('Mois dernier : {0}', [dt(s['previousMonth'] as int)]))),
          _tile(StatCard(label: tr('Moyenne par jour'), value: dt(s['averageDay'] as int), note: tr('Sur {0} jours de vente', ['${s['openDays']}']))),
          _tile(StatCard(label: tr('Meilleur jour'), value: _cap(best['label'] as String), note: tr('{0} en moyenne', [dt(best['average'] as int)]))),
        ],
      ),
      const SizedBox(height: Space.m),
      _card(
        tr('Chiffre d\'affaires des 12 derniers mois'),
        BarChart(
          values: [for (final m in months) (m['revenue'] as int) / 1000],
          compare: [for (final m in months) m['projection'] == null ? null : (m['projection'] as int) / 1000],
          labels: [for (final m in months) m['label'] as String],
          highlight: months.length - 1,
          format: (v) => dt((v * 1000).round()),
          height: 180,
          semantics: tr('Chiffre d\'affaires par mois'),
        ),
        foot: tr('Le dernier mois est en cours : la barre claire montre la fin de mois prévue au rythme actuel.'),
      ),
      _card(
        tr('Moyenne par jour de la semaine (8 dernières semaines)'),
        BarChart(
          values: [for (final w in weekdays) (w['average'] as int) / 1000],
          labels: [for (final w in weekdays) _cap((w['label'] as String).substring(0, 3))],
          highlight: weekdays.indexOf(best),
          format: (v) => dt((v * 1000).round()),
          semantics: tr('Ventes moyennes par jour de la semaine'),
        ),
      ),
      if (cats.isNotEmpty)
        _card(
          tr('Ventes par catégorie (12 mois)'),
          Column(
            children: [
              for (final c in cats.take(10)) _shareRow(c['name'] as String, (c['amounts'] as List).fold<int>(0, (t, v) => t + (v as int)), (s['yearRevenue'] as int)),
            ],
          ),
        ),
      if (up.isNotEmpty || down.isNotEmpty)
        _card(
          tr('Ce qui bouge ce mois-ci'),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final a in up.take(5)) _trendRow(a),
              if (up.isNotEmpty && down.isNotEmpty) const Divider(),
              for (final a in down.take(5)) _trendRow(a),
            ],
          ),
          foot: tr('Comparaison avec les mêmes jours du mois dernier. Les produits en baisse sont ceux à pousser au service.'),
        ),
    ];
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
              sub: tr('{0} · {1} vendus en 12 mois · {2} par jour', [a['category'] as String, '${a['yearQuantity']}', decimal(a['perDay'] as num)]),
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
              format: (v) => decimal(v, digits: 0),
              valueLabel: tr('Vendus'),
              annotations: {best: tr('Meilleur mois')},
              height: 180,
            ),
            const SizedBox(height: Space.m),
            InfoRow(label: tr('Ce mois-ci'), value: '${a['monthToDate']}', valueSub: tr('Mêmes jours du mois dernier : {0}', ['${a['previousMonthToDate']}'])),
            InfoRow(label: tr('Tendance'), value: _trendText(a) ?? '—'),
            InfoRow(label: tr('Part du chiffre d\'affaires'), value: '${decimal(a['share'] as num)} %'),
            InfoRow(label: tr('Vendus par jour en moyenne'), value: decimal(a['perDay'] as num)),
          ],
        ),
      ),
    );
  }

  // ---------- Objectifs du jour ----------

  List<Widget> _goals(Json data) {
    final g = data['goals'] as Json;
    final items = (g['items'] as List).cast<Json>();
    final servers = (g['servers'] as List).cast<String>();
    final target = g['targetRevenue'] as int;
    final sold = g['soldRevenue'] as int;
    final perServer = servers.isEmpty ? null : g['perServerRevenue'] as int;
    if (items.isEmpty) {
      return [Notice(tr('Pas encore assez de ventes les {0}s précédents pour fixer un objectif.', [g['weekday'] as String]), tone: Tone.info)];
    }
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(Space.m),
          child: Row(
            children: [
              GoalRing(value: target == 0 ? 0 : (sold / target).clamp(0, 1).toDouble(), center: Text('${target == 0 ? 0 : (sold * 100 / target).round()} %'), size: 96, stroke: 10),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Objectif de {0} : {1}', [g['weekday'] as String, dt(target)]), style: Theme.of(context).textTheme.titleMedium),
                    Text(tr('{0}. {1} dernier : {2}.', [g['basis'] as String, _cap(g['weekday'] as String), dt(g['lastSameDayRevenue'] as int)]), style: TextStyle(color: AppColors.muted)),
                    const SizedBox(height: Space.xs),
                    Text(sold > 0 ? tr('Déjà vendu aujourd\'hui : {0}', [dt(sold)]) : tr('Les ventes du jour s\'ajoutent dès la clôture du service.')),
                    if (perServer != null) Text(tr('{0} serveurs au planning : {1} chacun', ['${servers.length}', dt(perServer)]), style: const TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      if (servers.isEmpty)
        Notice(tr('Aucun serveur au planning aujourd\'hui : les objectifs sont donnés pour toute la salle. Ajoutez le poste « Serveur » au planning pour les partager.'), tone: Tone.info)
      else
        Text(tr('Serveurs du jour : {0}', [servers.join(', ')]), style: TextStyle(color: AppColors.muted)),
      const SizedBox(height: Space.s),
      SortableTable<Json>(
        rows: items,
        empty: tr('Aucun objectif.'),
        columns: [
          TableCol(tr('Produit'), cell: (r) => Text(r['name'] as String), sortKey: (r) => r['name'] as String),
          TableCol(tr('Objectif'), cell: (r) => Text('${r['target']}', style: const TextStyle(fontWeight: FontWeight.w700)), sortKey: (r) => r['target'] as int, numeric: true),
          if (servers.isNotEmpty) TableCol(tr('Par serveur'), cell: (r) => Text('${r['perServer']}'), sortKey: (r) => r['perServer'] as int, numeric: true),
          TableCol(tr('{0} dernier', [_cap(g['weekday'] as String)]), cell: (r) => Text('${r['lastSameDay']}'), sortKey: (r) => r['lastSameDay'] as int, numeric: true),
          TableCol(tr('Vendu'), cell: (r) => Text('${r['sold']}', style: TextStyle(color: (r['sold'] as int) >= (r['target'] as int) ? AppColors.ok : null)), sortKey: (r) => r['sold'] as int, numeric: true),
        ],
      ),
      const SizedBox(height: Space.s),
      Text(tr('L\'objectif de chaque produit est la moyenne vendue les mêmes jours des semaines précédentes, arrondie au-dessus.'), style: TextStyle(color: AppColors.muted)),
    ];
  }

  // ---------- Petits éléments ----------

  Widget _tile(Widget child) => LayoutBuilder(builder: (context, _) {
    final w = MediaQuery.sizeOf(context).width;
    return SizedBox(width: w >= 1100 ? 250 : (w >= 600 ? (w - 96) / 2 : double.infinity), child: child);
  });

  Widget _card(String title, Widget child, {String? foot}) => Card(
    child: Padding(
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: Space.s),
          child,
          if (foot != null) ...[const SizedBox(height: Space.xs), Text(foot, style: TextStyle(color: AppColors.muted, fontSize: 13))],
        ],
      ),
    ),
  );

  Widget _shareRow(String name, int amount, int total) {
    final share = total == 0 ? 0.0 : amount / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xxs),
      child: Row(
        children: [
          SizedBox(width: 130, child: Text(name, overflow: TextOverflow.ellipsis)),
          Expanded(child: ThresholdGauge(value: share)),
          const SizedBox(width: Space.s),
          SizedBox(width: 120, child: Text('${dt(amount)} · ${(share * 100).round()} %', textAlign: TextAlign.end, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }

  Widget _trendRow(Json a) {
    final t = (a['trend'] as num?)?.toDouble() ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xxs),
      child: Row(
        children: [
          Icon(t >= 0 ? Symbols.trending_up_rounded : Symbols.trending_down_rounded, color: t >= 0 ? AppColors.ok : AppColors.danger, size: 20),
          const SizedBox(width: Space.xs),
          Expanded(child: Text(a['name'] as String)),
          Text(tr('{0} vendus', ['${a['monthToDate']}']), style: TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(width: Space.s),
          SizedBox(width: 70, child: Text('${t >= 0 ? '+' : ''}${decimal(t, digits: 0)} %', textAlign: TextAlign.end, style: TextStyle(color: t >= 0 ? AppColors.ok : AppColors.danger, fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }

  String? _trendText(Json a) {
    final t = (a['trend'] as num?)?.toDouble();
    if (t == null) return a['monthToDate'] == 0 ? null : tr('Nouveau ce mois-ci');
    return tr('{0} ce mois-ci', ['${t >= 0 ? '+' : ''}${decimal(t, digits: 0)} %']);
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
