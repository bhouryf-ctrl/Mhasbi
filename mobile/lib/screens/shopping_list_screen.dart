import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'scan_screen.dart';
import 'shelf_parts.dart';

/// Envoie un message par WhatsApp (sans numéro : WhatsApp demande à qui) ou un autre moyen.
/// Vrai quand il a seulement été copié.
Future<bool> deliverMessage(String way, String text, {String? phone, required String subject}) async {
  try {
    if (way == 'whatsapp') {
      var number = (phone ?? '').replaceAll(RegExp(r'\D'), '');
      if (number.startsWith('00')) number = number.substring(2);
      if (number.length == 8) number = '216$number';
      if (await launchUrl(Uri.https('wa.me', '/$number', {'text': text}), mode: LaunchMode.externalApplication)) return false;
    } else if (way == 'share') {
      await SharePlus.instance.share(ShareParams(text: text, subject: subject));
      return false;
    }
  } catch (_) {
    // Pas d'application pour l'envoyer : on copie le message
  }
  await Clipboard.setData(ClipboardData(text: text));
  return true;
}

/// La liste de courses en texte : un titre par fournisseur, une ligne par produit.
String shoppingMessage(String cafe, List<({String? supplier, List<String> lines})> groups) => [
  tr('Liste de courses pour {0} :', [cafe]),
  for (final g in groups) ...['', '*${g.supplier ?? tr('Fournisseur à choisir')}*', for (final l in g.lines) '- $l'],
].join('\n');

/// « Liste de courses » : tout ce qui est commandé et pas encore reçu, à cocher chez le fournisseur.
/// Le ticket de chaque fournisseur fait ensuite entrer les produits au stock.
class ShoppingListScreen extends StatefulWidget {
  const ShoppingListScreen({super.key});

  @override
  State<ShoppingListScreen> createState() => _ShoppingListScreenState();
}

class _ShoppingListScreenState extends State<ShoppingListScreen> {
  final _loader = GlobalKey<BandLoaderState<List<Json>>>();
  late final Draft _draft = Draft(SessionScope.api(context).storage, draftKey(context, 'shopping'));

  /// Lignes déjà prises, gardées sur ce téléphone même sans réseau : « commande-rang »
  final _taken = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final d = await _draft.read();
      if (d != null && mounted) setState(() => _taken.addAll((d['taken'] as List? ?? const []).cast<String>()));
    });
  }

  @override
  void dispose() {
    _draft.flush(_state);
    super.dispose();
  }

  Json _state() => {'taken': _taken.toList()};

  static List<Json> _lines(Json order) => (order['lines'] as List).cast<Json>();
  static String? _supplier(Json order) => (order['supplier'] as Json?)?['name'] as String?;
  static String _name(Json l) => l['product'] as String? ?? l['designation'] as String? ?? '';
  static String _quantity(Json l) => amountOf(l['quantity'] as int, l['unit'] as String? ?? 'u');

  Future<void> _share(List<Json> orders, String way) async {
    // Ce qui est déjà pris n'est pas redemandé
    final text = shoppingMessage(SessionScope.of(context).me?.cafe ?? '', [
      for (final o in orders)
        if (_left(o).isNotEmpty) (supplier: _supplier(o), lines: [for (final l in _left(o)) '${_name(l)} : ${_quantity(l)}']),
    ]);
    final copied = await deliverMessage(way, text, subject: tr('Liste de courses'));
    if (copied && mounted) showDone(context, tr('Liste copiée.'));
  }

  List<Json> _left(Json o) => [
    for (final (i, l) in _lines(o).indexed)
      if (!_taken.contains('${o['id']}-$i')) l,
  ];

  @override
  Widget build(BuildContext context) => BandLoader<List<Json>>(
    key: _loader,
    title: tr('Liste de courses'),
    load: () async => (await SessionScope.api(context).get('/api/purchase-orders') as List).cast<Json>(),
    builder: (context, orders, reload) {
      final total = orders.fold(0, (n, o) => n + _lines(o).length), left = orders.fold(0, (n, o) => n + _left(o).length);
      return BandPage(
        title: tr('Liste de courses'),
        sub: total == 0 ? null : (left == 0 ? tr('Tout est pris') : tr('{0} produits à prendre sur {1}', [left, total])),
        onRefresh: () async => reload(),
        actions: [
          if (left > 0) ...[
            BandAction(icon: Symbols.send_rounded, label: tr('Envoyer par WhatsApp'), primary: true, onTap: () => _share(orders, 'whatsapp')),
            BandAction(icon: Symbols.share_rounded, label: tr('Autre moyen'), onTap: () => _share(orders, 'share')),
          ],
        ],
        children: [
          if (orders.isEmpty)
            Panel(children: [Blank(icon: Symbols.shopping_basket_rounded, title: tr('Aucune course en attente'))])
          else
            Stack2(children: [for (final o in orders) _group(o)]),
        ],
      );
    },
  );

  Widget _group(Json o) {
    final done = _left(o).isEmpty;
    Future<void> receive() async {
      await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ScanScreen(order: (id: o['id'] as int, supplier: _supplier(o)))));
      await _loader.currentState?.reload();
    }

    final icon = const Icon(Symbols.receipt_long_rounded, size: 20), label = Text(tr('J\'ai le ticket : entrer au stock'));
    return Panel(
      title: _supplier(o) ?? tr('Fournisseur à choisir'),
      gap: 6,
      children: [
        Lines(children: [for (final (i, l) in _lines(o).indexed) _line('${o['id']}-$i', l)]),
        // Le bouton ressort une fois tout pris
        if (done) FilledButton.icon(onPressed: receive, icon: icon, label: label) else OutlinedButton.icon(onPressed: receive, icon: icon, label: label),
      ],
    );
  }

  Widget _line(String id, Json l) {
    final taken = _taken.contains(id), p = Palette.current;
    void toggle() {
      setState(() => taken ? _taken.remove(id) : _taken.add(id));
      _draft.save(_state);
    }

    final style = Txt.strong.copyWith(color: taken ? p.inkMuted : null, decoration: taken ? TextDecoration.lineThrough : null);
    return MergeSemantics(
      child: InkWell(
        onTap: toggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(
            children: [
              Checkbox(value: taken, onChanged: (_) => toggle()),
              const SizedBox(width: 4),
              Expanded(child: Text(_name(l), style: style)),
              const SizedBox(width: 12),
              Text(_quantity(l), style: style),
            ],
          ),
        ),
      ),
    );
  }
}
