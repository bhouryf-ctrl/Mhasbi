import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'catalog_screen.dart';
import 'handover_screen.dart';
import 'purchase_order_screen.dart';
import 'subscription_screen.dart';
import 'voice_screen.dart';

class StockScreen extends StatelessWidget {
  const StockScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Stock')),
        actions: [
          if (SessionScope.of(context).me?.shows('purchase_order') ?? true)
            IconButton(tooltip: tr('Commande fournisseurs'), icon: const Icon(Symbols.shopping_cart_rounded), onPressed: () => openFeature(context, 'purchase_order', const PurchaseOrderScreen())),
          IconButton(
            tooltip: tr('Carte, prix et seuils'),
            icon: const Icon(Symbols.restaurant_menu_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CatalogScreen())),
          ),
        ],
      ),
      body: Loader<Json>(
        load: () async => await api.get('/api/stock') as Json,
        builder: (context, data, reload) {
          final products = (data['products'] as List).cast<Json>().map(Product.fromJson).toList();
          return ScreenList(
            children: [
              StatCard(label: tr('Valeur du stock'), value: dt(data['totalValue'] as int), note: _methodNote(data['valuationMethod'] as String)),
              FilledButton.icon(
                icon: const Icon(Symbols.checklist_rounded),
                label: Text(tr('Faire un inventaire')),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => InventoryScreen(products: products)));
                  reload();
                },
              ),
              if (SessionScope.of(context).me?.shows('handover') ?? true) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: Icon((SessionScope.of(context).me?.locked('handover') ?? false) ? Symbols.lock_rounded : Symbols.swap_horiz_rounded),
                  label: Text(tr('Fin de service')),
                  onPressed: () async {
                    await openFeature(context, 'handover', const HandoverScreen());
                    reload();
                  },
                ),
              ],
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Symbols.delete_rounded),
                label: Text(tr('Déclarer une perte ou une casse')),
                onPressed: () async {
                  final product = await showModalBottomSheet<Product>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => _ProductPicker(products: products),
                  );
                  if (product == null || !context.mounted) return;
                  final done = await showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => _LossSheet(product: product),
                  );
                  if (done == true) reload();
                },
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Symbols.mic_none_rounded),
                label: Text(tr('Déclarer une perte à la voix')),
                onPressed: () async {
                  final done = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const VoiceEntryScreen()));
                  if (done == true) reload();
                },
              ),
              SectionTitle(tr('Produits')),
              RowsCard(
                empty: tr('Aucun produit.'),
                children: [
                  for (final p in products)
                    InfoRow(
                      label: p.name,
                      sub: p.minThreshold > 0 ? tr('Seuil : {0}', [quantity(p.minThreshold, p.unit)]) : null,
                      value: p.display,
                      valueSub: dt(p.value),
                      valueColor: p.quantity < 0 ? AppColors.danger : (p.belowThreshold ? AppColors.warn : null),
                      leading: Icon(
                        p.belowThreshold || p.quantity < 0 ? Symbols.warning_amber_rounded : Symbols.inventory_2_rounded,
                        color: p.belowThreshold || p.quantity < 0 ? AppColors.warn : AppColors.muted,
                      ),
                      onTap: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => ProductScreen(productId: p.id)));
                        reload();
                      },
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  static String _methodNote(String method) => switch (method) {
    'wavg' => tr('Au prix moyen d\'achat'),
    'lifo' => tr('Au prix du dernier achat'),
    _ => tr('Au prix d\'achat'),
  };
}

/// Choisir le produit perdu ou cassé, avec une recherche.
class _ProductPicker extends StatefulWidget {
  const _ProductPicker({required this.products});

  final List<Product> products;

  @override
  State<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<_ProductPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.toLowerCase();
    final shown = widget.products.where((p) => p.name.toLowerCase().contains(q)).toList();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .8,
      builder: (context, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _query = v.trim()),
              decoration: InputDecoration(isDense: true, labelText: tr('Quel produit ?'), prefixIcon: const Icon(Symbols.search_rounded)),
            ),
          ),
          Expanded(
            child: ListView(
              controller: scroll,
              children: [for (final p in shown) ListTile(title: Text(p.name), subtitle: Text(p.display), onTap: () => Navigator.pop(context, p))],
            ),
          ),
        ],
      ),
    );
  }
}

/// Fiche produit : historique des mouvements et déclaration de perte.
class ProductScreen extends StatefulWidget {
  const ProductScreen({super.key, required this.productId});

  final int productId;

