import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/paper.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'scan_screen.dart';
import 'shelf_parts.dart';
import 'shopping_list_screen.dart';
import 'suppliers_screen.dart';

/// Une ligne à commander. Avec un conditionnement connu (dernière facture), la quantité se compte en paquets ;
/// sinon en unité de base, saisie en kg, litres ou unités.
class _Item {
  _Item.fromJson(Json j, Product? stock, this.supplier)
    : id = j['productId'] as int,
      name = j['product'] as String,
      unit = j['unit'] as String,
      stock = j['inStock'] as int,
      min = j['minThreshold'] as int,
      designation = j['designation'] as String?,
      conversion = (j['conversion'] as num?)?.toDouble(),
      price = j['unitPrice'] as int?,
      suggested = j['suggested'] as int,
      need = j['need'] as int? ?? 0,
      daysLeft = j['daysLeft'] as int?,
      toOrder = j['toOrder'] == true,
      baseCost = stock?.unitCost;

  /// Produit du stock ajouté à la main
  _Item.fromStock(Product p, this.supplier)
    : id = p.id,
      name = p.name,
      unit = p.unit,
      stock = p.quantity,
      min = p.minThreshold,
      designation = null,
      conversion = null,
      price = null,
      suggested = p.minThreshold * 2 - p.quantity,
      need = 0,
      daysLeft = null,
      toOrder = p.toOrder,
      baseCost = p.unitCost;

  final int id;
  final String name;
  final String unit;
  final int stock;
  final int min;
  final String? designation;
  final double? conversion;
  final int? price;
  final int suggested;
  final int need;
  final int? daysLeft;
  final bool toOrder;
  final double? baseCost;
  final Supplier? supplier;

  bool get packed => (conversion ?? 0) > 0;

  /// Le paquet vaut exactement 1 kg, 1 l ou 1 unité : on parle alors dans cette unité.
  bool get _plain => packed && conversion == (unit == 'u' ? 1 : 1000);

  String get unitLabel => packed && !_plain ? tr('paquets') : countUnit(unit);

  /// À côté du nombre de paquets, ce que contient l'un d'eux : « 6 × 5 kg »
  String get stepUnit => packed && !_plain ? '× ${unit == 'u' ? decimal(conversion!, digits: 0) : amountOf(conversion!, unit)}' : countUnit(unit);

  /// Proposition arrondie au pas des boutons − et +
  int get proposal {
    if (packed) return suggested < 1 ? 1 : suggested;
    final step = unit == 'u' ? 1 : 1000;
    return suggested <= step ? step : (suggested / step).ceil() * step;
  }

  int get step => packed || unit == 'u' ? 1 : 1000;

  String text(int q) => packed ? '$q' : countText(q, unit);

  (int?, String?) read(String text) => packed ? readAmount(text, 'u') : readAmount(text, unit);

  int base(int q) => packed ? (q * conversion!).round() : q;

  int? amount(int q) => packed && price != null ? price! * q : (baseCost == null ? null : (baseCost! * base(q)).round());

  /// Ce que le fournisseur lit : « 6 kg », ou « 3 × Lait 1 l (carton de 12) »
  String wording(int q) => packed && !_plain ? '$q × ${designation ?? name}${designation == null || designation == name ? ' (${amountOf(base(q), unit)})' : ''}' : '${designation ?? name} : ${amountOf(base(q), unit)}';

  /// Ce que lit celui qui fait les courses : le nom du stock et la quantité à rapporter
  String shopping(int q) => '$name : ${amountOf(base(q), unit)}';
}

typedef _Data = ({List<_Item> forecast, List<Product> stock, List<Supplier> suppliers, List<Json> waiting, List<Json> rises});

/// « Produits à commander » : un bon par fournisseur, avec la même liste « à commander » que le stock.
/// À gauche une seule liste, le plus urgent d'abord ; à droite le ticket « Ma commande » (sur téléphone, en deuxième étape).
/// Les ventes prévues proposent les quantités ; ce qu'elles annoncent en plus du minimum s'ajoute d'un geste.
class PurchaseOrderScreen extends StatefulWidget {
  const PurchaseOrderScreen({super.key, this.days = 7, this.withForecast = false});

  /// Jours de ventes prévues à couvrir à l'ouverture.
  final int days;

  /// Ouvert depuis « Prochains jours » : ce que les ventes prévues demandent est déjà dans la commande.
  final bool withForecast;

  @override
  State<PurchaseOrderScreen> createState() => _PurchaseOrderScreenState();
}

class _PurchaseOrderScreenState extends State<PurchaseOrderScreen> {
  final _loader = GlobalKey<BandLoaderState<_Data>>();
  late final Draft _draft = Draft(SessionScope.api(context).storage, draftKey(context, 'order'));

  /// Quantités changées ou ajoutées ; 0 : enlevé de la commande
  final _quantities = <int, int>{};

  /// Ajoutés tels que proposés : leur quantité suit la durée à couvrir, et ils s'en vont quand elle ne les demande plus
  final _auto = <int>{};
  final _texts = <int, TextEditingController>{};
  final _errors = <int, String>{};

  /// Bons envoyés pendant cette visite : ils restent visibles sur le ticket
  final _sent = <int>{};

