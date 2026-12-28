import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/location_dialog.dart';
import '../ui/room_plan.dart';
import '../ui/widgets.dart';
import 'room_editor_screen.dart';
import 'room_import_screen.dart';
import 'table_servers_screen.dart';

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

  /// Emplacement de l'établissement : une fois enregistré, le client ne peut commander qu'à moins de 50 m.
  Future<void> _setLocation() async {
    final result = await askLocation(
      context,
      explain: tr(
        'Placez-vous dans l\'établissement et autorisez la localisation : l\'emplacement est enregistré automatiquement. Le client ne pourra commander que s\'il est à moins de {0} mètres.',
        [_data?['orderRadius'] ?? 50],
      ),
      saved: _data?['location'] != null,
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
              title: Text(t['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            ListTile(leading: const Icon(Symbols.edit_rounded), title: Text(tr('Renommer (Terrasse 3…)')), onTap: () => Navigator.pop(context, 'rename')),
            ListTile(
              leading: const Icon(Symbols.chair_rounded),
              title: Text(tr('Nombre de places')),
              subtitle: Text(t['seats'] == null ? tr('non indiqué') : tr('{0} places', [t['seats']])),
              onTap: () => Navigator.pop(context, 'seats'),
            ),
            if (_data?['reservations'] == true)
              ListTile(
                leading: Icon(t['blocked'] == true ? Symbols.lock_open_rounded : Symbols.block_rounded),
                title: Text(t['blocked'] == true ? tr('Débloquer la table') : tr('Bloquer la table')),
                subtitle: Text(tr('Bloquée : personne ne peut la réserver.')),
                onTap: () => Navigator.pop(context, 'block'),
              ),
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
        case 'block':
          final data = await api.post('/api/tables/$id/block', {'blocked': t['blocked'] != true}) as Json;
          if (mounted) setState(() => _data = data);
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

  /// Mise en place : quel serveur s'occupe de quelles tables
  Future<void> _assign() async {
    final data = await Navigator.of(context).push<Json>(MaterialPageRoute(builder: (_) => TableServersScreen(data: _data!)));
    if (data == null || !mounted) return;
    setState(() => _data = data);
    showDone(context, tr('Tables affectées'));
  }

  Future<void> _draw() => _planFrom(RoomEditorScreen(data: _data!, plan: _plan));

  /// Plan montré : c'est lui qu'on modifie ou qu'on importe
  int _plan = 1;

  Future<void> _planFrom(Widget screen) async {
    final data = await Navigator.of(context).push<Json>(MaterialPageRoute(builder: (_) => screen));
    if (data == null || !mounted) return;
    setState(() => _data = data);
    showDone(context, tr('Plan de salle enregistré'));
  }

  /// Le client choisit sa table en réservant
  Future<void> _setChoice(bool on) async {
    try {
      await SessionScope.api(context).put('/api/reservations/settings', {'chooseTable': on});
      if (mounted) setState(() => _data = {..._data!, 'chooseTable': on});
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  RoomTint _tint(Json t) => roomTint(t['blocked'] == true || (_data?['reservations'] == true && t['online'] == false) ? RoomState.blocked : RoomState.free);

  String? _server(Json t) => t['server'] == null ? null : shortServer(t['server'] as String);

  String _state(Json t) => [_place(t), if (t['server'] != null) tr('serveur : {0}', [t['server']])].join(', ');

  String _place(Json t) => t['blocked'] == true ? tr('bloquée') : (t['online'] == false && _data?['reservations'] == true ? tr('gardée pour l\'équipe') : tr('proposée aux clients'));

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
        appBar: PageBar(title: Text(tr('Tables et QR codes'))),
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
          Wrap(
            spacing: Space.s,
            runSpacing: Space.xs,
            children: [
              if (data['canReadPlan'] == true)
                OutlinedButton.icon(
                  icon: const Icon(Symbols.photo_camera_rounded, size: 18),
                  label: Text(tr('Importer un plan')),
                  onPressed: () => _planFrom(RoomImportScreen(data: data, plan: _plan)),
                ),
              if (_tables.isNotEmpty) OutlinedButton.icon(icon: const Icon(Symbols.room_service_rounded, size: 18), label: Text(tr('Affecter les serveurs')), onPressed: _assign),
              if (hasPlan) OutlinedButton.icon(icon: const Icon(Symbols.edit_rounded, size: 18), label: Text(tr('Modifier le plan')), onPressed: _draw),
            ],
          ),
        ],
      ),
      const SizedBox(height: Space.s),
      if (hasPlan) ...[
        RoomPlan(tables: _tables, plans: plansIn(data), onPlan: (p) => _plan = p, landmarks: ((data['landmarks'] as List?) ?? const []).cast<Json>(), size: data['planSize'] as int? ?? 40, tint: _tint, onTap: _tableMenu, describe: _state, note: _server),
        if (_tables.any((t) => t['blocked'] == true || (data['reservations'] == true && t['online'] == false))) ...[
          const SizedBox(height: Space.xs),
          RoomLegend([(roomTint(RoomState.free), tr('Proposée aux clients')), (roomTint(RoomState.blocked), tr('Bloquée ou gardée pour l\'équipe'))]),
        ],
        if (data['reservations'] == true)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: data['chooseTable'] == true,
            onChanged: _setChoice,
            title: Text(tr('Le client choisit sa table en réservant')),
            subtitle: Text(tr('Il voit le plan, avec les tables libres à son heure. Vous confirmez toujours la demande.')),
          ),
      ] else
        EmptyState(
          title: tr('Pas encore de plan'),
          message: tr('Dessinez votre salle à l\'identique : placez chaque table à sa vraie place. L\'écran Commandes allumera les tables qui attendent.'),
          art: EmptyArt.notebook,
          action: tr('Dessiner le plan de salle'),
          onAction: _draw,
          compact: true,
        ),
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
                        Text(
                          [t['blocked'] == true ? tr('Bloquée') : (t['x'] == null ? tr('Pas encore sur le plan') : tr('Sur le plan')), ?t['server']].reversed.join(' · '),
                          style: TypeScale.small,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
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
                onTap: _draw,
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
                EmptyState(title: tr('Aucune table'), message: tr('Indiquez le nombre de tables de votre salle.'), art: EmptyArt.cup, action: tr('Nombre de tables'), onAction: _setCount),
              if (_tables.isEmpty) ...plan else ...[...plan, ...list],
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
                    (4, tr('Vous la validez dans les 15 minutes, sinon elle expire. Le client paie sur place.')),
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.xxs),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 11,
                            backgroundColor: p.primarySoft,
                            child: Text(
                              ltr('$n'),
                              style: TypeScale.plex(12, weight: FontWeight.w600).copyWith(color: p.ink),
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
                    tr('Emplacement de l\'établissement'),
                    located ? tr('Commande seulement à moins de {0} m de l\'établissement', [data['orderRadius'] ?? 50]) : tr('Non enregistré : on peut commander de partout'),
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
