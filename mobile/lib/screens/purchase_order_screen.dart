import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Bon de commande : les produits sous le seuil, par fournisseur, avec une quantité proposée
/// (modifiable). Le message part par WhatsApp, SMS ou e-mail via le partage du téléphone.
class PurchaseOrderScreen extends StatefulWidget {
  const PurchaseOrderScreen({super.key});

  @override
  State<PurchaseOrderScreen> createState() => _PurchaseOrderScreenState();
}

class _PurchaseOrderScreenState extends State<PurchaseOrderScreen> {
  /// Quantité commandée par produit (0 = retiré de la commande).
  final _quantities = <int, int>{};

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

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final cafe = SessionScope.of(context).me?.cafe ?? '';
    return Scaffold(
      appBar: AppBar(title: Text(tr('Commande fournisseurs'))),
      body: Loader<List<Json>>(
        load: () async => (await api.get('/api/purchase-order') as List).cast<Json>(),
        builder: (context, groups, reload) {
          for (final g in groups) {
            for (final l in (g['lines'] as List).cast<Json>()) {
              _quantities.putIfAbsent(l['productId'] as int, () => l['suggested'] as int);
            }
          }
          return ScreenList(
            children: [
              if (groups.isEmpty)
                Notice(tr('Aucun produit sous le seuil : rien à commander.'), tone: Tone.ok, icon: Symbols.check_circle_rounded)
              else
                Notice(tr('Quantités proposées pour remonter au double du seuil. Ajustez-les, puis envoyez le message au fournisseur.'), tone: Tone.info, icon: Symbols.info_rounded),
              for (final g in groups) ...[
                SectionTitle((g['supplier'] as Json?)?['name'] as String? ?? tr('Fournisseur inconnu')),
                RowsCard(children: [for (final l in (g['lines'] as List).cast<Json>()) _line(l)]),
                const SizedBox(height: 8),
                ActionButton(
                  label: tr('Envoyer la commande'),
                  icon: Symbols.send_rounded,
                  onPressed: () async {
                    if (!(g['lines'] as List).cast<Json>().any((l) => (_quantities[l['productId']] ?? 0) > 0)) {
                      showDone(context, tr('Indiquez au moins une quantité.'));
                      return;
                    }
                    await _send(g, cafe);
                  },
                ),
              ],
            ],
          );
        },
      ),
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
    final sub = [
      tr('En stock {0} · seuil {1}', [quantity(l['inStock'] as int, unit), quantity(l['minThreshold'] as int, unit)]),
      if (conversion != null && q > 0) tr('soit {0}', [quantity(q * conversion, unit)]),
      if (price != null && q > 0) tr('≈ {0}', [dt(price * q)]),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text((l['designation'] as String?) ?? (l['product'] as String), style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(sub, style: TextStyle(color: AppColors.muted, fontSize: 13)),
              ],
            ),
          ),
          IconButton(tooltip: tr('Moins'), icon: const Icon(Symbols.remove_circle_rounded), onPressed: q == 0 ? null : () => setState(() => _quantities[id] = q - 1)),
          // Un appui sur le nombre permet de le saisir (utile au gramme ou au millilitre)
          Tooltip(
            message: tr('Saisir la quantité'),
            child: InkWell(
              onTap: () => _type(l),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                constraints: const BoxConstraints(minWidth: 52),
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(6)),
                child: Text('$q', maxLines: 1, softWrap: false, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
            ),
          ),
          IconButton(tooltip: tr('Plus'), icon: const Icon(Symbols.add_circle_rounded), onPressed: () => setState(() => _quantities[id] = q + 1)),
        ],
      ),
    );
  }
}
