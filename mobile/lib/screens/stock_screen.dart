import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/illustrations.dart';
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

/// Écran « Stock et pertes » : en-tête, indicateurs, tuiles d'action, produits filtrables
/// (liste ou grille, jauge de niveau) et panneau « À commander ».
class StockScreen extends StatefulWidget {
  const StockScreen({super.key});

  static String _methodNote(String method) => switch (method) {
    'wavg' => tr('Au prix moyen d\'achat'),
    'lifo' => tr('Au prix du dernier achat'),
    _ => tr('Au prix d\'achat'),
  };

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  var _loader = GlobalKey<LoaderState<Json>>();
  String _query = '';

  /// all, low, ou la clé d'une catégorie
  String _filter = 'all';
  String _sort = 'level';
  bool _grid = false;
  String _updated = nowTime();

  /// Import Excel ou CSV : Produit, Unité, Stock, Prix d'achat, Seuil, Fournisseur, Article vendu, Quantité par vente.
  Future<void> _importStock() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['xlsx', 'csv']);
    final f = files.firstOrNull;
    if (f == null || !mounted) return;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    final api = SessionScope.api(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: Space.m),
            Expanded(child: Text(tr('Import du stock en cours…'))),
          ],
        ),
      ),
    );
    try {
      final type = f.name.toLowerCase().endsWith('.csv') ? 'text/csv' : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      final r = await api.upload('/api/analytics/stock-import', [UploadPage(f.name, bytes, type)], const {}, 'file') as Json;
      if (!mounted) return;
      Navigator.of(context).pop();
      final missing = (r['missing'] as List).cast<String>();
      await showSuccess(
        context,
        tr('{0} produits en stock ({1} nouveaux), valeur {2}. Recettes de {3} articles de la carte, {4} fournisseurs ajoutés.', [
              '${r['products']}',
              '${r['created']}',
              dt(r['value'] as int),
              '${r['articles']}',
              '${r['suppliers']}',
            ]) +
            (missing.isEmpty ? '' : '\n${tr('Articles absents de la carte : {0}', [missing.join(', ')])}'),
      );
      _reload();
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      showError(context, e);
    }
  }

  void _reload() => setState(() {
    _loader = GlobalKey();
    _updated = nowTime();
  });

  /// Niveau par rapport au seuil : 1 = deux fois le seuil ou plus.
  static double level(Product p) {
    if (p.quantity <= 0) return 0;
    if (p.minThreshold <= 0) return 1;
    return (p.quantity / (p.minThreshold * 2)).clamp(0, 1).toDouble();
  }

  static Color levelColor(Product p) {
    final c = Palette.current;
    if (p.quantity <= 0) return c.danger;
    if (p.belowThreshold) return c.terracotta;
    if (p.minThreshold > 0 && p.quantity < p.minThreshold * 1.5) return c.accent;
    return c.success;
  }

  Future<void> _inventory(List<Product> products) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => InventoryScreen(products: products)));
    _reload();
  }

  Future<void> _loss(List<Product> products) async {
    final product = await showModalBottomSheet<Product>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ProductPicker(products: products),
    );
    if (product == null || !mounted) return;
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LossSheet(product: product),
    );
    if (done == true) _reload();
  }

  Future<void> _voice() async {
    final done = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const VoiceEntryScreen()));
    if (done == true) _reload();
  }

  Future<void> _handover() async {
    await openFeature(context, 'handover', const HandoverScreen());
    _reload();
  }

  Future<void> _order() => openFeature(context, 'purchase_order', const PurchaseOrderScreen());

  Future<void> _open(Product p) async {
    final changed = await showSidePanel<bool>(
      context,
      title: p.name,
      subtitle: productKind(p.name).label,
      builder: (_) => _ProductPanel(productId: p.id),
    );
    if (changed == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final me = SessionScope.of(context).me;
    final canHandover = me?.shows('handover') ?? true;
    final canOrder = me?.shows('purchase_order') ?? true;
    return Scaffold(
      appBar: backBar(context),
      body: Loader<Json>(
        key: _loader,
        load: () async => await api.get('/api/stock') as Json,
        builder: (context, data, reload) {
          final products = (data['products'] as List).cast<Json>().map(Product.fromJson).toList();
          final low = products.where((p) => p.belowThreshold || p.quantity < 0).toList();
          final kinds = <String, Kind>{for (final p in products) productKind(p.name).key: productKind(p.name)};
          final counts = <String, int>{};
          for (final p in products) {
            counts.update(productKind(p.name).key, (v) => v + 1, ifAbsent: () => 1);
          }
          final q = _query.toLowerCase();
          final shown = products.where((p) {
            if (q.isNotEmpty && !p.name.toLowerCase().contains(q)) return false;
            return switch (_filter) {
              'all' => true,
              'low' => p.belowThreshold || p.quantity < 0,
              _ => productKind(p.name).key == _filter,
            };
          }).toList();
          shown.sort(
            (a, b) => switch (_sort) {
              'name' => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              'quantity' => b.quantity.compareTo(a.quantity),
              'value' => b.value.compareTo(a.value),
              _ => level(a).compareTo(level(b)),
            },
          );
          final last = data['lastInventory'] as String?;
          return PageBody(
            children: [
              PageHeader(
                title: tr('Stock'),
                subtitle: '${tr('Mis à jour aujourd\'hui à {0}', [_updated])} · ${StockScreen._methodNote(data['valuationMethod'] as String)}',
                actions: [
                  GuideTarget(
                    'stock.inventory_button',
                    child: FilledButton.icon(onPressed: () => _inventory(products), icon: const Icon(Symbols.checklist_rounded, size: 20), label: Text(tr('Faire un inventaire'))),
                  ),
                  MoreMenu(
                    items: [
                      if (canOrder) MoreItem(Symbols.shopping_cart_rounded, tr('Commandes fournisseurs'), _order),
                      MoreItem(Symbols.restaurant_menu_rounded, tr('Carte, prix et seuils'), () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CatalogScreen()))),
                      if (me?.canManage ?? false) MoreItem(Symbols.upload_file_rounded, tr('Importer le stock et les recettes'), _importStock),
                      MoreItem(Symbols.refresh_rounded, tr('Actualiser'), _reload),
                    ],
                  ),
                ],
              ),
              GuideTarget(
                'stock.kpis',
                child: KpiStrip(
                  items: [
                    Kpi(label: tr('Valeur du stock'), money: data['totalValue'] as int, icon: Symbols.inventory_2_rounded, big: true, note: tr('au prix d\'achat')),
                    Kpi(
                      label: tr('Articles sous le seuil'),
                      value: ltr('${low.length}'),
                      icon: Symbols.warning_amber_rounded,
                      tone: low.isEmpty ? PillTone.success : PillTone.accent,
                      note: low.isEmpty ? tr('Tout est au-dessus du seuil') : tr('Touchez pour les voir'),
                      selected: _filter == 'low',
                      onTap: () => setState(() => _filter = _filter == 'low' ? 'all' : 'low'),
                    ),
                    Kpi(label: tr('Pertes du mois'), money: data['monthLosses'] as int? ?? 0, icon: Symbols.heart_broken_rounded, tone: PillTone.terracotta, note: tr('casse, périmé, offert')),
                    Kpi(
                      label: tr('Dernier inventaire'),
                      value: last == null ? tr('Jamais') : date(last),
                      icon: Symbols.event_available_rounded,
                      note: last == null ? tr('Faites-en un pour partir juste') : sinceDays(last),
                    ),
                  ],
                ),
              ),
              ActionGrid(
                children: [
                  ActionCard(guideId: 'stock.inventory', icon: Symbols.checklist_rounded, title: tr('Faire un inventaire'), sub: tr('Compter tout le stock'), onTap: () => _inventory(products)),
                  if (canHandover)
                    ActionCard(
                      guideId: 'stock.handover',
                      icon: Symbols.swap_horiz_rounded,
                      title: tr('Ce qui reste et la casse'),
                      sub: tr('Compter ce qui reste'),
                      tone: PillTone.success,
                      locked: me?.locked('handover') ?? false,
                      onTap: _handover,
                    ),
                  ActionCard(
                    guideId: 'stock.loss',
                    icon: Symbols.heart_broken_rounded,
                    title: tr('Déclarer une perte ou une casse'),
                    sub: tr('Verre cassé, produit jeté'),
                    tone: PillTone.terracotta,
                    onTap: () => _loss(products),
                  ),
                  ActionCard(guideId: 'stock.voice', icon: Symbols.mic_rounded, title: tr('Perte à la voix'), sub: tr('Dites-le, on l\'écrit'), voice: true, onTap: _voice),
                ],
              ),
              const SizedBox(height: Space.l),
              TwoPane(
                main: [
                  Text(tr('Produits'), style: TypeScale.h2),
                  const SizedBox(height: Space.s),
                  GuideTarget(
                    'stock.search',
                    child: ListToolbar(
                      hint: tr('Rechercher un produit'),
                      onSearch: (v) => setState(() => _query = v.trim()),
                      filters: [
                        FilterPill(label: tr('Tous'), count: products.length, selected: _filter == 'all', onTap: () => setState(() => _filter = 'all')),
                        FilterPill(label: tr('Sous le seuil'), icon: Symbols.warning_amber_rounded, count: low.length, selected: _filter == 'low', onTap: () => setState(() => _filter = 'low')),
                        for (final k in kinds.values) FilterPill(label: k.label, icon: k.icon, count: counts[k.key], selected: _filter == k.key, onTap: () => setState(() => _filter = k.key)),
                      ],
                      sorts: [('level', tr('Niveau (le plus bas d\'abord)')), ('name', tr('Nom')), ('quantity', tr('Quantité')), ('value', tr('Valeur'))],
                      sort: _sort,
                      onSort: (v) => setState(() => _sort = v),
                      grid: _grid,
                      onGrid: (v) => setState(() => _grid = v),
                    ),
                  ),
                  if (shown.isEmpty)
                    EmptyState(title: products.isEmpty ? tr('Aucun produit.') : tr('Aucun produit ne correspond.'), art: EmptyArt.notebook, compact: true)
                  else if (_grid)
                    ResponsiveGrid(phone: 2, tablet: 3, desktop: 3, children: [for (final p in shown) _ProductCard(p, onTap: () => _open(p))])
                  else
                    Surface(
                      padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xxs),
                      child: Column(
                        children: [
                          for (var i = 0; i < shown.length; i++) ...[if (i > 0) const Divider(height: 1), _ProductRow(shown[i], onTap: () => _open(shown[i]))],
                        ],
                      ),
                    ),
                ],
                side: [
                  GuideTarget(
                    'stock.to_order',
                    child: SideCard(
                      title: tr('À commander'),
                      icon: Symbols.shopping_cart_rounded,
                      tone: low.isEmpty ? PillTone.success : PillTone.accent,
                      action: canOrder && low.isNotEmpty ? FilledButton.icon(onPressed: _order, icon: const Icon(Symbols.send_rounded, size: 18), label: Text(tr('Préparer la commande'))) : null,
                      children: [
                        if (low.isEmpty) Text(tr('Rien à commander : tout est au-dessus du seuil.'), style: TypeScale.small),
                        for (final p in low.take(6))
                          InkWell(
                            onTap: () => _open(p),
                            borderRadius: BorderRadius.circular(Radii.field),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: Space.xs),
                              child: Row(
                                children: [
                                  ProductThumb(p.name, size: 30),
                                  const SizedBox(width: Space.s),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          p.name,
                                          style: TypeScale.plex(14, weight: FontWeight.w600),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        Text(tr('{0} · seuil {1}', [p.display, quantity(p.minThreshold, p.unit)]), style: TypeScale.small),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (low.length > 6) Text(tr('et {0} autres', [low.length - 6]), style: TypeScale.small),
                      ],
                    ),
                  ),
                  SideCard(
                    title: tr('Pertes du mois'),
                    icon: Symbols.heart_broken_rounded,
                    tone: PillTone.terracotta,
                    action: OutlinedButton.icon(onPressed: () => _loss(products), icon: const Icon(Symbols.add_rounded, size: 18), label: Text(tr('Déclarer une perte'))),
                    children: [
                      Amount(data['monthLosses'] as int? ?? 0, size: 24),
                      const SizedBox(height: Space.xxs),
                      Text(tr('Casse, produits jetés, périmés ou offerts depuis le 1er du mois. Le détail est dans la fiche de chaque produit.'), style: TypeScale.small),
                    ],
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

/// Ligne produit : pastille de catégorie, nom, jauge de niveau, quantité et valeur.
class _ProductRow extends StatelessWidget {
  const _ProductRow(this.p, {required this.onTap});

  final Product p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Palette.current;
    final color = _StockScreenState.levelColor(p);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.field),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.s),
        child: Row(
          children: [
            ProductThumb(p.name),
            const SizedBox(width: Space.s),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          p.name,
                          style: TypeScale.plex(15, weight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (p.belowThreshold || p.quantity < 0) ...[
                        const SizedBox(width: Space.xs),
                        StatusPill(p.quantity < 0 ? tr('Négatif') : tr('Sous le seuil'), tone: p.quantity < 0 ? PillTone.danger : PillTone.accent, dense: true),
                      ],
                    ],
                  ),
                  const SizedBox(height: Space.xxs),
                  Row(
                    children: [
                      Expanded(
                        child: LevelGauge(value: _StockScreenState.level(p), color: color, marker: p.minThreshold > 0 ? 0.5 : null),
                      ),
                      const SizedBox(width: Space.xs),
                      Text(p.minThreshold > 0 ? tr('seuil {0}', [quantity(p.minThreshold, p.unit)]) : tr('sans seuil'), style: TypeScale.small.copyWith(fontSize: 13)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.m),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  p.display,
                  style: TypeScale.number.copyWith(fontWeight: FontWeight.w600, color: p.quantity < 0 ? c.dangerInk : null),
                ),
                Text(dt(p.value), style: TypeScale.small),
              ],
            ),
            const SizedBox(width: Space.xxs),
            Icon(rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded, color: c.inkMuted),
          ],
        ),
      ),
    );
  }
}

