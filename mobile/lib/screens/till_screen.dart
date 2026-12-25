import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/article_image.dart';
import '../ui/widgets.dart';
import 'credits_screen.dart';
import 'dish_options.dart';

/// Caisse (mode de vente « Caisse ») : le serveur touche les articles vendus, choisit espèces
/// ou carte, puis encaisse. Chaque ticket est numéroté ; les tickets du jour forment la vente
/// du jour « Caisse » et le stock baisse aussitôt.
class TillScreen extends StatefulWidget {
  const TillScreen({super.key});

  @override
  State<TillScreen> createState() => _TillScreenState();
}

class _TillScreenState extends State<TillScreen> {
  Json? _data;
  Object? _error;
  final _cart = <DishLine>[];

  /// Référence de la vente en cours d'envoi, et le panier qu'elle couvre
  String? _ref;
  String? _refFor;

  /// Pesées des articles vendus au poids : (article, grammes), une ligne par pesée
  final _weighed = <(int, int)>[];
  String _payment = 'cash';
  final _received = TextEditingController();
  final _customer = TextEditingController();
  String _search = '';
  String? _category;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _received.dispose();
    _customer.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await SessionScope.api(context).get('/api/till') as Json;
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<Json> get _articles => ((_data?['articles'] as List?) ?? const []).cast<Json>();
  Json? _article(int id) => _articles.where((a) => a['id'] == id).firstOrNull;
  int _weighedAmount(int id, int grams) => (((_article(id)?['salePrice'] as int?) ?? 0) * grams / 1000).round();
  int get _total => _cart.fold(0, (sum, l) => sum + l.amount) + _weighed.fold(0, (sum, w) => sum + _weighedAmount(w.$1, w.$2));
  bool get _isEmpty => _cart.isEmpty && _weighed.isEmpty;

