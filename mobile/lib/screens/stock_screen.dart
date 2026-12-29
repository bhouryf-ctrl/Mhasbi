import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/offline.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'catalog_screen.dart';
import 'inventory_screen.dart';
import 'purchase_order_screen.dart';
import 'scan_screen.dart';
import 'shelf_parts.dart';
import 'subscription_screen.dart';
import 'voice_screen.dart';

export 'shelf_parts.dart' show ProductThumb;

/// « Stock et pertes » : ce qu'il faut commander, ce qui est commandé, les pertes du jour, puis le reste.
/// Ordinateur : la fiche du produit choisi à droite ; téléphone : dans une feuille.
class StockScreen extends StatefulWidget {
  const StockScreen({super.key, this.refresh = 0});

  /// Change quand l'onglet redevient visible : le stock est relu
  final int refresh;

  @override
  State<StockScreen> createState() => _StockScreenState();
}

/// Parties de la liste, dans leur ordre d'urgence.
enum _Part { order, coming, losses }

class _StockScreenState extends State<StockScreen> {
  final _loader = GlobalKey<BandLoaderState<Json>>();
  String _query = '';
  int? _selected;

  /// Partie de la liste affichée seule ; null : tout
  _Part? _only;

  /// Change à chaque mise à jour : la fiche relit ses mouvements
  int _version = 0;

  late final OfflineStatus _status = SessionScope.api(context).status;

  @override
  void initState() {
    super.initState();
    _status.addListener(_redraw);
  }

  @override
  void didUpdateWidget(StockScreen old) {
    super.didUpdateWidget(old);
    if (old.refresh != widget.refresh) WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
  }

  @override
  void dispose() {
    _status.removeListener(_redraw);
    super.dispose();
  }

  /// Les pertes en attente d'envoi suivent le réseau
  void _redraw() {
    if (mounted) setState(() {});
  }

  Future<void> _reload() async {
    await _loader.currentState?.reload();
    if (mounted) setState(() => _version++);
  }

  Future<void> _go(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    await _reload();
  }

  Future<void> _feature(String feature, Widget screen) async {
    await openFeature(context, feature, screen);
    await _reload();
  }

