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
import '../ui/widgets.dart';

/// Tableaux des ventes comme dans le classeur Excel d'un restaurant : quantités vendues par produit,
/// rangées par famille et catégorie avec sous-totaux, par jour d'un mois, par mois, ou par jour de la semaine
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
  bool _totalsOnly = false;
  int _families = 0;
  final _collapsed = <String>{};

  static const _nameWidth = 210.0;
  static const _cellWidth = 64.0;
  static const _rowHeight = 30.0;
  static const _weekdays = ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'];

  Map<String, String> get _query => {'view': _view, if (_view == 'month' && _month != null) 'month': _month!, if (_view == 'weekday') 'weekday': '$_weekday'};

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'month', label: Text(tr('Jour par jour'))),
                ButtonSegment(value: 'year', label: Text(tr('Mois par mois'))),
                ButtonSegment(value: 'weekday', label: Text(tr('Par jour de la semaine'))),
              ],
              selected: {_view},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _view = s.first),
            ),
            if (_view == 'month' && _month != null) ...[
              IconButton(onPressed: () => setState(() => _month = shiftMonth(_month!, -1)), icon: const Icon(Symbols.chevron_left_rounded), tooltip: tr('Mois précédent')),
              Text(monthLabel(_month!), style: TypeScale.h3),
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
                items: [for (var i = 1; i <= 7; i++) DropdownMenuItem(value: i, child: Text(tr(_weekdays[i - 1])))],
                onChanged: (v) => setState(() => _weekday = v ?? _weekday),
              ),
            TextButton.icon(onPressed: _export, icon: const Icon(Symbols.download_rounded), label: Text(tr('Exporter pour Excel'))),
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
    List<String> pcts(Object? v) => (v as List).map((e) => e == null ? '' : '${decimal(e as num)} %').toList();
    final total = r['total'] as int;
    String share(int part) => total > 0 ? '${decimal(part / total * 100)} %' : '';

    // Lignes : [libellé, valeurs, total, moyenne, style, clé de catégorie]
    final rows = <_Row>[
      _Row(tr('Chiffre d\'affaires TTC'), ints(r['all']).map(_money).toList(), _money(total), _money(r['average'] as int), _Kind.revenue),
      if (trade.splitsByFamily) ...[
      _Row(tr('Ventes : {0}', [trade['food']]), ints(r['food']).map(_money).toList(), _money(r['foodTotal'] as int), '', _Kind.sub),
      _Row(tr('Part : {0}', [trade['food']]), pcts(r['foodShare']), share(r['foodTotal'] as int), '', _Kind.sub),
      _Row(tr('Ventes : {0}', [tr('Boissons')]), ints(r['drinks']).map(_money).toList(), _money(r['drinksTotal'] as int), '', _Kind.sub),
      _Row(tr('Part : {0}', [tr('Boissons')]), pcts(r['drinksShare']), share(r['drinksTotal'] as int), '', _Kind.sub),
      ],
    ];
    for (final g in groups) {
      if (trade.splitsByFamily) rows.add(_Row(trade.family(g['family'] as String), const [], '', '', _Kind.family));
      for (final c in (g['categories'] as List).cast<Json>()) {
        final key = '${g['family']}/${c['name']}';
        final open = !_totalsOnly && !_collapsed.contains(key);
        rows.add(_Row(c['name'] as String, ints(c['values']).map(_qty).toList(), _qty(c['total'] as int), decimal(c['average'] as num), _Kind.category, key: key, open: open));
        if (open) {
          for (final i in (c['items'] as List).cast<Json>()) {
            rows.add(
              i['weighed'] == true
                  ? _Row(i['name'] as String, ints(i['values']).map((v) => v == 0 ? '' : qtyOf(i, v)).toList(), qtyOf(i, i['total'] as int), qtyOf(i, i['average'] as num), _Kind.item)
                  : _Row(i['name'] as String, ints(i['values']).map(_qty).toList(), _qty(i['total'] as int), decimal(i['average'] as num), _Kind.item),
            );
          }
        }
      }
    }
    final headers = [for (final c in columns) c['label'] as String];
    final lastLabel = tr('Total');
    final sales = ints(r['all']);
    var top = 0;
    for (var i = 1; i < sales.length; i++) {
      if (sales[i] > sales[top]) top = i;
    }
    final average = r['average'] as int;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sales.length > 1 && total > 0) ...[
          BentoPanel(
            title: switch (_view) {
              'year' => tr('Quel mois a le mieux marché ?'),
              'weekday' => tr('Ce jour marche-t-il mieux qu\'avant ?'),
              _ => tr('Quel jour a le mieux marché ?'),
            },
            trailing: Text(tr('{0} en tout', [dtShort(total)]), style: TypeScale.small),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sales.length <= 12)
                  BarChart(values: [for (final v in sales) v.toDouble()], labels: headers, highlight: top, format: dtShort, height: 180, semantics: tr('Chiffre d\'affaires TTC'))
                else
                  TrendChart(
                    // Les jours sans vente (fermés ou à venir) ne sont pas tracés
                    values: [for (final v in sales) v == 0 ? null : v.toDouble()],
                    compare: [for (final _ in sales) average.toDouble()],
                    labels: headers,
                    format: dtShort,
                    valueLabel: tr('Vendu'),
                    compareLabel: tr('Moyenne'),
                    annotations: {top: tr('Record')},
                    height: 180,
                    semantics: tr('Chiffre d\'affaires TTC'),
                  ),
                Verdict(tr('Record : {0} avec {1}, contre {2} en moyenne.', [headers[top], dtShort(sales[top]), dtShort(average)])),
              ],
            ),
          ),
          const SizedBox(height: Space.m),
        ],
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final f in ['', 'Cuisine', 'Boissons', 'Autres'])
              if (f.isEmpty || trade.splitsByFamily && (data['groups'] as List).any((g) => (g as Json)['family'] == f))
                FilterPill(label: f.isEmpty ? tr('Tout') : trade.family(f), selected: _family == f, onTap: () => setState(() => _family = f)),
            FilterPill(label: tr('Sous-totaux seulement'), icon: Symbols.functions_rounded, selected: _totalsOnly, onTap: () => setState(() => _totalsOnly = !_totalsOnly)),
          ],
        ),
        const SizedBox(height: Space.xs),
        Text(
          _view == 'weekday'
              ? tr('Chaque {0} des 12 derniers mois ; la moyenne compte les jours de vente ({1}).', [tr(_weekdays[_weekday - 1]).toLowerCase(), '${r['openColumns']}'])
              : tr('Quantités vendues ; touchez une catégorie pour l\'ouvrir ou la fermer. Moyenne sur {0} jours ou mois de vente.', ['${r['openColumns']}']),
          style: TypeScale.small,
        ),
        const SizedBox(height: Space.xs),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: _nameWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _cell(tr('Produit'), _Kind.header, align: TextAlign.left),
                    for (final row in rows)
                      InkWell(
                        onTap: row.key == null || _totalsOnly ? null : () => setState(() => _collapsed.contains(row.key) ? _collapsed.remove(row.key) : _collapsed.add(row.key!)),
                        child: _cell(row.kind == _Kind.category ? '${row.open ? '▾' : '▸'} ${row.label}' : row.label, row.kind, align: TextAlign.left),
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
                        Row(children: [for (final h in headers) _cell(h, _Kind.header), _cell(lastLabel, _Kind.header, wide: true), _cell(tr('Moyenne'), _Kind.header, wide: true)]),
                        for (final row in rows)
                          Row(
                            children: [
                              for (var i = 0; i < headers.length; i++) _cell(i < row.values.length ? row.values[i] : '', row.kind),
                              _cell(row.total, row.kind, wide: true, strong: true),
                              _cell(row.average, row.kind, wide: true),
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
      ],
    );
  }

  Widget _cell(String text, _Kind kind, {TextAlign align = TextAlign.right, bool wide = false, bool strong = false}) {
    final bg = switch (kind) {
      _Kind.header => AppColors.surfaceAlt,
      _Kind.revenue => AppColors.accentSoft,
      _Kind.family => AppColors.surfaceAlt,
      _Kind.category => AppColors.surfaceAlt.withValues(alpha: 0.5),
      _ => null,
    };
    final bold = strong || kind == _Kind.header || kind == _Kind.revenue || kind == _Kind.family || kind == _Kind.category;
    final width = align == TextAlign.left ? null : (wide ? _cellWidth * 1.5 : _cellWidth);
    return Container(
      width: width,
      height: _rowHeight,
      alignment: align == TextAlign.left ? Alignment.centerLeft : Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: Space.xs),
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: AppColors.line, width: 0.5)),
      ),
      child: Text(
        text == '0' ? '·' : text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: align,
        style: TypeScale.small.copyWith(
          color: text == '0' ? AppColors.faint : (kind == _Kind.sub ? AppColors.muted : AppColors.text),
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  // Montants en dinars sans millimes : un tableau se lit mieux ainsi
  static String _money(int millimes) => millimes == 0 ? '0' : decimal(millimes / 1000, digits: 0);
  static String _qty(int v) => '$v';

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

enum _Kind { header, revenue, sub, family, category, item }

class _Row {
  _Row(this.label, this.values, this.total, this.average, this.kind, {this.key, this.open = true});

  final String label;
  final List<String> values;
  final String total;
  final String average;
  final _Kind kind;
  final String? key;
  final bool open;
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
                          Expanded(child: Text(r['category'] as String)),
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