  /// Article vendu au poids : le vendeur tape les grammes lus sur la balance
  Future<void> _weigh(int id) async {
    final a = _article(id);
    final grams = TextEditingController();
    final value = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('{0} : poids', [a?['name'] ?? ''])),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Prix au kilo : {0}', [dt(a?['salePrice'] as int? ?? 0)]), style: TypeScale.small),
            const SizedBox(height: Space.s),
            TextField(
              controller: grams,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('Grammes lus sur la balance'), suffixText: 'g'),
              onSubmitted: (v) => Navigator.pop(ctx, int.tryParse(v.trim())),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(grams.text.trim())), child: Text(tr('Ajouter'))),
        ],
      ),
    );
    grams.dispose();
    if (value != null && value > 0 && value <= 20000) setState(() => _weighed.add((id, value)));
  }

  static String _grams(int g) => g >= 1000 ? '${(g / 1000).toStringAsFixed(3).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '').replaceAll('.', ',')} kg' : '$g g';
  int? get _receivedAmount => _payment == 'cash' ? parseDt(_received.text) : null;

  /// Article touché : ajouté tel quel, ou après le choix de ses options
  Future<void> _add(int id) async {
    final a = _article(id);
    if (a == null) return;
    final line = optionsOf(a).isEmpty ? DishLine(a) : await askOptions(context, a, withNote: false);
    if (line != null && mounted) setState(() => addDish(_cart, line));
  }

  void _step(DishLine l, int delta) => setState(() {
    l.quantity += delta;
    if (l.quantity <= 0) _cart.remove(l);
  });

  /// Quantité par article, toutes options confondues (pastilles de la grille)
  Map<int, int> get _counts {
    final out = <int, int>{};
    for (final l in _cart) {
      out[l.articleId] = (out[l.articleId] ?? 0) + l.quantity;
    }
    return out;
  }

  Future<void> _sell() async {
    if (_isEmpty || _busy) return;
    final received = _receivedAmount;
    if (received != null && received < _total) {
      showError(context, tr('La somme reçue est plus petite que le total.'));
      return;
    }
    final customer = _customer.text.trim();
    if (_payment == 'credit' && customer.isEmpty) {
      showError(context, tr('Vente à crédit : écrivez le nom du client.'));
      return;
    }
    setState(() => _busy = true);
    try {
      // Référence de l'appareil : si le réseau coupe, la vente attend sur le téléphone
      // et, renvoyée plus tard, ne fait qu'un seul ticket.
      // Gardée tant que la vente n'est pas passée : un second appui après un réseau lent ne fait pas un second ticket
      final sig = '${_cart.map((l) => '${l.key}x${l.quantity}').join(',')}|${_weighed.map((w) => '${w.$1}g${w.$2}').join(',')}|$_payment';
      if (_refFor != sig) {
        _ref = 'till-${DateTime.now().microsecondsSinceEpoch}-${_cart.length}';
        _refFor = sig;
      }
      final ref = _ref!;
      final total = _total;
      final sent = await SessionScope.api(context).postOrQueue('/api/till/sell', {
        'lines': [
          for (final l in _cart) l.body,
          for (final w in _weighed) {'articleId': w.$1, 'grams': w.$2},
        ],
        'payment': _payment,
        'received': ?received,
        if (_payment == 'credit') 'customer': customer,
        'clientRef': ref,
      }, label: tr('Vente caisse {0}', [dt(total)]));
      setState(() {
        _ref = null;
        _refFor = null;
        _cart.clear();
        _weighed.clear();
        _received.clear();
        _customer.clear();
        _payment = 'cash';
      });
      if (sent == null) {
        if (mounted) showDone(context, tr('Pas de réseau : la vente est gardée sur le téléphone et sera envoyée dès le retour du réseau.'));
        return;
      }
      final ticket = sent as Json;
      await _load();
      if (!mounted) return;
      final change = ticket['change'] as int?;
      // Le message du ticket d'avant (et sa monnaie à rendre) laisse la place au nouveau
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          persist: false,
          content: Text(
            change != null && change > 0 ? tr('Ticket n°{0} encaissé · rendre {1}', [ticket['number'], dt(change)]) : tr('Ticket n°{0} encaissé · {1}', [ticket['number'], dt(ticket['total'] as int)]),
          ),
          action: SnackBarAction(label: tr('Imprimer'), onPressed: () => _print(ticket)),
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _print(Json ticket) async {
    final api = SessionScope.api(context);
    try {
      final bytes = await api.bytes('/api/till/tickets/${ticket['id']}/ticket');
      final name = 'ticket-${ticket['number']}.html';
      if (printHtml(bytes)) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'text/html', name: name)],
          fileNameOverrides: [name],
          subject: tr('Ticket'),
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _openTicket(Json ticket) async {
    final canCancel = _data?['canCancel'] == true;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Ticket n°{0}', [ticket['number']]), style: AppText.h2),
              const SizedBox(height: 4),
              Text(
                '${_time(ticket['createdAt'] as String)} · ${ticket['seller']} · ${_payLabel(ticket['payment'] as String?)}${ticket['customer'] == null ? '' : ' · ${ticket['customer']}'}',
                style: TypeScale.small,
              ),
              const SizedBox(height: Space.m),
              for (final l in (ticket['lines'] as List).cast<Json>())
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(child: Text('${l['quantity']} × ${l['label']}')),
                      Text(dt(l['amount'] as int)),
                    ],
                  ),
                ),
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text(tr('Total'), style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  Text(dt(ticket['total'] as int), style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
              if (ticket['cancelled'] == true) ...[
                const SizedBox(height: Space.s),
                Notice(tr('Ticket annulé{0}', [ticket['reason'] == null ? '' : ' : ${ticket['reason']}']), tone: Tone.danger),
              ],
              const SizedBox(height: Space.m),
              Wrap(
                spacing: Space.s,
                runSpacing: Space.s,
                children: [
                  OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'print'), icon: const Icon(Symbols.print_rounded), label: Text(tr('Imprimer'))),
                  if (ticket['cancelled'] != true && ticket['payment'] != 'credit')
                    for (final m in const ['cash', 'card', 'd17'])
                      if (m != ticket['payment'])
                        OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'pay:$m'), icon: const Icon(Symbols.sync_alt_rounded), label: Text(tr('Payé en {0}', [_payLabel(m).toLowerCase()]))),
                  if (canCancel && ticket['cancelled'] != true)
                    TextButton.icon(
                      onPressed: () => Navigator.pop(ctx, 'cancel'),
                      icon: const Icon(Symbols.cancel_rounded),
                      label: Text(tr('Annuler le ticket')),
                      style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    final api = SessionScope.api(context);
    try {
      switch (action) {
        case 'print':
          await _print(ticket);
        case final String m when m.startsWith('pay:'):
          await api.post('/api/till/tickets/${ticket['id']}/payment', {'payment': m.substring(4)});
          await _load();
        case 'cancel':
          final reason = await _askReason();
          if (reason == null) return;
          await api.post('/api/till/tickets/${ticket['id']}/cancel', {'reason': reason});
          await _load();
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Ticket annulé : vente retirée, stock rendu.'))));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<String?> _askReason() {
    final controller = TextEditingController(text: tr('Erreur de saisie'));
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Annuler le ticket')),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(labelText: tr('Motif')),
          maxLength: 200,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Retour'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text(tr('Annuler le ticket'))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PageBar(
        title: Text(tr('Caisse')),
        actions: [
          IconButton(
            tooltip: tr('Crédits clients'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CreditsScreen())).then((_) => _load()),
            icon: const Icon(Symbols.menu_book_rounded),
          ),
          IconButton(tooltip: tr('Actualiser'), onPressed: _load, icon: const Icon(Symbols.refresh_rounded)),
        ],
      ),
      body: _data?['canSell'] == false
          ? Center(
              child: Padding(padding: const EdgeInsets.all(Space.l), child: Notice(tr('Le propriétaire n\'a pas ouvert la caisse à votre compte. Demandez-lui dans Réglages, Caisse.'))),
            )
          : _data == null
          ? (_error == null ? const Center(child: CircularProgressIndicator()) : Center(child: Text(_error is ApiException ? _error.toString() : tr('Une erreur est survenue. Réessayez.'))))
          : LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth >= 900;
                final grid = _ArticleGrid(
                  articles: _filtered(),
                  categories: _categories(),
                  category: _category,
                  cart: _counts,
                  onSearch: (v) => setState(() => _search = v),
                  onCategory: (c) => setState(() => _category = c),
                  onAdd: (id) => _article(id)?['soldByWeight'] == true ? _weigh(id) : _add(id),
                );
                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: grid),
                      SizedBox(width: 400, child: _ticketPanel()),
                    ],
                  );
                }
                return Column(
                  children: [
                    Expanded(child: grid),
                    _phoneBar(),
                  ],
                );
              },
            ),
    );
  }

  List<String> _categories() => {for (final a in _articles) (a['category'] as String?) ?? tr('Autres')}.toList();

  List<Json> _filtered() {
    final q = _search.trim().toLowerCase();
    return _articles.where((a) {
      final cat = (a['category'] as String?) ?? tr('Autres');
      if (_category != null && cat != _category) return false;
      return q.isEmpty || (a['name'] as String).toLowerCase().contains(q);
    }).toList();
  }

  Widget _phoneBar() => Material(
    color: AppColors.card,
    shape: Border(top: BorderSide(color: AppColors.line)),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('{0} article(s)', [_cart.fold<int>(0, (a, l) => a + l.quantity) + _weighed.length]), style: TypeScale.small),
                  Text(dt(_total), style: AppText.h2),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: _isEmpty
                  ? null
                  : () => showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      showDragHandle: true,
                      builder: (ctx) => StatefulBuilder(
                        builder: (ctx, setSheet) => Padding(
                          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
                          child: SizedBox(
                            height: MediaQuery.of(ctx).size.height * .8,
                            child: _ticketPanel(onChanged: () => setSheet(() {}), onDone: () => Navigator.pop(ctx)),
                          ),
                        ),
                      ),
                    ),
              icon: const Icon(Symbols.receipt_long_rounded),
              label: Text(tr('Voir le ticket')),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _ticketPanel({VoidCallback? onChanged, VoidCallback? onDone}) {
    void changed(VoidCallback f) {
      setState(f);
      onChanged?.call();
    }

    final totals = (_data?['totals'] as Json?) ?? const {};
    final tickets = ((_data?['tickets'] as List?) ?? const []).cast<Json>();
    final received = _receivedAmount;
    final change = received == null ? null : received - _total;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.card,
        border: BorderDirectional(start: BorderSide(color: AppColors.line)),
      ),
      child: ListView(
        padding: const EdgeInsets.all(Space.m),
        children: [
          Row(
            children: [
              Expanded(child: Text(tr('Ticket en cours'), style: AppText.h2)),
              if (!_isEmpty)
                TextButton(
                  onPressed: () => changed(() {
                    _cart.clear();
                    _weighed.clear();
                  }),
                  child: Text(tr('Vider')),
                ),
            ],
          ),
          const SizedBox(height: Space.s),
          for (final (i, w) in _weighed.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${_article(w.$1)?['name'] ?? ''} · ${_grams(w.$2)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(dt(_weighedAmount(w.$1, w.$2)), style: TypeScale.small),
                      ],
                    ),
                  ),
                  IconButton(tooltip: tr('Retirer'), onPressed: () => changed(() => _weighed.removeAt(i)), icon: const Icon(Symbols.delete_rounded)),
                ],
              ),
            ),
          if (_isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.m),
              child: Text(tr('Touchez un article pour l\'ajouter au ticket.'), style: TextStyle(color: AppColors.muted)),
            )
          else
            for (final e in [..._cart])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.article['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text([if (e.detail.isNotEmpty) e.detail, dt(e.amount)].join(' · '), style: TypeScale.small),
                        ],
                      ),
                    ),
                    IconButton(tooltip: tr('Un de moins'), onPressed: () => changed(() => _step(e, -1)), icon: const Icon(Symbols.remove_circle_rounded)),
                    SizedBox(
                      width: 28,
                      child: Text(
                        '${e.quantity}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    IconButton(tooltip: tr('Un de plus'), onPressed: () => changed(() => _step(e, 1)), icon: const Icon(Symbols.add_circle_rounded)),
                  ],
                ),
              ),
          const Divider(height: Space.l),
          Row(
            children: [
              Expanded(child: Text(tr('Total'), style: AppText.h2)),
              Flexible(child: MainAmount(_total)),
            ],
          ),
          const SizedBox(height: Space.m),
          Text(tr('Mode de paiement'), style: TypeScale.table.copyWith(color: AppColors.muted)),
          const SizedBox(height: Space.xs),
          ResponsiveGrid(
            phone: 2,
            tablet: 4,
            desktop: 4,
            gap: Space.xs,
            children: [
              for (final m in const ['cash', 'card', 'd17', 'credit']) _PayMode(icon: _payIcon(m), label: _payLabel(m), selected: _payment == m, onTap: () => changed(() => _payment = m)),
            ],
          ),
          if (_payment == 'credit') ...[
            const SizedBox(height: Space.m),
            TextField(
              controller: _customer,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr('Nom du client'), helperText: tr('Il paiera plus tard : la somme s\'ajoute à ce qu\'il doit.')),
              onChanged: (_) => changed(() {}),
            ),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.s,
              runSpacing: Space.s,
              children: [
                for (final n in ((_data?['customers'] as List?) ?? const []).cast<String>().where((n) => n.toLowerCase().contains(_customer.text.trim().toLowerCase())).take(6))
                  ActionChip(label: Text(n), onPressed: () => changed(() => _customer.text = n)),
              ],
            ),
          ],
          if (_payment == 'cash') ...[
            const SizedBox(height: Space.m),
            TextField(
              controller: _received,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Somme reçue (facultatif)'), suffixText: 'DT'),
              onChanged: (_) => changed(() {}),
            ),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.s,
              runSpacing: Space.s,
              children: [
                if (_total > 0) ActionChip(label: Text(tr('Somme exacte')), onPressed: () => changed(() => _received.text = dtInput(_total))),
                for (final note in [5000, 10000, 20000, 50000])
                  if (note >= _total) ActionChip(label: Text(dt(note)), onPressed: () => changed(() => _received.text = dtInput(note))),
              ],
            ),
            if (change != null && !_isEmpty) ...[
              const SizedBox(height: Space.s),
              Notice(change < 0 ? tr('Il manque {0}.', [dt(-change)]) : tr('Monnaie à rendre : {0}', [dt(change)]), tone: change < 0 ? Tone.danger : Tone.ok),
            ],
          ],
          const SizedBox(height: Space.m),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), textStyle: TypeScale.h3),
            onPressed: _isEmpty || _busy
                ? null
                : () async {
                    await _sell();
                    onDone?.call();
                  },
            icon: const Icon(Symbols.point_of_sale_rounded),
            label: Text(_isEmpty ? tr('Encaisser') : tr('Encaisser {0}', [dt(_total)])),
          ),
          const SizedBox(height: Space.l),
          SectionTitle(tr('Aujourd\'hui')),
          if (totals['total'] == null)
            Text(tr('{0} ticket(s) aujourd\'hui', [totals['count'] ?? 0]), style: TypeScale.small)
          else
            Text(
              [
                tr('{0} ticket(s) · {1}', [totals['count'] ?? 0, dt(totals['total'] as int? ?? 0)]),
                tr('espèces {0}', [dt(totals['cash'] as int? ?? 0)]),
                tr('carte {0}', [dt(totals['card'] as int? ?? 0)]),
                if ((totals['d17'] as int? ?? 0) > 0) tr('D17 {0}', [dt(totals['d17'] as int)]),
                if ((totals['credit'] as int? ?? 0) > 0) tr('à crédit {0}', [dt(totals['credit'] as int)]),
              ].join(' · '),
              style: TypeScale.small,
            ),
          const SizedBox(height: Space.s),
          for (final t in tickets.take(30))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              onTap: () => _openTicket(t),
              leading: Icon(_payIcon(t['payment'] as String?), color: t['cancelled'] == true ? AppColors.muted : null),
              title: Text(tr('n°{0} · {1}', [t['number'], _time(t['createdAt'] as String)]), style: TextStyle(decoration: t['cancelled'] == true ? TextDecoration.lineThrough : null)),
              subtitle: Text(
                t['cancelled'] == true
                    ? tr('Annulé')
                    : [
                        t['seller'] as String,
                        if (t['customer'] != null) tr('crédit de {0}', [t['customer']]),
                      ].join(' · '),
              ),
              trailing: Text(dt(t['total'] as int), style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }
}

