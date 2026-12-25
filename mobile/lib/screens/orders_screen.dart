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
import '../core/trade.dart';
import '../ui/widgets.dart';
import 'kitchen_screen.dart';
import 'table_service.dart';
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
                      Expanded(child: Text((l['detail'] as String? ?? '').isEmpty ? l['label'] as String : '${l['label']} (${l['detail']})')),
                      IconButton(
                        tooltip: tr('Moins'),
                        icon: const Icon(Symbols.remove_circle_rounded),
                        onPressed: quantities[l['id']]! == 0 ? null : () => setDialog(() => quantities[l['id'] as int] = quantities[l['id']]! - 1),
                      ),
                      Text('${quantities[l['id']]}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                      IconButton(
                        tooltip: tr('Plus'),
                        icon: const Icon(Symbols.add_circle_rounded),
                        onPressed: quantities[l['id']]! >= (l['quantity'] as int) ? null : () => setDialog(() => quantities[l['id'] as int] = quantities[l['id']]! + 1),
                      ),
                    ],
                  ),
                const Divider(),
                Text(tr('Total : {0}', [dt(lines.fold<int>(0, (sum, l) => sum + (l['unitPrice'] as int) * quantities[l['id']]!))]), style: const TextStyle(fontWeight: FontWeight.w600)),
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

  Future<void> _unpaid(Json order) async {
    final reason = await _askReason(tr('Client parti sans payer · {0}', [order['table']]), tr('Parti avant l\'addition'));
    if (reason == null || !mounted) return;
    final api = SessionScope.api(context);
    await _run(() => api.post('/api/orders/${order['id']}/unpaid', {'reason': reason}), done: tr('Noté impayé : la vente reste, aucun argent n\'est attendu dans la caisse.'));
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

  Future<void> _openTables() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TablesScreen()));
    await _load();
  }

  /// Un seul plat à retirer d'une commande acceptée : lequel, combien, pourquoi
  Future<void> _removeDish(Json order) async {
    final lines = (order['lines'] as List).cast<Json>();
    final line = await showDialog<Json>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('Retirer un article · {0}', [order['table']])),
        children: [
          for (final l in lines)
            SimpleDialogOption(onPressed: () => Navigator.pop(context, l), child: Text('${l['quantity']} × ${l['label']}${(l['detail'] as String? ?? '').isEmpty ? '' : ' (${l['detail']})'}')),
        ],
      ),
    );
    if (line == null || !mounted) return;
    var quantity = 1;
    if ((line['quantity'] as int) > 1) {
      final n = await showDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(tr('Quantité à retirer')),
          children: [for (var i = 1; i <= (line['quantity'] as int); i++) SimpleDialogOption(onPressed: () => Navigator.pop(context, i), child: Text('$i'))],
        ),
      );
      if (n == null || !mounted) return;
      quantity = n;
    }
    final reason = await _askReason(tr('Retirer {0} × {1}', [quantity, line['label']]), tr('Erreur de commande'));
    if (reason == null || !mounted) return;
    final api = SessionScope.api(context);
    await _run(() => api.post('/api/orders/${order['id']}/lines/${line['id']}/remove', {'quantity': quantity, 'reason': reason}), done: tr('Article retiré : vente et stock corrigés.'));
  }

  /// Les clients changent de table : commandes en cours et addition suivent
  Future<void> _moveTable(List<Json> tables) async {
    final from = tables.firstWhere((t) => t['id'] == _tableFilter);
    final to = await showDialog<Json>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Déplacer {0} : choix de la table', [from['name']])),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Les commandes en cours et l\'addition suivent les clients. Si l\'autre table a déjà une addition, les deux sont réunies.'), style: TypeScale.small),
                const SizedBox(height: Space.s),
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  children: [
                    for (final t in tables)
                      if (t['id'] != from['id']) ActionChip(label: Text(t['name'] as String), onPressed: () => Navigator.pop(context, t)),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler')))],
      ),
    );
    if (to == null || !mounted) return;
    final api = SessionScope.api(context);
    await _run(() async {
      await api.post('/api/tables/${from['id']}/move', {'toTableId': to['id']});
      _tableFilter = to['id'] as int;
    }, done: tr('{0} → {1} : la commande a suivi.', [from['name'], to['name']]));
  }

  Future<void> _openKitchen() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const KitchenScreen()));
    await _load();
  }

  /// Prise de commande ou addition pour la table choisie
  Future<void> _openTable(List<Json> tables, Widget Function({Key? key, required Json table}) screen) async {
    final table = tables.firstWhere((t) => t['id'] == _tableFilter);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen(table: table)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final manager = me?.canManage ?? false;
    return Scaffold(appBar: backBar(context), body: _body(manager));
  }

  Widget _body(bool manager) {
    final orders = _orders;
    final tablesInfo = _tables;
    if (orders == null || tablesInfo == null) {
      if (_error == null) return const PageSkeleton();
      return Center(
        child: EmptyState(title: tr('Commandes indisponibles'), message: '$_error', art: EmptyArt.cup, action: tr('Réessayer'), onAction: _load),
      );
    }
    final tables = (tablesInfo['tables'] as List).cast<Json>();
    final shown = orders.where((o) => _tableFilter == null || o['tableId'] == _tableFilter).toList();
    final pending = shown.where((o) => o['status'] == 'pending').toList().reversed.toList();
    final preparing = shown.where((o) => o['status'] == 'validated').toList().reversed.toList();
    final done = shown.where((o) => !['pending', 'validated'].contains(o['status'])).toList();
    final served = orders.where((o) => o['status'] == 'served').toList();
    final revenue = orders.where((o) => ['validated', 'served'].contains(o['status'])).fold<int>(0, (s, o) => s + (o['total'] as int));
    final placed = tables.any((t) => t['x'] != null);
    final filterName = _tableFilter == null ? null : tables.firstWhere((t) => t['id'] == _tableFilter, orElse: () => {'name': ''})['name'] as String;

    Widget pendingCard(Json o) => _OrderCard(
      order: o,
      primary: FilledButton.icon(onPressed: () => _validate(o), icon: const Icon(Symbols.check_rounded, size: 18), label: Text(tr('Valider'))),
      secondary: [OutlinedButton.icon(onPressed: () => _reject(o), icon: const Icon(Symbols.close_rounded, size: 18), label: Text(tr('Refuser')))],
    );
    Widget preparingCard(Json o) => _OrderCard(
      order: o,
      primary: FilledButton.icon(onPressed: () => _served(o, 'cash'), icon: const Icon(Symbols.payments_rounded, size: 18), label: Text(tr('Servie · espèces'))),
      secondary: [OutlinedButton.icon(onPressed: () => _served(o, 'card'), icon: const Icon(Symbols.credit_card_rounded, size: 18), label: Text(tr('Carte')))],
      more: [
        MoreItem(Symbols.print_rounded, tr('Ticket'), () => _ticket(o)),
        if (o['paid'] != true) MoreItem(Symbols.no_meals_rounded, tr('Retirer un article'), () => _removeDish(o)),
        if (manager) MoreItem(Symbols.money_off_rounded, tr('Parti sans payer'), () => _unpaid(o)),
        if (manager) MoreItem(Symbols.undo_rounded, tr('Annuler'), () => _cancel(o)),
      ],
    );
    Widget doneCard(Json o) => _OrderCard(
      order: o,
      more: [
        if (o['ticketNumber'] != null) MoreItem(Symbols.print_rounded, tr('Ticket'), () => _ticket(o)),
        if (o['status'] == 'served')
          MoreItem(
            Symbols.swap_horiz_rounded,
            o['paymentMethod'] == 'card' ? tr('Payée en espèces ?') : tr('Payée par carte ?'),
            () => _run(() => SessionScope.api(context).post('/api/orders/${o['id']}/payment', {'payment': o['paymentMethod'] == 'card' ? 'cash' : 'card'}), done: tr('Moyen de paiement corrigé.')),
          ),
        if (manager && o['status'] == 'served' && o['paymentMethod'] != 'unpaid') MoreItem(Symbols.money_off_rounded, tr('Parti sans payer'), () => _unpaid(o)),
        if (manager && o['status'] == 'served') MoreItem(Symbols.undo_rounded, tr('Annuler'), () => _cancel(o)),
      ],
    );

    Widget column(String title, int count, PillTone tone, List<Widget> cards, String empty) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: TypeScale.h2)),
            StatusPill('$count', tone: count > 0 ? tone : PillTone.neutral),
          ],
        ),
        const SizedBox(height: Space.s),
        if (cards.isEmpty)
          Surface(
            padding: const EdgeInsets.all(Space.l),
            child: Row(
              children: [
                Icon(Symbols.check_circle_rounded, color: Palette.current.success),
                const SizedBox(width: Space.s),
                Expanded(child: Text(empty, style: TypeScale.small)),
              ],
            ),
          ),
        for (final c in cards)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: c,
          ),
      ],
    );

    final board = LayoutBuilder(
      builder: (context, box) {
        final a = GuideTarget('orders.pending', child: column(tr('À valider'), pending.length, PillTone.warning, [for (final o in pending) pendingCard(o)], tr('Aucune commande en attente.')));
        final b = column(tr('En préparation'), preparing.length, PillTone.primary, [for (final o in preparing) preparingCard(o)], tr('Rien en préparation.'));
        if (box.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              a,
              const SizedBox(height: Space.m),
              b,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: a),
            const SizedBox(width: Space.m),
            Expanded(child: b),
          ],
        );
      },
    );

    final plan = SideCard(
      title: placed ? tr('Plan de salle') : tr('Tables'),
      icon: Symbols.table_restaurant_rounded,
      action: manager ? OutlinedButton.icon(onPressed: _openTables, icon: const Icon(Symbols.qr_code_2_rounded, size: 18), label: Text(tr('Tables et QR codes'))) : null,
      children: [
        if (tables.isEmpty)
          Text(
            manager ? tr('Aucune table : indiquez le nombre de tables pour imprimer un QR code par table.') : tr('Aucune table : le gérant indique d\'abord le nombre de tables.'),
            style: TypeScale.small,
          )
        else if (placed)
          GuideTarget(
            'orders.plan',
            child: FloorPlan(
              tables: tables,
              size: tablesInfo['planSize'] as int? ?? 40,
              selectedId: _tableFilter,
              onTap: (t) => setState(() => _tableFilter = _tableFilter == t['id'] ? null : t['id'] as int),
            ),
          )
        else
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final t in tables)
                FilterPill(
                  label: t['reservation'] == null ? t['name'] as String : '${t['name']} · ${tr('réservée {0}', [(t['reservation'] as Json)['at']])}',
                  count: (t['pendingOrders'] as int) > 0 ? t['pendingOrders'] as int : null,
                  icon: (t['pendingOrders'] as int) > 0 ? Symbols.notifications_active_rounded : null,
                  selected: _tableFilter == t['id'],
                  onTap: () => setState(() => _tableFilter = _tableFilter == t['id'] ? null : t['id'] as int),
                ),
            ],
          ),
        if (tables.isNotEmpty) Text(tr('Touchez une table pour voir ses commandes, prendre sa commande ou faire son addition.'), style: TypeScale.small),
        if (tables.any((t) => t['reservation'] != null))
          Text(tr('Heure sous une table : réservée à cette heure-là (en rouge : client installé ou attendu dans moins de 30 minutes, ne pas donner la table).'), style: TypeScale.small),
      ],
    );

    return RefreshIndicator(
      onRefresh: _load,
      child: PageBody(
        children: [
          PageHeader(
            title: tr('Commandes des tables'),
            subtitle: tr('Envoyées par les clients (QR code) ou prises par l\'équipe · mise à jour à {0}', [nowTime()]),
            actions: [
              FilledButton.icon(onPressed: _openKitchen, icon: const Icon(Symbols.skillet_rounded, size: 18), label: Text(trade['stations'])),
              OutlinedButton.icon(onPressed: _load, icon: const Icon(Symbols.refresh_rounded, size: 18), label: Text(tr('Actualiser'))),
              if (manager) MoreMenu(items: [MoreItem(Symbols.qr_code_2_rounded, tr('Tables et QR codes'), _openTables)]),
            ],
          ),
          KpiStrip(
            items: [
              Kpi(
                label: tr('À valider'),
                value: ltr('${orders.where((o) => o['status'] == 'pending').length}'),
                icon: Symbols.notifications_active_rounded,
                tone: pending.isEmpty ? PillTone.success : PillTone.warning,
                note: pending.isEmpty ? tr('Rien en attente') : tr('Le client attend'),
                big: true,
              ),
              Kpi(
                label: tr('En préparation'),
                value: ltr('${orders.where((o) => o['status'] == 'validated').length}'),
                icon: Symbols.local_cafe_rounded,
                tone: PillTone.primary,
                note: tr('Validées, pas encore servies'),
              ),
              Kpi(label: tr('Servies aujourd\'hui'), value: ltr('${served.length}'), icon: Symbols.done_all_rounded, tone: PillTone.success, note: tr('{0} commande(s) en tout', [orders.length])),
              Kpi(label: tr('Ventes en salle'), money: revenue, icon: Symbols.qr_code_2_rounded, note: tr('Commandes validées du jour')),
            ],
          ),
          if (filterName != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilterPill(label: tr('{0} · voir toutes les tables', [filterName]), icon: Symbols.close_rounded, selected: true, onTap: () => setState(() => _tableFilter = null)),
                    FilledButton.icon(onPressed: () => _openTable(tables, TakeOrderScreen.new), icon: const Icon(Symbols.edit_note_rounded, size: 18), label: Text(tr('Prendre la commande'))),
                    OutlinedButton.icon(onPressed: () => _openTable(tables, TableBillScreen.new), icon: const Icon(Symbols.receipt_long_rounded, size: 18), label: Text(tr('Addition'))),
                    OutlinedButton.icon(onPressed: () => _moveTable(tables), icon: const Icon(Symbols.move_up_rounded, size: 18), label: Text(tr('Changer de table'))),
                  ],
                ),
              ),
            ),
          TwoPane(
            main: [
              board,
              if (done.isNotEmpty) ...[
                const SizedBox(height: Space.m),
                Row(
                  children: [
                    Expanded(child: Text(tr('Terminées aujourd\'hui ({0})', [done.length]), style: TypeScale.h2)),
                    TextButton.icon(
                      onPressed: () => setState(() => _showDone = !_showDone),
                      icon: Icon(_showDone ? Symbols.expand_less_rounded : Symbols.expand_more_rounded, size: 20),
                      label: Text(_showDone ? tr('Masquer') : tr('Afficher')),
                    ),
                  ],
                ),
                if (_showDone) ...[
                  const SizedBox(height: Space.s),
                  ResponsiveGrid(phone: 1, tablet: 2, desktop: 2, children: [for (final o in done) doneCard(o)]),
                ],
              ],
            ],
            side: [plan],
          ),
        ],
      ),
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, this.primary, this.secondary = const [], this.more = const []});

  final Json order;
  final Widget? primary;
  final List<Widget> secondary;
  final List<MoreItem> more;

  static PillTone _tone(String status) => switch (status) {
    'pending' => PillTone.warning,
    'validated' => PillTone.primary,
    'served' => PillTone.success,
    _ => PillTone.danger,
  };

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final lines = (order['lines'] as List).cast<Json>();
    final created = DateTime.tryParse(order['createdAt'] as String? ?? '')?.toLocal();
    final ticket = order['ticketNumber'] as int?;
    final status = order['status'] as String;
    final minutes = created == null ? null : DateTime.now().difference(created).inMinutes;
    final late = status == 'pending' && (minutes ?? 0) >= 5;
    return Surface(
      border: late ? p.warning : null,
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: StatusPill.colors(_tone(status)).$1, borderRadius: BorderRadius.circular(Radii.field)),
                child: Icon(Symbols.table_restaurant_rounded, size: 20, color: StatusPill.colors(_tone(status)).$2),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(order['table'] as String, style: TypeScale.h3, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (created != null)
                      Text(
                        minutes! < 1
                            ? tr('à l\'instant')
                            : minutes < 60
                            ? tr('il y a {0} min', [minutes])
                            : ltr('${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}'),
                        style: TypeScale.small.copyWith(color: late ? p.warningInk : null, fontWeight: late ? FontWeight.w600 : null),
                      ),
                    const SizedBox(height: 4),
                    StatusPill(trServer(order['statusLabel'] as String?), tone: _tone(status), dense: true),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.s),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Container(
                    constraints: const BoxConstraints(minWidth: 28),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(Radii.pill)),
                    child: Text(
                      '${l['quantity']}×',
                      textAlign: TextAlign.center,
                      style: TypeScale.plex(13, weight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: Space.xs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l['label'] as String, style: TypeScale.body),
                        if ((l['detail'] as String? ?? '').isNotEmpty)
                          Text(
                            l['detail'] as String,
                            style: TypeScale.small.copyWith(color: p.warningInk, fontWeight: FontWeight.w600),
                          ),
                      ],
                    ),
                  ),
                  if (status == 'validated' && l['ready'] == true) ...[StatusPill(tr('Prêt'), tone: PillTone.success, dense: true), const SizedBox(width: Space.xs)],
                  Text(dt(l['amount'] as int), style: TypeScale.small),
                ],
              ),
            ),
          if (order['note'] != null) ...[
            const SizedBox(height: Space.xs),
            Container(
              padding: const EdgeInsets.all(Space.xs),
              decoration: BoxDecoration(color: p.warningSoft, borderRadius: BorderRadius.circular(Radii.field)),
              child: Row(
                children: [
                  Icon(Symbols.chat_rounded, size: 16, color: p.warningInk),
                  const SizedBox(width: Space.xs),
                  Expanded(
                    child: Text(
                      '« ${order['note']} »',
                      style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: p.warningInk),
                    ),
                  ),
                ],
              ),
            ),
          ],
          for (final a in ((order['adjustments'] as List?) ?? const []).cast<String>())
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                trServer(a),
                style: TypeScale.small.copyWith(color: p.warningInk, fontWeight: FontWeight.w600),
              ),
            ),
          if (order['reason'] != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(tr('Motif : {0}', [order['reason']]), style: TypeScale.small.copyWith(color: p.dangerInk)),
            ),
          Divider(height: Space.l, color: p.border),
          if ((order['discount'] as int? ?? 0) > 0)
            Text(
              [
                tr('Remise partenaire {0}', [dt(-(order['discount'] as int))]),
                if (order['partnerBilled'] == true) tr('facturée au partenaire, rien à encaisser'),
              ].join(' · '),
              style: TypeScale.small.copyWith(fontWeight: FontWeight.w600),
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  [
                    if (ticket != null) tr('Ticket n°{0}', [ticket]),
                    if (order['validatedBy'] != null) tr('validée par {0}', [order['validatedBy']]),
                    if (status == 'served')
                      switch (order['paymentMethod']) {
                        'card' => tr('payée par carte'),
                        'unpaid' => tr('impayée'),
                        _ => tr('payée en espèces'),
                      },
                  ].join(' · '),
                  style: TypeScale.small,
                ),
              ),
              Amount(order['total'] as int, size: 17),
            ],
          ),
          if (primary != null || secondary.isNotEmpty || more.isNotEmpty) ...[
            const SizedBox(height: Space.s),
            // Plusieurs boutons : le principal sur sa propre ligne, les autres en dessous, côte à côte
            if (primary != null && secondary.length + (more.isEmpty ? 0 : 1) >= 2) ...[
              SizedBox(width: double.infinity, child: primary!),
              const SizedBox(height: Space.xs),
              Row(
                children: [
                  for (final w in secondary) ...[Expanded(child: w), const SizedBox(width: Space.xs)],
                  if (more.isNotEmpty) MoreMenu(items: more),
                ],
              ),
            ] else
              Row(
                children: [
                  if (primary != null) Expanded(child: primary!),
                  for (final w in secondary) ...[const SizedBox(width: Space.xs), w],
                  if (more.isNotEmpty) ...[if (primary == null && secondary.isEmpty) const Spacer() else const SizedBox(width: Space.xxs), MoreMenu(items: more)],
                ],
              ),
          ],
        ],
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
        final cell = ((constraints.maxWidth - 16) / columns).clamp(editing ? 36.0 : 20.0, editing ? 72.0 : 52.0);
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
    final booking = table['reservation'] as Json?;
    final bookedNow = booking?['now'] == true;
    // Table réservée : couleur terre cuite (rouge si le client est installé ou attendu sous 30 minutes)
    final color = pending > 0
        ? AppColors.warn
        : booking == null
        ? AppColors.navySoft
        : bookedNow
        ? AppColors.danger
        : AppColors.terracotta;
    final label = table['label'] as String? ?? '${table['number']}';
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Semantics(
        button: true,
        label: [
          pending > 0 ? tr('{0} : {1} commande(s) en attente', [table['name'], pending]) : table['name'] as String,
          if (booking != null) tr('réservée à {0} pour {1}', [booking['at'], booking['name']]),
        ].join(', '),
        child: Material(
          color: pending > 0
              ? AppColors.warnSoft
              : booking == null
              ? AppColors.accentSoft
              : bookedNow
              ? AppColors.dangerSoft
              : AppColors.terracottaSoft,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.field),
            side: BorderSide(color: selected ? AppColors.gold : color, width: selected ? 3 : 1.5),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.field),
            onTap: onTap == null ? null : () => onTap!(table),
            child: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              style: TextStyle(fontWeight: FontWeight.w600, color: color),
                            ),
                          ),
                        ),
                        if (booking != null)
                          Tooltip(
                            message: tr('Réservée à {0} : {1}, {2} pers.', [booking['at'], booking['name'], booking['partySize']]),
                            child: Container(
                              width: double.infinity,
                              decoration: BoxDecoration(color: bookedNow ? AppColors.danger : AppColors.terracotta, borderRadius: BorderRadius.circular(3)),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${booking['at']}',
                                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (pending > 0)
                  PositionedDirectional(
                    end: 1,
                    top: 1,
                    child: CircleAvatar(
                      radius: 7,
                      backgroundColor: AppColors.warn,
                      child: Text(
                        '$pending',
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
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
