/// Encaissement d'un ticket de la caisse ou d'une table : moyen de paiement, billets, monnaie à rendre.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/paper.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'loyalty_card.dart';
import 'service_kit.dart';
import 'table_service.dart' show DishRow;

String payLabel(String? method) => switch (method) {
  'card' => tr('Carte'),
  'd17' => tr('D17'),
  'credit' => tr('Crédit client'),
  'unpaid' => tr('Impayée'),
  _ => tr('Espèces'),
};

/// Paiement choisi. [received] est null pour le compte exact.
/// [total] : ce que le client paie, article offert déduit ; [loyalty] : son numéro, à envoyer avec le paiement.
typedef Payment = ({String method, int? received, String customer, int total, Json? loyalty});

/// Ce que le serveur a enregistré. [label] : « Ticket 104 » ; null : gardé sur l'appareil, sans réseau.
typedef Paid = ({String? label, int total, VoidCallback? print});

/// Le ticket sorti après l'encaissement : ses lignes, et le bouton qui le passe au bar ou en cuisine.
/// [send] null : il est resté sur l'appareil, la préparation ne le voit pas.
typedef Pass = ({List<Json> lines, String words, Future<void> Function()? send});

/// Demande le paiement, l'enregistre par [pay], puis montre la monnaie à rendre. true : encaissé.
Future<bool> openPay(
  BuildContext context, {
  required String title,
  required int total,
  required Future<Paid> Function(Payment) pay,
  List<String> methods = const ['cash', 'card', 'd17'],
  List<String> customers = const [],
  required String done,
  String? note,
  VoidCallback? onSplit,
  List<Offer>? offers,
  String? phone,
  Pass? Function()? pass,
}) async {
  final result = await openSheet<(Payment, Paid)>(
    context,
    title: title,
    builder: (_) => _PayForm(total: total, methods: methods, customers: customers, pay: pay, note: note, onSplit: onSplit, offers: offers, phone: phone),
  );
  if (result == null) return false;
  if (!context.mounted) return true;
  final (p, paid) = result;
  await openSheet<void>(
    context,
    title: p.method == 'credit' ? tr('Noté au crédit') : tr('Encaissé'),
    builder: (_) => _PaidView(payment: p, paid: paid, done: done, pass: pass?.call()),
  );
  return true;
}

class _PayForm extends StatefulWidget {
  const _PayForm({required this.total, required this.methods, required this.customers, required this.pay, this.note, this.onSplit, this.offers, this.phone});

  final int total;
  final List<String> methods;
  final List<String> customers;
  final Future<Paid> Function(Payment) pay;
  final String? note;
  final VoidCallback? onSplit;

  /// Articles à offrir par la fidélité ; null : pas de fidélité pour cet encaissement
  final List<Offer>? offers;

  /// Numéro du client, déjà donné à la commande
  final String? phone;

  @override
  State<_PayForm> createState() => _PayFormState();
}

class _PayFormState extends State<_PayForm> {
  String _method = 'cash';

  /// Billet touché ou montant écrit ; null : compte exact
  int? _got;
  final _other = TextEditingController();
  final _name = TextEditingController();
  bool _busy = false;
  Object? _failed;
  CardUse? _card;

  int get _total => widget.total - (_card?.free ?? 0);

  @override
  void dispose() {
    _other.dispose();
    _name.dispose();
    super.dispose();
  }

  int get _back => _method == 'cash' ? (_got ?? _total) - _total : 0;
  String? get _error => _method == 'cash' ? moneyError(_other.text) : null;
  bool get _ok => _error == null && _back >= 0 && (_method != 'credit' || _name.text.trim().isNotEmpty);

  Future<void> _pay() async {
    if (_busy || !_ok) return;
    setState(() => (_busy = true, _failed = null));
    final payment = (method: _method, received: _method == 'cash' ? _got : null, customer: _method == 'credit' ? _name.text.trim() : '', total: _total, loyalty: _card?.body);
    try {
      final paid = await widget.pay(payment);
      if (mounted) Navigator.pop(context, (payment, paid));
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _failed = e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final error = _error;
    Widget bill(String label, int? value, {bool wide = false}) {
      final on = _got == value && _other.text.isEmpty;
      final off = value != null && value < _total;
      return Semantics(
        button: true,
        selected: on,
        child: Material(
          color: on ? p.primarySoft : p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.card),
            side: BorderSide(color: on ? p.primary : (off ? p.border : p.borderStrong), width: on ? 2 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: off
                ? null
                : () => setState(() {
                    _got = value;
                    _other.clear();
                  }),
            child: Container(
              constraints: BoxConstraints(minHeight: wide ? 48 : 56),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(4),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: Txt.strong.copyWith(fontSize: wide ? 16 : 17, color: off ? p.inkMuted : (on && !p.isDark ? p.primary : null)),
              ),
            ),
          ),
        ),
      );
    }

