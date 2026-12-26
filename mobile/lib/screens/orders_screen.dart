import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/pending_orders.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'kitchen_screen.dart';
import 'checkout_sheet.dart';
import 'service_kit.dart';
import 'table_service.dart';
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

  @override
  void initState() {
    super.initState();
    _table = widget.table;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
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
      setState(() => (_orders = orders, _info = results[1] as Json, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  bool get _manager => SessionScope.of(context).me?.canManage ?? false;

  /// Détail à côté de la liste, seulement s'il y a la place
  bool get _side => MediaQuery.sizeOf(context).width >= 1180;
  List<Json> get _tables => ((_info?['tables'] as List?) ?? const []).cast<Json>();
  List<BusyTable> get _tablesBusy => BusyTable.of(_orders ?? const []);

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

  Future<void> _validate(NavigatorState? sheet, Json o, [Json body = const {}]) =>
      _act(sheet, '/api/orders/${o['id']}/validate', body, tr('{0} : envoyée en préparation', [o['table']]), onUndo: _undoSent(o['id'] as int));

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
    tr('{0} : servie', [o['table']]),
    onUndo: () => _act(null, '/api/orders/${o['id']}/delivered', {'delivered': false}, tr('{0} : pas encore servie', [o['table']])),
  );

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
                    title: '${l['quantity']} ${l['label']}',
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
  Future<void> _take(Json table, {NavigatorState? sheet, bool busy = false}) async {
    final drafts = _drafts;
    if (drafts == null) return;
    if (sheet?.mounted ?? false) sheet!.pop();
    final free = {for (final t in _free(withDrafts: true)) t['id']: t};
    final sent = await takeOrder(context, table: table, drafts: drafts, tables: busy ? const [] : free.values.toList());
    if (!mounted) return;
    setState(() {});
    if (sent == null) return;
    _table = sent['tableId'] as int;
    showDone(context, tr('{0} : commande envoyée', [sent['table']]), onUndo: _undoSent(sent['id'] as int));
    await showStockWarnings(context, sent['stockWarnings']);
    await _load();
  }

  void _new() {
    final free = _free();
    if (free.isEmpty) return showDone(context, tr('Toutes les tables sont occupées'));
    unawaited(_take(free.first));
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
      title: o['table'] as String,
      builder: (c) => _TableDetail(
        table: BusyTable([o]),
        actions: (_) => [
          if (o['ticketNumber'] != null) FilledButton.icon(onPressed: () => _print(o), icon: const Icon(Symbols.print_rounded, size: 22), label: Text(tr('Réimprimer le ticket'))),
          if (o['status'] == 'served' && o['paymentMethod'] != 'unpaid')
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
    final settled = t.orders.where((o) => o['paid'] == true).lastOrNull;
    final served = unpaid.isNotEmpty && unpaid.every((o) => orderState(o) == OrderState.served);
    final last = unpaid.lastOrNull;
    void pay() => _pay(sheet, t);
    return [
      if (unpaid.isNotEmpty) served ? FilledButton(onPressed: pay, child: Text(tr('Encaisser'))) : OutlinedButton(onPressed: pay, child: Text(tr('Encaisser'))),
      if (settled != null) OutlinedButton.icon(onPressed: () => _print(settled), icon: const Icon(Symbols.print_rounded, size: 22), label: Text(tr('Réimprimer le ticket'))),
      if (unpaid.isNotEmpty)
        QuietButton(
          icon: Symbols.add_rounded,
          label: (_drafts?.count(t.id) ?? 0) > 0 ? tr('Reprendre l\'ajout ({0})', [_drafts!.count(t.id)]) : tr('Ajouter un article'),
          onTap: () => _take({'id': t.id, 'name': t.name}, sheet: sheet, busy: true),
        ),
      if (last != null)
        _more([
          (Symbols.print_rounded, tr('Imprimer le ticket'), () => _print(last)),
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

  // ---- Écran

  @override
  Widget build(BuildContext context) {
    final loaded = _orders != null && _info != null;
    final actions = [
      BandAction(icon: Symbols.add_rounded, label: tr('Nouvelle commande'), primary: true, onTap: loaded && _tables.isNotEmpty ? _new : null),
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
    final done = _orders!.where((o) => orderState(o) == OrderState.done).toList();
    final dropped = _orders!.where((o) => orderState(o) == OrderState.dropped).toList();
    final placed = _tables.any((t) => t['x'] != null);
    final cards = [
      for (final b in busy) _BusyCard(table: b, selected: _side && b == open, onTap: () => _open(b)),
      for (final t in drafts) _DraftCard(name: t['name'] as String, count: _drafts!.count(t['id'] as int), total: _drafts!.total(t['id'] as int), onTap: () => _take(t)),
    ];
    if (_tables.isEmpty) {
      return [
        Blank(
          icon: Symbols.table_restaurant_rounded,
          title: tr('Aucune table'),
          text: _manager ? null : tr('Le gérant indique d\'abord le nombre de tables.'),
          action: _manager ? FilledButton(onPressed: _openTables, child: Text(tr('Ajouter les tables'))) : null,
        ),
      ];
    }
    return [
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
      if (placed)
        Fold(
          title: tr('Plan de salle'),
          builder: (_) => FloorPlan(
            tables: _tables,
            size: _info!['planSize'] as int? ?? 40,
            selectedId: _table,
            onTap: (t) {
              final b = busy.where((b) => b.id == t['id']).firstOrNull;
              b == null ? _take(t) : _open(b);
            },
          ),
        ),
      if (_manager)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: QuietButton(icon: Symbols.qr_code_2_rounded, label: tr('Tables et QR codes'), onTap: _openTables),
        ),
    ];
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
                  title: o['table'] as String,
                  sub: [
                    if (orderState(o) == OrderState.done) payLabel(o['paymentMethod'] as String?) else trServer(o['paymentMethod'] == 'unpaid' ? tr('Impayée') : o['statusLabel'] as String?),
                    if (o['ticketNumber'] != null) tr('Ticket {0}', [o['ticketNumber']]),
                    if (o['reason'] != null) o['reason'],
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
                      Text(stateWords(table.state).$1, style: Txt.strong),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: waited(table.minutes),
                              style: TextStyle(color: p.ink, fontWeight: FontWeight.w600),
                            ),
                            if (table.paid) TextSpan(text: ' · ${tr('Payée')}'),
                            TextSpan(text: ' · ${dt(table.total)}'),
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
  const _DraftCard({required this.name, required this.count, required this.total, required this.onTap});

  final String name;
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
                  TableChip(name, size: 50),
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
  const _TableDetail({super.key, required this.table, required this.actions, required this.foot});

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
          const SizedBox(height: 10),
          Lines(children: [for (final l in (o['lines'] as List).cast<Json>()) DishRow(l, showReady: orderState(o) == OrderState.preparing)]),
          if (o['note'] != null) ...[const SizedBox(height: 8), Note('« ${o['note']} »', mood: Mood.warn, icon: Symbols.chat_rounded)],
          for (final a in ((o['adjustments'] as List?) ?? const []).cast<String>())
            Text(
              trServer(a),
              style: Txt.muted.copyWith(color: p.warningInk, fontWeight: FontWeight.w600),
            ),
          if (o['reason'] != null) Text(tr('Motif : {0}', [o['reason']]), style: Txt.muted.copyWith(color: p.dangerInk)),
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
        : stateWords(state);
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
            if (o['ticketNumber'] != null) tr('Ticket {0}', [o['ticketNumber']]),
          ].join(' · '),
          style: Txt.muted,
        ),
      ],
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
