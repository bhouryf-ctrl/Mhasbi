import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/room_draft.dart';
import '../core/session.dart';
import '../ui/pieces.dart' show PickField;
import '../ui/room_plan.dart';
import '../ui/toast.dart';
import '../ui/widgets.dart';
import 'room_walls_screen.dart';

/// Dessin du plan de salle : tables posées et déplacées au doigt, numéros, places, formes, repères.
/// Rend la réponse du serveur une fois le plan enregistré, null si le gérant abandonne.
class RoomEditorScreen extends StatefulWidget {
  const RoomEditorScreen({super.key, required this.data, this.plan = 1, this.found, this.marks = const [], this.walls});

  /// Réponse de /api/tables
  final Json data;

  /// Plan ouvert en arrivant
  final int plan;

  /// Tables et repères lus sur une photo, déjà vérifiés par le gérant
  final List<Json>? found;
  final List<Json> marks;

  /// Murs lus sur la même photo : « walls » d'un plan, ou null
  final Object? walls;

  @override
  State<RoomEditorScreen> createState() => _RoomEditorScreenState();
}

class _RoomEditorScreenState extends State<RoomEditorScreen> {
  late final _before = ((widget.data['tables'] as List?) ?? const []).cast<Json>();
  late final _draft = RoomDraft(tables: _before, landmarks: ((widget.data['landmarks'] as List?) ?? const []).cast<Json>(), plans: plansIn(widget.data), plan: widget.plan, size: widget.data['planSize'] as int? ?? 40)
    ..service = ((widget.data['services'] as List?) ?? const []).cast<Json>().where((s) => s['current'] == true).firstOrNull?['key'] as String?;
  int? _selected;
  bool _busy = false;

  List<Json> get _servers => ((widget.data['servers'] as List?) ?? const []).cast<Json>();

  bool get _bookable => widget.data['reservations'] == true;

  @override
  void initState() {
    super.initState();
    if (widget.found != null) _draft.merge(widget.found!, widget.marks, walls: widget.walls);
  }

  void _change(VoidCallback edit) => setState(() {
    _draft.remember();
    edit();
  });

  void _add() {
    final like = _draft.table(_selected);
    final t = _draft.add(like: like);
    if (t == null) return Toast.show(context, error: true, tr('{0} tables au plus.', [RoomDraft.maxTables]));
    setState(() => _selected = t['key'] as int);
  }

  void _copy(Json t) {
    final n = _draft.add(x: RoomDraft.at(t['x']) + 1.5, y: RoomDraft.at(t['y']), like: t);
    if (n != null) setState(() => _selected = n['key'] as int);
  }