/// Carte produit (vue grille).
class _ProductCard extends StatelessWidget {
  const _ProductCard(this.p, {required this.onTap});

  final Product p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final kind = productKind(p.name);
    return Surface(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProductThumb(p.name, size: 44),
              const Spacer(),
              if (p.belowThreshold || p.quantity < 0) StatusPill(tr('Sous le seuil'), tone: PillTone.accent, dense: true),
            ],
          ),
          const SizedBox(height: Space.s),
          Text(p.name, style: TypeScale.h3, maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(kind.label, style: TypeScale.small),
          const SizedBox(height: Space.s),
          Text(p.display, style: TypeScale.bricolage(22, weight: 700)),
          Text(dt(p.value), style: TypeScale.small),
          const SizedBox(height: Space.xs),
          LevelGauge(value: _StockScreenState.level(p), color: _StockScreenState.levelColor(p), marker: p.minThreshold > 0 ? 0.5 : null),
        ],
      ),
    );
  }
}

/// Détail d'un produit dans le panneau latéral : niveau, entrées / sorties / pertes, articles qui l'utilisent,
/// seuil modifiable, comptage en fin de service, mouvements.
class _ProductPanel extends StatefulWidget {
  const _ProductPanel({required this.productId});

  final int productId;

  @override
  State<_ProductPanel> createState() => _ProductPanelState();
}