  /// Import Excel ou CSV : Produit, Unité, Stock, Prix d'achat, Seuil, Fournisseur, Article vendu, Quantité par vente.
  Future<void> _import() async {
    final f = (await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['xlsx', 'csv'])).firstOrNull;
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
        tr('{0} produits en stock ({1} nouveaux), valeur {2}. Recettes de {3} articles, {4} fournisseurs ajoutés.', [
              '${r['products']}',
              '${r['created']}',
              dt(r['value'] as int),
              '${r['articles']}',
              '${r['suppliers']}',
            ]) +
            (missing.isEmpty ? '' : '\n${tr('Articles absents de la carte : {0}', [missing.join(', ')])}'),
      );
      await _reload();
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      showError(context, e);
    }
  }

  bool get _wide => MediaQuery.sizeOf(context).width >= Breakpoints.desktop;

  void _see(List<Product> products, Product p) {
    setState(() => _selected = p.id);
    if (_wide) return;
    openSheet<void>(
      context,
      title: p.name,
      builder: (c) => ProductDetails(
        product: p,
        onCount: () {
          Navigator.pop(c);
          _go(InventoryScreen(products: products, only: p.id));
        },
        onLoss: () {
          Navigator.pop(c);
          noteLoss(context, [p], only: p, onChanged: _reload);
        },
        onChanged: _reload,
      ),
    );
  }

  static double _level(Product p) => p.minThreshold <= 0 ? (p.quantity < 0 ? -1 : double.maxFinite) : p.quantity / p.minThreshold;

  @override
  Widget build(BuildContext context) => BandLoader<Json>(
    key: _loader,
    title: tr('Stock et pertes'),
    load: () async => await SessionScope.api(context).get('/api/stock') as Json,
    builder: (context, data, reload) {
      final products = [for (final p in (data['products'] as List).cast<Json>()) Product.fromJson(p)];
      final me = SessionScope.of(context).me;
      final canOrder = me?.shows('purchase_order') ?? true;
      final last = data['lastInventory'] as String?;
      final more = MorePanel(
        items: [
          MoreLine(Symbols.mic_rounded, tr('Saisie vocale'), () => _go(const VoiceEntryScreen()), guideId: 'stock.voice'),
          MoreLine(Symbols.restaurant_menu_rounded, trade['listTitle'], () => _go(const CatalogScreen())),
          MoreLine(Symbols.upload_file_rounded, trade.hasRecipes ? tr('Importer le stock et les recettes') : tr('Importer le stock'), _import),
        ],
      );

      if (products.isEmpty) {
        return BandPage(
          title: tr('Stock et pertes'),
          onRefresh: _reload,
          actions: [BandAction(icon: Symbols.receipt_long_rounded, label: tr('Ajouter une facture'), primary: true, onTap: () => _go(const ScanScreen()))],
          children: [
            Solo(
              child: Blank(icon: Symbols.inventory_2_rounded, title: tr('Aucun produit en stock'), text: tr('La première facture remplit le stock.')),
            ),
            more,
          ],
        );
      }

      final many = products.length >= 10;
      final searching = many && _query.trim().isNotEmpty;
      final seen = [
        for (final p in products)
          if (!searching || matches(p.name, _query)) p,
      ];
      final low = [
        for (final p in seen)
          if (p.toOrder) p,
      ]..sort((a, b) => _level(a).compareTo(_level(b)));
      final waiting = [
        for (final p in seen)
          if (p.ordered > 0) p,
      ];
      final ok = [
        for (final p in seen)
          if (!p.toOrder && p.ordered == 0) p,
      ]..sort((a, b) => _level(a).compareTo(_level(b)));
      final losses = [
        for (final l in (data['dayLosses'] as List? ?? const []).cast<Json>())
          if (l['cancelled'] != true && l['reversal'] != true) l,
      ];
      final queued = [
        for (final s in SessionScope.api(context).status.pending)
          if (s.path.startsWith('/api/stock/') && s.path.endsWith('/losses')) s,
      ];
      final selected = products.where((p) => p.id == _selected).firstOrNull ?? low.firstOrNull ?? waiting.firstOrNull ?? ok.firstOrNull ?? products.first;

      final lost = losses.length + queued.length;
      final only = switch (_only) {
        _Part.order when low.isEmpty => null,
        _Part.coming when waiting.isEmpty => null,
        _Part.losses when lost == 0 => null,
        final v => searching ? null : v,
      };
      final wide = _wide;
      bool shown(_Part? part) => only == null || only == part;
      Widget section(String title, List<Product> list, {Widget? end}) => _Section(
        title: title,
        count: list.length,
        end: end,
        rows: [
          for (final p in list) _StockRow(p, selected: wide && p.id == selected.id, onTap: () => _see(products, p), onLoss: () => noteLoss(context, [p], only: p, onChanged: _reload)),
        ],
      );

      final lists = Stack2(
        gap: 12,
        children: [
          if (!searching)
            GuideTarget(
              'stock.kpis',
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _Figure(
                        icon: Symbols.inventory_2_rounded,
                        label: tr('Valeur du stock'),
                        value: dt(data['totalValue'] as int),
                        note: switch (data['valuationMethod'] as String) {
                          'wavg' => tr('Au prix moyen d\'achat'),
                          'lifo' => tr('Au prix du dernier achat'),
                          _ => tr('Au prix d\'achat'),
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Figure(icon: Symbols.trending_down_rounded, label: tr('Pertes du mois'), value: dt(data['monthLosses'] as int? ?? 0), note: '${tr('Pertes du jour')} : $lost', warm: true),
                    ),
                  ],
                ),
              ),
            ),
          if (many)
            GuideTarget(
              'stock.search',
              child: SearchBox(label: tr('Chercher un produit'), onChanged: (v) => setState(() => _query = v)),
            ),
          if (!searching && (low.isNotEmpty || waiting.isNotEmpty || lost > 0))
            Choices<_Part?>(
              scroll: true,
              options: [
                (null, '${tr('Tous')} ${products.length}'),
                if (low.isNotEmpty) (_Part.order, '${tr('À commander')} ${low.length}'),
                if (waiting.isNotEmpty) (_Part.coming, '${tr('Commandé')} ${waiting.length}'),
                if (lost > 0) (_Part.losses, '${tr('Pertes du jour')} $lost'),
              ],
              value: only,
              onPick: (v) => setState(() => _only = v),
            ),
          if (searching && seen.isEmpty) Panel(children: [Blank(icon: Symbols.search_off_rounded, title: tr('Aucun produit trouvé'))]),
          if (low.isNotEmpty && shown(_Part.order)) GuideTarget('stock.to_order', child: section(tr('À commander'), low)),
          if (waiting.isNotEmpty && shown(_Part.coming)) section(tr('Commandé, à recevoir'), waiting),
          if (lost > 0 && !searching && shown(_Part.losses)) _Losses(losses: losses, queued: queued, products: products, onChanged: _reload),
          if (ok.isNotEmpty && shown(null))
            section(
              tr('Stock suffisant'),
              ok,
              end: last == null ? null : Text('${tr('Inventaire')} : ${date(last)}', textAlign: TextAlign.end, style: Txt.muted),
            ),
          if (!searching && only == null) more,
        ],
      );

      final actions = [
        BandAction(
          icon: Symbols.remove_rounded,
          label: tr('Noter une perte'),
          primary: true,
          guideId: 'stock.loss',
          onTap: () => noteLoss(context, products, onChanged: _reload),
        ),
        BandAction(
          icon: Symbols.checklist_rounded,
          label: tr('Inventaire'),
          guideId: 'stock.inventory',
          onTap: () => _go(InventoryScreen(products: products)),
        ),
        if (canOrder) BandAction(icon: Symbols.shopping_cart_rounded, label: tr('Commander'), onTap: () => _feature('purchase_order', const PurchaseOrderScreen())),
      ];
      if (!wide) return BandPage(title: tr('Stock et pertes'), onRefresh: _reload, actions: actions, children: [lists]);

      // Ordinateur : la liste défile à gauche, la fiche du produit choisi reste à droite
      return BandPage(
        title: tr('Stock et pertes'),
        actions: actions,
        body: Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, 8, Space.l, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _reload,
                  child: SingleChildScrollView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(bottom: 24), child: lists),
                ),
              ),
              const SizedBox(width: 18),
              SizedBox(
                width: 352,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Panel(
                    gap: 18,
                    children: [
                      Row(
                        children: [
                          ProductThumb(selected.name, size: 44),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Semantics(header: true, child: Text(selected.name, style: Txt.h2)),
                          ),
                        ],
                      ),
                      ProductDetails(
                        key: ValueKey('${selected.id}-$_version'),
                        product: selected,
                        onCount: () => _go(InventoryScreen(products: products, only: selected.id)),
                        onLoss: () => noteLoss(context, products, only: selected, onChanged: _reload),
                        onChanged: _reload,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Un montant clé du stock, sur fond bleu ou jaune pâle.
class _Figure extends StatelessWidget {
  const _Figure({required this.icon, required this.label, required this.value, required this.note, this.warm = false});

  final IconData icon;
  final String label;
  final String value;
  final String note;
  final bool warm;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(color: warm ? p.accentSoft : p.primarySoft, borderRadius: BorderRadius.circular(Radii.card)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Txt.muted.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(value, style: Txt.mid)),
                Text(note, style: Txt.muted.copyWith(fontSize: 13)),
              ],
            ),
          ),
          if (MediaQuery.sizeOf(context).width >= Breakpoints.tablet) ExcludeSemantics(child: Icon(icon, size: 28, color: p.isDark ? p.ink : (warm ? p.accentInk : p.primary))),
        ],
      ),
    );
  }
}

