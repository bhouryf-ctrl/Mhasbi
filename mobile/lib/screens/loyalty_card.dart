/// Carte de fidélité au moment d'encaisser : le numéro du client, où il en est, l'article à offrir.
library;

import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/pieces.dart';
import 'service_kit.dart';

/// Article de l'addition qui peut être offert. [ref] le désigne au serveur.
typedef Offer = ({String label, int price, Json ref});

/// Articles d'une addition ou de commandes qui peuvent être offerts : pas un menu, ni les frais de livraison, ni avec une remise.
List<Offer> offersOf(List<Json> orders) => [
  for (final o in orders)
    if ((o['discount'] as int? ?? 0) == 0 && o['partnerBilled'] != true && o['id'] is int)
      for (final l in (o['lines'] as List? ?? const []).cast<Json>())
        if (l['offerable'] == true) (label: l['label'] as String, price: l['unitPrice'] as int, ref: {'orderId': o['id'], 'lineId': l['id']}),
];

/// « 7 visites sur 10 » ou « 45,000 DT sur 100,000 DT »
String loyaltyProgress(Json c) => c['mode'] == 'amount' ? tr('{0} sur {1}', [dt(c['progress'] as int), dt(c['goal'] as int)]) : tr('{0} visite(s) sur {1}', [c['progress'], c['goal']]);

/// Ce que l'encaissement envoie : { phone, name?, gift? } ; [free] : le prix de l'article offert.
typedef CardUse = ({Json body, int free});

/// Fermée tant qu'on ne la touche pas : la plupart des clients n'ont pas de carte. [phone] : numéro déjà donné à la commande.
class LoyaltyRow extends StatefulWidget {
  const LoyaltyRow({super.key, required this.offers, required this.onChanged, this.phone});

  final List<Offer> offers;
  final String? phone;

  /// null : pas de carte
  final ValueChanged<CardUse?> onChanged;

  @override
  State<LoyaltyRow> createState() => _LoyaltyRowState();
}

class _LoyaltyRowState extends State<LoyaltyRow> {
  late final _phone = TextEditingController(text: widget.phone);
  final _name = TextEditingController();
  late bool _open = widget.phone != null;
  Json? _card;
  Object? _error;
  Offer? _gift;
  bool _choosing = false;
  String _asked = '';
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    if (_open) WidgetsBinding.instance.addPostFrameCallback((_) => _typed());
  }

  @override
  void dispose() {
    _wait?.cancel();
    _phone.dispose();
    _name.dispose();
    super.dispose();
  }

  String get _digits => _phone.text.replaceAll(RegExp('[^0-9]'), '');
  bool get _ready => _digits.length >= 8;

  void _tell() => widget.onChanged(
    _open && _ready ? (body: {'phone': _phone.text.trim(), if (_name.text.trim().isNotEmpty) 'name': _name.text.trim(), if (_gift != null) 'gift': _gift!.ref}, free: _gift?.price ?? 0) : null,
  );

  void _typed() {
    if (!mounted) return;
    _wait?.cancel();
    setState(() => (_card = null, _error = null, _gift = null, _choosing = false));
    _tell();
    if (_ready) _wait = Timer(const Duration(milliseconds: 400), _find);
  }

  Future<void> _find() async {
    final asked = _asked = _digits;
    try {
      final card = await SessionScope.api(context).get('/api/loyalty/member', {'phone': _phone.text.trim()}) as Json;
      if (mounted && asked == _asked && asked == _digits) setState(() => _card = card);
    } catch (e) {
      if (mounted && asked == _asked) setState(() => _error = e);
    }
  }

  void _pick(Offer? o) {
    setState(() => (_gift = o, _choosing = false));
    _tell();
  }

  @override
  Widget build(BuildContext context) {
    if (!_open) {
      return Center(
        child: QuietButton(icon: Symbols.loyalty_rounded, label: tr('Fidélité'), onTap: () => setState(() => _open = true)),
      );
    }
    final card = _card, error = _error;
    final gifts = card?['gifts'] as int? ?? 0;
    final max = SessionScope.of(context).me?.loyalty?['maxPrice'] as int?;
    final offers = [for (final o in widget.offers) if (max == null || o.price <= max) o];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Field(label: tr('Fidélité : téléphone du client'), controller: _phone, phone: true, autofocus: widget.phone == null, icon: Symbols.loyalty_rounded, onChanged: (_) => _typed()),
        if (error != null) ...[
          const SizedBox(height: 10),
          Note(error is ApiException && error.offline ? tr('Sans internet : la visite sera comptée au retour du réseau.') : (error is ApiException ? '$error' : tr('Une erreur est survenue. Réessayez.')), mood: Mood.warn),
        ],
        if (card != null && card['known'] != true) ...[
          const SizedBox(height: 10),
          Field(label: tr('Nom du client (facultatif)'), controller: _name, help: tr('Nouveau client : sa fidélité commence avec cet achat.'), onChanged: (_) => _tell()),
        ],
        if (card != null && card['known'] == true) ...[
          const SizedBox(height: 10),
          if (_gift != null)
            Note(tr('{0} offert : {1} en moins', [_gift!.label, dt(_gift!.price)]), mood: Mood.ok, icon: Symbols.redeem_rounded, action: tr('Ne pas offrir'), onAction: () => _pick(null))
          else if (gifts > 0)
            Note(
              [?card['name'] as String?, gifts == 1 ? tr('1 cadeau à offrir') : tr('{0} cadeaux à offrir', [gifts])].join(' · '),
              mood: Mood.ok,
              icon: Symbols.redeem_rounded,
              action: offers.isEmpty || _choosing ? null : tr('Offrir un article'),
              onAction: () => setState(() => _choosing = true),
            )
          else
            Note([?card['name'] as String?, loyaltyProgress(card)].join(' · '), icon: Symbols.loyalty_rounded),
          if (gifts > 0 && _gift == null && offers.isEmpty)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(max == null ? tr('Aucun article à offrir ici.') : tr('Aucun article à {0} ou moins ici.', [dt(max)]), style: Txt.muted)),
          if (_choosing) Lines(children: [for (final o in offers) Line(title: o.label, value: dt(o.price), onTap: () => _pick(o))]),
        ],
      ],
    );
  }
}