  @override
  State<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends State<ProductScreen> {
  final _loader = GlobalKey<LoaderState<Json>>();

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Produit'))),
      body: Loader<Json>(
        key: _loader,
        load: () async => await api.get('/api/stock/${widget.productId}/movements') as Json,
        builder: (context, data, reload) {
          final product = Product.fromJson(data['product'] as Json);
          final movements = (data['movements'] as List).cast<Json>().map(Movement.fromJson).toList();
          return ScreenList(
            children: [
              Text(product.name, style: AppText.h1.copyWith(fontSize: 24)),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: StatCard(compact: true, label: tr('En stock'), value: product.display),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: StatCard(compact: true, label: tr('Valeur'), value: dt(product.value)),
                  ),
                ],
              ),
              Card(
                child: SwitchListTile(
                  value: product.shiftCheck,
                  title: Text(tr('Compter à chaque fin de service')),
                  subtitle: Text(tr('Verres, chicha, charbon… : restant et casse notés à la fin de service.')),
                  onChanged: (v) async {
                    try {
                      await api.patch('/api/products/${product.id}', {'shiftCheck': v});
                      reload();
                    } catch (e) {
                      if (context.mounted) showError(context, e);
                    }
                  },
                ),
              ),
              if (product.quantity < 0) Notice(tr('Stock négatif : une facture d\'achat manque probablement. Scannez-la pour corriger.'), tone: Tone.danger),
              OutlinedButton.icon(
                icon: const Icon(Symbols.delete_rounded),
                label: Text(tr('Déclarer une perte ou une casse')),
                onPressed: () async {
                  final done = await showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => _LossSheet(product: product),
                  );
                  if (done == true) reload();
                },
              ),
              SectionTitle(tr('Mouvements')),
              RowsCard(
                empty: tr('Aucun mouvement.'),
                children: [
                  for (final m in movements)
                    InfoRow(
                      label: Movement.typeLabels[m.type] ?? m.type,
                      sub: [date(m.date, weekday: true), if (m.reason != null) m.reason!].join(' · '),
                      value: '${m.quantity > 0 ? '+' : ''}${quantity(m.quantity, product.unit)}',
                      valueSub: dt(m.value),
                      valueColor: m.quantity >= 0 ? AppColors.ok : null,
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LossSheet extends StatefulWidget {
  const _LossSheet({required this.product});

  final Product product;

  @override
  State<_LossSheet> createState() => _LossSheetState();
}

class _LossSheetState extends State<_LossSheet> {
  final _form = GlobalKey<FormState>();
  final _quantity = TextEditingController();
  final _reason = TextEditingController(text: tr('Casse'));

  @override
  Widget build(BuildContext context) {
    final unit = widget.product.unit;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Perte : {0}', [widget.product.name]), style: AppText.h2),
            const SizedBox(height: 16),
            TextFormField(
              controller: _quantity,
              autofocus: true,
              keyboardType: TextInputType.numberWithOptions(decimal: unit != 'u'),
              inputFormatters: [FilteringTextInputFormatter.allow(unit == 'u' ? RegExp(r'[0-9]') : RegExp(r'[0-9,.]'))],
              decoration: InputDecoration(labelText: tr('Quantité perdue'), suffixText: countUnit(unit)),
              validator: (v) => (parseCount(v ?? '', unit) ?? 0) > 0 ? null : tr('Quantité positive attendue'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final r in [tr('Casse'), tr('Périmé'), tr('Renversé'), tr('Offert')]) ChoiceChip(label: Text(r), selected: _reason.text == r, onSelected: (_) => setState(() => _reason.text = r)),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _reason,
              decoration: InputDecoration(labelText: tr('Motif')),
              validator: (v) => (v ?? '').trim().isEmpty ? tr('Motif obligatoire') : null,
            ),
            const SizedBox(height: 16),
            ActionButton(
              label: tr('Enregistrer la perte'),
              onPressed: () async {
                if (!_form.currentState!.validate()) return;
                final sent = await SessionScope.api(
                  context,
                ).postOrQueue('/api/stock/${widget.product.id}/losses', {'quantity': parseCount(_quantity.text, unit), 'reason': _reason.text.trim()}, label: tr('Perte : {0}', [widget.product.name]));
                if (!context.mounted) return;
                if (sent == null) showSavedOffline(context);
                Navigator.pop(context, true);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Inventaire : le gérant saisit ce qu'il compte, l'application calcule les écarts.
class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, required this.products});

  final List<Product> products;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  late final Map<int, TextEditingController> _counts = {for (final p in widget.products) p.id: TextEditingController()};
  final _search = TextEditingController();

  /// all, low (sous le seuil), todo (pas encore comptés), done (comptés)
  var _filter = 'all';
  Json? _result;

  @override
  void dispose() {
    for (final c in _counts.values) {
      c.dispose();
    }
    _search.dispose();
    super.dispose();
  }

  bool _counted(Product p) => _counts[p.id]!.text.trim().isNotEmpty;

  List<Product> get _shown {
    final q = _search.text.trim().toLowerCase();
    return [
      for (final p in widget.products)
        if ((q.isEmpty || p.name.toLowerCase().contains(q)) &&
            switch (_filter) {
              'low' => p.belowThreshold,
              'todo' => !_counted(p),
              'done' => _counted(p),
              _ => true,
            })
          p,
    ];
  }

  Future<void> _submit() async {
    final counts = <Json>[];
    for (final p in widget.products) {
      final text = _counts[p.id]!.text.trim();
      if (text.isEmpty) continue;
      final value = parseCount(text, p.unit);
      if (value == null) {
        throw ApiException(0, [
          tr('« {0} » : quantité illisible.', [p.name]),
        ]);
      }
      counts.add({'productId': p.id, 'counted': value});
    }
    if (counts.isEmpty) {
      showDone(context, tr('Saisissez au moins une quantité comptée.'));
      return;
    }
    final result = await SessionScope.api(context).post('/api/inventory', {'counts': counts}) as Json;
    setState(() => _result = result);
  }

  @override
  Widget build(BuildContext context) {
    if (_result != null) return _ResultView(result: _result!);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Inventaire'))),
      body: ScreenList(
        bottom: 100,
        children: [
          Notice(tr('Comptez ce qui est réellement en réserve. Laissez vide un produit non compté.'), tone: Tone.info, icon: Symbols.info_rounded),
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Symbols.search_rounded),
              labelText: tr('Rechercher un produit'),
              suffixIcon: _search.text.isEmpty ? null : IconButton(icon: const Icon(Symbols.close_rounded), onPressed: () => setState(_search.clear)),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (key, label) in [
                ('all', tr('Tous')),
                ('low', tr('Sous le seuil')),
                ('todo', tr('À compter')),
                ('done', tr('Comptés ({0}/{1})', [widget.products.where(_counted).length, widget.products.length])),
              ])
                ChoiceChip(label: Text(label), selected: _filter == key, onSelected: (_) => setState(() => _filter = key)),
            ],
          ),
          if (_shown.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(tr('Aucun produit ne correspond.'), style: TextStyle(color: AppColors.muted)),
              ),
            ),
          for (final p in _shown)
            Card(
              key: ValueKey(p.id),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(tr('Théorique : {0}', [p.display]), style: TextStyle(color: AppColors.muted, fontSize: 13)),
                          if (p.belowThreshold)
                            Text(
                              tr('Sous le seuil'),
                              style: TextStyle(color: AppColors.danger, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 130,
                      child: TextField(
                        controller: _counts[p.id],
                        onChanged: (text) {
                          // Le compteur « Comptés » suit la saisie ; la ligne reste affichée tant qu'on écrit
                          if (_filter == 'all' || _filter == 'low') setState(() {});
                        },
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
                        decoration: InputDecoration(labelText: tr('Compté'), suffixText: countUnit(p.unit)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      bottomSheet: Container(
        color: AppColors.bg,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: ActionButton(label: tr('Valider l\'inventaire'), icon: Symbols.check_rounded, onPressed: _submit),
      ),
    );
  }
}

class _ResultView extends StatelessWidget {
  const _ResultView({required this.result});

  final Json result;

  @override
  Widget build(BuildContext context) {
    final gaps = (result['gaps'] as List).cast<Json>();
    final total = result['totalGapValue'] as int;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Écarts d\'inventaire'))),
      body: ScreenList(
        children: [
          StatCard(
            label: tr('Écart total valorisé'),
            value: dt(total, sign: true),
            note: total < 0 ? tr('Manque par rapport au stock théorique') : (total > 0 ? tr('Surplus par rapport au stock théorique') : tr('Aucun écart')),
            noteColor: total < 0 ? AppColors.danger : AppColors.ok,
          ),
          RowsCard(
            children: [
              for (final g in gaps)
                InfoRow(
                  label: g['product'] as String,
                  sub: tr('Compté {0} · théorique {1}', [quantity(g['counted'] as int, g['unit'] as String), quantity(g['theoretical'] as int, g['unit'] as String)]),
                  value: '${(g['gap'] as int) > 0 ? '+' : ''}${quantity(g['gap'] as int, g['unit'] as String)}',
                  valueSub: dt(g['value'] as int, sign: true),
                  valueColor: (g['gap'] as int) < 0 ? AppColors.danger : ((g['gap'] as int) > 0 ? AppColors.ok : null),
                ),
            ],
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Terminer'))),
        ],
      ),
    );
  }
}