/// Un groupe de produits : son nom, leur nombre, puis une ligne par produit.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.count, required this.rows, this.end});

  final String title;
  final int count;
  final List<Widget> rows;
  final Widget? end;

  @override
  Widget build(BuildContext context) => Panel(
    gap: 0,
    padding: EdgeInsets.zero,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Row(
          children: [
            Expanded(child: CountTitle(title, count)),
            if (end != null) Flexible(child: end!),
          ],
        ),
      ),
      for (final r in rows) ...[Divider(height: 1, color: Palette.current.border), r],
    ],
  );
}

/// Un produit : ce qu'il en reste, en chiffre et en barre (le trait marque le minimum), et la perte en un geste sur ordinateur.
class _StockRow extends StatelessWidget {
  const _StockRow(this.product, {required this.selected, required this.onTap, required this.onLoss});

  final Product product;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLoss;

  @override
  Widget build(BuildContext context) {
    final p = product, c = Palette.current, min = p.minThreshold;
    final (String, Color)? state = p.quantity < 0
        ? (tr('Stock négatif : une facture manque'), c.dangerInk)
        : p.ordered > 0
        ? ('${tr('Commandé')} : ${amountOf(p.ordered, p.unit)}', c.inkSecondary)
        : min > 0 && p.lack > 0
        ? (tr('Il manque {0}', [amountOf(p.lack, p.unit)]), c.warningInk)
        : null;
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(p.name, style: Txt.strong),
        if (state != null) Text(state.$1, style: Txt.muted.copyWith(color: state.$2, fontWeight: state.$2 == c.inkSecondary ? null : FontWeight.w600)),
      ],
    );
    final level = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (min > 0) ...[
          // Le minimum est au milieu : à droite du trait, il y a assez
          ExcludeSemantics(
            child: SizedBox(
              height: 12,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (p.quantity / (2 * min)).clamp(0, 1).toDouble(),
                      minHeight: 6,
                      color: p.quantity <= 0 ? c.danger : (p.quantity < min ? Palette.yellow : Palette.blueMid),
                      backgroundColor: c.border,
                    ),
                  ),
                  Container(width: 2, height: 12, color: c.inkSecondary),
                ],
              ),
            ),
          ),
          const SizedBox(height: 2),
        ],
        Text(min > 0 ? tr('minimum {0}', [amountOf(min, p.unit)]) : tr('Pas de minimum'), style: Txt.muted.copyWith(fontSize: 13)),
      ],
    );
    final amount = Text(
      amountOf(p.quantity, p.unit),
      textAlign: TextAlign.end,
      style: Txt.strong.copyWith(color: p.quantity < 0 ? c.dangerInk : null),
    );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? c.primarySoft : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: LayoutBuilder(
              builder: (context, box) {
                final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
                if (box.maxWidth >= 560 * scale) {
                  return Row(
                    children: [
                      ProductThumb(p.name, size: 44),
                      const SizedBox(width: 12),
                      Expanded(child: name),
                      const SizedBox(width: 12),
                      SizedBox(width: 150 * scale, child: level),
                      SizedBox(width: 112 * scale, child: amount),
                      const SizedBox(width: 14),
                      Tooltip(
                        message: '${tr('Noter une perte')} : ${p.name}',
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44), backgroundColor: c.surfaceAlt, side: BorderSide(color: c.border), padding: const EdgeInsets.symmetric(horizontal: 12)),
                          onPressed: onLoss,
                          icon: const Icon(Symbols.remove_rounded, size: 18),
                          label: Text(tr('Perte')),
                        ),
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    ProductThumb(p.name, size: 40),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [name, const SizedBox(height: 2), level],
                      ),
                    ),
                    const SizedBox(width: 14),
                    ConstrainedBox(constraints: BoxConstraints(minWidth: 84 * scale), child: amount),
                    const SizedBox(width: 2),
                    Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded, size: 22, color: c.inkSecondary),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Pertes du jour, avec celles qui attendent le réseau. Une perte annulée garde sa trace dans l'historique.
