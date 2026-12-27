import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'service_kit.dart';

/// Production du jour : pièces préparées le matin, invendues le soir,
/// et la quantité conseillée (calculée sur les mêmes jours des semaines passées).
class ProductionScreen extends StatefulWidget {
  const ProductionScreen({super.key});

  @override
  State<ProductionScreen> createState() => _ProductionScreenState();
}

class _ProductionScreenState extends State<ProductionScreen> {
  DateTime _date = DateTime.now();
  Json? _day;
  List<Json> _articles = const [];
  Object? _error;
  bool _busy = false;
  final Map<int, TextEditingController> _made = {};
  final Map<int, TextEditingController> _unsold = {};

  String get _iso => '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [..._made.values, ..._unsold.values]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Autre jour : ses propres quantités, jamais celles du jour qu'on quitte.
  void _shift(int days) {
    setState(() {
      _date = DateTime(_date.year, _date.month, _date.day + days);
      _day = null;
      _error = null;
    });
    _load();
  }

  Future<void> _load() async {
    final api = SessionScope.api(context);
    final day = _iso;
    try {
      final results = await Future.wait([api.get('/api/production?date=$day'), api.get('/api/production/articles')]);
      // Réponse d'un jour déjà quitté : ignorée
      if (!mounted || day != _iso) return;
      setState(() {
        _day = results[0] as Json;
        _articles = (results[1] as List).cast<Json>();
        _error = null;
        for (final i in _items) {
          final id = i['articleId'] as int;
          (_made[id] ??= TextEditingController()).text = (i['made'] as int) > 0 ? '${i['made']}' : '';
          (_unsold[id] ??= TextEditingController()).text = i['unsold'] == null ? '' : '${i['unsold']}';
        }
      });
    } catch (e) {
      if (mounted && day == _iso) setState(() => _error = e);
    }
  }

  List<Json> get _items => ((_day?['items'] as List?) ?? const []).cast<Json>();

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await SessionScope.api(context).put('/api/production', {
        'date': _iso,
        'lines': [
          for (final id in _items.map((i) => i['articleId'] as int))
            {'articleId': id, 'made': int.tryParse(_made[id]!.text.trim()) ?? 0, if (_unsold[id] != null) 'unsold': _unsold[id]!.text.trim().isEmpty ? null : int.tryParse(_unsold[id]!.text.trim())},
        ],
      });
      if (!mounted) return;
      showDone(context, tr('Production enregistrée.'));
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addArticle() async {
    final shown = {for (final i in _items) i['articleId']};
    final choice = await showModalBottomSheet<Json>(
      context: context,
      builder: (ctx) => ListView(
        children: [
          for (final a in _articles.where((a) => !shown.contains(a['id'])))
            ListTile(title: Text(a['name'] as String), subtitle: Text(trServer(a['category'] as String?)), onTap: () => Navigator.pop(ctx, a)),
        ],
      ),
    );
    if (choice == null) return;
    final id = choice['id'] as int;
    setState(() {
      (_made[id] ??= TextEditingController()).clear();
      (_unsold[id] ??= TextEditingController()).clear();
      _day = {
        ...?_day,
        'items': [
          ..._items,
          {'articleId': id, 'name': choice['name'], 'made': 0, 'unsold': null, 'sold': null, 'suggested': null, 'why': null},
        ],
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PageBar(
        title: Text(tr('Production du jour')),
        actions: [
          IconButton(
            tooltip: tr('Jour précédent'),
            onPressed: () => _shift(-1),
            icon: const Icon(Symbols.chevron_left_rounded),
          ),
          Center(child: Text(date(_iso, weekday: true), style: const TextStyle(color: Colors.white))),
          IconButton(
            tooltip: tr('Jour suivant'),
            onPressed: _date.isAfter(DateTime.now()) ? null : () => _shift(1),
            icon: const Icon(Symbols.chevron_right_rounded),
          ),
        ],
      ),
      body: _day == null
          ? (_error == null
                ? const PageSkeleton()
                : Center(
                    child: EmptyState(title: tr('Production indisponible'), message: '$_error', art: EmptyArt.cup, action: tr('Réessayer'), onAction: _load),
                  ))
          : ListView(
              padding: const EdgeInsets.all(Space.m),
              children: [
                Notice(tr('Le matin : notez les pièces préparées. Le soir : notez les invendus. Mhasbi conseille la quantité à préparer selon les mêmes jours des semaines passées.'), tone: Tone.info),
                const SizedBox(height: Space.s),
                if ((_day!['unsoldValue'] as int? ?? 0) > 0) Notice(tr('Invendus de ce jour : {0} au prix de vente.', [dt(_day!['unsoldValue'] as int)]), tone: Tone.warn),
                for (final i in _items) _row(i),
                const SizedBox(height: Space.s),
                OutlinedButton.icon(onPressed: _addArticle, icon: const Icon(Symbols.add_rounded, size: 18), label: Text(tr('Ajouter un article'))),
                const SizedBox(height: Space.m),
                FilledButton.icon(onPressed: _busy ? null : _save, icon: const Icon(Symbols.save_rounded, size: 18), label: Text(tr('Enregistrer'))),
              ],
            ),
    );
  }

  Widget _row(Json i) {
    final id = i['articleId'] as int;
    final suggested = i['suggested'] as int?;
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(i['name'] as String, style: TypeScale.h2),
            if (suggested != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(tr('Conseil : en préparer {0} ({1})', [suggested, trServer(i['why'] as String?)]), style: TypeScale.small),
              ),
            const SizedBox(height: Space.s),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _made[id],
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: tr('Préparées')),
                  ),
                ),
                const SizedBox(width: Space.s),
                Expanded(
                  child: TextField(
                    controller: _unsold[id],
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: tr('Invendues le soir')),
                  ),
                ),
              ],
            ),
            if (i['sold'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(tr('Vendues : {0}', [i['sold']]), style: TypeScale.small),
              ),
          ],
        ),
      ),
    );
  }
}

