/// À emporter et livraison : le client et son heure, l'état de la commande, le livreur, l'encaissement.
library;

import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../core/waiting_tables.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'checkout_sheet.dart';
import 'loyalty_card.dart';
import 'service_kit.dart';
import 'table_service.dart';

bool isAway(Json o) => o['away'] != null;
bool isDelivery(Json o) => o['away'] == 'delivery';

String awayKind(String? kind) => kind == 'delivery' ? tr('À livrer') : tr('À emporter');

/// « Table 4 », ou « À livrer · Amira » ; sans nom, le numéro du ticket.
String orderName(Json o) {
  if (!isAway(o)) return o['till'] == true ? tr('Caisse') : o['table'] as String;
  final name = o['customer'] ?? (o['ticketNumber'] == null ? null : tr('n° {0}', [o['ticketNumber']]));
  return [awayKind(o['away'] as String), ?name].join(' · ');
}

/// Commandes sans table encore à préparer, à remettre ou à encaisser : la plus pressée d'abord.
List<Json> awayOpen(List<Json> orders) =>
    orders.where((o) => isAway(o) && orderState(o).index < OrderState.done.index).toList()
      ..sort((a, b) => dueFrom(a).compareTo(dueFrom(b)));

/// Où en est une commande sans table, dans ses mots.
(String, Mood) awayWords(Json o) => switch (orderState(o)) {
  _ when o['waiting'] == true => (tr('À envoyer'), Mood.warn),
  OrderState.ready || OrderState.preparing when o['departedAt'] != null => (tr('En route'), Mood.plain),
  OrderState.ready => (isDelivery(o) ? tr('Prête à partir') : tr('Prête à remettre'), Mood.ok),
  final s => stateWords(s),
};

/// Commandes livrées ou en route et pas encore réglées, par livreur : l'argent qu'il doit rapporter.
Map<String, List<Json>> courierDebts(List<Json> orders) {
  final by = <String, List<Json>>{};
  for (final o in orders) {
    if (o['courier'] != null && o['departedAt'] != null && o['status'] == 'validated' && o['paid'] != true) by.putIfAbsent(o['courier'] as String, () => []).add(o);
  }
  return by;
}

int dueOf(List<Json> orders) => orders.fold(0, (s, o) => s + (o['due'] as int? ?? o['total'] as int));

String deliveries(int n) => n == 1 ? tr('1 livraison') : tr('{0} livraisons', [n]);

// ---------------------------------------------------------------------------------------------
// Le client
// ---------------------------------------------------------------------------------------------

/// Client d'une commande sans table : kind, name, phone, address, wantedAt, fee. null : fenêtre fermée.
/// [onChanged] garde la saisie si la fenêtre se ferme.
Future<Json?> askAway(BuildContext context, {required Json client, required int total, required ValueChanged<Json> onChanged}) => openSheet<Json>(
  context,
  title: tr('Pour qui ?'),
  builder: (_) => _AwayForm(client: client, total: total, onChanged: onChanged),
);

class _AwayForm extends StatefulWidget {
  const _AwayForm({required this.client, required this.total, required this.onChanged});

  final Json client;
  final int total;
  final ValueChanged<Json> onChanged;

  @override
  State<_AwayForm> createState() => _AwayFormState();
}

class _AwayFormState extends State<_AwayForm> {
  late String _kind = widget.client['kind'] as String? ?? 'takeaway';
  late final _name = TextEditingController(text: widget.client['name'] as String?);
  late final _phone = TextEditingController(text: widget.client['phone'] as String?);
  late final _address = TextEditingController(text: widget.client['address'] as String?);
  late final _fee = TextEditingController(text: switch (widget.client['fee']) {
    final int f => dtInput(f),
    _ => '',
  });
  late DateTime? _at = DateTime.tryParse(widget.client['wantedAt'] as String? ?? '')?.toLocal();

  /// Commandes déjà faites avec ce téléphone
  int _known = 0;
  String _asked = '';

  @override
  void initState() {
    super.initState();
    if (_fee.text.isEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _usualFee());
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _address, _fee]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Les frais de la dernière livraison sont proposés.
  Future<void> _usualFee() async {
    try {
      final fee = (await SessionScope.api(context).get('/api/orders/away/form') as Json)['fee'] as int;
      if (mounted && _fee.text.isEmpty && fee > 0) _set(() => _fee.text = dtInput(fee));
    } catch (_) {
      // Sans internet : le montant s'écrit
    }
  }

  String get _digits => _phone.text.replaceAll(RegExp(r'\D'), '');

  /// Un client qui rappelle : son nom et son adresse reviennent, sans effacer ce qui est écrit.
  Future<void> _find() async {
    final digits = _digits;
    if (digits.length < 8 || digits == _asked) return;
    _asked = digits;
    try {
      final c = await SessionScope.api(context).get('/api/orders/away/customer', {'phone': _phone.text.trim()}) as Json;
      if (!mounted || digits != _digits) return;
      _set(() {
        _known = c['orders'] as int;
        if (_name.text.trim().isEmpty) _name.text = c['name'] as String? ?? '';
        if (_address.text.trim().isEmpty) _address.text = c['address'] as String? ?? '';
      });
    } catch (_) {
      _asked = '';
    }
  }