/// Un mode de paiement : icône au-dessus du mot, jamais coupé.
class _PayMode extends StatelessWidget {
  const _PayMode({required this.icon, required this.label, required this.selected, required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final fg = selected ? p.onPrimary : p.ink;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? p.primary : p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.field),
          side: BorderSide(color: selected ? p.primary : p.borderStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.xxs, vertical: Space.xs),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 24, color: fg),
                const SizedBox(height: Space.xxs),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: TypeScale.table.copyWith(color: fg, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _payLabel(String? m) => switch (m) {
  'card' => tr('Carte'),
  'd17' => tr('D17'),
  'credit' => tr('Crédit'),
  _ => tr('Espèces'),
};

IconData _payIcon(String? m) => switch (m) {
  'card' => Symbols.credit_card_rounded,
  'd17' => Symbols.phone_iphone_rounded,
  'credit' => Symbols.menu_book_rounded,
  _ => Symbols.payments_rounded,
};

String _time(String iso) {
  final d = DateTime.parse(iso).toLocal();
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class _ArticleGrid extends StatelessWidget {
  const _ArticleGrid({required this.articles, required this.categories, required this.category, required this.cart, required this.onSearch, required this.onCategory, required this.onAdd});

  final List<Json> articles;
  final List<String> categories;
  final String? category;
  final Map<int, int> cart;
  final ValueChanged<String> onSearch;
  final ValueChanged<String?> onCategory;
  final ValueChanged<int> onAdd;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.s),
          child: TextField(
            onChanged: onSearch,
            decoration: InputDecoration(prefixIcon: const Icon(Symbols.search_rounded), hintText: tr('Chercher un article')),
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: ChoiceChip(label: Text(tr('Tout')), selected: category == null, onSelected: (_) => onCategory(null)),
              ),
              for (final c in categories)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: ChoiceChip(label: Text(c), selected: category == c, onSelected: (_) => onCategory(c)),
                ),
            ],
          ),
        ),
        Expanded(
          child: articles.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(Space.l),
                    child: Text(tr('Aucun article avec un prix de vente. Ajoutez les prix dans « Articles et prix ».'), textAlign: TextAlign.center),
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(Space.m),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 190, mainAxisExtent: 152, crossAxisSpacing: Space.s, mainAxisSpacing: Space.s),
                  itemCount: articles.length,
                  itemBuilder: (context, i) {
                    final a = articles[i];
                    final id = a['id'] as int;
                    final count = cart[id] ?? 0;
                    return Semantics(
                      button: true,
                      label: tr('{0}, {1}. Toucher pour ajouter 1.', [a['name'], dt(a['salePrice'] as int)]),
                      child: Material(
                        color: count > 0 ? AppColors.accentSoft : AppColors.card,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(Radii.field),
                          side: BorderSide(color: count > 0 ? AppColors.accent.withValues(alpha: .45) : AppColors.line, width: count > 0 ? 1.4 : 1),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => onAdd(id),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                height: 64,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ArticleImage(articleId: id, name: a['name'] as String, category: a['category'] as String?, hasPhoto: a['hasPhoto'] == true, iconSize: 28, stock: false),
                                    if (count > 0)
                                      PositionedDirectional(
                                        top: 6,
                                        end: 6,
                                        child: Container(
                                          constraints: const BoxConstraints(minWidth: 30),
                                          height: 30,
                                          alignment: Alignment.center,
                                          padding: const EdgeInsets.symmetric(horizontal: 8),
                                          decoration: BoxDecoration(
                                            color: AppColors.accent,
                                            borderRadius: BorderRadius.circular(Radii.pill),
                                            border: Border.all(color: Colors.white, width: 2),
                                          ),
                                          child: Text(
                                            '$count',
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(Space.s, Space.xs, Space.xs, Space.xs),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        a['name'] as String,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TypeScale.table.copyWith(fontWeight: FontWeight.w500, height: 1.25),
                                      ),
                                      const Spacer(),
                                      Text(a['soldByWeight'] == true ? tr('{0} le kilo', [dt(a['salePrice'] as int)]) : dt(a['salePrice'] as int), style: TypeScale.h3),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
