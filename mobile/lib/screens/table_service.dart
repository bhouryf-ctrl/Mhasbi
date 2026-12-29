import 'dart:async';
import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/waiting_tables.dart';
import '../ui/band.dart';
import '../ui/paper.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'away_orders.dart';
import 'dish_options.dart';
import 'checkout_sheet.dart';
import 'menu_board.dart';
import 'preparation.dart';
import 'loyalty_card.dart';
import 'service_kit.dart';

// ---------------------------------------------------------------------------------------------
// Où en est une commande
// ---------------------------------------------------------------------------------------------

/// Dans l'ordre d'urgence : à valider, prête à servir, à encaisser, en préparation ; puis terminée ou refusée.
enum OrderState { fresh, ready, served, preparing, done, dropped }

OrderState orderState(Json o) {
  final served = o['servedAt'] != null;
  final paid = o['paid'] == true;
  return switch (o['status']) {
    'pending' => OrderState.fresh,
    'validated' => served ? OrderState.served : (_allReady(o) ? OrderState.ready : OrderState.preparing),
    'served' when o['paymentMethod'] == 'unpaid' => OrderState.dropped,
    // Payée d'avance : elle reste à préparer et à servir pendant deux heures, comme sur le serveur
    'served' => served || !paid || DateTime.now().difference(dueFrom(o)).inMinutes > 120 ? OrderState.done : (_allReady(o) ? OrderState.ready : OrderState.preparing),
    _ => OrderState.dropped,
  };
}

/// Heure où le client l'attend : celle qu'il a demandée si elle est plus tard que la commande.
DateTime dueFrom(Json o) {
  final from = DateTime.parse((o['validatedAt'] ?? o['createdAt']) as String), wanted = DateTime.tryParse(o['wantedAt'] as String? ?? '');
  return wanted != null && wanted.isAfter(from) ? wanted : from;
}

bool _allReady(Json o) => (o['lines'] as List).cast<Json>().every((l) => l['ready'] == true || l['station'] == 'none');

int minutesSince(Object? iso) {
  final d = iso == null ? null : DateTime.tryParse(iso as String);
  return d == null ? 0 : math.max(0, DateTime.now().difference(d).inMinutes);
}

(String, Mood) stateWords(OrderState s) => switch (s) {
  OrderState.fresh => (tr('À valider'), Mood.warn),
  OrderState.preparing => (tr('En préparation'), Mood.plain),
  OrderState.ready => (tr('Prête à servir'), Mood.ok),
  OrderState.served => (tr('À encaisser'), Mood.warn),
  OrderState.done => (tr('Encaissée'), Mood.ok),
  OrderState.dropped => (tr('Refusée'), Mood.bad),
};

/// Une table occupée : ses commandes en cours, la plus pressée d'abord.
class BusyTable {
  /// [guests] : clients de la tablée ; null : pas comptés
  BusyTable(this.orders, {this.guests}) {
    orders.sort((a, b) => orderState(a).index.compareTo(orderState(b).index));
  }

  final List<Json> orders;
  final int? guests;

  int get id => orders.first['tableId'] as int;
  String get name => orders.first['table'] as String;

  /// Serveur de la commande la plus récente qui en a un
  String? get server {
    final served = orders.where((o) => o['server'] != null).toList()..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
    return served.isEmpty ? null : served.first['server'] as String;
  }
  OrderState get state => orderState(orders.first);
  int get minutes => orders.map((o) => minutesSince(o['createdAt'])).reduce(math.max);

  /// Ce qui reste à payer ; tout ce qui a été payé quand rien ne reste
  int get total => orders.where((o) => paid || o['paid'] != true).fold(0, (s, o) => s + (o['total'] as int));

  /// Acceptées et pas encore réglées
  List<Json> get unpaid => orders.where((o) => o['status'] == 'validated').toList();
  bool get paid => orders.every((o) => o['paid'] == true);

  /// Une commande au moins est encore sur l'appareil, faute d'internet
  bool get waiting => orders.any((o) => o['waiting'] == true);
  List<Json> get lines => [for (final o in orders) ...(o['lines'] as List).cast<Json>()];

  /// Dernière commande envoyée de la table, à remettre pour une nouvelle tournée
  List<Json> get lastRound {
    final sent = unpaid.where((o) => o['waiting'] != true && o['id'] != null).toList()..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
    return sent.isEmpty ? const [] : (sent.first['lines'] as List).cast<Json>().where((l) => l['articleId'] != null).toList();
  }

  /// Le nombre est noté sur une commande de la tablée, peut-être déjà réglée : on le cherche dans toutes.
  static int? _guests(List<Json> table, List<Json> all) {
    final sitting = (table.where((o) => o['paid'] != true).firstOrNull ?? table.first)['sitting'];
    final sum = sitting == null ? 0 : all.where((o) => o['sitting'] == sitting).fold(0, (s, o) => s + (o['guests'] as int? ?? 0));
    final waiting = table.where((o) => o['waiting'] == true).fold(0, (s, o) => s + (o['guests'] as int? ?? 0));
    if (sum + waiting > 0) return sum + waiting;
    return null;
  }