  /// Recherche, et fournisseur choisi pour filtrer la liste (0 : sans fournisseur)
  final _search = TextEditingController();
  String _query = '';
  int? _only;

  /// Téléphone : le ticket est ouvert
  bool _review = false;

  /// Jours de ventes à couvrir
  late int _days = widget.days;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final d = await _draft.read();
      if (d == null || !mounted) return;
      setState(() => (d['quantities'] as Map? ?? const {}).forEach((id, q) => _quantities[int.parse('$id')] = q as int));
      _auto.addAll((d['auto'] as List? ?? const []).cast<int>());
      _texts.clear();
    });
  }

  @override
  void dispose() {
    _draft.flush(_state);
    _search.dispose();
    for (final t in _texts.values) {
      t.dispose();
    }
    super.dispose();
  }

  Json _state() => {
    'quantities': {for (final e in _quantities.entries) '${e.key}': e.value},
    'auto': _auto.toList(),
  };

  Future<void> _reload() async => _loader.currentState?.reload();

  Future<_Data> _load() async {
    final api = SessionScope.api(context);
    final r = await Future.wait([
      api.get('/api/purchase-order', {'days': '$_days'}),
      api.get('/api/stock'),
      api.get('/api/suppliers'),
      api.get('/api/purchase-orders'),
      api.get('/api/price-alerts'),
    ]);
    final stock = [for (final p in ((r[1] as Json)['products'] as List).cast<Json>()) Product.fromJson(p)];
    final byId = {for (final p in stock) p.id: p};
    // Les saisies qui suivent la prévision se réécrivent avec elle
    _texts.removeWhere((id, _) => _auto.contains(id) || !_quantities.containsKey(id));
    return (
      forecast: [
        for (final g in (r[0] as List).cast<Json>())
          for (final l in (g['lines'] as List).cast<Json>()) _Item.fromJson(l, byId[l['productId']], g['supplier'] == null ? null : Supplier.fromJson(g['supplier'] as Json)),
      ],
      stock: stock,
      suppliers: [for (final s in (r[2] as List).cast<Json>()) Supplier.fromJson(s)],
      waiting: (r[3] as List).cast<Json>(),
      rises: (r[4] as List).cast<Json>(),
    );
  }

  // --- La commande

  /// Les lignes retenues : sous le minimum, ou ajoutées à la main.
  List<_Item> _kept(_Data d) {
    final known = {for (final i in d.forecast) i.id: i};
    final all = [
      ...d.forecast,
      for (final p in d.stock)
        if (!known.containsKey(p.id) && p.ordered == 0) _Item.fromStock(p, d.suppliers.where((s) => s.id == p.supplierId).firstOrNull),
    ];
    return [
      for (final i in all)
        if (_quantities[i.id] != 0 && (known.containsKey(i.id) || !_auto.contains(i.id)) && (i.toOrder || (widget.withForecast && i.need > 0) || _quantities.containsKey(i.id))) i,
    ];
  }

  int _q(_Item i) => _auto.contains(i.id) ? i.proposal : _quantities[i.id] ?? i.proposal;

  TextEditingController _text(_Item i) => _texts.putIfAbsent(i.id, () => TextEditingController(text: i.text(_q(i))));

  void _set(_Item i, int q, {bool write = true}) {
    setState(() {
      _quantities[i.id] = q;
      _auto.remove(i.id);
      _errors.remove(i.id);
      if (write) _text(i).text = i.text(q);
    });
    _draft.save(_state);
  }

  void _remove(_Item i) {
    final before = _quantities[i.id], followed = _auto.contains(i.id);
    setState(() {
      _quantities[i.id] = 0;
      _auto.remove(i.id);
      _errors.remove(i.id);
      _texts.remove(i.id);
    });
    _draft.save(_state);
    showDone(
      context,
      '${tr('Enlevé de la commande')} : ${i.name}',
      onUndo: () {
        if (!mounted) return;
        setState(() {
          before == null || before == 0 ? _quantities.remove(i.id) : _quantities[i.id] = before;
          if (followed) _auto.add(i.id);
        });
        _draft.save(_state);
      },
    );
  }

  static int _total(List<_Item> items, int Function(_Item) q) => items.fold(0, (a, i) => a + (i.amount(q(i)) ?? 0));

  Future<void> _choose(_Item i, _Data d) async {
    final picked = await openSheet<Object>(
      context,
      title: '${tr('Fournisseur')} : ${i.name}',
      builder: (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Lines(
            children: [for (final s in d.suppliers) Line(title: s.name, onTap: () => Navigator.pop(c, s))],
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(onPressed: () => Navigator.pop(c, true), icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Nouveau fournisseur'))),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    final supplier = picked is Supplier ? picked : await editSupplier(context, null);
    if (supplier == null || !mounted) return;
    final api = SessionScope.api(context);
    Future<void> save(int? id) async {
      try {
        await api.patch('/api/products/${i.id}', {'supplierId': id});
        await _reload();
      } catch (e) {
        if (mounted) showError(context, e);
      }
    }

    await save(supplier.id);
    if (mounted) showDone(context, '${i.name} : ${supplier.name}', onUndo: () => unawaited(save(null)));
  }

  // --- Envoi

  String _message(List<_Item> items) {
    final cafe = SessionScope.of(context).me?.cafe ?? '';
    return [
      tr('Bonjour,'),
      tr('Commande pour {0} :', [cafe]),
      for (final i in items) '- ${i.wording(_q(i))}',
      tr('Merci de confirmer la livraison.'),
    ].join('\n');
  }

  /// Quantités lisibles et vraisemblables ; sinon rien ne part.
  /// [all] : seulement les saisies illisibles, avant d'ouvrir le ticket.
  Future<bool> _checked(List<_Item> items, {List<_Item>? all}) async {
    if ((all ?? items).any((i) => _errors.containsKey(i.id))) {
      showDone(context, tr('Corrigez d\'abord les quantités.'));
      return false;
    }
    // Quantité hors de proportion (zéro de trop) : on demande avant d'envoyer
    for (final i in items) {
      final q = _q(i), money = i.amount(q) ?? 0;
      if (q <= 10 * (i.proposal < 10 ? 10 : i.proposal) && money <= 5000000) continue;
      final sure = await confirmSheet(
        context,
        title: tr('Quantité inhabituelle'),
        text: '${i.name} : ${i.packed ? '$q ${i.unitLabel}' : amountOf(q, i.unit)}${money > 0 ? ', ${dt(money)}' : ''}',
        ok: tr('Oui, commander'),
        cancel: tr('Corriger'),
      );
      if (!sure || !mounted) return false;
    }
    return true;
  }

  /// Note la commande : ses produits passent en « En attente de livraison ».
  Future<int> _note(Supplier? supplier, List<_Item> items) async {
    final order = await SessionScope.api(context).post('/api/purchase-orders', {
      'supplierId': supplier?.id,
      'lines': [
        for (final i in items) {'productId': i.id, 'quantity': i.base(_q(i)), 'packs': i.packed ? _q(i) : null, 'designation': i.designation, 'unitPrice': i.price},
      ],
    }) as Json;
    return order['id'] as int;
  }

  void _forget(List<_Item> items) {
    for (final i in items) {
      _quantities.remove(i.id);
      _auto.remove(i.id);
      _texts.remove(i.id);
    }
    _draft.save(_state);
  }

  /// Le gérant va lui-même chez les fournisseurs : toute la commande devient une liste à cocher ou à envoyer.
  Future<void> _shop(List<List<_Item>> groups) async {
    if (!await _checked([for (final g in groups) ...g]) || !mounted) return;
    final text = TextEditingController(
      text: shoppingMessage(SessionScope.of(context).me?.cafe ?? '', [
        for (final g in groups) (supplier: g.first.supplier?.name, lines: [for (final i in g) i.shopping(_q(i))]),
      ]),
    );
    final way = await openSheet<String>(
      context,
      title: tr('Liste de courses'),
      builder: (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Field(label: tr('Message'), controller: text, lines: 9),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: () => Navigator.pop(c, 'list'), icon: const Icon(Symbols.checklist_rounded, size: 20), label: Text(tr('Je fais les courses'))),
          const SizedBox(height: 10),
          OutlinedButton.icon(onPressed: () => Navigator.pop(c, 'whatsapp'), icon: const Icon(Symbols.send_rounded, size: 20), label: Text(tr('Envoyer par WhatsApp'))),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: () => Navigator.pop(c, 'share'), child: Text(tr('Autre moyen'))),
        ],
      ),
    );
    if (way == null || !mounted) return;
    try {
      for (final g in groups) {
        await _note(g.first.supplier, g);
        _forget(g);
      }
      if (way != 'list' && await deliverMessage(way, text.text, subject: tr('Liste de courses')) && mounted) showDone(context, tr('Liste copiée.'));
      if (!mounted) return;
      await _openList();
    } catch (e) {
      if (mounted) showError(context, e);
      await _reload();
    }
  }

  Future<void> _openList() async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ShoppingListScreen()));
    if (mounted) await _reload();
  }

  Future<void> _send(Supplier? supplier, List<_Item> items) async {
    if (!await _checked(items) || !mounted) return;
    final text = TextEditingController(text: _message(items));
    final total = _total(items, _q);
    final way = await openSheet<String>(
      context,
      title: supplier == null ? tr('Commande') : '${tr('Commande')} : ${supplier.name}',
      builder: (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Field(label: tr('Message'), controller: text, lines: 9),
          const SizedBox(height: 12),
          if (total > 0) Pair(tr('Total estimé HT'), dt(total), strong: true),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: () => Navigator.pop(c, 'whatsapp'), icon: const Icon(Symbols.send_rounded, size: 20), label: Text(tr('Envoyer par WhatsApp'))),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(onPressed: () => Navigator.pop(c, 'copy'), child: Text(tr('Copier'))),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(onPressed: () => Navigator.pop(c, 'share'), child: Text(tr('Autre moyen'))),
              ),
            ],
          ),
        ],
      ),
    );
    if (way == null || !mounted) return;
    try {
      // La commande est notée d'abord : sans réseau, rien ne part et tout reste à l'écran
      final id = await _note(supplier, items);
      _sent.add(id);
      final copied = await deliverMessage(way, text.text, phone: supplier?.phone, subject: tr('Commande'));
      _forget(items);
      if (!mounted) return;
      showDone(
        context,
        copied ? tr('Message copié. Commande notée.') : (supplier == null ? tr('Commande envoyée') : '${tr('Commande envoyée')} : ${supplier.name}'),
        onUndo: () => unawaited(_cancel(id)),
      );
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _cancel(int id) async {
    try {
      await SessionScope.api(context).post('/api/purchase-orders/$id/cancel', const <String, dynamic>{});
      if (mounted) showDone(context, tr('Commande annulée'));
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Ajoute tel que proposé. Un produit que la prévision ne demande pas garde la quantité du moment.
  void _add(List<_Item> items, Set<int> forecast) {
    for (final i in items) {
      _quantities[i.id] = i.proposal;
      if (forecast.contains(i.id)) _auto.add(i.id);
      _errors.remove(i.id);
      _texts.remove(i.id);
    }
  }

  /// Tout un groupe d'un coup ; un seul « Annuler » remet la commande comme avant.
  void _addAll(List<_Item> items, Set<int> forecast) {
    final before = {for (final i in items) i.id: _quantities[i.id]};
    setState(() => _add(items, forecast));
    _draft.save(_state);
    showDone(
      context,
      tr('{0} produits ajoutés', [items.length]),
      onUndo: () {
        if (!mounted) return;
        setState(() {
          before.forEach((id, q) {
            q == null ? _quantities.remove(id) : _quantities[id] = q;
            _auto.remove(id);
            _texts.remove(id);
          });
        });
        _draft.save(_state);
      },
    );
  }

  // --- Écran

  @override
  Widget build(BuildContext context) => BandLoader<_Data>(
    key: _loader,
    title: tr('Produits à commander'),
    load: _load,
    builder: (context, data, reload) {
      final kept = _kept(data);
      final groups = <int, List<_Item>>{};
      for (final i in kept) {
        groups.putIfAbsent(i.supplier?.id ?? 0, () => []).add(i);
      }
      // Les produits sans fournisseur d'abord : ils attendent un choix
      final keys = groups.keys.toList()..sort((a, b) => a == 0 ? -1 : (b == 0 ? 1 : a.compareTo(b)));
      final slips = [for (final k in keys) groups[k]!];
      final sent = [
        for (final o in data.waiting)
          if (_sent.contains(o['id'])) o,
      ];
      final actions = [
        if (data.waiting.isNotEmpty) BandAction(icon: Symbols.local_shipping_rounded, label: tr('En livraison ({0})', [data.waiting.length]), onTap: () => _waitingSheet(data.waiting)),
      ];
      final wide = MediaQuery.sizeOf(context).width >= Breakpoints.desktop;
      if (wide) {
        return BandPage(
          title: tr('Produits à commander'),
          actions: actions,
          body: Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, 8, Space.l, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _reload,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 24),
                      child: Stack2(gap: 12, children: _list(data, kept, wide: true)),
                    ),
                  ),
                ),
                const SizedBox(width: 18),
                SizedBox(
                  width: 332,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: _ticket(slips, sent, data, fixed: true),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      // Téléphone et tablette : on choisit, puis on envoie
      final review = _review && (kept.isNotEmpty || sent.isNotEmpty);
      return PopScope(
        canPop: !review,
        onPopInvokedWithResult: (done, _) {
          if (!done) setState(() => _review = false);
        },
        child: BandPage(
          key: ValueKey(review),
          title: review ? tr('Ma commande') : tr('Produits à commander'),
          onBack: review ? () => setState(() => _review = false) : null,
          onRefresh: _reload,
          actions: review ? const [] : actions,
          bar: review || kept.isEmpty ? null : _bar(kept, slips),
          children: review ? [_ticket(slips, sent, data, fixed: false)] : [Stack2(gap: 12, children: _list(data, kept, wide: false))],
        ),
      );
    },
  );

  static String _suppliers(int n) => n == 1 ? tr('1 fournisseur') : tr('{0} fournisseurs', [n]);
  static String _products(int n) => n == 1 ? tr('1 produit') : tr('{0} produits', [n]);

  /// Téléphone : ce qui est choisi et son total, toujours sous le pouce.
  Widget _bar(List<_Item> kept, List<List<_Item>> slips) {
    final total = _total(kept, _q);
    return FootBar(
      lead: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${_products(kept.length)}, ${_suppliers(slips.length)}', style: Txt.muted.copyWith(fontSize: 13)),
          Text(total == 0 ? '–' : dt(total), style: Txt.mid),
        ],
      ),
      children: [
        GuideTarget(
          'purchase.send',
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Palette.yellow, foregroundColor: Palette.onYellow),
            onPressed: () async {
              if (await _checked(const [], all: kept) && mounted) setState(() => _review = true);
            },
            child: Text(tr('Voir la commande')),
          ),
        ),
      ],
    );
  }

  // --- La liste des produits

  /// Durée à couvrir, recherche et fournisseurs, puis les produits, le plus urgent d'abord.
  List<Widget> _list(_Data d, List<_Item> kept, {required bool wide}) {
    final forecast = {for (final i in d.forecast) i.id: i};
    final supplierOf = {for (final s in d.suppliers) s.id: s};
    _Item stocked(Product p) => forecast[p.id] ?? _Item.fromStock(p, supplierOf[p.supplierId]);
    final short = [
      for (final i in d.forecast)
        if (i.toOrder) i,
      for (final p in d.stock)
        if (p.toOrder && !forecast.containsKey(p.id)) stocked(p),
    ];
    final soon = [
      for (final i in d.forecast)
        if (!i.toOrder && i.daysLeft != null) i,
    ]..sort((a, b) => a.daysLeft != b.daysLeft ? a.daysLeft!.compareTo(b.daysLeft!) : plain(a.name).compareTo(plain(b.name)));
    final reserve = [
      for (final i in d.forecast)
        if (!i.toOrder && i.daysLeft == null) i,
    ];
    final near = [
      for (final p in d.stock)
        if (!p.toOrder && p.minThreshold > 0 && p.quantity >= p.minThreshold && p.quantity < p.minThreshold * 1.5 && p.ordered == 0 && !forecast.containsKey(p.id)) stocked(p),
    ];
    final listed = {
      for (final g in [short, soon, reserve, near])
        for (final i in g) i.id,
    };
    // Ajoutés à la main, hors de toute proposition
    final extra = [
      for (final i in kept)
        if (!listed.contains(i.id)) i,
    ];
    final all = [...short, ...soon, ...reserve, ...near, ...extra];

    final names = <int, String>{}, counts = <int, int>{};
    for (final i in all) {
      final k = i.supplier?.id ?? 0;
      names[k] = i.supplier?.name ?? tr('Fournisseur à choisir');
      counts[k] = (counts[k] ?? 0) + 1;
    }
    final suppliers = names.keys.toList()..sort((a, b) => a == 0 ? 1 : (b == 0 ? -1 : plain(names[a]!).compareTo(plain(names[b]!))));
    final only = suppliers.contains(_only) ? _only : null;
    final searching = _query.trim().isNotEmpty;
    List<_Item> seen(List<_Item> items) => [
      for (final i in items)
        if (matches(i.name, _query) && (searching || only == null || (i.supplier?.id ?? 0) == only)) i,
    ];

    final ids = {for (final i in kept) i.id};
    final taken = {for (final i in all) i.id};
    final sections = [
      (tr('Sous le minimum'), seen(short)),
      (_days == 1 ? tr('Manquent d\'ici demain') : tr('Manquent avant {0} jours', [_days]), seen(soon)),
      (tr('Réserve à refaire'), seen(reserve)),
      (tr('Proches du minimum'), seen(near)),
      (tr('Ajoutés à la commande'), seen(extra)),
      if (searching) (tr('Autres produits du stock'), seen([for (final p in d.stock) if (!taken.contains(p.id) && p.ordered == 0) stocked(p)])),
    ].where((s) => s.$2.isNotEmpty).toList();
    final coming = [
      if (searching)
        for (final p in d.stock)
          if (p.ordered > 0 && matches(p.name, _query)) p,
    ];
    // Un seul bouton jaune : le premier groupe qui attend
    final next = sections.indexWhere((s) => s.$2.any((i) => !ids.contains(i.id)));

    final days = _DayPicker(value: _days, wide: wide, onPick: _pickDays);
    final search = SearchBox(label: tr('Chercher ou ajouter un produit'), controller: _search, onChanged: (v) => setState(() => _query = v));
    return [
      if (wide)
        LayoutBuilder(
          builder: (context, box) => box.maxWidth < 700
              ? Stack2(gap: 10, children: [_DayPicker(value: _days, wide: false, onPick: _pickDays), search])
              : Row(
                  children: [
                    Text(tr('Avoir assez pour'), style: Txt.h3),
                    const SizedBox(width: 10),
                    days,
                    const SizedBox(width: 14),
                    Expanded(child: search),
                  ],
                ),
        )
      else ...[
        days,
        search,
      ],
      if (suppliers.length > 1 && !searching)
        Choices<int>(
          scroll: true,
          options: [(-1, '${tr('Tous')} ${all.length}'), for (final k in suppliers) (k, '${names[k]} ${counts[k]}')],
          value: only ?? -1,
          onPick: (k) => setState(() => _only = k == -1 ? null : k),
        ),
      for (final (n, (title, items)) in sections.indexed)
        _section(title, items, ids, d, main: n == next),
      if (coming.isNotEmpty)
        Panel(
          title: tr('En attente de livraison'),
          gap: 6,
          children: [
            Lines(children: [for (final p in coming) Line(title: p.name, value: amountOf(p.ordered, p.unit), lead: ProductThumb(p.name, size: 44))]),
          ],
        ),
      if (sections.isEmpty && coming.isEmpty)
        Panel(
          children: [
            searching
                ? Blank(icon: Symbols.search_off_rounded, title: tr('Aucun produit trouvé'))
                : Blank(icon: Symbols.task_alt_rounded, title: d.waiting.isEmpty ? tr('Rien à commander') : tr('Tout est commandé'), text: tr('Le reste du stock suffit.')),
          ],
        ),
      if (d.rises.isNotEmpty && !searching) _rises(d.rises),
    ];
  }

  void _pickDays(int n) {
    setState(() => _days = n);
    unawaited(_reload());
  }

  Widget _section(String title, List<_Item> items, Set<int> ids, _Data d, {required bool main}) {
    final p = Palette.current, asked = {for (final i in d.forecast) i.id};
    final left = [
      for (final i in items)
        if (!ids.contains(i.id)) i,
    ];
    return Panel(
      gap: 0,
      padding: EdgeInsets.zero,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: left.length > 1 ? 44 : 30),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Semantics(header: true, child: Text(title, style: Txt.h2.copyWith(fontSize: 17))),
                      Text(_products(items.length), style: Txt.muted),
                    ],
                  ),
                ),
                if (left.length > 1) ...[
                  const SizedBox(width: 10),
                  if (main)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: Palette.yellow, foregroundColor: Palette.onYellow, iconColor: Palette.onYellow, minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 14)),
                      onPressed: () => _addAll(left, asked),
                      icon: const Icon(Symbols.playlist_add_rounded, size: 20),
                      label: Text(tr('Tout ajouter')),
                    )
                  else
                    Quiet(tr('Tout ajouter'), icon: Symbols.playlist_add_rounded, onTap: () => _addAll(left, asked)),
                ],
              ],
            ),
          ),
        ),
        for (final i in items) ...[
          Divider(height: 1, color: p.border),
          _row(i, d, ids.contains(i.id)),
        ],
      ],
    );
  }

  Widget _row(_Item i, _Data d, bool inOrder) {
    final p = Palette.current, q = inOrder ? _q(i) : i.proposal, money = i.amount(q);
    final rise = d.rises.where((r) => r['productId'] == i.id).firstOrNull;
    final amount = Text(money == null ? '–' : dt(money), style: Txt.strong.copyWith(fontSize: 15, color: inOrder ? null : p.inkSecondary));
    final Widget action = inOrder
        ? Stepper2(
            controller: _text(i),
            unit: i.stepUnit,
            tight: true,
            label: '${tr('Quantité à commander')} : ${i.name}',
            onStep: (by) => q + i.step * by <= 0 ? _remove(i) : _set(i, q + i.step * by),
            onChanged: (text) {
              final (value, error) = i.read(text);
              if (value != null && value > 0) return _set(i, value, write: false);
              setState(() => _errors[i.id] = error ?? tr('Écrivez une quantité.'));
            },
          )
        : Tooltip(
            message: '${tr('Ajouter à la commande')} : ${i.name}',
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(44, 48), backgroundColor: p.surfaceAlt, side: BorderSide(color: p.border), padding: const EdgeInsets.symmetric(horizontal: 8)),
              onPressed: () {
                setState(() => _add([i], {for (final f in d.forecast) f.id}));
                _draft.save(_state);
              },
              icon: const Icon(Symbols.add_rounded, size: 22),
              label: Text(amountOf(i.base(i.proposal), i.unit)),
            ),
          );
    final about = inOrder && i.packed && !i._plain ? tr('soit {0}', [amountOf(i.base(q), i.unit)]) : null;
    final problem = _errors[i.id] == null ? null : Problem(_errors[i.id]!);
    final Widget supplier = i.supplier == null
        ? InkWell(
            onTap: () => _choose(i, d),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                tr('Choisir le fournisseur'),
                style: Txt.muted.copyWith(color: p.isDark ? p.ink : Palette.blue, fontWeight: FontWeight.w600),
              ),
            ),
          )
        : Text(i.supplier!.name, style: Txt.muted);
    final tag = rise == null ? null : Tag(tr('Prix {0}', [ltr('+${percent((rise['percent'] as num).toDouble())}')]), mood: Mood.warn);
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(i.name, style: Txt.strong),
        supplier,
        ?tag,
      ],
    );
    return ColoredBox(
      key: ValueKey('order-${i.id}'),
      color: inOrder ? p.surfaceAlt : Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: LayoutBuilder(
          builder: (context, box) {
            final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
            // Assez large : tout tient sur une ligne
            if (box.maxWidth >= 640 * scale) {
              return Row(
                children: [
                  _thumb(i, 44),
                  const SizedBox(width: 12),
                  Expanded(child: name),
                  const SizedBox(width: 12),
                  SizedBox(width: 150 * scale, child: _cover(i)),
                  if (box.maxWidth >= 740 * scale) ...[
                    const SizedBox(width: 14),
                    SizedBox(
                      width: 78 * scale,
                      child: i.need == 0
                          ? null
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(i.unit == 'u' ? decimal(i.need, digits: 0) : amountOf(i.need, i.unit), style: Txt.strong.copyWith(fontSize: 14)),
                                Text(tr('prévus'), style: Txt.muted),
                              ],
                            ),
                    ),
                  ],
                  const SizedBox(width: 14),
                  SizedBox(
                    width: 186 * scale,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        action,
                        if (problem != null) problem else if (about != null) Text(about, textAlign: TextAlign.center, style: Txt.muted.copyWith(fontSize: 13)),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 100 * scale,
                    child: Align(alignment: AlignmentDirectional.centerEnd, child: amount),
                  ),
                ],
              );
            }
            final beside = box.maxWidth >= 300 * scale;
            final act = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                action,
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    [?about, money == null ? '–' : dt(money)].join(' · '),
                    textAlign: TextAlign.center,
                    style: Txt.muted.copyWith(fontSize: 13, color: inOrder ? p.ink : null),
                  ),
                ),
              ],
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _thumb(i, 40),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(i.name, style: Txt.strong),
                          // Le nom du fournisseur se lit sur le ticket et dans les filtres : ici, seulement s'il manque
                          if (i.supplier == null) Align(alignment: AlignmentDirectional.centerStart, child: supplier),
                          _cover(i),
                          ?tag,
                        ],
                      ),
                    ),
                    if (beside) ...[const SizedBox(width: 12), SizedBox(width: 158 * scale, child: act)],
                  ],
                ),
                if (!beside) Padding(padding: const EdgeInsets.only(top: 8), child: act),
                if (problem != null) Padding(padding: const EdgeInsets.only(top: 4), child: problem),
              ],
            );
          },
        ),
      ),
    );
  }

  /// La photo du produit, sinon son dessin sur un fond bleu ou jaune pâle.
  Widget _thumb(_Item i, double size) {
    final p = Palette.current;
    return DecoratedBox(
      decoration: BoxDecoration(color: p.isDark ? p.surfaceAlt : (i.id.isEven ? p.primarySoft : p.accentSoft), borderRadius: BorderRadius.circular(size * .26)),
      child: ProductThumb(i.name, size: size),
    );
  }

  /// Combien de temps le stock tient, en mots et en barre, et ce qu'il en reste.
  Widget _cover(_Item i) {
    final p = Palette.current, left = i.daysLeft;
    var rest = tr('Reste {0}', [amountOf(i.stock, i.unit)]);
    final String text;
    final double share;
    if (left != null) {
      text = _lasts(left);
      share = left / _days;
    } else if (i.need > 0) {
      text = _lasts(_days);
      share = 1;
    } else {
      text = rest;
      rest = tr('minimum {0}', [amountOf(i.min, i.unit)]);
      share = i.min <= 0 ? 1 : i.stock / i.min;
    }
    final urgent = left != null && left <= 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          text,
          style: Txt.muted.copyWith(color: urgent ? p.dangerInk : p.ink, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: share.clamp(0, 1).toDouble(),
              minHeight: 6,
              color: urgent ? p.danger : (share < .8 ? Palette.yellow : Palette.blueMid),
              backgroundColor: p.border,
            ),
          ),
        ),
        const SizedBox(height: 3),
        Text(rest, style: Txt.muted.copyWith(fontSize: 13)),
      ],
    );
  }

  static String _lasts(int days) => days == 0 ? tr('Manque dès aujourd\'hui') : (days == 1 ? tr('Tient 1 jour') : tr('Tient {0} jours', [days]));

  Widget _rises(List<Json> rises) => Panel(
    title: tr('Prix en hausse'),
    gap: 6,
    children: [
      Lines(
        children: [
          for (final r in rises)
            Line(
              title: r['product'] as String,
              sub: [
                tr('{0} au lieu de {1}', [dt(r['price'] as int), dt(r['previousPrice'] as int)]),
                if ((r['articles'] as List).isNotEmpty) tr('touche {0}', [(r['articles'] as List).cast<Json>().take(3).map((a) => '${a['article']} (+${dt(a['extraCost'] as int)})').join(', ')]),
              ].join(' · '),
              value: ltr('+${percent((r['percent'] as num).toDouble())}'),
            ),
        ],
      ),
    ],
  );

  // --- Le ticket « Ma commande »

  /// Un bon par fournisseur, chacun avec son envoi. [fixed] : hauteur de la page, le milieu défile et le total reste visible.
  Widget _ticket(List<List<_Item>> slips, List<Json> sent, _Data d, {required bool fixed}) {
    final total = slips.fold(0, (a, g) => a + _total(g, _q));
    final blocks = [
      for (final o in sent) _sentSlip(o),
      for (final (n, g) in slips.indexed) _slip(g, d, first: g.first.supplier != null && !slips.take(n).any((s) => s.first.supplier != null)),
    ];
    final Widget middle = blocks.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(tr('Ajoutez des produits : ils se rangent ici par fournisseur.'), style: Txt.muted),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (n, b) in blocks.indexed) ...[if (n > 0) const DashedRule(), b],
            ],
          );
    return PaperTicket(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: fixed ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(header: true, child: Text(tr('Ma commande'), style: Txt.h2)),
                  ),
                  if (slips.isNotEmpty) Text(_suppliers(slips.length), style: Txt.muted),
                ],
              ),
            ),
            const DashedRule(),
            if (fixed) Expanded(child: SingleChildScrollView(child: middle)) else middle,
            const DashedRule(),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: Text(sent.isEmpty ? tr('Total estimé HT') : tr('Reste à envoyer'), style: Txt.body)),
                Text(total == 0 ? '–' : dt(total), style: Txt.mid),
              ],
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: slips.isEmpty ? null : () => _shop(slips),
              icon: const Icon(Symbols.shopping_basket_rounded, size: 20),
              label: Text(tr('Je fais les courses')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _slipHead(String name, String total) => Row(
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      Expanded(
        child: Semantics(header: true, child: Text(name, style: Txt.strong)),
      ),
      const SizedBox(width: 8),
      Text(total, style: Txt.strong),
    ],
  );

  Widget _slip(List<_Item> items, _Data d, {required bool first}) {
    final s = items.first.supplier, p = Palette.current, total = _total(items, _q);
    final send = FilledButton.icon(
      style: p.isDark ? null : FilledButton.styleFrom(backgroundColor: Palette.blue, foregroundColor: Colors.white, iconColor: Colors.white),
      onPressed: () => s == null ? _choose(items.first, d) : _send(s, items),
      icon: Icon(s == null ? Symbols.contacts_rounded : Symbols.send_rounded, size: 20),
      label: Text(s == null ? tr('Choisir le fournisseur') : tr('Envoyer par WhatsApp')),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _slipHead(s?.name ?? tr('Fournisseur à choisir'), total == 0 ? '–' : dt(total)),
          for (final i in items)
            Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: i.name,
                      children: [
                        TextSpan(
                          text: '  ${amountOf(i.base(_q(i)), i.unit)}',
                          style: TextStyle(color: p.inkSecondary),
                        ),
                      ],
                    ),
                    style: Txt.body.copyWith(fontSize: 15),
                  ),
                ),
                Text(i.amount(_q(i)) == null ? '–' : dt(i.amount(_q(i))!), style: Txt.body.copyWith(fontSize: 15)),
                IconButton(
                  tooltip: '${tr('Enlever')} : ${i.name}',
                  constraints: const BoxConstraints(minWidth: 44, minHeight: 40),
                  padding: EdgeInsets.zero,
                  icon: Icon(Symbols.close_rounded, size: 18, color: p.inkSecondary),
                  onPressed: () => _remove(i),
                ),
              ],
            ),
          const SizedBox(height: 4),
          if (first) GuideTarget('purchase.send', child: send) else send,
        ],
      ),
    );
  }

  /// Un bon parti pendant cette visite : il reste sous les yeux, avec de quoi se raviser.
  Widget _sentSlip(Json o) {
    final p = Palette.current;
    final lines = (o['lines'] as List).cast<Json>();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _slipHead((o['supplier'] as Json?)?['name'] as String? ?? tr('Fournisseur à choisir'), _products(lines.length)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
            decoration: BoxDecoration(color: p.primarySoft, borderRadius: BorderRadius.circular(Radii.field)),
            child: Row(
              children: [
                Icon(Symbols.check_circle_rounded, size: 20, fill: 1, color: p.isDark ? p.ink : Palette.blue),
                const SizedBox(width: 8),
                Expanded(child: Text(tr('Commande envoyée'), style: Txt.h3)),
                Quiet(tr('Annuler'), onTap: () => unawaited(_cancel(o['id'] as int))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // --- En livraison

  Future<void> _waitingSheet(List<Json> orders) => openSheet<void>(
    context,
    title: tr('En attente de livraison'),
    builder: (c) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          onPressed: () {
            Navigator.pop(c);
            unawaited(_openList());
          },
          icon: const Icon(Symbols.checklist_rounded, size: 20),
          label: Text(tr('Cocher la liste de courses')),
        ),
        const SizedBox(height: 6),
        Lines(children: [for (final o in orders) _waiting(o, () => Navigator.pop(c))]),
      ],
    ),
  );

  Widget _waiting(Json o, VoidCallback close) {
    final supplier = (o['supplier'] as Json?)?['name'] as String?;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(supplier ?? tr('Fournisseur à choisir'), style: Txt.strong),
          Text(tr('Envoyée le {0}', [dateTime(o['sentAt'] as String)]), style: Txt.muted),
          const SizedBox(height: 6),
          for (final l in (o['lines'] as List).cast<Json>()) Pair(l['product'] as String? ?? l['designation'] as String? ?? '', amountOf(l['quantity'] as int, l['unit'] as String? ?? 'u')),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  close();
                  await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ScanScreen(order: (id: o['id'] as int, supplier: supplier))));
                  await _reload();
                },
                icon: const Icon(Symbols.inventory_rounded, size: 20),
                label: Text(tr('Réceptionner')),
              ),
              Quiet(
                tr('Annuler'),
                onTap: () {
                  close();
                  unawaited(_cancel(o['id'] as int));
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Jours de ventes à couvrir : quatre choix côte à côte, celui en cours en bleu.
class _DayPicker extends StatelessWidget {
  const _DayPicker({required this.value, required this.wide, required this.onPick});

  final int value;

  /// Largeur du contenu (ordinateur) au lieu de toute la ligne
  final bool wide;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    Widget choice(int n) {
      final on = n == value, label = n == 1 ? tr('Demain') : tr('{0} jours', [n]);
      return Semantics(
        button: true,
        selected: on,
        label: '${tr('Avoir assez pour')} : $label',
        excludeSemantics: true,
        child: Material(
          color: on ? Palette.blue : Colors.transparent,
          borderRadius: BorderRadius.circular(Radii.field),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: on ? null : () => onPick(n),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              alignment: wide ? null : Alignment.center,
              padding: EdgeInsets.symmetric(horizontal: wide ? 14 : 4, vertical: wide ? 11 : 4),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: Txt.h3.copyWith(color: on ? Colors.white : p.inkSecondary),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: p.border),
      ),
      child: Row(
        mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max,
        children: [
          for (final n in const [1, 3, 7, 14]) wide ? choice(n) : Expanded(child: choice(n)),
        ],
      ),
    );
  }
}
