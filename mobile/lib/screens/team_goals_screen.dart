import 'dart:math' as math;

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
  int _raise = 10;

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
            key: ValueKey('$_period-$iso-$_version-$_raise'),
            load: () async => await SessionScope.api(context).get('/api/team-goals/suggest', {'period': _period, 'date': iso, 'raise': '$_raise'}) as Json,
            builder: (context, data, reload) => _Editor(data: data, raise: _raise, onRaise: (r) => setState(() => _raise = r), onSaved: () => setState(() => _version++)),
          ),
        ],
      ),
    );
  }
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
  late final Json _suggested = widget.data['suggested'] as Json;
  late final List<({String name, TextEditingController target, int? proposed})> _rows = _initRows();
  late final _revenue = TextEditingController(text: _initRevenue());
  late final _note = TextEditingController(text: _validated?['note'] as String? ?? '');
  final _add = TextEditingController();
  final _pushed = <String>{};
  late bool _split = _validated?['shares'] != null || ((widget.data['servers'] as List?)?.length ?? 0) > 1;
  bool _saving = false;

  /// Confirmer (ou retirer) un article à pousser : ses ventes en plus s'ajoutent à l'objectif.
  void _togglePush(Json p, bool on) {
    final name = p['name'] as String;
    final extra = p['extra'] as int;
    setState(() {
      final i = _rows.indexWhere((r) => r.name == name);
      if (on) {
        _pushed.add(name);
        if (i >= 0) {
          _rows[i].target.text = '${(int.tryParse(_rows[i].target.text) ?? 0) + extra}';
        } else {
          _rows.add((name: name, target: TextEditingController(text: '${(p['usual'] as int) + extra}'), proposed: null));
        }
      } else {
        _pushed.remove(name);
        if (i >= 0) _rows[i].target.text = '${math.max(0, (int.tryParse(_rows[i].target.text) ?? 0) - extra)}';
      }
    });
  }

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
        const SizedBox(height: Space.m),
        if (widget.data['suggested']?['revenueTarget'] != null) ...[
          SectionTitle(tr('Pour faire mieux que d\'habitude')),
          Wrap(
            spacing: Space.xs,
            children: [
              for (final r in const [0, 5, 10, 20])
                FilterPill(label: r == 0 ? tr('Comme d\'habitude') : '+$r %', selected: widget.raise == r, onTap: () => widget.onRaise(r)),
            ],
          ),
          const SizedBox(height: Space.xs),
          for (final p in ((widget.data['push'] as List?) ?? const []).cast<Json>())
            Card(
              child: Padding(
                padding: const EdgeInsets.all(Space.s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _pushed.contains(p['name']),
                      onChanged: (v) => _togglePush(p, v ?? false),
                      title: Text(tr('Vendre {0} {1} de plus', ['${p['extra']}', p['name'] as String]), style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(trServer(p['why'] as String)),
                    ),
                    Text(tr('Les chiffres utilisés :'), style: TypeScale.small),
                    for (final b in ((p['basis'] as List?) ?? const []).cast<Json>())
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
          if (widget.raise > 0 && ((widget.data['push'] as List?) ?? const []).isEmpty)
            Text(tr('Ajoutez les recettes de vos articles pour savoir lesquels pousser.'), style: TypeScale.small),
          const SizedBox(height: Space.s),
        ],
        if (((widget.data['servers'] as List?) ?? const []).length > 1)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _split,
            onChanged: (v) => setState(() => _split = v),
            title: Text(tr('Répartir entre les serveurs')),
            subtitle: Text(tr('{0} : la même part pour chacun, le reste tiré au hasard. Chacun suit sa part.', [((widget.data['servers'] as List).cast<String>()).join(', ')])),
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
                    if (i['perServer'] != null && goal['shares'] == null) Text(tr('Soit {0} chacun ({1} serveurs)', ['${i['perServer']}', '${goal['servers']}']), style: TypeScale.small),
                  ],
                ),
              ),
            // L'équipe voit sa propre part ; le gérant voit celle de chacun
            for (final sh in ((goal['shares'] as List?) ?? const []).cast<Json>())
              if (sh['me'] == true || (SessionScope.of(context).me?.canManage ?? false)) _Share(share: sh),
            Text(tr('Les ventes à la caisse et aux tables comptent tout de suite, le comptage à la fin du service. Objectifs validés par {0}.', [goal['validatedBy'] as String]), style: TypeScale.small),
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
      decoration: BoxDecoration(color: me ? p.primary.withValues(alpha: 0.08) : null, borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(me ? Symbols.person_rounded : Symbols.person_outline_rounded, size: 18),
              const SizedBox(width: Space.xs),
              Expanded(child: Text(me ? tr('Ma part') : share['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700))),
              if (share['progress'] != null) Text('${share['progress']} %'),
            ],
          ),
          for (final i in items) Text(tr('{0} : {1} sur {2}', [i['name'] as String, '${i['sold']}', '${i['target']}']), style: TypeScale.small),
        ],
      ),
    );
  }
}