/// Commandes de gâteaux : retrait (jour et heure), prix, acompte, reste à payer, état.
class CakeOrdersScreen extends StatefulWidget {
  const CakeOrdersScreen({super.key});

  @override
  State<CakeOrdersScreen> createState() => _CakeOrdersScreenState();
}

class _CakeOrdersScreenState extends State<CakeOrdersScreen> {
  final _loader = GlobalKey<LoaderState<List<Json>>>();

  static const _next = {'pending': 'ready', 'ready': 'collected'};
  static String _nextLabel(String s) => s == 'pending' ? tr('Marquer prête') : tr('Retirée par le client');

  Future<void> _edit([Json? order]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CakeForm(order: order),
    );
    if (saved == true) _loader.currentState?.reload();
  }

  /// L'argent passe par la caisse du jour : clôturée, elle se rouvre d'abord.
  Future<void> _status(Json o, String status) async {
    final money = o['till'] == true && ((status == 'collected' && (o['balance'] as int) > 0) || (status == 'cancelled' && (o['deposit'] as int) > 0));
    return money ? whenDayOpen(context, () => _change(o, status)) : _change(o, status);
  }

  Future<void> _change(Json o, String status) async {
    if (!mounted) return;
    final till = o['till'] == true;
    // Retrait : le reste s'encaisse d'abord
    if (till && status == 'collected' && (o['balance'] as int) > 0 && !await _pay(o)) return;
    if (!mounted) return;
    bool? refund;
    if (till && status == 'cancelled' && (o['deposit'] as int) > 0) {
      refund = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Annuler la commande')),
          content: Text(tr('{0} déjà encaissés. Rendre cet argent au client annule son ticket de caisse.', [dt(o['deposit'] as int)])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Retour'))),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Garder l\'acompte'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Rendre l\'acompte'))),
          ],
        ),
      );
      if (refund == null || !mounted) return;
    }
    try {
      await SessionScope.api(context).patch('/api/cake-orders/${o['id']}', {'status': status, 'refund': ?refund});
      if (!mounted) return;
      if (!till && status == 'collected' && (o['balance'] as int) > 0) {
        showDone(context, tr('Reste à encaisser : {0}. Enregistrez la vente en caisse comme d\'habitude.', [dt(o['balance'] as int)]));
      }
      _loader.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Encaisse l'acompte ou le solde : un ticket de caisse. Rend vrai si l'argent est encaissé.
  Future<bool> _pay(Json o) async {
    final amount = TextEditingController(text: dtInput(o['balance'] as int));
    final ref = 'cake-${o['id']}-${DateTime.now().microsecondsSinceEpoch}';
    var method = 'cash';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Encaisser · {0}', [o['customerName']])),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Reste à payer : {0}', [dt(o['balance'] as int)])),
            const SizedBox(height: Space.s),
            MoneyField(controller: amount, label: tr('Montant')),
            const SizedBox(height: Space.s),
            _MethodField(onChanged: (m) => method = m),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Encaisser'))),
        ],
      ),
    );
    final value = parseDt(amount.text);
    if (ok != true || !mounted) return false;
    try {
      await SessionScope.api(context).post('/api/cake-orders/${o['id']}/pay', {'amount': value ?? 0, 'payment': method, 'clientRef': ref});
      if (!mounted) return false;
      showDone(context, tr('Encaissé : {0}. Le ticket est dans la caisse.', [dt(value ?? 0)]));
      _loader.currentState?.reload();
      return value == o['balance'];
    } catch (e) {
      if (mounted) showError(context, e);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PageBar(
        title: Text(tr('Commandes de gâteaux')),
        actions: [PageAction(onPressed: () => _edit(), icon: Symbols.add_rounded, label: tr('Nouvelle commande'))],
      ),
      body: Loader<List<Json>>(
        key: _loader,
        load: () async => ((await SessionScope.api(context).get('/api/cake-orders')) as List).cast<Json>(),
        builder: (context, orders, reload) {
          final open = orders.where((o) => ['pending', 'ready'].contains(o['status'])).toList();
          final done = orders.where((o) => !['pending', 'ready'].contains(o['status'])).toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 96),
            children: [
              if (open.isEmpty) Notice(tr('Aucune commande à préparer. Touchez « Nouvelle commande » quand un client commande un gâteau.'), tone: Tone.info),
              for (final o in open) _card(o),
              if (done.isNotEmpty) ...[SectionTitle(tr('Retirées ou annulées (7 derniers jours)')), for (final o in done) _card(o)],
            ],
          );
        },
      ),
    );
  }

  Widget _card(Json o) {
    final status = o['status'] as String;
    final at = DateTime.parse(o['pickupAt'] as String);
    final soon = at.difference(DateTime.now()).inHours < 24 && ['pending', 'ready'].contains(status);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(o['customerName'] as String, style: TypeScale.h2)),
                StatusPill(trServer(o['statusLabel'] as String), tone: status == 'ready' ? PillTone.success : (status == 'pending' ? PillTone.warning : PillTone.neutral), dense: true),
              ],
            ),
            Text(o['description'] as String),
            const SizedBox(height: 4),
            Text(
              tr('Retrait : {0} à {1}', [date((o['pickupAt'] as String).substring(0, 10), weekday: true), (o['pickupAt'] as String).substring(11)]),
              style: TextStyle(fontWeight: FontWeight.w600, color: soon ? AppColors.danger : null),
            ),
            Text(tr('Prix {0} · acompte {1} · reste {2}', [dt(o['price'] as int), dt(o['deposit'] as int), dt(o['balance'] as int)]), style: TypeScale.small),
            if (o['phone'] != null) Text(ltr(o['phone'] as String), style: TypeScale.small),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.xs,
              children: [
                if (_next[status] != null) FilledButton(onPressed: () => _status(o, _next[status]!), child: Text(_nextLabel(status))),
                if (o['till'] == true && status != 'cancelled' && (o['balance'] as int) > 0) OutlinedButton(onPressed: () => whenDayOpen(context, () => _pay(o)), child: Text(tr('Encaisser'))),
                if (['pending', 'ready'].contains(status)) OutlinedButton(onPressed: () => _edit(o), child: Text(tr('Modifier'))),
                if (['pending', 'ready'].contains(status)) TextButton(onPressed: () => _status(o, 'cancelled'), child: Text(tr('Annuler la commande'))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Moyen de paiement d'un acompte ou d'un solde
class _MethodField extends StatelessWidget {
  const _MethodField({required this.onChanged});

  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
    initialValue: 'cash',
    decoration: InputDecoration(labelText: tr('Paiement')),
    items: [
      DropdownMenuItem(value: 'cash', child: Text(tr('Espèces'))),
      DropdownMenuItem(value: 'card', child: Text(tr('Carte'))),
      DropdownMenuItem(value: 'd17', child: Text(tr('D17'))),
    ],
    onChanged: (v) => onChanged(v ?? 'cash'),
  );
}

class _CakeForm extends StatefulWidget {
  const _CakeForm({this.order});

  final Json? order;

  @override
  State<_CakeForm> createState() => _CakeFormState();
}

class _CakeFormState extends State<_CakeForm> {
  late final _name = TextEditingController(text: widget.order?['customerName'] as String?);
  late final _phone = TextEditingController(text: widget.order?['phone'] as String?);
  late final _description = TextEditingController(text: widget.order?['description'] as String?);
  late final _price = TextEditingController(text: widget.order == null ? '' : dtInput(widget.order!['price'] as int));
  late final _deposit = TextEditingController(text: widget.order == null ? '' : dtInput(widget.order!['deposit'] as int));
  late DateTime _at = widget.order == null ? DateTime.now().add(const Duration(days: 1)).copyWith(hour: 17, minute: 0) : DateTime.parse(widget.order!['pickupAt'] as String);
  late int? _vat = widget.order?['vatRate'] as int?;
  String _method = 'cash';
  bool _busy = false;

  /// Avec la caisse, l'acompte d'une commande déjà prise s'ajoute par « Encaisser »
  bool get _editDeposit => widget.order == null || widget.order!['till'] != true;

  @override
  void dispose() {
    for (final c in [_name, _phone, _description, _price, _deposit]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _iso => '${_at.year}-${_at.month.toString().padLeft(2, '0')}-${_at.day.toString().padLeft(2, '0')}T${_at.hour.toString().padLeft(2, '0')}:${_at.minute.toString().padLeft(2, '0')}';

  Future<void> _pick() async {
    final d = await showDatePicker(context: context, initialDate: _at, firstDate: DateTime.now().subtract(const Duration(days: 1)), lastDate: DateTime.now().add(const Duration(days: 365)));
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
    if (t == null) return;
    setState(() => _at = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  Future<void> _save() {
    final cash = widget.order == null && (parseDt(_deposit.text) ?? 0) > 0 && (SessionScope.of(context).me?.has('register') ?? false);
    return cash ? whenDayOpen(context, _send) : _send();
  }

  Future<void> _send() async {
    if (!mounted) return;
    setState(() => _busy = true);
    final body = {
      'customerName': _name.text.trim(),
      'phone': _phone.text.trim(),
      'description': _description.text.trim(),
      'pickupAt': _iso,
      'price': parseDt(_price.text) ?? 0,
      if (_editDeposit) 'deposit': parseDt(_deposit.text) ?? 0,
      if (widget.order == null) 'payment': _method,
      'vatRate': ?_vat,
    };
    try {
      final api = SessionScope.api(context);
      widget.order == null ? await api.post('/api/cake-orders', body) : await api.patch('/api/cake-orders/${widget.order!['id']}', body);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, MediaQuery.viewInsetsOf(context).bottom + Space.m),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.order == null ? tr('Nouvelle commande de gâteau') : tr('Modifier la commande'), style: TypeScale.h2),
            const SizedBox(height: Space.s),
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: tr('Nom du client')),
            ),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: tr('Téléphone (facultatif)')),
            ),
            TextField(
              controller: _description,
              maxLines: 3,
              maxLength: 500,
              decoration: InputDecoration(labelText: tr('Gâteau voulu (taille, parfum, inscription…)')),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Symbols.event_rounded),
              title: Text(tr('Retrait : {0} à {1}', [date(_iso.substring(0, 10), weekday: true), _iso.substring(11)])),
              trailing: TextButton(onPressed: _pick, child: Text(tr('Changer'))),
            ),
            Row(
              children: [
                Expanded(
                  child: MoneyField(controller: _price, label: tr('Prix'), required: false),
                ),
                if (_editDeposit) ...[
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: MoneyField(controller: _deposit, label: tr('Acompte versé'), required: false),
                  ),
                ],
              ],
            ),
            if (widget.order == null && (SessionScope.of(context).me?.has('register') ?? false)) ...[
              const SizedBox(height: Space.s),
              _MethodField(onChanged: (m) => _method = m),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(tr('L\'acompte entre dans la caisse du jour, avec un ticket.'), style: TypeScale.small),
              ),
            ],
            const SizedBox(height: Space.s),
            DropdownButtonFormField<int>(
              initialValue: _vat,
              decoration: InputDecoration(labelText: tr('TVA')),
              items: [
                if (widget.order == null) DropdownMenuItem(child: Text(tr('Comme la dernière commande'))),
                for (final r in const [0, 7, 13, 19]) DropdownMenuItem(value: r, child: Text(ltr('$r %'))),
              ],
              onChanged: (v) => setState(() => _vat = v),
            ),
            const SizedBox(height: Space.m),
            FilledButton(onPressed: _busy ? null : _save, child: Text(tr('Enregistrer'))),
          ],
        ),
      ),
    );
  }
}