class _Losses extends StatelessWidget {
  const _Losses({required this.losses, required this.queued, required this.products, required this.onChanged});

  final List<Json> losses;
  final List<PendingSend> queued;
  final List<Product> products;
  final Future<void> Function() onChanged;

  Widget _row(String name, String sub, String quantity, {Widget? tag, Widget? end}) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 52),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(name, style: Txt.strong),
                  ?tag,
                ],
              ),
              Text(sub, style: Txt.muted),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(quantity, style: Txt.strong),
        ?end,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Panel(
    title: tr('Pertes du jour'),
    gap: 6,
    children: [
      Lines(
        children: [
          for (final s in queued)
            if (products.where((p) => s.path == '/api/stock/${p.id}/losses').firstOrNull case final p?)
              _row(p.name, tr('${(s.body as Map)['reason']}'), amountOf((s.body as Map)['quantity'] as int, p.unit), tag: Tag(tr('En attente d\'envoi'), mood: Mood.warn)),
          for (final l in losses)
            _row(
              l['product'] as String,
              tr(l['reason'] as String? ?? 'Perte'),
              amountOf((l['quantity'] as int).abs(), l['unit'] as String),
              end: IconButton(
                tooltip: '${tr('Annuler la perte')} : ${l['product']}',
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: const Icon(Symbols.undo_rounded, size: 22),
                onPressed: () => cancelLoss(context, l['id'] as int, l['product'] as String, onChanged),
              ),
            ),
        ],
      ),
    ],
  );
}