  /// Tables en cours, la plus pressée puis la plus ancienne d'abord.
  static List<BusyTable> of(List<Json> orders) {
    final by = <int, List<Json>>{};
    for (final o in orders.where((o) => o['tableId'] != null && orderState(o).index < OrderState.done.index)) {
      by.putIfAbsent(o['tableId'] as int, () => []).add(o);
    }
    return [for (final list in by.values) BusyTable(list, guests: _guests(list, orders))]..sort((a, b) => a.state.index != b.state.index ? a.state.index.compareTo(b.state.index) : b.minutes.compareTo(a.minutes));
  }
}

/// « 2 Ojja, 1 Eau »
String linesText(List<Json> lines) => lines.map((l) => countedName('${l['quantity']}\u00a0${l['label']}')).join(tr(', '));

/// Numéro ou petit nom d'une table, dans une case.
class TableChip extends StatelessWidget {
  const TableChip(this.name, {super.key, this.state, this.size = 44});

  /// « Table 4 », « Terrasse »
  final String name;
  final OrderState? state;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final (back, ink) = switch (state) {
      OrderState.fresh => (p.accent, const Color(0xFF1F1B16)),
      OrderState.ready => (p.success, Colors.white),
      OrderState.served => (p.hero, Colors.white),
      _ => (p.primarySoft, p.isDark ? p.ink : p.primary),
    };
    final number = RegExp(r'\d+').firstMatch(name)?.group(0);
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(4),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(10)),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          number ?? name.characters.take(2).toString(),
          textScaler: TextScaler.noScaling,
          style: Txt.mid.copyWith(fontSize: size >= 50 ? 23 : 19, color: ink),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Prendre une commande
// ---------------------------------------------------------------------------------------------

/// Commandes commencées, gardées par table sur l'appareil : fermer ou recharger ne perd rien.
class OrderDrafts {
  OrderDrafts(this._draft);

  final Draft _draft;
  Json _all = {};

  static Future<OrderDrafts> load(BuildContext context) async {
    final me = SessionScope.of(context).me;
    final d = OrderDrafts(Draft(SessionScope.api(context).storage, 'order-draft:${me?.draftKey ?? ''}'));
    final saved = await d._draft.read();
    if (saved != null && saved['day'] == isoDate(businessToday())) d._all = saved['tables'] as Json;
    return d;
  }

  Json? of(int table) => _all['$table'] as Json?;
  List<int> get tables => [for (final k in _all.keys) int.parse(k)];

  /// Case de la commande sans table commencée
  static const away = 0;

  int count(int table) => ((of(table)?['lines'] as List?) ?? const []).cast<Json>().fold(0, (s, l) => s + (l['quantity'] as int));
  int total(int table) => of(table)?['total'] as int? ?? 0;
  int? guests(int table) => of(table)?['guests'] as int?;

  /// Commande sans table : le client déjà écrit
  Json client(int table) => of(table)?['client'] as Json? ?? const {};

  void put(int table, List<DishLine> cart, String note, {int? guests, Json? client}) {
    if (cart.isEmpty) {
      _all.remove('$table');
    } else {
      _all['$table'] = {
        'note': note,
        'guests': ?guests,
        'client': ?client,
        'total': cart.fold<int>(0, (s, l) => s + l.amount),
        'lines': [
          for (final l in cart) {'article': l.article, 'options': l.options, 'note': l.note, 'quantity': l.quantity, 'grams': ?l.grams},
        ],
      };
    }
    _draft.save(() => {'day': isoDate(businessToday()), 'tables': _all});
  }

  static List<DishLine> cart(Json? d) => [
    for (final l in ((d?['lines'] as List?) ?? const []).cast<Json>()) DishLine(l['article'] as Json, options: (l['options'] as List).cast<Json>(), note: l['note'] as String, quantity: l['quantity'] as int, grams: l['grams'] as int?),
  ];
}

/// Une table parmi [tables], en grandes cases ; null si on ferme la fenêtre. [drafts] signale les commandes commencées.
Future<int?> pickTable(BuildContext context, List<Json> tables, {int? current, OrderDrafts? drafts}) => openSheet<int>(
  context,
  title: tr('Quelle table ?'),
  builder: (c) => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      for (final t in tables)
        ChoiceChip(
          label: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 32),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text([t['name'], if ((drafts?.count(t['id'] as int) ?? 0) > 0) tr('commencée')].join(' · ')),
            ),
          ),
          selected: t['id'] == current,
          onSelected: (_) => Navigator.pop(c, t['id'] as int),
        ),
    ],
  ),
);

