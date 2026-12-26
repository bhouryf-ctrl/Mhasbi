import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';

/// Payer une facture, en entier ou en partie. Le paiement est tracé et peut être annulé.
Future<bool> payInvoice(BuildContext context, Invoice invoice, {Future<void> Function()? onChanged}) async {
  final api = SessionScope.api(context);
  Json drawer = const {'open': false, 'available': null};
  try {
    drawer = await api.get('/api/invoices/drawer') as Json;
  } catch (_) {
    // Sans réponse, on ne propose pas l'argent du tiroir
  }
  if (!context.mounted) return false;
  final paid = await openSheet<(int, int)>(
    context,
    title: '${tr('Payer')} : ${invoice.supplier?.name ?? invoice.readSupplierName ?? tr('Facture')}',
    builder: (_) => _PayForm(invoice: invoice, drawerOpen: drawer['open'] == true, available: drawer['available'] as int?),
  );
  if (paid == null) return false;
  final (amount, id) = paid;
  if (context.mounted) {
    showDone(
      context,
      '${tr('Paiement enregistré')} : ${dt(amount)}',
      onUndo: () async {
        try {
          await api.delete('/api/invoices/${invoice.id}/payments/$id');
          await onChanged?.call();
        } catch (e) {
          if (context.mounted) showError(context, e);
        }
      },
    );
  }
  await onChanged?.call();
  return true;
}

class _PayForm extends StatefulWidget {
  const _PayForm({required this.invoice, required this.drawerOpen, required this.available});

  final Invoice invoice;
  final bool drawerOpen;

  /// Espèces du tiroir ; null : pas connues
  final int? available;

  @override
  State<_PayForm> createState() => _PayFormState();
}

class _PayFormState extends State<_PayForm> {
  late final _text = TextEditingController(text: dtPlain(widget.invoice.remaining));
  String _way = 'cheque';
  String? _on = isoDate(businessToday());
  bool _otherDay = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  int? get _amount => parseDt(_text.text);

  /// Ce qui empêche d'enregistrer, null si tout va bien.
  String? get _wrong {
    final a = _amount;
    if (_text.text.trim().isNotEmpty && a == null) return tr('Écrivez seulement un nombre.');
    if (a == null || a <= 0) return tr('Indiquez un montant.');
    if (a > widget.invoice.remaining) return tr('Le montant dépasse la facture.');
    if (_way == 'drawer' && widget.available != null && a > widget.available!) return tr('Pas assez d\'argent dans le tiroir.');
    return null;
  }

  Future<void> _save() async {
    if (_wrong != null) return setState(() {});
    final r = await SessionScope.api(context).post('/api/invoices/${widget.invoice.id}/payment', {
      'amount': _amount,
      'paymentMethod': _way == 'drawer' ? 'cash' : _way,
      'fromDrawer': _way == 'drawer',
      if (_way != 'drawer') 'paidOn': _on,
    }) as Json;
    if (!mounted) return;
    final last = (r['payments'] as List).cast<Json>().map((p) => p['id'] as int).fold(0, (a, b) => b > a ? b : a);
    Navigator.pop(context, (_amount!, last));
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.invoice, wrong = _wrong, c = Palette.current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Pair([if (i.number != null) ltr(i.number!), if (i.dueOn != null) date(i.dueOn!)].join(', '), dt(i.remaining), strong: true),
        const SizedBox(height: 12),
        Field(label: tr('Montant payé'), controller: _text, unit: 'DT', decimal: true, onChanged: (_) => setState(() {})),
        const SizedBox(height: 6),
        Semantics(
          liveRegion: true,
          child: Text(
            wrong ?? (_amount == i.remaining ? tr('Facture entièrement payée') : '${tr('Restera à payer')} : ${dt(i.remaining - _amount!)}'),
            style: Txt.body.copyWith(color: wrong == null ? c.inkSecondary : c.dangerInk),
          ),
        ),
        const SizedBox(height: 12),
        Choices<String>(
          options: [
            ('cheque', tr('Chèque')),
            ('transfer', tr('Virement')),
            if (widget.drawerOpen) ('drawer', tr('Espèces du tiroir')),
            ('cash', widget.drawerOpen ? tr('Autres espèces') : tr('Espèces')),
            ('card', tr('Carte')),
          ],
          value: _way,
          onPick: (v) => setState(() => _way = v),
        ),
        if (_way == 'drawer' && widget.available != null) ...[const SizedBox(height: 12), Pair(tr('Disponible dans le tiroir'), dt(widget.available!), strong: true)],
        if (_way != 'drawer') ...[
          const SizedBox(height: 6),
          if (_otherDay)
            DateField(label: tr('Payée le'), value: _on, onChanged: (v) => setState(() => _on = v))
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(onPressed: () => setState(() => _otherDay = true), child: Text(tr('Payée un autre jour'))),
            ),
        ],
        const SizedBox(height: 14),
        ActionButton(label: tr('Enregistrer le paiement'), onPressed: wrong == null ? _save : null),
      ],
    );
  }
}