// ---------------------------------------------------------------------------------------------
// Fiche d'un produit
// ---------------------------------------------------------------------------------------------

/// Niveau, minimum, compter, perte, mouvements ; plus bas : valeur, comptage de fin de service, articles qui l'utilisent.
class ProductDetails extends StatefulWidget {
  const ProductDetails({super.key, required this.product, required this.onCount, required this.onLoss, required this.onChanged});

  final Product product;
  final VoidCallback onCount;
  final VoidCallback onLoss;
  final Future<void> Function() onChanged;

  @override
  State<ProductDetails> createState() => _ProductDetailsState();
}

class _ProductDetailsState extends State<ProductDetails> {
  late Product _product = widget.product;
  List<Movement>? _movements;
  List<Article> _users = const [];
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = SessionScope.api(context);
    setState(() => _failed = false);
    try {
      final r = await Future.wait([api.get('/api/stock/${_product.id}/movements'), api.get('/api/articles').catchError((_) => <dynamic>[])]);
      if (!mounted) return;
      final fresh = Product.fromJson((r[0] as Json)['product'] as Json);
      setState(() {
        _product = fresh;
        _movements = [for (final m in ((r[0] as Json)['movements'] as List).cast<Json>()) Movement.fromJson(m)];
        _users = [
          for (final a in (r[1] as List).cast<Json>().map(Article.fromJson))
            if (a.recipe.any((l) => l['productId'] == fresh.id)) a,
        ];
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _patch(Json body, String done, {Json? back}) async {
    final api = SessionScope.api(context);
    Future<void> send(Json b) async {
      await api.patch('/api/products/${_product.id}', b);
      if (mounted) await _load();
      await widget.onChanged();
    }

    try {
      await send(body);
      if (!mounted) return;
      showDone(context, done, onUndo: back == null ? null : () => unawaited(send(back)));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _minimum() async {
    final p = _product;
    final value = await openSheet<int>(
      context,
      title: '${tr('Minimum')} : ${p.name}',
      builder: (_) => _MinimumForm(product: p),
    );
    if (value == null || value == p.minThreshold || !mounted) return;
    await _patch({'minThreshold': value}, value == 0 ? tr('Minimum enlevé') : '${tr('Minimum modifié')} : ${amountOf(value, p.unit)}', back: {'minThreshold': p.minThreshold});
  }

  @override
  Widget build(BuildContext context) {
    final p = _product, c = Palette.current, ordered = widget.product.ordered;
    final lacks = p.minThreshold > 0 && p.lack > 0;
    final moves = _movements;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 12,
          children: [
            Text(amountOf(p.quantity, p.unit), style: Txt.big.copyWith(color: p.quantity < 0 ? c.dangerInk : null)),
            Text(
              lacks
                  ? '${tr('Il manque')} ${amountOf(p.lack, p.unit)}'
                  : p.quantity < 0
                  ? tr('Stock négatif')
                  : tr('Stock suffisant'),
              style: Txt.body.copyWith(color: lacks || p.quantity < 0 ? c.warningInk : c.inkSecondary, fontWeight: lacks ? FontWeight.w600 : null),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: p.minThreshold > 0 ? '${tr('Minimum')} ' : tr('Pas de minimum'),
                  children: [if (p.minThreshold > 0) TextSpan(text: amountOf(p.minThreshold, p.unit), style: Txt.strong)],
                ),
                style: Txt.body,
              ),
            ),
            Quiet(p.minThreshold > 0 ? tr('Modifier') : tr('Ajouter'), onTap: _minimum),
          ],
        ),
        if (ordered > 0) Pair(tr('Commandé'), amountOf(ordered, p.unit)),
        if (p.quantity < 0) ...[const SizedBox(height: 8), Note(tr('Une facture d\'achat manque sûrement. Ajoutez-la pour corriger.'), mood: Mood.warn)],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(onPressed: widget.onCount, icon: const Icon(Symbols.checklist_rounded, size: 20), label: Text(tr('Compter'))),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(onPressed: widget.onLoss, icon: const Icon(Symbols.remove_rounded, size: 20), label: Text(tr('Perte'))),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(tr('Mouvements'), style: Txt.h3),
        if (_failed)
          Quiet(tr('Réessayer'), icon: Symbols.refresh_rounded, onTap: _load)
        else if (moves == null)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))),
          )
        else if (moves.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(tr('Aucun mouvement.'), style: Txt.muted),
          )
        else
          Lines(children: [for (final m in moves.take(6)) _move(m, p)]),
        if ((moves?.length ?? 0) > 6)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Quiet(
              tr('Tous les mouvements'),
              onTap: () => openSheet<void>(
                context,
                title: '${tr('Mouvements')} : ${p.name}',
                builder: (_) => Lines(children: [for (final m in moves!.take(60)) _move(m, p)]),
              ),
            ),
          ),
        const SizedBox(height: 12),
        Divider(height: 1, color: c.border),
        const SizedBox(height: 6),
        Pair(tr('Valeur'), dt(p.value)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: p.shiftCheck,
          title: Text(tr('Compter à chaque fin de service'), style: Txt.body),
          onChanged: (v) => _patch({'shiftCheck': v}, v ? tr('Compté à chaque fin de service') : tr('Plus compté en fin de service'), back: {'shiftCheck': !v}),
        ),
        if (_users.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(tr('Articles qui l\'utilisent'), style: Txt.h3),
          for (final a in _users) Pair(a.name, amountOf(a.recipe.firstWhere((r) => r['productId'] == p.id)['quantity'] as int, p.unit)),
        ],
      ],
    );
  }

  Widget _move(Movement m, Product p) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 52),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(m.type == 'loss' && m.reason != null ? tr(m.reason!) : Movement.typeLabels[m.type] ?? m.type, style: Txt.body),
              Text([date(m.date), if (m.cancelled) tr('Annulé') else if (m.type != 'loss' && m.reason != null) tr(m.reason!)].join(' · '), style: Txt.muted),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          signedAmount(m.quantity, p.unit),
          style: Txt.strong.copyWith(decoration: m.cancelled ? TextDecoration.lineThrough : null, color: m.cancelled ? Palette.current.inkSecondary : null),
        ),
      ],
    ),
  );
}

