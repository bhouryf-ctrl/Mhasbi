import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Objectifs de l'équipe : l'analyse propose, le gérant corrige puis valide ; les serveurs les voient ensuite.
class TeamGoalsScreen extends StatefulWidget {
  const TeamGoalsScreen({super.key});

  @override
  State<TeamGoalsScreen> createState() => _TeamGoalsScreenState();
}

class _TeamGoalsScreenState extends State<TeamGoalsScreen> {
  String _period = 'day';
  DateTime _date = DateTime.now();
  int _version = 0;

  @override
  Widget build(BuildContext context) {
    final iso = isoDate(_date);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Objectifs de l\'équipe'))),
      body: ScreenList(
        children: [
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'day', label: Text(tr('Du jour')), icon: const Icon(Symbols.today_rounded)),
              ButtonSegment(value: 'week', label: Text(tr('De la semaine')), icon: const Icon(Symbols.date_range_rounded)),
            ],
            selected: {_period},
            onSelectionChanged: (s) => setState(() => _period = s.first),
          ),
          const SizedBox(height: Space.s),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => setState(() => _date = _date.subtract(Duration(days: _period == 'week' ? 7 : 1)))),
              TextButton(
                onPressed: () async {
                  final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2024), lastDate: DateTime.now().add(const Duration(days: 60)));
                  if (d != null) setState(() => _date = d);
                },
                child: Text(date(iso, weekday: true)),
              ),
              IconButton(icon: const Icon(Symbols.chevron_right_rounded), onPressed: () => setState(() => _date = _date.add(Duration(days: _period == 'week' ? 7 : 1)))),
            ],
          ),
          Loader<Json>(
            key: ValueKey('$_period-$iso-$_version'),
            load: () async => await SessionScope.api(context).get('/api/team-goals/suggest', {'period': _period, 'date': iso}) as Json,
            builder: (context, data, reload) => _Editor(data: data, onSaved: () => setState(() => _version++)),
          ),
        ],
      ),
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor({required this.data, required this.onSaved});

  final Json data;
  final VoidCallback onSaved;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final Json? _validated = widget.data['validated'] as Json?;
  late final Json _suggested = widget.data['suggested'] as Json;
  late final List<({String name, TextEditingController target, int? proposed})> _rows = _initRows();
  late final _revenue = TextEditingController(text: _initRevenue());
  late final _note = TextEditingController(text: _validated?['note'] as String? ?? '');
  final _add = TextEditingController();
  bool _saving = false;

  List<({String name, TextEditingController target, int? proposed})> _initRows() {
    final proposed = {for (final i in (_suggested['items'] as List).cast<Json>()) i['name'] as String: i['target'] as int};
    final base = _validated == null ? (_suggested['items'] as List).cast<Json>() : (_validated['items'] as List).cast<Json>();
    return [for (final i in base) (name: i['name'] as String, target: TextEditingController(text: '${i['target']}'), proposed: proposed[i['name']])];
  }

  String _initRevenue() {
    final v = (_validated?['revenueTarget'] ?? _suggested['revenueTarget']) as int?;
    return v == null ? '' : (v / 1000).toStringAsFixed(0);
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.target.dispose();
    }
    _revenue.dispose();
    _note.dispose();
    _add.dispose();
    super.dispose();
  }

  Future<void> _save({bool remove = false}) async {
    setState(() => _saving = true);
    try {
      final revenue = double.tryParse(_revenue.text.replaceAll(',', '.').replaceAll(' ', ''));
      await SessionScope.api(context).put('/api/team-goals', {
        'period': widget.data['period'],
        'date': widget.data['startsOn'],
        'items': remove ? <Json>[] : [for (final r in _rows) if ((int.tryParse(r.target.text) ?? 0) > 0) {'name': r.name, 'target': int.parse(r.target.text)}],
        'revenueTarget': remove || revenue == null ? null : (revenue * 1000).round(),
        'note': remove || _note.text.trim().isEmpty ? null : _note.text.trim(),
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

  @override
  Widget build(BuildContext context) {
    final week = widget.data['period'] == 'week';
    final basis = widget.data['basis'] as String?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (week) Text(tr('Semaine du {0} au {1}', [date(widget.data['startsOn'] as String), date(widget.data['endsOn'] as String)]), textAlign: TextAlign.center, style: TypeScale.small),
        const SizedBox(height: Space.xs),
        if (_validated != null)
          Notice(tr('Validés par {0}. Vous pouvez les corriger et valider de nouveau.', [_validated['validatedBy'] as String]), tone: Tone.ok)
        else
          Notice(basis == null ? tr('Pas encore assez de ventes pour proposer des chiffres : saisissez vos objectifs.') : tr('Proposition de l\'analyse ({0}) : corrigez si besoin, puis validez.', [trServer(basis)]), tone: Tone.info),
        const SizedBox(height: Space.s),
        Surface(
          child: Column(
            children: [
              for (final (i, r) in _rows.indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(r.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            if (r.proposed != null) Text(tr('Proposé : {0}', ['${r.proposed}']), style: TypeScale.small),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 90,
                        child: TextField(controller: r.target, keyboardType: TextInputType.number, textAlign: TextAlign.end, decoration: InputDecoration(isDense: true, suffixText: tr('ventes'))),
                      ),
                      IconButton(tooltip: tr('Retirer'), icon: const Icon(Symbols.close_rounded), onPressed: () => setState(() => _rows.removeAt(i).target.dispose())),
                    ],
                  ),
                ),
              Row(
                children: [
                  Expanded(child: TextField(controller: _add, decoration: InputDecoration(isDense: true, hintText: tr('Ajouter un produit (nom exact de la carte)')))),
                  IconButton(
                    icon: const Icon(Symbols.add_rounded),
                    onPressed: () {
                      final name = _add.text.trim();
                      if (name.isEmpty || _rows.any((r) => r.name.toLowerCase() == name.toLowerCase())) return;
                      setState(() => _rows.add((name: name, target: TextEditingController(text: '10'), proposed: null)));
                      _add.clear();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.s),
        if (SessionScope.of(context).me?.canSeeMoney ?? false)
          TextField(controller: _revenue, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Ventes à atteindre (DT, vu seulement par ceux qui voient l\'argent)'))),
        const SizedBox(height: Space.s),
        TextField(controller: _note, maxLength: 200, decoration: InputDecoration(labelText: tr('Mot pour l\'équipe (facultatif)'))),
        const SizedBox(height: Space.s),
        FilledButton.icon(onPressed: _saving ? null : _save, icon: const Icon(Symbols.task_alt_rounded), label: Text(tr('Valider les objectifs'))),
        if (_validated != null) TextButton(onPressed: _saving ? null : () => _save(remove: true), child: Text(tr('Retirer ces objectifs'))),
      ],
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
        final goals = [for (final k in ['day', 'week']) if (data[k] != null) data[k] as Json];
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
            if (goal['note'] != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('« ${goal['note']} »', style: const TextStyle(fontStyle: FontStyle.italic))),
            if (revenueTarget != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text(tr('Ventes : {0} sur {1}', [dt(goal['revenueSold'] as int? ?? 0), dt(revenueTarget)]))),
            const SizedBox(height: Space.s),
            for (final i in items)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(i['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600))),
                        Text(
                          (i['left'] as int) == 0 ? tr('Atteint ✓') : tr('{0} sur {1} · encore {2}', ['${i['sold']}', '${i['target']}', '${i['left']}']),
                          style: TextStyle(color: (i['left'] as int) == 0 ? p.success : null),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    LinearProgressIndicator(value: (i['progress'] as int) / 100, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                    if (i['perServer'] != null) Text(tr('Soit {0} chacun ({1} serveurs)', ['${i['perServer']}', '${goal['servers']}']), style: TypeScale.small),
                  ],
                ),
              ),
            Text(tr('Les ventes comptent dès que la fin de service est validée. Objectifs validés par {0}.', [goal['validatedBy'] as String]), style: TypeScale.small),
          ],
        ),
      ),
    );
  }
}