  void _set(VoidCallback f) {
    setState(f);
    widget.onChanged(_client);
  }

  bool get _delivery => _kind == 'delivery';
  int get _feeAmount => _delivery ? parseDt(_fee.text) ?? 0 : 0;

  Json get _client => {
    'kind': _kind,
    if (_name.text.trim().isNotEmpty) 'name': _name.text.trim(),
    if (_phone.text.trim().isNotEmpty) 'phone': _phone.text.trim(),
    if (_delivery && _address.text.trim().isNotEmpty) 'address': _address.text.trim(),
    if (_at != null) 'wantedAt': _at!.toUtc().toIso8601String(),
    if (_delivery && _fee.text.trim().isNotEmpty) 'fee': _feeAmount,
  };

  String? get _phoneError => _phone.text.trim().isNotEmpty && _digits.length < 8 ? tr('Au moins 8 chiffres') : null;
  bool get _ok => _phoneError == null && moneyError(_fee.text) == null && (!_delivery || (_name.text.trim().isNotEmpty && _digits.isNotEmpty && _address.text.trim().isNotEmpty));

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at ?? now.add(const Duration(minutes: 30))));
    if (t == null || !mounted) return;
    var at = DateTime(now.year, now.month, now.day, t.hour, t.minute);
    // « 00:30 » choisi à 23 h : cette nuit
    if (at.isBefore(now) && now.hour >= 18 && t.hour < 5) at = at.add(const Duration(days: 1));
    if (at.isBefore(now)) return showDone(context, tr('Cette heure est déjà passée'));
    _set(() => _at = at);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Seg<String>(options: [('takeaway', awayKind('takeaway')), ('delivery', awayKind('delivery'))], value: _kind, onPick: (k) => _set(() => _kind = k)),
      const SizedBox(height: 14),
      Field(
        label: _delivery ? tr('Téléphone') : tr('Téléphone (facultatif)'),
        controller: _phone,
        phone: true,
        error: _digits.length < 4 ? null : _phoneError,
        help: _known == 0 ? null : (_known == 1 ? tr('Déjà venu : 1 commande') : tr('Déjà venu : {0} commandes', [_known])),
        onChanged: (_) {
          _set(() => _known = 0);
          unawaited(_find());
        },
      ),
      const SizedBox(height: 14),
      Field(label: _delivery ? tr('Nom du client') : tr('Nom du client (facultatif)'), controller: _name, onChanged: (_) => _set(() {})),
      if (_delivery) ...[
        const SizedBox(height: 14),
        Field(label: tr('Adresse'), controller: _address, hint: tr('Rue, immeuble, étage, repère'), lines: 2, onChanged: (_) => _set(() {})),
        const SizedBox(height: 14),
        Field(label: tr('Frais de livraison'), controller: _fee, unit: currency, hint: '0,000', decimal: true, error: moneyError(_fee.text), onChanged: (_) => _set(() {})),
      ],
      const SizedBox(height: 14),
      Text(tr('Pour quelle heure ?'), style: Txt.strong),
      const SizedBox(height: 8),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          ChoiceChip(showCheckmark: false, label: Text(tr('Dès que possible')), selected: _at == null, onSelected: (_) => _set(() => _at = null)),
          ChoiceChip(showCheckmark: false, label: Text(_at == null ? tr('Choisir une heure') : tr('Pour {0}', [clock(_at!.toIso8601String())])), selected: _at != null, onSelected: (_) => _pickTime()),
        ],
      ),
      const SizedBox(height: 18),
      TotalRow(widget.total + _feeAmount, rule: true),
      const SizedBox(height: 14),
      FilledButton(onPressed: _ok ? () => Navigator.pop(context, _client) : null, child: Text(trade['sendOrder'])),
    ],
  );
}

/// Qui livre : l'équipe et les livreurs déjà venus, ou un autre nom. null : fenêtre fermée.
Future<String?> pickCourier(BuildContext context) async {
  final List<String> names;
  try {
    names = ((await SessionScope.api(context).get('/api/orders/away/form') as Json)['couriers'] as List).cast<String>();
  } catch (e) {
    if (context.mounted) showError(context, e);
    return null;
  }
  if (!context.mounted) return null;
  final other = TextEditingController();
  final picked = await openSheet<String>(
    context,
    title: tr('Qui livre ?'),
    builder: (c) => StatefulBuilder(
      builder: (c, set) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final n in names)
                ChoiceChip(
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 32),
                    child: Center(widthFactor: 1, heightFactor: 1, child: Text(n)),
                  ),
                  selected: false,
                  onSelected: (_) => Navigator.pop(c, n),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Field(label: names.isEmpty ? tr('Nom du livreur') : tr('Un autre livreur'), controller: other, onChanged: (_) => set(() {})),
          const SizedBox(height: 14),
          FilledButton(onPressed: other.text.trim().isEmpty ? null : () => Navigator.pop(c, other.text.trim()), child: Text(tr('Choisir'))),
        ],
      ),
    ),
  );
  Future<void>.delayed(const Duration(seconds: 1), other.dispose);
  return picked;
}

