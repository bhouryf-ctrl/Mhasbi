import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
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
    final c = TextEditingController(text: loc == null ? '' : '${loc['latitude']}, ${loc['longitude']}');
    var busy = false;
    String? problem;
    final result = await showDialog<Object>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(tr('Emplacement du café')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Placez-vous dans le café, puis enregistrez votre position. Le client ne pourra commander que s\'il est à moins de {0} mètres.', [radius])),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.my_location),
                  label: Text(tr('Utiliser ma position actuelle')),
                  onPressed: busy
                      ? null
                      : () async {
                          setDialog(() => (busy = true, problem = null));
                          try {
                            final p = await _position();
                            c.text = '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';
                          } catch (e) {
                            problem = e is String ? e : tr('Position introuvable : vérifiez que la localisation est activée, ou tapez-la à la main.');
                          }
                          if (context.mounted) setDialog(() => busy = false);
                        },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: c,
                  decoration: InputDecoration(
                    labelText: tr('Latitude, longitude'),
                    hintText: '36.806500, 10.181500',
                    helperText: tr('Ou copiez-la depuis Google Maps (appui long sur le café).'),
                    errorText: problem,
                    errorMaxLines: 3,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (loc != null) TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Retirer'))),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
            FilledButton(
              onPressed: () {
                final parts = c.text.split(RegExp(r'[,;\s]+')).where((p) => p.isNotEmpty).map((p) => double.tryParse(p)).toList();
                if (parts.length != 2 || parts.contains(null)) {
                  setDialog(() => problem = tr('Écrivez deux nombres : latitude, longitude.'));
                  return;
                }
                Navigator.pop(context, {'latitude': parts[0], 'longitude': parts[1]});
              },
              child: Text(tr('Enregistrer')),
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
    if (!await Geolocator.isLocationServiceEnabled()) throw tr('La localisation est coupée sur cet appareil : activez-la, ou tapez la position à la main.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw tr('Localisation refusée : autorisez-la pour Mhasbi, ou tapez la position à la main.');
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
            ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tr('Renommer (Terrasse 3…)')), onTap: () => Navigator.pop(context, 'rename')),
            if (_editing) ListTile(leading: const Icon(Icons.open_with), title: Text(tr('Déplacer sur le plan')), onTap: () => Navigator.pop(context, 'move')),
            if (_editing && t['x'] != null) ListTile(leading: const Icon(Icons.remove_circle_outline), title: Text(tr('Retirer du plan')), onTap: () => Navigator.pop(context, 'unplace')),
            ListTile(leading: const Icon(Icons.copy), title: Text(tr('Copier le lien du QR code')), onTap: () => Navigator.pop(context, 'copy')),
            ListTile(
              leading: const Icon(Icons.qr_code_2, color: AppColors.danger),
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

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Tables et QR codes'))),
      body: data == null
          ? Center(
              child: _error == null ? const CircularProgressIndicator() : OutlinedButton(onPressed: _load, child: Text(tr('Réessayer'))),
            )
          : ScreenList(
              children: [
                Notice(
                  tr(
                    'Un QR code par table : le client scanne, commande depuis son téléphone et paie au serveur. La commande arrive dans « Commandes », avec le numéro de la table. Il a 15 minutes après le scan pour l\'envoyer, et une commande pas validée en 15 minutes expire.',
                  ),
                  tone: Tone.info,
                  icon: Icons.info_outline,
                ),
                RowsCard(
                  children: [
                    InfoRow(label: tr('Nombre de tables'), value: '${data['count']}', onTap: _setCount),
                    InfoRow(
                      label: tr('Emplacement du café'),
                      sub: data['location'] == null ? tr('Non enregistré : on peut commander de partout') : tr('Commande seulement à moins de {0} m du café', [data['orderRadius'] ?? 50]),
                      value: data['location'] == null ? tr('À indiquer') : tr('Enregistré'),
                      onTap: _setLocation,
                    ),
                    InfoRow(label: tr('Matricule fiscal'), sub: tr('Imprimé sur les tickets'), value: data['taxId'] as String? ?? tr('À indiquer'), onTap: _setTaxId),
                  ],
                ),
                Notice(
                  tr('Les tickets de Mhasbi portent la mention « Ticket non fiscal – bon de commande » : ils ne remplacent pas le ticket de la caisse homologuée.'),
                  icon: Icons.receipt_long_outlined,
                ),
                if (_tables.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  ActionButton(label: tr('Imprimer les QR codes des tables'), icon: Icons.print_outlined, onPressed: _sheet),
                  SectionTitle(tr('Plan de salle')),
                  if (_editing)
                    Notice(
                      _selected == null
                          ? tr('Appuyez sur une table pour la déplacer, ou sur une case vide pour y poser la prochaine table.')
                          : tr('Appuyez sur une case vide pour y poser « {0} ».', [_shown.firstWhere((t) => t['id'] == _selected)['name']]),
                      tone: Tone.info,
                      icon: Icons.touch_app_outlined,
                    )
                  else if (!_tables.any((t) => t['x'] != null))
                    Notice(
                      tr('Dessinez votre salle à l\'identique : placez chaque table à sa vraie place. L\'écran Commandes allumera les tables qui attendent.'),
                      tone: Tone.info,
                      icon: Icons.grid_on,
                    ),
                  if (_editing || _tables.any((t) => t['x'] != null))
                    FloorPlan(
                      tables: _shown,
                      size: data['planSize'] as int? ?? 40,
                      editing: _editing,
                      selectedId: _selected,
                      onCellTap: _editing ? _placeAt : null,
                      onTap: (t) => _editing ? setState(() => _selected = t['id'] as int) : _tableMenu(t),
                    ),
                  if (_editing) ...[
                    if (_shown.any((t) => t['x'] == null)) ...[
                      SectionTitle(tr('À placer')),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final t in _shown.where((t) => t['x'] == null))
                            ChoiceChip(label: Text(t['name'] as String), selected: _selected == t['id'], onSelected: (_) => setState(() => _selected = t['id'] as int)),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (_selected != null && _shown.firstWhere((t) => t['id'] == _selected)['x'] != null)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.remove_circle_outline),
                        label: Text(tr('Retirer du plan')),
                        onPressed: () => setState(() => (_moves[_selected!] = null, _selected = null)),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => setState(() {
                              _moves.clear();
                              _editing = false;
                              _selected = null;
                            }),
                            child: Text(tr('Annuler')),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ActionButton(label: tr('Enregistrer le plan'), icon: Icons.check, onPressed: _saveLayout),
                        ),
                      ],
                    ),
                  ] else
                    OutlinedButton.icon(
                      icon: const Icon(Icons.edit_outlined),
                      label: Text(_tables.any((t) => t['x'] != null) ? tr('Modifier le plan') : tr('Dessiner le plan de salle')),
                      onPressed: () => setState(() {
                        _editing = true;
                        _selected = _tables.where((t) => t['x'] == null).map((t) => t['id'] as int).firstOrNull;
                      }),
                    ),
                  SectionTitle(tr('Tables')),
                  RowsCard(
                    children: [for (final t in _tables) InfoRow(label: t['name'] as String, sub: t['x'] == null ? tr('Pas encore sur le plan') : null, onTap: () => _tableMenu(t))],
                  ),
                ],
              ],
            ),
    );
  }
}
