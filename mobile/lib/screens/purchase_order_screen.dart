import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import '../ui/trend.dart';

typedef _Orders = ({List<Json> groups, List<Json> rises});

/// Bon de commande : ce que les ventes prévues vont consommer et les produits sous le seuil, par fournisseur, avec une quantité proposée
/// (modifiable). Le message part par WhatsApp, SMS ou e-mail via le partage du téléphone.
class PurchaseOrderScreen extends StatefulWidget {
  const PurchaseOrderScreen({super.key});

  @override
  State<PurchaseOrderScreen> createState() => _PurchaseOrderScreenState();
}

class _PurchaseOrderScreenState extends State<PurchaseOrderScreen> {
  /// Quantité commandée par produit (0 = retiré de la commande).
  final _quantities = <int, int>{};

  /// Jours de ventes à couvrir jusqu'à la prochaine livraison
  int _days = 7;
  var _loader = GlobalKey<LoaderState<_Orders>>();

  String _message(Json group, String cafe) {
    final lines = [
      for (final l in (group['lines'] as List).cast<Json>())
        if ((_quantities[l['productId']] ?? 0) > 0) '- ${_quantities[l['productId']]} × ${l['designation'] ?? l['product']}',
    ];
    return [
      tr('Bonjour,'),
      tr('Commande pour {0} :', [cafe]),
      ...lines,
      tr('Merci de confirmer la livraison.'),
    ].join('\n');
  }

