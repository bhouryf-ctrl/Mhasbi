import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';

/// Objectifs de l'équipe, en page seule.
class TeamGoalsScreen extends StatelessWidget {
  const TeamGoalsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(title: Text(tr('Objectifs de l\'équipe'))),
    body: const ScreenList(children: [TeamGoalsPanel()]),
  );
}

/// Préparer et valider les objectifs : l'analyse propose les produits qui comptent, classés,
/// avec les chiffres utilisés ; le gérant garde ceux qu'il veut, corrige, puis valide.
class TeamGoalsPanel extends StatefulWidget {
  const TeamGoalsPanel({super.key});

  @override
  State<TeamGoalsPanel> createState() => _TeamGoalsPanelState();
}

class _TeamGoalsPanelState extends State<TeamGoalsPanel> {
  String _period = 'day';
  DateTime _date = DateTime.now();
  int _version = 0;
  int _raise = 0;

  void _shift(int dir) => setState(() => _date = _date.add(Duration(days: dir * (_period == 'week' ? 7 : 1))));

  @override
  Widget build(BuildContext context) {
    final iso = isoDate(_date);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'day', label: Text(tr('Objectifs du jour')), icon: const Icon(Symbols.today_rounded)),
            ButtonSegment(value: 'week', label: Text(tr('De la semaine')), icon: const Icon(Symbols.date_range_rounded)),
          ],
          selected: {_period},
          onSelectionChanged: (s) => setState(() => _period = s.first),
        ),
        const SizedBox(height: Space.xs),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(tooltip: tr('Avant'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => _shift(-1)),
            TextButton(
              onPressed: () async {
                final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2024), lastDate: DateTime.now().add(const Duration(days: 60)));
                if (d != null) setState(() => _date = d);
              },
              child: Text(date(iso, weekday: true)),
            ),
            IconButton(tooltip: tr('Après'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: () => _shift(1)),
          ],
        ),
        Loader<Json>(
          key: ValueKey('$_period-$iso-$_version-$_raise'),
          load: () async => await SessionScope.api(context).get('/api/team-goals/suggest', {'period': _period, 'date': iso, 'raise': '$_raise'}) as Json,
          builder: (context, data, reload) => _Editor(data: data, raise: _raise, onRaise: (r) => setState(() => _raise = r), onSaved: () => setState(() => _version++)),
        ),
      ],
    );
  }
}

/// Une ligne d'objectif : le produit, ses chiffres, et ce que le gérant choisit.
class _Row {
  _Row({required this.name, required int target, this.info}) : proposed = info?['target'] as int?, controller = TextEditingController(text: '$target');

  final String name;
  final Json? info;
  final int? proposed;
  final TextEditingController controller;
  bool keep = true;

  int get target => int.tryParse(controller.text.trim()) ?? 0;
  set target(int v) => controller.text = '${math.max(0, v)}';
}

class _Editor extends StatefulWidget {
  const _Editor({required this.data, required this.raise, required this.onRaise, required this.onSaved});

  final Json data;
  final int raise;
  final ValueChanged<int> onRaise;
  final VoidCallback onSaved;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final Json? _validated = widget.data['validated'] as Json?;
  late final List<Json> _suggested = ((widget.data['suggested'] as Json)['items'] as List).cast<Json>();
  late final List<Json> _others = ((widget.data['others'] as List?) ?? const []).cast<Json>();
  late final Map<String, Json> _infos = {
    for (final i in [..._suggested, ..._others]) i['name'] as String: i,
  };
  late final List<_Row> _rows = _initRows();
  late final _revenue = TextEditingController(text: _initRevenue());
  late final _note = TextEditingController(text: _validated?['note'] as String? ?? '');
  final _pushed = <String>{};
  late bool _split = _validated?['shares'] != null || _servers.length > 1;
  bool _saving = false;

  List<String> get _servers => ((widget.data['servers'] as List?) ?? const []).cast<String>();
  bool get _week => widget.data['period'] == 'week';

