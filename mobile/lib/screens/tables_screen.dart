import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'orders_screen.dart';

/// Commande express, côté gérant : nombre de tables, plan de salle à l'identique de la salle,
/// planche de QR codes à imprimer (un par table) et matricule fiscal imprimé sur les tickets.
class TablesScreen extends StatefulWidget {
  const TablesScreen({super.key});

  @override
  State<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends State<TablesScreen> {
  Json? _data;
  Object? _error;

  /// Plan en cours de modification : table => (x, y), null = retirée du plan.
  final _moves = <int, (int, int)?>{};
  int? _selected;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await SessionScope.api(context).get('/api/tables') as Json;
      if (mounted) setState(() => (_data = data, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<Json> get _tables => ((_data?['tables'] as List?) ?? const []).cast<Json>();

  /// Tables avec les déplacements pas encore enregistrés.
  List<Json> get _shown => [
    for (final t in _tables)
      if (_moves.containsKey(t['id'])) {...t, 'x': _moves[t['id']]?.$1, 'y': _moves[t['id']]?.$2} else t,
  ];

  Future<void> _setCount() async {
    final c = TextEditingController(text: '${_data?['count'] ?? 0}');
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    final count = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Nombre de tables')),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
          decoration: InputDecoration(labelText: tr('Tables en salle et en terrasse'), helperText: tr('Moins de tables : les QR codes des dernières ne prennent plus de commande.')),
          onSubmitted: (t) => Navigator.pop(context, int.tryParse(t)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(c.text)), child: Text(tr('Enregistrer'))),
        ],
      ),
    );
    if (count == null || !mounted) return;
    try {
      final data = await SessionScope.api(context).put('/api/tables', {'count': count}) as Json;
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _setTaxId() async {
    final c = TextEditingController(text: _data?['taxId'] as String? ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Matricule fiscal')),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 30,
          decoration: InputDecoration(labelText: tr('Imprimé sur les tickets'), hintText: '1234567/A/M/000'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, c.text), child: Text(tr('Enregistrer'))),
        ],
      ),
    );
    if (value == null || !mounted) return;
    try {
      final data = await SessionScope.api(context).put('/api/tables', {'taxId': value}) as Json;
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Emplacement du café : une fois enregistré, le client ne peut commander qu'à moins de 50 m.
  Future<void> _setLocation() async {
    final loc = _data?['location'] as Json?;
    final radius = _data?['orderRadius'] ?? 50;
    var busy = false;
    String? problem;
    final result = await showDialog<Object>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          icon: const Icon(Symbols.location_on_rounded, size: 36),
          title: Text(tr('Autoriser la localisation')),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr('Placez-vous dans le café et autorisez la localisation : l\'emplacement est enregistré automatiquement. Le client ne pourra commander que s\'il est à moins de {0} mètres.', [
                    radius,
                  ]),
                  textAlign: TextAlign.center,
                ),
                if (problem != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    problem!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.danger),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            Row(
              children: [
                // Refuser : pas de vérification de position (un emplacement déjà enregistré est retiré)
                Expanded(
                  child: OutlinedButton(onPressed: busy ? null : () => Navigator.pop(context, loc == null ? null : false), child: Text(tr('Refuser'))),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Symbols.my_location_rounded),
                    label: Text(busy ? tr('Localisation…') : tr('Autoriser')),
                    onPressed: busy
                        ? null
                        : () async {
                            setDialog(() => (busy = true, problem = null));
                            try {
                              final p = await _position();
                              if (context.mounted) Navigator.pop(context, {'latitude': p.latitude, 'longitude': p.longitude});
                            } catch (e) {
                              if (context.mounted) {
                                setDialog(() => (busy = false, problem = e is String ? e : tr('Position introuvable : vérifiez que la localisation est activée, puis réessayez.')));
                              }
                            }
                          },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    try {
      final data = await SessionScope.api(context).put('/api/tables', {'location': result == false ? null : result}) as Json;
      if (!mounted) return;
      setState(() => _data = data);
      showDone(context, result == false ? tr('Emplacement retiré : on peut commander de partout.') : tr('Emplacement enregistré : commande seulement sur place.'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<Position> _position() async {
    if (!await Geolocator.isLocationServiceEnabled()) throw tr('La localisation est coupée sur cet appareil : activez-la, puis réessayez.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw tr('Localisation refusée : autorisez-la pour Mhasbi dans les réglages du téléphone ou du navigateur.');
    }
    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
    );
  }

  /// Planche de QR codes : téléchargée dans le navigateur, partagée sur téléphone, pour l'imprimer.
  Future<void> _sheet() async {
    final bytes = await SessionScope.api(context).bytes('/api/tables/qr-sheet');
    const name = 'qr-codes-tables.html';
    if (downloadFile(bytes, name, 'text/html')) {
      if (mounted) showDone(context, tr('{0} enregistré dans vos téléchargements : ouvrez-le pour l\'imprimer.', [name]));
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'text/html', name: name)],
        fileNameOverrides: [name],
        subject: tr('QR codes des tables'),
      ),
    );
  }

  Future<void> _tableMenu(Json t) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(t['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            ListTile(leading: const Icon(Symbols.edit_rounded), title: Text(tr('Renommer (Terrasse 3…)')), onTap: () => Navigator.pop(context, 'rename')),
            ListTile(
              leading: const Icon(Symbols.chair_rounded),
              title: Text(tr('Nombre de places')),
              subtitle: Text(t['seats'] == null ? tr('non indiqué') : tr('{0} places', [t['seats']])),
              onTap: () => Navigator.pop(context, 'seats'),
            ),
            if (_editing) ListTile(leading: const Icon(Symbols.open_with_rounded), title: Text(tr('Déplacer sur le plan')), onTap: () => Navigator.pop(context, 'move')),
            if (_editing && t['x'] != null) ListTile(leading: const Icon(Symbols.remove_circle_rounded), title: Text(tr('Retirer du plan')), onTap: () => Navigator.pop(context, 'unplace')),
            ListTile(leading: const Icon(Symbols.content_copy_rounded), title: Text(tr('Copier le lien du QR code')), onTap: () => Navigator.pop(context, 'copy')),
            ListTile(
              leading: Icon(Symbols.qr_code_2_rounded, color: AppColors.danger),
              title: Text(tr('Nouveau QR code (perdu ou copié)')),
              subtitle: Text(tr('L\'ancien QR code de cette table ne marchera plus.')),
              onTap: () => Navigator.pop(context, 'regenerate'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    final api = SessionScope.api(context);
    final id = t['id'] as int;
    try {
      switch (action) {
        case 'move':
          setState(() => _selected = id);
        case 'unplace':
          setState(() => _moves[id] = null);
        case 'copy':
          await Clipboard.setData(ClipboardData(text: t['url'] as String));
          if (mounted) showDone(context, tr('Lien copié'));
        case 'regenerate':
          final data = await api.post('/api/tables/$id/regenerate') as Json;
          if (mounted) {
            setState(() => _data = data);
            showDone(context, tr('Nouveau QR code créé : réimprimez celui de {0}.', [t['name']]));
          }
        case 'seats':
          final c = TextEditingController(text: t['seats'] == null ? '' : '${t['seats']}');
          final value = await showDialog<String>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(tr('Places de {0}', [t['name']])),
              content: TextField(
                controller: c,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(hintText: '4', helperText: tr('Utilisé pour les réservations : un groupe trop grand ne peut pas être mis à cette table. Vide : non indiqué.')),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
                FilledButton(onPressed: () => Navigator.pop(context, c.text), child: Text(tr('Enregistrer'))),
              ],
            ),
          );
          if (value == null || !mounted) return;
          final data = await api.put('/api/tables/layout', {
            'tables': [
              {'id': id, 'x': t['x'], 'y': t['y'], 'seats': int.tryParse(value) ?? 0},
            ],
          }) as Json;
          if (mounted) setState(() => _data = data);
        case 'rename':
          final c = TextEditingController(text: t['label'] as String? ?? '');
          final label = await showDialog<String>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(tr('Nom de la table {0}', [t['number']])),
              content: TextField(
                controller: c,
                autofocus: true,
                maxLength: 40,
                decoration: InputDecoration(hintText: tr('Table {0}', [t['number']])),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
                FilledButton(onPressed: () => Navigator.pop(context, c.text), child: Text(tr('Enregistrer'))),
              ],
            ),
          );
          if (label == null || !mounted) return;
          final data = await api.put('/api/tables/layout', {
            'tables': [
              {'id': id, 'x': t['x'], 'y': t['y'], 'label': label},
            ],
          }) as Json;
          if (mounted) setState(() => _data = data);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _placeAt(int x, int y) {
    final id = _selected ?? _shown.where((t) => t['x'] == null).map((t) => t['id'] as int).firstOrNull;
    if (id == null) {
      showDone(context, tr('Toutes les tables sont placées. Appuyez sur une table pour la déplacer.'));
      return;
    }
    setState(() {
      _moves[id] = (x, y);
      // La table suivante à placer est choisie d'office : on pose les tables d'un appui chacune
      _selected = _shown.where((t) => t['x'] == null).map((t) => t['id'] as int).firstOrNull;
    });
  }

  Future<void> _saveLayout() async {
    try {
      final data = await SessionScope.api(context).put('/api/tables/layout', {
        'tables': [
          for (final e in _moves.entries) {'id': e.key, 'x': e.value?.$1, 'y': e.value?.$2},
        ],
      }) as Json;
      if (!mounted) return;
      setState(() {
        _data = data;
        _moves.clear();
        _editing = false;
        _selected = null;
      });
      showDone(context, tr('Plan de salle enregistré'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _startEditing() => setState(() {
    _editing = true;
    _selected = _tables.where((t) => t['x'] == null).map((t) => t['id'] as int).firstOrNull;
  });

  void _cancelEditing() => setState(() {
    _moves.clear();
    _editing = false;
    _selected = null;
  });

  Widget _settingRow(IconData icon, String label, String sub, String value, VoidCallback onTap, {bool todo = false}) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(Radii.field),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Palette.current.inkSecondary),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TypeScale.plex(14, weight: FontWeight.w600)),
                Text(sub, style: TypeScale.small),
              ],
            ),
          ),
          const SizedBox(width: Space.xs),
          todo ? StatusPill(value, tone: PillTone.warning, dense: true) : Text(value, style: TypeScale.plex(14, weight: FontWeight.w600)),
          Icon(Symbols.chevron_right_rounded, size: 20, color: Palette.current.inkMuted),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null) {
      return Scaffold(
        appBar: HeroBar(title: Text(tr('Tables et QR codes'))),
        body: Center(
          child: _error == null ? const CircularProgressIndicator() : OutlinedButton(onPressed: _load, child: Text(tr('Réessayer'))),
        ),
      );
    }
    final placed = _tables.where((t) => t['x'] != null).length;
    final hasPlan = placed > 0;
    final located = data['location'] != null;
    final taxId = data['taxId'] as String?;
    final p = Palette.current;

    final plan = <Widget>[
      Wrap(
        spacing: Space.s,
        runSpacing: Space.s,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Text(tr('Plan de salle'), style: TypeScale.h2),
          if (_tables.isNotEmpty && !_editing)
            OutlinedButton.icon(icon: const Icon(Symbols.edit_rounded, size: 18), label: Text(hasPlan ? tr('Modifier le plan') : tr('Dessiner le plan de salle')), onPressed: _startEditing),
          if (_editing)
            Wrap(
              spacing: Space.s,
              children: [
                OutlinedButton(onPressed: _cancelEditing, child: Text(tr('Annuler'))),
                FilledButton.icon(onPressed: _saveLayout, icon: const Icon(Symbols.check_rounded, size: 18), label: Text(tr('Enregistrer le plan'))),
              ],
            ),
        ],
      ),
      const SizedBox(height: Space.s),
      if (_editing)
        InfoHint(
          _selected == null
              ? tr('Appuyez sur une table pour la déplacer, ou sur une case vide pour y poser la prochaine table.')
              : tr('Appuyez sur une case vide pour y poser « {0} ».', [_shown.firstWhere((t) => t['id'] == _selected)['name']]),
          icon: Symbols.touch_app_rounded,
        ),
      if (_editing || hasPlan)
        Surface(
          padding: const EdgeInsets.all(Space.s),
          child: FloorPlan(
            tables: _shown,
            size: data['planSize'] as int? ?? 40,
            editing: _editing,
            selectedId: _selected,
            onCellTap: _editing ? _placeAt : null,
            onTap: (t) => _editing ? setState(() => _selected = t['id'] as int) : _tableMenu(t),
          ),
        )
      else if (_tables.isNotEmpty)
        EmptyState(
          title: tr('Pas encore de plan'),
          message: tr('Dessinez votre salle à l\'identique : placez chaque table à sa vraie place. L\'écran Commandes allumera les tables qui attendent.'),
          art: EmptyArt.notebook,
          action: tr('Dessiner le plan de salle'),
          onAction: _startEditing,
          compact: true,
        ),
      if (_editing) ...[
        if (_shown.any((t) => t['x'] == null)) ...[
          const SizedBox(height: Space.s),
          Text(tr('À placer'), style: TypeScale.h3),
          const SizedBox(height: Space.xs),
          Wrap(
            children: [
              for (final t in _shown.where((t) => t['x'] == null)) FilterPill(label: t['name'] as String, selected: _selected == t['id'], onTap: () => setState(() => _selected = t['id'] as int)),
            ],
          ),
        ],
        const SizedBox(height: Space.s),
        Wrap(
          spacing: Space.s,
          runSpacing: Space.s,
          alignment: WrapAlignment.end,
          children: [
            if (_selected != null && _shown.firstWhere((t) => t['id'] == _selected)['x'] != null)
              OutlinedButton.icon(
                icon: const Icon(Symbols.remove_circle_rounded, size: 18),
                label: Text(tr('Retirer du plan')),
                onPressed: () => setState(() => (_moves[_selected!] = null, _selected = null)),
              ),
          ],
        ),
      ],
    ];

    final list = <Widget>[
      const SizedBox(height: Space.l),
      Text(tr('Tables'), style: TypeScale.h2),
      const SizedBox(height: Space.s),
      ResponsiveGrid(
        phone: 2,
        tablet: 3,
        desktop: 4,
        children: [
          for (final t in _tables)
            Surface(
              onTap: () => _tableMenu(t),
              padding: const EdgeInsets.all(Space.s),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: p.primarySoft, borderRadius: BorderRadius.circular(Radii.field)),
                    child: Text(ltr('${t['number']}'), style: TypeScale.bricolage(18, weight: 700).copyWith(color: p.isDark ? p.primary : p.primaryHover)),
                  ),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t['name'] as String,
                          style: TypeScale.plex(14, weight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(t['x'] == null ? tr('Pas encore sur le plan') : tr('Sur le plan'), style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                  if (MediaQuery.sizeOf(context).width >= Breakpoints.tablet) Icon(Symbols.qr_code_2_rounded, size: 20, color: p.inkMuted),
                ],
              ),
            ),
        ],
      ),
    ];

    return Scaffold(
      appBar: Navigator.canPop(context) ? AppBar(toolbarHeight: 48) : null,
      body: PageBody(
        children: [
          PageHeader(
            title: tr('Tables et QR codes'),
            subtitle: tr('Le client scanne, commande, et la commande arrive chez vous'),
            actions: [
              if (_tables.isNotEmpty)
                GuideTarget(
                  'tables.qr',
                  child: FilledButton.icon(onPressed: _sheet, icon: const Icon(Symbols.print_rounded, size: 20), label: Text(tr('Imprimer les QR codes'))),
                ),
            ],
          ),
          KpiStrip(
            items: [
              Kpi(label: tr('Tables'), value: ltr('${data['count']}'), icon: Symbols.table_restaurant_rounded, big: true, note: tr('modifier le nombre'), onTap: _setCount),
              Kpi(
                label: tr('Sur le plan'),
                value: ltr('$placed / ${_tables.length}'),
                icon: Symbols.grid_on_rounded,
                tone: placed == _tables.length ? PillTone.success : PillTone.warning,
                note: placed == _tables.length ? tr('toutes placées') : tr('{0} à placer', [_tables.length - placed]),
                onTap: _tables.isEmpty || _editing ? null : _startEditing,
              ),
              Kpi(
                label: tr('Lieu'),
                value: located ? tr('Enregistré') : tr('À indiquer'),
                icon: Symbols.location_on_rounded,
                tone: located ? PillTone.success : PillTone.warning,
                note: located ? tr('à moins de {0} m', [data['orderRadius'] ?? 50]) : tr('on peut commander de partout'),
                onTap: _setLocation,
              ),
              Kpi(
                label: tr('Matricule'),
                value: taxId ?? tr('À indiquer'),
                icon: Symbols.badge_rounded,
                tone: taxId == null ? PillTone.warning : PillTone.neutral,
                note: tr('imprimé sur les tickets'),
                onTap: _setTaxId,
              ),
            ],
          ),
          TwoPane(
            main: [
              if (_tables.isEmpty)
                EmptyState(title: tr('Aucune table'), message: tr('Indiquez le nombre de tables de votre salle.'), art: EmptyArt.cup, action: tr('Nombre de tables'), onAction: _setCount)
              else ...[
                ...plan,
                ...list,
              ],
            ],
            side: [
              SideCard(
                title: tr('Comment ça marche'),
                icon: Symbols.qr_code_scanner_rounded,
                children: [
                  for (final (n, text) in [
                    (1, tr('Le client scanne le QR code de sa table.')),
                    (2, tr('Il commande depuis son téléphone, dans les 15 minutes après le scan.')),
                    (3, tr('La commande arrive dans « Commandes » avec le numéro de la table.')),
                    (4, tr('Vous la validez dans les 15 minutes, sinon elle expire. Le client paie au serveur.')),
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.xxs),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 11,
                            backgroundColor: p.accentSoft,
                            child: Text(
                              ltr('$n'),
                              style: TypeScale.plex(12, weight: FontWeight.w700).copyWith(color: p.accentInk),
                            ),
                          ),
                          const SizedBox(width: Space.s),
                          Expanded(child: Text(text, style: TypeScale.small)),
                        ],
                      ),
                    ),
                ],
              ),
              SideCard(
                title: tr('Réglages'),
                icon: Symbols.tune_rounded,
                children: [
                  _settingRow(Symbols.table_restaurant_rounded, tr('Nombre de tables'), tr('Une table = un QR code'), ltr('${data['count']}'), _setCount),
                  _settingRow(
                    Symbols.location_on_rounded,
                    tr('Emplacement du café'),
                    located ? tr('Commande seulement à moins de {0} m du café', [data['orderRadius'] ?? 50]) : tr('Non enregistré : on peut commander de partout'),
                    located ? tr('Enregistré') : tr('À indiquer'),
                    _setLocation,
                    todo: !located,
                  ),
                  _settingRow(Symbols.badge_rounded, tr('Matricule fiscal'), tr('Imprimé sur les tickets'), taxId ?? tr('À indiquer'), _setTaxId, todo: taxId == null),
                ],
              ),
              InfoHint(
                tr('Les tickets de Mhasbi portent la mention « Ticket non fiscal – bon de commande » : ils ne remplacent pas le ticket de la caisse homologuée.'),
                icon: Symbols.receipt_long_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
