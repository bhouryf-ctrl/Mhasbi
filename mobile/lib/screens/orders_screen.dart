import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/pending_orders.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'tables_screen.dart';

/// Commandes express : envoyées par les clients depuis le QR code de leur table.
/// Le plan de salle s'allume sur les tables qui attendent ; l'équipe valide (ticket, vente, stock),
/// refuse, marque servie ou, pour le gérant, annule une commande validée par erreur.
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  /// Les commandes arrivent sans que l'écran soit touché : on relit toutes les quelques secondes.
  static const _refresh = Duration(seconds: 8);

  List<Json>? _orders;
  Json? _tables;
  Object? _error;
  Timer? _timer;
  int? _tableFilter;
  bool _showDone = false;
  final _known = <int>{};
  bool _first = true;

  /// Veilleur des commandes : prévenu que cet écran sonne lui-même, et tenu à jour du nombre en attente.
  PendingOrders? _watcher;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(_refresh, (_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_watcher == null) {
      _watcher = PendingOrders.read(context);
      _watcher?.screenOpened();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _watcher?.screenClosed();
    super.dispose();
  }

  Future<void> _load() async {
    final api = SessionScope.api(context);
    try {
      final results = await Future.wait([
        api.get('/api/orders', {'status': 'today'}),
        api.get('/api/tables'),
      ]);
      if (!mounted) return;
      final orders = (results[0] as List).cast<Json>();
      // Nouvelle commande en attente : un son et une vibration, pour l'équipe occupée en salle
      final fresh = orders.where((o) => o['status'] == 'pending' && !_known.contains(o['id'])).toList();
      if (fresh.isNotEmpty && !_first) {
        unawaited(SystemSound.play(SystemSoundType.alert));
        unawaited(HapticFeedback.heavyImpact());
        showDone(context, fresh.length == 1 ? tr('Nouvelle commande : {0}', [fresh.first['table']]) : tr('{0} nouvelles commandes', [fresh.length]));
      }
      _known.addAll(orders.map((o) => o['id'] as int));
      _first = false;
      _watcher?.update(orders.where((o) => o['status'] == 'pending').length);
      setState(() => (_orders = orders, _tables = results[1] as Json, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<dynamic> Function() action, {String? done}) async {
    try {
      final result = await action();
      if (!mounted) return;
      if (done != null) showDone(context, done);
      if (result is Json) await showStockWarnings(context, result['stockWarnings']);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _validate(Json order) async {
    final api = SessionScope.api(context);
    final lines = (order['lines'] as List).cast<Json>();
    final quantities = {for (final l in lines) l['id'] as int: l['quantity'] as int};
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(tr('Valider la commande · {0}', [order['table']])),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Article épuisé ? Baissez sa quantité avant de valider.'), style: TextStyle(color: AppColors.muted)),
                const SizedBox(height: 8),
                for (final l in lines)
                  Row(
                    children: [
                      Expanded(child: Text(l['label'] as String)),
                      IconButton(
                        tooltip: tr('Moins'),
                        icon: const Icon(Symbols.remove_circle_rounded),
                        onPressed: quantities[l['id']]! == 0 ? null : () => setDialog(() => quantities[l['id'] as int] = quantities[l['id']]! - 1),
                      ),
                      Text('${quantities[l['id']]}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      IconButton(
                        tooltip: tr('Plus'),
                        icon: const Icon(Symbols.add_circle_rounded),
                        onPressed: quantities[l['id']]! >= (l['quantity'] as int) ? null : () => setDialog(() => quantities[l['id'] as int] = quantities[l['id']]! + 1),
                      ),
                    ],
                  ),
                const Divider(),
                Text(tr('Total : {0}', [dt(lines.fold<int>(0, (sum, l) => sum + (l['unitPrice'] as int) * quantities[l['id']]!))]), style: const TextStyle(fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: quantities.values.every((q) => q == 0) ? null : () => Navigator.pop(context, true), child: Text(tr('Valider et imprimer le ticket'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    Json? validated;
    await _run(() async {
      validated = await api.post('/api/orders/${order['id']}/validate', {
        'lines': [
          for (final l in lines)
            if (quantities[l['id']] != l['quantity']) {'id': l['id'], 'quantity': quantities[l['id']]},
        ],
      }) as Json;
      return validated;
    }, done: tr('Commande validée : vente enregistrée, stock mis à jour.'));
    // Le ticket sort aussitôt
    if (validated != null && mounted) await _ticket(validated!);
  }

  /// Servie, payée en espèces ou par carte
  Future<void> _served(Json order, String payment) =>
      _run(() => SessionScope.api(context).post('/api/orders/${order['id']}/served', {'payment': payment}), done: payment == 'card' ? tr('Servie, payée par carte.') : tr('Servie, payée en espèces.'));

  Future<String?> _askReason(String title, String hint) async {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 200,
          decoration: InputDecoration(labelText: tr('Motif (le client le voit)'), hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Retour'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(context, c.text),
            child: Text(tr('Confirmer')),
          ),
        ],
      ),
    );
  }

  Future<void> _reject(Json order) async {
    final reason = await _askReason(tr('Refuser la commande · {0}', [order['table']]), tr('Plus de citronnade ce soir'));
    if (reason == null || !mounted) return;
    final api = SessionScope.api(context);
    await _run(() => api.post('/api/orders/${order['id']}/reject', {'reason': reason}), done: tr('Commande refusée.'));
  }

  Future<void> _cancel(Json order) async {
    final reason = await _askReason(tr('Annuler la commande validée · ticket n°{0}', [order['ticket']?['number']]), tr('Erreur de saisie'));
    if (reason == null || !mounted) return;
    final api = SessionScope.api(context);
    await _run(() => api.post('/api/orders/${order['id']}/cancel', {'reason': reason}), done: tr('Commande annulée : vente retirée, stock rendu.'));
  }

  /// Ticket à imprimer : fenêtre d'impression dans le navigateur, partagé (imprimante, WhatsApp…) sur téléphone.
  Future<void> _ticket(Json order) async {
    final api = SessionScope.api(context);
    try {
      final bytes = await api.bytes('/api/orders/${order['id']}/ticket');
      final name = 'ticket-${order['ticket']?['number'] ?? order['id']}.html';
      if (printHtml(bytes)) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'text/html', name: name)],
          fileNameOverrides: [name],
          subject: tr('Ticket'),
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final manager = me?.canManage ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Commandes')),
        actions: [
          if (manager)
            IconButton(
              tooltip: tr('Tables et QR codes'),
              icon: const Icon(Symbols.table_restaurant_rounded),
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const TablesScreen()));
                await _load();
              },
            ),
        ],
      ),
      body: _body(manager),
    );
  }

  Widget _body(bool manager) {
    final orders = _orders;
    final tablesInfo = _tables;
    if (orders == null || tablesInfo == null) {
      if (_error == null) return const Center(child: CircularProgressIndicator());
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$_error', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _load, child: Text(tr('Réessayer'))),
            ],
          ),
        ),
      );
    }
    final tables = (tablesInfo['tables'] as List).cast<Json>();
    final shown = orders.where((o) => _tableFilter == null || o['tableId'] == _tableFilter).toList();
    final pending = shown.where((o) => o['status'] == 'pending').toList().reversed.toList();
    final preparing = shown.where((o) => o['status'] == 'validated').toList().reversed.toList();
    final done = shown.where((o) => !['pending', 'validated'].contains(o['status'])).toList();
    final placed = tables.any((t) => t['x'] != null);

    return RefreshIndicator(
      onRefresh: _load,
      child: ScreenList(
        children: [
          if (tables.isEmpty)
            Notice(
              manager ? tr('Aucune table : indiquez le nombre de tables pour imprimer un QR code par table.') : tr('Aucune table : le gérant indique d\'abord le nombre de tables.'),
              tone: Tone.info,
              icon: Symbols.table_restaurant_rounded,
              onTap: manager
                  ? () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => const TablesScreen()));
                      await _load();
                    }
                  : null,
            )
          else ...[
            SectionTitle(placed ? tr('Plan de salle') : tr('Tables')),
            if (placed)
              FloorPlan(
                tables: tables,
                size: tablesInfo['planSize'] as int? ?? 40,
                selectedId: _tableFilter,
                onTap: (t) => setState(() => _tableFilter = _tableFilter == t['id'] ? null : t['id'] as int),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in tables)
                    FilterChip(
                      selected: _tableFilter == t['id'],
                      avatar: (t['pendingOrders'] as int) > 0
                          ? CircleAvatar(
                              backgroundColor: AppColors.warn,
                              child: Text('${t['pendingOrders']}', style: const TextStyle(color: Colors.white, fontSize: 11)),
                            )
                          : null,
                      label: Text(t['name'] as String),
                      onSelected: (_) => setState(() => _tableFilter = _tableFilter == t['id'] ? null : t['id'] as int),
                    ),
                ],
              ),
            if (_tableFilter != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(icon: const Icon(Symbols.close_rounded, size: 20), label: Text(tr('Toutes les tables')), onPressed: () => setState(() => _tableFilter = null)),
              ),
          ],
          SectionTitle(tr('À valider ({0})', [pending.length])),
          if (pending.isEmpty) Notice(tr('Aucune commande en attente.'), tone: Tone.ok, icon: Symbols.check_circle_rounded),
          for (final o in pending)
            _OrderCard(
              order: o,
              actions: [
                ActionButton(label: tr('Valider'), icon: Symbols.check_rounded, onPressed: () => _validate(o)),
                ActionButton(label: tr('Refuser'), icon: Symbols.close_rounded, secondary: true, onPressed: () => _reject(o)),
              ],
            ),
          if (preparing.isNotEmpty) ...[
            SectionTitle(tr('En préparation ({0})', [preparing.length])),
            for (final o in preparing)
              _OrderCard(
                order: o,
                actions: [
                  ActionButton(label: tr('Servie · espèces'), icon: Symbols.payments_rounded, onPressed: () => _served(o, 'cash')),
                  ActionButton(label: tr('Servie · carte'), icon: Symbols.credit_card_rounded, onPressed: () => _served(o, 'card')),
                  ActionButton(label: tr('Ticket'), icon: Symbols.print_rounded, secondary: true, onPressed: () => _ticket(o)),
                  if (manager) ActionButton(label: tr('Annuler'), icon: Symbols.undo_rounded, secondary: true, onPressed: () => _cancel(o)),
                ],
              ),
          ],
          if (done.isNotEmpty) ...[
            SectionTitle(tr('Terminées aujourd\'hui ({0})', [done.length])),
            if (!_showDone)
              OutlinedButton(onPressed: () => setState(() => _showDone = true), child: Text(tr('Afficher')))
            else
              for (final o in done)
                _OrderCard(
                  order: o,
                  actions: [
                    if (o['ticketNumber'] != null) ActionButton(label: tr('Ticket'), icon: Symbols.print_rounded, secondary: true, onPressed: () => _ticket(o)),
                    if (o['status'] == 'served')
                      ActionButton(
                        label: o['paymentMethod'] == 'card' ? tr('Payée en espèces ?') : tr('Payée par carte ?'),
                        icon: Symbols.swap_horiz_rounded,
                        secondary: true,
                        onPressed: () => _run(
                          () => SessionScope.api(context).post('/api/orders/${o['id']}/payment', {'payment': o['paymentMethod'] == 'card' ? 'cash' : 'card'}),
                          done: tr('Moyen de paiement corrigé.'),
                        ),
                      ),
                    if (manager && o['status'] == 'served') ActionButton(label: tr('Annuler'), icon: Symbols.undo_rounded, secondary: true, onPressed: () => _cancel(o)),
                  ],
                ),
          ],
        ],
      ),
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, required this.actions});

  final Json order;
  final List<Widget> actions;

  static Tone _tone(String status) => switch (status) {
    'pending' => Tone.warn,
    'validated' => Tone.info,
    'served' => Tone.ok,
    _ => Tone.danger,
  };

  @override
  Widget build(BuildContext context) {
    final lines = (order['lines'] as List).cast<Json>();
    final created = DateTime.tryParse(order['createdAt'] as String? ?? '')?.toLocal();
    final ticket = order['ticketNumber'] as int?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(order['table'] as String, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                ),
                if (created != null) Text(ltr('${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}'), style: TextStyle(color: AppColors.muted)),
                const SizedBox(width: 8),
                Badge2(trServer(order['statusLabel'] as String?), tone: _tone(order['status'] as String)),
              ],
            ),
            const SizedBox(height: 6),
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Text('${l['quantity']} ×  ', style: const TextStyle(fontWeight: FontWeight.w800)),
                    Expanded(child: Text(l['label'] as String)),
                    Text(dt(l['amount'] as int), style: TextStyle(color: AppColors.muted)),
                  ],
                ),
              ),
            if (order['note'] != null) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: AppColors.warnSoft, borderRadius: BorderRadius.circular(6)),
                child: Text('« ${order['note']} »', style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
            for (final a in ((order['adjustments'] as List?) ?? const []).cast<String>())
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  trServer(a),
                  style: TextStyle(color: AppColors.warn, fontWeight: FontWeight.w600),
                ),
              ),
            if (order['reason'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(tr('Motif : {0}', [order['reason']]), style: TextStyle(color: AppColors.danger)),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      if (ticket != null) tr('Ticket n°{0}', [ticket]),
                      if (order['validatedBy'] != null) tr('validée par {0}', [order['validatedBy']]),
                      if (order['status'] == 'served') order['paymentMethod'] == 'card' ? tr('payée par carte') : tr('payée en espèces'),
                    ].join(' · '),
                    style: TextStyle(color: AppColors.muted, fontSize: 13),
                  ),
                ),
                Text(dt(order['total'] as int), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ],
            ),
            if (actions.isNotEmpty) ...[const SizedBox(height: 10), Wrap(spacing: 8, runSpacing: 8, children: actions)],
          ],
        ),
      ),
    );
  }
}

