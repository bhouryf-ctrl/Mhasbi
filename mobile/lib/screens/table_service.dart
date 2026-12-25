import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/widgets.dart';
import 'dish_options.dart';

/// Restaurant : le serveur prend la commande pour une table (validée aussitôt : ticket, vente, stock).
class TakeOrderScreen extends StatefulWidget {
  const TakeOrderScreen({super.key, required this.table});

  final Json table;

  @override
  State<TakeOrderScreen> createState() => _TakeOrderScreenState();
}

class _TakeOrderScreenState extends State<TakeOrderScreen> {
  List<Json>? _articles;
  Object? _error;
  final _cart = <DishLine>[];

  /// Référence de l'envoi : un second appui (réseau lent) ne fait pas une seconde commande
  String? _ref;
  String? _refFor;
  final _note = TextEditingController();
  bool _busy = false;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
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

  int get _total => _cart.fold(0, (s, l) => s + l.amount);

  /// Article sans option : un de plus. Avec options : on les choisit d'abord.
  Future<void> _add(Json a) async {
    if (optionsOf(a).isEmpty) {
      setState(() => addDish(_cart, DishLine(a)));
      return;
    }
    final line = await askOptions(context, a);
    if (line != null && mounted) setState(() => addDish(_cart, line));
  }

  /// Remarque pour un seul plat (« sans oignon »), même sans option réglée
  Future<void> _withNote(Json a) async {
    final line = await askOptions(context, a);
    if (line != null && mounted) setState(() => addDish(_cart, line));
  }