    final known = widget.customers.where((n) => n.toLowerCase().contains(_name.text.trim().toLowerCase()) && n != _name.text.trim()).take(6).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TotalRow(_total, size: 28),
        if (widget.note != null) ...[const SizedBox(height: 10), Note(widget.note!, mood: Mood.warn, icon: Symbols.cloud_off_rounded)],
        if (widget.offers != null && SessionScope.of(context).me?.loyalty != null) ...[const SizedBox(height: 10), LoyaltyRow(offers: widget.offers!, phone: widget.phone, onChanged: (c) => setState(() => _card = c))],
        const SizedBox(height: 14),
        Seg<String>(options: [for (final m in widget.methods) (m, payLabel(m))], value: _method, onPick: (m) => setState(() => _method = m)),
        const SizedBox(height: 14),
        if (_method == 'cash') ...[
          bill(tr('Compte exact'), null, wide: true),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final (i, b) in const [5, 10, 20, 50].indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: bill(ltr('$b $currency'), b * 1000))],
            ],
          ),
          const SizedBox(height: 14),
          Field(
            label: tr('Autre montant reçu'),
            controller: _other,
            unit: currency,
            hint: '0,000',
            decimal: true,
            error: error,
            onChanged: (v) => setState(() => _got = v.trim().isEmpty ? null : (parseDt(v) ?? 0)),
          ),
          const SizedBox(height: 14),
          _Back(_back),
        ],
        if (_method == 'credit') ...[
          Field(label: tr('Nom du client'), controller: _name, autofocus: true, onChanged: (_) => setState(() {})),
          if (known.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [for (final n in known) ActionChip(label: Text(n), onPressed: () => setState(() => _name.text = n))],
              ),
            ),
        ],
        if (_failed != null)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Note(_failed is ApiException ? '$_failed' : tr('Une erreur est survenue. Réessayez.'), mood: Mood.bad),
          ),
        const SizedBox(height: 14),
        FilledButton(onPressed: _ok && !_busy ? _pay : null, child: Text(tr('Valider l\'encaissement'))),
        if (widget.onSplit != null)
          Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: QuietButton(
                icon: Symbols.call_split_rounded,
                label: tr('Partager l\'addition'),
                onTap: () {
                  Navigator.pop(context);
                  widget.onSplit!();
                },
              ),
            ),
          ),
      ],
    );
  }
}

/// « À rendre », en grand ; ou ce qui manque.
class _Back extends StatelessWidget {
  const _Back(this.amount, {this.big = false});

  final int amount;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final short = amount < 0;
    final words = Text(short ? tr('Il manque') : tr('À rendre'), style: Txt.strong);
    final value = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        dt(amount.abs()),
        style: Txt.big.copyWith(fontSize: big ? 54 : 38, height: 1.1, color: short ? p.dangerInk : null),
      ),
    );
    return Semantics(
      liveRegion: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 84),
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: big ? 26 : 12),
        decoration: BoxDecoration(color: p.primarySoft, borderRadius: BorderRadius.circular(Radii.card)),
        child: big
            ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [words, const SizedBox(height: 10), value])
            : Row(
                children: [
                  words,
                  const SizedBox(width: 10),
                  Expanded(
                    child: Align(alignment: AlignmentDirectional.centerEnd, child: value),
                  ),
                ],
              ),
      ),
    );
  }
}

class _PaidView extends StatefulWidget {
  const _PaidView({required this.payment, required this.paid, required this.done, this.pass});

  final Pass? pass;

  final Payment payment;
  final Paid paid;
  final String done;

  @override
  State<_PaidView> createState() => _PaidViewState();
}

class _PaidViewState extends State<_PaidView> {
  /// Un second appui sur « Valider » ne doit pas fermer la monnaie à rendre
  bool _ready = false;

  bool _sending = false;
  Object? _failed;

