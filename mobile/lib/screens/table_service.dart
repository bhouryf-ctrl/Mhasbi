import 'dart:async';
import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/product_card.dart';
import '../ui/widgets.dart';
import 'dish_options.dart';
import 'checkout_sheet.dart';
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
    'served' => served || !paid || minutesSince(o['validatedAt']) > 120 ? OrderState.done : (_allReady(o) ? OrderState.ready : OrderState.preparing),
    _ => OrderState.dropped,
  };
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
  BusyTable(this.orders) {
    orders.sort((a, b) => orderState(a).index.compareTo(orderState(b).index));
  }

  final List<Json> orders;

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
  List<Json> get lines => [for (final o in orders) ...(o['lines'] as List).cast<Json>()];

  /// Tables en cours, la plus pressée puis la plus ancienne d'abord.
  static List<BusyTable> of(List<Json> orders) {
    final by = <int, List<Json>>{};
    for (final o in orders.where((o) => orderState(o).index < OrderState.done.index)) {
      by.putIfAbsent(o['tableId'] as int, () => []).add(o);
    }
    return by.values.map(BusyTable.new).toList()..sort((a, b) => a.state.index != b.state.index ? a.state.index.compareTo(b.state.index) : b.minutes.compareTo(a.minutes));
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
    final d = OrderDrafts(Draft(SessionScope.api(context).storage, 'order-draft:${me?.email ?? ''}'));
    final saved = await d._draft.read();
    if (saved != null && saved['day'] == isoDate(businessToday())) d._all = saved['tables'] as Json;
    return d;
  }

  Json? of(int table) => _all['$table'] as Json?;
  List<int> get tables => [for (final k in _all.keys) int.parse(k)];
  int count(int table) => ((of(table)?['lines'] as List?) ?? const []).cast<Json>().fold(0, (s, l) => s + (l['quantity'] as int));
  int total(int table) => of(table)?['total'] as int? ?? 0;

  void put(int table, List<DishLine> cart, String note) {
    if (cart.isEmpty) {
      _all.remove('$table');
    } else {
      _all['$table'] = {
        'note': note,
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

/// Le serveur prend la commande d'une table : validée aussitôt (ticket, vente, stock). Rend la commande envoyée.
/// [tables] : tables libres où elle peut changer de place ; vide pour ajouter à une table occupée.
Future<Json?> takeOrder(BuildContext context, {required Json table, required OrderDrafts drafts, List<Json> tables = const []}) {
  final add = tables.isEmpty;
  return openSheet<Json>(
    context,
    title: add ? table['name'] as String : tr('Nouvelle commande'),
    builder: (_) => _TakeOrder(table: table, tables: tables, drafts: drafts),
  );
}

class _TakeOrder extends StatefulWidget {
  const _TakeOrder({required this.table, required this.tables, required this.drafts});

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
  final _filter = MenuFilter();
  List<Json>? _articles;
  Object? _error;
  Object? _failed;
  bool _busy = false;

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
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await SessionScope.api(context).get('/api/orders/articles') as List;
      if (mounted) setState(() => (_articles = list.cast<Json>(), _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _change(VoidCallback f) {
    setState(f);
    widget.drafts.put(_table, _cart, _note.text.trim());
  }

  /// [ask] : ouvre les choix même sans option réglée, pour écrire une remarque.
  Future<void> _add(Json a, {bool ask = false}) async {
    if (a['unavailable'] == true) return showDone(context, tr('{0} est indisponible', [a['name']]));
    int? grams;
    if (a['soldByWeight'] == true) {
      grams = await askWeight(context, a);
      if (grams == null || !mounted) return;
    }
    final line = optionsOf(a).isEmpty && !ask ? DishLine(a, grams: grams) : await askOptions(context, a, grams: grams);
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
        widget.drafts.put(to, _cart, _note.text.trim());
      } else {
        _cart = OrderDrafts.cart(kept);
        _note.text = kept['note'] as String;
      }
      _table = to;
    });
  }

  Future<void> _send() async {
    setState(() => (_busy = true, _failed = null));
    final note = _note.text.trim();
    final sig = '$_table|${_cart.map((l) => '${l.key}x${l.quantity}').join(',')}|$note';
    if (_refFor != sig) {
      _ref = 'order-${DateTime.now().microsecondsSinceEpoch}';
      _refFor = sig;
    }
    try {
      final sent =
          await SessionScope.api(context).post('/api/orders', {
                'tableId': _table,
                'clientRef': _ref,
                'lines': [for (final l in _cart) l.body],
                if (note.isNotEmpty) 'note': note,
              })
              as Json;
      widget.drafts.put(_table, const [], '');
      if (mounted) Navigator.pop(context, sent);
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _failed = e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final articles = _articles;
    if (articles == null) return _error == null ? const SizedBox(height: 220, child: Center(child: CircularProgressIndicator())) : FailNote(tr('La carte ne se charge pas.'), onRetry: _load);
    if (articles.isEmpty) return Blank(icon: Symbols.menu_book_rounded, title: tr('Aucun article à vendre'), text: tr('Il faut un prix de vente.'));
    final view = MediaQuery.of(context);
    final total = _cart.fold<int>(0, (s, l) => s + l.amount);
    return SizedBox(
      height: (view.size.height * .88 - view.viewInsets.bottom - 110).clamp(260, 720).toDouble(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              children: [
                if (widget.tables.isNotEmpty) ...[
                  PickField<int>(label: tr('Table'), options: [for (final t in widget.tables) (t['id'] as int, t['name'] as String)], value: _table, onPick: _move),
                  const SizedBox(height: 14),
                ],
                MenuFinder(filter: _filter, articles: articles, onChanged: () => setState(() {})),
                const SizedBox(height: 6),
                Lines(children: [for (final a in _filter.pick(articles)) _row(a)]),
                const SizedBox(height: 14),
                Field(label: tr('Remarque pour toute la commande'), controller: _note, onChanged: (_) => widget.drafts.put(_table, _cart, _note.text.trim())),
                const SizedBox(height: 14),
              ],
            ),
          ),
          if (_failed != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Note('$_failed', mood: Mood.bad)),
          Container(
            padding: const EdgeInsets.only(top: 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: Palette.current.border)),
            ),
            child: Row(
              children: [
                Expanded(child: Text(dt(total), style: Txt.mid.copyWith(fontSize: 20))),
                if (_cart.isNotEmpty)
                  QuietButton(
                    label: tr('Effacer'),
                    onTap: () => _change(() {
                      _cart.clear();
                      _note.clear();
                    }),
                  ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _cart.isEmpty || _busy ? null : _send, child: Text(trade['sendOrder'])),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(Json a) {
    final lines = _cart.where((l) => l.articleId == a['id']).toList();
    final plain = lines.where((l) => l.detail.isEmpty).firstOrNull;
    final name = a['name'] as String;
    final out = a['unavailable'] == true;
    final weighed = a['soldByWeight'] == true;
    final options = optionsOf(a).isNotEmpty || weighed;
    final price = weighed ? tr('{0} le kilo', [dt(a['salePrice'] as int)]) : dt(a['salePrice'] as int);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  child: InkWell(
                    onTap: () => _add(a),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Greyed(
                        out: out,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name, style: Txt.strong.copyWith(height: 1.25)),
                            Text(optionsOf(a).isNotEmpty ? tr('{0} · avec options', [price]) : price, style: Txt.muted),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // Déjà dans la commande : on peut encore le retirer
              if (out && lines.isEmpty) Tag(tr('Indisponible')) else Stepper3(name: name, value: options ? lines.fold(0, (s, l) => s + l.quantity) : plain?.quantity ?? 0, onChanged: (by) => by > 0 ? _add(a) : _step(plain ?? lines.last, -1)),
            ],
          ),
          if (plain != null && !options && !out)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: QuietButton(icon: Symbols.edit_note_rounded, label: tr('Ajouter avec une remarque'), onTap: () => _add(a, ask: true)),
            ),
          // Une ligne par réglage : « Saignant, Frites »
          for (final l in lines)
            if (l.detail.isNotEmpty) ItemLine(name: l.detail, sub: dt(l.amount), count: l.quantity, onChanged: (by) => _step(l, by)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Encaisser une table
// ---------------------------------------------------------------------------------------------

/// Toute l'addition de la table d'un coup ; « Partager l'addition » ouvre les parts. true : réglée.
Future<bool> payTable(BuildContext context, BusyTable busy) async {
  final table = {'id': busy.id, 'name': busy.name};
  final order = busy.unpaid.lastOrNull;
  final api = SessionScope.api(context);
  final Json bill;
  try {
    bill = await api.get('/api/tables/${table['id']}/bill') as Json;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
  if (!context.mounted) return false;
  final total = bill['total'] as int;
  var split = false;
  final paid = await openPay(
    context,
    title: table['name'] as String,
    total: total,
    done: tr('Terminé'),
    onSplit: () => split = true,
    pay: (p) async {
      await api.post('/api/tables/${table['id']}/bill', {
        'payments': [
          {'method': p.method, 'amount': total},
        ],
      });
      final ticket = order?['ticketNumber'];
      return (
        label: [if (ticket != null) tr('Ticket {0}', [ticket]), table['name']].join(' · '),
        total: total,
        print: order == null || !context.mounted ? null : () => printPage(context, () => api.bytes('/api/orders/${order['id']}/ticket'), 'ticket-${ticket ?? order['id']}.html', tr('Ticket')),
      );
    },
  );
  if (split && context.mounted) return await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => TableBillScreen(table: table))) ?? false;
  return paid;
}

/// Addition de la table : tout ce qui a été commandé et pas encore réglé.
/// Un seul paiement, ou addition partagée (chacun sa part, avec son moyen de paiement).
class TableBillScreen extends StatefulWidget {
  const TableBillScreen({super.key, required this.table});

  final Json table;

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

  static const _methods = ['cash', 'card', 'd17'];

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
      final bill = await SessionScope.api(context).get('/api/tables/${widget.table['id']}/bill') as Json;
      if (!mounted) return;
      setState(() {
        _bill = bill;
        _error = null;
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

  int get _sum => _shares.fold(0, (s, x) => s + (parseDt(x.amount.text) ?? 0));

  Future<void> _pay() async {
    setState(() => _busy = true);
    try {
      await SessionScope.api(context).post('/api/tables/${widget.table['id']}/bill', {
        'payments': [
          for (final s in _shares) {'method': s.method, 'amount': parseDt(s.amount.text) ?? 0},
        ],
      });
      if (!mounted) return;
      showDone(context, tr('Addition réglée : {0}', [dt(_total)]));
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
                    value: dt(_total),
                    sub: gap == 0 ? (_shares.length == 1 ? tr('Un seul paiement') : tr('{0} parts', [_shares.length])) : (gap > 0 ? tr('Il manque {0}', [dt(gap)]) : tr('{0} en trop', [dt(-gap)])),
                    color: gap == 0 ? null : Palette.current.dangerInk,
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(onPressed: _busy || gap != 0 ? null : _pay, child: Text(tr('Encaisser'))),
              ],
            ),
      children: bill == null
          ? [if (_error == null) const PageSkeleton() else FailNote(tr('L\'addition ne se charge pas.'), onRetry: _load)]
          : empty
          ? [Blank(icon: Symbols.receipt_long_rounded, title: tr('Rien à régler'), text: tr('Cette table n\'a pas de commande en cours.'))]
          : [_statement(bill), _parts()],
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

  Widget _parts() => Panel(
    title: tr('Partager l\'addition'),
    children: [
      Choices<int>(options: [for (var n = 1; n <= 6; n++) (n, n == 1 ? tr('Un seul paiement') : tr('{0} personnes', [n]))], value: _shares.length, onPick: (n) => setState(() => _split(n))),
      for (final (i, s) in _shares.indexed)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Field(label: _shares.length == 1 ? tr('Montant') : tr('Part {0}', [i + 1]), controller: s.amount, unit: currency, decimal: true, error: moneyError(s.amount.text), onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            Seg<String>(options: [for (final m in _methods) (m, payLabel(m))], value: s.method, onPick: (m) => setState(() => s.method = m)),
          ],
        ),
    ],
  );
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
                    Flexible(child: Text(line['label'] as String, style: Txt.body)),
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