/// Plan de salle : les tables à leur place, sur une grille. Une table qui a des commandes en attente s'allume.
/// En modification ([onCellTap]), un appui sur une case vide y place la table choisie.
class FloorPlan extends StatelessWidget {
  const FloorPlan({super.key, required this.tables, required this.size, this.selectedId, this.onTap, this.onCellTap, this.editing = false});

  final List<Json> tables;
  final int size;
  final int? selectedId;
  final ValueChanged<Json>? onTap;
  final void Function(int x, int y)? onCellTap;
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final placed = tables.where((t) => t['x'] != null).toList();
    // Grille juste assez grande pour le plan, avec de la place autour en modification
    final maxX = placed.fold<int>(0, (m, t) => (t['x'] as int) > m ? t['x'] as int : m);
    final maxY = placed.fold<int>(0, (m, t) => (t['y'] as int) > m ? t['y'] as int : m);
    final columns = (editing ? (maxX + 3).clamp(8, size) : (maxX + 1).clamp(4, size)).toInt();
    final rows = (editing ? (maxY + 3).clamp(6, size) : maxY + 1).toInt();
    final byCell = {for (final t in placed) '${t['x']}:${t['y']}': t};

    return LayoutBuilder(
      builder: (context, constraints) {
        final cell = (constraints.maxWidth / columns).clamp(36.0, 72.0);
        final grid = SizedBox(
          width: cell * columns,
          height: cell * rows,
          child: Stack(
            children: [
              for (var y = 0; y < rows; y++)
                for (var x = 0; x < columns; x++) Positioned(left: x * cell, top: y * cell, width: cell, height: cell, child: _cell(context, x, y, byCell['$x:$y'])),
            ],
          ),
        );
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: grid),
          ),
        );
      },
    );
  }

  Widget _cell(BuildContext context, int x, int y, Json? table) {
    if (table == null) {
      return editing
          ? InkWell(
              onTap: onCellTap == null ? null : () => onCellTap!(x, y),
              child: Container(
                margin: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.line),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            )
          : const SizedBox.shrink();
    }
    final pending = table['pendingOrders'] as int? ?? 0;
    final selected = table['id'] == selectedId;
    final color = pending > 0 ? AppColors.warn : AppColors.navySoft;
    final label = table['label'] as String? ?? '${table['number']}';
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Semantics(
        button: true,
        label: pending > 0 ? tr('{0} : {1} commande(s) en attente', [table['name'], pending]) : table['name'] as String,
        child: Material(
          color: pending > 0 ? AppColors.warnSoft : AppColors.accentSoft,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: selected ? AppColors.gold : color, width: selected ? 3 : 1.5),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap == null ? null : () => onTap!(table),
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        style: TextStyle(fontWeight: FontWeight.w800, color: color),
                      ),
                    ),
                  ),
                ),
                if (pending > 0)
                  PositionedDirectional(
                    end: 2,
                    top: 2,
                    child: CircleAvatar(
                      radius: 9,
                      backgroundColor: AppColors.warn,
                      child: Text(
                        '$pending',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