  Future<void> _remove(Json t) async {
    if (t['booked'] == true) return Toast.show(context, error: true, tr('Table {0} est réservée : changez d\'abord la table de cette réservation.', [t['number']]));
    if (t['id'] != null) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('Retirer la table {0} ?', [t['number']])),
          content: Text(tr('Son QR code ne prendra plus de commande. Il remarchera si vous remettez cette table.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Retirer'))),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    setState(() {
      _draft.removeTable(t['key'] as int);
      _selected = null;
    });
  }

  Future<void> _addLandmark() async {
    final type = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Ajouter un repère'), style: AppText.h2),
              Text(tr('Le client se repère mieux : « près de la fenêtre ».'), style: TypeScale.small),
              const SizedBox(height: Space.s),
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (final t in const ['entrance', 'bar', 'kitchen', 'terrace', 'window', 'toilets']) OutlinedButton(onPressed: () => Navigator.pop(c, t), child: Text(landmarkName(t))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (type == null || !mounted) return;
    final l = _draft.addLandmark(type);
    if (l != null) setState(() => _selected = l['key'] as int);
  }

  Future<void> _drawWalls() async {
    final answer = await Navigator.of(context).push<({List<Offset>? walls})>(
      MaterialPageRoute(
        builder: (_) => RoomWallsScreen(tables: _draft.placed, landmarks: _draft.marks, plan: _draft.openPlan, size: _draft.size),
      ),
    );
    if (answer != null && mounted) setState(() => _draft.setWalls(answer.walls));
  }

  void _openPlan(int plan) => setState(() {
    _draft.plan = plan;
    _selected = null;
  });

  /// Nouveau plan, ou nom et genre du plan ouvert.
  Future<void> _askPlan([Json? plan]) async {
    if (plan == null && _draft.plans.length >= RoomDraft.maxPlans) return Toast.show(context, error: true, tr('{0} plans au plus.', [RoomDraft.maxPlans]));
    final answer = await showDialog<Json>(
      context: context,
      builder: (_) => _PlanDialog(plan: plan, taken: [for (final p in _draft.plans) p['name'] as String], tables: _draft.placed.length),
    );
    if (answer == null || !mounted) return;
    setState(() {
      _selected = null;
      if (answer['remove'] == true) return _draft.removePlan(plan!['id'] as int);
      final name = answer['name'] as String, outdoor = answer['outdoor'] as bool, facade = outdoor && answer['facade'] == true;
      plan == null ? _draft.addPlan(name, outdoor: outdoor, facade: facade) : _draft.changePlan(plan['id'] as int, name, outdoor: outdoor, facade: facade);
    });
  }

  Widget _tabs() => Padding(
    padding: const EdgeInsets.only(bottom: Space.xs),
    child: PlanTabs(
      plans: _draft.plans,
      current: _draft.plan,
      onPick: _openPlan,
      trailing: Row(
        children: [
          IconButton(tooltip: tr('Modifier ce plan'), onPressed: () => _askPlan(_draft.plans.firstWhere((p) => p['id'] == _draft.plan)), icon: const Icon(Symbols.edit_rounded, size: 20)),
          // Avec plusieurs onglets, le mot ne tient plus sur un téléphone
          _draft.plans.length < 2
              ? TextButton.icon(onPressed: _askPlan, icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Ajouter un plan')))
              : IconButton(tooltip: tr('Ajouter un plan'), onPressed: _askPlan, icon: const Icon(Symbols.add_circle_rounded, size: 22)),
        ],
      ),
    ),
  );

  Future<void> _askNumber(Json t) async {
    final c = TextEditingController(text: '${t['number']}');
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    final n = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Numéro de la table')),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
          decoration: InputDecoration(helperText: t['id'] == null ? null : tr('Le QR code reste le même ; réimprimez sa carte pour montrer le nouveau numéro.'), helperMaxLines: 3),
          onSubmitted: (v) => Navigator.pop(context, int.tryParse(v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(c.text)), child: Text(tr('Valider'))),
        ],
      ),
    );
    if (n != null && n > 0 && mounted) _change(() => t['number'] = n);
  }

  Future<bool> _leave() async {
    if (!_draft.changed) return true;
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(tr('Quitter sans enregistrer ?')),
            content: Text(tr('Les changements du plan seront perdus.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Quitter'))),
              FilledButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Continuer le plan'))),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final api = SessionScope.api(context), print = _draft.toPrint(_before);
    try {
      final data = await api.put('/api/tables/plan', _draft.body) as Json;
      if (!mounted) return;
      if (print.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(tr('Plan enregistré')),
            content: Text(
              print.length > 12
                  ? tr('Imprimez les QR codes : {0} tables sont nouvelles ou ont changé de numéro.', [print.length])
                  : tr('Imprimez les QR codes des tables nouvelles ou renumérotées : {0}.', [print.join(', ')]),
            ),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('Compris')))],
          ),
        );
      }
      if (mounted) Navigator.pop(context, data);
    } catch (e) {
      if (mounted) {
        showError(context, e);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final twice = _draft.duplicates, over = _draft.overlaps;
    final problem = twice.isNotEmpty
        ? tr('Le numéro {0} est sur deux tables : changez-en un.', [twice.first])
        : over.isNotEmpty
        ? tr('Des tables sont l\'une sur l\'autre : écartez-les.')
        : null;
    final wrong = roomAlert;
    RoomTint tint(Json t) => twice.contains(t['number']) || over.contains(t['key'])
        ? wrong
        : !_bookable || t['online'] != false
        ? roomTint(RoomState.free)
        : roomTint(RoomState.blocked);

    Widget plan(double height) => RoomPlan(
      tables: _draft.placed,
      landmarks: _draft.marks,
      outdoor: _draft.openPlan['outdoor'] == true,
      walls: _draft.walls,
      facade: _draft.openPlan['facade'] == true,
      title: _draft.plans.length < 2 ? null : planName(_draft.openPlan),
      size: _draft.size,
      maxHeight: height,
      tint: tint,
      selected: _selected,
      onTap: (t) => setState(() => _selected = t['key'] as int),
      onTapLandmark: (l) => setState(() => _selected = l['key'] as int),
      onTapEmpty: () => setState(() => _selected = null),
      onMoveStart: (t) => setState(() {
        _draft.remember();
        _selected = t['key'] as int;
      }),
      onMove: (t, x, y) => setState(() {
        t['x'] = _draft.snap(x, RoomDraft.at(t['w'] ?? 1));
        t['y'] = _draft.snap(y, RoomDraft.at(t['h'] ?? 1));
      }),
      onMoveEnd: () => setState(() {}),
    );

    final table = _draft.table(_selected), mark = _draft.landmark(_selected);
    final panel = table != null
        ? _tablePanel(table)
        : mark != null
        ? _markPanel(mark)
        : _addPanel();

    return PopScope(
      canPop: !_draft.changed,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        final nav = Navigator.of(context);
        if (await _leave()) nav.pop();
      },
      child: Scaffold(
        appBar: PageBar(
          title: Text(tr('Plan de salle')),
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: Space.xs, start: Space.xxs),
              child: FilledButton(onPressed: _busy || problem != null || !_draft.changed ? null : _save, child: Text(tr('Enregistrer'))),
            ),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              final out = _draft.outside;
              final warning = problem == null && out.isEmpty
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(bottom: Space.xs),
                      child: problem == null ? Notice(tr('Hors des murs : {0}. Glissez-les dans la salle.', [out.map((t) => t['number']).join(', ')]), tone: Tone.warn) : Notice(problem, tone: Tone.danger),
                    );
              if (box.maxWidth >= 900) {
                return Padding(
                  padding: const EdgeInsets.all(Space.m),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _tabs(),
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, b) => Align(alignment: Alignment.topCenter, child: plan(b.maxHeight)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: Space.m),
                      SizedBox(
                        width: 340,
                        child: SingleChildScrollView(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [?warning, _history(), panel]),
                        ),
                      ),
                    ],
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(padding: const EdgeInsets.fromLTRB(Space.s, Space.xs, Space.s, 0), child: _tabs()),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.xs),
                      child: LayoutBuilder(
                        builder: (context, b) => Align(alignment: Alignment.topCenter, child: plan(b.maxHeight)),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * .55),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(Space.s),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [?warning, _history(), panel]),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Conseil du moment, et retour en arrière toujours à portée de pouce
  Widget _history() => Row(
    children: [
      Expanded(
        child: Text(_draft.placed.isEmpty ? tr('Ajoutez vos tables, puis glissez-les à leur place.') : tr('Glissez une table pour la déplacer. Touchez-la pour la modifier.'), style: TypeScale.small),
      ),
      IconButton(tooltip: tr('Annuler le dernier changement'), onPressed: _draft.canUndo ? () => setState(_draft.undo) : null, icon: const Icon(Symbols.undo_rounded)),
      IconButton(tooltip: tr('Refaire'), onPressed: _draft.canRedo ? () => setState(_draft.redo) : null, icon: const Icon(Symbols.redo_rounded)),
    ],
  );

  Widget _addPanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_draft.unplaced.isNotEmpty) ...[
        Text(tr('À placer'), style: TypeScale.h3),
        const SizedBox(height: Space.xxs),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              if (_draft.unplaced.length > 1)
                FilterPill(
                  label: tr('Toutes ({0})', [_draft.unplaced.length]),
                  selected: true,
                  onTap: () => _change(() {
                    for (final t in _draft.unplaced) {
                      _draft.place(t);
                    }
                  }),
                ),
              for (final t in _draft.unplaced)
                FilterPill(
                  label: t['name'] as String? ?? tr('Table {0}', [t['number']]),
                  selected: false,
                  onTap: () => _change(() {
                    _draft.place(t);
                    _selected = t['key'] as int;
                  }),
                ),
            ],
          ),
        ),
        const SizedBox(height: Space.xs),
      ],
      Wrap(
        spacing: Space.xs,
        runSpacing: Space.xs,
        children: [
          FilledButton.icon(onPressed: _add, icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Ajouter une table'))),
          OutlinedButton(
            onPressed: () {
              if (_draft.addRow().isEmpty) return Toast.show(context, error: true, tr('{0} tables au plus.', [RoomDraft.maxTables]));
              setState(() {});
            },
            child: Text(tr('Rangée de 4')),
          ),
          OutlinedButton(onPressed: _drawWalls, child: Text(_draft.openPlan['outdoor'] == true ? tr('Contour') : tr('Murs'))),
          OutlinedButton(onPressed: _addLandmark, child: Text(tr('Repère'))),
          if (_draft.placed.isNotEmpty) OutlinedButton(onPressed: () => setState(_draft.turn), child: Text(tr('Tourner le plan'))),
        ],
      ),
    ],
  );

  Widget _tablePanel(Json t) {
    final seats = t['seats'] as int? ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => _askNumber(t),
                  icon: const Icon(Symbols.edit_rounded, size: 18),
                  label: Text(tr('Table {0}', [t['number']]), style: AppText.h2),
                ),
              ),
            ),
            IconButton(tooltip: tr('Fermer'), onPressed: () => setState(() => _selected = null), icon: const Icon(Symbols.close_rounded)),
          ],
        ),
        Row(
          children: [
            Expanded(child: Text(tr('Places'))),
            IconButton(tooltip: tr('Une place de moins'), onPressed: seats > 1 ? () => _change(() => t['seats'] = seats - 1) : null, icon: const Icon(Symbols.remove_circle_rounded)),
            SizedBox(
              width: 32,
              child: Text(seats == 0 ? '?' : '$seats', textAlign: TextAlign.center, style: AppText.h2),
            ),
            IconButton(tooltip: tr('Une place de plus'), onPressed: seats < 99 ? () => _change(() => t['seats'] = seats + 1) : null, icon: const Icon(Symbols.add_circle_rounded)),
          ],
        ),
        const SizedBox(height: Space.xxs),
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (shape, name) in [('square', tr('Carrée')), ('round', tr('Ronde')), ('long', tr('Longue'))])
              ChoiceChip(label: Text(name), selected: (t['shape'] ?? 'square') == shape, onSelected: (_) => _change(() => t['shape'] = shape)),
            if (t['shape'] != 'round') IconButton(tooltip: tr('Tourner'), onPressed: () => _change(() => t['rotated'] = t['rotated'] != true), icon: const Icon(Symbols.rotate_90_degrees_cw_rounded)),
          ],
        ),
        if (_draft.plans.length > 1) ...[
          const SizedBox(height: Space.xs),
          PickField<int>(
            label: tr('Plan de la table'),
            options: [for (final p in _draft.plans) (p['id'] as int, planName(p))],
            value: planOf(t),
            hint: '',
            onPick: (v) {
              if (v == planOf(t)) return;
              _change(() {
                _draft
                  ..plan = v!
                  ..place(t);
              });
            },
          ),
        ],
        if (_servers.isNotEmpty) ...[
          const SizedBox(height: Space.xs),
          PickField<int?>(
            label: tr('Serveur de la table'),
            options: [(null, tr('Sans serveur')), for (final s in _servers) (s['id'] as int, s['name'] as String)],
            value: _servers.any((s) => s['id'] == t['serverId']) ? t['serverId'] as int? : null,
            hint: tr('Sans serveur'),
            onPick: (v) => _change(
              () => t
                ..['serverId'] = v
                ..['serverPicked'] = true,
            ),
          ),
          const SizedBox(height: Space.xs),
        ],
        if (_bookable)
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, value: t['online'] != false, onChanged: (v) => _change(() => t['online'] = v), title: Text(tr('Proposée aux clients en ligne'))),
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          children: [
            OutlinedButton.icon(onPressed: () => _copy(t), icon: const Icon(Symbols.content_copy_rounded, size: 18), label: Text(tr('Copier'))),
            TextButton.icon(
              onPressed: () => _remove(t),
              icon: const Icon(Symbols.delete_rounded, size: 18),
              label: Text(tr('Retirer')),
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            ),
          ],
        ),
      ],
    );
  }

  Widget _markPanel(Json l) {
    Widget size(String label, String k) => Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(
          tooltip: tr('Moins'),
          onPressed: RoomDraft.at(l[k]) > .5 ? () => _change(() => l[k] = RoomDraft.at(l[k]) > 1 ? RoomDraft.at(l[k]) - .5 : .4) : null,
          icon: const Icon(Symbols.remove_circle_rounded),
        ),
        IconButton(
          tooltip: tr('Plus'),
          onPressed: RoomDraft.at(l[k]) + RoomDraft.at(l[k == 'w' ? 'x' : 'y']) + .5 <= _draft.size ? () => _change(() => l[k] = RoomDraft.at(l[k]) + .5) : null,
          icon: const Icon(Symbols.add_circle_rounded),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(landmarkName(l['type'] as String?), style: AppText.h2)),
            IconButton(tooltip: tr('Fermer'), onPressed: () => setState(() => _selected = null), icon: const Icon(Symbols.close_rounded)),
          ],
        ),
        size(tr('Largeur'), 'w'),
        size(tr('Hauteur'), 'h'),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => setState(() {
              _draft.removeLandmark(l['key'] as int);
              _selected = null;
            }),
            icon: const Icon(Symbols.delete_rounded, size: 18),
            label: Text(tr('Retirer')),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
          ),
        ),
      ],
    );
  }
}

