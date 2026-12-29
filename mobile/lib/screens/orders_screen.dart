import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/offline.dart';
import '../core/pending_orders.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../core/waiting_tables.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/room_plan.dart';
import '../ui/widgets.dart';
import 'away_orders.dart';
import 'kitchen_screen.dart';
import 'checkout_sheet.dart';
import 'service_kit.dart';
import 'table_service.dart';
import 'table_servers_screen.dart';
import 'tables_screen.dart';

/// Commandes des tables : prises par l'équipe ou envoyées par les clients avec le QR code.
/// Les tables occupées sont rangées par urgence ; une table libre se touche pour prendre sa commande.
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key, this.table});

  /// Table ouverte en arrivant
  final int? table;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  /// Les commandes arrivent sans que l'écran soit touché : on relit toutes les quelques secondes.
  static const _refresh = Duration(seconds: 8);

  List<Json>? _orders;
  Json? _info;
  OrderDrafts? _drafts;
  Object? _error;
  Timer? _timer;
  int? _table;
  final _known = <int>{};
  bool _first = true;
  bool _busy = false;

  /// Veilleur des commandes : prévenu que cet écran sonne lui-même, et tenu à jour du nombre en attente.
  PendingOrders? _watcher;

  /// Envois gardés sur l'appareil : l'écran suit leur départ.
  OfflineStatus? _offline;
  int _waits = 0;

  void _onOffline() {
    if (!mounted) return;
    final n = _offline!.pending.length;
    // Un envoi est parti : la commande a maintenant son ticket
    if (n < _waits) unawaited(_load());
    _waits = n;
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _table = widget.table;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // La carte est lue d'avance : elle reste là si le réseau se coupe
      unawaited(SessionScope.api(context).get('/api/orders/articles').then((_) {}, onError: (_) {}));
      _drafts = await OrderDrafts.load(context);
      await _load();
      final t = widget.table == null ? null : _tablesBusy.where((b) => b.id == widget.table).firstOrNull;
      if (t != null && mounted && !_side) _open(t);
    });
    _timer = Timer.periodic(_refresh, (_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_watcher == null) {
      _watcher = PendingOrders.read(context);
      _watcher?.screenOpened();
    }
    if (_offline == null) {
      _offline = SessionScope.api(context).status;
      _waits = _offline!.pending.length;
      _offline!.addListener(_onOffline);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _offline?.removeListener(_onOffline);
    _watcher?.screenClosed();
    super.dispose();
  }

  Future<void> _load() async {
    final api = SessionScope.api(context);
    try {
      final results = await Future.wait([
        api.get('/api/orders', {'status': 'today', 'away': '1'}),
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
      setState(() => (_orders = orders, _info = results[1] as Json, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  bool get _manager => SessionScope.of(context).me?.canManage ?? false;

  /// Détail à côté de la liste, seulement s'il y a la place
  bool get _side => MediaQuery.sizeOf(context).width >= 1180;
  List<Json> get _tables => ((_info?['tables'] as List?) ?? const []).cast<Json>();

  /// Les commandes du serveur et celles qui attendent sur l'appareil.
  List<Json> get _all => withWaiting(_orders ?? const [], _offline?.pending ?? const []);
  List<BusyTable> get _tablesBusy => BusyTable.of(_all);

  // ---- Gestes

  /// Ferme la feuille ouverte [sheet], enregistre, puis dit ce qui est fait.
  Future<Json?> _act(NavigatorState? sheet, String path, Json body, String done, {VoidCallback? onUndo}) async {
    if (_busy) return null;
    setState(() => _busy = true);
    try {
      final result = await SessionScope.api(context).post(path, body);
      if (sheet?.mounted ?? false) sheet!.pop();
      if (!mounted) return null;
      showDone(context, done, onUndo: onUndo);
      if (result is Json) await showStockWarnings(context, result['stockWarnings']);
      return result is Json ? result : const {};
    } catch (e) {
      if (mounted) showError(context, e);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  /// Le gérant peut défaire une commande qui vient de partir : la vente et le stock sont remis, le ticket reste annulé.
  VoidCallback? _undoSent(int id) => _manager ? () => _act(null, '/api/orders/$id/cancel', {'reason': tr('Annulée aussitôt')}, tr('Commande annulée')) : null;

  Future<void> _validate(NavigatorState? sheet, Json o, [Json body = const {}]) => whenDayOpen(
    context,
    () => _act(sheet, '/api/orders/${o['id']}/validate', body, tr('{0} : envoyée en préparation', [o['table']]), onUndo: _undoSent(o['id'] as int)),
  );

  /// Article épuisé : baisser sa quantité avant de valider.
  Future<void> _validateLess(NavigatorState? sheet, Json o) async {
    final lines = (o['lines'] as List).cast<Json>();
    final q = {for (final l in lines) l['id'] as int: l['quantity'] as int};
    final ok = await openSheet<bool>(
      context,
      title: tr('Article épuisé'),
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Lines(
              children: [
                for (final l in lines)
                  ItemLine(
                    name: l['label'] as String,
                    sub: l['detail'] as String?,
                    count: q[l['id']]!,
                    onChanged: (by) => set(() => q[l['id'] as int] = (q[l['id']]! + by).clamp(0, l['quantity'] as int)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TotalRow(lines.fold(0, (s, l) => s + (l['unitPrice'] as int) * q[l['id']]!), rule: true),
            const SizedBox(height: 14),
            FilledButton(onPressed: q.values.every((v) => v == 0) ? null : () => Navigator.pop(c, true), child: Text(tr('Valider la commande'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await _validate(sheet, o, {
      'lines': [
        for (final l in lines)
          if (q[l['id']] != l['quantity']) {'id': l['id'], 'quantity': q[l['id']]},
      ],
    });
  }

  Future<void> _reject(NavigatorState? sheet, Json o) async {
    final reason = await askReason(
      context,
      title: tr('Refuser la commande ?'),
      text: tr('Le client voit le motif sur son téléphone.'),
      hint: tr('Exemple : plus de citronnade'),
      ok: tr('Refuser'),
      required: false,
    );
    if (reason != null && mounted) await _act(sheet, '/api/orders/${o['id']}/reject', {'reason': reason}, tr('{0} : commande refusée', [o['table']]));
  }

  Future<void> _deliver(NavigatorState? sheet, Json o) => _act(
    sheet,
    '/api/orders/${o['id']}/delivered',
    {},
    isAway(o) ? tr('{0} : remise au client', [orderName(o)]) : tr('{0} : servie', [orderName(o)]),
    onUndo: () => _act(null, '/api/orders/${o['id']}/delivered', {'delivered': false}, isAway(o) ? tr('{0} : pas encore remise', [orderName(o)]) : tr('{0} : pas encore servie', [orderName(o)])),
  );

  // ---- À emporter et livraison

  Future<void> _takeAway() => whenDayOpen(context, () async {
    final drafts = _drafts;
    if (!mounted || drafts == null) return;
    final sent = await takeAwayOrder(context, drafts);
    if (!mounted) return;
    setState(() {});
    if (sent == null) return;
    if (sent['waiting'] == true) return showDone(context, tr('{0} : commande gardée sur l\'appareil. Prévenez la préparation, elle ne la voit pas encore.', [orderName(sent)]));
    showDone(context, tr('{0} : commande envoyée', [orderName(sent)]), onUndo: _undoSent(sent['id'] as int));
    await showStockWarnings(context, sent['stockWarnings']);
    await _load();
  });

  Future<void> _payAway(NavigatorState? sheet, List<Json> orders, {required String title, required bool handed}) => whenDayOpen(context, () async {
    if (sheet?.mounted ?? false) sheet!.pop();
    if (!mounted) return;
    await payAway(context, orders, title: title, handed: handed);
    if (mounted) await _load();
  });

  Future<void> _depart(NavigatorState? sheet, Json o) async {
    final courier = await pickCourier(context);
    if (courier == null || !mounted) return;
    await _act(sheet, '/api/orders/${o['id']}/depart', {'courier': courier}, tr('{0} : partie avec {1}', [orderName(o), courier]), onUndo: () => _stay(null, o));
  }

  Future<void> _stay(NavigatorState? sheet, Json o) => _act(sheet, '/api/orders/${o['id']}/depart', {}, tr('{0} : pas encore partie', [orderName(o)]));

  void _openAway(Json o) => unawaited(
    openSheet<void>(
      context,
      title: orderName(o),
      builder: (c) => _TableDetail(table: BusyTable([o]), head: AwayClient(o), actions: (_) => _awayActions(Navigator.of(c), o), foot: () => const []),
    ),
  );

  /// Le geste suivant d'une commande sans table, en premier ; les gestes rares sous « Plus ».
  List<Widget> _awayActions(NavigatorState sheet, Json o) {
    final waiting = o['waiting'] == true, paid = o['paid'] == true, gone = o['departedAt'] != null;
    final state = orderState(o);
    final ready = state == OrderState.ready;
    void pay(bool handed) => _payAway(sheet, [o], title: orderName(o), handed: handed);
    Widget button(String label, VoidCallback onTap, {required bool main}) {
      final tap = _busy ? null : onTap;
      return main ? FilledButton(onPressed: tap, child: Text(label)) : OutlinedButton(onPressed: tap, child: Text(label));
    }

    return [
      if (waiting) ...[
        Note(tr('Pas encore envoyée : prévenez la préparation. La commande part toute seule au retour d\'internet ; elle se corrige ensuite.'), mood: Mood.warn, icon: Symbols.cloud_off_rounded),
        if (!paid) button(tr('Encaisser'), () => pay(!isDelivery(o)), main: false),
      ] else if (state == OrderState.served)
        button(tr('Encaisser'), () => pay(true), main: true)
      else if (gone) ...[
        if (!paid) button(tr('Livrée et encaissée'), () => pay(true), main: true),
        button(paid ? tr('Livrée') : tr('Livrée, argent à rapporter'), () => _deliver(sheet, o), main: paid),
      ] else if (isDelivery(o)) ...[
        button(tr('Donner au livreur'), () => _depart(sheet, o), main: ready),
        if (!paid) button(tr('Encaisser d\'avance'), () => pay(false), main: false),
      ] else if (paid)
        button(tr('Remise au client'), () => _deliver(sheet, o), main: ready)
      else ...[
        button(ready ? tr('Encaisser et remettre') : tr('Encaisser'), () => pay(ready), main: ready),
        if (ready) button(tr('Remettre, encaisser plus tard'), () => _deliver(sheet, o), main: false),
      ],
      if (!waiting)
        _more([
          (Symbols.print_rounded, tr('Imprimer le ticket'), () => _print(o)),
          if (gone && state != OrderState.served) (Symbols.undo_rounded, tr('Pas encore partie'), () => _stay(sheet, o)),
          if (!paid) (Symbols.no_meals_rounded, tr('Retirer un article'), () => _removeDish(sheet, o)),
          if (_manager && !paid) (Symbols.money_off_rounded, tr('Parti sans payer'), () => _unpaid(sheet, o)),
          if (_manager) (Symbols.undo_rounded, tr('Annuler la commande'), () => _cancel(sheet, o)),
        ]),
    ];
  }

  /// Commandes sans table en cours, et l'argent que les livreurs doivent rapporter.
  Widget? _awaySection(List<Json> all) {
    final open = awayOpen(all), debts = courierDebts(all);
    final draft = _drafts?.count(OrderDrafts.away) ?? 0;
    if (open.isEmpty && draft == 0) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _head(tr('À emporter et livraisons'), trailing: open.isEmpty ? null : Text('${open.length}', style: Txt.muted)),
        _Pairs(
          children: [
            for (final o in open) AwayCard(o, onTap: () => _openAway(o)),
            if (draft > 0) _DraftCard(name: tr('À emporter'), icon: Symbols.shopping_bag_rounded, count: draft, total: _drafts!.total(OrderDrafts.away), onTap: _takeAway),
          ],
        ),
        if (debts.isNotEmpty) ...[
          const SizedBox(height: 10),
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 8),
            children: [
              Lines(
                children: [
                  for (final MapEntry(key: name, value: orders) in debts.entries)
                    Line(
                      lead: const Icon(Symbols.moped_rounded),
                      title: tr('{0} doit rapporter', [name]),
                      sub: deliveries(orders.length),
                      value: dt(dueOf(orders)),
                      onTap: () => _payAway(null, orders, title: name, handed: true),
                    ),
                ],
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _unpaid(NavigatorState? sheet, Json o) async {
    final reason = await askReason(
      context,
      title: tr('Client parti sans payer ?'),
      text: tr('La vente reste, aucun argent n\'est attendu dans le tiroir.'),
      initial: tr('Parti avant l\'addition'),
      ok: tr('Noter impayée'),
    );
    if (reason != null && mounted) await _act(sheet, '/api/orders/${o['id']}/unpaid', {'reason': reason}, tr('Notée impayée'));
  }

  Future<void> _cancel(NavigatorState? sheet, Json o) async {
    final reason = await askReason(
      context,
      title: tr('Annuler la commande ?'),
      text: tr('La vente est retirée et le stock est rendu.'),
      initial: tr('Erreur de saisie'),
      ok: tr('Annuler la commande'),
    );
    if (reason != null && mounted) await _act(sheet, '/api/orders/${o['id']}/cancel', {'reason': reason}, tr('Commande annulée'));
  }

  /// Un seul plat à retirer d'une commande acceptée : lequel, combien, pourquoi.
  Future<void> _removeDish(NavigatorState? sheet, Json o) async {
    Json? line;
    var quantity = 1;
    final ok = await openSheet<bool>(
      context,
      title: tr('Retirer un article'),
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Lines(
              children: [
                for (final l in (o['lines'] as List).cast<Json>())
                  Line(
                    title: countedName('${l['quantity']} ${l['label']}'),
                    sub: (l['detail'] as String? ?? '').isEmpty ? null : l['detail'] as String,
                    trailing: line == l
                        ? ((l['quantity'] as int) > 1
                              ? Stepper3(name: l['label'] as String, value: quantity, min: 1, onChanged: (by) => set(() => quantity = (quantity + by).clamp(1, l['quantity'] as int)))
                              : const Icon(Symbols.check_rounded))
                        : null,
                    arrow: false,
                    onTap: () => set(() => (line = l, quantity = 1)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            FilledButton(onPressed: line == null ? null : () => Navigator.pop(c, true), child: Text(tr('Continuer'))),
          ],
        ),
      ),
    );
    if (ok != true || line == null || !mounted) return;
    final reason = await askReason(context, title: tr('Retirer {0} {1} ?', [quantity, line!['label']]), initial: tr('Erreur de commande'), ok: tr('Retirer'));
    if (reason != null && mounted) await _act(sheet, '/api/orders/${o['id']}/lines/${line!['id']}/remove', {'quantity': quantity, 'reason': reason}, tr('Article retiré'));
  }

  Future<void> _guests(NavigatorState? sheet, BusyTable t) async {
    final n = await askGuests(context, current: t.guests);
    if (n == null || !mounted) return;
    try {
      await SessionScope.api(context).put('/api/tables/${t.id}/guests', {'guests': n == 0 ? null : n});
      if (sheet?.mounted ?? false) sheet!.pop();
      if (mounted) showDone(context, n == 0 ? tr('Clients pas comptés') : '${ltr(t.name)} : ${guestCount(n)}');
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Les clients changent de table : commandes en cours et addition suivent.
  Future<void> _move(NavigatorState? sheet, BusyTable t) async {
    final to = await openSheet<Json>(
      context,
      title: tr('{0} : changer de table', [t.name]),
      builder: (c) => Lines(
        children: [
          for (final x in _tables)
            if (x['id'] != t.id) Line(title: x['name'] as String, sub: _tablesBusy.any((b) => b.id == x['id']) ? tr('Occupée : les additions seront réunies') : null, onTap: () => Navigator.pop(c, x)),
        ],
      ),
    );
    if (to == null || !mounted) return;
    _table = to['id'] as int;
    await _act(sheet, '/api/tables/${t.id}/move', {'toTableId': to['id']}, tr('{0} : les clients sont à {1}', [t.name, to['name']]));
  }

  Future<void> _payment(NavigatorState? sheet, Json o) async {
    final to = o['paymentMethod'] == 'card' ? 'cash' : 'card';
    await _act(sheet, '/api/orders/${o['id']}/payment', {'payment': to}, tr('Paiement corrigé : {0}', [payLabel(to).toLowerCase()]));
  }

  Future<void> _print(Json o) => printPage(context, () => SessionScope.api(context).bytes('/api/orders/${o['id']}/ticket'), 'ticket-${o['ticketNumber'] ?? o['id']}.html', tr('Ticket'));

  Future<void> _pay(NavigatorState? sheet, BusyTable t) => whenDayOpen(context, () async {
    if (sheet?.mounted ?? false) sheet!.pop();
    if (!mounted) return;
    await payTable(context, t);
    await _load();
  });

  /// Nouvelle commande sur une table libre, ou ajout à une table occupée ([busy]).
  Future<void> _take(Json table, {NavigatorState? sheet, bool busy = false, List<Json> again = const []}) => whenDayOpen(context, () async {
    if (!mounted) return;
    final drafts = _drafts;
    if (drafts == null) return;
    if (sheet?.mounted ?? false) sheet!.pop();
    final free = {for (final t in _free(withDrafts: true)) t['id']: t};
    final sent = await takeOrder(context, table: table, drafts: drafts, tables: busy ? const [] : free.values.toList(), again: again);
    if (!mounted) return;
    setState(() {});
    if (sent == null) return;
    _table = sent['tableId'] as int;
    if (sent['waiting'] == true) {
      return showDone(context, tr('{0} : commande gardée sur l\'appareil. Prévenez la préparation, elle ne la voit pas encore.', [sent['table']]));
    }
    showDone(context, tr('{0} : commande envoyée', [sent['table']]), onUndo: _undoSent(sent['id'] as int));
    await showStockWarnings(context, sent['stockWarnings']);
    await _load();
  });

  Future<void> _new() async {
    final free = _free(withDrafts: true);
    if (free.isEmpty) return showDone(context, tr('Toutes les tables sont occupées'));
    final id = free.length == 1 ? free.first['id'] : await pickTable(context, free, drafts: _drafts);
    if (id != null && mounted) await _take(free.firstWhere((t) => t['id'] == id));
  }

  List<Json> _free({bool withDrafts = false}) {
    final busy = {for (final b in _tablesBusy) b.id, if (!withDrafts) ...?_drafts?.tables};
    return [
      for (final t in _tables)
        if (!busy.contains(t['id'])) t,
    ];
  }

  void _open(BusyTable t) {
    setState(() => _table = t.id);
    if (_side) return;
    unawaited(
      openSheet<void>(
        context,
        title: t.name,
        builder: (c) => _TableDetail(table: t, actions: (o) => _actions(Navigator.of(c), t, o), foot: () => _foot(Navigator.of(c), t)),
      ),
    );
  }

  void _openDone(Json o) => unawaited(
    openSheet<void>(
      context,
      title: orderName(o),
      builder: (c) => _TableDetail(
        table: BusyTable([o], guests: o['guests'] as int?),
        head: isAway(o) ? AwayClient(o) : null,
        actions: (_) => [
          if (o['payWaiting'] == true) Note(tr('Encaissée sans internet : elle est envoyée au retour du réseau, avec son ticket.'), mood: Mood.warn, icon: Symbols.cloud_off_rounded)
          else if (o['ticketNumber'] != null) FilledButton.icon(onPressed: () => _print(o), icon: const Icon(Symbols.print_rounded, size: 22), label: Text(tr('Réimprimer le ticket'))),
          if (o['status'] == 'served' && o['paymentMethod'] != 'unpaid' && o['payWaiting'] != true)
            _more([
              (Symbols.swap_horiz_rounded, o['paymentMethod'] == 'card' ? tr('Payée en espèces') : tr('Payée par carte'), () => _payment(Navigator.of(c), o)),
              if (_manager) (Symbols.money_off_rounded, tr('Parti sans payer'), () => _unpaid(Navigator.of(c), o)),
              if (_manager) (Symbols.undo_rounded, tr('Annuler la commande'), () => _cancel(Navigator.of(c), o)),
            ]),
        ],
        foot: () => const [],
      ),
    ),
  );

  /// Les gestes rares, sous un seul bouton.
  Widget _more(List<(IconData, String, VoidCallback)> items) => Center(
    child: MenuAnchor(
      menuChildren: [for (final (icon, label, onTap) in items) MenuItemButton(leadingIcon: Icon(icon, size: 20), onPressed: onTap, child: Text(label))],
      builder: (_, menu, _) => QuietButton(icon: Symbols.more_horiz_rounded, label: tr('Plus'), onTap: () => menu.isOpen ? menu.close() : menu.open()),
    ),
  );

  /// Les gestes d'une commande de la table.
  List<Widget> _actions(NavigatorState? sheet, BusyTable t, Json o) {
    if (o['waiting'] == true) return const [];
    final state = orderState(o);
    return switch (state) {
      OrderState.fresh => [
        FilledButton.icon(onPressed: _busy ? null : () => _validate(sheet, o), icon: const Icon(Symbols.check_rounded, size: 22), label: Text(tr('Valider la commande'))),
        OutlinedButton(onPressed: _busy ? null : () => _reject(sheet, o), child: Text(tr('Refuser'))),
        QuietButton(icon: Symbols.no_meals_rounded, label: tr('Article épuisé'), onTap: () => _validateLess(sheet, o)),
      ],
      OrderState.ready => [FilledButton(onPressed: _busy ? null : () => _deliver(sheet, o), child: Text(tr('Marquer servie')))],
      OrderState.preparing => [OutlinedButton(onPressed: _busy ? null : () => _deliver(sheet, o), child: Text(tr('Marquer servie')))],
      _ => const [],
    };
  }

  /// Les gestes de toute la table.
  List<Widget> _foot(NavigatorState? sheet, BusyTable t) {
    final unpaid = t.unpaid;
    final settled = t.orders.where((o) => o['paid'] == true && o['payWaiting'] != true).lastOrNull;
    final served = unpaid.isNotEmpty && unpaid.every((o) => orderState(o) == OrderState.served);
    // Une commande encore sur l'appareil se corrige une fois partie
    final last = t.waiting ? null : unpaid.lastOrNull;
    void pay() => _pay(sheet, t);
    return [
      if (t.waiting) Note(tr('Pas encore envoyée : prévenez la préparation. La commande part toute seule au retour d\'internet ; elle se corrige ensuite.'), mood: Mood.warn, icon: Symbols.cloud_off_rounded),
      if (unpaid.isNotEmpty) served ? FilledButton(onPressed: pay, child: Text(tr('Encaisser'))) : OutlinedButton(onPressed: pay, child: Text(tr('Encaisser'))),
      if (settled != null) OutlinedButton.icon(onPressed: () => _print(settled), icon: const Icon(Symbols.print_rounded, size: 22), label: Text(tr('Réimprimer le ticket'))),
      if (unpaid.isNotEmpty)
        QuietButton(
          icon: Symbols.add_rounded,
          label: (_drafts?.count(t.id) ?? 0) > 0 ? tr('Reprendre l\'ajout ({0})', [_drafts!.count(t.id)]) : tr('Ajouter un article'),
          onTap: () => _take({'id': t.id, 'name': t.name}, sheet: sheet, busy: true),
        ),
      if (t.lastRound.isNotEmpty && (_drafts?.count(t.id) ?? 0) == 0)
        QuietButton(
          icon: Symbols.replay_rounded,
          label: tr('Remettre la même chose'),
          onTap: () => _take({'id': t.id, 'name': t.name}, sheet: sheet, busy: true, again: t.lastRound),
        ),
      if (last != null)
        _more([
          (Symbols.print_rounded, tr('Imprimer le ticket'), () => _print(last)),
          (Symbols.group_rounded, tr('Nombre de clients'), () => _guests(sheet, t)),
          (Symbols.move_up_rounded, tr('Changer de table'), () => _move(sheet, t)),
          (Symbols.no_meals_rounded, tr('Retirer un article'), () => _removeDish(sheet, last)),
          if (_manager) (Symbols.money_off_rounded, tr('Parti sans payer'), () => _unpaid(sheet, last)),
          if (_manager) (Symbols.undo_rounded, tr('Annuler la commande'), () => _cancel(sheet, last)),
        ]),
    ];
  }

  Future<void> _openTables() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TablesScreen()));
    await _load();
  }

  Future<void> _assign() async {
    final data = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => TableServersScreen(data: _info!)));
    if (data == null || !mounted) return;
    showDone(context, tr('Tables affectées'));
    await _load();
  }

  // ---- Écran

  @override
  Widget build(BuildContext context) {
    final loaded = _orders != null && _info != null;
    final actions = [
      BandAction(icon: Symbols.add_rounded, label: tr('Nouvelle commande'), primary: true, onTap: loaded && _tables.isNotEmpty ? _new : null),
      BandAction(icon: Symbols.shopping_bag_rounded, label: tr('À emporter'), onTap: loaded ? _takeAway : null),
      BandAction(
        icon: _restaurant(context) ? Symbols.skillet_rounded : Symbols.local_cafe_rounded,
        label: trade['stations'],
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const KitchenScreen())).then((_) => _load()),
      ),
    ];
    if (!loaded) {
      return BandPage(
        title: tr('Commandes des tables'),
        actions: actions,
        onRefresh: _load,
        children: [if (_error == null) const PageSkeleton() else FailNote(tr('Les commandes ne se chargent pas.'), onRetry: _load)],
      );
    }
    final busy = _tablesBusy;
    final open = busy.where((b) => b.id == _table).firstOrNull ?? busy.firstOrNull;
    final list = _list(busy, open);
    final late = _error == null ? null : FailNote(tr('Les commandes ne se mettent plus à jour.'), onRetry: _load);
    if (!_side || open == null) return BandPage(title: tr('Commandes des tables'), actions: actions, onRefresh: _load, children: [?late, ...list]);
    return BandPage(
      title: tr('Commandes des tables'),
      actions: actions,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsetsDirectional.fromSTEB(Space.l, 20, 20, 40),
              children: [
                for (final (i, w) in [?late, ...list].indexed) ...[if (i > 0) const SizedBox(height: 18), w],
              ],
            ),
          ),
          SizedBox(
            width: 380 + Space.l,
            child: SingleChildScrollView(
              padding: const EdgeInsetsDirectional.fromSTEB(0, 20, Space.l, 40),
              child: Panel(
                padding: const EdgeInsets.all(20),
                children: [
                  Semantics(header: true, child: Text(open.name, style: Txt.mid)),
                  _TableDetail(key: ValueKey(open.id), table: open, actions: (o) => _actions(null, open, o), foot: () => _foot(null, open)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _head(String title, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Semantics(header: true, child: Text(title, style: Txt.h3)),
        ),
        ?trailing,
      ],
    ),
  );

  List<Widget> _list(List<BusyTable> busy, BusyTable? open) {
    final drafts = [
      for (final t in _tables)
        if ((_drafts?.count(t['id'] as int) ?? 0) > 0 && !busy.any((b) => b.id == t['id'])) t,
    ];
    final free = _free();
    final all = _all;
    final done = all.where((o) => orderState(o) == OrderState.done).toList();
    final dropped = all.where((o) => orderState(o) == OrderState.dropped).toList();
    final placed = _tables.any((t) => t['x'] != null);
    final cards = [
      for (final b in busy) _BusyCard(table: b, selected: _side && b == open, onTap: () => _open(b)),
      for (final t in drafts) _DraftCard(name: t['name'] as String, count: _drafts!.count(t['id'] as int), total: _drafts!.total(t['id'] as int), onTap: () => _take(t)),
    ];
    final away = _awaySection(all);
    if (_tables.isEmpty) {
      return [
        ?away,
        Blank(
          icon: Symbols.table_restaurant_rounded,
          title: tr('Aucune table'),
          text: _manager ? null : tr('Le gérant indique d\'abord le nombre de tables.'),
          action: _manager ? FilledButton(onPressed: _openTables, child: Text(tr('Ajouter les tables'))) : null,
        ),
      ];
    }
    final wide = MediaQuery.sizeOf(context).width >= Breakpoints.tablet;
    Widget plan() => RoomPlan(
      tables: placed ? _tables : _inRows(_tables),
      plans: placed ? plansIn(_info) : const [],
      landmarks: ((_info!['landmarks'] as List?) ?? const []).cast<Json>(),
      size: _info!['planSize'] as int? ?? 40,
      selected: _table,
      // Une table servie n'est jamais montrée comme libre
      tint: (t) => busy.any((b) => b.id == t['id']) && (t['pendingOrders'] as int? ?? 0) == 0 ? roomTint(RoomState.seated) : _tint(t),
      note: (t) => (t['reservation'] as Json?)?['at'] as String?,
      guest: (t) => (name: (t['reservation'] as Json?)?['name'] as String?, people: (t['reservation'] as Json?)?['partySize'] as int?),
      badge: (t) => t['pendingOrders'] as int? ?? 0,
      describe: (t) => [
        if (busy.any((b) => b.id == t['id'])) tr('occupée'),
        if ((t['pendingOrders'] as int? ?? 0) > 0) tr('{0} commande(s) en attente', [t['pendingOrders']]),
        if (t['reservation'] case final Json b) tr('réservée à {0} pour {1}', [b['at'], b['name']]),
      ].join(', '),
      onTap: (t) {
        final b = busy.where((b) => b.id == t['id']).firstOrNull;
        b == null ? _take(t) : _open(b);
      },
    );
    return [
      if (wide)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _head(tr('Plan de salle')),
            plan(),
            const SizedBox(height: 10),
            RoomLegend([
              (roomTint(RoomState.free), tr('Libre')),
              (roomTint(RoomState.booked), tr('Réservée')),
              (roomTint(RoomState.pending), tr('À valider')),
              (roomTint(RoomState.seated), tr('Tables en cours')),
            ]),
          ],
        ),
      GuideTarget(
        'orders.pending',
        child: cards.isEmpty
            ? Blank(icon: Symbols.table_restaurant_rounded, title: tr('Aucune commande en cours'))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (busy.isNotEmpty) _head(tr('Tables en cours'), trailing: Text('${busy.length}', style: Txt.muted)),
                  _Pairs(children: cards),
                ],
              ),
      ),
      ?away,
      GuideTarget(
        'orders.plan',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _head(tr('Tables libres')),
            if (free.isEmpty) Text(tr('Toutes les tables sont occupées'), style: Txt.muted) else _FreeTables(tables: free, onTap: _take),
          ],
        ),
      ),
      if (done.isNotEmpty) _ended(tr('Encaissées aujourd\'hui'), done),
      if (dropped.isNotEmpty) Fold(title: tr('Refusées, annulées, impayées ({0})', [dropped.length]), builder: (_) => _ended(null, dropped)),
      if (!wide) Fold(title: tr('Plan de salle'), builder: (_) => plan()),
      if (_manager)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Wrap(
            children: [
              QuietButton(icon: Symbols.room_service_rounded, label: tr('Affecter les serveurs'), onTap: _assign),
              QuietButton(icon: Symbols.qr_code_2_rounded, label: tr('Tables et QR codes'), onTap: _openTables),
            ],
          ),
        ),
    ];
  }

  /// Salle pas encore dessinée : les tables se rangent toutes seules, six par ligne.
  static List<Json> _inRows(List<Json> tables) => [
    for (final (i, t) in tables.indexed) {...t, 'x': (i % 6) * 1.25, 'y': (i ~/ 6) * 1.1, 'seats': t['seats'] ?? 4},
  ];

  /// Commande en attente, puis client installé ou attendu sous 30 minutes, puis réservée plus tard
  RoomTint _tint(Json t) {
    final booking = t['reservation'] as Json?;
    if ((t['pendingOrders'] as int? ?? 0) > 0) return roomTint(RoomState.pending);
    if (booking == null) return roomTint(RoomState.free);
    return roomTint(booking['now'] == true ? RoomState.seated : RoomState.booked);
  }

  Widget _ended(String? title, List<Json> orders) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (title != null) _head(title),
      Panel(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 8),
        children: [
          Lines(
            children: [
              for (final o in orders)
                Line(
                  title: orderName(o),
                  sub: [
                    if (orderState(o) == OrderState.done) payLabel(o['paymentMethod'] as String?) else trServer(o['paymentMethod'] == 'unpaid' ? tr('Impayée') : o['statusLabel'] as String?),
                    if (o['payWaiting'] == true) tr('à envoyer') else if (o['ticketNumber'] != null) tr('Ticket {0}', [o['ticketNumber']]),
                    if (o['reason'] != null) trServer(o['reason'] as String?),
                  ].join(' · '),
                  value: dt(o['total'] as int),
                  onTap: () => _openDone(o),
                ),
            ],
          ),
        ],
      ),
    ],
  );
}

bool _restaurant(BuildContext context) => SessionScope.of(context).me?.businessType == 'restaurant';

/// Une colonne sur téléphone, deux dès 600 px.
class _Pairs extends StatelessWidget {
  const _Pairs({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final n = MediaQuery.sizeOf(context).width >= 600 ? 2 : 1;
    return Column(
      children: [
        for (var i = 0; i < children.length; i += n)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var k = i; k < i + n; k++) ...[if (k > i) const SizedBox(width: 8), Expanded(child: k < children.length ? children[k] : const SizedBox.shrink())],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _BusyCard extends StatelessWidget {
  const _BusyCard({required this.table, required this.selected, required this.onTap});

  final BusyTable table;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      button: true,
      selected: selected,
      label: table.name,
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.card),
          side: BorderSide(color: selected ? p.primary : p.border, width: selected ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).width >= 1180 ? 92 : 72),
            padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 14, 10),
            child: Row(
              children: [
                TableChip(table.name, state: table.state, size: 50),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(table.waiting ? tr('À envoyer') : stateWords(table.state).$1, style: Txt.strong),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: waited(table.minutes),
                              style: TextStyle(color: p.ink, fontWeight: FontWeight.w600),
                            ),
                            if (table.paid) TextSpan(text: ' · ${tr('Payée')}'),
                            TextSpan(text: ' · ${dt(table.total)}'),
                            if (table.server != null) TextSpan(text: ' · ${shortServer(table.server!)}'),
                          ],
                        ),
                        style: Txt.muted,
                      ),
                    ],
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

/// Commande commencée, pas encore envoyée.
class _DraftCard extends StatelessWidget {
  const _DraftCard({required this.name, this.icon, required this.count, required this.total, required this.onTap});

  final String name;

  /// Sans table : une image au lieu du numéro
  final IconData? icon;
  final int count;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      button: true,
      label: name,
      child: CustomPaint(
        foregroundPainter: DashedBorder(p.borderStrong),
        child: Material(
          color: p.surface,
          borderRadius: BorderRadius.circular(Radii.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).width >= 1180 ? 92 : 72),
              padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 14, 10),
              child: Row(
                children: [
                  icon == null
                      ? TableChip(name, size: 50)
                      : Container(
                          width: 50,
                          height: 50,
                          decoration: BoxDecoration(color: p.primarySoft, borderRadius: BorderRadius.circular(10)),
                          child: Icon(icon, size: 27, color: p.isDark ? p.ink : p.primary),
                        ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Commande commencée'), style: Txt.strong),
                        Text('${articles(count)} · ${dt(total)}', style: Txt.muted),
                      ],
                    ),
                  ),
                  Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded, size: 22, color: p.inkSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Numéros des tables libres ; l'heure d'une réservation du jour est écrite dessous.
class _FreeTables extends StatelessWidget {
  const _FreeTables({required this.tables, required this.onTap});

  final List<Json> tables;
  final ValueChanged<Json> onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return LayoutBuilder(
      builder: (context, box) {
        final n = ((box.maxWidth + 8) / 64).floor().clamp(1, 20);
        final width = (box.maxWidth - 8 * (n - 1)) / n;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in tables)
              SizedBox(
                width: width - .01,
                child: Semantics(
                  button: true,
                  excludeSemantics: true,
                  label: [
                    tr('{0}, nouvelle commande', [t['name']]),
                    if (t['reservation'] != null) tr('réservée à {0} pour {1}', [(t['reservation'] as Json)['at'], (t['reservation'] as Json)['name']]),
                  ].join(', '),
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(44, 52),
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      foregroundColor: p.inkSecondary,
                      side: BorderSide(color: (t['reservation'] as Json?)?['now'] == true ? p.danger : p.borderStrong),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () => onTap(t),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${t['label'] ?? t['number']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Txt.strong.copyWith(fontSize: 17, color: p.inkSecondary),
                        ),
                        if (t['reservation'] != null)
                          Text(ltr('${(t['reservation'] as Json)['at']}'), style: Txt.muted.copyWith(height: 1.1, color: (t['reservation'] as Json)['now'] == true ? p.dangerInk : p.warningInk)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Une table : ses commandes, le total, et ce qu'on peut faire.
class _TableDetail extends StatelessWidget {
  const _TableDetail({super.key, required this.table, this.head, required this.actions, required this.foot});

  /// Client d'une commande sans table
  final Widget? head;

  final BusyTable table;
  final List<Widget> Function(Json order) actions;
  final List<Widget> Function() foot;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final many = table.orders.length > 1;
    List<Widget> stack(List<Widget> all) => [
      for (final (i, w) in all.indexed) ...[if (i > 0) const SizedBox(height: 8), w],
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, o) in table.orders.indexed) ...[
          if (i > 0) Divider(height: 28, color: p.border),
          _meta(o),
          if (head != null) ...[const SizedBox(height: 6), head!],
          const SizedBox(height: 10),
          Lines(children: [for (final l in (o['lines'] as List).cast<Json>()) DishRow(l, showReady: orderState(o) == OrderState.preparing)]),
          if (o['note'] != null) ...[const SizedBox(height: 8), Note('« ${o['note']} »', mood: Mood.warn, icon: Symbols.chat_rounded)],
          for (final a in ((o['adjustments'] as List?) ?? const []).cast<String>())
            Text(
              trServer(a),
              style: Txt.muted.copyWith(color: p.warningInk, fontWeight: FontWeight.w600),
            ),
          if (o['reason'] != null) Text(tr('Motif : {0}', [trServer(o['reason'] as String?)]), style: Txt.muted.copyWith(color: p.dangerInk)),
          if ((o['discount'] as int? ?? 0) > 0)
            Text(
              [
                tr('Remise partenaire {0}', [dt(-(o['discount'] as int))]),
                if (o['partnerBilled'] == true) tr('facturée au partenaire, rien à encaisser'),
              ].join(' · '),
              style: Txt.muted.copyWith(fontWeight: FontWeight.w600),
            ),
          if (many) ...[
            for (final w in actions(o)) ...[const SizedBox(height: 8), w],
          ],
        ],
        const SizedBox(height: 10),
        TotalRow(table.total, rule: true),
        if (table.guests case final n?)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(guestCount(n), style: Txt.muted),
          ),
        const SizedBox(height: 14),
        ...stack([if (!many) ...actions(table.orders.first), ...foot()]),
      ],
    );
  }

  Widget _meta(Json o) {
    final state = orderState(o);
    final ended = state.index >= OrderState.done.index;
    final (word, mood) = o['status'] != 'rejected' && state == OrderState.dropped
        ? (o['paymentMethod'] == 'unpaid' ? tr('Impayée') : trServer(o['statusLabel'] as String?), Mood.bad)
        : (o['waiting'] == true ? (tr('Gardée sur l\'appareil'), Mood.warn) : isAway(o) ? awayWords(o) : stateWords(state));
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tag(word, mood: mood),
        if (o['paid'] == true && !ended) Tag(tr('Payée'), mood: Mood.ok),
        Text(
          [
            ended ? clock(o['createdAt'] as String?) : tr('depuis {0}', [waited(minutesSince(o['createdAt']))]),
            if (ended && state == OrderState.done) payLabel(o['paymentMethod'] as String?),
            o['takenBy'] as String? ?? tr('commande du client'),
            if (o['server'] != null) tr('serveur : {0}', [o['server']]),
            if (o['ticketNumber'] != null) tr('Ticket {0}', [o['ticketNumber']]),
          ].join(' · '),
          style: Txt.muted,
        ),
      ],
    );
  }
}
