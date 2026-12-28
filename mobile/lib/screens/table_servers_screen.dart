import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/room_plan.dart';
import '../ui/widgets.dart';
import 'home_shell.dart';

/// Mise en place : on choisit un serveur, puis on touche ses tables.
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
  late final _servers = ((widget.data['servers'] as List?) ?? const []).cast<Json>();
  late final _before = {for (final t in _tables) t['id'] as int: t['serverId'] as int?};
  late final _now = {..._before};
  late int? _chosen = _servers.firstOrNull?['id'] as int?;
  bool _busy = false;

  /// Cuisine et caisse comprises ; au départ, seulement ceux qui servent en salle (ou qui ont déjà une table)
  late bool _everyone = !_servers.any((s) => s['waits'] == true);

  Map<int, int?> get _changes => {
    for (final e in _now.entries)
      if (e.value != _before[e.key]) e.key: e.value,
  };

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
  void _tap(Json t) => setState(() {
    final id = t['id'] as int;
    _now[id] = _now[id] == _chosen ? null : _chosen;
  });

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final data = await SessionScope.api(context).put('/api/tables/servers', {
        'assignments': [
          for (final e in _changes.entries) {'tableId': e.key, 'serverId': e.value},
        ],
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

  List<Widget> _choice() {
    final free = _now.values.where((v) => _index(v) < 0).length;
    return [
      Text(tr('Choisissez un serveur, puis touchez ses tables.'), style: TypeScale.h3),
      const SizedBox(height: Space.xs),
      Wrap(
        spacing: Space.xs,
        runSpacing: Space.xs,
        children: [
          for (final (i, s) in _servers.indexed)
            if (_everyone || s['waits'] == true || _now.containsValue(s['id']))
              ChoiceChip(
                avatar: CircleAvatar(backgroundColor: serverTint(i).line, radius: 7),
                label: Text('${s['name']} · ${_now.values.where((v) => v == s['id']).length}'),
                showCheckmark: false,
                selected: _chosen == s['id'],
                onSelected: (_) => setState(() => _chosen = s['id'] as int),
              ),
          if (!_everyone && _servers.any((s) => s['waits'] != true)) TextButton(onPressed: () => setState(() => _everyone = true), child: Text(tr('Toute l\'équipe'))),
        ],
      ),
      const SizedBox(height: Space.xs),
      Text(free == 0 ? tr('Toutes les tables ont un serveur.') : tr('{0} table(s) sans serveur', [free]), style: TypeScale.small),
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
