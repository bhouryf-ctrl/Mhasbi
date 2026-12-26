import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/article_image.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'credits_screen.dart';
import 'dish_options.dart';
import 'home_shell.dart';
import 'checkout_sheet.dart';
import 'service_kit.dart';

/// Caisse (mode de vente « Caisse ») : on touche les articles vendus, puis on encaisse. Chaque ticket est numéroté ;
/// les tickets du jour forment la vente « Caisse » et le stock baisse aussitôt. Le ticket commencé reste sur l'appareil.
class TillScreen extends StatefulWidget {
  const TillScreen({super.key});

  @override
  State<TillScreen> createState() => _TillScreenState();
}

/// Article vendu au poids : une ligne par pesée.
typedef _Weighing = ({int id, int grams});

class _TillScreenState extends State<TillScreen> {
  Json? _data;
  Object? _error;
  final _cart = <DishLine>[];
  final _weighed = <_Weighing>[];
  final _filter = MenuFilter();
  Draft? _draft;

  /// Référence de la vente en cours d'envoi, et le ticket qu'elle couvre
  String? _ref;
  String? _refFor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _draft?.flush(_draftValue);
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = SessionScope.api(context);
    try {
      final data = await api.get('/api/till') as Json;
      if (!mounted) return;
      final first = _data == null;
      _data = data;
      if (first) await _restore();
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<Json> get _articles => ((_data?['articles'] as List?) ?? const []).cast<Json>();
  List<Json> get _tickets => ((_data?['tickets'] as List?) ?? const []).cast<Json>();
  Json? _article(int id) => _articles.where((a) => a['id'] == id).firstOrNull;
  int _weighedAmount(_Weighing w) => ((_article(w.id)?['salePrice'] as int? ?? 0) * w.grams / 1000).round();
  int get _total => _cart.fold(0, (s, l) => s + l.amount) + _weighed.fold(0, (s, w) => s + _weighedAmount(w));
  int get _count => _cart.fold(0, (s, l) => s + l.quantity) + _weighed.length;

  // ---- Ticket gardé sur l'appareil

  Json _draftValue() => {
    'day': isoDate(businessToday()),
    'lines': [
      for (final l in _cart) {'id': l.articleId, 'options': l.options, 'note': l.note, 'quantity': l.quantity},
    ],
    'weighed': [
      for (final w in _weighed) {'id': w.id, 'grams': w.grams},
    ],
  };

  Future<void> _restore() async {
    final me = SessionScope.of(context).me;
    _draft = Draft(SessionScope.api(context).storage, 'till-draft:${me?.email ?? ''}');
    final saved = await _draft!.read();
    if (saved == null || saved['day'] != isoDate(businessToday()) || _count > 0) return;
    for (final l in (saved['lines'] as List).cast<Json>()) {
      final a = _article(l['id'] as int);
      if (a != null) _cart.add(DishLine(a, options: (l['options'] as List).cast<Json>(), note: l['note'] as String, quantity: l['quantity'] as int));
    }
    for (final w in (saved['weighed'] as List).cast<Json>()) {
      if (_article(w['id'] as int) != null) _weighed.add((id: w['id'] as int, grams: w['grams'] as int));
    }
  }

  void _change(VoidCallback f) {
    setState(f);
    _draft?.save(_draftValue);
  }

  // ---- Ticket en cours

  Future<void> _add(Json a) async {
    unawaited(HapticFeedback.selectionClick());
    if (a['soldByWeight'] == true) return _weigh(a);
    final line = optionsOf(a).isEmpty ? DishLine(a) : await askOptions(context, a, withNote: false);
    if (line != null && mounted) _change(() => addDish(_cart, line));
  }

  void _step(DishLine l, int by) => _change(() {
    l.quantity += by;
    if (l.quantity <= 0) _cart.remove(l);
  });

  /// Le vendeur écrit les grammes lus sur la balance.
  Future<void> _weigh(Json a) async {
    final c = TextEditingController();
    final grams = await openSheet<int>(
      context,
      title: a['name'] as String,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, set) {
          final v = int.tryParse(c.text.trim());
          final ok = v != null && v > 0 && v <= 20000;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('{0} le kilo', [dt(a['salePrice'] as int)]), style: Txt.muted),
              const SizedBox(height: 14),
              Field(
                label: tr('Grammes lus sur la balance'),
                controller: c,
                unit: 'g',
                whole: true,
                autofocus: true,
                error: wholeError(c.text) ?? (v != null && v > 20000 ? tr('20 kg au plus') : null),
                onChanged: (_) => set(() {}),
              ),
              const SizedBox(height: 14),
              FilledButton(onPressed: ok ? () => Navigator.pop(sheet, v) : null, child: Text(ok ? tr('Ajouter · {0}', [dt(((a['salePrice'] as int) * v / 1000).round())]) : tr('Ajouter'))),
            ],
          );
        },
      ),
    );
    Future<void>.delayed(const Duration(seconds: 1), c.dispose);
    if (grams != null && mounted) _change(() => _weighed.add((id: a['id'] as int, grams: grams)));
  }

  void _empty() {
    final cart = [..._cart], weighed = [..._weighed];
    _change(() {
      _cart.clear();
      _weighed.clear();
    });
    showDone(
      context,
      tr('Ticket vidé'),
      onUndo: () => _change(() {
        _cart.addAll(cart);
        _weighed.addAll(weighed);
      }),
    );
  }

  Future<void> _pay() => whenDayOpen(context, () async {
    if (!mounted || _count == 0) return;
    await openPay(
      context,
      title: tr('Encaisser'),
      total: _total,
      methods: const ['cash', 'card', 'd17', 'credit'],
      customers: ((_data?['customers'] as List?) ?? const []).cast<String>(),
      done: tr('Nouveau ticket'),
      pay: _sell,
    );
  });

  Future<Paid> _sell(Payment p) async {
    final api = SessionScope.api(context);
    final total = _total;
    // Référence gardée tant que la vente n'est pas passée : renvoyée après une coupure, elle ne fait qu'un seul ticket
    final sig = '${_cart.map((l) => '${l.key}x${l.quantity}').join(',')}|$_weighed|${p.method}';
    if (_refFor != sig) {
      _ref = 'till-${DateTime.now().microsecondsSinceEpoch}-${_cart.length}';
      _refFor = sig;
    }
    final ticket = await api.postOrQueue('/api/till/sell', {
      'lines': [
        for (final l in _cart) l.body,
        for (final w in _weighed) {'articleId': w.id, 'grams': w.grams},
      ],
      'payment': p.method,
      'received': ?p.received,
      if (p.method == 'credit') 'customer': p.customer,
      'clientRef': _ref,
    }, label: tr('Vente caisse {0}', [dt(total)])) as Json?;
    _ref = _refFor = null;
    if (mounted) {
      _change(() {
        _cart.clear();
        _weighed.clear();
      });
      unawaited(_load());
    }
    return ticket == null ? (label: null, total: total, print: null) : (label: _name(ticket), total: ticket['total'] as int, print: () => _print(ticket));
  }

  // ---- Tickets du jour

  String _name(Json t) => tr('Ticket {0}', [int.tryParse('${t['number']}') ?? t['number']]);

  Future<void> _print(Json t) => printPage(context, () => SessionScope.api(context).bytes('/api/till/tickets/${t['id']}/ticket'), 'ticket-${t['number']}.html', tr('Ticket'));

  Future<void> _history() async {
    unawaited(_load());
    final totals = (_data?['totals'] as Json?) ?? const {};
    final picked = await openSheet<Json>(
      context,
      title: tr('Derniers tickets'),
      builder: (c) => _tickets.isEmpty
          ? Blank(icon: Symbols.receipt_rounded, title: tr('Aucun ticket aujourd\'hui'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (totals['total'] != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      [
                        dt(totals['total'] as int),
                        for (final m in const ['cash', 'card', 'd17', 'credit'])
                          if ((totals[m] as int? ?? 0) > 0) '${payLabel(m)} ${dt(totals[m] as int)}',
                      ].join(' · '),
                      style: Txt.muted,
                    ),
                  ),
                Lines(
                  children: [
                    for (final t in _tickets)
                      Line(
                        title: _name(t),
                        sub: [
                          clock(t['createdAt'] as String),
                          articles((t['lines'] as List).cast<Json>().fold<num>(0, (a, l) => a + (l['quantity'] as num))),
                          payLabel(t['payment'] as String?),
                          if (t['customer'] != null) t['customer'],
                        ].join(' · '),
                        trailing: t['cancelled'] == true ? Tag(tr('Annulé'), mood: Mood.bad) : Text(dt(t['total'] as int), style: Txt.body),
                        onTap: () => Navigator.pop(c, t),
                      ),
                  ],
                ),
              ],
            ),
    );
    if (picked != null && mounted) await _openTicket(picked);
  }

  Future<void> _openTicket(Json t) async {
    final cancelled = t['cancelled'] == true;
    final method = t['payment'] as String?;
    final received = t['received'] as int?;
    final action = await openSheet<String>(
      context,
      title: _name(t),
      builder: (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('${clock(t['createdAt'] as String)} · ${t['seller']}', style: Txt.muted),
              if (cancelled) Tag(tr('Annulé'), mood: Mood.bad),
            ],
          ),
          if (cancelled && t['reason'] != null) Text(tr('Motif : {0}', [t['reason']]), style: Txt.muted),
          const SizedBox(height: 14),
          SoldLines((t['lines'] as List).cast<Json>()),
          const SizedBox(height: 8),
          SumList([
            SumRow(tr('Total'), dt(t['total'] as int), total: true),
            SumRow([payLabel(method), if (t['customer'] != null) t['customer']].join(' · '), dt(received ?? t['total'] as int)),
            if ((t['change'] as int? ?? 0) > 0) SumRow(tr('Rendu'), dt(t['change'] as int)),
          ]),
          const SizedBox(height: 14),
          Row(
            children: [
              if (!cancelled && _data?['canCancel'] == true) ...[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(c, 'cancel'),
                    child: Text(tr('Annuler ce ticket'), textAlign: TextAlign.center),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: FilledButton.icon(onPressed: () => Navigator.pop(c, 'print'), icon: const Icon(Symbols.print_rounded, size: 22), label: Text(tr('Réimprimer'))),
              ),
            ],
          ),
          // Erreur de saisie au moment de payer
          if (!cancelled && method != 'credit')
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                for (final m in const ['cash', 'card', 'd17'])
                  if (m != method) QuietButton(label: tr('Payé en {0}', [payLabel(m).toLowerCase()]), onTap: () => Navigator.pop(c, 'pay:$m')),
              ],
            ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'print') return _print(t);
    await whenDayOpen(context, () async {
      final api = SessionScope.api(context);
      try {
        if (action == 'cancel') {
          final reason = await askReason(
            context,
            title: tr('Annuler le {0} ?', [_name(t).toLowerCase()]),
            text: method == 'credit'
                ? tr('À enlever du crédit de {0} : {1}', [t['customer'], dt(t['total'] as int)])
                : tr('À rendre au client ({0}) : {1}', [payLabel(method).toLowerCase(), dt(t['total'] as int)]),
            initial: tr('Erreur de saisie'),
            ok: tr('Annuler le ticket'),
          );
          if (reason == null) return;
          await api.post('/api/till/tickets/${t['id']}/cancel', {'reason': reason});
          if (mounted) showDone(context, tr('Ticket annulé'));
        } else {
          await api.post('/api/till/tickets/${t['id']}/payment', {'payment': action.substring(4)});
          if (mounted) showDone(context, tr('Paiement corrigé'));
        }
        await _load();
      } catch (e) {
        if (mounted) showError(context, e);
      }
    });
  }

  // ---- Écran

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final ready = _data != null && _data!['canSell'] != false && _articles.isNotEmpty;
    final wide = width >= 900;
    final actions = [
      BandAction(icon: Symbols.history_rounded, label: tr('Derniers tickets'), onTap: _data == null ? null : _history),
      BandAction(
        icon: Symbols.menu_book_rounded,
        label: tr('Crédits clients'),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CreditsScreen())).then((_) => _load()),
      ),
    ];
    final late = _error != null && _data != null ? FailNote(tr('La caisse ne se met plus à jour.'), onRetry: _load) : null;
    if (!ready) return BandPage(title: tr('Caisse'), actions: actions, onRefresh: _load, children: [_notReady()]);
    final keys = [?late, MenuFinder(filter: _filter, articles: _articles, onChanged: () => setState(() {})), _keys(width)];
    if (!wide) {
      return BandPage(
        title: tr('Caisse'),
        actions: actions,
        onRefresh: _load,
        bar: Row(
          children: [
            Expanded(
              child: BarSum(value: dt(_total), sub: articles(_count), link: tr('Voir le ticket'), onTap: _count == 0 ? null : _showCart),
            ),
            const SizedBox(width: 12),
            FilledButton(onPressed: _count == 0 ? null : _pay, child: Text(tr('Encaisser'))),
          ],
        ),
        children: keys,
      );
    }
    final side = width >= Breakpoints.desktop ? Space.l : 20.0;
    return BandPage(
      title: tr('Caisse'),
      actions: actions,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsetsDirectional.fromSTEB(side, 20, 18, 24),
              children: [
                for (final (i, k) in keys.indexed) ...[if (i > 0) const SizedBox(height: 14), k],
              ],
            ),
          ),
          SizedBox(
            width: (width >= 1200 ? 340.0 : 280.0) + side,
            child: Padding(padding: EdgeInsetsDirectional.fromSTEB(0, 20, side, 24), child: _aside()),
          ),
        ],
      ),
    );
  }

  Widget _notReady() {
    if (_data == null) return _error == null ? const PageSkeleton() : FailNote(tr('La caisse ne se charge pas.'), onRetry: _load);
    if (_data!['canSell'] == false) return Blank(icon: Symbols.lock_rounded, title: tr('Caisse fermée à ce compte'), text: tr('Le propriétaire l\'ouvre dans Réglages, Caisse.'));
    final manager = SessionScope.of(context).me?.canManage ?? false;
    return Blank(
      icon: Symbols.menu_book_rounded,
      title: tr('Aucun article à vendre'),
      text: tr('Il faut un prix de vente.'),
      action: manager ? FilledButton(onPressed: () => HomeShell.open(context, 'catalog'), child: Text(tr('Ajouter un article'))) : null,
    );
  }

  Widget _keys(double width) {
    final counts = <int, int>{};
    for (final l in _cart) {
      counts[l.articleId] = (counts[l.articleId] ?? 0) + l.quantity;
    }
    for (final w in _weighed) {
      counts[w.id] = (counts[w.id] ?? 0) + 1;
    }
    final shown = _filter.pick(_articles);
    final photo = width >= 900 ? 84.0 : 58.0;
    return TileGrid(
      count: shown.length,
      phone: width < 340 ? 2 : 3,
      minWidth: width >= 1200 ? 146 : 128,
      gap: width >= 900 ? 10 : 8,
      height: photo + 76,
      builder: (_, i) => _Key(article: shown[i], count: counts[shown[i]['id']] ?? 0, photo: photo, onTap: () => _add(shown[i])),
    );
  }

  List<Widget> _lines(void Function(VoidCallback) change) => [
    for (final w in _weighed)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_article(w.id)?['name'] as String? ?? '', style: Txt.strong.copyWith(height: 1.25)),
                  Text('${quantity(w.grams, 'g')} · ${dt(_weighedAmount(w))}', style: Txt.muted),
                ],
              ),
            ),
            IconButton(tooltip: tr('Retirer'), onPressed: () => change(() => _change(() => _weighed.remove(w))), icon: const Icon(Symbols.delete_rounded, size: 22)),
          ],
        ),
      ),
    for (final l in _cart)
      ItemLine(name: l.article['name'] as String, sub: [if (l.detail.isNotEmpty) l.detail, dt(l.amount)].join(' · '), count: l.quantity, onChanged: (by) => change(() => _step(l, by))),
  ];

  Future<void> _showCart() => openSheet<void>(
    context,
    title: tr('Ticket en cours'),
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, set) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Lines(
            children: _lines((f) {
              f();
              _count == 0 ? Navigator.pop(sheet) : set(() {});
            }),
          ),
          const SizedBox(height: 14),
          Center(
            child: QuietButton(
              icon: Symbols.delete_rounded,
              label: tr('Vider le ticket'),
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

  Widget _aside() {
    final p = Palette.current;
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: p.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 44,
              child: Row(
                children: [
                  Expanded(child: Text(tr('Ticket'), style: Txt.h2)),
                  if (_count > 0) QuietButton(label: tr('Vider'), onTap: _empty),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _count == 0 ? Text(tr('Touchez un article'), style: Txt.muted) : SingleChildScrollView(child: Lines(children: _lines((f) => f()))),
            ),
            const SizedBox(height: 12),
            TotalRow(_total, rule: true),
            const SizedBox(height: 12),
            FilledButton(onPressed: _count == 0 ? null : _pay, child: Text(tr('Encaisser'))),
          ],
        ),
      ),
    );
  }
}

/// Touche de la caisse : photo, nom, prix, et le nombre déjà au ticket.
class _Key extends StatelessWidget {
  const _Key({required this.article, required this.count, required this.photo, required this.onTap});

  final Json article;
  final int count;
  final double photo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final name = article['name'] as String;
    final price = dt(article['salePrice'] as int);
    return Semantics(
      button: true,
      label: tr('{0}, ajouter 1, {1}', [name, count]),
      excludeSemantics: true,
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.card),
          side: BorderSide(color: count > 0 ? p.primary : p.border, width: count > 0 ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: [
              Positioned.fill(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: photo,
                      child: ArticleImage(articleId: article['id'] as int, name: name, category: article['category'] as String?, hasPhoto: article['hasPhoto'] == true, iconSize: 28),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(8, 7, 8, 0),
                        child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Txt.strong.copyWith(fontSize: 15, height: 1.2)),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 8, 8),
                      child: Text(article['soldByWeight'] == true ? tr('{0} le kilo', [price]) : price, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.muted),
                    ),
                  ],
                ),
              ),
              if (count > 0) PositionedDirectional(top: 6, end: 6, child: CountBadge(count)),
            ],
          ),
        ),
      ),
    );
  }
}