  Future<void> _send() async {
    if (_sending) return;
    setState(() => (_sending = true, _failed = null));
    try {
      await widget.pass!.send!();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => (_sending = false, _failed = e));
    }
  }
  late final Timer _guard = Timer(const Duration(milliseconds: 600), () => setState(() => _ready = true));

  @override
  void initState() {
    super.initState();
    _guard;
  }

  @override
  void dispose() {
    _guard.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.payment;
    final paid = widget.paid;
    final pass = widget.pass, send = pass?.send;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (p.method == 'cash') ...[_Back((p.received ?? paid.total) - paid.total, big: true), const SizedBox(height: 14)],
        if (paid.label == null) ...[Note(tr('Gardé sur l\'appareil, envoyé au retour du réseau'), mood: Mood.warn, icon: Symbols.cloud_off_rounded), const SizedBox(height: 14)],
        Text([?paid.label, dt(paid.total), payLabel(p.method), if (p.customer.isNotEmpty) p.customer, if (p.loyalty != null) tr('Fidélité comptée')].join(' · '), style: Txt.muted),
        const SizedBox(height: 14),
        if (pass != null) ...[
          PaperTicket(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Lines(children: [for (final l in pass.lines) DishRow(l)]),
                  const SizedBox(height: 8),
                  const DashedRule(),
                  const SizedBox(height: 10),
                  TotalRow(paid.total),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (_failed != null) ...[Note(_failed is ApiException ? '$_failed' : tr('Une erreur est survenue. Réessayez.'), mood: Mood.bad), const SizedBox(height: 14)],
          if (send == null)
            Note(tr('La préparation ne voit pas ce ticket : prévenez-la.'), mood: Mood.warn)
          else
            FilledButton(onPressed: _ready && !_sending ? _send : null, child: Text(pass.words, textAlign: TextAlign.center)),
          const SizedBox(height: 14),
        ],
        if (paid.print != null) ...[OutlinedButton.icon(onPressed: paid.print, icon: const Icon(Symbols.print_rounded, size: 22), label: Text(tr('Imprimer'))), const SizedBox(height: 14)],
        if (send == null)
          FilledButton(onPressed: _ready ? () => Navigator.pop(context) : null, child: Text(widget.done))
        else
          Center(child: QuietButton(label: widget.done, onTap: () => _ready ? Navigator.pop(context) : null)),
      ],
    );
  }
}

/// « Total » et son montant, au pied d'un ticket.
class TotalRow extends StatelessWidget {
  const TotalRow(this.total, {super.key, this.size = 24, this.rule = false});

  final int total;
  final double size;

  /// Trait plein au-dessus
  final bool rule;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.only(top: rule ? 10 : 0),
    decoration: rule
        ? BoxDecoration(
            border: Border(top: BorderSide(color: Palette.current.ink)),
          )
        : null,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(child: Text(tr('Total'), style: Txt.strong)),
        Text(dt(total), style: Txt.mid.copyWith(fontSize: size)),
      ],
    ),
  );
}

/// Imprime une page : fenêtre d'impression dans le navigateur, partagée (imprimante, WhatsApp) sur téléphone.
Future<void> printPage(BuildContext context, Future<Uint8List> Function() load, String name, String subject) async {
  try {
    final bytes = await load();
    if (printHtml(bytes)) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'text/html', name: name)],
        fileNameOverrides: [name],
        subject: subject,
      ),
    );
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Demande un motif ; null : on revient sans rien faire.
Future<String?> askReason(BuildContext context, {required String title, required String ok, String? text, String? hint, String initial = '', bool required = true, bool danger = true}) async {
  final c = TextEditingController(text: initial);
  final result = await openSheet<String>(
    context,
    title: title,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, set) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (text != null) ...[Text(text, style: Txt.body), const SizedBox(height: 14)],
          Field(label: required ? tr('Motif') : tr('Motif (facultatif)'), hint: hint, controller: c, onChanged: (_) => set(() {})),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(onPressed: () => Navigator.pop(sheet), child: Text(tr('Revenir'))),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  style: danger ? FilledButton.styleFrom(backgroundColor: Palette.current.danger, foregroundColor: Colors.white) : null,
                  onPressed: required && c.text.trim().isEmpty ? null : () => Navigator.pop(sheet, c.text.trim()),
                  child: Text(ok, textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  Future<void>.delayed(const Duration(seconds: 1), c.dispose);
  return result;
}