/// Encaisse une commande sans table, ou tout ce que rapporte un livreur. [handed] : remise au client en même temps.
Future<bool> payAway(BuildContext context, List<Json> orders, {required String title, required bool handed}) {
  final api = SessionScope.api(context);
  final total = dueOf(orders), ref = sendRef('pay');
  final paid = paidOrders({'orders': orders});
  return openPay(
    context,
    title: title,
    total: total,
    done: tr('Terminé'),
    // Ce que rapporte un livreur vient de plusieurs clients : pas de fidélité
    offers: orders.length == 1 ? offersOf(orders) : null,
    phone: orders.length == 1 ? orders.first['phone'] as String? : null,
    pay: (p) async {
      final sent = await api.postInOrder(
        '/api/orders/away/pay',
        {
          'payments': [
            {'method': p.method, 'amount': p.total},
          ],
          ...paid,
          'payRef': ref,
          'handed': handed,
          'loyalty': ?p.loyalty,
        },
        label: tr('Addition {0} : {1}', [title, dt(total)]),
        group: awayGroup,
        local: {
          'paid': {...paid, 'method': p.method, 'handed': handed},
        },
      );
      if (sent == null) return (label: null, total: p.total, print: null);
      final done = ((sent as Json)['orders'] as List).cast<Json>();
      return (
        label: [for (final o in done) tr('Ticket {0}', [o['ticketNumber']])].join(' · '),
        total: p.total,
        print: done.length != 1 || !context.mounted
            ? null
            : () => printPage(context, () => api.bytes('/api/orders/${done.first['id']}/ticket'), 'ticket-${done.first['ticketNumber']}.html', tr('Ticket')),
      );
    },
  );
}

// ---------------------------------------------------------------------------------------------
// À l'écran
// ---------------------------------------------------------------------------------------------

/// Une commande sans table dans la liste : sac ou scooter, le client, où elle en est, son heure.
class AwayCard extends StatelessWidget {
  const AwayCard(this.order, {super.key, required this.onTap});

  final Json order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final o = order;
    final (words, _) = awayWords(o);
    final ready = orderState(o) == OrderState.ready && o['departedAt'] == null && o['waiting'] != true;
    final late = isLate(o);
    return Semantics(
      button: true,
      label: orderName(o),
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.card),
          side: BorderSide(color: p.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).width >= 1180 ? 92 : 72),
            padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 14, 10),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(color: ready ? p.success : p.primarySoft, borderRadius: BorderRadius.circular(10)),
                  child: Icon(isDelivery(o) ? Symbols.moped_rounded : Symbols.shopping_bag_rounded, size: 27, color: ready ? Colors.white : (p.isDark ? p.ink : p.primary)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(orderName(o), maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.strong),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: words, style: TextStyle(color: p.ink, fontWeight: FontWeight.w600)),
                            TextSpan(text: ' · ${whenText(o)}', style: late ? TextStyle(color: p.dangerInk, fontWeight: FontWeight.w600) : null),
                            TextSpan(text: ' · ${o['paid'] == true ? tr('Payée') : dt(o['total'] as int)}'),
                            if (o['departedAt'] != null) TextSpan(text: ' · ${o['courier']}'),
                          ],
                        ),
                        style: Txt.muted,
                      ),
                    ],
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

/// « pour 20:30 », ou depuis combien de temps le client attend.
String whenText(Json o) => o['wantedAt'] == null ? waited(minutesSince(o['createdAt'])) : tr('pour {0}', [clock(o['wantedAt'] as String?)]);

/// L'heure promise est passée et le client n'est pas servi.
bool isLate(Json o) => o['wantedAt'] != null && o['servedAt'] == null && DateTime.now().isAfter(DateTime.parse(o['wantedAt'] as String));

/// Le client d'une commande sans table : l'appeler, l'adresse, l'heure, le livreur.
class AwayClient extends StatelessWidget {
  const AwayClient(this.order, {super.key});

  final Json order;

  @override
  Widget build(BuildContext context) {
    final o = order;
    final phone = o['phone'] as String?;
    return Lines(
      children: [
        if (phone != null) Line(lead: const Icon(Symbols.call_rounded), title: ltr(phone), sub: tr('Appeler le client'), onTap: () => launchUrl(Uri(scheme: 'tel', path: phone))),
        if (o['address'] != null)
          Line(
            lead: const Icon(Symbols.location_on_rounded),
            title: o['address'] as String,
            sub: tr('Ouvrir le plan'),
            onTap: () => launchUrl(Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': o['address']}), mode: LaunchMode.externalApplication),
          ),
        if (o['wantedAt'] != null) Line(lead: const Icon(Symbols.schedule_rounded), title: tr('Pour {0}', [clock(o['wantedAt'] as String?)])),
        if (o['departedAt'] != null) Line(lead: const Icon(Symbols.moped_rounded), title: o['courier'] as String, sub: tr('Partie à {0}', [clock(o['departedAt'] as String?)])),
      ],
    );
  }
}