/// Nombre de clients d'une table ; 0 : ne pas compter ; null si on ferme la fenêtre.
Future<int?> askGuests(BuildContext context, {int? current}) {
  var many = (current ?? 0) > 12 ? current! : 13;
  return openSheet<int>(
    context,
    title: tr('Combien de clients ?'),
    builder: (c) => StatefulBuilder(
      builder: (c, set) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var n = 1; n <= 12; n++)
                ChoiceChip(
                  showCheckmark: false,
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 40, minHeight: 36),
                    child: Center(widthFactor: 1, heightFactor: 1, child: Text('$n', style: Txt.strong)),
                  ),
                  selected: n == current,
                  onSelected: (_) => Navigator.pop(c, n),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: Text(tr('Plus de 12'), style: Txt.body)),
              Stepper3(name: tr('Clients'), value: many, min: 13, onChanged: (by) => set(() => many = (many + by).clamp(13, 99))),
              const SizedBox(width: 10),
              OutlinedButton(onPressed: () => Navigator.pop(c, many), child: Text(tr('Choisir'))),
            ],
          ),
          if (current != null) Center(child: QuietButton(label: tr('Ne pas compter'), onTap: () => Navigator.pop(c, 0))),
        ],
      ),
    ),
  );
}

/// Le serveur prend la commande d'une table, sur le même écran que la caisse : validée aussitôt (ticket, vente, stock).
/// [again] : lignes d'une commande à remettre, relues sur le ticket avant l'envoi.
/// Rend la commande envoyée. [tables] : tables libres où elle peut changer de place ; vide pour ajouter à une table occupée.
Future<Json?> takeOrder(BuildContext context, {required Json table, required OrderDrafts drafts, List<Json> tables = const [], List<Json> again = const []}) => Navigator.of(
  context,
).push<Json>(MaterialPageRoute(builder: (_) => _TakeOrder(table: table, tables: tables, drafts: drafts, again: again)));

/// Commande à emporter ou à livrer : les articles, puis le client. Même écran, même envoi.
Future<Json?> takeAwayOrder(BuildContext context, OrderDrafts drafts) => takeOrder(context, table: {'id': OrderDrafts.away, 'name': tr('À emporter ou livraison')}, drafts: drafts);

class _TakeOrder extends StatefulWidget {
  const _TakeOrder({required this.table, required this.tables, required this.drafts, this.again = const []});

  final List<Json> again;

  final Json table;
  final List<Json> tables;
  final OrderDrafts drafts;

  @override
  State<_TakeOrder> createState() => _TakeOrderState();
}

class _TakeOrderState extends State<_TakeOrder> {
  late int _table = widget.table['id'] as int;
  late List<DishLine> _cart = OrderDrafts.cart(widget.drafts.of(_table));
  late final _note = TextEditingController(text: widget.drafts.of(_table)?['note'] as String? ?? '');
  List<Json>? _articles;
  Object? _error;
  bool _busy = false;

  /// Clients qui s'installent ; pour un ajout, ils se corrigent sur la table
  late int? _guests = widget.drafts.guests(_table);

  /// Sans table : le client se demande avant l'envoi
  bool get _away => _table == OrderDrafts.away;
  late Json _client = widget.drafts.client(_table);

  /// Référence de l'envoi : un second appui (réseau lent) ne fait pas une seconde commande
  String? _ref;
  String? _refFor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await SessionScope.api(context).get('/api/orders/articles') as List;
      if (!mounted) return;
      final first = _articles == null;
      setState(() => (_articles = list.cast<Json>(), _error = null));
      if (first && widget.again.isNotEmpty && _cart.isEmpty) _putAgain();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// « Remettre la même chose » : les mêmes articles, choix et remarques, au prix du moment. Ce qui manque est dit.
  void _putAgain() {
    final missing = <String>[];
    _change(() {
      for (final l in widget.again) {
        final a = _articles!.where((a) => a['id'] == l['articleId']).firstOrNull;
        if (a == null || a['unavailable'] == true || (a['soldByWeight'] == true && l['grams'] == null)) {
          missing.add(l['label'] as String);
        } else {
          addDish(_cart, DishLine(a, options: ((l['options'] as List?) ?? const []).cast<Json>(), note: l['note'] as String? ?? '', quantity: l['quantity'] as int, grams: l['grams'] as int?));
        }
      }
    });
    if (missing.isNotEmpty) showDone(context, tr('Pas remis, indisponible : {0}', [missing.join(', ')]));
    // Téléphone : le ticket s'ouvre aussitôt
    if (_cart.isNotEmpty && MediaQuery.sizeOf(context).width < 900) unawaited(_showCart());
  }

  void _keep() => widget.drafts.put(_table, _cart, _note.text.trim(), guests: _guests, client: _away ? _client : null);

  void _change(VoidCallback f) {
    setState(f);
    _keep();
  }

  Future<void> _add(Json a) async {
    if (a['unavailable'] == true) return showDone(context, tr('{0} est indisponible', [a['name']]));
    int? grams;
    if (a['soldByWeight'] == true) {
      grams = await askWeight(context, a);
      if (grams == null || !mounted) return;
    }
    final line = optionsOf(a).isEmpty ? DishLine(a, grams: grams) : await askOptions(context, a, grams: grams);
    if (line != null && mounted) _change(() => addDish(_cart, line));
  }

  void _step(DishLine l, int by) => _change(() {
    l.quantity += by;
    if (l.quantity <= 0) _cart.remove(l);
  });