/// Nom d'un plan, et s'il est dehors : le dessin change (dalles et haie au lieu du parquet et des murs).
class _PlanDialog extends StatefulWidget {
  const _PlanDialog({required this.plan, required this.taken, required this.tables});

  final Json? plan;
  final List<String> taken;

  /// Tables posées dessus
  final int tables;

  @override
  State<_PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends State<_PlanDialog> {
  late final _free = [
    for (final n in planNames)
      if (!widget.taken.contains(n)) n,
  ];

  /// Nom proposé choisi ; nul : celui qui est écrit
  late String? _preset = widget.plan == null ? _free.firstOrNull : null;
  late bool _facade = widget.plan?['facade'] == true;
  late bool _outdoor = widget.plan == null ? _outside(_preset) : widget.plan!['outdoor'] == true;
  late final _name = TextEditingController(text: widget.plan == null ? '' : planName(widget.plan!));

  static bool _outside(String? name) => name == 'Extérieur' || name == 'Terrasse';

  /// Un nom proposé est gardé en français : il s'affiche ensuite dans la langue de chacun
  String get _value {
    final typed = _name.text.trim();
    return _preset ?? planNames.where((n) => planName({'name': n}) == typed).firstOrNull ?? typed;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    return AlertDialog(
      title: Text(plan == null ? tr('Ajouter un plan') : tr('Modifier ce plan')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (plan == null) ...[
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (final n in _free)
                    ChoiceChip(
                      label: Text(planName({'name': n})),
                      selected: _preset == n,
                      onSelected: (_) => setState(() {
                        _preset = n;
                        _outdoor = _outside(n);
                        _name.clear();
                      }),
                    ),
                ],
              ),
              const SizedBox(height: Space.s),
            ],
            TextField(
              controller: _name,
              inputFormatters: [LengthLimitingTextInputFormatter(30)],
              decoration: InputDecoration(labelText: plan == null ? tr('Ou un autre nom') : tr('Nom du plan')),
              onChanged: (v) => setState(() => _preset = v.trim().isEmpty && plan == null ? _free.firstOrNull : null),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _outdoor,
              onChanged: (v) => setState(() => _outdoor = v),
              title: Text(tr('En plein air')),
              subtitle: Text(tr('Dessiné avec des dalles et une haie, sans murs.')),
            ),
            if (_outdoor)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _facade,
                onChanged: (v) => setState(() => _facade = v),
                title: Text(tr('Contre le bâtiment')),
                subtitle: Text(tr('Un mur au fond, la haie devant.')),
              ),
            if (plan != null && plan['id'] != RoomDraft.firstPlan) ...[
              TextButton.icon(
                onPressed: () => Navigator.pop(context, <String, dynamic>{'remove': true}),
                icon: const Icon(Symbols.delete_rounded, size: 18),
                label: Text(tr('Retirer ce plan')),
                style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              ),
              if (widget.tables > 0) Text(tr('Ses {0} table(s) seront à replacer sur un autre plan. Leurs QR codes ne changent pas.', [widget.tables]), style: TypeScale.small),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
        FilledButton(onPressed: _value.isEmpty ? null : () => Navigator.pop(context, <String, dynamic>{'name': _value, 'outdoor': _outdoor, 'facade': _facade}), child: Text(tr('Valider'))),
      ],
    );
  }
}