  List<_Row> _initRows() {
    if (_validated == null) return [for (final i in _suggested) _Row(name: i['name'] as String, target: i['target'] as int, info: i)];
    return [for (final i in (_validated['items'] as List).cast<Json>()) _Row(name: i['name'] as String, target: i['target'] as int, info: _infos[i['name']])];
  }

  String _initRevenue() {
    final v = (_validated?['revenueTarget'] ?? (widget.data['suggested'] as Json)['revenueTarget']) as int?;
    return v == null ? '' : (v / 1000).toStringAsFixed(0);
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.controller.dispose();
    }
    _revenue.dispose();
    _note.dispose();
    super.dispose();
  }

  void _togglePush(Json p, bool on) {
    final name = p['name'] as String;
    final extra = p['extra'] as int;
    setState(() {
      var row = _rows.where((r) => r.name == name).firstOrNull;
      if (row == null) {
        row = _Row(name: name, target: p['usual'] as int, info: _infos[name]);
        _rows.add(row);
      }
      row.keep = true;
      row.target = row.target + (on ? extra : -extra);
      on ? _pushed.add(name) : _pushed.remove(name);
    });
  }

  List<_Row> get _kept => _rows.where((r) => r.keep && r.target > 0).toList();

  Future<void> _save({bool remove = false}) async {
    setState(() => _saving = true);
    try {
      final revenue = double.tryParse(_revenue.text.replaceAll(',', '.').replaceAll(' ', ''));
      await SessionScope.api(context).put('/api/team-goals', {
        'period': widget.data['period'],
        'date': widget.data['startsOn'],
        'items': remove
            ? <Json>[]
            : [
                for (final r in _kept) {'name': r.name, 'target': r.target},
              ],
        'revenueTarget': remove || revenue == null ? null : (revenue * 1000).round(),
        'note': remove || _note.text.trim().isEmpty ? null : _note.text.trim(),
        'split': _split,
      });
      if (!mounted) return;
      showDone(context, remove ? tr('Objectifs retirés.') : tr('Objectifs validés : l\'équipe les voit maintenant.'));
      widget.onSaved();
    } on ApiException catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static String _rank(int r) => r == 1 ? tr('1er') : tr('{0}e', ['$r']);

  String get _sameDays {
    final dates = ((widget.data['historyDates'] as List?) ?? const []).cast<String>();
    if (_week) return tr('{0} dernières semaines', ['${dates.length}']);
    if (dates.isEmpty) return '';
    const days = ['lundis', 'mardis', 'mercredis', 'jeudis', 'vendredis', 'samedis', 'dimanches'];
    return tr('{0} derniers {1}', ['${dates.length}', tr(days[DateTime.parse(dates.first).weekday - 1])]);
  }

  Widget _step(int n, String title, [String? sub]) => Padding(
    padding: const EdgeInsets.only(top: Space.m, bottom: Space.xs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 13,
          backgroundColor: Palette.current.primary,
          child: Text(
            '$n',
            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: Space.s),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (sub != null) Text(sub, style: TypeScale.small),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _rowCard(_Row r) {
    final p = Palette.current;
    final info = r.info;
    final history = ((info?['history'] as List?) ?? const []).cast<int>();
    final changed = r.proposed != null && r.proposed != r.target;
    return Card(
      color: r.keep ? null : p.surface.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.xs, Space.xs, Space.s, Space.s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Checkbox(value: r.keep, onChanged: (v) => setState(() => r.keep = v ?? false)),
                if (info?['rank'] != null) ...[
                  StatusPill(_rank(info!['rank'] as int), tone: (info['rank'] as int) <= 3 ? PillTone.primary : PillTone.neutral, dense: true),
                  const SizedBox(width: Space.xs),
                ],
                Expanded(
                  child: Text(
                    r.name,
                    style: TextStyle(fontWeight: FontWeight.w600, color: r.keep ? null : AppColors.muted),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: tr('Moins'),
                  icon: const Icon(Symbols.remove_rounded),
                  onPressed: r.keep ? () => setState(() => r.target = r.target - 1) : null,
                ),
                SizedBox(
                  width: 56,
                  child: TextField(
                    controller: r.controller,
                    enabled: r.keep,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    decoration: const InputDecoration(isDense: true),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                IconButton(visualDensity: VisualDensity.compact, tooltip: tr('Plus'), icon: const Icon(Symbols.add_rounded), onPressed: r.keep ? () => setState(() => r.target = r.target + 1) : null),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 48),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (info?['share'] != null) Text(tr('{0} % de vos ventes', [decimal((info!['share'] as num).toDouble(), digits: 0)]), style: TypeScale.small),
                  if (history.isNotEmpty) Text(tr('{0} : {1} → moyenne {2}', [_sameDays, history.join(' · '), '${r.proposed ?? ''}']), style: TypeScale.small),
                  if (changed) Text(tr('Proposé : {0}, vous avez mis {1}', ['${r.proposed}', '${r.target}']), style: TypeScale.small.copyWith(color: p.primary)),
                  if ((info?['soldNow'] as int? ?? 0) > 0) Text(tr('Déjà vendu : {0}', ['${info!['soldNow']}']), style: TypeScale.small.copyWith(fontWeight: FontWeight.w600)),
                  if (_pushed.contains(r.name)) Text(tr('Avec les ventes en plus à pousser'), style: TypeScale.small.copyWith(color: p.success)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final basis = widget.data['basis'] as String?;
    final push = ((widget.data['push'] as List?) ?? const []).cast<Json>();
    final money = SessionScope.of(context).me?.canSeeMoney ?? false;
    final relevantShare = _suggested.fold<double>(0, (a, i) => a + (i['share'] as num).toDouble());
    final kept = _kept;
    final total = kept.fold<int>(0, (a, r) => a + r.target);
    final listed = _rows.map((r) => r.name).toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Où on en est
        Surface(
          child: Row(
            children: [
              Icon(_validated == null ? Symbols.pending_actions_rounded : Symbols.verified_rounded, color: _validated == null ? p.warning : p.success, size: 32),
              const SizedBox(width: Space.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _week ? tr('Semaine du {0} au {1}', [date(widget.data['startsOn'] as String), date(widget.data['endsOn'] as String)]) : date(widget.data['startsOn'] as String, weekday: true),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      _validated == null ? tr('Pas encore validés : l\'équipe ne voit rien pour l\'instant.') : tr('Validés par {0} : l\'équipe les voit.', [_validated['validatedBy'] as String]),
                      style: TypeScale.small,
                    ),
                  ],
                ),
              ),
              if (_validated?['progress'] != null) StatusPill(tr('{0} % atteint', ['${_validated!['progress']}']), tone: PillTone.success),
            ],
          ),
        ),

        _step(
          1,
          tr('Choisissez les produits'),
          basis == null
              ? tr('Pas encore assez de ventes pour proposer des chiffres : ajoutez vos produits ci-dessous.')
              : tr(
                  'Je vous propose les {0} produits qui font {1} % de vos ventes, classés du plus important au moins important. Le chiffre proposé est la moyenne des {2}. Décochez ceux que vous ne voulez pas, changez le chiffre avec − et +.',
                  ['${_suggested.length}', decimal(relevantShare, digits: 0), _sameDays],
                ),
        ),
        for (final r in _rows) _rowCard(r),
        if (_others.any((o) => !listed.contains(o['name'])))
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(tr('Autres produits ({0}), moins importants', ['${_others.where((o) => !listed.contains(o['name'])).length}'])),
            children: [
              for (final o in _others.where((o) => !listed.contains(o['name'])))
                ListTile(
                  dense: true,
                  leading: StatusPill(_rank(o['rank'] as int), tone: PillTone.neutral, dense: true),
                  title: Text(o['name'] as String),
                  subtitle: Text(tr('{0} % des ventes · moyenne {1}', [decimal((o['share'] as num).toDouble(), digits: 1), '${o['target']}'])),
                  trailing: IconButton(
                    tooltip: tr('Ajouter'),
                    icon: const Icon(Symbols.add_circle_rounded),
                    onPressed: () => setState(() => _rows.add(_Row(name: o['name'] as String, target: o['target'] as int, info: o))),
                  ),
                ),
            ],
          ),

        if ((widget.data['suggested'] as Json)['revenueTarget'] != null) ...[
          _step(2, tr('Faire mieux que d\'habitude ? (facultatif)'), tr('Choisissez de combien, je vous dis quels produits rentables pousser pour y arriver.')),
          Wrap(
            spacing: Space.xs,
            children: [
              for (final r in const [0, 5, 10, 20]) FilterPill(label: r == 0 ? tr('Non, comme d\'habitude') : '+$r %', selected: widget.raise == r, onTap: () => widget.onRaise(r)),
            ],
          ),
          const SizedBox(height: Space.xs),
          for (final x in push)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(Space.s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _pushed.contains(x['name']),
                      onChanged: (v) => _togglePush(x, v ?? false),
                      title: Text(tr('Vendre {0} {1} de plus', ['${x['extra']}', x['name'] as String]), style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(trServer(x['why'] as String)),
                    ),
                    for (final b in ((x['basis'] as List?) ?? const []).cast<Json>())
                      Row(
                        children: [
                          Expanded(child: Text(trServer(b['label'] as String), style: TypeScale.small)),
                          Text(trServer(b['value'] as String), style: TypeScale.small.copyWith(fontWeight: FontWeight.w600)),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          if (widget.raise > 0 && push.isEmpty) Text((trade.hasRecipes ? tr('Ajoutez les recettes de vos articles pour savoir lesquels pousser.') : tr('Activez le suivi du stock de vos articles pour savoir lesquels pousser.')), style: TypeScale.small),
        ],

        _step(3, tr('Pour l\'équipe')),
        if (money)
          TextField(
            controller: _revenue,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('Ventes à atteindre (DT)'), helperText: tr('Vu seulement par ceux qui voient l\'argent')),
          ),
        const SizedBox(height: Space.s),
        TextField(
          controller: _note,
          maxLength: 200,
          decoration: InputDecoration(labelText: tr('Un mot pour l\'équipe (facultatif)')),
        ),
        if (_servers.length > 1)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _split,
            onChanged: (v) => setState(() => _split = v),
            title: Text(tr('Répartir entre les personnes')),
            subtitle: Text(tr('{0} : la même part pour chacun, le reste tiré au hasard. Chacun suit sa part.', [_servers.join(', ')])),
          )
        else
          Text(
            _servers.isEmpty
                ? tr('Personne au planning à ce poste : l\'objectif est pour toute l\'équipe.')
                : tr('Une seule personne au planning : {0}.', [_servers.first]),
            style: TypeScale.small,
          ),

        const SizedBox(height: Space.m),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('{0} produits · {1} ventes en tout', ['${kept.length}', '$total']),
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: Space.s),
              FilledButton.icon(
                onPressed: _saving || kept.isEmpty ? null : _save,
                icon: const Icon(Symbols.task_alt_rounded),
                label: Text(_validated == null ? tr('Valider les objectifs') : tr('Valider les changements')),
              ),
              if (_validated != null) TextButton(onPressed: _saving ? null : () => _save(remove: true), child: Text(tr('Retirer ces objectifs'))),
            ],
          ),
        ),
        if (_validated != null) ...[const SizedBox(height: Space.m), SectionTitle(tr('Avancement de l\'équipe')), const TeamGoalsCard()],
        const SizedBox(height: Space.m),
        _Basis(data: widget.data, sameDays: _sameDays),
      ],
    );
  }
}