  Future<void> _send(Json group, String cafe) async {
    final text = _message(group, cafe);
    final supplier = (group['supplier'] as Json?)?['name'] as String?;
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: supplier == null ? tr('Commande') : tr('Commande {0}', [supplier])));
    } catch (_) {
      // Navigateur sans partage : on copie le message
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) showDone(context, tr('Message copié : collez-le dans WhatsApp.'));
    }
  }

  int _estimate(Json g) {
    var total = 0;
    for (final l in (g['lines'] as List).cast<Json>()) {
      final price = l['unitPrice'] as int?;
      if (price != null) total += price * (_quantities[l['productId']] ?? 0);
    }
    return total;
  }

  Future<void> _sendGroup(Json g, String cafe) async {
    if (!(g['lines'] as List).cast<Json>().any((l) => (_quantities[l['productId']] ?? 0) > 0)) {
      showDone(context, tr('Indiquez au moins une quantité.'));
      return;
    }
    await _send(g, cafe);
  }

  Future<void> _copy(Json g, String cafe) async {
    await Clipboard.setData(ClipboardData(text: _message(g, cafe)));
    if (mounted) showDone(context, tr('Message copié : collez-le dans WhatsApp.'));
  }

  Widget _group(Json g, String cafe) {
    final p = Palette.current;
    final name = (g['supplier'] as Json?)?['name'] as String? ?? tr('Fournisseur inconnu');
    final lines = (g['lines'] as List).cast<Json>();
    final estimate = _estimate(g);
    final kept = lines.where((l) => (_quantities[l['productId']] ?? 0) > 0).length;
    return Surface(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.xs),
            child: Row(
              children: [
                InitialsAvatar(name, size: 40),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: TypeScale.h3, maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(tr('{0} produit(s) à commander', [kept]), style: TypeScale.small),
                    ],
                  ),
                ),
                if (estimate > 0)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(tr('Estimation'), style: TypeScale.small),
                      Amount(estimate, size: 17),
                    ],
                  ),
              ],
            ),
          ),
          for (var i = 0; i < lines.length; i++) ...[if (i > 0) Divider(height: 1, color: p.border), _line(lines[i])],
          Divider(height: 1, color: p.border),
          Padding(
            padding: const EdgeInsets.all(Space.s),
            child: Row(
              children: [
                OutlinedButton.icon(onPressed: () => _copy(g, cafe), icon: const Icon(Symbols.content_copy_rounded, size: 18), label: Text(tr('Copier'))),
                const SizedBox(width: Space.xs),
                Expanded(
                  child: FilledButton.icon(onPressed: () => _sendGroup(g, cafe), icon: const Icon(Symbols.send_rounded, size: 18), label: Text(tr('Envoyer la commande'))),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final cafe = SessionScope.of(context).me?.cafe ?? '';
    return Scaffold(
      appBar: backBar(context),
      body: Loader<_Orders>(
        key: _loader,
        load: () async {
          final results = await Future.wait([
            api.get('/api/purchase-order', {'days': '$_days'}),
            api.get('/api/price-alerts'),
          ]);
          return (groups: (results[0] as List).cast<Json>(), rises: (results[1] as List).cast<Json>());
        },
        builder: (context, data, reload) {
          final groups = data.groups;
          for (final g in groups) {
            for (final l in (g['lines'] as List).cast<Json>()) {
              _quantities.putIfAbsent(l['productId'] as int, () => l['suggested'] as int);
            }
          }
          final products = groups.fold<int>(0, (n, g) => n + (g['lines'] as List).length);
          final estimate = groups.fold<int>(0, (n, g) => n + _estimate(g));
          return PageBody(
            children: [
              PageHeader(
                title: tr('Commandes fournisseurs'),
                subtitle: tr('Ce qu\'il faut racheter, regroupé par fournisseur'),
                actions: [OutlinedButton.icon(onPressed: reload, icon: const Icon(Symbols.refresh_rounded, size: 18), label: Text(tr('Actualiser')))],
              ),
              KpiStrip(
                items: [
                  Kpi(
                    label: tr('Produits à commander'),
                    value: ltr('$products'),
                    icon: Symbols.shopping_cart_rounded,
                    big: true,
                    tone: products == 0 ? PillTone.success : PillTone.accent,
                    note: products == 0 ? tr('Le stock suffit') : tr('pour tenir {0} jours', [_days]),
                  ),
                  Kpi(label: tr('Fournisseurs'), value: ltr('${groups.length}'), icon: Symbols.local_shipping_rounded, note: tr('à contacter')),
                  Kpi(label: tr('Montant estimé'), money: estimate, icon: Symbols.payments_rounded, note: tr('au dernier prix d\'achat')),
                ],
              ),
              const SizedBox(height: Space.s),
              Wrap(
                runSpacing: Space.xs,
                children: [
                  for (final n in const [3, 7, 14])
                    FilterPill(label: tr('Tenir {0} jours', [n]), icon: n == _days ? Symbols.event_available_rounded : null, selected: n == _days, onTap: () => _cover(n)),
                ],
              ),
              const SizedBox(height: Space.s),
              for (final r in data.rises) _rise(r),
              if (groups.isEmpty)
                EmptyState(title: tr('Rien à commander'), message: tr('Le stock suffit pour les ventes prévues, et aucun produit n\'est sous son seuil.'), art: EmptyArt.notebook)
              else ...[
                InfoHint(
                  tr(
                    'Quantités calculées d\'après vos ventes des mêmes jours et vos recettes, avec le seuil gardé en réserve. Sans vente prévue : le double du seuil. Ajustez-les, puis envoyez le message au fournisseur.',
                  ),
                ),
                ResponsiveGrid(phone: 1, tablet: 1, desktop: 2, children: [for (final g in groups) g == groups.first ? GuideTarget('purchase.send', child: _group(g, cafe)) : _group(g, cafe)]),
              ],
            ],
          );
        },
      ),
    );
  }

  void _cover(int days) => setState(() {
    _days = days;
    _quantities.clear();
    _loader = GlobalKey();
  });

  /// Hausse de prix d'un fournisseur, avec les articles de la carte touchés
  Widget _rise(Json r) {
    final articles = (r['articles'] as List).cast<Json>();
    final names = articles.take(4).map((a) => tr('{0} (+{1})', [a['article'], dt(a['extraCost'] as int)])).join(', ');
    return InfoHint(
      [
        tr('{0} : {1} au lieu de {2} ({3}).', [r['designation'], dt(r['price'] as int), dt(r['previousPrice'] as int), date(r['date'] as String)]),
        if (articles.isNotEmpty)
          tr('Chaque vente coûte plus cher : {0}{1}', [
            names,
            articles.length > 4 ? tr(' et {0} autres', [articles.length - 4]) : '',
          ]),
      ].join(' '),
      title: tr('{0} a augmenté de {1}', [r['product'], percent((r['percent'] as num).toDouble())]) + (r['supplier'] == null ? '' : ' · ${r['supplier']}'),
      icon: Trend.up,
    );
  }

  Future<void> _type(Json l) async {
    final id = l['productId'] as int;
    final c = TextEditingController(text: '${_quantities[id] ?? 0}');
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    final v = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text((l['designation'] as String?) ?? (l['product'] as String)),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          decoration: InputDecoration(labelText: tr('Quantité à commander')),
          onSubmitted: (t) => Navigator.pop(context, int.tryParse(t) ?? 0),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(c.text) ?? 0), child: Text(tr('OK'))),
        ],
      ),
    );
    if (v == null || !mounted) return;
    // Quantité hors de proportion (zéro de trop, faute de frappe) : on demande avant de l'accepter
    final suggested = l['suggested'] as int? ?? 0;
    final price = l['unitPrice'] as int?;
    if (v > 0 && (v > 10 * (suggested < 10 ? 10 : suggested) || (price != null && price * v > 5000000))) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Quantité inhabituelle')),
          content: Text(price == null ? tr('Commander {0} ? Suggestion : {1}.', [v, suggested]) : tr('Commander {0} ? Cela fait environ {1} (suggestion : {2}).', [v, dt(price * v), suggested])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Corriger'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Oui, commander'))),
          ],
        ),
      );
      if (sure != true) return;
    }
    if (mounted) setState(() => _quantities[id] = v);
  }

  Widget _line(Json l) {
    final id = l['productId'] as int;
    final q = _quantities[id] ?? 0;
    final conversion = (l['conversion'] as num?)?.toDouble();
    final unit = l['unit'] as String;
    final price = l['unitPrice'] as int?;
    final need = l['need'] as int? ?? 0;
    final left = l['daysLeft'] as int?;
    final sub = [
      if (need > 0) tr('ventes prévues : {0}', [quantity(need, unit)]),
      tr('En stock {0} · seuil {1}', [quantity(l['inStock'] as int, unit), quantity(l['minThreshold'] as int, unit)]),
      if (conversion != null && q > 0) tr('soit {0}', [quantity(q * conversion, unit)]),
      if (price != null && q > 0) tr('≈ {0}', [dt(price * q)]),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.xxs, Space.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text((l['designation'] as String?) ?? (l['product'] as String), style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(sub, style: TextStyle(color: AppColors.muted, fontSize: 13)),
                if (left != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: StatusPill(
                      left == 0 ? tr('Manque dès aujourd\'hui') : (left == 1 ? tr('Tient 1 jour') : tr('Tient {0} jours', [left])),
                      tone: left <= 1 ? PillTone.danger : PillTone.warning,
                      dense: true,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(tooltip: tr('Moins'), icon: const Icon(Symbols.remove_circle_rounded), onPressed: q == 0 ? null : () => setState(() => _quantities[id] = q - 1)),
          // Un appui sur le nombre permet de le saisir (utile au gramme ou au millilitre)
          Tooltip(
            message: tr('Saisir la quantité'),
            child: InkWell(
              onTap: () => _type(l),
              borderRadius: BorderRadius.circular(Radii.tag),
              child: Container(
                constraints: const BoxConstraints(minWidth: 52),
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Palette.current.surfaceAlt, borderRadius: BorderRadius.circular(Radii.field)),
                child: Text('$q', maxLines: 1, softWrap: false, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              ),
            ),
          ),
          IconButton(tooltip: tr('Plus'), icon: const Icon(Symbols.add_circle_rounded), onPressed: () => setState(() => _quantities[id] = q + 1)),
        ],
      ),
    );
  }
}
