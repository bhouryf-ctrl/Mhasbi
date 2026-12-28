import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/paper.dart';
import '../ui/pieces.dart';
import '../ui/product_card.dart';
import '../ui/widgets.dart';
import 'credits_screen.dart';
import 'dish_options.dart';
import 'home_shell.dart';
import 'menu_spy.dart';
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
  final _spy = MenuSpy();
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
    _spy.dispose();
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
    // Grisé, mais le client a parfois déjà l'article en main
    if (a['unavailable'] == true && !_cart.any((l) => l.articleId == a['id']) && !_weighed.any((w) => w.id == a['id'])) {
      final sure = await confirmSheet(context, title: tr('{0} est indisponible', [a['name']]), text: tr('Il est grisé sur la carte. Vous pouvez le vendre s\'il en reste.'), ok: tr('Vendre quand même'));
      if (!sure || !mounted) return;
    }
    if (a['soldByWeight'] == true) return _weigh(a);
    final line = optionsOf(a).isEmpty ? DishLine(a) : await askOptions(context, a, withNote: false);
    if (line != null && mounted) _change(() => addDish(_cart, line));
  }

  void _step(DishLine l, int by) => _change(() {
    l.quantity += by;
    if (l.quantity <= 0) _cart.remove(l);
  });

  /// « Moins » sur la carte : la dernière pesée, ou la dernière ligne ajoutée de cet article.
  void _takeOff(int id) {
    final w = _weighed.lastIndexWhere((w) => w.id == id);
    if (w >= 0) return _change(() => _weighed.removeAt(w));
    final l = _cart.where((l) => l.articleId == id).lastOrNull;
    if (l != null) _step(l, -1);
  }

  /// Le vendeur écrit les grammes lus sur la balance.
  Future<void> _weigh(Json a) async {
    final grams = await askWeight(context, a);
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
      // Sans réseau, la vente part plus tard : elle garde son heure
      'soldAt': DateTime.now().toUtc().toIso8601String(),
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
          if (cancelled && t['reason'] != null) Text(tr('Motif : {0}', [trServer(t['reason'] as String?)]), style: Txt.muted),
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
    final keys = [?late, ..._sections(width)];
    if (!wide) {
      return BandPage(
        title: tr('Caisse'),
        actions: actions,
        onRefresh: _load,
        controller: _spy.scroll,
        pinned: _strip(),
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
          SizedBox(
            width: (width >= 1280 ? 208.0 : 104.0) + side,
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: side - 4, top: 16),
              child: _rail(narrow: width < 1280),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              controller: _spy.scroll,
              padding: const EdgeInsetsDirectional.fromSTEB(14, 20, 18, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, k) in keys.indexed) ...[if (i > 0) const SizedBox(height: 22), k],
                ],
              ),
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

  // ---- Catégories : elles suivent le défilement des articles

  bool get _searching => _filter.search.text.trim().isNotEmpty;

  List<CategoryChoice> get _choices => [for (final c in MenuFilter.categories(_articles)) (key: c, label: trServer(c), count: _articles.where((a) => MenuFilter.categoryOf(a) == c).length)];

  Widget _categories({Axis axis = Axis.vertical, bool narrow = false}) => ValueListenableBuilder<String?>(
    valueListenable: _spy.active,
    builder: (context, active, _) {
      final choices = _choices;
      final known = choices.any((c) => c.key == active);
      return CategoryRail(options: choices, value: _searching ? null : (known ? active : choices.first.key), axis: axis, narrow: narrow, onPick: _goTo);
    },
  );

  /// Une catégorie touchée : la recherche se ferme et la page va à ses articles.
  void _goTo(String? category) {
    if (_filter.searching || _searching) setState(_filter.reset);
    final still = MediaQuery.disableAnimationsOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && category != null) _spy.jump(category, still: still);
    });
  }

  void _search(bool open) {
    setState(() => open ? _filter.searching = true : _filter.reset());
    if (_spy.scroll.hasClients) _spy.scroll.jumpTo(0);
  }

  /// [always] : champ toujours affiché, sans croix tant qu'il est vide
  Widget _searchField({bool always = false}) => TextField(
    controller: _filter.search,
    autofocus: !always,
    onChanged: (_) {
      setState(() {});
      if (_spy.scroll.hasClients) _spy.scroll.jumpTo(0);
    },
    decoration: InputDecoration(
      hintText: tr('Chercher'),
      prefixIcon: const Icon(Symbols.search_rounded, size: 22),
      suffixIcon: always && !_searching ? null : IconButton(tooltip: tr('Fermer la recherche'), icon: const Icon(Symbols.close_rounded, size: 22), onPressed: () => _search(false)),
    ),
  );

  Widget _searchButton() {
    final p = Palette.current;
    return IconButton.outlined(
      tooltip: tr('Chercher un article'),
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: p.surface,
        side: BorderSide(color: p.pageLine),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
      ),
      onPressed: () => _search(true),
      icon: const Icon(Symbols.search_rounded, size: 22),
    );
  }

  /// Ordinateur et tablette : colonne fixe à côté des articles.
  Widget _rail({required bool narrow}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(padding: const EdgeInsets.all(4), child: narrow ? _searchButton() : _searchField(always: true)),
      const SizedBox(height: 4),
      Expanded(child: _categories(narrow: narrow)),
    ],
  );

  /// Téléphone : bande fixe en haut de l'écran.
  Widget _strip() => _filter.searching
      ? _searchField()
      : Row(
          children: [
            _searchButton(),
            const SizedBox(width: 10),
            Expanded(
              child: ClipRect(
                clipper: const _SideClip(),
                child: _categories(axis: Axis.horizontal),
              ),
            ),
          ],
        );

  List<Widget> _sections(double width) {
    final narrowSearch = _filter.searching && width >= 900 && width < 1280;
    if (_searching) return [if (narrowSearch) _searchField(), _keys(width, _filter.pick(_articles), sub: true)];
    return [
      if (narrowSearch) _searchField(),
      for (final c in _choices)
        Column(
          key: _spy.keyOf(c.key!),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text(c.label, style: Txt.h2)),
            const SizedBox(height: 10),
            _keys(width, _articles.where((a) => MenuFilter.categoryOf(a) == c.key).toList()),
          ],
        ),
    ];
  }

  /// [sub] : la catégorie sous le nom, utile seulement dans les résultats d'une recherche.
  Widget _keys(double width, List<Json> shown, {bool sub = false}) {
    final counts = <int, int>{};
    for (final l in _cart) {
      counts[l.articleId] = (counts[l.articleId] ?? 0) + l.quantity;
    }
    for (final w in _weighed) {
      counts[w.id] = (counts[w.id] ?? 0) + 1;
    }
    return TileGrid(
      count: shown.length,
      phone: width < 340 ? 1 : 2,
      minWidth: 226,
      gap: width >= 900 ? 14 : 10,
      height: ProductCard.heightOf(context),
      builder: (_, i) => ProductCard(
        article: shown[i],
        count: counts[shown[i]['id']] ?? 0,
        sub: sub ? trServer(MenuFilter.categoryOf(shown[i])) : null,
        onAdd: () => _add(shown[i]),
        onRemove: () => _takeOff(shown[i]['id'] as int),
      ),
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
    return PaperTicket(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 28),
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
            const DashedRule(),
            const SizedBox(height: 8),
            Expanded(
              child: _count == 0 ? Text(tr('Touchez un article'), style: Txt.muted) : SingleChildScrollView(child: Lines(children: _lines((f) => f()))),
            ),
            const SizedBox(height: 12),
            const DashedRule(),
            const SizedBox(height: 12),
            TotalRow(_total),
            const SizedBox(height: 12),
            FilledButton(onPressed: _count == 0 ? null : _pay, child: Text(tr('Encaisser'))),
          ],
        ),
      ),
    );
  }
}

/// Coupe la bande sur les côtés seulement : l'ombre des cartes reste entière.
class _SideClip extends CustomClipper<Rect> {
  const _SideClip();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-4, -12, size.width + 20, size.height + 12);

  @override
  bool shouldReclip(_SideClip old) => false;
}