class _MinimumForm extends StatefulWidget {
  const _MinimumForm({required this.product});

  final Product product;

  @override
  State<_MinimumForm> createState() => _MinimumFormState();
}

class _MinimumFormState extends State<_MinimumForm> {
  late final _text = TextEditingController(text: widget.product.minThreshold == 0 ? '' : countText(widget.product.minThreshold, widget.product.unit));
  String? _error;

  @override
  void initState() {
    super.initState();
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final (value, error) = readAmount(_text.text, widget.product.unit);
    if (value == null || value <= 0) return setState(() => _error = error ?? tr('Écrivez un nombre plus grand que 0.'));
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Field(label: tr('Commander en dessous de'), controller: _text, unit: countUnit(widget.product.unit), decimal: true, autofocus: true, error: _error, onSubmitted: (_) => _save()),
      const SizedBox(height: 14),
      FilledButton(onPressed: _save, child: Text(tr('Enregistrer'))),
      if (widget.product.minThreshold > 0) ...[const SizedBox(height: 6), Quiet(tr('Enlever le minimum'), onTap: () => Navigator.pop(context, 0))],
    ],
  );
}

// ---------------------------------------------------------------------------------------------
// Pertes
// ---------------------------------------------------------------------------------------------

/// Motif enregistré, son nom à l'écran, son dessin
List<(String, String, IconData)> get _reasons => [
  ('Renversé', tr('Renversé'), Symbols.water_drop_rounded),
  ('Cassé', tr('Cassé'), Symbols.broken_image_rounded),
  ('Périmé', tr('Périmé'), Symbols.event_busy_rounded),
  ('Offert', tr('Offert'), Symbols.redeem_rounded),
];