/// « Comment j'ai choisi ces produits », en graphiques : les ventes des jours regardés, puis la part de chaque
/// produit dans les ventes (classés), avec la limite des produits retenus.
class _Basis extends StatelessWidget {
  const _Basis({required this.data, required this.sameDays});

  final Json data;
  final String sameDays;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final dates = ((data['historyDates'] as List?) ?? const []).cast<String>();
    final revenues = (data['historyRevenues'] as List?)?.cast<int>();
    final rules = (data['rules'] as Json?) ?? const {};
    final kept = ((data['suggested'] as Json)['items'] as List).cast<Json>();
    final others = ((data['others'] as List?) ?? const []).cast<Json>();
    final all = [...kept, ...others]..sort((a, b) => (a['rank'] as int).compareTo(b['rank'] as int));
    final shown = all.take(12).toList();
    final maxShare = shown.fold<double>(1, (m, i) => math.max(m, (i['share'] as num).toDouble()));
    final keptShare = kept.fold<double>(0, (a, i) => a + (i['share'] as num).toDouble());
    // Sans les montants : le nombre d'articles vendus chaque jour
    final perDay = [for (var d = 0; d < dates.length; d++) all.fold<int>(0, (a, i) => a + (((i['history'] as List?) ?? const []).length > d ? (i['history'] as List)[d] as int : 0))];
    final short = [for (final d in dates) date(d).split(' ').take(2).join(' ')];
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Symbols.insights_rounded),
              const SizedBox(width: Space.xs),
              Expanded(child: Text(tr('Méthode de calcul'), style: Theme.of(context).textTheme.titleMedium)),
            ],
          ),
          if (dates.isEmpty) ...[
            const SizedBox(height: Space.s),
            Text(tr('Pas encore de ventes validées les {0} : rien à proposer pour l\'instant.', [sameDays])),
          ] else ...[
            const SizedBox(height: Space.m),
            Text(revenues != null ? tr('① Les ventes des {0}', [sameDays]) : tr('① Articles vendus les {0}', [sameDays]), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: Space.xs),
            BarChart(
              // Du plus ancien au plus récent
              values: [for (var d = dates.length - 1; d >= 0; d--) (revenues != null ? revenues[d] / 1000 : perDay[d]).toDouble()],
              labels: short.reversed.toList(),
              format: (v) => revenues != null ? '${v.round()} ${lang.isStandard ? 'د.ت' : 'DT'}' : '${v.round()}',
              height: 120,
              semantics: tr('Ventes des jours regardés'),
            ),
            Text(tr('L\'objectif proposé = la moyenne de ces jours.'), style: TypeScale.small),
            const SizedBox(height: Space.m),
            Text(tr('② Part de chaque produit dans les ventes'), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: Space.xs),
            for (final it in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text('${it['rank']}', style: TypeScale.small.copyWith(fontWeight: FontWeight.w600)),
                    ),
                    SizedBox(
                      width: 110,
                      child: Text(it['name'] as String, overflow: TextOverflow.ellipsis, style: TypeScale.small),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, c) => Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            height: 14,
                            width: math.max(2, c.maxWidth * (it['share'] as num).toDouble() / maxShare),
                            decoration: BoxDecoration(color: it['relevant'] == true ? p.primary : AppColors.muted.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(4)),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text('${decimal((it['share'] as num).toDouble(), digits: 0)} %', textAlign: TextAlign.right, style: TypeScale.small),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: Space.xs),
            ChartLegend(
              items: [
                (p.primary, tr('Retenus : {0} produits = {1} % des ventes', ['${kept.length}', decimal(keptShare, digits: 0)]), false),
                (AppColors.muted.withValues(alpha: 0.35), tr('Autres : pèsent peu'), false),
              ],
            ),
            const SizedBox(height: Space.xs),
            Text(
              tr('Règle : les premiers jusqu\'à {0} % des ventes ({1} à {2} produits). Écartés : vendus moins d\'un jour sur deux, ou au poids.', [
                '${rules['coverage'] ?? 70}',
                '${rules['min'] ?? 3}',
                '${rules['max'] ?? 8}',
              ]),
              style: TypeScale.small,
            ),
          ],
        ],
      ),
    );
  }
}

