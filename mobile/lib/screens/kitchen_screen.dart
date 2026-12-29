import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'away_orders.dart';
import 'orders_screen.dart';
import 'checkout_sheet.dart';
import 'service_kit.dart';
import 'table_service.dart';

/// Écran de la préparation : un ticket par commande, la plus ancienne d'abord. Un appui sur une ligne la coche.
/// À laisser ouvert sur une tablette ; un son prévient à chaque nouvelle commande.
class KitchenScreen extends StatefulWidget {
  const KitchenScreen({super.key, this.full = false});

  /// Sans le menu, pour une tablette posée en cuisine
  final bool full;

  @override
  State<KitchenScreen> createState() => _KitchenScreenState();
}

class _KitchenScreenState extends State<KitchenScreen> {
  static const _refresh = Duration(seconds: 6);

  /// À partir de ce délai, le ticket passe en rouge
  static const _late = 20;

  List<Json>? _tickets;
  List<Json> _today = const [];
  Object? _error;
  Timer? _timer;

  /// '' : tout
  String _station = '';

  /// Les deux lieux ont déjà servi : le choix reste affiché
  bool _both = false;
  final _known = <String>{};

  /// Un ticket de caisse et une commande peuvent porter le même numéro
  static String _key(Json o) => '${o['till'] == true ? 'till' : 'order'}-${o['id']}';
  static String _path(Json o) => o['till'] == true ? '/api/till/tickets/${o['id']}' : '/api/orders/${o['id']}';
  bool _first = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _timer = Timer.periodic(_refresh, (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final api = SessionScope.api(context);
    try {
      final r = await Future.wait([
        api.get('/api/orders/kitchen', {'till': '1'}),
        api.get('/api/orders', {'status': 'today', 'away': '1'}),
      ]);
      if (!mounted) return;
      final list = (r[0] as List).cast<Json>();
      if (!_first && list.any((o) => !_known.contains(_key(o)))) {
        unawaited(SystemSound.play(SystemSoundType.alert));
        unawaited(HapticFeedback.heavyImpact());
      }
      _known.addAll(list.map(_key));
      _first = false;
      final places = {for (final o in list) ...(o['lines'] as List).cast<Json>().expand(_parts).map((l) => l['station'])};
      setState(() {
        _tickets = list;
        _today = (r[1] as List).cast<Json>();
        _error = null;
        _both = _both || places.length > 1;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Un menu préparé à plusieurs postes : une ligne par poste (places)
  static List<Json> _parts(Json l) => ((l['places'] as List?) ?? [l]).cast<Json>();

  List<Json> _mine(Json o) => [
    for (final l in (o['lines'] as List).cast<Json>())
      if (_station.isEmpty) l else ..._parts(l).where((x) => x['station'] == _station),
  ];

  Future<void> _post(Json o, String path, Json body, {String? done, VoidCallback? onUndo}) async {
    try {
      await SessionScope.api(context).post('${_path(o)}/$path', body);
      if (mounted && done != null) showDone(context, done, onUndo: onUndo);
    } catch (e) {
      if (mounted) showError(context, e);
    }
    await _load();
  }

  /// La coche se voit tout de suite ; le serveur suit.
  void _toggle(Json o, Json line) {
    final ready = line['ready'] != true;
    setState(() => line['ready'] = ready);
    unawaited(_post(o, 'ready', {'line': line['id'], if (_station.isNotEmpty) 'station': _station, 'ready': ready}));
  }

  void _allReady(Json o) {
    final station = _station;
    // Annuler ne décoche que ce que ce geste a coché
    final waiting = [
      for (final l in _mine(o))
        if (l['ready'] != true) l['id'] as int,
    ];
    unawaited(
      _post(
        o,
        'ready',
        {if (_station.isNotEmpty) 'station': _station},
        done: tr('{0} : prête', [orderName(o)]),
        onUndo: () async {
          for (final id in waiting) {
            await _post(o, 'ready', {'line': id, if (station.isNotEmpty) 'station': station, 'ready': false});
          }
        },
      ),
    );
  }

  void _served(Json o) => unawaited(_post(o, 'delivered', {}, done: isAway(o) ? tr('{0} : remise au client', [orderName(o)]) : tr('{0} : servie', [orderName(o)]), onUndo: () => _post(o, 'delivered', {'delivered': false})));

  void _back(Json o) => unawaited(_post(o, 'ready', {'ready': false}, done: tr('{0} : remise en préparation', [orderName(o)]), onUndo: () => _post(o, 'ready', {})));

  Future<void> _print(Json o) =>
      printPage(context, () => SessionScope.api(context).bytes('${_path(o)}/kitchen-ticket${_station.isEmpty ? '' : '?station=$_station'}'), 'preparation-${o['ticketNumber']}.html', tr('Bon de préparation'));

  Future<void> _orders([int? table]) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => OrdersScreen(table: table))).then((_) => _load());

  @override
  Widget build(BuildContext context) {
    final tickets = _tickets;
    final shown = [
      for (final o in tickets ?? const <Json>[])
        if (_mine(o).any((l) => _station.isEmpty || l['ready'] != true)) o,
    ];
    final ready = _today.where((o) => orderState(o) == OrderState.ready && o['departedAt'] == null).toList();
    final fresh = _today.where((o) => o['status'] == 'pending').toList();
    final restaurant = SessionScope.of(context).me?.businessType == 'restaurant';
    return BandPage(
      title: trade['stations'],
      maxWidth: 1600,
      actions: [
        BandAction(icon: Symbols.room_service_rounded, label: tr('Commandes des tables'), onTap: _orders),
        if (widget.full)
          BandAction(icon: Symbols.fullscreen_exit_rounded, label: tr('Quitter le plein écran'), onTap: () => Navigator.pop(context))
        else
          BandAction(
            icon: Symbols.fullscreen_rounded,
            label: tr('Plein écran'),
            onTap: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const KitchenScreen(full: true))),
          ),
      ],
      onRefresh: _load,
      children: [
        if (_error != null) FailNote(tickets == null ? tr('Les commandes ne se chargent pas.') : tr('La liste n\'est plus à jour.'), onRetry: _load),
        if (tickets == null && _error == null) const PageSkeleton(),
        if (tickets != null) ...[
          if (restaurant || _both)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Seg<String>(options: [('', tr('Tout')), ('kitchen', trade['kitchen']), ('bar', trade['bar'])], value: _station, onPick: (s) => setState(() => _station = s)),
              ),
            ),
          if (fresh.isNotEmpty)
            Note(
              '${fresh.length == 1 ? tr('1 commande à valider') : tr('{0} commandes à valider', [fresh.length])} · ${fresh.map((o) => o['table']).toSet().join(tr(', '))}',
              mood: Mood.warn,
              action: tr('Voir'),
              onAction: () => _orders(fresh.first['tableId'] as int),
            ),
          if (shown.isEmpty) Blank(icon: Symbols.task_alt_rounded, title: tr('Rien à préparer')) else _Columns(children: [for (final o in shown) _ticket(o)]),
          if (ready.isNotEmpty) _readyList(ready),
        ],
      ],
    );
  }

  Widget _ticket(Json o) {
    final p = Palette.current;
    // Demandée pour plus tard : l'attente compte à partir de cette heure
    final wanted = o['wantedAt'] as String?;
    final minutes = minutesSince(wanted ?? o['validatedAt']);
    final late = wanted == null ? minutes >= _late : isLate(o);
    final lines = _mine(o);
    final all = lines.every((l) => l['ready'] == true);
    final color = late ? p.dangerInk : p.ink;
    final button = all ? FilledButton.icon : OutlinedButton.icon;
    return Container(
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(Radii.card)),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: p.border),
        borderRadius: BorderRadius.circular(Radii.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(color: late ? p.danger : p.hero, child: const SizedBox(height: 5)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(orderName(o), style: Txt.mid.copyWith(fontSize: isAway(o) ? 23 : 28)),
                      ),
                    ),
                    Icon(Symbols.schedule_rounded, size: 24, color: color),
                    const SizedBox(width: 5),
                    Text(
                      wanted == null ? waited(minutes) : clock(wanted),
                      semanticsLabel: wanted != null ? (late ? tr('Pour {0}, en retard', [clock(wanted)]) : tr('Pour {0}', [clock(wanted)])) : (late ? tr('{0}, en retard', [waited(minutes)]) : null),
                      style: Txt.mid.copyWith(fontWeight: FontWeight.w600, color: color),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (o['paid'] == true && o['till'] != true) Tag(tr('Payée'), mood: Mood.ok),
                          Text([tr('Ticket {0}', [o['ticketNumber']]), if (o['takenBy'] != null) o['takenBy']].join(' · '), style: Txt.muted),
                        ],
                      ),
                    ),
                    IconButton(tooltip: tr('Imprimer le bon'), onPressed: () => _print(o), icon: Icon(Symbols.print_rounded, size: 22, color: p.inkSecondary)),
                  ],
                ),
                for (final l in lines) _line(o, l),
                if (o['note'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Note('« ${o['note']} »', mood: Mood.warn, icon: Symbols.chat_rounded)),
                for (final c in (o['changes'] as List).cast<String>()) Text(trServer(c), style: Txt.strong.copyWith(color: p.dangerInk)),
                const SizedBox(height: 10),
                button(
                  style: ButtonStyle(
                    minimumSize: const WidgetStatePropertyAll(Size.fromHeight(56)),
                    textStyle: WidgetStatePropertyAll(Txt.h2),
                  ),
                  onPressed: () => _allReady(o),
                  icon: const Icon(Symbols.done_all_rounded, size: 24),
                  label: Text(tr('Tout est prêt')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(Json o, Json l) {
    final p = Palette.current;
    final done = l['ready'] == true;
    final detail = l['detail'] as String? ?? '';
    final style = Txt.mid.copyWith(fontSize: 23, fontWeight: FontWeight.w500, color: done ? p.inkSecondary : null);
    return Semantics(
      button: true,
      checked: done,
      child: InkWell(
        onTap: () => _toggle(o, l),
        child: Container(
          constraints: const BoxConstraints(minHeight: 62),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: p.border)),
          ),
          child: Row(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 28),
                child: Text('${l['quantity']}', style: style.copyWith(fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l['label'] as String, style: style.copyWith(decoration: done ? TextDecoration.lineThrough : null)),
                    if (detail.isNotEmpty) Text(detail, style: Txt.h2.copyWith(color: p.warningInk)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? p.success : null,
                  border: Border.all(color: done ? p.success : p.borderStrong, width: 2),
                ),
                child: done ? const Icon(Symbols.check_rounded, size: 22, color: Colors.white) : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _readyList(List<Json> ready) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(header: true, child: Text(tr('Prêtes à servir'), style: Txt.h3)),
      const SizedBox(height: 8),
      Panel(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 8),
        children: [
          Lines(
            children: [
              for (final o in ready)
                Line(
                  title: orderName(o),
                  sub: linesText([
                    for (final l in (o['lines'] as List).cast<Json>())
                      if (l['station'] != 'none' || !isAway(o)) l,
                  ]),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Une livraison part avec un livreur, choisi dans les commandes
                      if (isDelivery(o))
                        OutlinedButton(onPressed: _orders, child: Text(tr('Voir')))
                      else
                        OutlinedButton(onPressed: () => _served(o), child: Text(isAway(o) ? tr('Remise') : tr('Servie'))),
                      IconButton(
                        tooltip: tr('{0} : remettre en préparation', [orderName(o)]),
                        onPressed: () => _back(o),
                        icon: const Icon(Symbols.undo_rounded, size: 22),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    ],
  );
}

/// Tickets côte à côte, 320 px au moins, chacun à sa hauteur.
class _Columns extends StatelessWidget {
  const _Columns({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final n = ((box.maxWidth + 14) / 334).floor().clamp(1, 6);
      return Column(
        children: [
          for (var i = 0; i < children.length; i += n)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var k = i; k < i + n; k++) ...[if (k > i) const SizedBox(width: 14), Expanded(child: k < children.length ? children[k] : const SizedBox.shrink())],
                ],
              ),
            ),
        ],
      );
    },
  );
}