class _ProductPanelState extends State<_ProductPanel> {
  var _loader = GlobalKey<LoaderState<(Json, List<Article>)>>();
  bool _changed = false;

  void _reload() => setState(() {
    _loader = GlobalKey();
    _changed = true;
  });

  Future<void> _threshold(Product p) async {
    final input = TextEditingController(text: p.minThreshold == 0 ? '' : countText(p.minThreshold, p.unit));
    final value = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Seuil d\'alerte : {0}', [p.name])),
        content: TextField(
          controller: input,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
          decoration: InputDecoration(labelText: tr('Alerter sous'), suffixText: countUnit(p.unit), helperText: tr('Laissez vide pour ne pas être alerté.')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Annuler'))),
          FilledButton(
            onPressed: () {
              final v = input.text.trim().isEmpty ? 0 : parseCount(input.text, p.unit);
              if (v != null) Navigator.pop(c, v);
            },
            child: Text(tr('Enregistrer')),
          ),
        ],
      ),
    );
    if (value == null || !mounted) return;
    try {
      await SessionScope.api(context).patch('/api/products/${p.id}', {'minThreshold': value});
      if (!mounted) return;
      showDone(context, tr('Seuil enregistré.'));
      _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final c = Palette.current;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Loader<(Json, List<Article>)>(
        key: _loader,
        load: () async {
          final r = await Future.wait([api.get('/api/stock/${widget.productId}/movements'), api.get('/api/articles').catchError((_) => <dynamic>[])]);
          return (r[0] as Json, (r[1] as List).cast<Json>().map(Article.fromJson).toList());
        },
        builder: (context, data, reload) {
          final (json, articles) = data;
          final product = Product.fromJson(json['product'] as Json);
          final movements = (json['movements'] as List).cast<Json>().map(Movement.fromJson).toList();
          int sum(String type) => movements.where((m) => m.type == type).fold(0, (a, m) => a + m.quantity.abs());
          final users = articles.where((a) => a.recipe.any((r) => r['productId'] == product.id)).toList();
          final me = SessionScope.of(context).me;
          return ListView(
            controller: PrimaryScrollController.maybeOf(context),
            padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.l, Space.xl),
            children: [
              Row(
                children: [
                  ProductThumb(product.name, size: 52),
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(product.display, style: TypeScale.bricolage(28, weight: 700)),
                        Text(tr('Valeur : {0}', [dt(product.value)]), style: TypeScale.small),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Space.s),
              LevelGauge(value: _StockScreenState.level(product), color: _StockScreenState.levelColor(product), height: 10, marker: product.minThreshold > 0 ? 0.5 : null),
              const SizedBox(height: Space.xs),
              Row(
                children: [
                  Expanded(child: Text(product.minThreshold > 0 ? tr('Seuil d\'alerte : {0}', [quantity(product.minThreshold, product.unit)]) : tr('Pas de seuil d\'alerte'), style: TypeScale.small)),
                  TextButton.icon(onPressed: () => _threshold(product), icon: const Icon(Symbols.edit_rounded, size: 18), label: Text(tr('Modifier'))),
                ],
              ),
              if (product.quantity < 0) Notice(tr('Stock négatif : une facture d\'achat manque probablement. Scannez-la pour corriger.'), tone: Tone.danger),
              const SizedBox(height: Space.s),
              Row(
                children: [
                  for (final (label, type, tone) in [(tr('Entrées'), 'purchase', PillTone.success), (tr('Sorties'), 'sale', PillTone.primary), (tr('Pertes'), 'loss', PillTone.terracotta)]) ...[
                    if (type != 'purchase') const SizedBox(width: Space.xs),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(Space.s),
                        decoration: BoxDecoration(color: StatusPill.colors(tone).$1, borderRadius: BorderRadius.circular(Radii.card)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(label, style: TypeScale.label.copyWith(color: StatusPill.colors(tone).$2)),
                            const SizedBox(height: Space.xxs),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(quantity(sum(type), product.unit), style: TypeScale.number.copyWith(fontWeight: FontWeight.w600)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: Space.m),
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  if (me?.shows('purchase_order') ?? true)
                    FilledButton.icon(
                      onPressed: () => openFeature(context, 'purchase_order', const PurchaseOrderScreen()),
                      icon: const Icon(Symbols.shopping_cart_rounded, size: 18),
                      label: Text(tr('Commander')),
                    ),
                  OutlinedButton.icon(
                    icon: const Icon(Symbols.heart_broken_rounded, size: 18),
                    label: Text(tr('Déclarer une perte')),
                    onPressed: () async {
                      final done = await showModalBottomSheet<bool>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => _LossSheet(product: product),
                      );
                      if (done == true) _reload();
                    },
                  ),
                ],
              ),
              const SizedBox(height: Space.s),
              Surface(
                padding: EdgeInsets.zero,
                child: SwitchListTile(
                  value: product.shiftCheck,
                  title: Text(tr('Compter à chaque fin de service')),
                  subtitle: Text(tr('Verres, chicha, charbon… : restant et casse notés à la fin de service.')),
                  onChanged: (v) async {
                    try {
                      await api.patch('/api/products/${product.id}', {'shiftCheck': v});
                      _reload();
                    } catch (e) {
                      if (context.mounted) showError(context, e);
                    }
                  },
                ),
              ),
              SectionTitle(tr('Articles qui l\'utilisent')),
              if (users.isEmpty)
                Text(tr('Aucun article de la carte n\'utilise ce produit.'), style: TypeScale.small)
              else
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  children: [
                    for (final a in users)
                      StatusPill(
                        '${a.name} · ${quantity(a.recipe.firstWhere((r) => r['productId'] == product.id)['quantity'] as int, product.unit)}',
                        tone: PillTone.neutral,
                        icon: Symbols.restaurant_menu_rounded,
                      ),
                  ],
                ),
              SectionTitle(tr('Mouvements')),
              if (movements.isEmpty) Text(tr('Aucun mouvement.'), style: TypeScale.small),
              for (final m in movements.take(60))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.xs),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(color: StatusPill.colors(_tone(m.type)).$1, shape: BoxShape.circle),
                        child: Icon(_icon(m.type), size: 18, color: StatusPill.colors(_tone(m.type)).$2),
                      ),
                      const SizedBox(width: Space.s),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(Movement.typeLabels[m.type] ?? m.type, style: TypeScale.plex(14, weight: FontWeight.w600)),
                            Text([date(m.date, weekday: true), if (m.reason != null) m.reason!].join(' · '), style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('${m.quantity > 0 ? '+' : ''}${quantity(m.quantity, product.unit)}', style: TypeScale.number.copyWith(color: m.quantity >= 0 ? c.successInk : null)),
                          Text(dt(m.value), style: TypeScale.small),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  static PillTone _tone(String type) => switch (type) {
    'purchase' => PillTone.success,
    'loss' => PillTone.terracotta,
    'inventory' => PillTone.accent,
    _ => PillTone.primary,
  };

  static IconData _icon(String type) => switch (type) {
    'purchase' => Symbols.local_shipping_rounded,
    'loss' => Symbols.heart_broken_rounded,
    'inventory' => Symbols.checklist_rounded,
    _ => Symbols.point_of_sale_rounded,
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
      appBar: PageBar(title: Text(tr('Produit'))),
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
      appBar: PageBar(title: Text(tr('Inventaire'))),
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
                              style: TextStyle(color: AppColors.danger, fontSize: 13, fontWeight: FontWeight.w600),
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
      appBar: PageBar(title: Text(tr('Écarts d\'inventaire'))),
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

/// Vignette d'un produit du stock : sa photo d'illustration quand il y en a une, sinon la pastille de sa catégorie.
class ProductThumb extends StatelessWidget {
  const ProductThumb(this.name, {super.key, this.size = 40});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final key = Illustrations.product(name);
    final dot = KindDot(productKind(name), size: size);
    if (key == null) return dot;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.3),
      child: SizedBox(
        width: size,
        height: size,
        child: Image.network(Illustrations.url(SessionScope.api(context).baseUrl, key), fit: BoxFit.cover, errorBuilder: (_, _, _) => dot),
      ),
    );
  }
}