/// Annule une perte : le serveur écrit le mouvement inverse, la perte garde sa trace.
Future<void> cancelLoss(BuildContext context, int id, String name, Future<void> Function() onChanged) async {
  try {
    await SessionScope.api(context).post('/api/stock/movements/$id/cancel', const <String, dynamic>{});
    if (context.mounted) showDone(context, '${tr('Perte annulée')} : $name');
    await onChanged();
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Note une perte : le produit, la quantité, puis le motif, qui enregistre.
Future<void> noteLoss(BuildContext context, List<Product> products, {Product? only, required Future<void> Function() onChanged}) async {
  final done = await openSheet<(Product, int, int?)>(
    context,
    title: tr('Noter une perte'),
    builder: (_) => _LossForm(products: products, only: only),
  );
  if (done == null) return;
  final (product, amount, id) = done;
  if (context.mounted) {
    showDone(context, '${tr('Perte notée')} : ${product.name}, ${amountOf(amount, product.unit)}', onUndo: id == null ? null : () => unawaited(cancelLoss(context, id, product.name, onChanged)));
  }
  await onChanged();
}

class _LossForm extends StatefulWidget {
  const _LossForm({required this.products, this.only});

  final List<Product> products;
  final Product? only;

  @override
  State<_LossForm> createState() => _LossFormState();
}

class _LossFormState extends State<_LossForm> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  Product? _product;
  String _query = '';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.only != null) _choose(widget.only!);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _choose(Product p) {
    _product = p;
    _error = null;
    _text.text = countText(stepOf(p.unit), p.unit);
  }

  void _step(int by) {
    final p = _product!, step = stepOf(p.unit);
    final now = readAmount(_text.text, p.unit).$1 ?? 0;
    final next = now + step * by;
    setState(() {
      _text.text = countText(next < step ? step : next, p.unit);
      _error = null;
    });
  }

  Future<void> _save(String reason) async {
    final p = _product!;
    final (value, error) = readAmount(_text.text, p.unit);
    final wrong = value == null || value <= 0
        ? error ?? tr('Indiquez une quantité.')
        : value > p.quantity
        ? tr('Il reste seulement {0}.', [amountOf(p.quantity < 0 ? 0 : p.quantity, p.unit)])
        : null;
    if (wrong != null) {
      _focus.requestFocus();
      return setState(() => _error = wrong);
    }
    setState(() => _busy = true);
    try {
      final sent = await SessionScope.api(context).postOrQueue('/api/stock/${p.id}/losses', {'quantity': value, 'reason': reason}, label: '${tr('Perte')} : ${p.name}');
      if (!mounted) return;
      if (sent == null) showSavedOffline(context);
      Navigator.pop(context, (p, value!, sent is Map ? sent['id'] as int? : null));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _product;
    if (p == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.products.length >= 10) ...[SearchBox(label: tr('Chercher un produit'), onChanged: (v) => setState(() => _query = v)), const SizedBox(height: 12)],
          ProductTiles(
            products: [
              for (final p in widget.products)
                if (matches(p.name, _query)) p,
            ],
            onTap: (p) => setState(() => _choose(p)),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ProductThumb(p.name, size: 44),
            const SizedBox(width: 12),
            Expanded(child: Text(p.name, style: Txt.strong)),
            if (widget.only == null || widget.products.length > 1) Quiet(tr('Changer'), onTap: () => setState(() => _product = null)),
          ],
        ),
        const SizedBox(height: 14),
        Text(tr('Quantité'), style: Txt.body),
        const SizedBox(height: 6),
        Stepper2(controller: _text, focusNode: _focus, unit: countUnit(p.unit), label: tr('Quantité perdue'), onStep: _step, onChanged: (_) => setState(() => _error = null)),
        if (_error != null) ...[const SizedBox(height: 8), Problem(_error!)],
        const SizedBox(height: 14),
        Text(tr('Motif'), style: Txt.body),
        const SizedBox(height: 6),
        for (var i = 0; i < _reasons.length; i += 2)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
            child: Row(
              children: [
                for (var j = i; j < i + 2; j++) ...[
                  if (j > i) const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(onPressed: _busy ? null : () => _save(_reasons[j].$1), icon: Icon(_reasons[j].$3, size: 20), label: Text(_reasons[j].$2)),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: 4),
        Quiet(tr('Autre motif'), onTap: _busy ? null : _other),
      ],
    );
  }

  /// Un motif écrit à la main reste possible.
  Future<void> _other() async {
    final text = TextEditingController();
    final reason = await openSheet<String>(
      context,
      title: tr('Autre motif'),
      builder: (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Field(label: tr('Motif'), controller: text, autofocus: true),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: () {
              if (text.text.trim().isNotEmpty) Navigator.pop(c, text.text.trim());
            },
            child: Text(tr('Enregistrer')),
          ),
        ],
      ),
    );
    if (reason != null && mounted) await _save(reason);
  }
}