  void _move(int? to) {
    if (to == null || to == _table) return;
    final kept = widget.drafts.of(to);
    setState(() {
      if (kept == null) {
        widget.drafts.put(_table, const [], '');
        widget.drafts.put(to, _cart, _note.text.trim(), guests: _guests);
      } else {
        _cart = OrderDrafts.cart(kept);
        _note.text = kept['note'] as String;
        _guests = kept['guests'] as int?;
      }
      _table = to;
    });
  }

  Future<void> _send() async {
    if (_away) {
      final client = await askAway(
        context,
        client: _client,
        total: _total,
        onChanged: (c) {
          _client = c;
          _keep();
        },
      );
      if (client == null || !mounted) return;
      _client = client;
    }
    setState(() => _busy = true);
    final note = _note.text.trim();
    final sig = '$_table|${_cart.map((l) => '${l.key}x${l.quantity}').join(',')}|$note|$_guests|$_client';
    if (_refFor != sig) {
      _ref = sendRef('order');
      _refFor = sig;
    }
    try {
      final local = _local(note);
      final sent = await SessionScope.api(context).postInOrder(
        _away ? '/api/orders/away' : '/api/orders',
        {
          if (_away) ..._client else 'tableId': _table,
          'clientRef': _ref,
          'lines': [for (final l in _cart) l.body],
          if (note.isNotEmpty) 'note': note,
          'guests': ?_guests,
        },
        // Envoyée plus tard, elle garde son heure et ses prix
        late: {'takenAt': DateTime.now().toUtc().toIso8601String()},
        label: tr('Commande {0} : {1}', [orderName(local), dt(local['total'] as int)]),
        group: _away ? awayGroup : tableGroup(_table),
        local: {'order': local},
      ) as Json?;
      widget.drafts.put(_table, const [], '');
      if (mounted) Navigator.pop(context, sent ?? {...local, 'waiting': true});
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(context, e);
      // Un article a pu manquer entre-temps : la carte se remet à jour
      unawaited(_load());
    }
  }

  /// La commande telle que la salle la voit tant qu'elle n'est pas partie.
  Json _local(String note) => {
    'clientRef': _ref,
    'status': 'validated',
    'tableId': _away ? null : _table,
    'table': _name,
    if (_away) ...{
      'away': _client['kind'],
      'customer': _client['name'],
      'phone': _client['phone'],
      'address': _client['address'],
      'wantedAt': _client['wantedAt'],
    },
    'note': note.isEmpty ? null : note,
    'lines': [
      for (final (i, l) in _cart.indexed)
        {'id': -1 - i, 'articleId': l.articleId, 'label': l.article['name'], 'quantity': l.quantity, 'unitPrice': l.unitPrice, 'amount': l.amount, 'detail': l.detail, 'ready': false},
      if (_fee > 0) {'id': -1 - _cart.length, 'articleId': null, 'label': tr('Frais de livraison'), 'quantity': 1, 'unitPrice': _fee, 'amount': _fee, 'detail': '', 'station': 'none', 'ready': false},
    ],
    'total': _total + _fee,
    'due': _total + _fee,
    'discount': 0,
    'guests': _guests,
    'createdAt': DateTime.now().toIso8601String(),
    'takenBy': SessionScope.of(context).me?.displayName,
    'paid': false,
  };

  int get _fee => _away ? _client['fee'] as int? ?? 0 : 0;
  int get _total => _cart.fold(0, (s, l) => s + l.amount);
  int get _count => _cart.fold(0, (s, l) => s + l.quantity);

  Map<int, int> get _counts {
    final counts = <int, int>{};
    for (final l in _cart) {
      counts[l.articleId] = (counts[l.articleId] ?? 0) + l.quantity;
    }
    return counts;
  }

  /// « Moins » sur la carte : la dernière ligne ajoutée de cet article.
  void _takeOff(Json a) {
    final l = _cart.where((l) => l.articleId == a['id']).lastOrNull;
    if (l != null) _step(l, -1);
  }

  void _empty() {
    final cart = [..._cart], note = _note.text;
    _change(() {
      _cart.clear();
      _note.clear();
    });
    showDone(
      context,
      tr('Commande vidée'),
      onUndo: () {
        if (!mounted) return;
        _change(() {
          _cart.addAll(cart);
          _note.text = note;
        });
      },
    );
  }