/// Carte « Mes objectifs » pour l'équipe : objectifs validés du jour et de la semaine, avec ce qui reste à vendre.
class TeamGoalsCard extends StatelessWidget {
  const TeamGoalsCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Loader<Json>(
      key: const ValueKey('team-goals'),
      load: () async => await SessionScope.api(context).get('/api/team-goals') as Json,
      builder: (context, data, reload) {
        final goals = [
          for (final k in ['day', 'week'])
            if (data[k] != null) data[k] as Json,
        ];
        if (goals.isEmpty) return const SizedBox.shrink();
        return Column(children: [for (final g in goals) _GoalCard(goal: g)]);
      },
    );
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({required this.goal});

  final Json goal;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final week = goal['period'] == 'week';
    final items = (goal['items'] as List).cast<Json>();
    final progress = goal['progress'] as int?;
    final revenueTarget = goal['revenueTarget'] as int?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Space.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Symbols.flag_rounded, color: p.primary),
                const SizedBox(width: Space.xs),
                Expanded(child: Text(week ? tr('Objectifs de la semaine') : tr('Objectifs du jour'), style: Theme.of(context).textTheme.titleMedium)),
                if (progress != null) StatusPill('$progress %', tone: progress >= 100 ? PillTone.success : PillTone.primary, dense: true),
              ],
            ),
            if (week) Text(tr('Encore {0} jours', ['${goal['daysLeft']}']), style: TypeScale.small),
            if (goal['note'] != null)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text('« ${goal['note']} »', style: const TextStyle(fontStyle: FontStyle.italic)),
              ),
            if (revenueTarget != null)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Text(tr('Ventes : {0} sur {1}', [dt(goal['revenueSold'] as int? ?? 0), dt(revenueTarget)])),
              ),
            const SizedBox(height: Space.s),
            for (final i in items)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(i['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        Text(
                          (i['left'] as int) == 0 ? tr('Atteint ✓') : tr('{0} sur {1} · encore {2}', ['${i['sold']}', '${i['target']}', '${i['left']}']),
                          style: TextStyle(color: (i['left'] as int) == 0 ? p.success : null),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    LinearProgressIndicator(value: (i['progress'] as int) / 100, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                    if (i['perServer'] != null && goal['shares'] == null) Text(tr('Soit {0} chacun ({1} personnes)', ['${i['perServer']}', '${goal['servers']}']), style: TypeScale.small),
                  ],
                ),
              ),
            // L'équipe voit sa propre part ; le gérant voit celle de chacun
            for (final sh in ((goal['shares'] as List?) ?? const []).cast<Json>())
              if (sh['me'] == true || (SessionScope.of(context).me?.canManage ?? false)) _Share(share: sh),
            Text(
              tr('Les ventes à la caisse et aux tables comptent tout de suite, le comptage à la fin du service. Objectifs validés par {0}.', [goal['validatedBy'] as String]),
              style: TypeScale.small,
            ),
          ],
        ),
      ),
    );
  }
}

/// Part d'un serveur dans l'objectif : la sienne en premier, mise en avant.
class _Share extends StatelessWidget {
  const _Share({required this.share});

  final Json share;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final me = share['me'] == true;
    final items = (share['items'] as List).cast<Json>();
    return Container(
      margin: const EdgeInsets.only(bottom: Space.xs),
      padding: const EdgeInsets.all(Space.s),
      decoration: BoxDecoration(color: me ? p.primary.withValues(alpha: 0.08) : null, borderRadius: BorderRadius.circular(Radii.field)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(me ? Symbols.person_rounded : Symbols.person_outline_rounded, size: 18),
              const SizedBox(width: Space.xs),
              Expanded(
                child: Text(me ? tr('Ma part') : share['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              if (share['progress'] != null) Text('${share['progress']} %'),
            ],
          ),
          for (final i in items) Text(tr('{0} : {1} sur {2}', [i['name'] as String, '${i['sold']}', '${i['target']}']), style: TypeScale.small),
        ],
      ),
    );
  }
}
