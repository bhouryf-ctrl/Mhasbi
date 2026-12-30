import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/room_plan.dart';
import '../ui/toast.dart';
import '../ui/widgets.dart';
import 'home_shell.dart';

/// Mise en place, service par service : on choisit une personne qui travaille, puis on touche ses tables.
/// Rend la réponse du serveur une fois l'affectation enregistrée, null si le gérant abandonne.
class TableServersScreen extends StatefulWidget {
  const TableServersScreen({super.key, required this.data});

  /// Réponse de /api/tables
  final Json data;

  @override
  State<TableServersScreen> createState() => _TableServersScreenState();
}

class _TableServersScreenState extends State<TableServersScreen> {
  late final _tables = ((widget.data['tables'] as List?) ?? const []).cast<Json>();

  /// Services de la journée, chacun avec l'équipe et ce que chaque personne fait ce jour-là (voir TableServers::services)
  late final _services = switch (((widget.data['services'] as List?) ?? const []).cast<Json>()) {
    [] => [
      // Réponse gardée d'une version d'avant : toute la journée, sans planning
      <String, dynamic>{
        'current': true,
        'people': widget.data['servers'] ?? const [],
        'assigned': {
          for (final t in _tables)
            if (t['serverId'] != null) '${t['id']}': t['serverId'],
        },
      },
    ],
    final all => all,
  };
  late int _at = math.max(0, _services.indexWhere((s) => s['current'] == true));
  late final _before = [
    for (final s in _services) {for (final t in _tables) t['id'] as int: _map(s['assigned'])['${t['id']}'] as int?},
  ];
  late final _plan = [for (final b in _before) {...b}];
  late int? _chosen = _first;
  bool _busy = false;

  /// Personnes d'un autre poste, remplaçants et absents : montrés à la demande
  bool _everyone = false;

  Json get _service => _services[_at];
  List<Json> get _servers => (_service['people'] as List).cast<Json>();
  Map<int, int?> get _now => _plan[_at];

  /// Le serveur envoie une liste vide quand il n'y a aucune table
  static Map _map(Object? v) => v is Map ? v : const {};

  static bool _works(Json s) => const {null, 'planned', 'open'}.contains(s['state']);

  /// Ceux qu'on propose d'emblée : en salle et présents à ce service, ou qui ont déjà une table
  List<Json> get _offered {
    final working = _servers.where(_works).toList();
    final waiting = working.any((s) => s['waits'] == true);
    return [
      for (final s in _servers)
        if ((_works(s) && (!waiting || s['waits'] == true)) || _now.containsValue(s['id'])) s,
    ];
  }

  List<Json> get _others => [
    for (final s in _servers)
      if (!_offered.contains(s) && (_works(s) || s['state'] == 'free')) s,
  ];

  List<Json> get _away => [
    for (final s in _servers)
      if (!_offered.contains(s) && !_works(s) && s['state'] != 'free') s,
  ];

  int? get _first => _offered.firstOrNull?['id'] as int?;

  List<Json> get _changes => [
    for (final (i, now) in _plan.indexed)
      for (final e in now.entries)
        if (e.value != _before[i][e.key]) {'tableId': e.key, 'serverId': e.value, 'service': ?_services[i]['key']},
  ];

  void _open(int service) => setState(() {
    _at = service;
    _everyone = false;
    if (!_offered.any((s) => s['id'] == _chosen)) _chosen = _first;
  });

  int _index(int? server) => _servers.indexWhere((s) => s['id'] == server);

  RoomTint _tint(Json t) {
    final i = _index(_now[t['id']]);
    return i < 0 ? roomTint(RoomState.blocked) : serverTint(i);
  }

  String? _name(Json t) {
    final i = _index(_now[t['id']]);
    return i < 0 ? null : _servers[i]['name'] as String;
  }