  /// Remarque d'une ligne (« sans oignon ») ; sur plusieurs portions, pour une seule ou pour toutes.
  Future<void> _remark(DishLine l) async {
    final c = TextEditingController(text: l.note);
    final picked = await openSheet<int>(
      context,
      title: l.article['name'] as String,
      builder: (sheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Field(label: tr('Remarque pour cet article (facultatif)'), controller: c, hint: tr('Exemple : sans oignon'), autofocus: true),
          const SizedBox(height: 14),
          if (l.quantity > 1) ...[
            OutlinedButton(onPressed: () => Navigator.pop(sheet, 1), child: Text(tr('Pour un seul'))),
            const SizedBox(height: 10),
          ],
          FilledButton(onPressed: () => Navigator.pop(sheet, l.quantity), child: Text(l.quantity > 1 ? tr('Pour les {0}', [l.quantity]) : tr('Enregistrer'))),
        ],
      ),
    );
    final note = c.text.trim();
    Future<void>.delayed(const Duration(seconds: 1), c.dispose);
    if (picked == null || !mounted || note == l.note) return;
    _change(() {
      final at = _cart.indexOf(l);
      l.quantity -= picked;
      if (l.quantity <= 0) _cart.remove(l);
      final line = DishLine(l.article, options: l.options, note: note, quantity: picked, grams: l.grams);
      final same = _cart.where((x) => x.key == line.key).firstOrNull;
      same == null ? _cart.insert(l.quantity > 0 ? at + 1 : at, line) : same.quantity += picked;
    });
  }

  String get _name => (widget.tables.where((t) => t['id'] == _table).firstOrNull ?? widget.table)['name'] as String;

  Future<void> _countGuests() async {
    final n = await askGuests(context, current: _guests);
    if (n != null && mounted) _change(() => _guests = n == 0 ? null : n);
  }

  Future<void> _changeTable() async => _move(await pickTable(context, widget.tables, current: _table, drafts: widget.drafts));

  @override
  Widget build(BuildContext context) {
    final list = _articles;
    final sub = widget.tables.isEmpty && !_away ? tr('Ajout à la commande') : tr('Nouvelle commande');
    final actions = [
      if (widget.tables.isNotEmpty) BandAction(icon: Symbols.group_rounded, label: _guests == null ? tr('Nombre de clients') : guestCount(_guests!), onTap: _busy ? null : _countGuests),
      if (widget.tables.length > 1) BandAction(icon: Symbols.swap_horiz_rounded, label: tr('Changer de table'), onTap: _busy ? null : _changeTable),
    ];
    if (list == null || list.isEmpty) {
      return BandPage(
        title: _name,
        sub: sub,
        actions: actions,
        onRefresh: _load,
        children: [
          if (list != null)
            Blank(icon: Symbols.menu_book_rounded, title: tr('Aucun article à vendre'), text: tr('Il faut un prix de vente.'))
          else if (_error == null)
            const PageSkeleton()
          else
            FailNote(tr('La carte ne se charge pas.'), onRetry: _load),
        ],
      );
    }
    final send = _count == 0 || _busy ? null : _send;
    return MenuBoard(
      title: _name,
      sub: sub,
      actions: actions,
      articles: list,
      counts: _counts,
      onRefresh: _load,
      onAdd: _add,
      onRemove: _takeOff,
      bar: Row(
        children: [
          Expanded(
            child: BarSum(value: dt(_total), sub: articles(_count), link: tr('Voir la commande'), onTap: _count == 0 ? null : _showCart),
          ),
          const SizedBox(width: 12),
          // Le ticket sort d'abord ; c'est lui qui part au bar ou en cuisine
          FilledButton(onPressed: send == null ? null : _showCart, child: Text(tr('Valider'))),
        ],
      ),
      aside: _aside(FilledButton(onPressed: send, child: Text(_passWords, textAlign: TextAlign.center))),
    );
  }

  /// Sans table, le client se demande d'abord.
  String get _passWords => _away ? tr('Continuer') : passLabel(cartStations(_cart, _articles ?? const []));

  /// Le ticket : ce qui part au bar, puis ce qui part en cuisine.
  Widget _order(void Function(FutureOr<void> Function()) act) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, (place, lines)) in byStation(_cart).indexed) ...[
        if (place != null)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 4 : 14, bottom: 2),
            child: Semantics(header: true, child: Text(place, style: Txt.strong.copyWith(color: Palette.current.isDark ? Palette.current.primary : Palette.blue))),
          ),
        Lines(children: _lines(lines, act)),
      ],
    ],
  );

  List<Widget> _lines(List<DishLine> lines, void Function(FutureOr<void> Function()) act) => [
    for (final l in lines)
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ItemLine(name: l.article['name'] as String, sub: [if (l.detail.isNotEmpty) l.detail, dt(l.amount)].join(' · '), count: l.quantity, onChanged: (by) => act(() => _step(l, by))),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: QuietButton(icon: Symbols.edit_note_rounded, label: l.note.isEmpty ? tr('Remarque') : tr('Modifier la remarque'), onTap: () => act(() => _remark(l))),
          ),
        ],
      ),
  ];

  Widget _orderNote() => Field(label: tr('Remarque pour toute la commande'), controller: _note, onChanged: (_) => _keep());

  /// Téléphone : le ticket à relire, avec le bouton qui le passe au bar ou en cuisine.
  Future<void> _showCart() async {
    final send = await openSheet<bool>(
      context,
      title: _name,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, set) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PaperTicket(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _order((f) async {
                      await f();
                      if (!sheet.mounted) return;
                      _count == 0 ? Navigator.pop(sheet) : set(() {});
                    }),
                    const SizedBox(height: 10),
                    const DashedRule(),
                    const SizedBox(height: 10),
                    TotalRow(_total),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton(onPressed: () => Navigator.pop(sheet, true), child: Text(_passWords, textAlign: TextAlign.center)),
            const SizedBox(height: 14),
            _orderNote(),
            Center(
              child: QuietButton(
                icon: Symbols.delete_rounded,
                label: tr('Vider la commande'),
                onTap: () {
                  Navigator.pop(sheet);
                  _empty();
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (send == true && mounted) await _send();
  }

  /// Grand écran : la commande reste à droite des articles.
  Widget _aside(Widget send) => PaperTicket(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(child: Text(_name, style: Txt.h2)),
                if (_count > 0) QuietButton(label: tr('Vider'), onTap: _empty),
              ],
            ),
          ),
          const DashedRule(),
          const SizedBox(height: 8),
          Expanded(
            child: _count == 0
                ? Text(tr('Touchez un article'), style: Txt.muted)
                : SingleChildScrollView(
                    // La barre de défilement ne couvre pas « plus »
                    padding: const EdgeInsetsDirectional.only(end: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _order((f) => f()),
                        const SizedBox(height: 14),
                        _orderNote(),
                      ],
                    ),
                  ),
          ),
          const SizedBox(height: 12),
          const DashedRule(),
          const SizedBox(height: 12),
          TotalRow(_total),
          const SizedBox(height: 12),
          send,
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------------------------
// Encaisser une table
// ---------------------------------------------------------------------------------------------

/// Addition du serveur ; sans internet, ou tant qu'une commande de la table attend, celle que l'appareil calcule sur [orders].
Future<Json> loadBill(Api api, Json table, List<Json> orders) async {
  final id = table['id'] as int;
  Json local() => localBill(id, table['name'] as String, orders);
  if (tableWaits(api.status.pending, id)) return local();
  try {
    return await api.fresh('/api/tables/$id/bill') as Json;
  } on ApiException catch (e) {
    if (!e.offline || orders.isEmpty) rethrow;
    return local();
  }
}

/// Règle toute l'addition affichée. null : gardé sur l'appareil, sans internet. [ref] : reçu deux fois, il n'encaisse qu'une fois.
Future<dynamic> sendBill(Api api, Json table, Json bill, List<Json> payments, String ref, {Json? loyalty}) {
  final paid = paidOrders(bill);
  return api.postInOrder(
    '/api/tables/${table['id']}/bill',
    {'payments': payments, ...paid, 'payRef': ref, 'loyalty': ?loyalty},
    label: tr('Addition {0} : {1}', [table['name'], dt(bill['total'] as int)]),
    group: tableGroup(table['id'] as int),
    local: {
      'paid': {...paid, 'method': payments.first['method']},
    },
  );
}

String _localBillText() => tr('Sans internet : cette addition compte les commandes vues sur cet appareil.');

/// Toute l'addition de la table d'un coup ; « Partager l'addition » ouvre les parts. true : réglée.
Future<bool> payTable(BuildContext context, BusyTable busy) async {
  final table = {'id': busy.id, 'name': busy.name};
  final order = busy.unpaid.lastOrNull;
  final api = SessionScope.api(context);
  final Json bill;
  try {
    bill = await loadBill(api, table, busy.orders);
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
  if (!context.mounted) return false;
  final total = bill['total'] as int;
  final ref = sendRef('pay');
  var split = false;
  final paid = await openPay(
    context,
    title: table['name'] as String,
    total: total,
    done: tr('Terminé'),
    note: bill['local'] == true ? _localBillText() : null,
    onSplit: () => split = true,
    offers: offersOf((bill['orders'] as List? ?? const []).cast<Json>()),
    pay: (p) async {
      final sent = await sendBill(api, table, bill, [
        {'method': p.method, 'amount': p.total},
      ], ref, loyalty: p.loyalty);
      if (sent == null) return (label: null, total: p.total, print: null);
      final ticket = order?['ticketNumber'];
      return (
        label: [if (ticket != null) tr('Ticket {0}', [ticket]), table['name']].join(' · '),
        total: p.total,
        print: order == null || !context.mounted ? null : () => printPage(context, () => api.bytes('/api/orders/${order['id']}/ticket'), 'ticket-${ticket ?? order['id']}.html', tr('Ticket')),
      );
    },
  );
  if (split && context.mounted) return await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => TableBillScreen(table: table, orders: busy.orders))) ?? false;
  return paid;
}