  void _less(DishLine l) => setState(() => l.quantity > 1 ? l.quantity-- : _cart.remove(l));

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      final sig = '${widget.table['id']}|${_cart.map((l) => '${l.key}x${l.quantity}').join(',')}|${_note.text.trim()}';
      if (_refFor != sig) {
        _ref = 'order-${DateTime.now().microsecondsSinceEpoch}';
        _refFor = sig;
      }
      final result = await SessionScope.api(context).post('/api/orders', {
        'tableId': widget.table['id'],
        'clientRef': _ref,
        'lines': [for (final l in _cart) l.body],
        if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
      }) as Json;
      if (!mounted) return;
      showDone(context, '${trade['orderSent']} · ${tr('ticket n° {0}', [result['ticketNumber']])}');
      await showStockWarnings(context, result['stockWarnings']);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final articles = _articles;
    return Scaffold(
      appBar: PageBar(title: Text(tr('Commande · {0}', [widget.table['name']]))),
      body: articles == null
          ? (_error == null
                ? const PageSkeleton()
                : Center(
                    child: EmptyState(title: tr('Articles indisponibles'), message: '$_error', art: EmptyArt.cup, action: tr('Réessayer'), onAction: _load),
                  ))
          : _body(articles),
      bottomNavigationBar: _cart.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Space.m),
                child: FilledButton.icon(onPressed: _busy ? null : _send, icon: const Icon(Symbols.send_rounded, size: 18), label: Text('${trade['sendOrder']} · ${dt(_total)}')),
              ),
            ),
    );
  }

  Widget _body(List<Json> articles) {
    if (articles.isEmpty) {
      return Center(
        child: EmptyState(title: tr('Aucun article à vendre'), message: tr('Mettez un prix de vente à vos articles.'), art: EmptyArt.cup),
      );
    }
    final q = _search.toLowerCase();
    final shown = articles.where((a) => q.isEmpty || (a['name'] as String).toLowerCase().contains(q)).toList();
    final groups = <String, List<Json>>{};
    for (final a in shown) {
      groups.putIfAbsent((a['category'] as String?) ?? tr('Autres'), () => []).add(a);
    }
    return ListView(
      padding: const EdgeInsets.all(Space.m),
      children: [
        TextField(
          decoration: InputDecoration(prefixIcon: const Icon(Symbols.search_rounded), hintText: trade['searchItem']),
          onChanged: (v) => setState(() => _search = v),
        ),
        const SizedBox(height: Space.s),
        for (final g in groups.entries) ...[SectionTitle(g.key), for (final a in g.value) _line(a)],
        const SizedBox(height: Space.m),
        TextField(
          controller: _note,
          maxLength: 200,
          decoration: InputDecoration(labelText: tr('Remarque pour toute la commande')),
        ),
      ],
    );
  }

  Widget _line(Json a) {
    final lines = _cart.where((l) => l.articleId == a['id']).toList();
    final plain = lines.where((l) => l.detail.isEmpty).firstOrNull;
    return Column(
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(a['name'] as String),
          subtitle: Text(optionsOf(a).isEmpty ? dt(a['salePrice'] as int) : tr('{0} · avec options', [dt(a['salePrice'] as int)])),
          onTap: () => _add(a),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (optionsOf(a).isEmpty) IconButton(tooltip: tr('Ajouter avec une remarque'), onPressed: () => _withNote(a), icon: const Icon(Symbols.edit_note_rounded)),
              if (plain != null) IconButton(tooltip: tr('Un de moins'), onPressed: () => _less(plain), icon: const Icon(Symbols.remove_circle_rounded)),
              if (plain != null) Text(ltr('${plain.quantity}'), style: TypeScale.h2),
              IconButton(tooltip: tr('Un de plus'), onPressed: () => _add(a), icon: const Icon(Symbols.add_circle_rounded)),
            ],
          ),
        ),
        // Une ligne par réglage : « 2 × Saignant, Frites »
        for (final l in lines)
          if (l.detail.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: Space.m),
              child: Row(
                children: [
                  Expanded(
                    child: Text(l.detail, style: TypeScale.plex(14, weight: FontWeight.w600)),
                  ),
                  Text(dt(l.unitPrice), style: TypeScale.small),
                  IconButton(tooltip: tr('Un de moins'), onPressed: () => _less(l), icon: const Icon(Symbols.remove_circle_rounded)),
                  Text(ltr('${l.quantity}'), style: TypeScale.h3),
                  IconButton(tooltip: tr('Un de plus'), onPressed: () => setState(() => l.quantity++), icon: const Icon(Symbols.add_circle_rounded)),
                ],
              ),
            ),
      ],
    );
  }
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
  static String _label(String m) => switch (m) {
    'card' => tr('Carte'),
    'd17' => tr('D17'),
    _ => tr('Espèces'),
  };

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
    return Scaffold(
      appBar: PageBar(title: Text(tr('Addition · {0}', [widget.table['name']]))),
      body: bill == null
          ? (_error == null
                ? const PageSkeleton()
                : Center(
                    child: EmptyState(title: tr('Addition indisponible'), message: '$_error', art: EmptyArt.cup, action: tr('Réessayer'), onAction: _load),
                  ))
          : _body(bill),
    );
  }

  Widget _body(Json bill) {
    final lines = (bill['lines'] as List).cast<Json>();
    if (lines.isEmpty) {
      return Center(
        child: EmptyState(title: tr('Rien à régler'), message: tr('Cette table n\'a pas de commande en cours.'), art: EmptyArt.cup),
      );
    }
    final gap = _total - _sum;
    return ListView(
      padding: const EdgeInsets.all(Space.m),
      children: [
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      SizedBox(width: 36, child: Text(ltr('${l['quantity']} ×'))),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(l['label'] as String),
                            if ((l['detail'] as String? ?? '').isNotEmpty) Text(l['detail'] as String, style: TypeScale.small),
                          ],
                        ),
                      ),
                      Text(dt(l['amount'] as int)),
                    ],
                  ),
                ),
              const Divider(),
              for (final (label, amount) in [(tr('Remise partenaire'), bill['discount'] as int? ?? 0), (tr('Facturé au partenaire'), bill['partnerBilled'] as int? ?? 0)])
                if (amount > 0)
                  Row(
                    children: [
                      Expanded(child: Text(label)),
                      Text(dt(-amount)),
                    ],
                  ),
              Row(
                children: [
                  Expanded(child: Text(tr('Total'), style: TypeScale.h2)),
                  Text(dt(_total), style: TypeScale.h2),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.m),
        SectionTitle(tr('Partager l\'addition')),
        Wrap(
          spacing: Space.xs,
          children: [
            for (final n in [1, 2, 3, 4, 5, 6])
              ChoiceChip(label: Text(n == 1 ? tr('Un seul paiement') : tr('{0} personnes', [n])), selected: _shares.length == n, onSelected: (_) => setState(() => _split(n))),
          ],
        ),
        const SizedBox(height: Space.s),
        for (final (i, s) in _shares.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: Row(
              children: [
                Expanded(
                  child: MoneyField(controller: s.amount, label: _shares.length == 1 ? tr('Montant') : tr('Part {0}', [i + 1]), onChanged: (_) => setState(() {})),
                ),
                const SizedBox(width: Space.s),
                DropdownButton<String>(
                  value: s.method,
                  items: [for (final m in _methods) DropdownMenuItem(value: m, child: Text(_label(m)))],
                  onChanged: (v) => setState(() => s.method = v ?? 'cash'),
                ),
              ],
            ),
          ),
        if (gap != 0) Notice(gap > 0 ? tr('Il manque {0} pour faire le total.', [dt(gap)]) : tr('Les parts dépassent le total de {0}.', [dt(-gap)]), tone: Tone.warn),
        const SizedBox(height: Space.s),
        FilledButton.icon(onPressed: _busy || gap != 0 ? null : _pay, icon: const Icon(Symbols.check_rounded, size: 18), label: Text(tr('Encaisser {0}', [dt(_total)]))),
      ],
    );
  }
}