  /// Une table déjà à ce serveur est libérée ; sinon elle passe à lui.
  void _tap(Json t) {
    if (_chosen == null) return Toast.show(context, error: true, tr('Choisissez d\'abord une personne.'));
    setState(() {
      final id = t['id'] as int;
      _now[id] = _now[id] == _chosen ? null : _chosen;
    });
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final data = await SessionScope.api(context).put('/api/tables/servers', {
        'assignments': _changes,
      }) as Json;
      if (mounted) Navigator.pop(context, data);
    } catch (e) {
      if (!mounted) return;
      showError(context, e);
      setState(() => _busy = false);
    }
  }

  Future<bool> _leave() async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('Quitter sans enregistrer ?')),
          content: Text(tr('L\'affectation des tables ne changera pas.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Quitter'))),
            FilledButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Continuer'))),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final changed = _changes.isNotEmpty;
    return PopScope(
      canPop: !changed || _busy,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        final nav = Navigator.of(context);
        if (await _leave()) nav.pop();
      },
      child: Scaffold(
        appBar: PageBar(
          title: Text(tr('Serveurs et tables')),
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: Space.xs, start: Space.xxs),
              child: FilledButton(onPressed: _busy || !changed ? null : _save, child: Text(tr('Enregistrer'))),
            ),
          ],
        ),
        body: SafeArea(
          child: _servers.isEmpty
              ? Center(
                  child: EmptyState(
                    title: tr('Aucun serveur dans l\'équipe'),
                    message: tr('Ajoutez d\'abord vos serveurs dans les Salariés, puis revenez leur donner des tables.'),
                    art: EmptyArt.notebook,
                    action: tr('Ouvrir les Salariés'),
                    onAction: () => HomeShell.open(context, 'hr'),
                  ),
                )
              : LayoutBuilder(builder: (context, box) => box.maxWidth >= 900 ? _wide(box.maxHeight) : _narrow(box.maxHeight)),
        ),
      ),
    );
  }

  Widget _narrow(double height) => ListView(
    padding: const EdgeInsets.all(Space.s),
    children: [
      ..._choice(),
      const SizedBox(height: Space.s),
      ..._room(height * .62),
      const SizedBox(height: Space.s),
      _hint(),
    ],
  );

  Widget _wide(double height) => Padding(
    padding: const EdgeInsets.all(Space.m),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _room(height - 2 * Space.m)),
          ),
        ),
        const SizedBox(width: Space.m),
        SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ..._choice(),
                const SizedBox(height: Space.m),
                _hint(),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  static String _serviceName(Json s) => switch (s['key']) {
    'morning' => tr('Matin'),
    'afternoon' => tr('Après-midi'),
    _ => tr('Soir'),
  };

  Widget _chip(Json s) => ChoiceChip(
    avatar: CircleAvatar(backgroundColor: serverTint(_index(s['id'] as int)).line, radius: 7),
    label: Text(['${s['name']}', '${_now.values.where((v) => v == s['id']).length}', if (s['hours'] != null) ltr(s['hours'] as String)].join(' · ')),
    showCheckmark: false,
    selected: _chosen == s['id'],
    onSelected: (_) => setState(() => _chosen = s['id'] as int),
  );

  Widget _chips(List<Widget> chips) => Wrap(spacing: Space.xs, runSpacing: Space.xs, children: chips);

  List<Widget> _choice() {
    final free = _now.values.where((v) => _index(v) < 0).length;
    final offered = _offered, others = _others, away = _away;
    final planned = _service['planned'] == true;
    return [
      if (_services.length > 1) ...[
        SegmentTabs(
          items: [
            for (final (i, s) in _services.indexed)
              (i, switch (s['key']) {'morning' => Symbols.wb_twilight_rounded, 'afternoon' => Symbols.sunny_rounded, _ => Symbols.bedtime_rounded}, _serviceName(s)),
          ],
          selected: _at,
          onSelect: _open,
        ),
        const SizedBox(height: Space.s),
      ],
      Text(tr('Choisissez un serveur, puis touchez ses tables.'), style: TypeScale.h3),
      if (_service['key'] != null) ...[
        const SizedBox(height: Space.xxs),
        Text(
          !planned
              ? tr('Aucun serveur au planning aujourd\'hui : toute l\'équipe est proposée.')
              : offered.isEmpty
              ? tr('Personne n\'est au planning pour ce service.')
              : tr('Au planning aujourd\'hui, service de {0}.', [ltr('${_service['start']} – ${_service['end']}')]),
          style: TypeScale.small,
        ),
      ],
      const SizedBox(height: Space.xs),
      _chips([
        for (final s in offered) _chip(s),
        if (!_everyone && (others.isNotEmpty || away.isNotEmpty)) TextButton(onPressed: () => setState(() => _everyone = true), child: Text(planned ? tr('Quelqu\'un d\'autre ?') : tr('Toute l\'équipe'))),
      ]),
      if (_everyone) ...[
        if (others.isNotEmpty) ...[
          if (planned) ...[const SizedBox(height: Space.s), Text(tr('Autre poste, ou remplaçant pour aujourd\'hui'), style: TypeScale.small)],
          const SizedBox(height: Space.xs),
          _chips([for (final s in others) _chip(s)]),
        ],
        if (away.isNotEmpty) ...[
          const SizedBox(height: Space.s),
          Text(tr('Ne travaillent pas à ce service. Si un horaire a changé, corrigez le planning.'), style: TypeScale.small),
          const SizedBox(height: Space.xs),
          _chips([
            for (final s in away)
              ChoiceChip(
                label: Text('${s['name']} · ${s['state'] == 'busy' ? ltr(s['hours'] as String? ?? '') : (s['leave'] == true ? tr('en congé') : tr('absence notée'))}'),
                selected: false,
                onSelected: null,
              ),
          ]),
        ],
      ],
      const SizedBox(height: Space.xs),
      Text(free == 0 ? tr('Toutes les tables ont un serveur.') : tr('{0} table(s) sans serveur', [free]), style: TypeScale.small),
      ..._usual(),
    ];
  }

  /// Tables à redonner aujourd'hui : la personne qui les a d'habitude ne travaille pas à ce service.
  List<Widget> _usual() {
    final names = <String, List<String>>{};
    final usual = _map(_service['usual']);
    for (final t in _tables) {
      final name = usual['${t['id']}'] as String?;
      if (name != null && _name(t) == null) (names[name] ??= []).add(t['name'] as String);
    }
    return [
      for (final e in names.entries) Text(tr('{0} ne travaille pas à ce service : à redonner, {1}.', [e.key, e.value.join(', ')]), style: TypeScale.small),
    ];
  }

  List<Widget> _room(double height) {
    final placed = _tables.where((t) => t['x'] != null).toList();
    final others = _tables.where((t) => t['x'] == null).toList();
    return [
      if (placed.isNotEmpty)
        RoomPlan(
          tables: placed,
          plans: plansIn(widget.data),
          landmarks: ((widget.data['landmarks'] as List?) ?? const []).cast<Json>(),
          size: widget.data['planSize'] as int? ?? 40,
          maxHeight: height,
          tint: _tint,
          note: (t) => _name(t) == null ? '–' : shortServer(_name(t)!),
          describe: (t) => _name(t) ?? tr('Sans serveur'),
          onTap: _tap,
        ),
      if (others.isNotEmpty) ...[
        if (placed.isNotEmpty) ...[const SizedBox(height: Space.s), Text(tr('Pas encore sur le plan'), style: TypeScale.h3), const SizedBox(height: Space.xs)],
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          children: [
            for (final t in others)
              ActionChip(
                avatar: CircleAvatar(backgroundColor: _tint(t).line, radius: 7),
                label: Text([t['name'], if (_name(t) != null) shortServer(_name(t)!)].join(' · ')),
                onPressed: () => _tap(t),
              ),
          ],
        ),
      ],
    ];
  }

  Widget _hint() => InfoHint(
    tr('Chaque vente compte pour le serveur de la table, même si un collègue saisit la commande. Changez l\'affectation quand vous voulez : les ventes déjà faites ne bougent pas.'),
    icon: Symbols.room_service_rounded,
  );
}