/// Addition de la table : tout ce qui a été commandé et pas encore réglé.
/// Un seul paiement, ou addition partagée (chacun sa part, avec son moyen de paiement).
class TableBillScreen extends StatefulWidget {
  const TableBillScreen({super.key, required this.table, this.orders = const []});

  final Json table;

  /// Commandes de la table déjà à l'écran : l'addition s'y calcule sans internet
  final List<Json> orders;

  @override
  State<TableBillScreen> createState() => _TableBillScreenState();
}

class _Share {
  _Share(this.method, int amount) : amount = TextEditingController(text: dtInput(amount));
  String method;
  final TextEditingController amount;
}

class _TableBillScreenState extends State<TableBillScreen> {
  Json? _bill;
  Object? _error;
  bool _busy = false;
  final List<_Share> _shares = [];

  /// Par plats : chacun paie ce qu'il a pris, l'un après l'autre
  bool _byDish = false;

  /// Plats choisis pour le client qui paie : ligne → quantité
  final Map<int, int> _picked = {};

  /// Un client a déjà payé sa part
  bool _some = false;

  static const _methods = ['cash', 'card', 'd17'];
  final _ref = sendRef('pay');
  bool get _offline => _bill?['local'] == true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final s in _shares) {
      s.amount.dispose();
    }
    super.dispose();
  }

  int get _total => _bill?['total'] as int? ?? 0;

  Future<void> _load() async {
    try {
      final bill = await loadBill(SessionScope.api(context), widget.table, widget.orders);
      if (!mounted) return;
      setState(() {
        _bill = bill;
        _error = null;
        _picked.clear();
        _split(1);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Partage à parts égales ; le reste (quelques millimes) va à la première part.
  void _split(int people) {
    for (final s in _shares) {
      s.amount.dispose();
    }
    _shares.clear();
    final each = _total ~/ people;
    for (var i = 0; i < people; i++) {
      _shares.add(_Share('cash', each + (i == 0 ? _total - each * people : 0)));
    }
  }

  List<Json> get _dishes => [for (final o in (_bill?['orders'] as List? ?? const []).cast<Json>()) ...(o['lines'] as List).cast<Json>()];
  int get _pickedTotal => _dishes.fold(0, (s, l) => s + (l['unitPrice'] as int) * (_picked[l['id']] ?? 0));

  /// Une remise partenaire porte sur toute la commande : elle ne se coupe pas par plats
  bool get _discounted => (_bill?['discount'] as int? ?? 0) > 0 || (_bill?['partnerBilled'] as int? ?? 0) > 0;

  void _pick(Json l, int by) => setState(() {
    final id = l['id'] as int;
    _picked[id] = ((_picked[id] ?? 0) + by).clamp(0, l['quantity'] as int);
  });

  /// Encaisse les plats choisis ; le reste demeure sur l'addition pour le client suivant.
  Future<void> _payDishes() async {
    final api = SessionScope.api(context);
    final amount = _pickedTotal, total = _total;
    final paid = await openPay(
      context,
      title: tr('Part du client'),
      total: amount,
      done: amount == total ? tr('Terminé') : tr('Client suivant'),
      // Sa visite compte ; un cadeau se prend sur l'addition entière
      offers: const [],
      pay: (p) async {
        final r = await api.post('/api/tables/${widget.table['id']}/bill/dishes', {
          'lines': [
            for (final MapEntry(:key, :value) in _picked.entries)
              if (value > 0) {'id': key, 'quantity': value},
          ],
          'payments': [
            {'method': p.method, 'amount': amount},
          ],
          'billTotal': total,
          'loyalty': ?p.loyalty,
        }) as Json;
        final orders = (r['paidOrders'] as List).cast<Json>();
        return (
          label: [for (final o in orders) tr('Ticket {0}', [o['ticketNumber']])].join(' · '),
          total: amount,
          print: () async {
            for (final o in orders) {
              if (mounted) await printPage(context, () => api.bytes('/api/orders/${o['id']}/ticket'), 'ticket-${o['ticketNumber']}.html', tr('Ticket'));
            }
          },
        );
      },
    );
    if (!mounted) return;
    if (paid && amount == total) return Navigator.pop(context, true);
    _some = _some || paid;
    // Payé, ou addition changée entre-temps : on repart de ce qui reste
    await _load();
  }

  int get _sum => _shares.fold(0, (s, x) => s + (parseDt(x.amount.text) ?? 0));

  Future<void> _pay() async {
    setState(() => _busy = true);
    try {
      final sent = await sendBill(SessionScope.api(context), widget.table, _bill!, [
        for (final s in _shares) {'method': s.method, 'amount': parseDt(s.amount.text) ?? 0},
      ], _ref);
      if (!mounted) return;
      showDone(context, sent == null ? tr('Addition réglée : {0}. Gardée sur l\'appareil, envoyée au retour du réseau.', [dt(_total)]) : tr('Addition réglée : {0}', [dt(_total)]));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bill = _bill;
    final gap = _total - _sum;
    final empty = bill != null && (bill['lines'] as List).isEmpty;
    return BandPage(
      title: tr('Addition · {0}', [widget.table['name']]),
      maxWidth: 760,
      bar: bill == null || empty
          ? null
          : Row(
              children: [
                Expanded(
                  child: BarSum(
                    value: dt(_byDish ? _pickedTotal : _total),
                    sub: _byDish ? tr('sur {0}', [dt(_total)]) : gap == 0 ? (_shares.length == 1 ? tr('Un seul paiement') : tr('{0} parts', [_shares.length])) : (gap > 0 ? tr('Il manque {0}', [dt(gap)]) : tr('{0} en trop', [dt(-gap)])),
                    color: _byDish || gap == 0 ? null : Palette.current.dangerInk,
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(onPressed: _byDish ? (_pickedTotal == 0 ? null : _payDishes) : (_busy || gap != 0 ? null : _pay), child: Text(tr('Encaisser'))),
              ],
            ),
      children: bill == null
          ? [if (_error == null) const PageSkeleton() else FailNote(tr('L\'addition ne se charge pas.'), onRetry: _load)]
          : empty
          ? [Blank(icon: Symbols.receipt_long_rounded, title: tr('Rien à régler'), text: tr('Cette table n\'a pas de commande en cours.'))]
          : [
              if (_offline) Note(_localBillText(), mood: Mood.warn, icon: Symbols.cloud_off_rounded),
              if (!_byDish) _statement(bill),
              Panel(
                title: tr('Partager l\'addition'),
                children: [
                  Seg<bool>(options: [(false, tr('Parts égales')), (true, tr('Par article'))], value: _byDish, onPick: (v) => setState(() => _byDish = v)),
                  ...(_byDish ? _byDishes() : _parts()),
                ],
              ),
            ],
    );
  }

  Widget _statement(Json bill) => Panel(
    children: [
      Lines(children: [for (final l in (bill['lines'] as List).cast<Json>()) DishRow(l)]),
      SumList([
        for (final (label, amount) in [(tr('Remise partenaire'), bill['discount'] as int? ?? 0), (tr('Facturé au partenaire'), bill['partnerBilled'] as int? ?? 0)])
          if (amount > 0) SumRow(label, dt(-amount)),
        SumRow(tr('Total'), dt(_total), total: true),
      ]),
    ],
  );

  List<Widget> _byDishes() {
    if (_offline) return [Note(tr('Le partage par article demande internet. Sans internet, partagez en parts égales ou changez les montants.'), mood: Mood.warn)];
    if (_discounted) return [Note(tr('Cette addition a une remise partenaire : partagez-la en parts égales.'), mood: Mood.warn)];
    final all = _dishes.every((l) => _picked[l['id']] == l['quantity']);
    return [
      Text(_some ? tr('Touchez ce que prend le client suivant.') : tr('Touchez ce que paie le premier client. Il peut partir avant les autres.'), style: Txt.muted),
      Lines(
        children: [
          for (final l in _dishes)
            InkWell(
              onTap: () => (_picked[l['id']] ?? 0) < (l['quantity'] as int) ? _pick(l, 1) : null,
              child: ItemLine(
                name: l['label'] as String,
                sub: [if ((l['detail'] as String? ?? '').isNotEmpty) l['detail'], dt(l['unitPrice'] as int), tr('{0} à payer', [l['quantity']])].join(' · '),
                count: _picked[l['id']] ?? 0,
                onChanged: (by) => _pick(l, by),
              ),
            ),
        ],
      ),
      Center(
        child: QuietButton(
          label: all ? tr('Ne rien choisir') : tr('Choisir tout le reste'),
          onTap: () => setState(() {
            for (final l in _dishes) {
              _picked[l['id'] as int] = all ? 0 : l['quantity'] as int;
            }
          }),
        ),
      ),
    ];
  }

  List<Widget> _parts() => [
      Choices<int>(options: [for (var n = 1; n <= (_bill?['guests'] as int? ?? 6).clamp(6, 20); n++) (n, n == 1 ? tr('Un seul paiement') : tr('{0} personnes', [n]))], value: _shares.length, onPick: (n) => setState(() => _split(n))),
      for (final (i, s) in _shares.indexed)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Field(label: _shares.length == 1 ? tr('Montant') : tr('Part {0}', [i + 1]), controller: s.amount, unit: currency, decimal: true, error: moneyError(s.amount.text), onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            Seg<String>(options: [for (final m in _methods) (m, payLabel(m))], value: s.method, onPick: (m) => setState(() => s.method = m)),
          ],
        ),
    ];
}

/// Quantité, plat, choix et remarque, montant.
class DishRow extends StatelessWidget {
  const DishRow(this.line, {super.key, this.showReady = false});

  final Json line;
  final bool showReady;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final detail = line['detail'] as String? ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 36),
            child: Text('${line['quantity']}', style: Txt.strong),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(child: Text(trServer(line['label'] as String), style: Txt.body)),
                    if (showReady && line['ready'] == true)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 6),
                        child: Icon(Symbols.check_rounded, size: 18, color: p.successInk, semanticLabel: tr('prêt')),
                      ),
                  ],
                ),
                if (detail.isNotEmpty) Text(detail, style: Txt.muted.copyWith(color: p.warningInk, fontWeight: FontWeight.w600)),
                // Commande à valider : l'article a manqué depuis son envoi
                if (line['unavailable'] == true) Padding(padding: const EdgeInsets.only(top: 2), child: Tag(tr('Indisponible'), mood: Mood.warn)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(dt(line['amount'] as int), style: Txt.body),
        ],
      ),
    );
  }
}
