import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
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
/// Les ventes prévues proposent les quantités ; ce qu'elles annoncent en plus reste à part, à ajouter soi-même.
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
  final _texts = <int, TextEditingController>{};
  final _errors = <int, String>{};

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
      _texts.clear();
    });
  }

  @override
  void dispose() {
    _draft.flush(_state);
    for (final t in _texts.values) {
      t.dispose();
    }
    super.dispose();
  }

  Json _state() => {
    'quantities': {for (final e in _quantities.entries) '${e.key}': e.value},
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
        if (_quantities[i.id] != 0 && (i.toOrder || (widget.withForecast && i.need > 0) || _quantities.containsKey(i.id))) i,
    ];
  }

  int _q(_Item i) => _quantities[i.id] ?? i.proposal;

  TextEditingController _text(_Item i) => _texts.putIfAbsent(i.id, () => TextEditingController(text: i.text(_q(i))));

  void _set(_Item i, int q, {bool write = true}) {
    setState(() {
      _quantities[i.id] = q;
      _errors.remove(i.id);
      if (write) _text(i).text = i.text(q);
    });
    _draft.save(_state);
  }

  void _remove(_Item i) {
    final before = _quantities[i.id];
    setState(() {
      _quantities[i.id] = 0;
      _errors.remove(i.id);
      _texts.remove(i.id);
    });
    _draft.save(_state);
    showDone(
      context,
      '${tr('Enlevé de la commande')} : ${i.name}',
      onUndo: () {
        if (!mounted) return;
        setState(() => before == null || before == 0 ? _quantities.remove(i.id) : _quantities[i.id] = before);
        _draft.save(_state);
      },
    );
  }

  void _add(_Item i) => _set(i, i.proposal);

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

  void _addSheet(_Data d, List<_Item> kept) {
    final taken = {for (final i in kept) i.id};
    final forecast = {for (final i in d.forecast) i.id: i};
    openSheet<void>(
      context,
      title: tr('Ajouter un produit'),
      builder: (c) => _AddList(
        products: [
          for (final p in d.stock)
            if (!taken.contains(p.id) && p.ordered == 0) p,
        ],
        onPick: (p) {
          Navigator.pop(c);
          _add(forecast[p.id] ?? _Item.fromStock(p, d.suppliers.where((s) => s.id == p.supplierId).firstOrNull));
        },
      ),
    );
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
  Future<bool> _checked(List<_Item> items) async {
    if (items.any((i) => _errors.containsKey(i.id))) {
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
      final first = keys.where((k) => k != 0).firstOrNull;
      final side = _side(data, kept);
      return BandPage(
        title: tr('Produits à commander'),
        onRefresh: _reload,
        actions: [
          if (first != null)
            BandAction(
              icon: Symbols.send_rounded,
              label: tr('Envoyer à {0}', [groups[first]!.first.supplier!.name]),
              primary: true,
              guideId: 'purchase.send',
              onTap: () => _send(groups[first]!.first.supplier, groups[first]!),
            )
          else if (kept.isEmpty)
            BandAction(icon: Symbols.add_rounded, label: tr('Ajouter un produit'), primary: true, onTap: () => _addSheet(data, kept)),
          if (kept.isNotEmpty)
            BandAction(icon: Symbols.shopping_basket_rounded, label: tr('Liste de courses'), onTap: () => _shop([for (final k in keys) groups[k]!]))
          else if (data.waiting.isNotEmpty)
            BandAction(icon: Symbols.shopping_basket_rounded, label: tr('Liste de courses'), onTap: _openList),
        ],
        children: [
          SideBySide(
            flex: const (8, 5),
            follow: false,
            main: Stack2(
              children: [
                if (kept.isEmpty)
                  Panel(
                    children: [Blank(icon: Symbols.task_alt_rounded, title: data.waiting.isEmpty ? tr('Rien à commander') : tr('Tout est commandé'))],
                  )
                else ...[
                  for (final k in keys) _slip(groups[k]!, data, first: k == first),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(onPressed: () => _addSheet(data, kept), icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Ajouter un produit'))),
                  ),
                ],
              ],
            ),
            side: Stack2(children: side),
          ),
        ],
      );
    },
  );

  /// Un bon : le fournisseur, ses lignes, le total.
  Widget _slip(List<_Item> items, _Data data, {required bool first}) {
    final s = items.first.supplier, p = Palette.current;
    final total = _total(items, _q);
    return Panel(
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(header: true, child: Text(s?.name ?? tr('Fournisseur à choisir'), style: Txt.h2)),
            ),
            if (s == null)
              OutlinedButton(onPressed: () => _choose(items.first, data), child: Text(tr('Choisir')))
            else if (s.phone != null)
              Text(ltr(s.phone!), style: Txt.body.copyWith(color: p.inkSecondary)),
          ],
        ),
        Lines(children: [for (final i in items) _line(i, data)]),
        Divider(height: 1, color: p.border),
        Row(
          children: [
            Expanded(child: Text(tr('Total estimé HT'), style: Txt.body)),
            Text(total == 0 ? '–' : dt(total), style: Txt.strong.copyWith(fontSize: 18)),
          ],
        ),
        if (!first)
          OutlinedButton.icon(
            onPressed: s == null ? null : () => _send(s, items),
            icon: const Icon(Symbols.send_rounded, size: 20),
            label: Text(s == null ? tr('Choisissez le fournisseur') : tr('Envoyer ce bon')),
          ),
      ],
    );
  }

  Widget _line(_Item i, _Data data) {
    final q = _q(i), money = i.amount(q), p = Palette.current;
    final about = i.packed && !i._plain ? tr('soit {0}', [amountOf(i.base(q), i.unit)]) : null;
    final stepper = Stepper2(
      controller: _text(i),
      unit: i.unitLabel,
      label: '${tr('Quantité à commander')} : ${i.name}',
      onStep: (by) => q + i.step * by <= 0 ? _remove(i) : _set(i, q + i.step * by),
      onChanged: (text) {
        final (value, error) = i.read(text);
        if (value != null && value > 0) return _set(i, value, write: false);
        setState(() => _errors[i.id] = error ?? tr('Écrivez une quantité.'));
      },
    );
    final amount = Text(money == null ? '–' : dt(money), textAlign: TextAlign.end, style: Txt.strong);
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(i.name, style: Txt.strong),
        Text(tr('Reste {0}, minimum {1}', [amountOf(i.stock, i.unit), amountOf(i.min, i.unit)]), style: Txt.muted),
        if (i.daysLeft != null)
          Text(
            _lasts(i.daysLeft!),
            style: Txt.muted.copyWith(color: i.daysLeft! <= 1 ? p.dangerInk : p.warningInk, fontWeight: FontWeight.w600),
          ),
      ],
    );
    final remove = IconButton(
      tooltip: '${tr('Enlever')} : ${i.name}',
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      icon: const Icon(Symbols.close_rounded, size: 22),
      onPressed: () => _remove(i),
    );
    final under = _errors[i.id] != null
        ? Problem(_errors[i.id]!)
        : about != null
        ? Text(about, style: Txt.muted)
        : null;
    return Padding(
      key: ValueKey('order-${i.id}'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
          // Assez large : tout tient sur une ligne
          if (box.maxWidth >= 580 * scale) {
            return Row(
              children: [
                ProductThumb(i.name, size: 44),
                const SizedBox(width: 12),
                Expanded(child: name),
                const SizedBox(width: 12),
                SizedBox(
                  width: 206 * scale,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      stepper,
                      if (under != null) ...[const SizedBox(height: 4), under],
                    ],
                  ),
                ),
                SizedBox(width: 112 * scale, child: amount),
                remove,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ProductThumb(i.name, size: 44),
                  const SizedBox(width: 12),
                  Expanded(child: name),
                  remove,
                ],
              ),
              const SizedBox(height: 8),
              if (box.maxWidth < 330 * scale) ...[
                stepper,
                const SizedBox(height: 6),
                amount,
              ] else
                Row(
                  children: [
                    SizedBox(width: 224 * scale, child: stepper),
                    const SizedBox(width: 12),
                    Expanded(child: amount),
                  ],
                ),
              if (under != null) ...[const SizedBox(height: 4), under],
            ],
          );
        },
      ),
    );
  }

  static String _lasts(int days) => days == 0 ? tr('Manque dès aujourd\'hui') : (days == 1 ? tr('Tient 1 jour') : tr('Tient {0} jours', [days]));

  List<Widget> _side(_Data d, List<_Item> kept) {
    final taken = {for (final i in kept) i.id};
    final forecast = [
      for (final i in d.forecast)
        if (!i.toOrder && !taken.contains(i.id)) i,
    ];
    final planned = {for (final i in forecast) i.id};
    final near = [
      for (final p in d.stock)
        if (p.minThreshold > 0 && p.quantity >= p.minThreshold && p.quantity < p.minThreshold * 1.5 && p.ordered == 0 && !taken.contains(p.id) && !planned.contains(p.id)) p,
    ];
    Widget add(String name, String sub, VoidCallback onTap) => Line(
      title: name,
      sub: sub,
      trailing: IconButton(
        tooltip: '${tr('Ajouter à la commande')} : $name',
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        icon: const Icon(Symbols.add_rounded, size: 24),
        onPressed: onTap,
      ),
    );
    return [
      if (d.waiting.isNotEmpty)
        Panel(
          title: tr('En attente de livraison'),
          children: [
            OutlinedButton.icon(onPressed: _openList, icon: const Icon(Symbols.checklist_rounded, size: 20), label: Text(tr('Cocher la liste de courses'))),
            Lines(children: [for (final o in d.waiting) _waiting(o)]),
          ],
        ),
      if (near.isNotEmpty)
        Panel(
          title: tr('Proches du minimum'),
          gap: 6,
          children: [
            Lines(
              children: [
                for (final p in near)
                  add(
                    p.name,
                    tr('Reste {0}, minimum {1}', [amountOf(p.quantity, p.unit), amountOf(p.minThreshold, p.unit)]),
                    () => _add(_Item.fromStock(p, d.suppliers.where((s) => s.id == p.supplierId).firstOrNull)),
                  ),
              ],
            ),
          ],
        ),
      Panel(
        title: tr('Selon les ventes prévues'),
        children: [
          Choices<int>(
            options: [
              for (final n in const [1, 3, 7, 14]) (n, n == 1 ? tr('Demain') : tr('{0} jours', [n])),
            ],
            value: _days,
            onPick: (n) {
              setState(() {
                _days = n;
                // Une quantité jamais touchée suit la nouvelle prévision
                _texts.removeWhere((id, _) => !_quantities.containsKey(id));
              });
              unawaited(_reload());
            },
          ),
          if (forecast.isEmpty)
            Text(tr('Le reste du stock suffit.'), style: Txt.body.copyWith(color: Palette.current.inkSecondary))
          else
            Lines(
              children: [
                for (final i in forecast)
                  add(
                    i.name,
                    [
                      tr('Reste {0}', [amountOf(i.stock, i.unit)]),
                      if (i.daysLeft != null) _lasts(i.daysLeft!) else tr('ventes : {0}', [amountOf(i.need, i.unit)]),
                    ].join(', '),
                    () => _add(i),
                  ),
              ],
            ),
        ],
      ),
      if (d.rises.isNotEmpty)
        Panel(
          title: tr('Prix en hausse'),
          gap: 6,
          children: [
            Lines(
              children: [
                for (final r in d.rises)
                  Line(
                    title: r['product'] as String,
                    sub: [
                      tr('{0} au lieu de {1}', [dt(r['price'] as int), dt(r['previousPrice'] as int)]),
                      if ((r['articles'] as List).isNotEmpty) tr('touche {0}', [(r['articles'] as List).cast<Json>().take(3).map((a) => '${a['article']} (+${dt(a['extraCost'] as int)})').join(', ')]),
                    ].join(' · '),
                    value: '+${percent((r['percent'] as num).toDouble())}',
                  ),
              ],
            ),
          ],
        ),
    ];
  }

  Widget _waiting(Json o) {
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
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => ScanScreen(order: (id: o['id'] as int, supplier: supplier))));
                  await _reload();
                },
                icon: const Icon(Symbols.inventory_rounded, size: 20),
                label: Text(tr('Réceptionner')),
              ),
              Quiet(tr('Annuler'), onTap: () => unawaited(_cancel(o['id'] as int))),
            ],
          ),
        ],
      ),
    );
  }
}

/// Produits à ajouter, avec une recherche quand la liste est longue.
class _AddList extends StatefulWidget {
  const _AddList({required this.products, required this.onPick});

  final List<Product> products;
  final ValueChanged<Product> onPick;

  @override
  State<_AddList> createState() => _AddListState();
}

class _AddListState extends State<_AddList> {
  String _query = '';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (widget.products.length >= 10) ...[SearchBox(label: tr('Chercher un produit'), onChanged: (v) => setState(() => _query = v)), const SizedBox(height: 8)],
      Lines(
        children: [
          for (final p in widget.products)
            if (matches(p.name, _query)) Line(title: p.name, sub: tr('Reste {0}', [amountOf(p.quantity, p.unit)]), lead: ProductThumb(p.name, size: 44), arrow: false, onTap: () => widget.onPick(p)),
        ],
      ),
    ],
  );
}
